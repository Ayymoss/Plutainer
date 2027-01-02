# Plutainer

Run a dedicated game server in Docker. One image, sixteen games, configured with environment variables.

```yaml
services:
  my-server:
    image: ghcr.io/ayymoss/plutainer:latest
    ports: ["4976:4976/udp"]
    volumes:
      - /path/to/BO2/files:/home/plutainer/gamefiles:ro
      - ./my-server:/home/plutainer/app   # user 1000 must be able to write here
    environment:
      PLUTAINER_GAME: t6zm
      PLUTO_SERVER_KEY: your-key-here
    restart: unless-stopped
```

This is a Black Ops II zombies server. Plutainer downloads what it needs and writes a working config on first start. You bring the game files you own and, for some games, a free key.

**[→ Start here: the Quickstart](docs/quickstart.md)**

**Want several servers behind one address, with an admin tool?** [Plulocity's quickstart](https://github.com/Ayymoss/Plulocity/blob/main/docs/quickstart.md) sets up Plutainer servers, the Plulocity proxy and IW4MAdmin with one command.

## Supported games

| Game | `PLUTAINER_GAME` | Notes |
| --- | --- | --- |
| World at War (T4) | `t4mp`, `t4sp` | Plutonium. Needs a server key |
| Black Ops (T5) | `t5mp`, `t5sp` | Plutonium. Needs a **valid** server key ([why](docs/games.md#t5-black-ops)) |
| Black Ops II (T6) | `t6mp`, `t6zm` | Plutonium. Needs a server key |
| Modern Warfare 3 (IW5) | `iw5mp` | Plutonium. Needs a server key |
| Modern Warfare 2 | `iw4x` | IW4x. Needs the current Steam release |
| Black Ops III | `boiii` | Ezz BOIII |
| Modern Warfare | `cod4x` | CoD4x, multiplayer. Needs a [token](docs/games.md#cod4x-modern-warfare) to be listed |
| Call of Duty 2 | `cod2`, `cod2x` | Start with `cod2`, which takes both stock and CoD2x players ([difference](docs/games.md#call-of-duty-2-cod2-cod2x)) |
| Call of Duty | `cod1` | Version 1.5, as on Steam |
| Call of Duty: United Offensive | `coduo` | Version 1.51, as on Steam |
| 7 Days to Die | `7dtd` | Installs itself, ~17 GB |
| Counter-Strike 2 | `cs2` | Installs itself, ~67 GB. Needs a [token](docs/games.md#the-source-games-cs2-l4d2-hl2dm) to be listed |
| Left 4 Dead 2 | `l4d2` | Installs itself, ~9 GB |
| Half-Life 2: Deathmatch | `hl2dm` | Installs itself, ~6 GB |
| Insurgency: Sandstorm | `sandstorm` | Installs itself, ~5 GB. Needs a [token](docs/games.md#insurgency-sandstorm-sandstorm) to be listed |
| Dyson Sphere Program | `nebula` | Nebula multiplayer mod |

The games that install themselves need no game files from you. All others do.

## Image tags

| Tag | What it is |
| --- | --- |
| `:latest`, `:v3` | The newest build, amd64 |
| `:3.1.0` and other versions | A release, which does not change |
| `:v2-final` | The last v2, and the last for [arm64](docs/games.md#architecture-support). No more updates |

**Coming from v2?** Your volume is upgraded on the first start, with the same compose file. [What changed](MIGRATION.md).

## Documentation

| If you want to… | Read |
| --- | --- |
| Get a first server running | [Quickstart](docs/quickstart.md) |
| Copy a compose file | [Examples](examples/) |
| Know what your game needs | [Games](docs/games.md) |
| Look up a setting | [Configuration](docs/configuration.md) |
| Find configs, logs, scripts and mods | [Volumes & configs](docs/volumes-and-configs.md) |
| Send commands | [RCON](docs/rcon.md) |
| Connect IW4MAdmin | [IW4MAdmin](docs/iw4madmin.md) |
| Join servers into one network behind a proxy | [Plulocity](docs/plulocity.md) |
| Know when a server counts as healthy | [Healthcheck & restarts](docs/healthcheck.md) |
| Fix something | **[Troubleshooting & FAQ](docs/troubleshooting.md)** |
| Upgrade from v2 or v1 | [Migration](MIGRATION.md) |

## What Plutainer does for you

- **Installs and updates the server** at every start. You can turn updates off.
- **Keeps your configs in one folder**, `app/configs/`, whatever the game, and never overwrites them.
- **Keeps the live logs in one folder**, `app/logs/`, for you and your admin tools.
- **Explains what is wrong.** With a wrong setting the container stays up and says why, instead of restarting for ever.
- **Reports real health.** A server is healthy when it has a map loaded, not just when it runs. Nebula only when it listens.

## Support

Discord: <https://discord.gg/JekrGGWAUg>, for setting up Plutainer and IW4MAdmin with it. Problems of the games or of Plutonium itself are out of scope. New to Docker? Start at <https://docs.docker.com/get-started/>.

## Credits

- Corey, for a production testing ground @ <https://cukservers.net/>
- HGM, for the name 'Plutainer' @ <https://hgmserve.rs/>
- The config authors credited in [Games](docs/games.md#bundled-configs).
- [zk_libcod](https://github.com/ibuddieat/zk_libcod) (MIT), [vcodlib](https://github.com/strfejump/vcodlib-1.5) (GPL-3.0)
  and [CoD2x](https://github.com/callofduty2x/CoD2x), which keep the CoD2 and CoD1 servers going, and
  [cod.pm](https://cod.pm) for keeping Activision's Linux servers available.
- [Nebula](https://github.com/NebulaModTeam/nebula) for DSP multiplayer, and
  [Goldberg Steam Emulator](https://gitlab.com/Mr_Goldberg/goldberg_emulator) for the
  Steam API replacement that it runs with (license included in the image).
