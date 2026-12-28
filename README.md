# Plutainer

Run a dedicated game server in Docker. One image, sixteen games, configured with environment variables.

```yaml
services:
  my-server:
    image: ghcr.io/ayymoss/plutainer:latest
    ports: ["4976:4976/udp"]
    volumes:
      - /path/to/BO2/files:/home/plutainer/gamefiles:ro
      - ./my-server:/home/plutainer/app
    environment:
      PLUTAINER_GAME: t6zm
      PLUTAINER_CONFIG_FILE: dedicated_zm.cfg
      PLUTO_SERVER_KEY: your-key-here
    restart: unless-stopped
```

`docker compose up -d` and you have a Black Ops II zombies server. Plutainer writes a working config on first start, so there is nothing to prepare beyond the game files you own.

**[→ Start here: the Quickstart](docs/quickstart.md)**

## Supported games

| Game | `PLUTAINER_GAME` | Notes |
| --- | --- | --- |
| World at War (T4) | `t4mp`, `t4sp` | Plutonium. Needs a server key |
| Black Ops (T5) | `t5mp`, `t5sp` | Plutonium. Needs a **valid** server key — [see why](docs/games.md#t5-black-ops) |
| Black Ops II (T6) | `t6mp`, `t6zm` | Plutonium. Needs a server key |
| Modern Warfare 3 (IW5) | `iw5mp` | Plutonium. Needs a server key |
| Modern Warfare 2 (IW4x) | `iw4x` | No key |
| Black Ops III | `boiii` | Ezz BOIII. No key |
| Modern Warfare (CoD4x) | `cod4x` | Multiplayer only. Needs a [masterserver token](docs/games.md#cod4x-modern-warfare) to appear in the server browser |
| Call of Duty 2 | `cod2`, `cod2x` | Start with `cod2`: it takes both stock and CoD2x players. [Which one?](docs/games.md#call-of-duty-2-cod2-cod2x) |
| Call of Duty | `cod1` | Version 1.5, the one Steam sells. No key |
| Call of Duty: United Offensive | `coduo` | Version 1.51, the one Steam sells. No key |
| 7 Days to Die | `7dtd` | Native Linux server. Installed by SteamCMD; no gamefiles mount |
| Counter-Strike 2 | `cs2` | Source 2. Installed by SteamCMD; ~67 GB. Needs a [GSLT](docs/games.md#the-source-games-cs2-l4d2-hl2dm) to be listed |
| Left 4 Dead 2 | `l4d2` | Source engine. Installed by SteamCMD; no gamefiles mount |
| Half-Life 2: Deathmatch | `hl2dm` | Source engine. Installed by SteamCMD; no gamefiles mount |
| Insurgency: Sandstorm | `sandstorm` | Unreal Engine 4. Installed by SteamCMD; ~4.7 GB. Separate query port. Needs a [GSLT](docs/games.md#insurgency-sandstorm-sandstorm) to be listed |
| Dyson Sphere Program | `nebula` | Nebula multiplayer mod. Supply your owned DSP files; Plutainer supplies the headless runtime; TCP 8469 |

Image: `ghcr.io/ayymoss/plutainer:latest`, amd64. arm64 hosts: pin `:v2-final`, the last arm64 build ([details](docs/games.md#architecture-support)).

**Coming from v2?** v3 upgrades an existing volume by itself on first start; there is nothing to change. [What changed](MIGRATION.md).

## Documentation

| If you want to… | Read |
| --- | --- |
| Get a first server running | [Quickstart](docs/quickstart.md) |
| Know what *your* game needs | [Games](docs/games.md) — files, keys, config names, ports |
| Look up an environment variable | [Configuration](docs/configuration.md) |
| Understand where configs and logs live | [Volumes & configs](docs/volumes-and-configs.md) |
| Send RCON commands | [RCON](docs/rcon.md) |
| Connect IW4MAdmin | [IW4MAdmin](docs/iw4madmin.md) |
| Join servers into one network behind a proxy | [Plulocity](docs/plulocity.md) |
| Know when a server counts as healthy | [Healthcheck & restarts](docs/healthcheck.md) |
| Fix something that's broken | **[Troubleshooting & FAQ](docs/troubleshooting.md)** |
| Copy a working compose file | [Examples](examples/) |
| Upgrade from v2 (automatic) or v1 | [Migration guide](MIGRATION.md) |

## What Plutainer does for you

- **Writes a working config on first start.** Community defaults are seeded into `app/configs/`, and never overwrite files you've edited.
- **Fetches the server binaries and mods.** Plutonium, IW4x and BOIII updaters run at startup; the servers for CoD4x, CoD1, United Offensive and CoD2 ship in the image; the SteamCMD games install themselves; Nebula and its Thunderstore dependencies update together. You supply base game files only for the games that need them.
- **Puts every config in one folder.** Edit `app/configs/whatever.cfg`; Plutainer symlinks it to wherever the engine expects it.
- **Keeps logs findable.** `app/logs/` holds a stable link to each active log file, wherever the game moved them.
- **Fails loudly, not endlessly.** A misconfiguration holds the container in `Up` with a readable error instead of a restart loop.
- **Reports real health.** CoD and SteamCMD healthchecks require a loaded map; Nebula requires its game-owned listener without touching the WebSocket session. No RCON password required.

## Support

Discord: <https://discord.gg/JekrGGWAUg> — for Plutainer setup and configuration, including IW4MAdmin.

Plutonium-specific game issues are out of scope, and some familiarity with Docker is assumed. New to Docker? Start at <https://docs.docker.com/get-started/>.

## Credits

- Corey, for a production testing ground @ <https://cukservers.net/>
- HGM, for the name 'Plutainer' @ <https://hgmserve.rs/>
- The config authors credited in [Games](docs/games.md#bundled-configs).
- [zk_libcod](https://github.com/ibuddieat/zk_libcod) (MIT), [vcodlib](https://github.com/strfejump/vcodlib-1.5) (GPL-3.0)
  and [CoD2x](https://github.com/callofduty2x/CoD2x), which keep the CoD2 and CoD1 servers going, and
  [cod.pm](https://cod.pm) for keeping Activision's Linux servers available.
- [Nebula](https://github.com/NebulaModTeam/nebula) for DSP multiplayer, and
  [Goldberg Steam Emulator](https://gitlab.com/Mr_Goldberg/goldberg_emulator) for the
  pinned headless Steam API compatibility layer (license included in the image).
