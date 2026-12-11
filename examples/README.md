# Examples

Copy the one that matches what you're doing, adjust the paths, `docker compose up -d`.

| File | What it is |
| --- | --- |
| [`single-server.yml`](single-server.yml) | One server. Start here |
| [`per-game.yml`](per-game.yml) | One ready-made service block for **every** supported game — copy the ones you want |
| [`nebula.yml`](nebula.yml) | Dyson Sphere Program with the Nebula multiplayer mod |
| [`multi-server.yml`](multi-server.yml) | Several servers sharing one set of game files |
| [`with-iw4madmin.yml`](with-iw4madmin.yml) | Servers plus an IW4MAdmin sidecar |
| [`env.example`](env.example) | Keys and passwords, kept out of the compose file |

## The three things you must change

1. **The gamefiles path** — `/opt/game-files/…` in most examples. Point it at your own copy. Nebula needs the DSP root but no Steam login; the SteamCMD games need no gamefiles mount.
2. **`PLUTAINER_CONFIG_FILE`** — which config to run. Optional for most games (each has a default); required for `t4sp` and `boiii`, which serve two modes. Names are in [Games](../docs/games.md#at-a-glance).
3. **Ports** — one server per port. Most games publish UDP; follow each example's port block.

## Secrets

Put keys and RCON passwords in a `.env` file next to your compose file, and reference them as `${VARIABLE}`:

```
cp examples/env.example .env
```

`.env` is picked up automatically by `docker compose`. Don't commit it.

## New to this?

Read the [Quickstart](../docs/quickstart.md) first — it walks through the same thing with explanations.
