#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

image="${1:?local test image}"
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

if ! sudo modprobe nfsd || ! sudo modprobe nfs; then
    sudo apt-get install -y "linux-modules-extra-$(uname -r)"
    sudo modprobe nfsd
    sudo modprobe nfs
fi

docker run --name "$server" --detach --privileged --network host \
    --volume /lib/modules:/lib/modules:ro \
    --volume "$root/share":/storage \
    --volume "$root/exports":/etc/exports:ro \
    -e NFS_EXPORTS='/storage 127.0.0.1(rw,sync,insecure,all_squash,fsid=0)' "$image"

for attempt in {1..15}; do
    if sudo timeout 5 mount -t nfs -o vers=4.2,proto=tcp,soft,timeo=10,retrans=1 \
        127.0.0.1:/ "$root/client"; then
        break
    fi
    if [ "$attempt" = 15 ] || [ "$(docker inspect -f '{{.State.Running}}' "$server")" != true ]; then
        docker logs "$server" >&2
        exit 1
    fi
    sleep 2
done

test "$(cat "$root/client/readable")" = sample
printf 'nfs write test\n' > "$root/client/writable"
test "$(cat "$root/share/writable")" = 'nfs write test'
test "$(cat "$root/exports")" = '# User-managed exports'
