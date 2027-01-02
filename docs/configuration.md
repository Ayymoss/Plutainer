# Configuration

Every setting is an environment variable. To apply a change, run `docker compose up -d`; `docker restart` does not read the compose file again.

## Required

| Variable | Description |
| --- | --- |
| `PLUTAINER_GAME` | `t4mp`, `t4sp`, `t5mp`, `t5sp`, `t6mp`, `t6zm`, `iw5mp`, `iw4x`, `boiii`, `cod4x`, `cod1`, `coduo`, `cod2`, `cod2x`, `7dtd`, `cs2`, `l4d2`, `hl2dm`, `sandstorm` or `nebula`. [Which is which](games.md#at-a-glance) |
| `PLUTO_SERVER_KEY` | Plutonium games only (`t4*`, `t5*`, `t6*`, `iw5mp`). Key from <https://platform.plutonium.pw/serverkeys> |
| `PLUTAINER_CONFIG_FILE` | `t4sp` and `boiii` only, as they have two modes. The other games have [a default](games.md#at-a-glance). Name a file in `app/configs/`, not a path |

## Common

| Variable | Description | Default |
| --- | --- | --- |
| `PLUTAINER_PORT` | Game port | [per game](games.md#at-a-glance) |
| `PLUTAINER_RCON_PASSWORD` | Writes the [RCON password](rcon.md) into your config at startup. Unset or empty leaves the config as it is | unset |
| `PLUTAINER_SERVER_NAME` | The server's name on SteamCMD games. On Call of Duty and Nebula it only shows in Plutainer's log; set `sv_hostname` in the cfg there | unset |
| `PLUTAINER_MOD` | Call of Duty only. The mod's folder, as `mods/<name>`. On BOIII a Steam Workshop ID | unset |
| `PLUTAINER_MAP_ROTATE` | Call of Duty only. `false` leaves out the automatic `+map_rotate`, so your cfg or playlist picks the map. [Not used on BOIII](games.md#boiii-black-ops-iii) | `true` |
| `PLUTAINER_EXTRA_ARGS` | Extra arguments for the launch command | unset |
| `PLUTAINER_AUTO_UPDATE` | `false` skips the update at startup, once the game is installed | `true` |
| `PLUTAINER_GAME_BETA` | `true` runs the game client's [beta builds](games.md#beta-builds). BOIII and IW4x only | `false` |
| `PLUTAINER_HEALTHCHECK` | `false` turns the [healthcheck](healthcheck.md) off | `true` |
| `PLUTAINER_SKIP_SEED` | `true` does not create the default configs | `false` |
| `PLUTAINER_USE_RAW_CONFIGS` | `true` keeps cfg files where the game reads them, not in `app/configs/`. Call of Duty only. [Details](volumes-and-configs.md#raw-configs-mode) | `false` |
| `PLUTAINER_LOG_SYMLINKS` | `false` stops the links in `app/logs/`, and log rotation with them | `true` |
| `PLUTAINER_LOG_POLL_INTERVAL` | Seconds between two looks for new logs | `2` |
| `PLUTAINER_LOG_MAX_SIZE` | [Rotate](volumes-and-configs.md#rotation) a game log at this size: `64M`, `1G` or bytes. `0` turns rotation off | `64M` |
| `PLUTAINER_LOG_KEEP` | How many old copies to keep. `0` keeps none | `1` |
| `PLUTAINER_LOG_ROTATE` | `false` turns rotation off | `true`; `false` on SteamCMD games and Nebula |
| `PLUTAINER_LOG_PRUNE_DIRS` | Folders in which not to look for logs, separated by `:`. Setting it replaces the default | the install folder on SteamCMD games and Nebula |

> **Don't set the RCON password in `PLUTAINER_EXTRA_ARGS`.** `rcon-cli` cannot read it from there.

## How values are read

- **On/off settings** accept `true`/`false`, `1`/`0`, `yes`/`no` and `on`/`off`, in any case. Empty means the default. So does anything else, with a `[WARN]` at startup; only `PLUTAINER_GAME_BETA` stops the server then.
- **Unknown `PLUTAINER_*` names** are reported with a `[WARN]`, and the nearest known name.

## Game-specific

### Call of Duty

| Variable | Description | Applies to |
| --- | --- | --- |
| `PLUTO_MAX_CLIENTS` | Maximum players (`sv_maxclients`). Unset, your cfg decides | Plutonium |
| `IW4X_NET_LOG_IP` | `IP:port` to send the game log to (`g_log_add`) | IW4x |
| `PLUTAINER_COD4X_AUTH_TOKEN` | Masterserver token, [needed to be listed](games.md#cod4x-modern-warfare) | CoD4x |
| `PLUTAINER_COD4X_AUTHORIZE_MODE` | `sv_authorizemode` when there is no token (default `-1`) | CoD4x |
| `PLUTAINER_DEDICATED` | `2` public, `1` LAN, which keeps the server out of the server list, except with CoD2x (default `2`) | CoD4x, CoD1, United Offensive, CoD2 |
| `PLUTAINER_RCON_WHITELIST` | More addresses that may send RCON, separated by commas. [When you need it](iw4madmin.md#the-whitelist-rule-that-catches-everyone) | T5, T6 |
| `PLUTAINER_RCON_WHITELIST_GATEWAY` | `false` does not whitelist the Docker gateway (default `true`) | T5, T6 |
| `PLUTAINER_IW4MADMIN_SCRIPTS` | `true`, or a branch, tag or commit: installs [IW4MAdmin's game scripts](iw4madmin.md#its-game-scripts) (default: none) | all |
| `PLULOCITY_PROXY` | The line that your [Plulocity](plulocity.md) proxy shows for its servers. A secret. Unset, nothing of Plulocity is installed | all |
| `PLULOCITY_AGENT_PORT` | TCP port for the proxy to reach the server on. Needed with `PLULOCITY_PROXY`, and not allowed without | all |

### SteamCMD games

| Variable | Description | Applies to |
| --- | --- | --- |
| `PLUTAINER_MAX_CLIENTS` | Player slots (default `10` on CS2, `16` on L4D2 and HL2:DM, the game's own on Sandstorm) | all but 7DTD |
| `PLUTAINER_START_MAP` | First map. On Sandstorm a travel URL such as `Oilfield?Scenario=Scenario_Refinery_Checkpoint_Security` | all but 7DTD |
| `PLUTAINER_STEAM_GSLT` | Game Server Login Token, needed to be listed, from <https://steamcommunity.com/dev/managegameservers> | CS2, Sandstorm |
| `PLUTAINER_CS2_GSLT` | Older name of `PLUTAINER_STEAM_GSLT`, still read | CS2, Sandstorm |
| `PLUTAINER_CS2_GAME_ALIAS` | Game mode, e.g. `competitive`, `casual`, `deathmatch` (default `competitive`) | CS2 |
| `PLUTAINER_CS2_LAN` | `1` restricts the server to LAN (default `0`) | CS2 |
| `PLUTAINER_QUERY_PORT` | Port for status queries (default `27131`) | Sandstorm |
| `PLUTAINER_SANDSTORM_MODE` | Game mode, e.g. `Checkpoint`, `CheckpointHardcore`, `Push`, `Firefight` | Sandstorm |
| `PLUTAINER_STEAM_BETA` | Steam branch to install, e.g. `latest_experimental` | all |
| `PLUTAINER_STEAM_BETA_PASSWORD` | Password of a private Steam branch | all |
| `PLUTAINER_STEAM_VALIDATE` | `true` checks every installed file. Slow; for a corrupted install | all |
| `PLUTAINER_STEAM_ATTEMPTS` | How often to try an install (default `3`) | all |
| `PLUTAINER_STEAM_APP_ID` | Another Steam app ID, for testing | all |

### Nebula

| Variable | Description |
| --- | --- |
| `PLUTAINER_NEBULA_VERSION` | `latest` (default) updates at every start; a version such as `0.9.22` stays on that |
| `PLUTAINER_NEBULA_MODS` | [Extra Thunderstore packages](games.md#dyson-sphere-program-with-nebula-nebula), separated by commas: `Owner-Package` or `Owner-Package:1.2.3` |
| `PLUTAINER_NEBULA_SAVE` | Save to load, without `.dsv`. Unset loads the newest, or creates one |
| `PLUTAINER_NEBULA_NEW_GAME` | `true` starts a new game **at every start**, from `nebulaGameDescSettings.cfg`. Remove it once you have the game you want |
| `PLUTAINER_NEBULA_UPS` | Fixed simulation speed in updates per second, 5 to 240 |
| `PLUTAINER_NEBULA_SERVER_PASSWORD` | Password to join |
| `PLUTAINER_NEBULA_REMOTE_PASSWORD` | Turns on the [`/server` chat commands](rcon.md#nebula) and sets their password |
| `PLUTAINER_NEBULA_AUTO_PAUSE` | `true` pauses while nobody is connected, `false` does not |

## Ports

The default ports are in [Games](games.md#at-a-glance). Publish the port you set in `PLUTAINER_PORT` under the same number, so that what the server tells the server list is right:

```yaml
ports:
  - "28965:28965/udp"
environment:
  PLUTAINER_PORT: "28965"
```

Call of Duty uses **UDP**. IW4x also needs the same port over TCP if players download mods from your server. [7 Days to Die](games.md#7-days-to-die-7dtd) and [Sandstorm](games.md#insurgency-sandstorm-sandstorm) use several ports, and Nebula uses TCP.

## Legacy variables

The `PLUTO_*`, `IW4X_*` and `ALTER_*` names of v1 make the container refuse to start, and it says what to use instead. `PLUTO_SERVER_KEY`, `PLUTO_MAX_CLIENTS` and `IW4X_NET_LOG_IP` are still in use. See [MIGRATION.md](../MIGRATION.md#migration-plutainer-v1--v2).
