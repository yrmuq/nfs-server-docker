#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

image="${1:?local test image}"
title=nfs-server-docker
if [ "${MODE:-}" = dev ]; then title+=' dev'; fi
test "$(docker image inspect --format '{{ index .Config.Labels "org.opencontainers.image.title" }}' "$image")" = "$title"
test "$(docker image inspect --format '{{ index .Config.Labels "org.opencontainers.image.description" }}' "$image")" = \
    'Lightweight NFSv4.2 server using the host Linux kernel.'

root="$(mktemp -d /tmp/nfs-ci-XXXXXXXX)"
project=${root##*/}
project=${project,,}
server="$project-server"
probe="$project-probe"
export COMPOSE_DISABLE_ENV_FILE=1
compose=(docker compose --env-file /dev/null -p "$project" -f docker-compose.yml)
state_name=nfs-state
if [ "${MODE:-}" = dev ]; then
    compose+=(-f packaging/image/dev.yml)
    state_name=nfs-state-dev
    export DEV_IMAGE="$image" DEV_SHARE="$root/share" DEV_ARCHIVE="$root/archive"
fi
compose+=(-f "$root/ci.json")
test_run=(timeout -k 5 25 docker run --rm --name "$probe")

cleanup() {
    local status=$? name
    trap - EXIT INT TERM
    set +e
    if [ "$status" != 0 ]; then docker logs "$server" >&2; fi
    sudo timeout 10 umount -R "$root/client" 2>/dev/null
    for name in "$probe" "$server"; do
        if docker container inspect "$name" >/dev/null 2>&1; then
            timeout 25 docker stop "$name" >/dev/null
            timeout 10 docker rm -f "$name" >/dev/null 2>&1
        fi
    done
    if [ -s "$root/ci.json" ]; then
        timeout 40 "${compose[@]}" down --volumes || status=1
    fi
    if [ "${MODE:-}" = dev ] && [ -f "$root/stable-share/sentinel" ]; then
        test "$(cat "$root/stable-share/sentinel")" = unchanged || status=1
        test "$(ls -A "$root/stable-share")" = sentinel || status=1
        test -z "$(ls -A "$root/stable-archive")" || status=1
    fi
    local remaining
    remaining=$(docker ps -aq --filter "name=^/${project}-(server|probe)$") || status=1
    if [ -n "$remaining" ]; then echo "Test containers still present: $remaining" >&2; status=1; fi
    remaining=$(docker volume ls -q --filter "label=com.docker.compose.project=$project") || status=1
    if [ -n "$remaining" ]; then echo "Test volumes still present: $remaining" >&2; status=1; fi
    sudo timeout 10 umount -R -f "$root/client" 2>/dev/null
    # Never traverse the client tree while it or a child is still mounted.
    if awk -v dir="$root" '$5 == dir || index($5, dir "/") == 1 { exit 1 }' /proc/self/mountinfo; then
        sudo find "$root" -xdev -depth -delete || status=1
    else
        echo "Test mount still present, preserving $root" >&2
        status=1
    fi
    exit "$status"
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

mkdir "$root/share" "$root/archive" "$root/client" "$root/extra" "$root/other"
chmod 0777 "$root/share" "$root/archive"
printf '/does-not-exist 127.0.0.1(ro)\n' > "$root/extra/ignore.exports"
printf 'sample\n' > "$root/share/readable"
printf '# User-managed exports\n' > "$root/exports"

"${test_run[@]}" --network none --entrypoint /bin/sh "$image" -ec \
    'test ! -e /usr/bin/pebble && ! command -v pebble'
export SHARE="$root/share" ARCHIVE="$root/archive" ALLOWED_IP=127.0.0.1 NFS_DRY_RUN=0
SHARE_FS_ID=$(stat -f -c %i "$SHARE")
ARCHIVE_FS_ID=$(stat -f -c %i "$ARCHIVE")
export SHARE_FS_ID ARCHIVE_FS_ID
if [ "${MODE:-}" = dev ]; then
    export SHARE="$root/stable-share" ARCHIVE="$root/stable-archive"
    mkdir "$SHARE" "$ARCHIVE"
    printf 'unchanged\n' > "$SHARE/sentinel"
fi
jq -n --arg name "$server" --arg image "$image" --arg root "$root" \
    '{services:{nfs_server:{container_name:$name,image:$image,restart:"no",volumes:[
        ($root + "/exports:/etc/exports:ro"), ($root + "/extra:/etc/exports.d:ro"),
        ($root + "/other:/storage/extra:ro")]}}}' > "$root/ci.json"
config=$(NFS_DRY_RUN=1 "${compose[@]}" config --format json)
exports=$(jq -er '.services.nfs_server.environment.NFS_EXPORTS' <<<"$config")
dry=$(jq -er '.services.nfs_server.environment.NFS_DRY_RUN | select(. == "1")' <<<"$config")
test "$("${test_run[@]}" --network none --read-only --cap-drop ALL \
    -e NFS_DRY_RUN="$dry" -e NFS_EXPORTS="$exports" "$image")" = "$exports"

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

wait_ready() {
    for _ in {1..20}; do
        if docker exec "$server" /usr/local/bin/entrypoint.sh --healthcheck; then return; fi
        test "$(docker inspect -f '{{.State.Running}}' "$server")" = true
        sleep 1
    done
    return 1
}

wait_and_mount() {
    wait_ready
    for attempt in {1..15}; do
        if sudo timeout 5 mount -t nfs -o vers=4.2,proto=tcp,soft,timeo=10,retrans=1,local_lock=none \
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

expect_failure() {
    local code=$1 result status=0
    shift
    result=$("${test_run[@]}" "$@" "$image" 2>&1) || status=$?
    if [ "$status" != 1 ] || ! grep -Eq "^$code:" <<<"$result"; then
        printf 'Expected %s, got %s\n' "$code" "$result" >&2
        return 1
    fi
}

expect_failure NFS014 -e NFS_EXPORTS="$exports" -e SHARE_FS_ID=wrong --volume "$root/share":/storage
expect_failure NFS014 -e NFS_EXPORTS="$exports" -e ARCHIVE_FS_ID=wrong --volume "$root/share":/storage
expect_failure NFS013 -e NFS_EXPORTS="$exports" -e 'ALLOWED_IP=127.0.0.1 '
expect_failure NFS040 -e NFS_DRY_RUN=typo
expect_failure NFS021 -e NFS_DRY_RUN=1 -e NFS_EXPORTS='/storage *(bogus)'
expect_failure NFS011 "${common[@]}" -e NFS_EXPORTS='/missing 127.0.0.1(ro)'

"${compose[@]}" up --detach --no-build --pull never nfs_server

wait_and_mount
docker exec "$server" cat /proc/fs/nfsd/versions
docker logs "$server" 2>&1 | grep '^NFS035:.* /storage/extra'
expect_failure 'NFS01[67]' "${common[@]}" -e NFS_EXPORTS='/storage 127.0.0.1(ro,fsid=0)'
test "$(cat "$root/client/readable")" = sample
printf 'nfs write test\n' > "$root/client/writable"
test "$(cat "$root/share/writable")" = 'nfs write test'
test "$(stat -c %u:%g "$root/share/writable")" = 1000:1000
printf 'archive\n' > "$root/client/archive/writable"
test "$(cat "$root/archive/writable")" = archive
test "$(cat "$root/exports")" = '# User-managed exports'
test -s "$root/extra/ignore.exports"
state=$(docker inspect "$server" | jq -er '.[0].Mounts[] |
    select(.Type == "volume" and .Destination == "/var/lib/nfs/nfsdcld") | .Name')
test "$state" = "${project}_${state_name}"
db=/var/lib/nfs/nfsdcld/main.sqlite
docker exec "$server" sh -ec 'test -s "$1"' sh "$db"
db_inode=$(docker exec "$server" stat -c %i "$db")
timeout -k 5 60 python3 packaging/image/reclaim.py "$root" "$server"
sudo umount -R "$root/client"
docker stop "$server" >/dev/null
test "$(docker inspect -f '{{.State.ExitCode}}' "$server")" = 0
docker rm "$server" >/dev/null

printf '/storage 127.0.0.1(ro,insecure,all_squash,fsid=0)\n' > "$root/exports"
docker run --name "$server" --detach "${common[@]}" --volume "$state":/var/lib/nfs/nfsdcld "$image"
wait_and_mount
test "$(cat "$root/client/readable")" = sample
if touch "$root/client/readonly"; then exit 1; fi
test "$(docker exec "$server" stat -c %i "$db")" = "$db_inode"
sudo umount -R "$root/client"
docker stop "$server" >/dev/null
test "$(docker inspect -f '{{.State.ExitCode}}' "$server")" = 0

docker start "$server" >/dev/null
wait_and_mount
sudo umount -R "$root/client"
docker exec "$server" /usr/sbin/rpc.nfsd 0
test "$(timeout 15 docker wait "$server")" = 1
docker logs "$server" 2>&1 | grep '^NFS034:'

for daemon in mountd cld; do
    docker start "$server" >/dev/null
    wait_ready
    docker exec "$server" sh -ec '
        read -r mountd cld </run/nfs-ready
        case "$1" in mountd) kill -KILL "$mountd" ;; cld) kill -KILL "$cld" ;; esac
    ' sh "$daemon"
    test "$(timeout 20 docker wait "$server")" = 1
    if [ "$daemon" = mountd ]; then code=NFS012; else code=NFS033; fi
    docker logs "$server" 2>&1 | grep "^$code:"
done

printf '/storage 127.0.0.2(ro,insecure,all_squash,fsid=0)\n' > "$root/exports"
docker start "$server" >/dev/null
wait_ready
if denied=$(LC_ALL=C sudo timeout 15 mount -t nfs -o vers=4.2,proto=tcp,retry=0 \
        127.0.0.1:/ "$root/client" 2>&1); then
    echo "Unexpected mount from excluded client" >&2
    exit 1
fi
grep -Ei 'access denied|permission denied|operation not permitted' <<<"$denied"
docker stop "$server" >/dev/null
test "$(docker inspect -f '{{.State.ExitCode}}' "$server")" = 0
