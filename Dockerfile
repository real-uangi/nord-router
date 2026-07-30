FROM ubuntu:24.04

WORKDIR /nord-router

ENV DEBIAN_FRONTEND=noninteractive
ENV NORDVPN_CONNECT=''
ENV LOCAL_NETS='10.0.0.0/8,172.16.0.0/12,192.168.0.0/16'
ENV NORDVPN_DNS='1.1.1.1 8.8.8.8'
ENV DANTE_LOG_MODE=errors

RUN set -eux; \
    apt-get update; \
    apt-get install -y --no-install-recommends \
        apt-transport-https \
        ca-certificates \
        curl \
        dante-server \
        iproute2 \
        nftables \
        xz-utils; \
    curl -fsSL -o /etc/apt/trusted.gpg.d/nordvpn_public.asc \
        https://repo.nordvpn.com/gpg/nordvpn_public.asc; \
    echo "deb https://repo.nordvpn.com/deb/nordvpn/debian stable main" \
        > /etc/apt/sources.list.d/nordvpn.list; \
    apt-get update; \
    apt-get install -y --no-install-recommends nordvpn; \
    apt-get clean; \
    rm -rf /var/lib/apt/lists/*

ARG TARGETARCH
ARG S6_OVERLAY_VERSION=3.2.1.0

RUN set -eux; \
    BUILD_ARCH="${TARGETARCH:-$(dpkg --print-architecture)}"; \
    case "${BUILD_ARCH}" in \
      amd64|x86_64) S6_ARCH="x86_64" ;; \
      arm64|aarch64) S6_ARCH="aarch64" ;; \
      *) echo "Unsupported TARGETARCH: ${BUILD_ARCH}" >&2; exit 1 ;; \
    esac; \
    curl -fsSL -o /tmp/s6-overlay-noarch.tar.xz \
        "https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-noarch.tar.xz"; \
    curl -fsSL -o "/tmp/s6-overlay-${S6_ARCH}.tar.xz" \
        "https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-${S6_ARCH}.tar.xz"; \
    curl -fsSL -o /tmp/s6-overlay-symlinks-noarch.tar.xz \
        "https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-symlinks-noarch.tar.xz"; \
    curl -fsSL -o /tmp/s6-overlay-symlinks-arch.tar.xz \
        "https://github.com/just-containers/s6-overlay/releases/download/v${S6_OVERLAY_VERSION}/s6-overlay-symlinks-arch.tar.xz"; \
    tar -C / -Jxpf /tmp/s6-overlay-noarch.tar.xz; \
    tar -C / -Jxpf "/tmp/s6-overlay-${S6_ARCH}.tar.xz"; \
    tar -C / -Jxpf /tmp/s6-overlay-symlinks-noarch.tar.xz; \
    tar -C / -Jxpf /tmp/s6-overlay-symlinks-arch.tar.xz; \
    rm -f /tmp/s6-overlay-*.tar.xz

COPY s6-rc.d /etc/s6-overlay/s6-rc.d/
COPY danted.conf.template /etc/danted.conf.template

RUN chmod 0755 \
        /etc/s6-overlay/s6-rc.d/nordvpnd/run \
        /etc/s6-overlay/s6-rc.d/nordvpn-connect/connect.sh \
        /etc/s6-overlay/s6-rc.d/nordvpn-connect/disconnect.sh \
        /etc/s6-overlay/s6-rc.d/nordvpn-connect/down \
        /etc/s6-overlay/s6-rc.d/nordvpn-connect/up \
        /etc/s6-overlay/s6-rc.d/danted/run \
        /etc/s6-overlay/s6-rc.d/danted/start.sh

EXPOSE 1080/tcp

ENTRYPOINT ["/init"]
