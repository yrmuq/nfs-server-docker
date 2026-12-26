FROM ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd AS packages
LABEL org.opencontainers.image.title="nfs-server-docker"
LABEL org.opencontainers.image.description="Lightweight NFSv4.2 server using the host Linux kernel."
LABEL org.opencontainers.image.source="https://github.com/yrmuq/nfs-server-docker"
LABEL org.opencontainers.image.licenses="GPL-3.0-or-later"

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y --no-install-recommends \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends nfs-kernel-server kmod tzdata \
    && rm -f /usr/bin/pebble \
    && rm -rf /var/lib/apt/lists/* \
    && ldd /usr/sbin/rpc.nfsd /usr/sbin/rpc.mountd /usr/sbin/exportfs >/dev/null \
    && install -d -m 0700 /var/lib/nfs/nfsdcld \
    && : > /etc/exports

COPY --chmod=444 validate-exports.awk /usr/local/bin/validate-exports.awk
COPY --chmod=555 entrypoint.sh /usr/local/bin/entrypoint.sh
HEALTHCHECK --interval=10s --timeout=3s --start-period=15s --retries=2 CMD ["/usr/local/bin/entrypoint.sh", "--healthcheck"]
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
