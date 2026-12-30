#!/bin/sh
# Copyright (C) 2026 yrmuq
# SPDX-License-Identifier: GPL-3.0-or-later

set -eu
cd "$(dirname "$0")/.."
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Test the production checks against ordinary files, never a host NFS service.
sed -nE '/^(fail|read_threads|daemon_ready|helpers_ready|check_paths|cleanup_error|stop_daemon|service_matches|idle_server|check_server)\(\) \{/,/^\}/p' entrypoint.sh |
    sed 's@/proc/@proc/@g; s@/var/lib/nfs/@state/@g; s@/storage@storage@g' > "$work/checks.sh"
cd "$work"
# shellcheck disable=SC1091
. ./checks.sh

expect_failure() {
    code=$1
    shift
    if result=$("$@" 2>&1) || ! printf '%s\n' "$result" | grep -q "^$code:"; then
        printf 'Expected %s, got %s\n' "$code" "$result" >&2
        exit 1
    fi
}

mkdir -p proc/fs/nfsd proc/10 proc/11 state/nfsdcld storage/archive
printf '0\n' > proc/fs/nfsd/threads
: > proc/fs/nfsd/portlist
idle_server
printf 'tcp 2049\n' > proc/fs/nfsd/portlist
expect_failure NFS017 idle_server
expect_failure NFS034 check_server
printf 'invalid\n' > proc/fs/nfsd/threads
expect_failure NFS036 check_server
mv proc/fs/nfsd/threads unavailable
expect_failure NFS036 check_server
printf '8\n' > proc/fs/nfsd/threads
: > proc/fs/nfsd/portlist
expect_failure NFS017 idle_server
printf '10\n' > proc/fs/nfsd/nfsv4gracetime
started_versions='-3 +4 -4.0 -4.1 +4.2'
printf '%s\n' "$started_versions" > proc/fs/nfsd/versions
printf 'tcp 4049\n' > proc/fs/nfsd/portlist
if service_matches; then exit 1; fi
printf 'tcp 2049\ntcp 2049\n' > proc/fs/nfsd/portlist
service_matches
printf '90\n' > proc/fs/nfsd/nfsv4gracetime
if service_matches; then exit 1; fi

export mountd_pid=10 cld_pid=11
printf 'Name: rpc.mountd\nState: S\n' > proc/10/status
printf 'Name: nfsdcld\nState: R\n' > proc/11/status
if helpers_ready; then exit 1; fi
echo state > state/nfsdcld/main.sqlite
echo exports > state/etab
helpers_ready
printf 'Name: nfsdcld\nState: T\n' > proc/11/status
if helpers_ready; then exit 1; fi
export NFS_CHECK_STORAGE=1
check_paths
rmdir storage/archive
expect_failure NFS037 check_paths

# A stuck helper must not prevent the rest of shutdown.
status=0
sleep 10 &
stop_daemon "$!" NFS022 helper
test "$status" = 0
(trap '' TERM; echo ready > started; exec sleep 10) &
pid=$!
until [ -s started ]; do
    kill -0 "$pid"
    sleep 0.01
done
stop_daemon "$pid" NFS022 helper 2>warning
test "$status" = 1
grep -q '^NFS022:' warning
wait "$pid" 2>/dev/null || test "$?" = 137
