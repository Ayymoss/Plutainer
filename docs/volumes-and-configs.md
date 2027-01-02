# Volumes & configs

## Two mounts

| Container path | What it is | Mount as |
| --- | --- | --- |
| `/home/plutainer/gamefiles` | [Game files you own](games.md#what-goes-in-the-gamefiles-mount). Not used by the SteamCMD games | read-only (`:ro`); servers can share it |
| `/home/plutainer/app` | Configs, logs, downloads and saves | one folder or named volume for each server |

## What appears in `app/`

```
app/
  configs/            ← your configs; edit these
    .defaults/        ← today's default configs, to compare with
  logs/               ← the live logs
  scripts/            ← your GSC scripts (Plutonium, IW4x)
  usermaps/           ← Workshop maps (BOIII)
  mods/               ← your mods
  replaced-scripts/   ← scripts of yours that IW4MAdmin's took the place of, if any
  runtime/            ← everything else; leave it alone
```

**What to back up:** everything but `runtime/`, and in there `runtime/gamedata/` (worlds and saves) and, for Plutonium, `runtime/plutonium/storage/`.

## Your scripts, maps and mods

The game reads these through a link at its usual path:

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

For T5, T6 and IW5, `scripts/` has the game's subfolders (`mp/`, `zm/`, `sp/`). For T4 it is the `mp/` folder itself. Scripts for `t4sp` and mods for IW5 have no folder here and stay in `runtime/`.

To use a mod, set `PLUTAINER_MOD=mods/<name>`. 7 Days to Die loads every mod in the folder.

**If you come from v2,** the first start moves these folders here and leaves the links. It writes each move to `app/.plutainer-moves.log`. A folder stays where it is, and in use, if:

- you made it a link or a bind mount, or something is mounted inside it,
- it is on another filesystem than `app/`, or the container cannot write to it,
- both places have a file of the same name. The log says which. Merge them, empty the old folder and restart.

You can [see beforehand](../MIGRATION.md#migration-plutainer-v2--v3) what it will move.

## How configs work

Each game reads its config from another place. Plutainer keeps the real files in `app/configs/` and links them to there:

```
app/configs/dedicated_zm.cfg                         ← the real file, you edit this
app/runtime/plutonium/storage/t6/dedicated_zm.cfg    ← a link to it, the game reads this
```

- **Restart the server after an edit.** The game reads its config when it starts.
- **With `PLUTAINER_MOD`**, the configs are linked into the mod's folder too.
- **Configs in subfolders**, such as those for gametypes, stay in `runtime/`. Edit them there.
- **A real file where the link should be** is left alone, with a warning. But if it is the one that `PLUTAINER_CONFIG_FILE` names, it is moved to `app/configs/`. A different one that was there is kept as `<name>.bak-<date>`.
- **Nebula's** whole config folder is `app/configs/`.

## Raw configs mode

With `PLUTAINER_USE_RAW_CONFIGS=true`, the files in the game's own folder under `app/runtime/` count, and `app/configs/` is ignored. Use it if a tool on the host needs the real file there. Plutainer does not move files when you switch.

It is for the Call of Duty games only. On SteamCMD games, leave it off: the server would not get your configs.

## Logs

`app/logs/` always has the live log under its own name, whichever mod the game writes it for. It is a hardlink, so it is the log itself and not a pointer to it.

To give another container the logs, mount the folder:

```yaml
volumes:
  - ./t6zm-1/logs:/gamelogs/t6zm-1/logs:ro
```

You can mount a single file too, but it stays the old log when you change `PLUTAINER_MOD`, until you recreate that container. The file also has to exist first, or Docker creates a folder of that name. So start the other container after the server, with `depends_on` and `condition: service_healthy`.

If the log is on another mount than `app/logs/`, a hardlink is not possible. Then it is a symlink, and the log says `symlink (no hardlink possible: the log is on another mount)`. [IW4MAdmin cannot read that](iw4madmin.md#the-symlink-trap-no-events-at-all) through a mounted folder.

### Rotation

A game log is rotated at **64 MB**, with one old copy beside it (`games_mp.log.1`), so it takes up to about 128 MB. [`PLUTAINER_LOG_MAX_SIZE` and `PLUTAINER_LOG_KEEP`](configuration.md#common) change that.

**Keep it on.** When a log gets too large to write, the game stops logging until it is restarted, and IW4MAdmin no longer sees commands that players type.

It is off for the SteamCMD games and Nebula. It empties the log in place, which only works if the game always writes at the end of the file, and that is not certain for these.

## Permissions

The container runs as user `1000`. If its log says

```
[ERROR] The app volume at /home/plutainer/app is not writable by this container.
```

give it the folder on the host, and restart it:

```sh
sudo chown -R 1000:1000 ./your-server-dir
```

This happens when the folder was made with `sudo`, or by Docker because it did not exist.
