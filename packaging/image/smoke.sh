#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

image="${1:?local test image}"
docker run --rm --network none --entrypoint /bin/sh "$image" -ec \
    'test ! -e /usr/bin/pebble && ! command -v pebble'
test "$(docker image inspect --format '{{ index .Config.Labels "org.opencontainers.image.title" }}' "$image")" = 'nfs-server-docker'
test "$(docker image inspect --format '{{ index .Config.Labels "org.opencontainers.image.description" }}' "$image")" = \
    'Lightweight NFSv4.2 server using the host Linux kernel.'

root="$(mktemp -d)"
server="nfs-server-ci-${root##*/}"
cleanup() {
    if [ "$?" != 0 ]; then docker logs "$server" >&2 || true; fi
    if mountpoint -q "$root/client"; then sudo umount "$root/client" || return 1; fi
    docker stop "$server" >/dev/null 2>&1 || true
    docker rm -f "$server" >/dev/null 2>&1 || true
    sudo rm -rf "$root"
}
trap cleanup EXIT

mkdir "$root/share" "$root/archive" "$root/client" "$root/extra"
sudo install -d -m 0700 "$root/state"
chmod 0777 "$root/share" "$root/archive"
printf '/does-not-exist 127.0.0.1(ro)\n' > "$root/extra/ignore.exports"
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

common=(--privileged --network host --volume /lib/modules:/lib/modules:ro
    --volume "$root/share":/storage --volume "$root/exports":/etc/exports:ro)
state=(--volume "$root/state":/var/lib/nfs/nfsdcld)
export SHARE="$root/share" ARCHIVE="$root/archive" ALLOWED_IP=127.0.0.1
exports=$(docker compose --env-file .env.example config --format json |
    jq -er '.services.nfs_server.environment.NFS_EXPORTS')

expect_failure() {
    local code=$1 result
    shift
    if result=$(timeout 20 docker run --rm "$@" "$image" 2>&1) || ! grep -Eq "^$code:" <<<"$result"; then
        printf 'Expected %s, got %s\n' "$code" "$result" >&2
        return 1
    fi
}

expect_failure NFS014 -e NFS_EXPORTS="$exports" -e SHARE_FS_ID=wrong --volume "$root/share":/storage
expect_failure NFS013 -e NFS_EXPORTS="$exports" -e 'ALLOWED_IP=127.0.0.1 '
expect_failure NFS021 -e NFS_DRY_RUN=1 -e NFS_EXPORTS='/storage *(bogus)'
expect_failure NFS011 "${common[@]}" -e NFS_EXPORTS='/missing 127.0.0.1(ro)'

docker run --name "$server" --detach "${common[@]}" "${state[@]}" \
    --volume "$root/archive":/storage/archive --volume "$root/extra":/etc/exports.d:ro \
    -e ALLOWED_IP -e SHARE_FS_ID="$(stat -f -c %i "$root/share")" \
    -e ARCHIVE_FS_ID="$(stat -f -c %i "$root/archive")" -e NFS_EXPORTS="$exports" "$image"

wait_and_mount
docker exec "$server" /usr/local/bin/entrypoint.sh --healthcheck
docker exec "$server" cat /proc/fs/nfsd/versions
expect_failure 'NFS01[67]' "${common[@]}" -e NFS_EXPORTS='/storage 127.0.0.1(ro,fsid=0)'
test "$(cat "$root/client/readable")" = sample
printf 'nfs write test\n' > "$root/client/writable"
test "$(cat "$root/share/writable")" = 'nfs write test'
test "$(stat -c %u:%g "$root/share/writable")" = 1000:1000
printf 'archive\n' > "$root/client/archive/writable"
test "$(cat "$root/archive/writable")" = archive
test "$(cat "$root/exports")" = '# User-managed exports'
test -s "$root/extra/ignore.exports"
sudo test -s "$root/state/main.sqlite"
db_inode=$(sudo stat -c %i "$root/state/main.sqlite")
sudo umount "$root/client"
docker stop "$server" >/dev/null
test "$(docker inspect -f '{{.State.ExitCode}}' "$server")" = 0
docker rm "$server" >/dev/null

printf '/storage 127.0.0.1(ro,insecure,all_squash,fsid=0)\n' > "$root/exports"
docker run --name "$server" --detach "${common[@]}" "${state[@]}" "$image"
wait_and_mount
test "$(cat "$root/client/readable")" = sample
if touch "$root/client/readonly"; then exit 1; fi
test "$(sudo stat -c %i "$root/state/main.sqlite")" = "$db_inode"
sudo umount "$root/client"
docker stop "$server" >/dev/null
test "$(docker inspect -f '{{.State.ExitCode}}' "$server")" = 0

docker start "$server" >/dev/null
wait_and_mount
sudo umount "$root/client"
docker exec "$server" /usr/sbin/rpc.nfsd 0
test "$(timeout 15 docker wait "$server")" = 1
docker logs "$server" 2>&1 | grep '^NFS034:'
