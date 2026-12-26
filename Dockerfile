# Agents for servers behind Plulocity, one for each Call of Duty game. Built and
# published by that project: https://github.com/Ayymoss/Plulocity/tree/main/src/agents
# `:1` moves with every compatible release, so a rebuild picks up the newest.
ARG PLULOCITY_AGENTS=ghcr.io/ayymoss/plulocity-agents:1
FROM ${PLULOCITY_AGENTS} AS plulocity-agents

# DSP's client-side Steam API refuses to start without a desktop Steam client.
# A dedicated container should not store a user's Steam credentials, so ship a
# pinned, checksum-verified API-compatible replacement for the owned game files
# the user mounts. Only the x64 regular DLL and its license enter the final
# image; the game mount itself stays untouched.
FROM alpine:3.22 AS nebula-steam-api
ARG GBE_JOB=4247811307
ARG GBE_SHA256=0cfe547ea82071953cf99daffa3bd11bb468eec0e400961e7e33e4dc36674ea8
RUN apk add --no-cache wget \
    && mkdir -p /out \
    && wget -q -O /out/steam_api64.dll "https://gitlab.com/Mr_Goldberg/goldberg_emulator/-/jobs/${GBE_JOB}/artifacts/raw/release/steam_api64.dll" \
    && echo "${GBE_SHA256}  /out/steam_api64.dll" | sha256sum -c - \
    && wget -q -O /out/LICENSE "https://gitlab.com/Mr_Goldberg/goldberg_emulator/-/raw/master/LICENSE" \
    && test -s /out/steam_api64.dll \
    && test -s /out/LICENSE

# Arch base ships pure-WoW64 wine (since wine 10.8-2, June 2025), so 32-bit
# Windows binaries run inside a 64-bit Wine process and use modern 64-bit Linux
# socket syscalls instead of the i386 socketcall(2) multiplexer. Docker 29.4.2's
# default seccomp profile blocks socketcall(2) entirely (CVE-2026-31431, "Copy
# Fail"), which broke Debian/WineHQ-based builds — this base avoids that path.
FROM archlinux:base

# multilib supplies lib32-glibc/lib32-gcc-libs, needed by CoD4x: upstream's
# dedicated server is a native 32-bit x86 Linux ELF, the one family here that
# does not run under Wine.
RUN printf '[multilib]\nInclude = /etc/pacman.d/mirrorlist\n' >> /etc/pacman.conf

RUN pacman -Syu --noconfirm \
        wine \
        xorg-server-xvfb \
        lib32-glibc \
        lib32-gcc-libs \
        python \
        jq \
        wget \
        tar \
        xz \
        unzip \
        findutils \
        procps-ng \
        catatonit \
        ca-certificates \
    && pacman -Scc --noconfirm \
    && rm -rf /var/cache/pacman/pkg/*

RUN useradd -m plutainer

ENV WINEDLLOVERRIDES="mscoree,mshtml="

USER plutainer
WORKDIR /home/plutainer/.plutainer

# Nebula uses Xvfb only as Wine's minimal display driver; Unity itself still
# runs with `-batchmode -nographics`. Other games launch exactly as before.
# wineboot does not need the display and merely warns while initialising.
RUN wineboot -u && wineserver -w

RUN wget https://github.com/mxve/plutonium-updater.rs/releases/latest/download/plutonium-updater-x86_64-unknown-linux-gnu.tar.gz -O plutonium-updater.tar.gz && \
    tar -xzvf plutonium-updater.tar.gz && \
    rm plutonium-updater.tar.gz

# IW4X_LAUNCHER_REF keys the layer cache on upstream's current release tag:
# without a changing ARG the RUN's command string is constant, so BuildKit
# reuses this layer indefinitely and the image can ship a launcher binary many
# releases out of date. CI passes the resolved tag.
#
# The download URL is built from the tag, not looked up through api.github.com.
# An unauthenticated API call from a shared CI runner can be rate-limited into
# an empty answer, which is what broke the 2026-12-07 build. With no build arg
# (a local build), the tag comes from the releases/latest redirect, which is not
# an API call. Asset names are launcher-<tag without v>-x86_64-linux-glibc.tar.xz.
ARG IW4X_LAUNCHER_REF=latest
RUN set -eu; \
    tag="${IW4X_LAUNCHER_REF}"; \
    if [ "$tag" = latest ]; then \
      tag=$(curl -fsSL -o /dev/null -w '%{url_effective}' https://github.com/iw4x/launcher/releases/latest); \
      tag="${tag##*/}"; \
    fi; \
    IW4X_URL="https://github.com/iw4x/launcher/releases/download/${tag}/launcher-${tag#v}-x86_64-linux-glibc.tar.xz"; \
    echo "upstream iw4x/launcher release: ${tag} (${IW4X_URL})"; \
    wget -q -O iw4x-launcher.tar.xz "$IW4X_URL" \
      || { echo "iw4x launcher download failed: ${IW4X_URL}" >&2; exit 1; }; \
    mkdir -p iw4x-launcher-extract && \
    tar -xJf iw4x-launcher.tar.xz -C iw4x-launcher-extract && \
    BIN=$(find iw4x-launcher-extract -type f \( -name 'iw4x-launcher' -o -name 'launcher' \) | head -n1) && \
    mv "$BIN" iw4x-launcher && \
    rm -rf iw4x-launcher.tar.xz iw4x-launcher-extract && \
    chmod +x iw4x-launcher

# CoD4x server binary plus the two assets a stock CoD4 install lacks. The
# server refuses to load any map without cod4x_patchv2.ff, and both it and
# jcod4x_00.iwd ship in the *client* release rather than the server one — the
# server release contains only the binaries and plugin zips. Nothing else from
# the client is used: cod4x_021.dll, launcher.dll, core and mss are all
# client-side. cod4x_ambfix.ff is skipped too; a running server references it
# zero times.
#
# Both refs are pinned rather than tracking "latest": upstream's last server
# release is 21.2 (2022) and the binary self-updates at runtime anyway, so a
# moving target here would buy nothing and cost reproducibility.
ARG COD4X_SERVER_REF=21.2
ARG COD4X_CLIENT_REF=21.3
RUN set -eux; \
    mkdir -p cod4x/zone/english cod4x/main; \
    SERVER_URL="https://github.com/callofduty4x/CoD4x_Server/releases/download/${COD4X_SERVER_REF}"; \
    CLIENT_URL="https://github.com/callofduty4x/CoD4x_Client_pub/releases/download/${COD4X_CLIENT_REF}"; \
    wget -q -O cod4x/cod4x18_dedrun "${SERVER_URL}/cod4x18_dedrun"; \
    chmod +x cod4x/cod4x18_dedrun; \
    wget -q -O cod4x/zone/english/cod4x_patchv2.ff "${CLIENT_URL}/cod4x_patchv2.ff"; \
    wget -q -O cod4x/main/jcod4x_00.iwd "${CLIENT_URL}/jcod4x_00.iwd"

# CoD4x's Steam bridge and the Steam library it loads. Player ids come from
# Steam: without these the server runs, but gives every player the id 0, so
# bans and stats cannot tell people apart. They are in neither GitHub release,
# only in the server package on CoD4x's own site (cod4x.ovh/t/releases/24).
# The address is a forum upload, so the checksum is what pins it.
ARG COD4X_PACKAGE_URL=https://cod4x.ovh/uploads/short-url/59kvOM9hBabZjPJRlLX029BcskI.zip
ARG COD4X_PACKAGE_SHA256=feae346d6b4a2cc9e861e170e9072a2b72ae1afa9c3be6771515ad6a4d732451
RUN set -eux; \
    wget -q -O cod4x-package.zip "${COD4X_PACKAGE_URL}"; \
    echo "${COD4X_PACKAGE_SHA256}  cod4x-package.zip" | sha256sum -c -; \
    unzip -j cod4x-package.zip '*/steam_api.so' '*/steamclient.so' -d cod4x; \
    chmod 755 cod4x/steam_api.so cod4x/steamclient.so; \
    rm cod4x-package.zip

# Community config seeds for first-run scaffolding. Entrypoint copies these
# into the bind mount on start with cp -n (never overwrites user files).
# Disable per-stack via PLUTAINER_SKIP_SEED.
#
# Vendored, not fetched: these used to be six build-time wgets of six
# third-party repos, so any one of them disappearing broke the build for every
# game, and since the RUN string never changed the layer cached forever —
# upstream edits stayed invisible and no image could say which revision it
# shipped. seed-configs/<game>/SOURCE records the exact upstream commit;
# tools/refresh-seeds.sh is the only thing that should rewrite these.
COPY --chown=plutainer:plutainer seed-configs/ seed-configs/

# SteamCMD, which installs and updates the SteamCMD family's dedicated servers
# at runtime (7DTD, L4D2, ...). The bootstrapper is a 32-bit binary satisfied by
# the multilib libraries above; the servers it installs are x86_64.
#
# Placed after everything the Call of Duty families need, so adding or bumping
# it never invalidates their layers.
#
# Deliberately NOT running `steamcmd.sh +quit` here to pre-bootstrap the Steam
# client: that pulls a few hundred MB into $HOME which every CoD-only user would
# then carry forever, and steamcmd self-updates on first run anyway. The cost
# is a slower first start for SteamCMD games only.
RUN mkdir -p steamcmd && \
    wget -qO steamcmd.tar.gz https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz && \
    tar -xzf steamcmd.tar.gz -C steamcmd && \
    rm steamcmd.tar.gz

COPY --chown=plutainer:plutainer scripts/ .
COPY --from=nebula-steam-api --chown=plutainer:plutainer \
     /out/ \
     /home/plutainer/.plutainer/nebula/steam-api/
# Only installed into a server that has PLULOCITY_SECRET set (lib/cod.sh).
COPY --from=plulocity-agents --chown=plutainer:plutainer \
     / \
     /home/plutainer/.plutainer/plulocity/
# Everything executable, rather than a list that silently rots as scripts move
# between directories.
RUN find . -type f -name '*.sh' -exec chmod +x {} + && chmod +x rcon-cli

USER root
RUN ln -s /home/plutainer/.plutainer/rcon-cli /usr/local/bin/rcon-cli
USER plutainer

# Which build this is, printed under the startup banner so a pasted `docker
# logs` says what it came from. Last, because the revision changes on every
# commit and would otherwise invalidate every layer after it.
ARG PLUTAINER_VERSION=dev
ARG PLUTAINER_REVISION=unknown
LABEL org.opencontainers.image.version="${PLUTAINER_VERSION}" \
      org.opencontainers.image.revision="${PLUTAINER_REVISION}" \
      org.opencontainers.image.source="https://github.com/Ayymoss/Plutainer"
RUN printf '%s\n%s\n' "${PLUTAINER_VERSION}" "${PLUTAINER_REVISION}" > VERSION

# SIGTERM, with catatonit as PID 1 (v3; v2 used SIGKILL and asked world-based
# games to set stop_signal in compose).
#
# Bash as PID 1 ignores an untrapped SIGTERM, and defers a trapped one until its
# foreground child exits, so SIGTERM alone would make every Call of Duty stop
# wait out the grace period. Under an init, bash is an ordinary process: with
# no trap, SIGTERM kills it wherever it is (the game, an updater, a 67 GB
# SteamCMD download, a hold, the 30s restart throttle), catatonit exits with it
# and the kernel ends the rest of the container. Kill-and-forget, as before.
# The games with state to save (launch_game_graceful) trap SIGTERM and forward
# it to the game, so they save without any compose setting. catatonit signals
# only its direct child, never the process group: Nebula must get SIGINT from
# its wrapper, not a SIGTERM straight to Wine.
STOPSIGNAL SIGTERM

HEALTHCHECK --interval=1m --timeout=10s --start-period=5m --retries=3 \
  CMD ./healthcheck.sh

ENTRYPOINT ["/usr/bin/catatonit", "--", "./entrypoint.sh"]
