#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
set -euo pipefail
export COMPOSE_DISABLE_ENV_FILE=1
export SHARE=/tmp/nfs-share ARCHIVE=/tmp/nfs-archive ALLOWED_IP=192.0.2.1
export SHARE_FS_ID=aaa ARCHIVE_FS_ID=bbb APP_TAG=v0.5.2
compose=(docker compose --env-file /dev/null -p test -f docker-compose.yml)
config() {
    "${compose[@]}" "$@" config --format json | jq -e '.services.nfs_server'
}
unset NFS_DRY_RUN
config | jq -e '
    .environment.NFS_DRY_RUN=="0" and .environment.NFS_CHECK_STORAGE=="1" and
    .environment.SHARE_FS_ID=="aaa" and .environment.ARCHIVE_FS_ID=="bbb" and
    .network_mode=="host" and .privileged and .restart=="unless-stopped" and
    (.image|endswith(":v0.5.2")) and
    ([.volumes[]|select(.type=="bind" and .bind.create_host_path==false)|.source] |sort)==["/tmp/nfs-archive","/tmp/nfs-share"] and
    any(.volumes[]; .source=="nfs-state" and .target=="/var/lib/nfs/nfsdcld")' >/dev/null
for ip in 192.0.2.1 2001:db8::1; do
    cfg=$(NFS_DRY_RUN=1 ALLOWED_IP="$ip" config)
    jq -e --arg ip "$ip" '.environment | .NFS_DRY_RUN=="1" and .ALLOWED_IP==$ip and
        ([.NFS_EXPORTS | split("\n")[] | select(contains(" "+$ip+"(rw,"))]|length)==2' <<<"$cfg" >/dev/null
done
export DEV_IMAGE=local/test:ci DEV_SHARE=/tmp/dev-share DEV_ARCHIVE=/tmp/dev-archive
config -f packaging/image/dev.yml | jq -e '
    .container_name=="nfs_server_dev" and .image=="local/test:ci" and
    ([.volumes[].source]|sort)==["/lib/modules","/tmp/dev-archive","/tmp/dev-share","nfs-state-dev"]' >/dev/null
