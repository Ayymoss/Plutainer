# Games

What each game needs from you. Find yours in the table, read [what goes in its gamefiles mount](#what-goes-in-the-gamefiles-mount), then [its notes](#per-game-notes).

## At a glance

| Game | `PLUTAINER_GAME` | Key or token | Default port | Configs (**default** in bold) |
| --- | --- | --- | --- | --- |
| World at War | `t4mp` | Plutonium key | 28960 | **`server.cfg`** |
| World at War zombies, co-op | `t4sp` | Plutonium key | 28960 | `server_zm.cfg` or `server_coop.cfg`, name one |
| Black Ops | `t5mp` | Plutonium key, [must be valid](#t5-black-ops) | 28960 | **`dedicated.cfg`** |
| Black Ops zombies | `t5sp` | Plutonium key, [must be valid](#t5-black-ops) | 28960 | **`dedicated_sp.cfg`** |
| Black Ops II | `t6mp` | Plutonium key | 4976 | **`dedicated.cfg`** |
| Black Ops II zombies | `t6zm` | Plutonium key | 4976 | **`dedicated_zm.cfg`** |
| Modern Warfare 3 | `iw5mp` | Plutonium key | 27016 | **`server.cfg`** |
| Modern Warfare 2 | `iw4x` | none | 28960 | **`server.cfg`**, `serverlan.cfg`, `partyserver.cfg`, `partyserverlan.cfg` |
| Black Ops III | `boiii` | none | 27017 | `server.cfg` or `server_zm.cfg`, name one |
| Modern Warfare | `cod4x` | [masterserver token](#cod4x-modern-warfare), to be listed | 28960 | **`server.cfg`** |
| Call of Duty 2 | `cod2`, [`cod2x`](#call-of-duty-2-cod2-cod2x) | none | 28960 | **`dedicated.cfg`** |
| Call of Duty | `cod1` | none | 28960 | **`dedicated.cfg`** |
| Call of Duty: United Offensive | `coduo` | none | 28960 | **`dedicated.cfg`** |
| 7 Days to Die | `7dtd` | none | 26900 UDP and TCP, 26901-26903 UDP | **`serverconfig.xml`** |
| Counter-Strike 2 | `cs2` | [Steam token](#the-source-games-cs2-l4d2-hl2dm), to be listed | 27015 | **`server.cfg`** |
| Left 4 Dead 2 | `l4d2` | none | 27015 | **`server.cfg`** |
| Half-Life 2: Deathmatch | `hl2dm` | none | 27015 | **`server.cfg`** |
| Insurgency: Sandstorm | `sandstorm` | [Steam token](#insurgency-sandstorm-sandstorm), to be listed | 27102, query 27131 | **`Game.ini`**, `MapCycle.txt`, `Admins.txt` |
| Dyson Sphere Program (Nebula) | `nebula` | none | 8469 TCP | **`nebula.cfg`**, `nebulaGameDescSettings.cfg` |

Ports are UDP unless it says otherwise. Plutonium keys are free from <https://platform.plutonium.pw/serverkeys>.

Plutainer creates these configs in `app/configs/` on first start. `PLUTAINER_CONFIG_FILE` names the one to run, which can also be your own file in that folder.

## What goes in the gamefiles mount

Mount it read-only at `/home/plutainer/gamefiles`. Any number of servers can share one copy. Mount the folder that has the named files and folders directly inside it.

**The SteamCMD games need no mount.** `7dtd`, `cs2`, `l4d2`, `hl2dm` and `sandstorm` [install themselves](#the-steamcmd-games-7dtd-cs2-l4d2-hl2dm-sandstorm).

**Nebula** needs the folder of your Dyson Sphere Program installation, with `DSPGAME.exe` at the top. A `BepInEx/` in it is ignored.

### Plutonium (T4, T5, T6, IW5)

The game's base install: `zone/` and `main/` (T6: `zone/`). Plutonium itself, about 500 MB, is downloaded into `app/runtime/plutonium/` on first start.

### IW4x

**The current Steam release of Modern Warfare 2**: `main/`, `zone/english/` and `localization.txt` from its folder.

> **Don't use an older install.** IW4x does not support it, and the first start can take down the host. IW4x converts 32-bit fastfiles with one process per CPU core. The Steam release needs that for about 130 files, which takes half a minute and about 3 GB of memory. An older install, which has `binkw32.dll`, `mss32.dll` and a `zone/dlc/` folder, has its campaign converted too, and can run out of memory and start over each time.

To keep the first start from taking every core on a shared host, set `cpus: "4"` on the service. It takes longer then, but needs the same memory. Start several IW4x servers one after the other.

The first start downloads 1–2 GB, and the converted files take about 4 GB for each server. Later starts skip both.

**The official DLC maps are in neither the Steam release nor the download:** `mp_abandon`, `mp_compact`, `mp_complex`, `mp_crash`, `mp_fuel2`, `mp_overgrown`, `mp_storm`, `mp_strike`, `mp_trailerpark` and `mp_vacant`. To use them, copy each map's `.ff` and `_load.ff` from an older install's `zone/dlc/` into a `zone/dlc/` folder in your mount.

To save space, IW4x's own [`iw4x/shrink`](https://github.com/iw4x/shrink) removes what a server does not read, from 12 GB to 6.4 GB in our test. It changes the folder it runs on, so use a copy, and it wants an `iw4x/` folder to exist:

```bash
cp -a "Call of Duty Modern Warfare 2" mw2-server && mkdir -p mw2-server/iw4x
python3 shrink.py mw2-server && rmdir mw2-server/iw4x
```

### BOIII

The Black Ops III dedicated server files: `BlackOps3_UnrankedDedicatedServer.exe`, `zone/`, `machinecfg`, `codlogo.bmp`, `steam_api64.dll`, `steamclient64.dll`, `tier0_s64.dll` and `vstdlib_s64.dll`. BOIII itself is downloaded.

Workshop maps go in `usermaps/<map name>/`, in the mount or in `app/usermaps/`. Each has the map's `workshop.json` and `zone/`.

### CoD4x

`main/` and `zone/`. Nothing else of the install is read, and nothing is downloaded on first start.

### CoD1, United Offensive and CoD2

The game folder from Steam, as it is. Only these parts are read:

| Game | Needed |
| --- | --- |
| `cod1` | `Main/` and `localization.txt` |
| `coduo` | `Main/`, `uo/` and `localization.txt` |
| `cod2`, `cod2x` | `main/` and `localization.txt` |

United Offensive installs into the Call of Duty folder, so **one copy serves both `cod1` and `coduo`**. Custom maps (`.pk3`, `.iwd`) go in `main/` or `uo/`, or in a mod.

**Never delete paks to save space.** Players are refused if the server has other paks than they do. [`tools/slim-paks.py`](../tools/slim-paks.py) from this repository makes a smaller copy that players can still join, by emptying images, sounds and videos. CoD1 with United Offensive goes from 2.1 GB to 361 MB, CoD2 from 3.5 GB to 887 MB. Use the copy for servers only, not to play:

```bash
python3 tools/slim-paks.py "/path/to/Call of Duty" /opt/game-files/IW1ServerFiles
```

## Per-game notes

### T5 (Black Ops)

**The server key must be a real one.** T4, T6 and IW5 start with any key, but T5 downloads a file with it and never loads a map without:

```
Error: Unable to fetch file online_tu14_mp_english.wad.
Early out of maprotate, waiting for WAD!
```

Players then see *"Server is not running a map"*.

### IW4x (Modern Warfare 2)

`server.cfg` is the normal dedicated server. The `partyserver` configs run a lobby from playlists (`*.info`, also in `app/configs/`), and those with `lan` are for LAN. The map rotation in `server.cfg` is Plutainer's, as IW4x ships none that is active.

**Each start uses 5–6 requests to GitHub's API**, which allows 60 an hour for your public IP. If you restart often, set `PLUTAINER_AUTO_UPDATE: "false"` and update when you choose:

```bash
docker exec -w /home/plutainer/app/runtime/gamefiles <container> ./iw4x-launcher --skip-launch --no-self-update
docker restart <container>
```

**Don't put files of your own in `zone/patch/` or `zone/zonebuilder/`.** They belong to the updater. Scripts go in `app/scripts/`, mods in `app/mods/`.

### BOIII (Black Ops III)

Plutainer runs **Ezz BOIII**, for multiplayer and zombies. If you ran `t7x`, set `PLUTAINER_GAME=boiii`; everything else stays the same.

**These config lines load the first map.** `PLUTAINER_MAP_ROTATE` has no effect here:

```
set sv_lobby_mode "zm"     // which lobby to host: mp or zm
set sv_skip_lobby "1"      // start the first map in sv_maprotation; 0 waits in the lobby, for playlists
set sv_maprotation "gametype zclassic map zm_tomb"
```

Don't add `+map_rotate` yourself. It runs before the zombies lobby exists, and the server ends with `Could not load default asset '' for asset type 'rawfile'`.

- **`PLUTAINER_MOD` is a Steam Workshop ID**, not a folder name.
- **Your own build of `boiii.exe`** in `app/runtime/gamefiles/` is replaced at the next start, unless you set `PLUTAINER_AUTO_UPDATE=false`. That also turns off BOIII's own updater.
- **Keep your files out of `app/runtime/boiii/`**, except for `user/`. The updater deletes what it does not know.

### CoD4x (Modern Warfare)

Multiplayer only.

**To be in the server browser, it needs a masterserver token** of 32 characters, from <http://cod4master.cod4x.ovh>. Set it as `PLUTAINER_COD4X_AUTH_TOKEN`. Without one the server runs, and players can join by its address, but the log says:

```
Can not register server on the masterserver. Server needs to provide a valid token in cvar sv_authtoken.
```

- **Slots** come from `sv_maxclients` in your cfg, 64 at most. Browsers leave out those reserved by `sv_privateclients`.
- **The RCON password needs at least 8 characters.** With a shorter one, every command gets `No rconpassword set on server or password is shorter than 8 characters`.
- **The server updates itself**, and the newer version stays in your volume. `PLUTAINER_AUTO_UPDATE=false` only keeps Plutainer from replacing it with a newer one from the image.

### Call of Duty 2 (`cod2`, `cod2x`)

**Take `cod2` unless you have a reason not to.** Both are Activision's 1.3 server. They differ in their add-on, which decides who can join:

| | `cod2` | `cod2x` |
| --- | --- | --- |
| Add-on | [zk_libcod](https://github.com/ibuddieat/zk_libcod) | [CoD2x](https://github.com/callofduty2x/CoD2x) |
| Players with the plain Steam game | **join** | refused, with a link to CoD2x |
| Players with CoD2x | join | join |
| Bans go by | the CD key | the player's hardware |
| Updates | with the image | by itself; `PLUTAINER_AUTO_UPDATE=false` stops it |

`cod2x` suits a competitive or private community whose players will install CoD2x. Its bans are harder to get around, and it blocks known cheats. On a public server you give up most of the players. You can change `PLUTAINER_GAME` between the two later, on the same volume.

**To ban on `cod2x`:** `rcon-cli status` lists the client numbers, `rcon-cli banClient <number>` bans one, and `rcon-cli unbanAll` lifts all bans.

**Players on versions 1.0 and 1.2** can join `cod2` if you turn on the lines for that in `dedicated.cfg` and publish the two extra UDP ports. Their ID is always `0`, so you cannot ban them by ID.

Config names, listing, player IDs and mods are as in the next section.

### Call of Duty and United Offensive (`cod1`, `coduo`)

Activision's servers, versions 1.5 and 1.51, which are what Steam sells. Version 1.1 of CoD1 is not supported.

**Don't call your config `server.cfg`.** CoD1 has one inside its own files and would read that. The same goes for `server_tdm.cfg`, `server_dm.cfg`, `server_sd.cfg`, `server_hq.cfg` and `server_ctf.cfg` in CoD2. Plutainer refuses to start with a name that is taken.

**The RCON password is called `rconPassword`** in these two, not `rcon_password`. `PLUTAINER_RCON_PASSWORD` sets the right one.

**Downloads from the server are a risk on `coduo`.** Servers of this age have a hole that lets anyone download any file through them, including your config with the RCON password. On `cod1` the add-on [vcodlib](https://github.com/strfejump/vcodlib-1.5) closes it, according to its source. United Offensive has nothing like it, so leave `sv_allowDownload "0"` unless you need custom maps. If you turn it on, use an RCON password that you use nowhere else.

**Listing** works without a key. Players must set **Source** to **Internet** in the server browser. `PLUTAINER_DEDICATED=1` keeps a server out of the list, except with `cod2x`: don't let the internet reach that one's port if it is to stay private.

**Player IDs.** Players on your own network get the ID `0` on `cod1`, `coduo` and `cod2`, as their CD key is not checked. `set net_lanauthorize "1"` has it checked, but then they usually cannot join.

**PunkBuster** is off, as its servers are gone.

**Mods** go in `app/mods/<name>/`, with `PLUTAINER_MOD=mods/<name>`. In CoD1 and United Offensive, a mod that players have to download cannot be below `mods/`: the game refuses it as an "unsafe name". Put that one in `app/runtime/gamefiles/<name>/`, with `PLUTAINER_MOD=<name>`.

### The SteamCMD games (7DTD, CS2, L4D2, HL2:DM, Sandstorm)

**You need no game files and no Steam account.** SteamCMD downloads the server on first start and updates it on later ones, unless `PLUTAINER_AUTO_UPDATE=false`.

**You need disk space:** about 67 GB for CS2, 17 GB for 7DTD, 9 GB for L4D2, 6 GB for HL2:DM and 5 GB for Sandstorm. While a large one downloads, the container can show `unhealthy`. It recovers by itself, so watch `docker logs -f` instead.

**Steam may replace anything in `app/runtime/steam/<game>/`.** Worlds, saves and logs are in `app/runtime/gamedata/<game>/`, which it does not touch, and your configs in `app/configs/`.

**They save on `docker stop`.** Docker ends them after 10 seconds if they have not finished. For a large world, set `stop_grace_period: 90s`.

#### 7 Days to Die (`7dtd`)

`PLUTAINER_PORT` and `PLUTAINER_SERVER_NAME` are written into `serverconfig.xml`. Publish the game port over TCP and UDP, and the next three over UDP:

```yaml
ports:
  - "26900:26900/tcp"
  - "26900-26903:26900-26903/udp"
```

**Administration is a Telnet console**, on TCP port 8081. `PLUTAINER_RCON_PASSWORD` turns it on and sets its password, and `rcon-cli` then works without publishing anything. For a tool outside the container, publish it on a private address only, never on a public one:

```yaml
  - "127.0.0.1:8081:8081/tcp"   # or a private address of the host that the tool can reach
```

**Mods** go in `app/mods/`. `PLUTAINER_MOD` has no effect.

#### The Source games (`cs2`, `l4d2`, `hl2dm`)

RCON is Valve's, over **TCP on the game port**. Publish that only if a tool outside the container needs it.

**CS2** needs a Game Server Login Token for app `730` from <https://steamcommunity.com/dev/managegameservers> to be in the server browser. Set it as `PLUTAINER_STEAM_GSLT`. Without one, players can only join by address.

`PLUTAINER_CS2_GAME_ALIAS` has CS2 run that mode's own config, such as `gamemode_competitive.cfg`, after yours. So a few settings of yours, such as `bot_quota`, are overridden.

**L4D2** downloads the Windows files first and the Linux ones after, as Valve does not offer the whole server to Linux ([steam-for-linux#11522](https://github.com/ValveSoftware/steam-for-linux/issues/11522)). Plutainer does that by itself. The result is a native Linux server.

#### Insurgency: Sandstorm (`sandstorm`)

These files in `app/configs/` are linked to where the game reads them:

| File | Holds |
| --- | --- |
| `Game.ini` | Game mode settings, map voting and RCON |
| `MapCycle.txt` | One scenario per line: `(Scenario="Scenario_Refinery_Checkpoint_Security",Lighting="Day",Mode="Checkpoint")` |
| `Admins.txt` | One Steam64 ID per line. These players get the admin menu |
| `Engine.ini`, `Motd.txt` | Optional, yours to add |

**Publish two UDP ports.** The server browser and the healthcheck use the query port (`PLUTAINER_QUERY_PORT`):

```yaml
ports:
  - "27102:27102/udp"
  - "27131:27131/udp"
```

**To be listed, it needs a Game Server Login Token** for app `581320`, the game, not `581330`, the server. Get it from <https://steamcommunity.com/dev/managegameservers> and set it as `PLUTAINER_STEAM_GSLT`. With a token that Steam rejects, the server runs but answers no queries, so it stays `unhealthy` and is not listed.

> Sandstorm writes its whole command line to the log, **with the token**. Remove it before you post `docker logs` anywhere.

**First map and mode.** `PLUTAINER_START_MAP` has the map, then the scenario: `Oilfield?Scenario=Scenario_Refinery_Checkpoint_Security`. `PLUTAINER_SANDSTORM_MODE` sets the mode, e.g. `CheckpointHardcore`. Change `Mode=` in `MapCycle.txt` as well, or map votes switch back.

**Comments in `Game.ini` are lost**, as the server writes the file again when it stops. Your values stay. Bots are the usual thing to change:

```ini
[/Script/Insurgency.INSCoopMode]
MinimumEnemies=12
MaximumEnemies=38
AIDifficulty=0.5
```

`rcon-cli gamemodeproperty MaximumEnemies 30` changes one until the next map.

**RCON** has its own TCP port, `ListenPort` in `Game.ini` (27015). `PLUTAINER_RCON_PASSWORD` turns it on. `rcon-cli` needs no published port. For a tool on the host, publish `127.0.0.1:27015:27015/tcp`, and never a public address.

**Voice chat needs `network_mode: host`**, as its port is random at every start. `ports:` has no effect then, and RCON is open to the internet unless you limit it in `Game.ini`. Both of the last two lines are needed:

```ini
[Rcon]
bEnabled=True
ListenPort=27200
bUseBroadcastAddress=False
ListenAddressOverride=127.0.0.1
```

On the host network, each server needs a `ListenPort` of its own.

### Dyson Sphere Program with Nebula (`nebula`)

Plutainer runs the Windows game without a display, and installs BepInEx and the [Nebula](https://github.com/NebulaModTeam/nebula) multiplayer mod with what it depends on. Your game files are not changed. You need no Steam login: a [Steam API replacement](https://gitlab.com/Mr_Goldberg/goldberg_emulator) is in the image.

- **Memory:** the first start takes more than 3 GB, and about a minute.
- **Saves** are in `app/runtime/gamedata/nebula/Dyson Sphere Program/Save/`. A world is a `.dsv` and a `.server` file; copy both.
- **New worlds** are made from `app/configs/nebulaGameDescSettings.cfg`, if there is no save yet. Later starts load the newest save, or the one in `PLUTAINER_NEBULA_SAVE`.
- **Stopping saves the world.** Set `stop_grace_period: 90s` to give it time.
- **Settings of all mods** are in `app/configs/`.

**Versions.** Nebula updates to the latest stable version at every start. `PLUTAINER_NEBULA_VERSION` keeps it on one. `PLUTAINER_NEBULA_MODS` adds more from Thunderstore, separated by commas: `Owner-Package` updates, `Owner-Package:1.2.3` stays. Write `Owner/Package` if the owner's name has a hyphen. Taking one off the list removes it, but not its config. Players need the same version of Nebula and of every mod that affects multiplayer.

With `PLUTAINER_AUTO_UPDATE=false` nothing is updated, so leave it on for the first start.

## Beta builds

`PLUTAINER_GAME_BETA=true` runs the game client's beta instead of its stable release. It is not a beta of Plutainer.

| Game | What it installs |
| --- | --- |
| `boiii` | `boiii.exe` and the data files from BOIII's beta channel. BOIII's own updater is off then |
| `iw4x` | IW4x's pre-release. If there is none, the stable one |

Other games refuse to start with it. For a SteamCMD game, name the branch in `PLUTAINER_STEAM_BETA`.

To go back, remove the variable and recreate the container. It has no effect with `PLUTAINER_AUTO_UPDATE=false`, which keeps the build you have.

Don't pass BOIII's `-beta` in `PLUTAINER_EXTRA_ARGS`: it starts the server outside Plutainer's control.

## Architecture support

The image is for `linux/amd64` only. On an arm64 host, use `ghcr.io/ayymoss/plutainer:v2-final`, the last one built for it. It gets no updates, and runs only the Plutonium games and BOIII there.

## Bundled configs

Plutainer creates the default configs on first start and **never overwrites a file you have**. So changes to the defaults only reach new volumes. To compare, today's defaults are in `app/configs/.defaults/` (not for Nebula). `PLUTAINER_SKIP_SEED=true` turns them off.

| Game | Source |
| --- | --- |
| T4, T5, T6, IW5 | xerxes-at: [T4](https://github.com/xerxes-at/T4ServerConfigs), [T5](https://github.com/xerxes-at/T5ServerConfig), [T6](https://github.com/xerxes-at/T6ServerConfigs), [IW5](https://github.com/xerxes-at/IW5ServerConfig) |
| BOIII | [Dss0/t7-server-config](https://github.com/Dss0/t7-server-config) |
| IW4x | [iw4x/iw4-server-configs](https://github.com/iw4x/iw4-server-configs) |
| CoD4x | Adapted from [matracey/docker-cod4](https://github.com/matracey/docker-cod4) |
| 7 Days to Die | The installed server's own |
| All others | Written for Plutainer |

Changes to what these authors ship:

- **All passwords are empty**, as everyone knows the ones in a public image.
- **The example `rconWhitelistAdd` lines are commented out.** They would block your own tools.
- **`rcon_localhost_bypass` is `1`** where it exists, so that `rcon-cli` works.
- **IW4x has an active map rotation**, and BOIII's multiplayer config loads `gamesettings_default.cfg`, without which players can spawn with fists only.

Maintainers update them with `tools/refresh-seeds.sh`.
