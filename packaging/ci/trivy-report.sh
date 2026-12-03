#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

kind="${1:?scan type}"
target="${2:?scan target}"
report="${3:?report path}"
enforce="${4:?enforce blocking findings}"
scan_args=("$kind" --scanners vuln)
if [ "$kind" = image ]; then
    scan_args+=(--input "$target")
else
    scan_args+=("$target")
fi

ignore_file=/dev/null
if [ -f .trivyignore.yaml ]; then ignore_file=.trivyignore.yaml; fi
# Use Trivy's native waiver handling for gates while leaving the full scan intact.
trivy "${scan_args[@]}" --cache-dir "$RUNNER_TEMP/trivy-cache" --skip-db-update --skip-java-db-update \
    --format json --ignorefile "$ignore_file" --ignore-unfixed --output "$report/gate.json"

findings='[.Results[]? as $result | $result.Vulnerabilities[]? |
    {target: $result.Target, advisory: .VulnerabilityID, package: .PkgName,
     severity: .Severity, installed: .InstalledVersion, fixed: (.FixedVersion // "")}]'
jq -es 'length == 2 and all(.[]; type == "object" and .SchemaVersion != null)' "$report/full.json" "$report/gate.json" >/dev/null

jq -r "$findings"' as $rows |
    "### Trivy — " + .ArtifactName, "", "| Severity | Advisory | Package | Target | Installed | Fixed |",
    "| --- | --- | --- | --- | --- | --- |",
    ($rows[] | [.severity, .advisory, .package, .target, .installed, .fixed] |
     map(gsub("[\r\n|]"; " ")) | "| " + join(" | ") + " |"),
    (if ($rows | length) == 0 then "| — | — | — | — | — | — |" else empty end), ""' \
    "$report/full.json" >> "$GITHUB_STEP_SUMMARY"
jq "$findings | map(select(.severity == \"HIGH\" or .severity == \"CRITICAL\"))" \
    "$report/gate.json" > "$report/blocking.json"

if [ "$ignore_file" != /dev/null ]; then
    jq "$findings"' | map(select((.severity == "HIGH" or .severity == "CRITICAL") and .fixed != ""))' \
        "$report/full.json" > "$report/full-blocking.json"
    jq -s '.[0] - .[1]' "$report/full-blocking.json" "$report/blocking.json" > "$report/waived.json"
    if jq -e 'length > 0' "$report/waived.json" >/dev/null; then
        printf '### Waivers applied to blocking findings\n\n' >> "$GITHUB_STEP_SUMMARY"
        yq -o=json '.vulnerabilities // []' "$ignore_file" | jq -r --slurpfile waived "$report/waived.json" '
            ($waived[0] | map(.advisory) | unique) as $ids |
            .[] | select(.id as $id | $ids | index($id)) |
            "- " + .id + " (expires " + (.expired_at | tostring) + "): " + .statement' >> "$GITHUB_STEP_SUMMARY"
        printf '\n' >> "$GITHUB_STEP_SUMMARY"
    fi
fi

if [ "$enforce" = true ] && ! jq -e 'length == 0' "$report/blocking.json" >/dev/null; then
    echo "::error::Trivy found actionable HIGH or CRITICAL vulnerabilities."
    jq -r '.[] | [.advisory, .package, .target, .installed, .fixed] | @tsv' "$report/blocking.json"
    exit 1
fi
