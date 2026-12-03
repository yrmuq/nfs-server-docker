#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later

import json
import os
import re
import subprocess
from datetime import datetime, timedelta, timezone
from urllib.parse import urlencode
from urllib.request import Request, urlopen

REPO = os.environ.get("GITHUB_REPOSITORY", "")
VERSION = re.compile(r"(\d+)\.(\d+)\.(\d+)")


def git(*args):
    return subprocess.check_output(["git", *args], text=True).strip()


def gh(*args):
    return subprocess.check_output(["gh", "api", *args], text=True)


def tip_at(activity, cutoff):
    for event in activity:
        if datetime.fromisoformat(event["timestamp"]) <= cutoff:
            return event["after"]
    return activity[-1]["before"]


def registry_tags():
    registry = "https://ghcr.io"
    query = urlencode({"service": "ghcr.io", "scope": f"repository:{REPO.lower()}:pull"})
    with urlopen(f"{registry}/token?{query}", timeout=20) as response:
        token = json.load(response)["token"]
    url = f"{registry}/v2/{REPO.lower()}/tags/list?n=100"
    while url:
        request = Request(url, headers={"Authorization": f"Bearer {token}"})
        with urlopen(request, timeout=20) as response:
            yield from json.load(response).get("tags") or []
            link = response.headers.get("Link", "")
            next_page = re.search(r'<(/v2/[^<>]+)>;\s*rel="next"', link)
            url = f"{registry}{next_page[1]}" if next_page else None


def main():
    run = json.loads(gh(f"repos/{REPO}/actions/runs/{os.environ['GITHUB_RUN_ID']}"))
    started = datetime.fromisoformat(run["created_at"]).astimezone(timezone.utc)
    cutoff = (started - timedelta(days=(started.weekday() - 4) % 7)).replace(
        hour=17, minute=0, second=0, microsecond=0,
    )
    if cutoff > started:
        cutoff -= timedelta(days=7)
    week = cutoff.date().isoformat()
    query = urlencode({"ref": "refs/heads/deps", "direction": "desc", "per_page": 100})
    pages = json.loads(gh("--paginate", "--slurp", f"repos/{REPO}/activity?{query}"))
    activity = [event for page in pages for event in page]
    if not activity:
        raise SystemExit("Cannot determine the deps tip at the cutoff from GitHub activity.")

    ledger = f"prerelease-ledger/{week}/"
    records = git("tag", "--list", f"{ledger}v*").splitlines()
    if len(records) > 1:
        raise SystemExit(f"Multiple prerelease allocations for {week}.")
    if records:
        version = records[0].removeprefix(ledger + "v")
        sha = git("rev-list", "-n", "1", records[0])
    else:
        sha = tip_at(activity, cutoff)
        if sha == tip_at(activity, cutoff - timedelta(days=7)) or sha == "0" * 40:
            print(f"No changes in deps during the week ending {cutoff.isoformat()}.")
            return

        major, minor, patch = map(int, VERSION.fullmatch(git("show", f"{sha}:VERSION")).groups())
        tags = git("tag", "--list").splitlines()
        published = [*tags, *registry_tags()]
        for tag in published:
            match = VERSION.fullmatch(tag.rsplit("/", 1)[-1].removeprefix("v"))
            if match:
                x, y, z = map(int, match.groups())
                if (x, y) == (major, minor):
                    patch = max(z, patch)
        version = f"{major}.{minor}.{patch + 1}"
        record = f"{ledger}v{version}"
        subprocess.run(["git", "tag", "-a", record, sha, "-m", f"Cutoff {cutoff.isoformat()}"], check=True)
        subprocess.run(["git", "push", "origin", f"refs/tags/{record}"], check=True)

    releases = json.loads(gh("--paginate", "--slurp", f"repos/{REPO}/releases?per_page=100"))
    for release in (item for page in releases for item in page):
        if release["tag_name"] == f"v{version}" and not release["draft"]:
            if not release["prerelease"] or git("rev-list", "-n", "1", f"v{version}") != sha:
                raise SystemExit(f"Release v{version} does not match the prerelease allocation.")
            print(f"v{version} was already published for {week}.")
            return

    with open(os.environ["GITHUB_OUTPUT"], "a") as out:
        print(f"sha={sha}\nversion={version}\ncutoff={cutoff.isoformat()}", file=out)


if __name__ == "__main__":
    main()
