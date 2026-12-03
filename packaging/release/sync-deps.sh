#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later

set -eu

sync() {
    git fetch origin main deps || return 1
    if git merge-base --is-ancestor origin/deps origin/main; then
        git push origin refs/remotes/origin/main:refs/heads/deps
        return
    fi
    if git merge-base --is-ancestor origin/main origin/deps; then
        return
    fi

    git checkout --detach origin/deps || return 1
    if ! git merge --no-ff --no-commit origin/main; then
        if git diff --name-only --diff-filter=U | grep -v -x VERSION | grep -q .; then
            echo "main and deps conflict outside VERSION" >&2
            git merge --abort || return 2
            return 2
        fi
    fi
    git restore --source=origin/main --staged --worktree VERSION || return 2
    git commit -m "Merge branch 'main' into deps" || return 2
    git push origin HEAD:refs/heads/deps
}

# A dependency can merge while the sync job is running.
result=0
sync || result=$?
case "$result" in
    0) ;;
    2) exit 2 ;;
    *) sync ;;
esac
