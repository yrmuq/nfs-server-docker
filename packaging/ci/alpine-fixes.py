#!/usr/bin/env python3
# SPDX-License-Identifier: GPL-3.0-or-later

import json
import re
import subprocess
import sys
from pathlib import Path

report = Path(sys.argv[1])
arch = sys.argv[2]
source = json.loads((report / "gate.json").read_text())
candidates = []

# Trivy applies the waivers. apk verifies each candidate against the actual platform repositories.
for target in source.get("Results", []):
    if target.get("Type") != "alpine":
        continue
    for finding in target.get("Vulnerabilities", []):
        name = finding["PkgName"]
        if not re.fullmatch(r"[a-zA-Z0-9][a-zA-Z0-9+_.-]*", name):
            continue
        for fixed in finding.get("FixedVersion", "").split(","):
            fixed = fixed.strip()
            if re.fullmatch(r"[0-9][a-zA-Z0-9._+~-]*", fixed):
                candidates.append({
                    "arch": arch,
                    "id": finding["VulnerabilityID"],
                    "package": name,
                    "minimum": fixed,
                })

atoms = sorted({f'{item["package"]}>={item["minimum"]}' for item in candidates})
available = set()
if atoms:
    result = subprocess.run(
        [
            "docker", "run", "--rm", "--entrypoint", "/bin/sh", "nfs-server:scan",
            "-ec", """
              apk update >&2
              for atom do
                  if apk add --simulate --upgrade "$atom" >&2; then
                      printf '%s\n' "$atom"
                  fi
              done
            """, "verify-fixes", *atoms,
        ],
        stdout=subprocess.PIPE, text=True, check=True,
    )
    available = set(result.stdout.splitlines())

verified = [
    item for item in candidates if f'{item["package"]}>={item["minimum"]}' in available
]
(report / "fixes.json").write_text(json.dumps(verified, indent=2) + "\n")
