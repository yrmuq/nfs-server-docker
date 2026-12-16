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
                if (lines[i] !~ /^[[:space:]]*$/) print lines[i]
            }
        }
    '
}

has_exports() {
    grep -Eq '^[[:space:]]*[^[:space:]#]'
}

valid_address() {
    case "$1" in
        ''|*[!0-9a-fA-F:.]*) return 1 ;;
        *:*) getent -A -s files ahosts "$1" >/dev/null ;;
        *) printf '%s\n' "$1" | awk -F '[.]' '
            NF != 4 { exit 1 }
            { for (i=1; i<=4; i++) if ($i !~ /^(0|[1-9][0-9]?[0-9]?)$/ || $i > 255) exit 1 }
        ' ;;
    esac
}

check_disk() {
    [ -n "$2" ] || return 0
    current=$(stat -f -c %i "$1") && [ "$current" = "$2" ] ||
        fail NFS014 "Unexpected filesystem at $1. Check the host mount and filesystem ID."
}

running() {
    read -r count < /proc/fs/nfsd/threads && [ "$count" -gt 0 ]
}

if [ "${1:-}" = --healthcheck ]; then
    running && test -f /run/nfs-ready
    exit $?
fi

if [ "${ALLOWED_IP+x}" = x ]; then
    valid_address "$ALLOWED_IP" || fail NFS013 "ALLOWED_IP must be one IPv4 or IPv6 address."
fi

use_env=0
if [ -n "${NFS_EXPORTS:-}" ] || [ "${NFS_DRY_RUN:-}" = 1 ]; then
    text=$(exports_text "${NFS_EXPORTS:-}") ||
        fail NFS001 "Cannot parse NFS_EXPORTS."
    { [ -n "$text" ] && printf '%s\n' "$text" | has_exports; } ||
        fail NFS002 "NFS_EXPORTS contains no exports."
    use_env=1
fi

if [ "${NFS_DRY_RUN:-}" = 1 ]; then
    printf '%s\n' "$text" | awk -f "$(dirname "$0")/validate-exports.awk"
    printf '%s\n' "$text"
    exit 0
fi

check_disk /storage "${SHARE_FS_ID:-}"
check_disk /storage/archive "${ARCHIVE_FS_ID:-}"

generated_exports=
exports_mounted=0
extras_mounted=0
nfs_mounted=0
pipe_mounted=0
nfs_started=0
exports_applied=0
mountd_pid=
cld_pid=
pipefs=/var/lib/nfs/rpc_pipefs
state=/var/lib/nfs/nfsdcld

cleanup_error() {
    printf '%s: %s\n' "$1" "$2" >&2
    status=1
}

stop_daemon() {
    [ -n "$1" ] || return 0
    if kill -0 "$1" 2>/dev/null; then
        kill "$1" || cleanup_error "$2" "Cannot stop $3."
    fi
    wait "$1" 2>/dev/null || [ "$?" = 143 ] || cleanup_error "$2" "$3 failed during shutdown."
}

cleanup() {
    status=$?
    trap - EXIT
    trap '' TERM INT
    rm -f /run/nfs-ready || cleanup_error NFS031 "Cannot remove readiness flag."
    stop_daemon "$mountd_pid" NFS022 rpc.mountd
    if [ "$exports_applied" = 1 ]; then
        /usr/sbin/exportfs -au || cleanup_error NFS023 "Cannot revoke exports."
    fi
    if [ "$nfs_started" = 1 ]; then
        /usr/sbin/rpc.nfsd 0 && read -r count < /proc/fs/nfsd/threads && [ "$count" = 0 ] ||
            cleanup_error NFS024 "Kernel NFS threads did not stop cleanly."
    fi
    stop_daemon "$cld_pid" NFS025 nfsdcld
    if [ "$pipe_mounted" = 1 ]; then
        umount "$pipefs" || cleanup_error NFS026 "Cannot unmount rpc_pipefs."
    fi
    exec 9<&-
    if [ "$nfs_mounted" = 1 ]; then
        umount /proc/fs/nfsd || cleanup_error NFS027 "Cannot unmount nfsd."
    fi
    if [ "$extras_mounted" = 1 ]; then
        umount /etc/exports.d || cleanup_error NFS028 "Cannot unmount /etc/exports.d."
    fi
    if [ "$exports_mounted" = 1 ]; then
        umount /etc/exports || cleanup_error NFS029 "Cannot unmount /etc/exports."
    fi
    if [ -n "$generated_exports" ]; then
        rm -f "$generated_exports" || cleanup_error NFS030 "Cannot remove temporary exports."
    fi
    exit "$status"
}

trap cleanup EXIT
# Finish recording ownership before a pending stop can trigger cleanup.
stopping=0
trap 'stopping=1' TERM INT
rm -f /run/nfs-ready || fail NFS031 "Cannot remove readiness flag."
if [ "$use_env" = 1 ]; then
    generated_exports=$(mktemp /run/nfs-exports.XXXXXX) ||
        fail NFS003 "Cannot create a temporary exports file in /run."
    printf '%s\n' "$text" > "$generated_exports" ||
        fail NFS004 "Cannot write the generated export list."
    mount --bind "$generated_exports" /etc/exports ||
        fail NFS005 "Cannot mount the generated export list over /etc/exports."
    exports_mounted=1
    if [ -d /etc/exports.d ]; then
        mount -t tmpfs -o ro,nosuid,nodev,noexec tmpfs /etc/exports.d ||
            fail NFS015 "Cannot isolate /etc/exports.d."
        extras_mounted=1
    fi
elif [ ! -s /etc/exports ] || ! has_exports < /etc/exports; then
    fail NFS006 "NFS_EXPORTS is unset and /etc/exports has no exports."
fi

modprobe nfs || fail NFS007 "Cannot load the host nfs module. Mount /lib/modules and run privileged."
modprobe nfsd || fail NFS008 "Cannot load the host nfsd module. Mount /lib/modules and run privileged."
if ! grep -Eq '^[^ ]+ /proc/fs/nfsd nfsd ' /proc/mounts; then
    mount -t nfsd nfsd /proc/fs/nfsd || fail NFS009 "Cannot mount the kernel NFS service on /proc/fs/nfsd."
    nfs_mounted=1
fi

# Serialize containers sharing the same kernel NFS service.
exec 9</proc/fs/nfsd
flock -n 9 || fail NFS016 "Another container owns the kernel NFS service."
idle_server() {
    read -r count < /proc/fs/nfsd/threads && [ "$count" = 0 ] ||
        fail NFS017 "Cannot confirm that the host NFS server is idle."
}
idle_server

mkdir -p "$pipefs" "$state" || fail NFS018 "Cannot prepare NFS client tracking directories."
if ! grep -Eq "^[^ ]+ $pipefs rpc_pipefs " /proc/mounts; then
    mount -t rpc_pipefs rpc_pipefs "$pipefs" || fail NFS019 "Cannot mount rpc_pipefs."
    pipe_mounted=1
fi
/usr/sbin/nfsdcld -F -p "$pipefs" -s "$state" &
cld_pid=$!

/usr/sbin/exportfs -r || fail NFS011 "The NFS server could not apply /etc/exports."
exports_applied=1
[ "$stopping" = 0 ] || exit 0
idle_server
/usr/sbin/rpc.nfsd --tcp --no-udp --port 2049 --grace-time 10 --nfs-version 4.2 \
    --no-nfs-version 4.0 --no-nfs-version 4.1 --no-nfs-version 3 ||
    fail NFS010 "The kernel NFS server could not start on TCP port 2049."
nfs_started=1
trap 'exit 0' TERM INT
[ "$stopping" = 0 ] || exit 0
versions=$(cat /proc/fs/nfsd/versions) || fail NFS020 "Cannot read kernel NFS versions."
case " $versions " in
    *" +2 "*|*" +3 "*|*" +4.0 "*|*" +4.1 "*) fail NFS020 "Unexpected NFS versions: $versions" ;;
esac
case " $versions " in
    *" -4.0 "*" +4.2 "*) ;;
    *) fail NFS020 "Expected only NFSv4.2: $versions" ;;
esac

/usr/sbin/rpc.mountd --foreground --port 32767 --nfs-version 4.2 --no-nfs-version 2 --no-nfs-version 3 &
mountd_pid=$!
touch /run/nfs-ready || fail NFS032 "Cannot set readiness flag."
while :; do
    kill -0 "$mountd_pid" 2>/dev/null || fail NFS012 "The NFS mount daemon stopped."
    kill -0 "$cld_pid" 2>/dev/null || fail NFS033 "The NFS client tracking daemon stopped."
    if ! running; then
        nfs_started=0
        fail NFS034 "Kernel NFS threads stopped."
    fi
    sleep 2 9<&- &
    wait "$!"
done
