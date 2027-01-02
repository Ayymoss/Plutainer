# Troubleshooting & FAQ

**Start here:** `docker logs <container>`. The reason is usually the first `[ERROR]` line. Then find your symptom below.

After a fix in the compose file or `.env`, run `docker compose up -d`. After one in the volume, `docker restart <container>`.

---

## Starting up

### The container is `Up` but nothing works, and the log ends with an error

That is on purpose. With a wrong setting the container [holds](healthcheck.md#restart-behaviour) instead of restarting for ever, so that you can read the error. Fix it and start it again.

### `Config file not found`

`PLUTAINER_CONFIG_FILE` names a file that is not in `app/configs/`. The error lists those that are. `Server.cfg` and `server.cfg` are different files. [Names for each game](games.md#at-a-glance).

If you expected Plutainer to create it, check that `PLUTAINER_SKIP_SEED` is not `true`.

### `PLUTO_SERVER_KEY is not set`

T4, T5, T6 and IW5 need a key from <https://platform.plutonium.pw/serverkeys>. If yours is in `.env`, that file must be next to the compose file.

### `Nothing is mounted at /home/plutainer/gamefiles`, or the mount `does not look like` the game

The path on the left of the gamefiles line in your compose file is wrong. Mount the folder that has the files and folders [the game needs](games.md#what-goes-in-the-gamefiles-mount) directly inside it, not the one above.

### `The app volume … is not writable by this container`, or `Permission denied`

The container runs as user `1000`. Give it the folder:

```sh
sudo chown -R 1000:1000 ./your-server-dir
```

### The container refuses to start and mentions v1

Your volume or variables are from v1. [Migrate them](../MIGRATION.md#migration-plutainer-v1--v2).

### `A newer Plutainer has already upgraded this volume`

You started an old v2 build on a v3 volume. Use `ghcr.io/ayymoss/plutainer:latest`, or `:v2-final` to stay on v2. [Rolling back](../MIGRATION.md#migration-plutainer-v2--v3).

### First start is taking forever

It downloads the server. `docker logs -f <container>` shows how far it is.

| Game | Download |
| --- | --- |
| CS2 | ~67 GB |
| 7 Days to Die | ~17 GB |
| L4D2, HL2:DM, Sandstorm | 5–9 GB |
| IW4x | 1–2 GB |
| Plutonium | ~500 MB |
| BOIII, CoD2x | a few MB |
| CoD4x, CoD1, United Offensive, CoD2 | nothing |

After five minutes the container can show `unhealthy`. It recovers when the server runs.

### IW4x's first start uses every core and all the memory, with many `Unlinker.exe` processes

IW4x converts game files, once. With the current Steam release that takes about half a minute and 3 GB. If it goes on and memory keeps rising, your files are from an older install, which IW4x does not support. Stop the container and replace them. [IW4x's files](games.md#iw4x).

### `no matching manifest for linux/arm64`

The image is for amd64 only since v3. On arm64, use `:v2-final`. [Architecture support](games.md#architecture-support).

---

## Server runs but nobody can play

### T5: log loops `Early out of maprotate, waiting for WAD!`

```
Error: Unable to fetch file online_tu14_mp_english.wad.
```

Your Plutonium key is not valid. T5 loads no map without a real one, and players see *"Server is not running a map"*.

### Players are asked for a password, or can't join

`g_password` in your cfg must be empty:

```
set g_password ""
```

Old CoD4x volumes have `my_connect_password` there. Empty it and restart.

### The server doesn't appear in the server list

- **CoD4x:** `Server needs to provide a valid token in cvar sv_authtoken`. Get [a token](games.md#cod4x-modern-warfare).
- **CS2 and Sandstorm** need a token in `PLUTAINER_STEAM_GSLT`. [CS2](games.md#the-source-games-cs2-l4d2-hl2dm), [Sandstorm](games.md#insurgency-sandstorm-sandstorm).
- **CoD1, United Offensive, CoD2:** players must set **Source** to **Internet** in the server browser, and refresh. In CoD2's filters, turn modded servers on. Check that `PLUTAINER_DEDICATED` is not `1`.
- **Plutonium:** `Could not send heartbeat to nix! … 401` means that your key was rejected.
- **All:** the UDP port must be open in your firewall, and forwarded in your router.

### Players are refused by a CoD2 server

- **"Different version", with a link to CoD2x:** your server is `cod2x`, which only takes players with CoD2x. `cod2` takes both.
- **An "unpure" or checksum message:** your files differ from the player's. Mount an up-to-date Steam install, with every `.iwd` or `.pk3` in it unchanged. The same goes for CoD1 and United Offensive.

### My CoD1 `server.cfg` is ignored

The game has a file of that name itself. Plutainer refuses to start with it. Call yours `dedicated.cfg`. CoD2 has [five such names](games.md#call-of-duty-and-united-offensive-cod1-coduo).

### `steam_api.so not found` (CoD4x), or every player has the id 0

Player IDs come from Steam, and your image is from before 26 December 2026, when it lacked that library. Update the image. The log then says `Steam: Server connected successfully`; the server must be able to reach Steam for that. IW4MAdmin sees everyone as new afterwards.

---

## Health and monitoring

### `docker ps` says unhealthy but the server seems fine

The check wants a loaded map, not just a process that runs. See the reason with:

```sh
docker exec <container> ./healthcheck.sh
```

### Unhealthy containers aren't restarting

Docker does not do that. Add [Autoheal](healthcheck.md#auto-restarting-unhealthy-servers).

### An external query tool sees nothing, but the container is healthy

T5 and T6 only answer whitelisted addresses. Add the tool's to [`PLUTAINER_RCON_WHITELIST`](iw4madmin.md#the-whitelist-rule-that-catches-everyone).

---

## RCON and IW4MAdmin

### `No RCON password is set in this server's config, so RCON is disabled`

That is the default. [Set one](rcon.md#set-a-password-first).

### `No rconpassword set on server or password is shorter than 8 characters`

CoD4x needs at least 8 characters.

### IW4MAdmin connects to some games but not T5/T6

```
Not monitoring server due to uncorrectable errors
NetworkException: Reached maximum retry attempts to send RCon data
```

They only answer whitelisted addresses. If IW4MAdmin is on another machine, [add its address](iw4madmin.md#the-whitelist-rule-that-catches-everyone). If it is not, check that `PLUTAINER_RCON_WHITELIST_GATEWAY` is not `false`.

### IW4MAdmin dies at startup after a fresh deploy

A server did not answer yet. Use `depends_on` with `condition: service_healthy`, as in [the example](../examples/with-iw4madmin.yml).

### IW4MAdmin is connected but sees no chat, joins or in-game commands

Check that `ManualLogPath` is the path inside IW4MAdmin's container, and that the file there is the live log. If you changed `PLUTAINER_MOD` and mount a single log file, recreate IW4MAdmin's container. If that is not it, see [the symlink trap](iw4madmin.md#the-symlink-trap-no-events-at-all).

### IW4MAdmin stops responding to in-game commands after a while

Look at the size of the game log. When it gets too large, the game stops writing it, while RCON goes on. Restart the server, and turn [log rotation](volumes-and-configs.md#rotation) back on if you turned it off.

---

## Configs

### My config edits don't take effect

Restart the container, and check that you edited the file in `app/configs/`, not one under `runtime/`.

### An image update didn't change my config

Plutainer never changes a config you have. [Compare it with today's default](games.md#bundled-configs) in `app/configs/.defaults/`. To start over with that, delete yours and restart.

### What are the `// [Plutainer]` comments in my config?

They mark [what Plutainer changed](games.md#bundled-configs) in the author's file. You can edit all of it.

---

## SteamCMD games

### `Failed to install app '<id>' (Missing configuration)`

SteamCMD often fails like this the first time. Plutainer tries three times. If all fail, check that there is enough disk space, and raise `PLUTAINER_STEAM_ATTEMPTS`.

### `Failed to install app '<id>' (Invalid platform)`

Steam has no Linux version of it for anonymous downloads. Plutainer works around that for L4D2, so if you see it there, please report it. For an ID of your own in `PLUTAINER_STEAM_APP_ID`, there is no fix.

### Sandstorm runs but stays `unhealthy`

Remove `PLUTAINER_STEAM_GSLT` for a test. If the server gets healthy, Steam rejects your token. It has to be for app `581320`, not `581330`.

### My world wasn't saved when I stopped the container

Set `stop_grace_period: 90s`, and remove `stop_signal: SIGKILL` if your compose file has it.

### The disk filled up

The server is in your app volume, under `app/runtime/steam/<game>/`. You can delete that to download it again, without losing worlds or configs.

---

## Nebula

### `No DSPGAME.exe was found`

Mount the Dyson Sphere Program folder itself, not the one above it.

### `SteamAPI_Init() failed`

Update the image. If it stays, delete `app/runtime/nebula/` and restart. Your saves are elsewhere and stay.

### Nebula stopped working after a game update

Nebula may not work with the new version of the game yet. Set `PLUTAINER_NEBULA_VERSION` to a version that fits your game files. Players need the same one.

### Nebula cannot find a save

Leave `PLUTAINER_NEBULA_SAVE` unset to load the newest. If you set it, write the name without `.dsv`. Saves are in `app/runtime/gamedata/nebula/Dyson Sphere Program/Save/`.

---

## Still stuck?

Ask on Discord: <https://discord.gg/JekrGGWAUg>. Say which game you run, and bring the output of `docker logs <container>` and your compose file, both with the passwords, keys and tokens removed.
