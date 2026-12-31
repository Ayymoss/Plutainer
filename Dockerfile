# Every file this build downloads itself has a checksum, so one that changed
# upstream stops the build. `tools/pins.sh` shows what has a newer release, and
# `tools/pins.sh raise <name>` changes a version together with its checksums.
#
# Only runs the downloads of the first two stages; nothing of it ships.
ARG ALPINE_IMAGE=alpine:3.22@sha256:49340b346798875b5592e5d420241f2f9cfba5f47e62ebb1446a1b34734e898f

# DSP's client-side Steam API refuses to start without a desktop Steam client.
# A dedicated container should not store a user's Steam credentials, so ship a
# pinned, checksum-verified API-compatible replacement for the owned game files
# the user mounts. Only the x64 regular DLL and its license enter the final
# image; the game mount itself stays untouched.
FROM ${ALPINE_IMAGE} AS nebula-steam-api
ARG GBE_JOB=4247811307
ARG GBE_SHA256=0cfe547ea82071953cf99daffa3bd11bb468eec0e400961e7e33e4dc36674ea8
ARG GBE_LICENSE_COMMIT=475342f0d8b2bd7eb0d93bd7cfdd61e3ae7cda24
ARG GBE_LICENSE_SHA256=e3a994d82e644b03a792a930f574002658412f62407f5fee083f2555c5f23118
RUN apk add --no-cache wget \
    && mkdir -p /out \
    && wget -q -O /out/steam_api64.dll "https://gitlab.com/Mr_Goldberg/goldberg_emulator/-/jobs/${GBE_JOB}/artifacts/raw/release/steam_api64.dll" \
    && echo "${GBE_SHA256}  /out/steam_api64.dll" | sha256sum -c - \
    && wget -q -O /out/LICENSE "https://gitlab.com/Mr_Goldberg/goldberg_emulator/-/raw/${GBE_LICENSE_COMMIT}/LICENSE" \
    && echo "${GBE_LICENSE_SHA256}  /out/LICENSE" | sha256sum -c - \
    && test -s /out/steam_api64.dll \
    && test -s /out/LICENSE

# Call of Duty, United Offensive and Call of Duty 2: Activision's final Linux
# servers (native 32-bit x86, no Wine), the GCC 3 C++ library they are linked
# against, which Arch no longer packages, and the two add-ons that keep them
# presentable on today's internet: vcodlib for CoD1 1.5 and zk_libcod for CoD2.
#
# A stage of its own so an edit elsewhere never re-fetches from these hosts.
# The server archives are only mirrored by community sites, so each has a
# fallback and the checksum is on the file that ships, not on the archive.
# Both copies of each were compared and are byte-identical.
#
# CoD2x is not here on purpose: its repository states no licence, so the image
# does not redistribute it. cod_update_cod2x fetches it on first start.
FROM ${ALPINE_IMAGE} AS activision-servers
ARG VCODLIB_REF=test-bin09
ARG VCODLIB_SHA256=31e8a92805f92e9451b27de058139255a0e7953426027ce7c5f46adcfdc73bb4
ARG ZK_LIBCOD_REF=v16.0
ARG ZK_LIBCOD_SHA256=178683c24f11c3fe327c0070368a37817709f4a98ce66f8c66ba2212f5c21c7a
ARG ZK_LIBCOD_LNXDED_SHA256=05e774a3ee9fb487d4ec8a3d7d8d8e667f8ae459653e3c9e60a1c55604d5a3a7
RUN apk add --no-cache curl tar bzip2 xz dpkg \
    && mkdir -p /out/lib /out/cod1 /out/coduo /out/cod2 /tmp/w && cd /tmp/w \
    && get() { o="$1"; shift; for u in "$@"; do \
         curl -fsSL --retry 3 --connect-timeout 15 -o "$o" "$u" && return 0; \
         echo "failed: $u" >&2; done; return 1; } \
    && get cod1.tar  https://de.dvotx.org/dump/cod1/cod-lnxded-bins-1.5b.tar.bz2 \
                     https://linuxgsm.download/CallOfDuty/cod-1.5b-linux-i386-linuxgsm-20261102.tar.xz \
    && get coduo.tar https://de.dvotx.org/dump/cod1/coduo-lnxded-1.51b-bins.tar.bz2 \
                     https://linuxgsm.download/CallOfDutyUnitedOffensive/coduo-1.51b-linux-i386-linuxgsm-20261102.tar.xz \
    && mkdir c1 cu && tar -xf cod1.tar -C c1 && tar -xf coduo.tar -C cu \
    && find c1 -name cod_lnxded -exec cp {} /out/cod1/ \; \
    && find c1 -name game.mp.i386.so -exec cp {} /out/cod1/ \; \
    && find cu -name coduo_lnxded -exec cp {} /out/coduo/ \; \
    && find cu -name game.mp.uo.i386.so -exec cp {} /out/coduo/ \; \
    && get /out/cod2/cod2_lnxded "https://raw.githubusercontent.com/ibuddieat/zk_libcod/${ZK_LIBCOD_REF}/cod2_lnxded" \
    && get /out/cod2/libcod2.so "https://github.com/ibuddieat/zk_libcod/releases/download/${ZK_LIBCOD_REF}/libcod2_debian_no_mysql_nospeex.so" \
    && get /out/cod1/vcodlib.so "https://github.com/strfejump/vcodlib-1.5/releases/download/${VCODLIB_REF}/vcodlib.so" \
    && get std5.deb https://deb.debian.org/debian/pool/main/g/gcc-3.3/libstdc++5_3.3.6-34_i386.deb \
                    https://snapshot.debian.org/archive/debian/20260101T000000Z/pool/main/g/gcc-3.3/libstdc++5_3.3.6-34_i386.deb \
    && dpkg-deb -x std5.deb std5 \
    && cp std5/usr/lib/i386-linux-gnu/libstdc++.so.5.0.7 /out/lib/libstdc++.so.5 \
    && cd /out && printf '%s\n' \
      '3263112b262fa63066f03fc3a864a3c20fcf83ef0c88874496cbe7c6ef57497a  cod1/cod_lnxded' \
      '5f55bc014cded4680693154f542be37294bf2506c78b021b46bf26a1f7f840e8  cod1/game.mp.i386.so' \
      "${VCODLIB_SHA256}  cod1/vcodlib.so" \
      '24b0d8269a1ae97e9fe29cd338288e18d804678bdc184a43990a29dad77961f1  coduo/coduo_lnxded' \
      '4d2391c10e234559ace294fb69d96741cad522653c361f13f626f4dc1891acb7  coduo/game.mp.uo.i386.so' \
      "${ZK_LIBCOD_LNXDED_SHA256}  cod2/cod2_lnxded" \
      "${ZK_LIBCOD_SHA256}  cod2/libcod2.so" \
      'a57bed6895169e9b0bb82917fb043c52ecae03e2a37b0ac83d1874ae89503da4  lib/libstdc++.so.5' \
      | sha256sum -c - \
    && chmod 755 cod1/* coduo/* cod2/* lib/*

# Arch base ships pure-WoW64 wine (since wine 10.8-2, June 2025), so 32-bit
# Windows binaries run inside a 64-bit Wine process and use modern 64-bit Linux
# socket syscalls instead of the i386 socketcall(2) multiplexer. Docker 29.4.2's
# default seccomp profile blocks socketcall(2) entirely (CVE-2026-31431, "Copy
# Fail"), which broke Debian/WineHQ-based builds — this base avoids that path.
#
# The tag, not a digest: `pacman -Syu` below replaces its packages with today's
# anyway, so a digest would fix nothing that ships. It would also break in time:
# the base of January 2025 does not know the keys of today's packagers.
FROM archlinux:base

# multilib supplies lib32-glibc/lib32-gcc-libs, needed by CoD4x and
# the CoD1, United Offensive and CoD2 servers: all native 32-bit x86 Linux
# ELFs, which do not run under Wine.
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

ARG PLUTONIUM_UPDATER_REF=v0.4.5
ARG PLUTONIUM_UPDATER_SHA256=7c956d404c0628f7cbaadad476a9f20c8237efc0dde48ec2487456d8ca6e9cf4
RUN wget -q -O plutonium-updater.tar.gz "https://github.com/mxve/plutonium-updater.rs/releases/download/${PLUTONIUM_UPDATER_REF}/plutonium-updater-x86_64-unknown-linux-gnu.tar.gz" && \
    echo "${PLUTONIUM_UPDATER_SHA256}  plutonium-updater.tar.gz" | sha256sum -c - && \
    tar -xzvf plutonium-updater.tar.gz && \
    rm plutonium-updater.tar.gz

# The launcher runs with --no-self-update, so this is the version users have
# until it is raised here. What it installs (IW4x itself) stays the newest.
#
# The download URL is built from the tag, not looked up through api.github.com:
# an unauthenticated API call from a shared CI runner can be rate-limited into
# an empty answer, which is what broke the 2026-12-07 build.
ARG IW4X_LAUNCHER_REF=v1.1.9-a.4
ARG IW4X_LAUNCHER_SHA256=6c0bac4bb38c95a308b77dd724d009ae50efb4d57dbbde48ffa9e7aadbe6a97d
RUN set -eu; \
    tag="${IW4X_LAUNCHER_REF}"; \
    IW4X_URL="https://github.com/iw4x/launcher/releases/download/${tag}/launcher-${tag#v}-x86_64-linux-glibc.tar.xz"; \
    wget -q -O iw4x-launcher.tar.xz "$IW4X_URL" \
      || { echo "iw4x launcher download failed: ${IW4X_URL}" >&2; exit 1; }; \
    echo "${IW4X_LAUNCHER_SHA256}  iw4x-launcher.tar.xz" | sha256sum -c -; \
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
# Both refs are pinned rather than tracking "latest": the binary self-updates at
# runtime anyway, so a moving target here would buy nothing and cost
# reproducibility.
ARG COD4X_SERVER_REF=21.2
ARG COD4X_SERVER_SHA256=cd3c4ce58f25d0611ef6a404dd307adbf99a1d37a60ced6b91bae09aa68e0cd0
ARG COD4X_CLIENT_REF=21.3
ARG COD4X_PATCHV2_SHA256=02a834ca1c1278ec9bd2113f402850454f5c39aa787603dc5132cbb114fda01a
ARG COD4X_IWD_SHA256=8188b0bedb08aebbd51aad023ed6bb8a0e9fb996d682ae5c787407bfb66e3733
RUN set -eux; \
    mkdir -p cod4x/zone/english cod4x/main; \
    SERVER_URL="https://github.com/callofduty4x/CoD4x_Server/releases/download/${COD4X_SERVER_REF}"; \
    CLIENT_URL="https://github.com/callofduty4x/CoD4x_Client_pub/releases/download/${COD4X_CLIENT_REF}"; \
    wget -q -O cod4x/cod4x18_dedrun "${SERVER_URL}/cod4x18_dedrun"; \
    chmod +x cod4x/cod4x18_dedrun; \
    wget -q -O cod4x/zone/english/cod4x_patchv2.ff "${CLIENT_URL}/cod4x_patchv2.ff"; \
    wget -q -O cod4x/main/jcod4x_00.iwd "${CLIENT_URL}/jcod4x_00.iwd"; \
    printf '%s\n' \
      "${COD4X_SERVER_SHA256}  cod4x/cod4x18_dedrun" \
      "${COD4X_PATCHV2_SHA256}  cod4x/zone/english/cod4x_patchv2.ff" \
      "${COD4X_IWD_SHA256}  cod4x/main/jcod4x_00.iwd" \
      | sha256sum -c -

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

COPY --from=activision-servers --chown=plutainer:plutainer /out/ activision/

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
#
# Valve gives the archive no version, but it is the same file since January 2018.
ARG STEAMCMD_SHA256=cebf0046bfd08cf45da6bc094ae47aa39ebf4155e5ede41373b579b8f1071e7c
RUN mkdir -p steamcmd && \
    wget -qO steamcmd.tar.gz https://steamcdn-a.akamaihd.net/client/installer/steamcmd_linux.tar.gz && \
    echo "${STEAMCMD_SHA256}  steamcmd.tar.gz" | sha256sum -c - && \
    tar -xzf steamcmd.tar.gz -C steamcmd && \
    rm steamcmd.tar.gz

COPY --chown=plutainer:plutainer scripts/ .
COPY --from=nebula-steam-api --chown=plutainer:plutainer \
     /out/ \
     /home/plutainer/.plutainer/nebula/steam-api/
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
