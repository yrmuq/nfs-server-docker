FROM alpine:3.24@sha256:f59abe656b692d901e184be3445e084786602108599d2a51d229c0f5a48c71bf
LABEL org.opencontainers.image.source="https://github.com/yrmuq/nfs-server-docker"
LABEL org.opencontainers.image.licenses="GPL-3.0-or-later"

COPY packaging/alpine-fixes.txt /tmp/alpine-fixes.txt
RUN apk upgrade --no-cache \
    && apk add --no-cache nfs-utils kmod tzdata \
    && xargs -r apk add --no-cache --upgrade < /tmp/alpine-fixes.txt \
    && rm /tmp/alpine-fixes.txt \
    && ldd /usr/sbin/rpc.nfsd /usr/sbin/rpc.mountd /usr/sbin/exportfs >/dev/null \
    && : > /etc/exports

COPY --chmod=555 entrypoint.sh /usr/local/bin/entrypoint.sh
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
