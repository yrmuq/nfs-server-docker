#!/bin/sh
# Copyright (C) 2026 yrmuq
# SPDX-License-Identifier: GPL-3.0-or-later

set -eu

fail() {
    printf '%s: %s\n' "$1" "$2" >&2
    exit 1
}

exports_text() {
    printf '%s\n' "$1" | awk '{ gsub(/\\n/, "\n"); print }'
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

read_threads() {
    for attempt in 1 2 3; do
        if read -r count < /proc/fs/nfsd/threads; then
            case "$count" in
                ''|*[!0-9]*) ;;
                *) return 0 ;;
            esac
        fi
        [ "$attempt" = 3 ] || sleep 0.1
    done
    return 1
}

daemon_ready() {
    case "$1" in ''|*[!0-9]*) return 1 ;; esac
    awk -v daemon="$2" '
        $1 == "Name:" { name = ($2 == daemon) }
        $1 == "State:" { active = ($2 == "S" || $2 == "R") }
        END { exit !(name && active) }
    ' "/proc/$1/status"
}

helpers_ready() {
    daemon_ready "$mountd_pid" rpc.mountd && daemon_ready "$cld_pid" nfsdcld &&
        test -s /var/lib/nfs/nfsdcld/main.sqlite && test -s /var/lib/nfs/etab
}

check_paths() {
    if [ "${NFS_CHECK_STORAGE:-}" = 1 ]; then
        timeout -s KILL 2 stat -f /storage /storage/archive >/dev/null ||
            fail NFS037 "The shared directories are unavailable."
    fi
}

if [ "${1:-}" = --healthcheck ]; then
    read -r mountd_pid cld_pid < /run/nfs-ready &&
        read_threads && [ "$count" -gt 0 ] && helpers_ready && check_paths
    exit $?
fi

if [ "${ALLOWED_IP+x}" = x ]; then
    valid_address "$ALLOWED_IP" || fail NFS013 "ALLOWED_IP must be one IPv4 or IPv6 address."
fi

case "${NFS_DRY_RUN:-0}" in
    0|1) ;;
    *) fail NFS040 "NFS_DRY_RUN must be 0 or 1." ;;
esac
use_env=0
if [ -n "${NFS_EXPORTS:-}" ] || [ "${NFS_DRY_RUN:-}" = 1 ]; then
    text=$(exports_text "${NFS_EXPORTS:-}") ||
        fail NFS001 "Cannot parse NFS_EXPORTS."
    { [ -n "$text" ] && printf '%s\n' "$text" | has_exports; } ||
        fail NFS002 "NFS_EXPORTS contains no exports."
    # Keep blank lines until validation has reported the original line numbers.
    if [ "${NFS_DRY_RUN:-}" = 1 ]; then
        printf '%s\n' "$text" | awk -f "$(dirname "$0")/validate-exports.awk"
    fi
    text=$(printf '%s\n' "$text" | awk '/[^[:space:]]/') ||
        fail NFS001 "Cannot parse NFS_EXPORTS."
    if [ "${NFS_DRY_RUN:-}" = 1 ]; then
        printf '%s\n' "$text"
        exit 0
    fi
    use_env=1
fi

if [ "$use_env" = 0 ] && [ "${ALLOWED_IP+x}" = x ]; then
    printf '%s\n' 'NFS041: ALLOWED_IP does not restrict file-based exports. Check the client list in /etc/exports.' >&2
fi
check_disk /storage "${SHARE_FS_ID:-}"
check_disk /storage/archive "${ARCHIVE_FS_ID:-}"
check_paths
awk '$5 ~ /^\/storage\// && $5 != "/storage/archive" {
    print "NFS035: Extra mount " $5 " may inherit export permissions through crossmnt."
}' /proc/self/mountinfo >&2

generated_exports=
exports_mounted=0
extras_mounted=0
nfs_mounted=0
pipe_mounted=0
nfs_started=0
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
        attempts=20
        while kill -0 "$1" 2>/dev/null; do
            if [ "$attempts" = 0 ]; then
                cleanup_error "$2" "$3 did not stop in two seconds."
                kill -KILL "$1" 2>/dev/null || :
                return 0
            fi
            sleep 0.1
            attempts=$((attempts - 1))
        done
    fi
    wait "$1" 2>/dev/null || [ "$?" = 143 ] || cleanup_error "$2" "$3 failed during shutdown."
}

service_matches() {
    read -r grace < /proc/fs/nfsd/nfsv4gracetime && [ "$grace" = 10 ] &&
        read -r versions < /proc/fs/nfsd/versions && [ "$versions" = "$started_versions" ] &&
        awk '$1 !~ /^tcp6?$/ || $2 != 2049 { exit 1 } END { if (!NR) exit 1 }' /proc/fs/nfsd/portlist
}

cleanup() {
    status=$?
    trap - EXIT
    trap '' TERM INT
    rm -f /run/nfs-ready || cleanup_error NFS031 "Cannot remove readiness flag."
    stop_daemon "$mountd_pid" NFS022 rpc.mountd
    if [ "$nfs_started" = 1 ]; then
        if ! read_threads; then
            cleanup_error NFS036 "Cannot read NFS state. Check the host service before restarting."
        elif [ "$count" -gt 0 ]; then
            if service_matches; then
                timeout -s KILL 2 /usr/sbin/exportfs -au || cleanup_error NFS023 "Cannot revoke exports."
                timeout -s KILL 3 /usr/sbin/rpc.nfsd 0 && read_threads && [ "$count" = 0 ] ||
                    cleanup_error NFS024 "Kernel NFS threads did not stop cleanly."
            else
                cleanup_error NFS038 "NFS ownership changed or is uncertain. Leaving the host server running."
            fi
        fi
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
    read_threads && [ "$count" = 0 ] &&
        listeners=$(cat /proc/fs/nfsd/portlist) && [ -z "$listeners" ] ||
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
[ "$stopping" = 0 ] || exit 0
idle_server
/usr/sbin/rpc.nfsd --tcp --no-udp --port 2049 --grace-time 10 --nfs-version 4.2 \
    --no-nfs-version 4.0 --no-nfs-version 4.1 --no-nfs-version 3 ||
    fail NFS010 "The kernel NFS server could not start on TCP port 2049."
# rpc.nfsd can return success when a separate host service wins the race.
read -r versions < /proc/fs/nfsd/versions || fail NFS020 "Cannot read kernel NFS versions."
case " $versions " in
    *" +2 "*|*" +3 "*|*" +4.0 "*|*" +4.1 "*) fail NFS020 "Unexpected NFS versions: $versions" ;;
esac
case " $versions " in
    *" -4.0 "*" +4.2 "*) ;;
    *) fail NFS020 "Expected only NFSv4.2: $versions" ;;
esac
started_versions=$versions
service_matches || fail NFS038 "Cannot establish ownership. Check for a competing host NFS service."
nfs_started=1
trap 'exit 0' TERM INT
[ "$stopping" = 0 ] || exit 0

/usr/sbin/rpc.mountd --foreground --port 32767 --nfs-version 4.2 --no-nfs-version 2 --no-nfs-version 3 &
mountd_pid=$!
check_server() {
    read_threads || fail NFS036 "Cannot read NFS state. Check the host service before restarting."
    if [ "$count" = 0 ]; then
        nfs_started=0
        fail NFS034 "Kernel NFS threads stopped."
    fi
    kill -0 "$mountd_pid" 2>/dev/null || fail NFS012 "The NFS mount daemon stopped."
    kill -0 "$cld_pid" 2>/dev/null || fail NFS033 "The NFS client tracking daemon stopped."
}
remaining=50
until helpers_ready; do
    check_server
    [ "$remaining" -gt 0 ] || fail NFS039 "NFS helpers or export and client state are not ready."
    remaining=$((remaining - 1))
    sleep 0.1
done
check_server
printf '%s %s\n' "$mountd_pid" "$cld_pid" > /run/nfs-ready || fail NFS032 "Cannot set readiness flag."
while :; do
    sleep 2 9<&- &
    wait "$!"
    check_server
done
