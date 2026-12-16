FROM ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd
LABEL org.opencontainers.image.title="nfs-server-docker"
LABEL org.opencontainers.image.description="Lightweight NFSv4.2 server using the host Linux kernel."
LABEL org.opencontainers.image.source="https://github.com/yrmuq/nfs-server-docker"
LABEL org.opencontainers.image.licenses="GPL-3.0-or-later"

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get upgrade -y \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends nfs-kernel-server kmod tzdata \
    && rm -rf /var/lib/apt/lists/* \
    && ldd /usr/sbin/rpc.nfsd /usr/sbin/rpc.mountd /usr/sbin/exportfs >/dev/null \
    && : > /etc/exports

COPY --chmod=555 entrypoint.sh /usr/local/bin/entrypoint.sh
ENTRYPOINT ["/usr/local/bin/entrypoint.sh"]
