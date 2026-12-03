#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later

import hashlib
import json
import os
import re
import subprocess
import sys
import time
from datetime import date, datetime, timezone
from pathlib import Path
from tempfile import TemporaryDirectory
from urllib.parse import quote

REPO = os.environ["GITHUB_REPOSITORY"]
BOT = "dependabot[bot]"
CI_BOT = "github-actions[bot]"
FIX_PREFIX = "automation/alpine-"
FIXES = Path("packaging/alpine-fixes.txt")
WAIVERS = Path(".trivyignore.yaml")


def gh(*args, data=None):
    command = ["gh", "api", *args]
    if data is not None:
        command.extend(["--input", "-"])
    return subprocess.check_output(
        command, input=json.dumps(data) if data is not None else None, text=True,
    )


def api(path, method="GET", data=None):
    result = gh(f"repos/{REPO}/{path}", "-X", method, data=data)
    return json.loads(result) if result else None


def collection(path):
    pages = json.loads(gh("--paginate", "--slurp", f"repos/{REPO}/{path}"))
    return [entry for page in pages for entry in page]


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def only_dependency_pins(pr):
    files = collection(f"pulls/{pr}/files?per_page=100")
    for item in files:
        path = item["filename"]
        if path == "Dockerfile":
            pattern = r"^FROM\s+([^\s:@]+)(?::[^@\s]+)?(?:@sha256:[0-9a-f]{64})?(\s+AS\s+[\w-]+)?$"
        elif path == "docker-compose.yml":
            pattern = r"^image:\s+([^\s:@]+)(?::[^@\s]+)?(?:@sha256:[0-9a-f]{64})?$"
        elif path.startswith(".github/workflows/") and path.endswith((".yml", ".yaml")):
            pattern = r"^(?:-\s+)?uses:\s+([\w./-]+)@[\w./-]+(?:\s+#\s+.*)?$"
        else:
            return False
        if item["status"] != "modified":
            return False
        changed = {"+": [], "-": []}
        for line in item.get("patch", "").splitlines():
            if line[:1] not in changed:
                continue
            match = re.fullmatch(pattern, line[1:].strip())
            if not match:
                return False
            changed[line[0]].append(match.groups())
        if not changed["+"] or sorted(changed["+"]) != sorted(changed["-"]):
            return False
    return bool(files)


def scan_pr(number):
    for attempt in range(6):
        pr = api(f"pulls/{number}")
        if pr["state"] != "open" or pr["base"]["ref"] != "deps" or pr["mergeable"] is False:
            return
        sha = pr["merge_commit_sha"]
        if sha and pr["mergeable"] is True:
            api("actions/workflows/trivy.yml/dispatches", "POST", {
                "ref": "main",
                "inputs": {"sha": sha, "dependency_pr": str(number), "require_clean": "false"},
            })
            return
        if attempt < 5:
            time.sleep(3)
    print(f"GitHub has not prepared a test merge for PR #{number}.")


def delete_merged_branch(pr):
    if pr["head"]["repo"] and pr["head"]["repo"]["full_name"] == REPO:
        api(f'git/refs/heads/{quote(pr["head"]["ref"], safe="/")}', "DELETE")


def read_fixes(body):
    match = re.search(r"<!-- alpine-fixes\n(.*?)\n-->", body or "", re.DOTALL)
    return json.loads(match[1]) if match else []


def findings(report):
    return {
        (item["VulnerabilityID"], item["PkgName"])
        for target in json.loads(report.read_text()).get("Results", [])
        for item in target.get("Vulnerabilities", [])
    }


def merge_after_scan(report_root):
    meta = json.loads((report_root / "trivy-repository/source.json").read_text())
    if not re.fullmatch(r"[1-9][0-9]*", meta["pr"]):
        return
    number = int(meta["pr"])
    pr = api(f"pulls/{number}")
    if pr["state"] != "open" or pr["draft"] or pr["merge_commit_sha"] != meta["sha"]:
        return
    if not pr["head"]["repo"] or pr["head"]["repo"]["full_name"] != REPO:
        return
    if meta["head"] and pr["head"]["sha"] != meta["head"]:
        return
    if meta["base"] and pr["base"]["sha"] != meta["base"]:
        return
    for arch in ("amd64", "arm64"):
        if (report_root / f"trivy-{arch}/sha").read_text().strip() != meta["sha"]:
            raise SystemExit(f"The {arch} scan does not match PR #{number}.")

    author = pr["user"]["login"]
    managed = author == CI_BOT and pr["head"]["ref"].startswith(FIX_PREFIX)
    if not managed and (author != BOT or not only_dependency_pins(number)):
        return

    if pr["base"]["ref"] == "main" and author == BOT:
        patch = gh(f"repos/{REPO}/pulls/{number}", "-H", "Accept: application/vnd.github.v3.diff")
        git("checkout", "--detach", "origin/deps")
        already_applied = subprocess.run(
            ["git", "apply", "--reverse", "--check", "-"], input=patch, text=True,
            stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, check=False,
        ).returncode == 0
        if already_applied:
            api(f"pulls/{number}", "PATCH", {"state": "closed"})
            delete_merged_branch(pr)
        else:
            api(f"pulls/{number}", "PATCH", {"base": "deps"})
            scan_pr(number)
        return
    if pr["base"]["ref"] != "deps" or pr["mergeable"] is not True:
        return

    if managed:
        for fix in read_fixes(pr["body"]):
            remaining = findings(report_root / f'trivy-{fix["arch"]}/full.json')
            if (fix["id"], fix["package"]) in remaining:
                print(f'PR #{number} still has {fix["id"]} in {fix["package"]} on {fix["arch"]}.')
                return
    else:
        candidate_root = report_root / "trivy-repository"
        if not (candidate_root / "gate.json").is_file():
            raise SystemExit("The repository scan is incomplete.")

    result = api(f"pulls/{number}/merge", "PUT", {
        "sha": pr["head"]["sha"], "merge_method": "merge",
    })
    if result["merged"]:
        delete_merged_branch(pr)
    else:
        print(result["message"])


def without_covered_fixes(open_prs, fixes):
    for pr in open_prs:
        if not fixes or pr["user"]["login"] != BOT or pr["mergeable"] is False:
            continue
        if not pr["head"]["repo"] or pr["head"]["repo"]["full_name"] != REPO:
            continue
        query = f'status=success&head_sha={pr["head"]["sha"]}&per_page=5'
        runs = api(f"actions/workflows/trivy.yml/runs?{query}")["workflow_runs"]
        for run in runs:
            with TemporaryDirectory() as temporary:
                fetched = subprocess.run(
                    ["gh", "run", "download", str(run["id"]), "--repo", REPO,
                     "--pattern", "trivy-*", "--dir", temporary], check=False,
                )
                if fetched.returncode:
                    continue
                root = Path(temporary)
                meta = json.loads((root / "trivy-repository/source.json").read_text())
                if meta["sha"] != pr["merge_commit_sha"] or meta["pr"] != str(pr["number"]):
                    continue
                existing = {}
                for arch in ("amd64", "arm64"):
                    directory = root / f"trivy-{arch}"
                    if (directory / "sha").read_text().strip() != meta["sha"]:
                        raise SystemExit(f'PR #{pr["number"]} has mismatched scan reports.')
                    existing[arch] = findings(directory / "full.json")
                fixes = [fix for fix in fixes if (fix["id"], fix["package"]) in existing[fix["arch"]]]
                break
    return fixes


def prune_waivers(active):
    if not WAIVERS.exists():
        return False

    import yaml

    entries = yaml.safe_load(WAIVERS.read_text()) or {}
    original = entries.get("vulnerabilities", [])
    valid = []
    today = datetime.now(timezone.utc).date()
    for entry in original:
        expiry = entry.get("expired_at")
        if isinstance(expiry, str):
            expiry = date.fromisoformat(expiry)
        if entry["id"] in active and (expiry is None or expiry >= today):
            valid.append(entry)
    if len(valid) == len(original):
        return False
    entries["vulnerabilities"] = valid
    WAIVERS.write_text(yaml.safe_dump(entries, sort_keys=False))
    return True


def schedule(report_root, sha):
    if git("rev-parse", "origin/deps") != sha:
        raise SystemExit("deps moved during the scheduled scan. A fresh scan is required.")
    source = json.loads((report_root / "scheduled-repository/source.json").read_text())
    if source["sha"] != sha:
        raise SystemExit("Repository report does not match the scheduled deps SHA.")
    git("checkout", "--detach", sha)

    verify = []
    active = {advisory for advisory, _ in findings(report_root / "scheduled-repository/full.json")}
    open_prs = collection("pulls?state=open&base=deps&per_page=100")
    covered = {
        (fix["arch"], fix["id"], fix["package"])
        for pr in open_prs
        if pr["user"]["login"] == CI_BOT and pr["head"]["ref"].startswith(FIX_PREFIX)
        for fix in read_fixes(pr["body"])
    }
    for arch in ("amd64", "arm64"):
        directory = report_root / f"scheduled-{arch}"
        if (directory / "sha").read_text().strip() != sha:
            raise SystemExit(f"The {arch} report does not match the scheduled deps SHA.")
        active.update(advisory for advisory, _ in findings(directory / "full.json"))
        for fix in json.loads((directory / "fixes.json").read_text()):
            if (arch, fix["id"], fix["package"]) not in covered:
                verify.append(fix)

    verify = without_covered_fixes(open_prs, verify)
    if verify:
        atoms = sorted({*FIXES.read_text().split(), *(f'{fix["package"]}>={fix["minimum"]}' for fix in verify)})
        FIXES.write_text("\n".join(atoms) + "\n")

    prune_waivers(active)
    if not git("status", "--porcelain", "--", str(FIXES), str(WAIVERS)):
        return

    diff = git("diff", "--", str(FIXES), str(WAIVERS))
    branch = FIX_PREFIX + hashlib.sha256(diff.encode()).hexdigest()[:16]
    for pr in open_prs:
        if pr["head"]["ref"] == branch:
            return

    paths = [str(FIXES)]
    if WAIVERS.exists():
        paths.append(str(WAIVERS))
    git("add", "-u", "--", *paths)
    git("commit", "-m", "Update Alpine security fixes")
    git("push", "origin", f"HEAD:refs/heads/{branch}")
    body = "Verify the released Alpine fixes by scanning the proposed image on each affected platform."
    if verify:
        body += "\n\n" + "\n".join(
            f'- {fix["id"]} on linux/{fix["arch"]}: `{fix["package"]}` ≥ `{fix["minimum"]}`'
            for fix in verify
        )
    body += "\n\n<!-- alpine-fixes\n" + json.dumps(verify) + "\n-->"
    pr = api("pulls", "POST", {"head": branch, "base": "deps", "title": "Update Alpine security fixes", "body": body})
    scan_pr(pr["number"])


if __name__ == "__main__":
    if sys.argv[1] == "merge":
        merge_after_scan(Path(sys.argv[2]))
    else:
        schedule(Path(sys.argv[2]), sys.argv[3])
