# Volumes & configs

Where everything lives, and why your configs are in one folder instead of scattered through the game tree.

## Two mounts

| Container path | What it is | Mount as |
| --- | --- | --- |
| `/home/plutainer/gamefiles` | Base game files you own | bind-mount, `:ro` |
| `/home/plutainer/app` | Server state, configs, logs | bind-mount or named volume |

The gamefiles mount is read-only and shareable — point ten servers at the same copy. Anything an updater downloads goes into `app/` instead, so don't stage binaries in the gamefiles mount.

The SteamCMD games (`7dtd`, `cs2`, `l4d2`, `hl2dm`, `sandstorm`) do not use `/home/plutainer/gamefiles` at all; SteamCMD installs them under the app volume instead. Nebula does use it: mount the root of your owned Dyson Sphere Program installation. Its bundled headless Steam API layer is copied only into `app/runtime/`; it never replaces the original DLL in this read-only mount.

## What appears in `app/`

Created on first start:

```
app/
  configs/            ← your *.cfg files (or serverconfig.xml for 7DTD)
  logs/               ← stable hardlinks to the active *.log files
  scripts/            ← your GSC scripts (Plutonium, IW4x)
  usermaps/           ← Workshop maps (BOIII)
  replaced-scripts/   ← scripts of yours that IW4MAdmin's took the place of, if any
  mods/               ← your mods (PLUTAINER_MOD=mods/<name>; 7 Days to Die)
  runtime/
    gamefiles/        ← symlinks into your read-only mount + writable game state
    plutonium/        ← Plutonium binaries and storage
    steam/<game>/     ← SteamCMD-managed install (SteamCMD games)
    gamedata/<game>/  ← worlds, saves, logs (SteamCMD games)
    nebula/nebula/    ← writable DSP + BepInEx/Nebula overlay
  .plutainer-version  ← layout marker
```

You edit `configs/`, `scripts/`, `usermaps/` and `mods/`. You read `logs/`. You can ignore `runtime/`.

## Your scripts, maps and mods

What you write yourself lives at the top of `app/`, beside `configs/`. The game still reads its usual path, which is a link to it:

| Game | `app/` folder | Linked from (under `app/runtime/`) |
| --- | --- | --- |
| `t4mp` | `scripts/` | `plutonium/storage/t4/raw/scripts/mp` |
| `t5mp`, `t5sp` | `scripts/` | `plutonium/storage/t5/scripts` |
| `t6mp`, `t6zm` | `scripts/` | `plutonium/storage/t6/scripts` |
| `iw5mp` | `scripts/` | `plutonium/storage/iw5/scripts` |
| `iw4x` | `scripts/` | `gamefiles/userraw/scripts` |
| `boiii` | `usermaps/` | `gamefiles/usermaps` |
| `iw4x`, `cod4x`, `cod1`, `coduo`, `cod2`, `cod2x` | `mods/` | `gamefiles/mods` |
| `t4mp`, `t4sp`, `t5mp`, `t5sp`, `t6mp`, `t6zm` | `mods/` | `plutonium/storage/<t4\|t5\|t6>/mods` |
| `7dtd` | `mods/` | `gamedata/7dtd/Mods` |

For T5, T6 and IW5, `scripts/` holds the same subfolders as before (`mp/`, `zm/`, `sp/`). For T4 it is the `mp/` folder itself: the rest of T4's `raw/scripts/` belongs to Plutonium's updater. BOIII Workshop maps in your gamefiles mount are linked into `usermaps/` as before. For 7DTD, `mods/` is in addition to the mods SteamCMD installs with the game. `PLUTAINER_MOD` keeps its value (`mods/<name>`). IW4x playlists (`*.info`) are kept in `configs/` beside `server.cfg` and linked into `userraw/`, like the cfgs.

IW5 mods stay where they were. Some things stay under `runtime/` on purpose, because the server writes them or they are edited in place: leaderboards, demos, 7DTD worlds, Nebula saves, T6 `gamesettings/` and `recipes/`. Back up `runtime/gamedata/` and `runtime/plutonium/storage/` if you care about those.

**Upgrading from v2 moves these for you, once.** On the first v3 start, a folder at the old path is moved into `app/` and replaced by the link; each move is written to `app/.plutainer-moves.log`. It is a rename on the same disk, so it is instant whatever the size. Nothing moves when:

- the old path is already a link (to `app/`, or somewhere you chose),
- it is a bind mount, or on another filesystem from `app/`,
- something is mounted inside it, or a folder in it is not writable by the container,
- the same name exists in both places. The log says which names; merge them by hand and empty the old folder, and the next start finishes the job.

It never moves half a folder: if one entry cannot move, the ones already moved are put back. To see what the first start will do, run the preview with the same game, mounts and mod as the server:

```bash
docker run --rm -e PLUTAINER_GAME=t6zm   -v /path/to/game_files:/home/plutainer/gamefiles:ro -v ./server-data:/home/plutainer/app   --entrypoint /home/plutainer/.plutainer/migrate-v2-to-v3.sh ghcr.io/ayymoss/plutainer:latest --dry-run
```

In every one of those cases the server runs from the old path, exactly as it did on v2. The volume's `.plutainer-version` changes from `2` to `3`. Rolling back to `:v2-final` works either way, since it accepts `3` and follows the links (older v2 builds refuse a layout 3 volume). One exception: on BOIII, v2 turns `usermaps` back into a folder of the maps in your gamefiles mount, so a map you put only in `app/usermaps` is not seen until you return to v3 (it is not deleted).

For Nebula, `app/configs/` is linked as BepInEx's whole config directory, so `nebula.cfg`, `nebulaGameDescSettings.cfg`, `BepInEx.cfg` and configs generated by extra mods all persist there. DSP saves live at `app/runtime/gamedata/nebula/Dyson Sphere Program/Save/`.

## How configs actually work

Every game reads its config from a different place — `main/`, `admin/`, `userraw/`, `zone/`, `plutonium/storage/t6/`. Rather than make you learn each one, Plutainer keeps the real file in `app/configs/` and puts a symlink at the engine's path.

```
app/configs/dedicated_zm.cfg                             ← the real file, you edit this
app/runtime/plutonium/storage/t6/dedicated_zm.cfg  ────┘ ← symlink, the game reads this
```

Consequences worth knowing:

- **Edit in one place**, whatever the game.
- **RCON `writeconfig` writes through the symlink**, so it updates the real file in `configs/`.
- **If `PLUTAINER_MOD` is set**, the same config is also linked into the mod's config dir, so the engine finds it whether it looks in the base or mod-scoped location.
- **Nested configs stay put.** Files in subdirectories (gametype configs, mod configs) remain under `runtime/` at their engine path. Edit them there.
- **A real file at the engine path is never clobbered.** Plutainer warns and leaves it alone.

### Auto-lift

Put a config at the engine path by hand and Plutainer moves it into `app/configs/` on the next start, then links it back. One-time, no manual migration.

### Filename mismatches

If `PLUTAINER_CONFIG_FILE` names something that doesn't exist, the container refuses to start and prints a case-insensitive search of what it did find — so `Server.cfg` vs `server.cfg` is obvious immediately. Filenames stay case-sensitive; nothing is auto-renamed.

## Raw configs mode

`PLUTAINER_USE_RAW_CONFIGS=true` turns the symlink system off:

- The engine config dir under `app/runtime/…` becomes the source of truth
- `app/configs/` is ignored
- Seeds go straight to the engine dir

Use it when host-side tooling expects the real file at the engine path. You can toggle it between restarts, but Plutainer won't move existing files when you flip it — that part's yours.

## Logs

`app/logs/` holds a hardlink to the live log file for each basename. Game logs move around per game and per mod (`runtime/plutonium/storage/t5/mods/<mod>/logs/games_zm.log`), so the watcher surfaces them all in one predictable place. A hardlink *is* the log, not a pointer to it, so it reads the same from the host, from inside the container and from a sidecar, whatever the sidecar mounts.

If the log is on a different mount from `app/logs/` (a bind mount inside `runtime/`), a hardlink is impossible, even on the same disk, and the watcher falls back to a relative symlink, and says so in `docker logs`.

**Mounting into a sidecar: the directory or one file.**

```yaml
volumes:
  - ./t6zm-1/logs:/gamelogs/t6zm-1/logs:ro                                  # follows mod switches
  # or
  - ./t6zm-1/logs/games_zm.log:/gamelogs/t6zm-1/logs/games_zm.log:ro        # one file, as in v2
```

The directory mount is the better choice: when the live log changes (another `PLUTAINER_MOD`), the watcher replaces the link and the sidecar sees the new one. A single-file mount stays on the file it was given at container start until the sidecar is recreated, exactly as it did in v2. A file mount also needs the log to exist first, or Docker creates a directory at that path, so start the sidecar after the server (`depends_on: condition: service_healthy`).

Before v3 these were symlinks, and a directory mount silently broke any reader that judges "has this file grown?" by size, IW4MAdmin included: see [IW4MAdmin](iw4madmin.md#the-symlink-trap-no-events-at-all).

Disable with `PLUTAINER_LOG_SYMLINKS=false`; tune with `PLUTAINER_LOG_POLL_INTERVAL`.

### Rotation

Game logs are rotated once they reach **64 MB**, keeping one previous copy alongside the live file (`games_mp.log.1`). Worst case is therefore ~128 MB per server — deliberately modest, because thirty servers each sitting on gigabyte logs adds up to tens of gigabytes nobody reads.

```yaml
environment:
  PLUTAINER_LOG_MAX_SIZE: "64M"   # 0 disables rotation entirely
  PLUTAINER_LOG_KEEP: "1"         # 0 keeps no copy at all
```

This is not just housekeeping. **A large enough log stops the server logging permanently.** CoD4x buffers log output and hands each chunk to `fwrite()`; when that write fails the engine prints a warning and drops the data, having already advanced its buffer. Nothing retries and nothing reopens the file, so the log is dead for the life of the process — and since IW4MAdmin reads in-game commands from the log, it looks like the admin tool has stopped responding even though RCON still works.

Rotation is copy-truncate: the live file is copied aside and then truncated in place. That is safe because every engine here opens its game log in **append mode** (CoD4x is literally `fopen(path, "ab")`), so the next write seeks to end-of-file and resumes at offset 0. Renaming would be wrong — the engine holds an open handle and would keep writing to the renamed file, so the path your admin tool reads would silently stop updating, which is the very failure being fixed.

Verified on the eleven pre-Nebula server types, and confirmed on a live CoD4x server: after truncation a map change wrote a fresh `InitGame:` line to the emptied file. Nebula disables copy-truncate rotation because Unity's file writer is not known to reopen in append mode.

Two related details, both for the benefit of log readers that track a byte offset:

- After truncating, Plutainer writes a one-line marker so the file is never seen at zero bytes. IW4MAdmin treats a zero offset as "no position yet" and re-syncs instead of reading, which would otherwise swallow the first batch of events after every rotation.
- A brand-new empty log is primed with the same kind of line, for the same reason — otherwise the first map's events on a fresh deployment are never ingested. Measured across eleven servers: the three whose logs happened to be empty missed their first event and caught the second; priming removes that.

## Trimming the gamefiles mount

Deleting files from the read-only mount is fine — Plutainer relinks from scratch on each start and removes links whose target is gone. Nothing needs rebuilding. What each game genuinely needs is in [Games](games.md#what-goes-in-the-gamefiles-mount).

## Permissions

The container runs as UID `1000`. If `docker logs` shows:

```
mkdir: cannot create directory '/home/plutainer/app/configs': Permission denied
```

fix ownership on the host:

```sh
sudo chown -R 1000:1000 ./your-server-dir
```

This usually bites when the directory was created with `sudo`.
