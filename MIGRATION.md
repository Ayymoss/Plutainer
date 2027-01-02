# Migration: Plutainer v2 → v3

**On amd64 there is nothing to do.** Pull `ghcr.io/ayymoss/plutainer:latest` (or `:v3`) and start it with the same compose file. On arm64, stay on `:v2-final`: v3 is for amd64 only.

On the first start, v3:

- moves your scripts, mods and BOIII Workshop maps out of `runtime/` to `app/scripts`, `app/mods` and `app/usermaps`, and IW4x playlists to `app/configs/`. It leaves links at the old paths and writes each move to `app/.plutainer-moves.log`. [What it leaves alone](docs/volumes-and-configs.md#your-scripts-maps-and-mods);
- logs `Upgraded volume layout 2 -> 3`.

To see beforehand what it will move, with your own game, paths and, if you have one, `-e PLUTAINER_MOD=...`:

```bash
docker run --rm \
  -e PLUTAINER_GAME=t6zm \
  -v /path/to/game-files:/home/plutainer/gamefiles:ro \
  -v ./t6zm-1:/home/plutainer/app \
  --entrypoint /home/plutainer/.plutainer/migrate-v2-to-v3.sh \
  ghcr.io/ayymoss/plutainer:v3 --dry-run
```

Other changes:

- **`docker stop` lets 7 Days to Die, Sandstorm and Nebula save** without `stop_signal: SIGTERM` in the compose file. The line does no harm.
- **`app/logs/` has hardlinks**, so another container can mount the whole folder. Mounting single files still works.
- **On/off settings accept more:** `true`/`false`, `1`/`0`, `yes`/`no` and `on`/`off`. So `PLUTAINER_AUTO_UPDATE: "0"`, which v2 ignored, now has an effect. A value or `PLUTAINER_*` name that Plutainer does not know gives a `[WARN]` at startup.

**Rolling back:** set the image to `ghcr.io/ayymoss/plutainer:v2-final`, which runs a v3 volume as it is. Older v2 builds refuse it. On BOIII, v2 does not see maps that are only in `app/usermaps`; they are there again when you return to v3.

---

# Migration: Plutainer v1 → v2

Do this with the current image. Its first start then goes on to v3 by itself.

v1 used other variable names and another volume layout, so v2 and later refuse to start with either, and list what they found.

## Path A — Stay on v1

Set the image to `ghcr.io/ayymoss/plutainer:v1-final` and run `docker compose up -d`. Everything else stays as it is. It gets no more updates, and says so at every start.

## Path B — Migrate

### Step 1 — Stop the container and back up

```bash
docker compose down
cp -a ./t6zm-1 ./t6zm-1.v1
```

Use your own folder: the one that your compose file mounts at `/home/plutainer/app`. You need the copy if you want to go back.

### Step 2 — Migrate the volume

```bash
docker run --rm \
  -v ./t6zm-1:/home/plutainer/app \
  --entrypoint /home/plutainer/.plutainer/migrate-v1-to-v2.sh \
  ghcr.io/ayymoss/plutainer:latest
```

Add `--dry-run` at the end to only see what it would do. It deletes none of your files, except for old entries in `app/logs/`. Afterwards:

- your `*.cfg` files are in `app/configs/`, with links at their old places;
- `app/gamefiles/` and `app/plutonium/` are in `app/runtime/`.

### Step 3 — Change the compose file

Set the image to `ghcr.io/ayymoss/plutainer:latest`, and rename the variables. All three old prefixes become `PLUTAINER_`:

| v1 | Now |
| --- | --- |
| `PLUTO_GAME` | `PLUTAINER_GAME`, same value |
| `IW4X_GAME` | `PLUTAINER_GAME: iw4x` |
| `ALTER_GAME` | `PLUTAINER_GAME: boiii` |
| `PLUTO_`, `IW4X_` or `ALTER_` with `CONFIG_FILE`, `PORT`, `HEALTHCHECK`, `MOD`, `SKIP_SEED`, `AUTO_UPDATE`, `SERVER_NAME` or `EXTRA_ARGS` | `PLUTAINER_` with the same ending, e.g. `PLUTAINER_CONFIG_FILE` |
| `PLUTO_SERVER_KEY`, `PLUTO_MAX_CLIENTS`, `IW4X_NET_LOG_IP` | unchanged |

### Step 4 — Start

```bash
docker compose up -d
docker compose logs -f
```

The log ends with `[INFO] Starting ...` and the game's own output. The container turns `healthy` once a map is loaded. If not, see [Troubleshooting](docs/troubleshooting.md).

## Rolling back to v1

Put back the copy from step 1, and the old compose file with the image `ghcr.io/ayymoss/plutainer:v1-final`:

```bash
docker compose down
mv ./t6zm-1 ./t6zm-1.v3 && mv ./t6zm-1.v1 ./t6zm-1
docker compose up -d
```

v1 does not find its files in a migrated volume, so changing only the image is not enough.
