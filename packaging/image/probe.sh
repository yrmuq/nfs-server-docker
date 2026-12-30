#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

image="${1:?verified image reference}"
[[ $image =~ ^ghcr\.io/yrmuq/nfs-server-docker@sha256:[0-9a-f]{64}$ ]] || exit 2
if [[ ${2:-} != --timed ]]; then
    # Reserve time for cleanup before the recovery job's 240-second deadline.
    exec timeout -k 45 185 bash "$0" "$image" --timed
fi

packages=()
if ! command -v mount.nfs >/dev/null; then packages+=(nfs-common); fi
if ! sudo modprobe nfsd || ! sudo modprobe nfs; then
    packages+=("linux-modules-extra-$(uname -r)")
fi
if ((${#packages[@]})); then
    sudo apt-get update -qq
    sudo apt-get install -y --no-install-recommends "${packages[@]}"
fi
sudo modprobe nfsd
sudo modprobe nfs
command -v mount.nfs >/dev/null
listeners=$(ss -H -lntu 'sport = :2049 or sport = :32767')
[[ -z $listeners ]] || { echo "NFS ports already in use" >&2; exit 2; }

root=$(mktemp -d /tmp/nfs-recovery-XXXXXXXXXXXX)
server=${root##*/}
label="nfs.recovery=$server"
cid=
verdict=2

cleanup() {
    trap - EXIT
    trap '' TERM INT
    set +e
    local id remaining
    sudo timeout -k 1 4 umount "$root/client" 2>/dev/null
    id=${cid:-}
    if [[ -z $id ]]; then
        id=$(timeout -k 1 4 docker ps -aq --no-trunc --filter "label=$label") || verdict=2
    fi
    if [[ -n $id ]]; then
        timeout -k 1 15 docker stop "$id" >/dev/null || verdict=2
        timeout -k 1 4 docker rm -f "$id" >/dev/null || verdict=2
    fi
    remaining=$(timeout -k 1 4 docker ps -aq --filter "label=$label") || verdict=2
    if [[ -n $remaining ]]; then
        echo "Recovery container still present: $remaining" >&2
        verdict=2
    fi
    sudo timeout -k 1 4 umount -f "$root/client" 2>/dev/null
    if awk -v dir="$root" '$5 == dir || index($5, dir "/") == 1 { exit 1 }' /proc/self/mountinfo; then
        if [[ -f $root/share/sample ]]; then unlink "$root/share/sample" || verdict=2; fi
        rmdir "$root/share" "$root/client" "$root" || verdict=2
    else
        echo "Recovery mount still present, preserving $root" >&2
        verdict=2
    fi
    exit "$verdict"
}
trap cleanup EXIT
trap 'verdict=2; exit 2' TERM INT

mkdir "$root/share" "$root/client"
chmod 0755 "$root/share"
printf '%s\n' "$server" > "$root/share/sample"
chmod 0644 "$root/share/sample"
cid=$(docker run --detach --pull never --name "$server" --label "$label" \
    --privileged --network host --volume /lib/modules:/lib/modules:ro \
    --volume "$root/share":/storage:ro \
    -e 'NFS_EXPORTS=/storage 127.0.0.1(ro,insecure,all_squash,fsid=0)' "$image")

check_running() {
    local state logs code
    state=$(docker inspect -f '{{json .State}}' "$cid")
    if jq -e '.Status == "running"' <<<"$state" >/dev/null; then return; fi
    code=$(jq -er 'select(.Status == "exited" and .OOMKilled == false and .Error == "") | .ExitCode' <<<"$state")
    logs=$(docker logs "$cid" 2>&1)
    printf 'Server exited during startup with status %s\n%s\n' "$code" "$logs" >&2
    # A host, dependency, configuration or cleanup problem cannot justify withdrawal.
    awk 'NF && !/^NFS0(12|33):/ {exit 1}' <<<"$logs"
    case "$code" in
        0|134|139) verdict=42 ;;
        1) if grep -Eq '^NFS0(12|33):' <<<"$logs"; then verdict=42; fi ;;
    esac
    exit "$verdict"
}

for attempt in {1..15}; do
    check_running
    if sudo timeout -k 1 5 mount -t nfs -o ro,vers=4.2,proto=tcp,soft,timeo=10,retrans=1,retry=0 \
            127.0.0.1:/ "$root/client"; then
        sample=$(timeout -k 1 10 cat "$root/client/sample")
        test "$sample" = "$server"
        check_running
        docker exec "$cid" /usr/local/bin/entrypoint.sh --healthcheck
        sudo timeout -k 1 8 umount "$root/client"
        docker stop "$cid" >/dev/null
        test "$(docker inspect -f '{{.State.ExitCode}}' "$cid")" = 0
        verdict=0
        cleanup
    fi
    check_running
    if ((attempt < 15)); then sleep 2; fi
done
echo "Could not mount the recovery share" >&2
exit 2
