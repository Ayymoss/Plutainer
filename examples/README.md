# Examples

| File | What it is |
| --- | --- |
| [`single-server.yml`](single-server.yml) | One server. Start here |
| [`per-game.yml`](per-game.yml) | A block for **every** game. Copy the ones you want |
| [`multi-server.yml`](multi-server.yml) | Several servers that share game files |
| [`with-iw4madmin.yml`](with-iw4madmin.yml) | Servers with IW4MAdmin |
| [`nebula.yml`](nebula.yml) | Dyson Sphere Program with the Nebula mod |
| [`env.example`](env.example) | Keys and passwords, kept out of the compose file |

New to this? The [Quickstart](../docs/quickstart.md) goes through it step by step.

## To use one

1. Save it as `docker-compose.yml` in a folder of its own, and `env.example` as `.env` next to it. Don't commit `.env`.
2. Point the `/opt/game-files/…` paths at [your game files](../docs/games.md#what-goes-in-the-gamefiles-mount). The SteamCMD games have none.
3. Fill in the keys and passwords in `.env`.
4. Make each server's folder, which the container's user `1000` must be able to write to:

   ```sh
   mkdir t6zm-1 && sudo chown 1000:1000 t6zm-1
   ```

5. Run `docker compose up -d`.

If you change a port, change it in `ports:` and in `PLUTAINER_PORT`. Every server needs its own.
