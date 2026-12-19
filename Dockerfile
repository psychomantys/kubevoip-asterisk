# syntax=docker/dockerfile:1
FROM debian:trixie-slim AS builder
ARG TARGETARCH
ARG ASTERISK_VERSION=22.12.0
ARG ASTERISK_SHA256=f8b2ba98aac6c4ff3376bc0a2868bea6ed577ca684efb7ec739ae6e8ce6e35e2
ENV CCACHE_DIR=/root/.ccache
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean \
 && echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' > /etc/apt/apt.conf.d/keep-cache \
 && echo 'Acquire::Retries "5";' > /etc/apt/apt.conf.d/retries \
 && apt-get update && apt-get install -y --no-install-recommends \
    build-essential ca-certificates ccache curl libcurl4-openssl-dev libedit-dev libjansson-dev libsqlite3-dev \
    libopus-dev libpq-dev libsrtp2-dev libssl-dev libxml2-dev libxslt1-dev pkg-config unixodbc-dev uuid-dev
WORKDIR /src
RUN --mount=type=cache,target=/cache/downloads \
    tarball="/cache/downloads/asterisk-${ASTERISK_VERSION}.tar.gz" \
 && if [ ! -f "${tarball}" ]; then \
      curl -fsSL --retry 5 --retry-all-errors -o "${tarball}.tmp" "https://downloads.asterisk.org/pub/telephony/asterisk/releases/asterisk-${ASTERISK_VERSION}.tar.gz" \
      && mv "${tarball}.tmp" "${tarball}"; \
    fi \
 && echo "${ASTERISK_SHA256}  ${tarball}" | sha256sum -c - \
 && tar -xzf "${tarball}"
WORKDIR /src/asterisk-${ASTERISK_VERSION}
ARG ASTERISK_OPUS_SHA=a959f072d3f364be983dd27e6e250b038aaef747
RUN curl -fsSL --retry 5 --retry-all-errors -o codecs/codec_opus_open_source.c "https://raw.githubusercontent.com/traud/asterisk-opus/${ASTERISK_OPUS_SHA}/codecs/codec_opus_open_source.c" \
 && curl -fsSL --retry 5 --retry-all-errors -o codecs/ex_opus.h "https://raw.githubusercontent.com/traud/asterisk-opus/${ASTERISK_OPUS_SHA}/codecs/ex_opus.h"
RUN --mount=type=cache,id=ccache-${TARGETARCH},target=/root/.ccache \
    --mount=type=cache,target=/cache/externals \
    CC="ccache gcc" ./configure --prefix=/usr --sysconfdir=/etc --localstatedir=/var --with-pjproject-bundled \
    --with-externals-cache=/cache/externals --with-sounds-cache=/cache/externals \
 && make menuselect.makeopts \
 && menuselect/menuselect --disable-all \
    --enable CORE-SOUNDS-EN-ALAW \
    --enable CORE-SOUNDS-EN-ULAW \
    --enable app_audiosocket --enable app_dial --enable app_echo --enable app_exec --enable app_playback --enable app_verbose --enable app_voicemail_odbc \
    --enable chan_audiosocket --enable chan_pjsip --enable codec_alaw --enable codec_ulaw --enable format_pcm --enable format_wav \
    --enable func_callerid --enable func_curl --enable func_cut --enable func_env --enable func_json --enable func_uuid --enable pbx_config --enable res_pjproject --enable res_pjsip --enable res_pjsip_authenticator_digest \
    --enable res_pjsip_endpoint_identifier_ip --enable res_pjsip_endpoint_identifier_user --enable res_pjsip_header_funcs --enable res_pjsip_mwi --enable res_pjsip_outbound_publish \
    --enable res_pjsip_pubsub --enable res_pjsip_registrar --enable res_pjsip_sdp_rtp --enable res_adsi --enable res_agi --enable res_config_odbc --enable res_odbc --enable res_rtp_asterisk --enable res_smdi \
    --enable res_audiosocket --enable res_curl --enable res_geolocation --enable res_speech --enable res_statsd \
    --enable res_srtp --enable codec_opus_open_source --enable res_format_attr_opus --enable res_pjsip_logger menuselect.makeopts \
 && make -j"$(nproc)" && make DESTDIR=/out install \
 && ccache --show-stats

FROM debian:trixie-slim
LABEL org.opencontainers.image.source="https://github.com/kubevoip/kubevoip-asterisk" \
      org.opencontainers.image.title="KubeVoIP Asterisk" \
      org.opencontainers.image.description="Asterisk runtime image for KubeVoIP" \
      org.opencontainers.image.licenses="MIT"
RUN --mount=type=cache,target=/var/cache/apt,sharing=locked \
    --mount=type=cache,target=/var/lib/apt,sharing=locked \
    rm -f /etc/apt/apt.conf.d/docker-clean \
 && echo 'Binary::apt::APT::Keep-Downloaded-Packages "true";' > /etc/apt/apt.conf.d/keep-cache \
 && echo 'Acquire::Retries "5";' > /etc/apt/apt.conf.d/retries \
 && apt-get update && apt-get install -y --no-install-recommends \
    libcurl4t64 libedit2 libjansson4 libopus0 libpq5 libsqlite3-0 libsrtp2-1 libssl3t64 libxml2 libxslt1.1 libuuid1 odbc-postgresql \
    python3-minimal python3-psycopg tini unixodbc \
 && groupadd --gid 1000 asterisk && useradd --uid 1000 --gid 1000 --home-dir /var/lib/asterisk asterisk
COPY --from=builder /out/usr/ /usr/
COPY --from=builder /out/var/lib/asterisk/ /var/lib/asterisk/
COPY kubevoip-mwi-publish /usr/local/bin/kubevoip-mwi-publish
COPY *.conf /etc/asterisk/
RUN mkdir -p /var/lib/asterisk /var/log/asterisk /var/run/asterisk /var/spool/asterisk \
 && chmod 0755 /usr/local/bin/kubevoip-mwi-publish \
 && chown -R asterisk:asterisk /etc/asterisk /var/lib/asterisk /var/log/asterisk /var/run/asterisk /var/spool/asterisk
USER 1000:1000
ENTRYPOINT ["/usr/bin/tini", "--"]
CMD ["asterisk", "-f"]
