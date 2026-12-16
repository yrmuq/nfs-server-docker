#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

image="${1:?local test image}"
test "$(docker image inspect --format '{{ index .Config.Labels "org.opencontainers.image.title" }}' "$image")" = 'nfs-server-docker'
test "$(docker image inspect --format '{{ index .Config.Labels "org.opencontainers.image.description" }}' "$image")" = \
    'Lightweight NFSv4.2 server using the host Linux kernel.'

root="$(mktemp -d)"
server=nfs-server-ci
cleanup() {
    sudo umount "$root/client" 2>/dev/null || true
    docker rm -f "$server" >/dev/null 2>&1 || true
    sudo rm -rf "$root"
}
trap cleanup EXIT

mkdir "$root/share" "$root/client"
chmod 0777 "$root/share"
printf 'sample\n' > "$root/share/readable"
printf '# User-managed exports\n' > "$root/exports"

test "$(docker run --rm -e NFS_DRY_RUN=1 -e NFS_EXPORTS='/storage *(rw,fsid=0)' "$image")" = '/storage *(rw,fsid=0)'

if ! command -v mount.nfs >/dev/null 2>&1; then
    sudo apt-get update -qq
    sudo apt-get install -y --no-install-recommends nfs-common
fi

if ! sudo modprobe nfsd || ! sudo modprobe nfs; then
    sudo apt-get update -qq
    sudo apt-get install -y --no-install-recommends "linux-modules-extra-$(uname -r)"
    sudo modprobe nfsd
    sudo modprobe nfs
fi

wait_and_mount() {
    for attempt in {1..15}; do
        if sudo timeout 5 mount -t nfs -o vers=4.2,proto=tcp,soft,timeo=10,retrans=1 \
            127.0.0.1:/ "$root/client"; then
            return 0
        fi
        if [ "$attempt" = 15 ] || [ "$(docker inspect -f '{{.State.Running}}' "$server")" != true ]; then
            docker logs "$server" >&2
            return 1
        fi
        sleep 2
    done
}

docker run --name "$server" --detach --privileged --network host \
    --volume /lib/modules:/lib/modules:ro \
    --volume "$root/share":/storage \
    --volume "$root/exports":/etc/exports:ro \
    -e NFS_EXPORTS='/storage 127.0.0.1(rw,sync,insecure,all_squash,fsid=0)' "$image"

wait_and_mount
test "$(cat "$root/client/readable")" = sample
printf 'nfs write test\n' > "$root/client/writable"
test "$(cat "$root/share/writable")" = 'nfs write test'
test "$(cat "$root/exports")" = '# User-managed exports'
sudo umount "$root/client"
docker stop "$server" >/dev/null
test "$(docker inspect -f '{{.State.ExitCode}}' "$server")" = 0
docker rm "$server" >/dev/null

printf '/storage 127.0.0.1(ro,insecure,all_squash,fsid=0)\n' > "$root/exports"
docker run --name "$server" --detach --privileged --network host \
    --volume /lib/modules:/lib/modules:ro \
    --volume "$root/share":/storage \
    --volume "$root/exports":/etc/exports:ro \
    "$image"

wait_and_mount
test "$(cat "$root/client/readable")" = sample
sudo umount "$root/client"
docker stop "$server" >/dev/null
test "$(docker inspect -f '{{.State.ExitCode}}' "$server")" = 0
