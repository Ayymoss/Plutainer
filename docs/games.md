# Games

What each game needs from you, and what Plutainer supplies. Find your game, check the three columns, done.

## At a glance

| Game | `PLUTAINER_GAME` | Server key? | Default port | Config files seeded |
| --- | --- | --- | --- | --- |
| World at War | `t4mp` `t4sp` | yes | 28960 | `server.cfg`, `server_zm.cfg`, `server_coop.cfg` |
| Black Ops | `t5mp` `t5sp` | **yes, must be valid** | 28960 | `dedicated.cfg`, `dedicated_sp.cfg` |
| Black Ops II | `t6mp` `t6zm` | yes | 4976 | `dedicated.cfg`, `dedicated_zm.cfg` |
| Modern Warfare 3 | `iw5mp` | yes | 27016 | `server.cfg` |
| Modern Warfare 2 | `iw4x` | no | 28960 | `server.cfg`, `serverlan.cfg`, `partyserver.cfg`, `partyserverlan.cfg` |
| Black Ops III | `boiii` | no | 27017 | `server.cfg`, `server_zm.cfg` |
| Modern Warfare | `cod4x` | token, to be listed | 28960 | `server.cfg` |
| Call of Duty 2 | `cod2` `cod2x` | no | 28960 | `dedicated.cfg` |
| Call of Duty | `cod1` | no | 28960 | `dedicated.cfg` |
| Call of Duty: United Offensive | `coduo` | no | 28960 | `dedicated.cfg` |
| 7 Days to Die | `7dtd` | no | 26900 | `serverconfig.xml`, from the installed server |
| Counter-Strike 2 | `cs2` | token, to be listed | 27015 | `server.cfg` |
| Left 4 Dead 2 | `l4d2` | no | 27015 | `server.cfg` |
| Half-Life 2: Deathmatch | `hl2dm` | no | 27015 | `server.cfg` |
| Insurgency: Sandstorm | `sandstorm` | token, to be listed | 27102, query 27131 | `Game.ini`, `MapCycle.txt`, `Admins.txt` |
| Dyson Sphere Program (Nebula) | `nebula` | no | 8469/TCP | `nebula.cfg`, `nebulaGameDescSettings.cfg` |

`PLUTAINER_CONFIG_FILE` must name one of the seeded files, or a config you place in `app/configs/` yourself. Get it wrong and the container refuses to start with a hint listing what it found — including case-only mismatches like `Server.cfg` vs `server.cfg`.

The `sp` tags are how Plutonium runs zombies/co-op: **T4 zombies is `t4sp`** with `server_zm.cfg`, **T5 zombies is `t5sp`** with `dedicated_sp.cfg`.

## What goes in the gamefiles mount

Mounted read-only at `/home/plutainer/gamefiles`. One copy can be shared by any number of servers.

**The SteamCMD games are the exception:** do not mount game files for `7dtd`, `cs2`, `l4d2`, `hl2dm` or `sandstorm`. Plutainer installs those servers anonymously through SteamCMD into `app/runtime/steam/<game>/`, and keeps everything you care about — worlds, saves, logs — in `app/runtime/gamedata/<game>/`, where a Steam update cannot reach it.

**Nebula does use the mount.** Point it at the root of a legally owned Dyson Sphere Program installation, with `DSPGAME.exe` at the top. Plutainer mirrors those files read-only into a writable runtime tree, then installs BepInEx, Nebula and Nebula's exact dependency versions from Thunderstore. A host-side `BepInEx/` is deliberately ignored so the two mod installations cannot collide. No Steam credentials or extra compatibility files are required.

### Plutonium (T4, T5, T6, IW5)

That game's base install: `zone/` and `main/` (T6: `zone/`). Plutainer checks for them before downloading anything. Plutonium's updater fetches its own binaries into `app/runtime/plutonium/` on first start (~500 MB).

### IW4x

**The current Steam release of MW2**: `main/`, `zone/english/` and `localization.txt` from the install folder. IW4x supports only this release. `iw4mp.exe` is used if present but not needed: the launcher only checks that it exists, so Plutainer places an empty one when your mount has none.

> **Older installs are unsupported upstream, and their first start can take a host down.** IW4x is now 64-bit and converts 32-bit fastfiles to its own layout on first start. The Steam release already ships 64-bit fastfiles, so only IW4x's own get converted: about 130 files, roughly 25 seconds, 3 GB peak memory on a 12-core host. An older install (one with `binkw32.dll`, `mss32.dll` and a `zone/dlc/` folder) also has its campaign fastfiles converted, 246 in all, one per CPU core at once. One such start used 6 GB within a minute on an 8 GB host and was still climbing when it was killed. The conversion starts over if interrupted, so it never finishes there. Replace those files with the Steam release.

Even on the Steam release, that first-start conversion uses every core for about 30 seconds. On a host shared with other services, cap it with `cpus: "4"` on the IW4x service. A cap limits CPU, not memory: IW4x still runs one converter per core it sees, so the ~3 GB peak stays. The conversion takes longer (about 75 seconds on 4 cores), and later starts are unaffected. Starting several IW4x servers one at a time keeps their conversions from overlapping.

**The official MW2 DLC maps are not in the Steam release**, and the launcher does not supply them: `mp_abandon`, `mp_compact`, `mp_complex`, `mp_crash`, `mp_fuel2`, `mp_overgrown`, `mp_storm`, `mp_strike`, `mp_trailerpark` and `mp_vacant`. If your rotation uses them, copy each map's `.ff` and `_load.ff` (20 files, ~700 MB) from an older install's `zone/dlc/` into a `zone/dlc/` folder in your mount. They are converted along with the rest on first start.

On first start `iw4x-launcher` fetches another 1–2 GB into `app/runtime/gamefiles/` — `iw4x.exe`, `iw4x.dll`, `zonebuilder.exe`, the `iw4x/` asset directory, and the patch, zonebuilder and DLC fastfiles (current launchers put these under `zone/iw4x/x86/` and `main/iw4x/x86/`). Then the game converts fastfiles as above, keeping the results in `zone/iw4x/stage/` and `main/iw4x/stage/` (about 4 GB per server, since each container has its own). All of it persists across container recreation, so later starts skip both.

`zone/patch/` and `zone/zonebuilder/` belong entirely to the launcher — copies in your mount are ignored, so a slimmed install is fine. IW4x's own [`iw4x/shrink`](https://github.com/iw4x/shrink) strips what a server never uses (`video/` folders, and the images and sounds inside `main/*.iwd`). It took a Steam install from 12 GB to 6.4 GB, and the server ran normally on the result. It edits the folder in place, so run it on a copy. It also refuses to start unless an `iw4x/` folder exists, which a Steam install does not have, so create an empty one first:

```bash
cp -a "Call of Duty Modern Warfare 2" mw2-server && mkdir -p mw2-server/iw4x
python3 shrink.py mw2-server && rmdir mw2-server/iw4x
```

> **Never put your own files in `zone/patch/` or `zone/zonebuilder/`.** A *symlink* there stops the launcher extracting at all, which silently disables updates. Custom scripts go in `app/scripts/` (linked as `userraw/scripts`) and mods in `app/mods/`; the updater never touches either.

**Every update check costs 5–6 GitHub API requests**, even when nothing has changed. GitHub allows 60 an hour without a token, shared by everything behind your public IP, and the launcher cannot take one, so restarting often (say, while tuning server settings) can run you out. Turn the check off and update when you choose:

```yaml
    environment:
      PLUTAINER_AUTO_UPDATE: "false"
```

```bash
docker exec -w /home/plutainer/app/runtime/gamefiles <container> ./iw4x-launcher --skip-launch --no-self-update
```

The running server keeps the old files until it restarts:

```bash
docker restart <container>
```

### BOIII

BO3 server files: `BlackOps3_UnrankedDedicatedServer.exe`, `zone/`, `machinecfg`, `codlogo.bmp`, and the `steam_api64` / `steamclient64` / `tier0_s64` / `vstdlib_s64` DLLs. Plutainer downloads `boiii.exe` itself and re-fetches it whenever it differs from the one BOIII's update server lists.

Workshop maps go in `usermaps/<map name>/`, each holding that map's `workshop.json` and `zone/`. The directory is optional; when present it is mirrored into the volume, so one copy can serve several servers.

### CoD4x

**Only `main/` and `zone/`.** The client binaries (`iw3mp.exe`, `iw3sp.exe`, `binkw32.dll`, `d3dx9_34.dll`, `mss32.dll`, the bitmaps) are never read by a dedicated server and can be deleted from your mount.

Plutainer ships the server binary, the two assets a stock install lacks — `cod4x_patchv2.ff` and `jcod4x_00.iwd` — and the Steam libraries player ids come from, so nothing is downloaded at runtime.

### CoD1, United Offensive and CoD2

The game folder from Steam, as it is. Only these parts are read:

| Game | Needed |
| --- | --- |
| `cod1` | `Main/` and `localization.txt` |
| `coduo` | `Main/`, `uo/` and `localization.txt` |
| `cod2`, `cod2x` | `main/` and `localization.txt` |

United Offensive installs into the Call of Duty folder and needs CoD1's files too, so **one copy serves both `cod1` and `coduo`**. `Main` and `main` both work. The server binaries are in the image, so there is nothing else to supply.

From those folders Plutainer links only the `.pk3` and `.iwd` files. Put custom maps there as well, or in a mod. A CoD2x client leaves an `iw_CoD2x_01.iwd` in the game folder; it is skipped, because a stock CoD2 player does not have it and would be refused.

**Never delete paks to save space.** The server sends every player the list of its paks' checksums, and a missing one gets them refused. The images, sounds and videos *inside* the paks can be emptied, as long as each file's name, size and checksum entry stays. We ran it that way: CoD1 with United Offensive went from 2.1 GB to 361 MB and CoD2 from 3.5 GB to 887 MB, every stock map loaded, and a real Steam client joined each game. `tools/slim-paks.py` does this on a copy:

```bash
python3 tools/slim-paks.py "/path/to/Call of Duty" /opt/game-files/IW1ServerFiles
```

Never use slimmed files to play the game.

## Per-game notes

### Dyson Sphere Program with Nebula (`nebula`)

Nebula turns the Windows DSP client into a headless multiplayer server; there is no separate anonymous dedicated-server depot. Mount the root of your owned installation at `/home/plutainer/gamefiles:ro`. Plutainer creates `steam_appid.txt` as described by [Nebula's official headless guide](https://github.com/NebulaModTeam/nebula/wiki/Setup-Headless-Server), overlays the stable Thunderstore release and all declared dependencies, then starts `DSPGAME.exe` through Wine with `-batchmode -nographics -nebula-server`.

The desktop game calls `SteamAPI_Init` even in headless mode. Keeping a logged-in Steam client and Steam Guard credentials inside a server container would be fragile and unsafe, so Plutainer overlays a pinned, checksum-verified build of [Goldberg Steam Emulator](https://gitlab.com/Mr_Goldberg/goldberg_emulator) into the writable runtime copy. The original `steam_api64.dll` in your read-only gamefiles mount is never changed. Plutainer still provides no game content: a complete, legally owned DSP installation remains mandatory.

The default TCP port is `8469`. Publish TCP only. Nebula has no unauthenticated status protocol, so its healthcheck verifies that the listener accepts a connection; unlike the CoD and SteamCMD checks, it cannot prove a map/save is loaded.

On a fresh volume, Plutainer creates a new game from `app/configs/nebulaGameDescSettings.cfg`. Later starts load the newest save automatically. The first start downloads the mods, sets up the Windows game under Wine and generates the world, so it takes about a minute and uses more than 3 GiB of RAM. Set `PLUTAINER_NEBULA_SAVE` to load a named save, or `PLUTAINER_NEBULA_NEW_GAME=true` to deliberately create another from the settings file. Saves and the matching `.server` player-data files persist under `app/runtime/gamedata/nebula/Dyson Sphere Program/Save/`; keep both when transferring a world.

`app/configs/` is the complete BepInEx config directory, so configs created by additional mods persist there too. `PLUTAINER_PORT`, `PLUTAINER_NEBULA_SERVER_PASSWORD`, `PLUTAINER_NEBULA_REMOTE_PASSWORD` and `PLUTAINER_NEBULA_AUTO_PAUSE` update Nebula's config without replacing unrelated settings.

Nebula follows the current stable Thunderstore release by default. Set `PLUTAINER_NEBULA_VERSION=latest` explicitly for clarity, or pin an exact release such as `0.9.22`. Extra packages go in `PLUTAINER_NEBULA_MODS`, comma separated, using `Owner-Package`, `Owner-Package:latest`, or `Owner-Package:1.2.3`. `Owner/Package` is also accepted and is clearest when an owner name contains a hyphen. At each start, every `latest` package and its dependency graph is checked independently, so dependency-only updates are not missed. Exact top-level versions remain pinned. Removing a package from the list removes its Plutainer-managed plugin files and dependencies that nothing else needs; generated configs and manually installed, untracked plugins are left alone. `PLUTAINER_AUTO_UPDATE=false` skips all Thunderstore checks and requires an existing installation. Clients need the same multiplayer-relevant mods and versions.

Nebula documents Ctrl+C as its save-and-exit path. Add `stop_grace_period: 90s`; Plutainer catches the container's stop signal, sends SIGINT to Wine, and waits for both `_lastexit_` files to settle. If Wine remains stuck after the durable save, Plutainer terminates that wrapper and exits the service cleanly.

### The SteamCMD games (7DTD, CS2, L4D2, HL2:DM, Sandstorm)

These work differently enough from the Call of Duty families to be worth reading once.

**You supply nothing.** No gamefiles mount, no Steam account, no key. SteamCMD downloads the dedicated server anonymously on first start and updates it on later starts, unless `PLUTAINER_AUTO_UPDATE=false`.

**Two directories, and the split matters.** The install goes in `app/runtime/steam/<game>/` and SteamCMD owns it — it may replace anything in there on an update. Everything you would be upset to lose (worlds, saves, logs) is kept in `app/runtime/gamedata/<game>/`, which SteamCMD never touches. Your config stays in `app/configs/` like every other game.

**Budget the disk, seriously.** CS2 is **67 GB** installed, 7DTD roughly 17 GB, L4D2 9.2 GB, HL2:DM about 6 GB, Sandstorm 4.7 GB. First start is almost entirely download, and CS2's will exceed the health check's five-minute grace period — the container shows `unhealthy` while it works, then recovers by itself. Watch `docker logs -f`, not `docker ps`.

**They need an x86_64 host**, because SteamCMD ships x86_64 binaries only.

**They save on `docker stop`, with no compose setting.** The image stops containers with `SIGTERM`; Plutainer forwards it and waits for the server to save and exit (7DTD: 2.2 s, exit 0, save files written). Docker's default grace period is 10 seconds, after which it kills the server. A large world may need longer:

```yaml
    stop_grace_period: 90s
```

#### 7 Days to Die (`7dtd`)

Steam app `294420`. Config is `serverconfig.xml`, copied out of the installed server's own template on first start and never overwritten afterwards.

`PLUTAINER_PORT` and `PLUTAINER_SERVER_NAME` are written into the XML (`ServerPort`, `ServerName`) because that is where 7DTD reads them. Publish the port as TCP and UDP plus the next three UDP ports — for the default, TCP `26900` and UDP `26900-26903`.

Administration is 7DTD's telnet console, not RCON. `PLUTAINER_RCON_PASSWORD` sets `TelnetPassword` and switches `TelnetEnabled` on, after which `rcon-cli` works normally.

`PLUTAINER_USE_RAW_CONFIGS` and `PLUTAINER_MOD` do not apply. Put server mods in `app/mods/`: 7DTD loads them from there (through `runtime/gamedata/7dtd/Mods`) before the ones SteamCMD installs. Mods put in `app/runtime/steam/7dtd/Mods/` under v2 keep loading from there and are not moved, because that folder also holds the mods Steam ships with the game.

#### The Source games (`cs2`, `l4d2`, `hl2dm`)

Ordinary `srcds` dedicated servers, and they behave identically: Plutainer seeds a minimal `server.cfg` and symlinks it into the install so your edits survive Steam updates. `PLUTAINER_SERVER_NAME` sets `hostname`, `PLUTAINER_RCON_PASSWORD` sets `rcon_password`, and `PLUTAINER_MAX_CLIENTS` / `PLUTAINER_START_MAP` control slots and the boot map. Administration is Valve's RCON over TCP on the game port.

**Plutainer takes over the depot's own `server.cfg`.** Several of these ship a stub config in the install directory; CS2's is 33 bytes reading `// Defaults in server_default.cfg`. Yours from `app/configs/` replaces it, and the original is kept beside it as `server.cfg.depot-original`. Without this the server would quietly run on stock settings while your config sat there looking correct.

**CS2 specifics.** Set `PLUTAINER_STEAM_GSLT` (or the older `PLUTAINER_CS2_GSLT`) to a Game Server Login Token from <https://steamcommunity.com/dev/managegameservers> — same role as CoD4x's masterserver token: without it the server runs and accepts direct connections but never shows up in the browser. RCON needs no extra setup; Plutainer passes `-usercon` (CS2 refuses every RCON connection without it, regardless of password) and supplies the password on the command line as well as in your config, because CS2 starts RCON before it execs `server.cfg`.

One thing to know: `+game_alias competitive` makes CS2 exec its own `gamemode_competitive.cfg` *after* your `server.cfg`, so a handful of cvars that gamemode file also sets — `bot_quota` is the usual one — will be overridden. That is stock Source behaviour, not Plutainer. Change the mode with `PLUTAINER_CS2_GAME_ALIAS`, or edit the gamemode file in the install directly.

**L4D2 needs a two-phase install, and Plutainer does it for you.** Valve restricted anonymous Linux installation of app `222860`: every depot, *including the 9.5 GB content one*, is flagged `windows`, so a plain `app_update` on Linux fails with `Invalid platform`. This is an open Valve-side issue ([steam-for-linux#11522](https://github.com/ValveSoftware/steam-for-linux/issues/11522)) that also breaks [LinuxGSM](https://github.com/GameServerManagers/LinuxGSM/issues/4754), so if you have run L4D2 on Linux before and it stopped working, this is why.

The fix is to pull the content as Windows and then re-run the update as Linux, which overlays the native binaries depot on top. The result is a genuinely native server — `srcds_linux`, no Wine, no Steam account — that reports `os: Linux Dedicated`. It costs ~9.2 GB and a longer first start, since the Windows content is downloaded before the Linux binaries land on top.

#### Insurgency: Sandstorm (`sandstorm`)

Steam app `581330`, a native Linux Unreal Engine 4 server. Plutainer seeds three files into `app/configs/` and links each to where the engine reads it:

| File in `app/configs/` | Linked into the install at | Holds |
| --- | --- | --- |
| `Game.ini` | `Insurgency/Saved/Config/LinuxServer/` | Game mode settings (`[/Script/Insurgency.INSCoopMode]` bots, `bMapVoting`, …) and RCON |
| `MapCycle.txt` | `Insurgency/Config/Server/` | One scenario per line, `(Scenario="Scenario_Refinery_Checkpoint_Security",Lighting="Day",Mode="Checkpoint")` |
| `Admins.txt` | `Insurgency/Config/Server/` | One Steam64 ID per line; those players get the in-game admin menu |

An `Engine.ini` or `Motd.txt` you add to `app/configs/` is linked the same way, and `Motd.txt` is passed as `-Motd`. `Insurgency/Saved/` itself, with the logs and the engine's other ini files, is kept in `app/runtime/gamedata/sandstorm/Saved/`, outside the SteamCMD-owned install.

**Two UDP ports, not one.** The game port (`PLUTAINER_PORT`, default `27102`) carries play; the server browser and the health check talk to the **query port** (`PLUTAINER_QUERY_PORT`, default `27131`). Sandstorm ignores A2S on the game port entirely, so publish both:

```yaml
ports:
  - "27102:27102/udp"
  - "27131:27131/udp"
```

**RCON is its own TCP listener**, configured in `Game.ini`'s `[Rcon]` section. `PLUTAINER_RCON_PASSWORD` sets `Password` and switches `bEnabled` on; `ListenPort` defaults to `27015`. Like 7DTD's telnet console, keep it off public interfaces — `rcon-cli` reaches it from inside the container, and a host tool needs only a loopback or private publish:

```yaml
  - "127.0.0.1:27015:27015/tcp"
```

**Voice chat needs `network_mode: host`.** Sandstorm's voice is peer-to-peer (ICE) on a UDP port the server picks at random on every start, so it cannot be published, and behind Docker's NAT the server's connectivity checks to each client go unanswered — players see voice as disabled. On the host network the game, query and voice ports are all bound directly, which also makes the `ports:` section irrelevant.

On the host network the RCON listener is public unless you bind it. `ListenAddressOverride` is **ignored unless `bUseBroadcastAddress=False`** is set as well; with the override alone the listener stays on `0.0.0.0`:

```ini
[Rcon]
bEnabled=True
ListenPort=27200
bUseBroadcastAddress=False
ListenAddressOverride=127.0.0.1   ; or a private bridge address a containerised admin tool can reach
```

Give each server its own `ListenPort` when several share the host network. `rcon-cli` finds the listener on any of the host's addresses.

**The boot map is a travel URL.** `PLUTAINER_START_MAP` defaults to `Oilfield?Scenario=Scenario_Refinery_Checkpoint_Security` (the map name comes first, then the scenario). `PLUTAINER_SANDSTORM_MODE` appends `?Game=<mode>`, e.g. `CheckpointHardcore`, and `PLUTAINER_MAX_CLIENTS` appends `?MaxPlayers=`. The seeded `MapCycle.txt` names its mode on every line, so change `Mode="Checkpoint"` there too if you run another mode, or map votes will switch back. `PLUTAINER_SERVER_NAME` becomes `-hostname`.

**Set `PLUTAINER_STEAM_GSLT`** to a Game Server Login Token for app `581320` (the game, not the server's `581330`) from <https://steamcommunity.com/dev/managegameservers>. Without one the server runs and accepts direct connections but is not listed. A token that Steam rejects is worse than none: the server starts and logs nothing unusual, but never answers queries, so it stays `unhealthy` and is not listed either. Sandstorm also writes its full command line, token included, to its log and to `docker logs`; Plutainer masks its own copy of the command but cannot change the game's.

**The server rewrites `Game.ini` when it shuts down cleanly.** Unreal writes its settings back from memory on exit. It writes through Plutainer's symlink, so `app/configs/Game.ini` keeps every value — but **ini comments do not survive**. This happens on every `docker stop`. Keep notes somewhere other than `Game.ini`. Bot counts are the usual edit:

```ini
[/Script/Insurgency.INSCoopMode]
MinimumEnemies=12
MaximumEnemies=38
AIDifficulty=0.5
```

`rcon-cli gamemodeproperty MaximumEnemies` reads a value back from the running server, and `rcon-cli gamemodeproperty MaximumEnemies 30` changes it until the next map.

### T5 (Black Ops)

**A placeholder key will not work.** T4, T6 and IW5 start and play with any key string; T5 does not. It pulls `online_tu14_mp_english.wad` through Plutonium's authenticated service, so with an invalid key the log loops:

```
Error: Unable to fetch file online_tu14_mp_english.wad.
Early out of maprotate, waiting for WAD!
```

The server process runs, binds its port, and never loads a map — a client sees *"Server is not running a map"*. It looks like a broken server; it's an unauthenticated key. Use a real one from <https://platform.plutonium.pw/serverkeys>.

T5 also only answers status queries from localhost, so external query tools see nothing even when it's perfectly healthy. Plutainer's healthcheck runs inside the container, so it is unaffected.

### BOIII (Black Ops III)

Black Ops III is served by **Ezz BOIII**. If you ran `t7x` before, set `PLUTAINER_GAME=boiii` and change nothing else: the gamefiles mount, `app/configs/` and the `zone/` config directory are the same. A `t7x` tag now refuses to start and says so.

Plutainer downloads `boiii.exe` and BOIII's own data files (scripts, Lua, game settings, dvar name tables) from BOIII's update server, the same one its in-game updater uses. The exe is the one [Ezz-lol/boiii-free releases](https://github.com/Ezz-lol/boiii-free/releases) publishes, byte for byte. The data files go into `app/runtime/boiii/data/`. A BOIII client fetches those itself; a dedicated server never does, and without them it refuses to start, or starts and reports every server setting as a number instead of a name.

`PLUTAINER_GAME_BETA=true` switches both to BOIII's beta channel, see [Beta builds](#beta-builds).

Multiplayer and zombies only, so no campaign config is seeded.

**The first map is loaded by a lobby script, not by `+map_rotate`.** BOIII bundles a `server_lobby_selector` lobby script in its own `data/` (from v3.1.0; Plutainer used to seed its own copy). It is what makes these config lines work:

```
set sv_lobby_mode "zm"     // which lobby to host: mp or zm
set sv_skip_lobby "1"      // start the first map in sv_maprotation straight away
set sv_maprotation "gametype zclassic map zm_tomb"
```

No game reads those two settings itself. Without the script, the server hosts a multiplayer lobby and never loads a map, whatever the config says. Starting a map with `+map_rotate` instead does not work for zombies: it fires before the lobby exists, while the server is still in multiplayer mode, so a `zm_` map loads the multiplayer common files and dies with `Could not load default asset '' for asset type 'rawfile'` (`perklistitemfactory.lua`). T7x behaves the same way, which is why it never used `+map_rotate`. So BOIII ignores `PLUTAINER_MAP_ROTATE`. The script arrives with BOIII's `data/` set on every start.

If you are coming from T7x, your configs already have these lines.

With `sv_skip_lobby "0"` the server waits in the lobby instead, which is what playlists need.

It launches with `-headless`, which is what removes the need for a virtual display — without it the server hangs on window creation and never binds its port. `-dedicated` is passed separately and is also required.

`PLUTAINER_MOD` here is a **Steam Workshop ID**, not a folder name.

It also gets `-quiet-crash`, so a crash cannot stop on a dialog nobody can dismiss, and `-nosnd` when the gamefiles have no `zone/snd/`. The Unranked Dedicated Server package ships no sound banks, and BOIII stops the server on the first bank it cannot load.

**`PLUTAINER_AUTO_UPDATE=false` means more here than for the other games.** BOIII ships its own in-game updater alongside the binary Plutainer downloads. Setting the variable to `false` turns off both: Plutainer stops re-fetching `boiii.exe` and the data files, and `-noupdate` stops the in-game updater. That is the setting to use if you have put a build of your own in `app/runtime/gamefiles/boiii.exe` — without it, the next start replaces it.

Don't put anything of your own in `app/runtime/boiii/` outside `user/`. Plutainer keeps `data/` identical to the update server's file list, and BOIII's own updater deletes anything else it finds there.

### Call of Duty 2 (`cod2`, `cod2x`)

**Pick `cod2` unless you have a reason not to.** Both run Activision's own 1.3 server, natively and without Wine. They differ in the add-on, and with it in who can join:

| | `cod2` | `cod2x` |
| --- | --- | --- |
| Add-on | [zk_libcod](https://github.com/ibuddieat/zk_libcod) | [CoD2x](https://github.com/callofduty2x/CoD2x) |
| Players with the plain Steam game | **join** | refused, with a link to CoD2x |
| Players with CoD2x | join | join |
| Players we counted on such servers | 262 to 401 | 0 to 58 |
| Player ID, which bans go by | from the CD key | from the player's hardware |
| First start | nothing to download | downloads CoD2x (3 MB) from GitHub |
| Updates | with the image | CoD2x updates itself; `PLUTAINER_AUTO_UPDATE=false` stops it |

The counts are hourly samples of the public server lists from 01:00 to 11:00 UK time on 28 December 2026. Only players whose score or ping was changing were counted, which leaves out idle bots but not active ones.

**When `cod2x` is worth it.** A ban on `cod2x` sticks to the player's PC, not to a CD key they can change. CoD2x also blocks known cheats and is still developed. That suits a competitive or private community whose players will install it anyway. For a public server you give up most of the players, and everyone who finds you with the plain game is turned away. You can switch later: change `PLUTAINER_GAME` and restart, on the same volume.

Bans on `cod2x`: `rcon-cli status` lists the client numbers, `rcon-cli banClient <number>` bans one and `rcon-cli unbanAll` lifts them all. The bans are in `app/runtime/gamefiles/main/ban.txt`.

**Players on versions 1.0 and 1.2.** `cod2` can also accept those, on an extra UDP port each. The seeded `dedicated.cfg` has the lines, commented out; publish the ports too. It adds few players: in our count, 22 were only reachable through 1.0 and 12 only through 1.2. They always get the ID `0`, so they cannot be banned by ID.

What follows in the next section about config names, listing and IDs applies to CoD2 too.

### Call of Duty and United Offensive (`cod1`, `coduo`)

Activision's own Linux servers, version 1.5 and 1.51. That is what Steam sells, so players need no patch or add-on, and it is where most of the players are:

| Version | Players we counted |
| --- | --- |
| CoD1 **1.5** | 81 to 124 |
| CoD1 1.1 | 24 to 48 |
| United Offensive **1.51** | 73 to 106 |
| United Offensive 1.41 | 1 to 17 |

CoD1 1.1 is not supported. It has its own client and community, but Steam players would have to downgrade to join.

**Don't call your config `server.cfg`.** These engines read a file inside the game's paks before yours, and CoD1's `pak0.pk3` has a `server.cfg`. Plutainer seeds `dedicated.cfg` and refuses to start with a name that is taken.

**The RCON password is called `rconPassword`** in CoD1 and United Offensive, not `rcon_password`. `PLUTAINER_RCON_PASSWORD` gets it right for you.

**`cod1` runs with [vcodlib](https://github.com/strfejump/vcodlib-1.5)**, an add-on that closes a known hole in 1.5: anyone could download any file through the server, including a config with your RCON password. The fix is in its source; we have not attacked a server to prove it. Its protection against floods of fake players is experimental and off, with the line to turn it on in the seeded config.

**United Offensive has no such add-on**, so its config ships with `sv_allowDownload "0"`. Leave it off unless you need custom maps. If you do turn it on, use an RCON password you use nowhere else.

**Listing.** The server appears in the in-game list by itself, with no key or token. We saw all four games on Activision's list within 15 seconds of starting. `PLUTAINER_DEDICATED=1` keeps a server off it, except for `cod2x`, which has no setting for that: do not let its port be reached from the internet. Players need **Source** set to **Internet**.

**Player IDs.** Players on your own network get the ID `0` on `cod1`, `coduo` and `cod2`, because the CD-key check is skipped for them. Players from outside get a real one, which stays the same when they change their name. `set net_lanauthorize "1"` has the check done for everyone, but then people on your own network usually cannot join: Activision knows them by your public address, and the server asks about their private one.

**PunkBuster is off** and cannot be used; its servers are gone.

**Mods** go in `app/mods/<name>/`, with `PLUTAINER_MOD=mods/<name>`. CoD1 and United Offensive need their game library inside the mod's folder, so Plutainer puts a copy there.

**Mods that players download, in CoD1 and United Offensive,** cannot be in a folder below `mods/`: the game refuses such a file as an "unsafe name". Mods with nothing to download are fine there. For the others, the mod's folder has to be directly in the game's folder, `app/runtime/gamefiles/<name>/`, with `PLUTAINER_MOD=<name>`.

### CoD4x (Modern Warfare)

Multiplayer only. It does **not** run under Wine: upstream ships a native Linux server, and Plutainer runs it directly.

**A public server needs a masterserver token.** It isn't a Plutonium-style key — the server starts and plays without one — but without it CoD4x cannot register with the master:

```
Can not register server on the masterserver. Server needs to provide a valid token in cvar sv_authtoken.
```

An unregistered server **never appears in the in-game server browser**, so in practice nobody finds it; only players you give the address to can connect directly. Host migration also requires one.

Get a token from <http://cod4master.cod4x.ovh> and pass it as `PLUTAINER_COD4X_AUTH_TOKEN`. The engine expects exactly **32 characters**. With no token set, Plutainer passes `sv_authorizemode -1` so the server still runs rather than refusing to start.

**Slots come from `sv_maxclients` in your `server.cfg`.** CoD4x itself ignores that line and runs with 16, because it only takes the number on its command line, so Plutainer passes it on from there. `PLUTAINER_EXTRA_ARGS: "+set sv_maxclients 32"` overrides it. 64 is the most. Browsers show the slots set aside by `sv_privateclients` as fewer.

**RCON passwords must be at least 8 characters.** Shorter ones are refused with `No rconpassword set on server or password is shorter than 8 characters`, which reads like a wrong password rather than a too-short one.

**The server self-updates.** CoD4x rewrites its own binary in `app/runtime/gamefiles/`, which is why Plutainer copies it there rather than symlinking it out of the image. Tested behaviour:

- A build the updater fetched is **kept** across container restarts.
- If a newer Plutainer image ships a newer pinned build, that one is restaged — briefly downgrading a self-updated binary, which the updater then corrects on the next start. Set `PLUTAINER_AUTO_UPDATE=false` to pin whatever is in your volume.
- A stale `autoupdate.lock` left behind by a killed container is harmless; startup time is unaffected.

### IW4x (Modern Warfare 2)

`PLUTAINER_GAME_BETA=true` passes `--prerelease` to the launcher, see [Beta builds](#beta-builds).

Four seeded configs: `server.cfg` is the normal dedicated one, the `partyserver*` pair run lobby mode from playlists, and the `*lan` variants are LAN mode.

Upstream ships `sv_maprotation` commented out, which would leave `+map_rotate` with nothing to load, so Plutainer's copy of `server.cfg` carries a stock-MW2 rotation under an `// Added by Plutainer` comment. Edit it freely, or set `PLUTAINER_MAP_ROTATE=false` and drive maps from a playlist.

## Beta builds

`PLUTAINER_GAME_BETA=true` runs the game client's beta builds instead of its stable release. It means the game's beta, not a beta of Plutainer. Two clients publish one:

| Game | What changes |
| --- | --- |
| `boiii` | `boiii.exe` and the data files come from BOIII's beta channel (`r2.ezz.lol/boiii-beta.json`), which upstream builds from its beta branch whenever it wants testers. The in-game updater is turned off with `-noupdate`, because it follows the stable channel and would put the stable exe back |
| `iw4x` | The launcher runs with `--prerelease`. When IW4x has no pre-release out, which is usual, this installs the same files as stable |

Any other game refuses to start with it set, rather than quietly running stable while you think you are testing a beta. For the SteamCMD games, name the branch in `PLUTAINER_STEAM_BETA` instead (e.g. `latest_experimental`).

To go back, remove the variable and restart. On BOIII, `boiii.exe` and the data files are matched against the stable list by hash, so the beta's files are replaced or removed even though they are newer.

It does nothing with `PLUTAINER_AUTO_UPDATE=false`, which keeps whatever build is already in the volume. Plutainer prints a warning if you set both.

Don't pass BOIII's own `-beta` flag through `PLUTAINER_EXTRA_ARGS`. It downloads a second exe, starts it in a new window and exits, so the container sees the server stop while the real one keeps running out of its reach.

## Architecture support

From v3 the image is `linux/amd64` only. The last build that also ran on arm64 is `ghcr.io/ayymoss/plutainer:v2-final`; pin it on an arm64 host. On arm64 it runs Plutonium and BOIII only: IW4x's launcher has no arm64 build, CoD4x's server is a 32-bit x86 binary, SteamCMD ships x86_64 only, and Nebula was never tested there.

## Bundled configs

On first start Plutainer copies a working config into `app/configs/`. Existing files are **never** overwritten, so your edits survive every image update. Opt out entirely with `PLUTAINER_SKIP_SEED=true`.

| Game | Source |
| --- | --- |
| T4 | [xerxes-at/T4ServerConfigs](https://github.com/xerxes-at/T4ServerConfigs) |
| T5 | [xerxes-at/T5ServerConfig](https://github.com/xerxes-at/T5ServerConfig) |
| T6 | [xerxes-at/T6ServerConfigs](https://github.com/xerxes-at/T6ServerConfigs) |
| IW5 | [xerxes-at/IW5ServerConfig](https://github.com/xerxes-at/IW5ServerConfig) |
| BOIII | [Dss0/t7-server-config](https://github.com/Dss0/t7-server-config) — the `zone/` configs. Its `t7x/` tree is another client's data directory and is not shipped |
| IW4x | [iw4x/iw4-server-configs](https://github.com/iw4x/iw4-server-configs) |
| CoD4x | Maintained in this repo, adapted from [matracey/docker-cod4](https://github.com/matracey/docker-cod4) |
| CoD1, United Offensive, CoD2, CoD2x | Written for this repo from the settings in the games' own files |
| Nebula | Maintained in this repo from the defaults in Nebula's [headless-server guide](https://github.com/NebulaModTeam/nebula/wiki/Setup-Headless-Server) |

These are vendored into the repository under `seed-configs/`, not downloaded at build time, so a build can't break because someone renamed a repo — which happens. Each game's `seed-configs/<game>/SOURCE` records the exact upstream commit.

Plutainer makes these changes to what upstream ships, each marked with a comment naming Plutainer:

- **All passwords blanked** — `rcon_password`, `g_password`, `sv_privatePassword`. A password shipped in a public image is a password everyone knows: as an RCON password it invites strangers in, and as a *join* password it locks your own players out.
- **Placeholder `rconWhitelistAdd` entries commented out** — they pointed at someone else's LAN and blocked the admin tools you'd actually connect. See [IW4MAdmin](iw4madmin.md#the-whitelist-rule-that-catches-everyone).
- **`rcon_localhost_bypass` forced to `1`** where the cvar exists, so `rcon-cli` works from inside the container.
- **IW4x `server.cfg` gets a stock-maps `sv_maprotation`.** Upstream ships it commented out, which would leave a first start with no map to load.
- **BOIII's MP config execs `gamesettings_default.cfg`** before the gametype file, as the ZM config already does. Without it every class can spawn with fists.

Maintainers: update them with `tools/refresh-seeds.sh` (all games) or `tools/refresh-seeds.sh t6 iw4x` (a subset), then commit the diff.
