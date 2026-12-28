# Troubleshooting & FAQ

Find your symptom. Every entry is something that has actually happened.

**Start here:** `docker logs <container>`. Plutainer refuses loudly rather than looping, so the reason is usually the first `[ERROR]` line.

---

## Starting up

### The container is `Up` but nothing works, and the log ends with an error

That's deliberate. A configuration mistake **holds** the container instead of restart-looping, so the error stays readable at the end of the log, and `docker inspect --format '{{json .State.Health}}' <container>` shows the same reason. Fix it, then:

- changed the compose file or `.env`: `docker compose up -d` (`docker restart` does not re-read them);
- changed files in the volume: `docker restart <container>`. See [Restart behaviour](healthcheck.md#restart-behaviour).

### `Config file not found`

`PLUTAINER_CONFIG_FILE` names something that isn't in `app/configs/`. The error lists what *was* found, including case-insensitive matches — `Server.cfg` and `server.cfg` are different files.

Valid names per game are in [Games](games.md#at-a-glance). If you expected Plutainer to seed one, check you haven't set `PLUTAINER_SKIP_SEED=true`.

### `PLUTO_SERVER_KEY is not set`

T4, T5, T6 and IW5 need a key from <https://platform.plutonium.pw/serverkeys>. IW4x, BOIII, CoD4x, CoD1, United Offensive and CoD2 don't.

### `mkdir: cannot create directory … Permission denied`

The container runs as UID 1000 and can't write to your app directory:

```sh
sudo chown -R 1000:1000 ./your-server-dir
```

Usually caused by creating the directory with `sudo`.

### The container refuses to start and mentions v1

Your volume or your variables are from the old image. See [MIGRATION.md](../MIGRATION.md) — one `docker run` migrates the volume.

### `A newer Plutainer has already upgraded this volume`

v3 upgraded the volume, and you then started a v2 build older than `:v2-final`. Use `ghcr.io/ayymoss/plutainer:v2-final` to roll back, or `:latest` to stay on v3. See [Rolling back](../MIGRATION.md#migration-plutainer-v2--v3).

### First start is taking forever

Expected. IW4x downloads 1–2 GB, Plutonium ~500 MB, BOIII and CoD2x a few MB, CoD4x, CoD1, United Offensive and CoD2 nothing. `docker logs -f` shows progress. The healthcheck won't judge for five minutes.

### IW4x's first start uses every core and all the memory, with many `Unlinker.exe` processes

That's IW4x converting fastfiles to its 64-bit layout, one converter per CPU core at once. On the current Steam release it takes about 25 seconds and 3 GB, once. If it keeps climbing past that, your game files are an older MW2 install, which IW4x no longer supports. Its campaign fastfiles get converted as well, and the run can exhaust the host's memory and never finish. Stop the container, replace the files with the Steam release, then start it again. See [IW4x](games.md#iw4x).

### Nebula says `No DSPGAME.exe was found`

Mount the root of your Dyson Sphere Program installation, not its parent directory. `/home/plutainer/gamefiles/DSPGAME.exe` must exist inside the container. The mount may and should be read-only.

### Nebula logs `SteamAPI_Init() failed`

Use a current Plutainer image. Nebula support includes a pinned headless Steam API compatibility layer and applies it only to the writable runtime tree. If the message persists after updating the image, remove `app/runtime/nebula/` and restart; saves live separately under `app/runtime/gamedata/nebula/` and are unaffected.

### Nebula or BepInEx stopped working after DSP updated

Nebula warns that game updates can temporarily make the mod incompatible. Plutainer follows the current stable Thunderstore release by default (`PLUTAINER_NEBULA_VERSION=latest`); if the compatible release is older, set the variable to an exact version and restart. Extra packages in `PLUTAINER_NEBULA_MODS` use `Owner-Package[:version]` or `Owner/Package[:version]`, where an omitted version or `:latest` follows current stable. The client and server must run compatible Nebula/mod versions.

### Nebula exits because it cannot find a save

Leave `PLUTAINER_NEBULA_SAVE` unset to load the newest save automatically. Named values omit `.dsv` and must exist under `app/runtime/gamedata/nebula/Dyson Sphere Program/Save/`. On an empty save directory Plutainer uses `-newgame-cfg` and creates a world from `app/configs/nebulaGameDescSettings.cfg`.

---

## Server runs but nobody can play

### T5: log loops `Early out of maprotate, waiting for WAD!`

```
Error: Unable to fetch file online_tu14_mp_english.wad. (10ms)
```

**Your Plutonium key isn't valid.** T5 pulls that asset through Plutonium's authenticated service, so an invalid or placeholder key means no map ever loads — the client says *"Server is not running a map"*. T4, T6 and IW5 tolerate a junk key; T5 does not. Use a real key.

### Players are asked for a password, or can't join

Check `g_password` in `app/configs/<your>.cfg` — it should be empty:

```
set g_password ""
```

Older CoD4x volumes shipped `my_connect_password` from upstream. Seeds never overwrite an existing file, so a volume created before that was fixed still has it. Blank it and restart. The current default is in `app/configs/.defaults/server.cfg` to compare against.

### The server doesn't appear in the server list

- **CoD4x**: `Server needs to provide a valid token in cvar sv_authtoken` — you have no masterserver token, so the server never registers and will not show up in the browser at all. Players can still connect directly by address. Get a 32-character token from <http://cod4master.cod4x.ovh> and set `PLUTAINER_COD4X_AUTH_TOKEN`.
- **CoD1, United Offensive, CoD2**: players must set **Source** to **Internet** in the server browser and then refresh; an empty list usually means it is still on another source. Activision's list still works and a server shows up there within seconds, unless `PLUTAINER_DEDICATED` is `1`. In the CoD2 filters, turn modded servers on, since most are.
- **Plutonium**: `Could not send heartbeat to nix! … 401` means the key was rejected. Playable locally, not listed.

### Players are refused by a CoD2 server

- **"Different version", with a link to CoD2x**: the server is `cod2x`, which only takes players who have CoD2x. Use `cod2` for everyone else; it takes both.
- **An "unpure" or checksum message**: the server's files differ from the player's. Mount files from an up-to-date Steam install, and don't leave out or edit any `.iwd` or `.pk3`. `docker logs` warns when the newest one is missing.

### My CoD1 `server.cfg` is ignored

CoD1 has a `server.cfg` inside its own `pak0.pk3` and reads that instead, which gives you a server called `CoDHost`. Plutainer refuses to start with that name. Call yours `dedicated.cfg`, the default. CoD2 does the same with `server_tdm.cfg`, `server_dm.cfg`, `server_sd.cfg`, `server_hq.cfg` and `server_ctf.cfg`.

### `steam_api.so not found` (CoD4x), or every player has the id 0

The server runs, but it cannot tell players apart: ids come from Steam, so without this library everyone gets the id `0`, and bans and IW4MAdmin treat them all as one person. Images from before 2026-12-26 did not ship it. Update the image and restart; a server that has it logs `Steam: Server connected successfully`.

The server needs to reach Steam for this. No Steam account or token is needed. Once it works, IW4MAdmin sees everyone as new, because their old id was `0`.

---

## Health and monitoring

### `docker ps` says unhealthy but the server seems fine

The healthcheck requires a **loaded map**, not just a live process. A server sitting in a map-rotation loop is unhealthy on purpose. Run it by hand to see the reason:

```sh
docker exec <container> ./healthcheck.sh
```

It does *not* need an RCON password — if you're chasing a password problem, that's not this.

### Unhealthy containers aren't restarting

Docker only restarts containers that **exit**. An `Up`-but-unhealthy container needs [Auto Heal](healthcheck.md#auto-restarting-unhealthy-servers).

### An external query tool sees nothing, but the container is healthy

T5 and T6 only answer status queries from whitelisted addresses, and T5 effectively only from localhost. The in-container healthcheck is unaffected. For T5/T6, add the querying host to `PLUTAINER_RCON_WHITELIST`.

---

## RCON and IW4MAdmin

### `rcon-cli` says it can't parse `rcon_password`

None is set — that's the default. Set `PLUTAINER_RCON_PASSWORD` or edit the config ([RCON](rcon.md)). Setting it through `PLUTAINER_EXTRA_ARGS` does **not** work; Plutainer can't read it back.

### IW4MAdmin stops responding to in-game commands after a while

Check the size of the game log. **A large enough log kills logging permanently**: the engine's write fails, the buffered data is dropped, and nothing retries or reopens the file. RCON and the webfront keep working, but IW4MAdmin reads in-game `!commands` from the log, so it looks dead in game. Reported on CoD4x past ~1 GB.

Plutainer rotates game logs at 64 MB by default, so this shouldn't happen — unless rotation was turned off (`PLUTAINER_LOG_MAX_SIZE=0`) or the log grew before you updated. Restarting the container reopens the log and restores logging immediately.

### `No rconpassword set on server or password is shorter than 8 characters`

CoD4x specifically requires an RCON password of **8 characters or more**. Shorter ones are silently refused, which reads like a wrong password. Lengthen it and restart.

### IW4MAdmin connects to some games but not T5/T6

```
Not monitoring server due to uncorrectable errors
NetworkException: Reached maximum retry attempts to send RCon data
```

Those two gate unauthenticated `getinfo` on the RCON whitelist, and IW4MAdmin opens with `getinfo`. Plutainer whitelists the Docker gateway automatically, so check:

- Is the server actually running a Plutainer version with that support?
- Is IW4MAdmin on another **machine**? Add its address to `PLUTAINER_RCON_WHITELIST`.
- Did you set `PLUTAINER_RCON_WHITELIST_GATEWAY=false`?

Full explanation: [IW4MAdmin](iw4madmin.md#the-whitelist-rule-that-catches-everyone).

### IW4MAdmin dies at startup after a fresh deploy

It aborts if a configured server doesn't answer, and IW4x can take minutes to download on first run. Use `depends_on: condition: service_healthy` ([example](../examples/with-iw4madmin.yml)).

### IW4MAdmin is connected but sees no chat, joins or in-game commands

On `:v2-final`, or when the log watcher fell back to a symlink, the cause is that `ManualLogPath` points at a **symlink**. IW4MAdmin decides whether to read by comparing the log's size against last time, and .NET reports a symlink's size as the length of the link text — a constant. The difference is never positive, so it never reads a line, and it logs no error because nothing failed.

Since v3, `logs/` holds hardlinks and this cannot happen through it, unless the watcher says in `docker logs` that it fell back to a symlink (the log is on another mount). On `:v2-final`, or in that case, mount the **log file** rather than the directory, which makes Docker resolve the symlink at mount time:

```yaml
- ./t6zm-1/logs/games_zm.log:/gamelogs/t6zm-1/logs/games_zm.log:ro
```

If IW4MAdmin was set up with a single-file mount and you change `PLUTAINER_MOD`, recreate the IW4MAdmin container too: a file mount stays on the old mod's log. A `logs/` directory mount follows the switch.

Full explanation in [IW4MAdmin](iw4madmin.md#the-symlink-trap-no-events-at-all).

### IW4MAdmin missed events right after a log rotation

Fixed as of the rotation feature: Plutainer writes a marker line immediately after truncating, so the log is never observed at zero bytes. IW4MAdmin treats a zero offset as "no position yet" and re-syncs instead of reading, which used to swallow the first batch of events after each rotation. Verified: the first map change after a rotation is now read.

---

## Configs

### My config edits don't take effect

Restart the container — the game reads its config at startup. Confirm you edited `app/configs/`, not a copy under `runtime/`.

### An image update overwrote my config

It doesn't. Seeding uses "copy only if absent", so an existing file is never touched. The flip side: **fixes to the bundled configs only reach new volumes.** To see what changed, compare your file with the same name in `app/configs/.defaults/`, which Plutainer refreshes from the image on every start. Take what you want into your file, or delete yours and restart to be re-seeded.

### I want my configs at the engine path instead

`PLUTAINER_USE_RAW_CONFIGS=true` ([details](volumes-and-configs.md#raw-configs-mode)).

### What are the `// [Plutainer]` comments in my config?

A few container-specific changes: passwords blanked, placeholder `rconWhitelistAdd` entries commented out, `rcon_localhost_bypass` forced on, plus a map rotation (IW4x) and a game-settings line (BOIII MP) the upstream configs lack. Reasons in [Games](games.md#bundled-configs). Edit or revert them freely — they're your files.

---

## Architecture

### `no matching manifest for linux/arm64`

From v3 the image is amd64 only. On an arm64 host, pin `ghcr.io/ayymoss/plutainer:v2-final`, the last build published for arm64. It runs the Plutonium games and BOIII there. See [Games](games.md#architecture-support).

---

## SteamCMD games

### First start takes forever / goes `unhealthy` before it finishes

7DTD is about 17 GB. On a slow connection that outlasts the five-minute health grace period, so the container is marked `unhealthy` while it is still downloading, then recovers by itself. Watch `docker logs -f` rather than `docker ps`.

### `Failed to install app '<id>' (Missing configuration)`

SteamCMD's first contact in a fresh container is unreliable — it downloads its own client, re-execs, and an update issued before that settles fails this way. Plutainer retries three times, which has always been enough. If all three fail, the message is real: check the app ID and that the disk has room.

### `Failed to install app '<id>' (Invalid platform)`

That app has no Linux depot available to anonymous SteamCMD. Left 4 Dead 2 is the known case, and Plutainer installs it in two phases to work around exactly this — see [Games](games.md#the-source-games-cs2-l4d2-hl2dm). If you see it for `l4d2`, the workaround has stopped working upstream; for an app ID you set yourself with `PLUTAINER_STEAM_APP_ID`, nothing can be done.

### Sandstorm runs but stays `unhealthy`

Check `PLUTAINER_STEAM_GSLT`. A token Steam rejects (a typo, revoked, or issued for app `581330` instead of `581320`) leaves the server running but answering no queries, so neither the health check nor the server browser sees it. Remove the variable: if the server turns healthy, the token is the problem. See [Games](games.md#insurgency-sandstorm-sandstorm).

### My world wasn't saved when I stopped the container

Check the compose file for `stop_signal: SIGKILL`, which skips the save, and remove it. Otherwise the server needed longer than the 10-second default: set `stop_grace_period: 90s`. See [Healthcheck](healthcheck.md#restart-behaviour).

For Nebula, Plutainer converts the stop request to SIGINT because Nebula documents Ctrl+C as its save-and-exit path. Its emergency fallback is the last autosave.

### The disk filled up

The SteamCMD install lives in your app volume, not the image — 7DTD alone is ~17 GB. Point the volume somewhere with room; `app/runtime/steam/<game>/` is the large part, and it can be deleted and re-downloaded without losing worlds or configs.

---

## Still stuck?

Discord: <https://discord.gg/JekrGGWAUg>. Bring `docker logs <container>` output, your compose file with secrets removed, and which game you're running.
