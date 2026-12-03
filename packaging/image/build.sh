#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later

set -euo pipefail

arch="${1:?architecture}"
archive="${2:?OCI archive}"
case "$arch" in amd64|arm64) ;; *) echo "Unsupported image architecture: $arch" >&2; exit 1 ;; esac

docker buildx build --platform "linux/$arch" \
    --cache-from "type=gha,scope=nfs-server-$arch" \
    --cache-to "type=gha,mode=max,scope=nfs-server-$arch" \
    --provenance=false --sbom=false \
    --label "org.opencontainers.image.source=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY" \
    --label "org.opencontainers.image.revision=$IMAGE_REVISION" \
    --label "org.opencontainers.image.licenses=GPL-3.0-or-later" \
    --label "org.opencontainers.image.version=$IMAGE_VERSION" \
    --output "type=oci,oci-mediatypes=true,dest=$archive" .
