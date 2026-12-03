#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

image="${1:?registry image}"
version="${2:?version}"
revision="${3:?source revision}"
artifacts="${4:?artifact directory}"
channel="${5:?release channel}"

manifest_sources=()
for arch in amd64 arm64; do
    candidate="$artifacts/image-$arch/image.oci.tar"
    expected="$(cat "$artifacts/image-$arch/digest")"
    [[ "$expected" =~ ^sha256:[0-9a-f]{64}$ ]]
    actual="sha256:$(skopeo inspect --raw "oci-archive:$candidate" | sha256sum | cut -d' ' -f1)"
    test "$actual" = "$expected"
    skopeo copy --preserve-digests "oci-archive:$candidate" "docker://$image@$expected"
    manifest_sources+=("$image@$expected")
done

if [ "$channel" = dev ]; then
    target="$image:$revision"
else
    target="$image:$version"
fi
docker buildx imagetools create --tag "$target" "${manifest_sources[@]}"
digest="sha256:$(skopeo inspect --raw "docker://$target" | sha256sum | cut -d' ' -f1)"

docker logout ghcr.io
skopeo inspect --raw "docker://$image@$digest" | jq -e \
    --arg amd64 "${manifest_sources[0]##*@}" --arg arm64 "${manifest_sources[1]##*@}" '
    [.manifests[] | [.platform.os, .platform.architecture, .digest]] | sort ==
      ([["linux","amd64",$amd64],["linux","arm64",$arm64]] | sort)' >/dev/null

for source in "${manifest_sources[@]}"; do
    skopeo inspect --config "docker://$source" | jq -e \
        --arg repo "$GITHUB_SERVER_URL/$GITHUB_REPOSITORY" --arg revision "$revision" --arg version "$version" '
        .config.Labels | .["org.opencontainers.image.source"] == $repo
        and .["org.opencontainers.image.revision"] == $revision
        and .["org.opencontainers.image.licenses"] == "GPL-3.0-or-later"
        and .["org.opencontainers.image.version"] == $version' >/dev/null
done

printf 'digest=%s\n' "$digest" >> "$GITHUB_OUTPUT"
