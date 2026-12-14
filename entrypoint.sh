#!/bin/sh
# Copyright (C) 2026 yrmuq
# SPDX-License-Identifier: GPL-3.0-or-later

set -eu

fail() {
    printf '%s: %s\n' "$1" "$2" >&2
    exit 1
}

exports_text() {
    printf '%s\n' "$1" | awk '
        {
            gsub(/\\n/, "\n")
            n = split($0, lines, "\n")
            for (i = 1; i <= n; i++) {
                if (lines[i] !~ /^[[:space:]]*$/) {
                    print lines[i]
                }
            }
        }
    '
}

has_exports() {
    grep -Eq '^[[:space:]]*[^[:space:]#]'
}

generated_exports=
exports_mounted=0
nfs_mounted=0
nfs_started=0
mountd_pid=
cleanup() {
    if [ -n "$mountd_pid" ]; then
        kill "$mountd_pid" 2>/dev/null || true
        wait "$mountd_pid" 2>/dev/null || true
    fi
    if [ "$nfs_started" = 1 ]; then
        /usr/sbin/exportfs -au 2>/dev/null || true
        /usr/sbin/rpc.nfsd 0 || true
    fi
    if [ "$nfs_mounted" = 1 ]; then umount /proc/fs/nfsd || true; fi
    if [ "$exports_mounted" = 1 ]; then umount /etc/exports || true; fi
    if [ -n "$generated_exports" ]; then rm -f "$generated_exports"; fi
}

use_env=0
if [ -n "${NFS_EXPORTS:-}" ] || [ "${NFS_DRY_RUN:-}" = 1 ]; then
    text=$(exports_text "${NFS_EXPORTS:-}") ||
        fail NFS001 "Cannot parse NFS_EXPORTS."
    { [ -n "$text" ] && printf '%s\n' "$text" | has_exports; } ||
        fail NFS002 "NFS_EXPORTS contains no exports."
    use_env=1
fi

if [ "${NFS_DRY_RUN:-}" = 1 ]; then
    printf '%s\n' "$text"
    exit 0
fi

trap cleanup EXIT
trap 'exit 0' TERM INT

if [ "$use_env" = 1 ]; then
    generated_exports=$(mktemp /run/nfs-exports.XXXXXX) ||
        fail NFS003 "Cannot create a temporary exports file in /run."
    printf '%s\n' "$text" > "$generated_exports" ||
        fail NFS004 "Cannot write the generated export list."
    mount --bind "$generated_exports" /etc/exports ||
        fail NFS005 "Cannot mount the generated export list over /etc/exports."
    exports_mounted=1
elif [ ! -s /etc/exports ] || ! has_exports < /etc/exports; then
    fail NFS006 "NFS_EXPORTS is unset and /etc/exports has no exports."
fi

modprobe nfs || fail NFS007 "Cannot load the host nfs module. Mount /lib/modules and run privileged."
modprobe nfsd || fail NFS008 "Cannot load the host nfsd module. Mount /lib/modules and run privileged."
if ! grep -Eq '^[^ ]+ /proc/fs/nfsd nfsd ' /proc/mounts; then
    mount -t nfsd nfsd /proc/fs/nfsd || fail NFS009 "Cannot mount the kernel NFS service on /proc/fs/nfsd."
    nfs_mounted=1
fi
/usr/sbin/rpc.nfsd --tcp --no-udp --port 2049 --grace-time 10 --nfs-version 4.2 --no-nfs-version 2 --no-nfs-version 3 ||
    fail NFS010 "The kernel NFS server could not start on TCP port 2049."
nfs_started=1
/usr/sbin/exportfs -r || fail NFS011 "The NFS server could not apply /etc/exports."
/usr/sbin/rpc.mountd --foreground --port 32767 --nfs-version 4.2 --no-nfs-version 2 --no-nfs-version 3 &
mountd_pid=$!
wait "$mountd_pid" || true
mountd_pid=
fail NFS012 "The NFS mount daemon stopped with an error."
