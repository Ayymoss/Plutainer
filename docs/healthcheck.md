# Healthcheck & restarts

## What "healthy" means

For Call of Duty and SteamCMD games, Plutainer asks the server for its status and requires it to **name a loaded map**. A container is healthy only when the game is genuinely serving — not merely when the process is alive.

Nebula exposes no unauthenticated status request that names the loaded save, so its strongest non-invasive check is the presence of the game-owned TCP listener.

1. Work out the game and port.
2. Query it, unauthenticated:
   - **Call of Duty engines** — Quake3 `getstatus`, falling back to `getinfo`.
   - **SteamCMD games** — Valve's `A2S_INFO`, the query behind the Steam server browser.
   - **Nebula** — inspect Linux's TCP listener table for the configured port. This does not connect, produce WebSocket errors, or create a ghost player.
3. Require a map name where the protocol supplies one; for Nebula, require the listener.

All checks are unauthenticated on purpose. RCON would work for the other families, but it depends on a password, and every seeded config ships that empty — so a perfectly healthy first-run server could never report healthy.

The address is tried as `127.0.0.1` first, then the container's own IP. Source dedicated servers answer only on the latter: an identical A2S query times out on loopback and replies immediately on the container address, with the server healthy throughout.

```
[OK] Health check passed: Server is responsive on port 4976 (map: zm_buried (via getstatus)).
```

**No RCON password required.** The engine answers these queries from the same connectionless handler, in the same server frame loop, that answers RCON `status`, and reports the map from the same cvar — so a stalled server or one that has lost its map fails this check exactly as it would have failed an RCON-based one, by not replying or by replying with no map.

Why both queries: IW5 and T5 only answer `getinfo`; everything else answers `getstatus`, which is preferred because on Black Ops III `getinfo` reports the *lobby's* map rather than the running one.

Disable with `PLUTAINER_HEALTHCHECK=false`.

### Start period

The healthcheck allows **five minutes** before failures count, because a first start downloads a lot (IW4x 1–2 GB, Plutonium ~500 MB, 7DTD ~17 GB and CS2 ~67 GB through SteamCMD). During that window `docker ps` shows `starting`. A first CS2 start exceeds five minutes even on a 1 Gbps link, and a first 7DTD start does on a slow one; the container shows `unhealthy` until the download finishes and then recovers on its own. If you use autoheal (below), add it after that first install.

## Restart behaviour

Plutainer separates *your* mistakes from the game's:

**Configuration errors** — missing `PLUTAINER_CONFIG_FILE`, an unknown `PLUTAINER_GAME`, a v1 volume, a missing Plutonium key. The container prints the reason and then holds in `Up` with `sleep infinity`.

No restart loop, no log spam burying the error. The healthcheck reports the hold's own message, so `docker inspect --format '{{json .State.Health}}' <container>` says what is wrong rather than "no map", and the container turns unhealthy once the start period is over.

After fixing it: `docker compose up -d` if you changed the compose file or `.env` (`docker restart` does not re-read them), `docker restart <container>` if you changed files in the volume.

**Runtime crashes** — the game exits on its own. Plutainer waits **30 seconds**, then exits with the game's code, letting your `restart:` policy take over. That throttles a crash loop to roughly one restart per 30s instead of hammering.

**Black Ops that hangs when it quits.** After `quit`, `t5mp` and `t5sp` often stay running and answer nobody, about every third time in our tests. Plutainer notices within half a minute that the game was quitting, ends it, and goes on as after any other quit. The log then says `The game was quitting, but hangs`. A server that is only slow or loads a map is not ended.

**Stopping.** `docker stop` sends `SIGTERM`, and what happens depends on the game:

- **Call of Duty servers** stop at once (0.2–0.3 s measured), whether running, downloading an update, holding, or waiting out a crash. They have nothing to save.
- **Games with a world to save** (the SteamCMD games and Nebula) get the signal forwarded, save, and exit. Docker kills them anyway when `stop_grace_period` runs out (10 s by default), so a hung server cannot wedge a stop. Give a large world more time with `stop_grace_period: 90s`.

Nebula is sent `SIGINT`, its documented save-and-exit path, and Plutainer waits for its paired `_lastexit_.dsv` and `_lastexit_.server` files to settle before ending a Wine wrapper that is still stuck after saving.

A compose file that sets `stop_signal` keeps what it sets. `stop_signal: SIGTERM`, as v2 examples had, is now the default and does nothing extra.

## Auto-restarting unhealthy servers

Docker restarts containers that *exit*; it does nothing about a container that's `Up` but unhealthy. Add [Auto Heal](https://github.com/willfarrell/docker-autoheal):

```yaml
  autoheal:
    image: willfarrell/autoheal
    restart: unless-stopped
    environment:
      - AUTOHEAL_CONTAINER_LABEL=autoheal
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
```

then label the servers you want watched:

```yaml
    labels:
      - autoheal=true
```

Be deliberate about pairing this with a *configuration* failure: a held container is unhealthy by design, and autoheal will restart it forever without fixing anything. Read the logs before assuming a restart loop is the game's fault.
