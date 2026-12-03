#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

set -eu

source_sha=$(git rev-parse HEAD)
parents=$(git rev-list --parents -n 1 "$source_sha")
set -- $parents
if [ "$#" -ne 3 ] || [ "$(git log -1 --format=%s)" != "Merge branch 'dev'" ]; then
    echo "HEAD is not the dev merge commit."
    exit 0
fi
git merge-base --is-ancestor "$3" origin/dev

base=$(cat VERSION)
if ! printf '%s\n' "$base" | grep -Eq '^[0-9]+\.[0-9]+\.0$'; then
    echo "VERSION is not a stable X.Y.0 version: $base" >&2
    exit 1
fi
version=$(printf '%s\n' "$base" | awk -F. '{ printf "%d.%d.0\n", $1, $2 + 1 }')
if git rev-parse -q --verify "refs/tags/v$base" >/dev/null &&
    git merge-base --is-ancestor "refs/tags/v$base" HEAD; then
    git log "refs/tags/v$base..HEAD" --format='%s'
else
    git log --format='%s'
fi | sh packaging/release/notes.sh commits > notes.md || {
    printf '### Changed\n\n- Updated the published container image.\n' > notes.md
}

# Recreate the same version commit in the publication job after the image passes its gate.
stamp=$(git show -s --format=%cI "$source_sha")
export GIT_AUTHOR_DATE="$stamp" GIT_COMMITTER_DATE="$stamp"
export GIT_AUTHOR_NAME='github-actions[bot]' GIT_COMMITTER_NAME='github-actions[bot]'
export GIT_AUTHOR_EMAIL='41898282+github-actions[bot]@users.noreply.github.com'
export GIT_COMMITTER_EMAIL="$GIT_AUTHOR_EMAIL"
printf '%s\n' "$version" > VERSION
git add VERSION
git -c commit.gpgsign=false commit -m "Version $version."
printf 'version=%s\nrevision=%s\n' "$version" "$(git rev-parse HEAD)" >> "$GITHUB_OUTPUT"
