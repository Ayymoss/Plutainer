# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Plutainer is a Docker image for running Plutonium, IW4x, Ezz BOIII, CoD4x and the original CoD1, United Offensive and CoD2 dedicated game servers (Call of Duty titles: T4/WaW, T5/BO1, T6/BO2, IW5/MW3, IW4x/MW2, BOIII/BO3, CoD4x/CoD4, CoD1, CoDUO, CoD2), native SteamCMD servers, and Dyson Sphere Program through the Nebula multiplayer mod. It uses Wine on Arch Linux for Windows game binaries and native Linux executables where upstream supplies them, configured through environment variables. CoD4x, CoD1, UO and CoD2 are amd64-only because their native server binaries are 32-bit x86.

## Documentation layout

User-facing docs are split by concern; `README.md` is a landing page and should stay short. Put new material in the page that owns the topic rather than growing the README:

| File | Owns |
| --- | --- |
| `README.md` | What Plutainer is, supported games, links out |
| `docs/quickstart.md` | First server, start to finish |
| `docs/games.md` | Per-game: required game files, keys, config names, ports, quirks, arch support, bundled configs |
| `docs/configuration.md` | Environment variable reference |
| `docs/volumes-and-configs.md` | Volume layout, config symlink flow, raw mode, logs, permissions |
| `docs/rcon.md` | Passwords, `rcon-cli`, who may send RCON |
| `docs/iw4madmin.md` | Sidecar setup, parser table, the T5/T6 whitelist explanation |
| `docs/plulocity.md` | Running behind the Plulocity proxy: the agent, where it goes, how to remove it |
| `docs/healthcheck.md` | What healthy means, restart behaviour, autoheal |
| `docs/troubleshooting.md` | Symptom-first FAQ |
| `examples/*.yml` | Copy-paste compose files |
| `MIGRATION.md` | v1 → v2 |

`docs/` and `examples/` are excluded from the build context in `.dockerignore`.

## Build & Test

```bash
# Build the Docker image locally
docker build -t plutainer .

# Run a Plutonium container example (v2 env vars)
docker run -e PLUTAINER_GAME=t6zm -e PLUTO_SERVER_KEY=<key> -e PLUTAINER_CONFIG_FILE=dedicated.cfg \
  -v /path/to/game_files:/home/plutainer/gamefiles:ro \
  -v ./server-data:/home/plutainer/app \
  -p 4976:4976/udp plutainer

# Run an IW4x container example
docker run -e PLUTAINER_GAME=iw4x -e PLUTAINER_CONFIG_FILE=server.cfg \
  -v /path/to/game_files:/home/plutainer/gamefiles:ro \
  -v ./server-data:/home/plutainer/app \
  -p 28960:28960/udp plutainer
```

There are no automated tests or linters, except `tools/test-game-end.sh` for what happens when a CoD server's game ends, hangs when it quits, or has no agent of Plulocity's to start with. Run it after changing `launch_game` or anything about Plulocity's agent. The CI pipeline (`.github/workflows/docker-publish.yml`) builds and pushes to `ghcr.io` on pushes to `main` and on releases.

## Tags

`main` is v3.

- `:latest` and `:v3`: built from `main`, amd64 only.
- `:v2` and `:v2-final`: frozen at the last v2 build, multi-arch (amd64 + arm64). Neither ever moves again; the workflow must not tag `v2`.
- `:sha-<short>` on every build, `:<tag>` on releases. No `:edge`, no `:pr-<n>`, no schedule.

Tag logic lives in `metadata-action` in the single `publish` job. The `production` environment gates the whole job, so a push waits for approval before spending runner minutes; minutes are limited and shared with the owner's other projects, which is also why there is no PR build.

## Architecture support

amd64 only, from v3. arm64 was removed at the v3 boundary: it was a second Dockerfile on a different base (Debian + Hangover), never tested, and ran only 8 of 15 game tags (Plutonium and BOIII). arm64 users stay on `:v2-final`.

The capability checks stay even though every image now has every binary: the `cod_update_iw4x` hook tests `-x` on the launcher, `steamentry.sh` on `steamcmd.sh`, and the CoD4x hook on its binary, each holding with an explanation if absent. They cost nothing and still catch a broken image.

**cod4x needs x86**: upstream's native Linux server is a 32-bit x86 ELF.

## Raising a pinned version

Every file the image build downloads itself has a checksum in the `Dockerfile`, and CoD2x, which is fetched on first start, has one in `lib/cod.sh`. A changed file stops the build. `tools/pins.sh` lists the versions and what is newer (each publish shows the same as notices, and never changes anything), `tools/pins.sh raise <name> [version]` writes the version and its checksums. Read the release notes, build, start the game that uses it, commit. **`plutonium-updater` and `iw4x-launcher` matter most:** they talk to services that can change, users keep the old one until it is raised here and an image is published, and when an old one stops working, first starts fail and existing servers get no updates. The games themselves still update on their own. By hand: the actions in the workflow (commit id, version as comment), `ALPINE_IMAGE`, CoD4x's package, Goldberg.

Not pinned: `archlinux:base` and its packages, since `pacman -Syu` replaces them with today's in any case, and Arch's mirrors keep no older ones. An old base also stops working: in December 2026 one from January 2026 still built, one from January 2025 failed on unknown packager keys. SteamCMD's archive has only a checksum, as Valve gives it no version; if Valve replaces it, `tools/pins.sh raise steamcmd`.

Seed configs are a single `COPY seed-configs/`; the files are vendored (see below), not fetched at build time.

## Plulocity agents

The image carries none. Plulocity's proxy hands a server its agent at every start, so a new one needs no release here. **Only when `PLULOCITY_PROXY` is set**, `cod_receive_plulocity_agent` in `lib/cod.sh` runs `receive-agent.py`, which speaks the agents' protocol (TLS and Protobuf, `src/contract/link.proto` in Plulocity) with the proxy at `PLULOCITY_AGENT_PORT` until the game takes that port over, and keeps what it gets in `runtime/.plulocity`. That is before the update step, because the `BUILDS` that comes along decides whether a Plutonium update is held back. With an agent for this game from an earlier start it waits 15 seconds, otherwise for as long as it takes. A server with that set never runs without an agent: what only its owner can put right holds, what may pass is tried again every 30 seconds, and an agent that cannot work ends the game itself and leaves `$PLULOCITY_RESTART.refused` (see `plutainer_game_ended`). After the update step `cod_sync_plulocity_agent` installs it, or removes it when that is not set. Keep it opt-in: it is native code tied to exact game builds. The checksum of what was installed is in `runtime/.plulocity-agent`; a file without that checksum is the user's and is never replaced or removed. Two games need more than the file: CoD4x gets `+loadPlugin` (its launch hook), IW4x a `WINEDLLOVERRIDES` entry.

## IW4MAdmin's scripts

The image carries none either. With `PLUTAINER_IW4MADMIN_SCRIPTS` set, `cod_sync_iw4madmin_scripts` runs `sync-iw4madmin-scripts.py` after the update step. It gets `GameFiles/install.json` of that version from IW4MAdmin's repository, which says what goes where for each game, and the scripts it names. So keep script names and places out of this repository. What was installed is in `runtime/iw4madmin-scripts.json` by checksum. Engines load scripts from several folders, and two copies of one stop the server, so any other copy the game could load is moved to `app/replaced-scripts/`, never deleted; if one cannot be moved, everything goes back and nothing is installed. `cod_default_script_mod` sets a `PLUTAINER_MOD` for CoD1, UO and CoD2x before the game's table is read, as they only start scripts from a mod. CoD2 has none for that, as the browser would call it modded: zk_libcod's `fs_callbacks` starts them instead, which comes from the list by `runtime/iw4madmin-scripts.set`.

## Architecture

Everything runs as the `plutainer` user from `/home/plutainer/.plutainer`. All entry scripts run with `set -euo pipefail`.

`scripts/` is copied into that directory wholesale, so the repo layout and the in-image layout are the same thing:

```
scripts/
  entrypoint.sh          # dispatcher
  healthcheck.sh         # dispatches on family
  rcon-cli               # dispatches on protocol
  log-watcher.sh
  migrate-v1-to-v2.sh
  games/                 # codentry.sh, steamentry.sh, nebulaentry.sh — one per family
  lib/                   # core.sh, fs.sh, cod.sh, steam.sh, nebula.sh
  protocols/             # one module per wire protocol
```

**There are exactly three families, and they are platforms rather than engines.** `cod` is everything Plutainer installs and runs itself from game files you supply; `steam` is everything SteamCMD installs anonymously; `nebula` overlays a managed Thunderstore/BepInEx stack onto user-supplied Dyson Sphere Program files. Engine variation (plutonium / iw4x / ezz / cod4x, unity / srcds) lives *below* the family when it does not change how Plutainer treats the server.

Each family owns one entry script and one library. Table-driven families resolve hooks most-specific-first. Adding a game should stay inside its family and never add game-specific branches to `entrypoint.sh`, `healthcheck.sh` or `rcon-cli`.

1. **`entrypoint.sh`** — Top-level dispatcher. Sources `lib/core.sh`, calls `detect_game_type` (requires `PLUTAINER_GAME`), `check_volume_version` (refuses v1 volumes), then `exec`s the family-specific entry script. On any failure: `hold_indefinitely` (sleep infinity) instead of exiting, to avoid restart loops.

   **T5/T6 gate unauthenticated queries on the RCON whitelist — this is what makes or breaks IW4MAdmin.** IW4MAdmin's T5/T6 parsers open with `getinfo` (unlike its BOIII, T4 CO-OP/ZM and TeknoMW3 parsers, which set `RConGetInfo = null`). On T5/T6, `getinfo`/`getstatus` are refused off-loopback unless the sender is whitelisted, and an *empty* whitelist does **not** mean "everyone" for those queries, though it does for RCON commands. Measured on T6 zombies, off-loopback:

   | whitelist state | RCON | `getinfo` |
   | --- | --- | --- |
   | upstream placeholder IPs | blocked | blocked |
   | empty | works | blocked |
   | gateway whitelisted | works | works |

   So a sidecar admin tool completes the RCON handshake (`rcon <pw> version`, `sv_running` both answer) and then fails on repeated unanswered `getinfo`, aborting startup. The sender's address is this container's *bridge gateway*, which Docker assigns at run time, so it cannot be baked into a config file — `resolve_rcon_whitelist_args` detects it and appends `+rconWhitelistAdd`. T4 and IW5 answer queries regardless and are deliberately skipped, since adding an entry would newly restrict their RCON for no gain; iw4x and boiii have no such command.

2. **`games/codentry.sh`** — Entry script for the whole `cod` family. **One script serves every game in the family**; per-game facts live in the table in `lib/cod.sh` and per-engine steps are hooks it defines, resolved most-specific-first as `cod_<hook>_<game>` → `cod_<hook>_<base game>` → `cod_<hook>_<engine>`. Adding a game is a table row plus whatever hooks genuinely differ. If a game ever needs a `case` block in the entry script, the abstraction has slipped.

   The step order is load-bearing and was arrived at the hard way: **preflight** (environment-only checks: the config name, the `preflight` hook such as Plutonium's server key, and `cod_check_gamefiles` against the table's `COD_REQUIRED_PATHS`, so a mistake is reported before a ~500 MB download) → **stage** (mirror the read-only game files, because the engine writes next to them) → **update** (fetch server binaries) → **auto-lift** (a real cfg the user left at the engine path is the strongest signal of intent, so it moves into `configs/` *before* seeding, or the seed's `cp -n` would paper over it) → **seed** → **link** (fan `configs/*.cfg` out to the engine and mod dirs) → **validate** → **launch**.

   Hooks are checked at startup with `plutainer_require_hooks`, so a mis-named or missing one fails immediately with the list of names that were tried, instead of silently skipping a step. That check is not theoretical: during the refactor a comma-separated suffix list was passed where an array was wanted, and every server died with no output at all until `plutainer_hook` was made to say what it could not find.

   **Plutonium (t4/t5/t6/iw5).** Plutonium server entrypoint. Symlinks game files from the read-only gamefiles mount, runs `plutonium-updater`, seeds bundled configs into the SOT location, fans out symlinks from `app/configs/` to the engine and (if `PLUTAINER_MOD` is set) the mod config dir, calls `ensure_config_present` (auto-lift + refusal), then `launch_game wine ...` (30s exit-throttle wrapper).

   **IW4x.** IW4x server entrypoint. Same shape: symlinks game files, runs `iw4x-launcher`, seeds bundled configs, fans out config symlinks (engine + optional mod dir), validates, `launch_game wine iw4x.exe`. Seed bundle is `iw4x/iw4-server-configs` with `cfg_root_rel="userraw"`, so its top-level `userraw/*.cfg` lift into `configs/` and the playlist `*.info` files stay under `runtime/gamefiles/userraw/`. `tools/refresh-seeds.sh` appends a stock-MW2 `sv_maprotation` to the seed's `server.cfg` — upstream ships it commented out there, unlike every other seed here, which would leave `+map_rotate` with nothing to load on a first run. (`serverlan.cfg` already carries an active one upstream, and the guard skips it; `partyserver*.cfg` run lobby mode off playlists and are left alone.) The append is committed into the vendored file, so what ships is what is in the repo.

   **Since launcher 1.1.9 the launcher refuses to run without `iw4mp.exe` next to it** (upstream `fca48b1e`: `no iw4mp.exe in '...'`). It only checks that the file exists, and our documented mount never listed it, so `cod_stage_iw4x` links the mount's copy when there is one and otherwise writes an empty marker. `:latest` shipped 1.1.8-b.24 only because CI had been failing; the first successful build would have stopped every IW4x server without this. A marker link left from a mount that had `iw4mp.exe` dangles once the mount loses it, and writing the marker through it killed the start (`Read-only file system`), so the link is removed first.

   **IW4x supports only the current Steam release of MW2, and an older install can take a host down.** IW4x went 64-bit in late November 2026; the client converts 32-bit fastfiles at first start, one `Unlinker.exe` per CPU core with no memory bound and no override (iw4x-client `25fe3bd`), and `cedf4cc` (r5444) forces a full redo of earlier conversions. The Steam release already ships 64-bit fastfiles, so only IW4x's own convert: measured 130 files, ~25 s, 3.0 GB peak on 12 cores, healthy from an empty volume in 90 s. The old dedicated-server pack (`binkw32.dll`, `mss32.dll`, `zone/dlc/`) also converts the campaign zones, 246 files: 6.2 GB in 56 s on a 7.7 GB host, which swapped prod into a load average of 345. An interrupted run starts over, so it never finishes there. Upstream closed the report (iw4x/iw4x-client#457) as unsupported files. The Steam release lacks `binkw32.dll`, `mss32.dll`, `usermaps/`, `userraw/` and `zone/dlc/`, so those are linked only when present, with no warning. It also lacks the ten official DLC maps (abandon, compact, complex, crash, fuel2, overgrown, storm, strike, trailerpark, vacant), and the launcher does not ship them. An old install's `zone/dlc/` copies, added to the mount, convert with the rest (147 files, 3.1 GB) and load. `iw4x/shrink` took a Steam install from 12 GB to 6.4 GB, and the server ran on it, though no client has joined to check file checks.

   **The launcher has no `--path` flag.** It canonicalises `/proc/self/exe` and uses its own directory as the installation root, ignoring cwd. The entrypoint therefore `cp`s the binary into `runtime/gamefiles/` and runs it from there, putting the install root inside the volume. It must be a real copy — `canonical()` resolves a symlink back to `.plutainer/`, an image layer, and the ~800MB it fetches would be re-downloaded on every container recreate.

   Launcher outputs, relative to that root: `iw4x.exe`, `iw4x.dll`, `zonebuilder.exe`, `steam.exe`, `steam_api64.dll`, `iw4x/` (incl. `iw4x_0{0..5}.iwd`), `zone/patch/*.ff`, `zone/zonebuilder/*.ff`, the DLC fastfiles, and `cache/iw4x.db`, the update-check marker. Its `clean()` only prunes files tracked in its own DB, so our symlinks are untouched. Since October 2026 (launcher 1.1.8-b.24/b.25 measured) the fastfiles land under `zone/iw4x/x86/` instead (`patch/`, `zonebuilder/`, `dlc/`, plus `zone/iw4x/x64/patch/`), and some DLC under `main/iw4x/x86/`; a fresh volume's `zone/` holds only `english/` and `iw4x/`. Whether the write-through hazard below applies at the new paths has not been re-measured.

   **Never pre-populate `zone/patch/` or `zone/zonebuilder/`.** The rawfiles component unpacks `release.zip` by writing straight through each destination path, so a symlink at the directory *or* the leaf resolves into the read-only mount and aborts the whole run:

   ```
   [E] failed to extract file: zone/patch/iw4_credits_load.ff
   ```

   That also skips `sync_dlc`/`sync_helper` and leaves rawfiles unstamped, so every later start fails identically and client updates never apply. Nothing is lost by ceding both: the launcher's 56 `zone/patch` entries are a superset of a full MW2 install's 39, and `zone/zonebuilder` is the same lone `zonebuilder_minigun.ff`.

   `zone/english` *is* mirrored. Every component other than rawfiles stages downloads and renames into place, which replaces a symlink rather than writing through it, so mirroring is safe there.

   **The host's `zone/dlc/` is mirrored into `zone/iw4x/x86/dlc/`, never to `zone/dlc/`.** At game start, IW4x's zone conversion takes over anything in a legacy `zone/dlc/` and overwrites the launcher's copies with it (`replacing "zone/dlc/mp_backlot.ff" to "zone/iw4x/x86/dlc/mp_backlot.ff"`, in `runtime/gamefiles/zone-conversion.log`). On a normal install that happens once, because the source is moved away. Re-mirroring `zone/dlc/` on every start made it a loop: for the six maps where the host's bytes differ from upstream's (backlot, carentan, countdown, crash_snow, farm, pipeline, plus their `_load` files), every launcher run fetched them again. That was 231 MB per restart, identical across restarts. The control was running the launcher twice with no game start in between: the second run downloaded nothing. At the new path the mirror earns its place. The launcher accepts the host files that match (a first run queues 45 DLC files, 10 of them into `main/iw4x/x86/`, against 81 before; launcher b.25 and b.24 respectively), and the official MW2 DLC it does not ship (abandon, compact, complex, crash, fuel2, overgrown, storm, strike, trailerpark, vacant) only arrives this way; `mp_abandon` loads from the symlink. After the fix, restarts queue 0 DLC files and transfer 0.25 MB. `cod_stage_iw4x` deletes the old `zone/dlc` links on upgrade but leaves real files for the conversion to migrate once. Measured on a volume whose last writer was `:latest`: the first start on the fix queues the 12 files once, the next queues 0. Not handled: a mount already in the converted layout (`zone/iw4x/x86/dlc/` on the host).

   **Every launcher run makes 5–6 `api.github.com` requests,** even when nothing is out of date, and the launcher has no token support (the only auth string in the binary is `Authorization: Basic`, used for proxies). At GitHub's 60/hour unauthenticated limit, shared across the user's public IP, that is about ten restarts an hour. Plutainer cannot reduce this short of not running the launcher, so `docs/games.md` documents `PLUTAINER_AUTO_UPDATE=false` plus a manual `docker exec … ./iw4x-launcher --skip-launch --no-self-update`.

   **`main/` is mirrored too, never symlinked — since October 2026.** IW4x now moves its own files under `main/iw4x/x86/` (and zone content under `zone/iw4x/x86/`): launcher 1.1.8-b.24 extracts its assets archive there and aborts on `failed to create directory: .../main/iw4x/x`, and an older launcher gets as far as the game, whose first-start zone conversion exits on `"main/iw4x/x86/html/img" could not be created: Access denied`. Both were measured with `main` linked into the read-only mount, on `:latest` as well as the branch. Upgrading a volume from the symlinked layout works: `link_dir_contents` replaces the `main` symlink with a real directory, and the conversion runs. Its log is `runtime/gamefiles/zone-conversion.log`.

   A launcher failure is fatal only on first run (no `iw4x.exe` yet); otherwise it warns and starts the existing install.

   **Ezz BOIII (BO3).** Symlinks game files, installs `boiii.exe` and BOIII's `data/` set from BOIII's own update manifest with `sync-boiii.py` (see below), seeds the Dss0/t7-server-config `zone/` configs, fans out config symlinks, `launch_game wine boiii.exe -headless -dedicated -quiet-crash [-nosnd] ... +exec <cfg>` — with **no** `+map_rotate` (below). No mod dir — on BO3 the MOD is a Steam Workshop ID, not a path. `usermaps/` is mirrored when the mount has one, which is how Workshop maps reach the server.

   **`PLUTAINER_AUTO_UPDATE=false` has to disable two updaters, not one.** BOIII ships an in-game updater as well as the binary Plutainer downloads, so the variable both skips `sync-boiii.py` and passes `-noupdate`. Without the second half, a hand-built `boiii.exe` in the volume is replaced at the next start — which is not hypothetical, since that is how it is developed.

   **BOIII's `data/` set is not optional for a server.** A fresh dedicated server without it never gets far enough to fetch it itself, so `sync-boiii.py` mirrors it from BOIII's own manifest (`r2.ezz.lol/boiii.json`, `[path, size, sha1]`) into `runtime/boiii/`, which `cod_stage_boiii` links in as `%LOCALAPPDATA%\boiii` — the Wine prefix is in the image layer, so it would not survive a recreate otherwise. Without it, two things break, both measured on v3.0.0: the server exits at once on `main.html` missing ("BOIII needs an active internet connection"), and with that stubbed it runs but `getstatus` keys come back as hashes (`\0xB78F06C4\mp_spire` for `mapname`), so the health check never sees a map. The bucket 403s urllib's default User-Agent.

   The same manifest lists `boiii.exe` (identical, by sha1, to the GitHub `releases/latest` asset), so the binary comes from there too, matched on **sha1, never a timestamp**. `wget -N` was used before and cannot go backwards: the beta exe is newer than stable, so a server switched back would have kept running beta.

   **BOIII's in-game updater does run on a stable dedicated server, and it is destructive.** `file_updater::cleanup_root_directory` deletes everything in the appdata root except `data/`, `user/` and files in its manifest, and `cleanup_data_directory` prunes `data/` to exactly the manifest. Measured: it deleted a sync state file kept in the root, which silently broke channel-switch pruning. So `sync-boiii.py` keeps no state: it prunes `data/` to the active manifest itself, matching what BOIII does. Never store anything in `runtime/boiii/` outside `user/`.

   **`PLUTAINER_GAME_BETA=true` selects the game client's beta channel.** It is named `GAME_` because `PLUTAINER_BETA` read as a beta of Plutainer. `core.sh` owns `plutainer_beta_requested` (accepts only `true`/`false`, holds otherwise), `plutainer_refuse_beta` and `plutainer_warn_beta_skipped`. A cod game opts in with `COD_BETA=1` in the table; `codentry.sh` refuses every other one, and `steamentry.sh`/`nebulaentry.sh` always refuse (pointing at `PLUTAINER_STEAM_BETA` and `PLUTAINER_NEBULA_VERSION`). Running stable while the user believes it is a beta would have them reporting the wrong build upstream, so refusal beats a warning.
   - **boiii:** `sync-boiii.py --channel beta` reads `r2.ezz.lol/boiii-beta.json` and fetches from `r2.ezz.lol/boiii/beta/`. The launch always gets `-noupdate`, because the in-game updater follows the stable manifest unless BOIII's own `-beta` flag is passed and would put the stable exe back. `-beta` itself is unusable: `launch_beta_server_if_needed` (main.cpp) downloads `versions/boiii-beta.exe`, `CreateProcessW`s it with `CREATE_NEW_CONSOLE` and returns, so `launch_game`'s child exits while the real server runs orphaned. Measured: beta MP and ZM healthy, beta to stable and back replace the exe and add/remove the channel-only `data/` files (beta adds `custom_scripts/zm/ranked.gsc` and three `ui_scripts`, stable has `kick_menu`).
   - **iw4x:** the launcher gets `--prerelease`. On 2026-10-06 none of the client, launcher or rawfiles repos had a pre-release, so it installed the same files as stable and a real beta switch is unverified.
   - With `PLUTAINER_AUTO_UPDATE=false` nothing is fetched, so the channel cannot change; `plutainer_warn_beta_skipped` says so instead of letting the `channel : beta` line lie.

   **`-nosnd` when the mount has no `zone/snd/`.** The Unranked Dedicated Server package ships no sound banks, and BOIII makes the first failed bank fatal (`sound bank - name: mp_biodome.all ... failed to load`, exit 139).

   **MP configs must exec `gamedata/gamesettings/mp/gamesettings_default.cfg` before the gametype file — this was the "spawn with fists" bug.** The Dss0 MP config execs only `gamesettings_tdm.cfg`. T7x resolved that from the seed's own `t7x/gamesettings/` copy, which chained the defaults; BOIII serves the stock fastfile copy, which does not, so every gametype setting stays unset and every class (custom, default, `unlockall`) spawns with fists. BOIII's gamesettings override (`<game>/boiii/gamesettings`, appdata `data/gamesettings`) has no effect on a dedicated server — both were tried, the log still says `from fastfile`. The stock fastfile *does* carry the MP defaults, so `apply_boiii_mp_defaults` in `tools/refresh-seeds.sh` adds the two exec lines the ZM seed already has. That was found under `+map_rotate`, which skipped the lobby. On the lobby path (below), the lobby itself execs `gamesettings_default.cfg` and then the gametype file before loading the map, so a T7x-era config without the line gets the defaults anyway (log-verified). The launch-time `+exec` shim that once covered such configs was removed with `+map_rotate`. The seed lines stay because they are harmless and match the ZM seed. Verified with a real client under `+map_rotate`: fists before, a gun after. The ~54 `Could not find weapon` lines per MP load are a red herring — T7x prints the same ones.

   **The lobby script is what loads the first map — never pass `+map_rotate` to BOIII.** `sv_lobby_mode` and `sv_skip_lobby` are not engine dvars: BOIII's bundled Lua `server_lobby_selector` reads them, overrides `Lobby.Process.CreateDedicatedModsLobby` to host the named lobby (ZM, MP, …), and with `sv_skip_lobby 1` runs `lobby_setgametype`/`lobby_setmap` from the first `sv_maprotation` entry and then `launchgame`. Since v3.1.0 the script ships in BOIII's own `data/lobby_scripts/` (it is in `boiii.json`), so `sync-boiii.py` delivers it and Plutainer vendors nothing; before that it was copied from the Dss0 bundle's `t7x/lobby_scripts`. Verified clean-room on v3.1.0: MP loads `mp_biodome` and ZM `zm_tomb` with no seeded script. Without it the server hosts an MP lobby (`mp_biodome`, tdm/dom), "Server is not running", and the two dvars read back as unregistered hashes. `+map_rotate` at launch runs before the lobby exists, still in the multiplayer session mode, so a `zm_` level loads `mp_common` and dies on `perklistitemfactory.lua` — measured identically on T7x given the argument, which is why T7x never had one. This cost a wrong upstream PR (Ezz-lol/boiii-free#311, a `Com_SessionMode_SetMode` patch) before the script was found; stock v3.0.0 needs no patch. Hence `cod_launch_boiii` skips `cod_append_map_rotate` and `PLUTAINER_MAP_ROTATE` does not apply.

   **The engine label is `ezz`, after the client's owner**, the way `plutonium` is. The game tag is `boiii` and the base game is `boiii`, so hooks resolve on the game name and the engine field only carries provenance.

   **`t7x` was removed, not renamed.** Black Ops III is served by BOIII alone now, so the tag is retired rather than unknown: `plutainer_explain_retired_game` in `lib/core.sh` catches it before the "unknown game" message and says to set `PLUTAINER_GAME=boiii`. No volume migration goes with it — same gamefiles mount, same `app/configs/`, same `zone/` config dir. That function is the one place a retired tag is explained; `derive_family` stays a pure lookup.

   **`-headless` is what removes the X dependency — do not drop it.** BOIII's `console` component builds a real Win32 console *window* unless `game::is_headless()`; with `-headless` it attaches to the parent console and `fputs`es to stdout instead. Without it, under Wine with no display, the process hangs at `err:winediag:nodrv_CreateWindow` and never binds its port. `-dedicated` is separate and still required (it forces `is_server` rather than relying on the "server exe present, client exe absent" fallback). `-quiet-crash` keeps a crash off a dialog nothing can dismiss.

   **CoD4x.** CoD4x (Call of Duty 4) entrypoint. MP only. Same shape as the rest: mirrors `main/` and `zone/english/` from the read-only mount, stages the server binary and CoD4x assets, seeds configs, fans out config symlinks, validates, `launch_game ./cod4x18_dedrun`.

   **It does not use Wine** (nor does the `activision` engine below). Upstream publishes a native Linux dedicated server, `cod4x18_dedrun`, and it is a plain console app — no window, so no display either. The Windows build was tested and dies at `nodrv_CreateWindow` exactly as BOIII does without `-headless`, which would have meant reintroducing Xvfb. The native binary was the risk to check instead: it is a 32-bit x86 ELF, and 32-bit Linux socket code is what Docker's seccomp blocks via `socketcall(2)` — the very reason this image sits on an Arch pure-WoW64 base. Measured: it opens its UDP and TCP sockets fine. Cost is `lib32-glibc` + `lib32-gcc-libs` from multilib.

   **Therefore CoD4x is amd64-only** — a 32-bit x86 ELF cannot run on arm64 at all. The entrypoint checks for the binary and `hold_indefinitely`s with an explanation, the same capability-check (not arch-check) pattern the iw4x hook uses.

   The binary is **copied** into the volume, not symlinked: CoD4x self-updates in place, which would fail against a read-only image layer, and a copy means an updated build survives container recreation. Same reasoning as the IW4x launcher, different cause.

   **Two assets come from the *client* release, and are not optional.** The server release ships only binaries and plugin zips; the server refuses to load any map without `zone/english/cod4x_patchv2.ff`, which upstream publishes under `CoD4x_Client_pub`. `jcod4x_00.iwd` is referenced too. Nothing else from the client is used — `cod4x_021.dll`, `launcher.dll`, `core` and `mss` are client-side, and `cod4x_ambfix.ff` is referenced zero times by a running server. Both refs are pinned (`COD4X_SERVER_REF`, `COD4X_CLIENT_REF`) rather than tracking latest: the last server release is 2022 and the binary self-updates anyway.

   **`steam_api.so` and `steamclient.so` are not optional either.** The first is CoD4x's own bridge (not Valve's `libsteam_api.so`), the second is Valve's, and both are only in the server package on cod4x.ovh, in neither GitHub release. Without them the server logs `steam_api.so not found`, starts normally, and gives every player the id `0`. The server logs in to Steam anonymously. The package is pinned by checksum (`COD4X_PACKAGE_SHA256`), because its address is a forum upload.

   **`sv_maxclients` is read out of the config and passed on the command line.** It is `CVAR_INIT` in CoD4x, so by the time the config runs it only logs `sv_maxclients is write protected.` and stays at 16, whatever the seed's 24 says. It goes ahead of `PLUTAINER_EXTRA_ARGS`, and the last one wins. Measured with the seed's 4 private slots, which `getinfo` leaves out: 12 before, 20 with the seed's 24, 36 with 40 in the extra args, 12 with the line deleted.

   Without `PLUTAINER_COD4X_AUTH_TOKEN` the launch passes `sv_authorizemode -1`; the server runs and is fully playable, just unlisted on the master.

   **CoD1, UO, CoD2, CoD2x (engine `activision`).** Activision's final Linux servers (1.5b, 1.51b, 1.3), native 32-bit, one shared `cod_*_activision` hook set; only `cod_update_cod2x` differs. They never update, so they run from the image (`activision/`, filled by a Dockerfile stage that checksums the *files*, since the archives are only on community mirrors). `libstdc++.so.5` (GCC 3) comes from Debian; Arch dropped it. Library path and `LD_PRELOAD` go through `env` in the launch command so 64-bit programs never see them.

   What was measured, and is easy to undo by accident:
   - **`cod2` is zk_libcod, not CoD2x, and is the recommended tag.** A CoD2x server rejects any client without CoD2x (`src/shared/server.cpp`) although its `getinfo` says protocol 118; a stock Steam client got the refusal. zk_libcod admits both, tested with real clients. Sampled hourly over ten hours: 262 to 401 moving players on 1.3 servers, 0 to 58 on CoD2x ones. CoD2x's pull is bans by hardware ID.
   - **Paks beat loose files for `exec`.** CoD1's `pak0.pk3` has a `server.cfg`, CoD2's `iw_00.iwd` has `server_tdm.cfg` and friends, and the user's file of that name is silently ignored (measured on CoD1, CoD2, CoD2x). Hence `dedicated.cfg` everywhere and `cod_validate_activision`.
   - **CoD1 and UO read `rconPassword`, not `rcon_password`** (`COD_RCON_CVAR` in the table). The first rig set both and hid it.
   - **`game.mp.i386.so` must be a real copy in `main/`.** vcodlib finds it by path in `/proc/self/maps`, which shows a symlink's target; linked, the server died with signal 11 on the first map. **With `fs_game` set it is loaded from the mod folder only**, so a copy goes there too, or the server stops with `failed dlopen() completely`.
   - **Only `.pk3`/`.iwd` are linked from the mount**, and never `iw_CoD2x*.iwd`: on a stock server it would enter the pure list and lock out stock clients. `cod2` also deletes the one a `cod2x` run left in the volume.
   - Steam ships CoD1 with `Main/`; the server wants `main/`. `COD_PATHS_NOCASE` and `cod_find_nocase` cover that.
   - CoD2x states no licence, so it is fetched on first start (pinned, checksummed) rather than shipped. It then updates itself in the volume, `sv_update 0` stops that.
   - vcodlib is pinned to `test-bin09`: `test-bin10` needs a 32-bit `libcurl.so.4`.
   - LAN players get GUID 0 on `cod1`, `coduo` and `cod2`. Real GUIDs for internet players are **unverified**.
   - `sv_masterN` does not exist in the stock CoD1, UO and CoD2 binaries, whatever cod.pm's guide says: they report to Activision only. That works: all four games were listed within 15 s.
   - Slimmed paks (`tools/slim-paks.py`) keep every central-directory name, CRC and size and empty the media bodies. Pak checksums are computed from those CRCs, so they are identical, and real clients joined under `sv_pure 1`.

3. **`games/steamentry.sh`** — SteamCMD family entrypoint. **One script serves every game in the family**; per-game differences live in a table plus optional hooks in `lib/steam.sh`, so adding a game is a table row, not a new entry script. If a game ever needs a `case` block here, the abstraction has slipped.

   Shape matches the CoD entry scripts deliberately: resolve the game, put the server on disk, seed a config on first run, apply the generic `PLUTAINER_*` settings, validate, launch. Differences: no gamefiles mount, no Wine, and whether configs get symlinked into the install is per game (`stage` hook) rather than family-wide.

   **Install and persistent data are deliberately separate.** `app/runtime/steam/<game>/` is SteamCMD's, and it may replace anything in there on update; `app/runtime/gamedata/<game>/` holds worlds, saves and logs and SteamCMD never touches it.

   **SteamCMD's first contact is unreliable, so `app_update` is retried.** Its first run downloads its own client and re-execs; an `+app_update` issued before that settles fails with `Failed to install app '<id>' (Missing configuration)`. Measured on both 7DTD and HL2:DM in fresh containers, with the immediately following attempt succeeding. Pre-bootstrapping with `steamcmd.sh +quit` first — at runtime or at image build time — was tried and did **not** reliably prevent it. Three attempts, 5s apart; a genuinely broken install fails identically every time and still ends in the refusal.

   **Not pre-bootstrapped at build time.** `steamcmd.sh +quit` in the Dockerfile would pull a few hundred MB of Steam client into `$HOME` that every CoD-only user carries forever. The retry above is the trade. Xvfb is present for Nebula because Wine needs a display driver even when Unity uses its null graphics device; other games do not launch through it.

   **Source 1 servers do not answer on loopback.** Measured on HL2:DM and L4D2 (CS2, oddly, does answer on loopback — another reason to try both rather than encode it): an identical A2S query times out on `127.0.0.1` and replies immediately on the container's own address, with the server healthy throughout; its RCON socket likewise `LISTEN`s on the container IP, not `0.0.0.0`. `plutainer_query_hosts` returns loopback then the container address, and both `healthcheck.sh` and `rcon-cli` try them in order rather than encoding which engine behaves which way.

   **A depot-shipped config must be reclaimed, not respected.** `link_configs` refuses to replace a *real* file at the engine path, because for the CoD families that is the strongest signal of user intent. Inside a SteamCMD install it means the opposite: the directory is Steam's, so a real file is whatever the depot shipped and gets restored on the next update anyway. CS2 exposed this — its depot ships a 33-byte `game/csgo/cfg/server.cfg` reading `// Defaults in server_default.cfg`, so the fan-out skipped it with a warning and the server ran on stock settings (hostname, hibernation and logging all ignored) while `app/configs/server.cfg` sat there looking correct. `steam_reclaim_depot_configs` moves the depot's copy to `<name>.depot-original` first. Measured before/after: `hostname = Counter-Strike 2` → `hostname = Plutainer CS2 Test`, and the A2S name a browser shows changed with it.

   **`STEAM_WORKDIR`.** CS2 is launched through the depot's own `game/cs2.sh` from inside `game/`, not the raw `bin/linuxsteamrt64/cs2`, because that wrapper sets up the Steam Runtime library paths the binary is linked against.

   **CS2 needs `-usercon`** or it refuses every RCON connection whatever `rcon_password` says, and the password is passed on the command line as well as written to the config because RCON initialises before `server.cfg` is exec'd. `PLUTAINER_CS2_GSLT` fills the same role as CoD4x's masterserver token.

   **srcds event logs are redirected out of the install.** `log on` writes to `<install>/<game>/logs/`, which SteamCMD owns and which `log-watcher.sh` prunes (an install is tens of thousands of files to walk every 2s). `steam_redirect_srcds_logs` symlinks that directory into `gamedata/<game>/logs`, so the watcher surfaces them in `app/logs/` like every other game.

   **Log rotation is off for this family** (`PLUTAINER_LOG_ROTATE=false`). Copy-truncate is only valid against an O_APPEND writer; a Unity `-logfile` writer keeps its own offset, so truncation would leave a sparse hole and the apparent size would snap straight back over the limit, re-triggering every poll. Unmeasured against a live 7DTD, so the safe failure (an unbounded log, which is what the game does unmanaged) was chosen over a rotation loop. The real fix, when there is time to test it, is `-logfile -` teed through an append-mode fd — which would also put the server in `docker logs`, where it currently prints nothing.

   **Some apps need a multi-phase install — `STEAM_INSTALL_PLATFORMS`.** Valve restricted anonymous Linux installation of L4D2 (app `222860`): *every* depot is flagged `windows`, including the 9.5 GB content one, so a plain `app_update` on Linux fails with `Invalid platform`. Open upstream issue (ValveSoftware/steam-for-linux#11522) which also breaks LinuxGSM, so "it used to work" is true and not a local fault.

   The fix, which [Left4DevOps/l4d2-docker](https://github.com/Left4DevOps/l4d2-docker) also uses, is to run `app_update` once per platform inside one SteamCMD session: force `windows` to fetch the content, then force `linux` and update again with `validate` so the native binaries depot overlays it. The table expresses that as `STEAM_INSTALL_PLATFORMS="windows linux"`; games with an empty value take the normal single-phase path. Verified: the result runs `srcds_linux` (32-bit ELF), no Wine process, and the server reports `os: Linux Dedicated`.

   Its 32-bit ELF is only runnable here for the same reason CoD4x is — the Arch pure-WoW64 base sidesteps Docker's `socketcall(2)` seccomp block.

   **Insurgency: Sandstorm (`sandstorm`, engine `unreal`)** is the first non-Source, non-Unity game here, and it is a table row plus `steam_*_sandstorm` hooks with no change to `steamentry.sh`'s shape. What it forced into the family, all measured on app `581330`:
   - **A separate query port.** A2S is answered only on `-QueryPort` (default 27131); the same query to the game port times out. The table's optional `STEAM_DEFAULT_QUERY_PORT` marks such a game, and `resolve_query_port` in `core.sh` gives the health check and the entry script one answer (`PLUTAINER_QUERY_PORT` is honoured only where the table declares a query port, and warned about elsewhere). Every other game's query port is its game port, so nothing else changed behaviour.
   - **RCON on its own TCP listener**, configured in `Game.ini` `[Rcon]` (`bEnabled`, `Password`, `ListenPort`, default 27015) — the Unreal analogue of `rcon_password` in a cfg, so `steam_configure_sandstorm` writes it and `steam_admin_sandstorm` reads it back with `steam_ini_set`/`steam_ini_get`. The existing `protocols/source_rcon.py` works unchanged, empty-packet sentinel included.
   - **Unreal rewrites `Saved/Config/LinuxServer/Game.ini` from memory on a graceful exit.** It writes *through* the symlink into `configs/Game.ini` and leaves the link in place, so values persist — but ini comments are dropped. Under the image's default `SIGKILL` stop nothing is rewritten. Measured both ways.
   - **`Insurgency/Saved/` is server-written state inside the SteamCMD install** (logs, the other engine inis, mod.io cache), so `steam_persist_dir` moves it to `gamedata/sandstorm/Saved`. That helper is the srcds log redirect generalised; `steam_redirect_srcds_logs` now calls it.
   - **Configs are not `*.cfg`**, so `fs.sh` gained `link_named_configs` (named files, same relative-link and real-file-blocks rules) with the single-link step factored out of `link_configs` as `link_config_file`. `steam_lift_engine_configs` is the auto-lift for a real file already at the engine path.
   - **Voice is ICE peer-to-peer on a random UDP port per start**, so it only works with `network_mode: host`; behind Docker NAT the server's checks to the client go unanswered. On the host network `[Rcon] ListenAddressOverride` is ignored unless `bUseBroadcastAddress=False` — the listener stayed on `0.0.0.0` until both were set. Documented in games.md rather than coded, since the network mode is the compose file's choice.
   - **The GSLT variable is now family-wide**, `PLUTAINER_STEAM_GSLT` via `steam_gslt`, with `PLUTAINER_CS2_GSLT` still read. The token is issued for the *game's* app ID (581320), not the server's.

4. **`games/nebulaentry.sh`** — Dyson Sphere Program/Nebula entrypoint. The owned game install is mounted read-only, mirrored into `runtime/nebula/nebula/game/`, and overlaid with BepInEx plus the requested Nebula/extra-plugin dependency graphs by `install-thunderstore.py`. `PLUTAINER_NEBULA_VERSION` and every package in `PLUTAINER_NEBULA_MODS` accept `latest` or an exact version; latest roots re-walk their current metadata on every start so dependency-only updates are found. Its versioned state makes the extra-plugin list declarative: dropped roots and newly orphaned managed dependencies are removed, while configs and untracked manual plugins are preserved. The image also overlays its pinned, checksum-verified Goldberg `steam_api64.dll` into DSP's writable plugin path because the desktop game calls `SteamAPI_Init` in headless mode; never modify the source mount and never put Steam credentials in the container. The source mount's own BepInEx files are ignored so runtime updates never write through into the host install. The whole BepInEx config directory is linked to `app/configs/`; DSP's Documents directory is linked to `runtime/gamedata/nebula/`, which keeps `.dsv`, `.server`, and `player.key` persistent. **`nebula_seed_options` writes DSP's `options.xml` before the first start, and the server never boots without it.** With no file, or one without `VersionNumber`, the game treats the start as a first launch and waits before the main menu on a step headless can never answer. One core spins in UnityPlayer, VFPreload never runs, and Nebula never logs `Loading game version`. The language alone was not enough. Measured on 0.10.35 (Unity 2022.3): no file, port closed after 40 min (`:latest` too); version + language, listening in ~45 s; a fresh volume healthy in 46 s through the entrypoint. Nebula's own Wine harness (`NebulaScenarios/scripts/instance.sh`) copies `options.xml` from a played install for the same reason. An existing file is never touched, so a volume whose first start hung under v2 already has the game-written file and boots on upgrade. Fresh volumes use `-newgame-cfg`, later starts use `-load-latest`, and an explicit save or new-game request wins. `launch_game_graceful_signal INT` translates the service's SIGTERM into Nebula's documented Ctrl+C save path, then the Nebula stop hook waits for both `_lastexit_` files to settle before terminating a stuck Wine wrapper.

5. **`lib/`** — The shared library, split so that a family change does not require reading unrelated platform helpers. This is the main structural guard against the three platforms bleeding into each other:

    | File | Owns |
    | --- | --- |
    | `core.sh` | Volume paths, family detection, process lifecycle, the hook mechanism, and the dispatchers `healthcheck.sh`/`rcon-cli` use. Sources the other three. |
    | `fs.sh` | `link_files`, `link_dir_contents`, `link_configs` — symlink hygiene shared by the families. |
    | `cod.sh` | The cod game table plus its hooks: game-file staging, updaters, launch arguments, config layout, `rcon_password` parsing/writing, the T5/T6 whitelist. |
    | `steam.sh` | The steam game table plus its hooks: SteamCMD install/update, XML and cfg editing, launch arguments. |
    | `nebula.sh` | The Nebula paths, read-only game mirror, Thunderstore overlay, BepInEx config storage, and DSP save layout. |

    Audited for coupling: **zero cross-family calls in either direction**. Anything both needed — the symlink helpers — was moved to `fs.sh` instead.

    **Hooks (`plutainer_hook`, `plutainer_require_hooks`).** The table-driven cod and steam families name per-game behaviour `<family>_<hook>_<suffix>` and try suffixes most-specific-first, so a game inherits its engine's implementation and overrides only what genuinely differs — `steam_launch_args_cs2` exists, but CS2's seed/configure/stage come from `srcds`. Hook names are strings, so `plutainer_require_hooks` verifies the mandatory ones resolve at startup and prints what it tried.

    All three family libraries are always loaded — `healthcheck.sh` and `rcon-cli` dispatch on `GAME_TYPE` at runtime and need every set available. The split is about where code is allowed to live, not about loading less of it.

    **`lib/core.sh`** key helpers:
   - Volume path constants: `PLUTAINER_APP_DIR`, `PLUTAINER_CONFIGS_DIR`, `PLUTAINER_RUNTIME_DIR`, `PLUTAINER_GAMEFILES_DIR`, `PLUTAINER_PLUTONIUM_DIR`, `PLUTAINER_SOURCE_DIR`, `PLUTAINER_STEAM_DIR`, `PLUTAINER_GAMEDATA_DIR`.
   - `hold_indefinitely <msg>`: print the error, then `exec sleep infinity` so the container stays `Up` instead of looping through restarts. Used for any startup validation failure. Also writes the message to `/tmp/plutainer-hold`, which `healthcheck.sh` reports first so `docker inspect` shows the real reason; `entrypoint.sh` deletes it first thing, because `docker restart` keeps the container's `/tmp`.
   - `plutainer_flag <VAR> [default]`: every on/off variable goes through this, never a string compare. Accepts `true/false`, `1/0`, `yes/no`, `on/off` in any case; empty or unrecognised means the table default in `PLUTAINER_FLAG_DEFAULTS`. Unrecognised is deliberately not a hold: before the helper, each flag compared against one exact string, so anything else already meant the default, and an auto-updated container must keep running as it did. `plutainer_warn_settings` (from `entrypoint.sh`) warns about such values and about any set `PLUTAINER_*` not in `PLUTAINER_KNOWN_VARS`, with the nearest name. Add a new variable to that list. `PLUTAINER_GAME_BETA` still holds on a bad value, as it always did.
   - `plutainer_print_command <cmd>...`: the only way a launch command is echoed. Masks the value of every variable in `PLUTAINER_SECRET_VARS` (whole-argument, or inside an argument for values of 4+ characters) plus the argument after `+rcon_password`/`+sv_setsteamaccount`/`+sv_password`/`-password` and `-GSLTToken=`. Users are asked to post `docker logs`, so nothing may print a credential; a new secret variable goes in that list.
   - `launch_game <cmd>...`: wraps the game invocation; on exit, sleeps 30s before letting the script exit, so docker's restart policy throttles to ~1 restart per 30s.
   - `derive_family <game-tag>`: returns `cod`, `steam`, or `nebula`, by asking each family whether it knows the tag. No list is duplicated here, so adding a game touches one file.
   - `plutainer_hook` / `plutainer_hook_exists` / `plutainer_require_hooks`: the shared hook mechanism, above.
   - `plutainer_hook_optional`: for steps most games skip (`preflight`, `validate`, `configure`, `stage`). No hook is silent; a failing hook is reported with a `[WARN]` and then ignored, as the `|| true` it replaced ignored it. It still calls the hook from an `||` list on purpose: that keeps `set -e` off inside the hook, as it always was, so a stray non-zero command cannot start killing a server that ran fine before. A hook that must stop the start holds itself.
   - `resolve_active_port`: the port the server will actually use, resolved once so the entry script, health check and rcon-cli cannot disagree.
   - `launch_game` / `launch_game_graceful`: see Restart behaviour at the bottom.
   - `plutainer_query_hosts`: loopback, then the container's own address. Uses `ip` rather than `hostname -i` — iproute2 is already a dependency (the T5/T6 gateway detection uses it) while Arch's `hostname` comes from inetutils, which this image does not install.
   - `resolve_config_path` / `resolve_admin_endpoint`: family dispatchers, used by `healthcheck.sh` and `rcon-cli`. Entry scripts call the family functions directly.
   - `detect_game_type`: validates `PLUTAINER_GAME` (no shim — only PLUTAINER_* accepted), sets `GAME_TYPE`/`GAME_NAME`/`BASE_GAME`/`CONFIG_FILE`/`CUSTOM_PORT`. `CONFIG_FILE` falls back to the cod table's `COD_DEFAULT_CONFIG` (set `CONFIG_FILE_DEFAULTED=true`), resolved here so the entry script, health check and rcon-cli agree. `t4sp` and `boiii` have none, because each serves two modes; `codentry.sh` names the choices from `COD_DEFAULT_CONFIG_CHOICES`.
   - `resolve_default_port`, `resolve_engine_config_dir`, `resolve_mod_config_dir`.
   - `resolve_config_layout`: sets `CONFIG_SOT_DIR` and `ALT_CONFIG_DIR` based on `PLUTAINER_USE_RAW_CONFIGS`. Default: SOT = `configs/`, ALT = engine dir. With raw mode on: swapped.
   - `resolve_config_path`: convenience wrapper that resolves the engine dir + layout in one call so healthcheck/rcon-cli only need this.
   - `link_files <src> <dest> <name1>...`: existence-guarded symlink helper; replaces unsafe `ln -sf src/{a,b,c} dest/` bash brace expansion.
   - `link_dir_contents <src_root> <dest_root> <name>`: mirrors `src_root/name` into `dest_root/name`, recreating **every** directory level as a real dir and symlinking only leaf files. Use instead of `link_files` for any dir that must stay writable while also carrying read-only host game files — the engine config dir, or one an updater writes into. A symlinked dir at *any* depth inherits the read-only mount, so mirroring only the top level is not enough. `name` may be nested (`zone/english`) to mirror one subtree and leave its siblings alone; symlinks are replaced at every component of the path, since an older image may have linked a parent. Never overwrites a real file at the destination, so an updater-written copy wins over the host's.
   - `seed_configs <game-key> <asset-root> <cfg-root-rel>`: walks bundled seed, lifts top-level `*.cfg` files inside `cfg-root-rel` into `CONFIG_SOT_DIR`, places everything else under `asset-root`. Idempotent. Each top-level cfg is also copied to `configs/.defaults/` by `refresh_seed_default` (`lib/fs.sh`) on every start, so a seed fix reaches an existing volume as something to diff against rather than a change to the user's file; the SteamCMD seed helpers do the same, Nebula does not. **What a game does not use is not vendored** — `seed-configs/boiii/` holds the Dss0 bundle's `zone/` configs, and neither its `t7x/` tree (another client's data directory; the lobby script comes from BOIII's own `data/` now) nor `server_cp.cfg` (BOIII hosts MP and ZM only), both dropped by `tools/refresh-seeds.sh` rather than filtered at runtime.
   - `link_configs <engine-dir1> [engine-dir2 ...]`: variadic. Fans out symlinks from every `configs/*.cfg` into each engine dir using relative paths. Refuses to overwrite a real (non-symlink) file at engine path (warns instead). Reaps dangling cfg symlinks. No-op when `PLUTAINER_USE_RAW_CONFIGS=true`.
   - `ensure_config_present`: checks that `CONFIG_FILE` exists at `CONFIG_SOT_DIR`. If absent there but present as a real file at the ALT location, moves it (auto-lift). Auto-lift keeps a differing `configs/` copy as `<file>.bak-<timestamp>` before overwriting it. If absent everywhere, prints a refusal with a `find -iname` case-insensitive hint, returns non-zero.
   - `check_volume_version`: refuses v1 volumes with explicit migration instructions; initialises fresh volumes; writes `.plutainer-version=3`, and rewrites a `2` to `3` in place (the layout change itself is `adopt_user_dir`'s, on every start). The marker is also the banner's major version; they move together. `:v2-final` accepts `3` and runs the volume through the links, so pinning back is a real rollback; older v2 builds refuse it. A marker higher than 3 is refused as "already upgraded by a newer Plutainer", pointing at `.plutainer-moves.log`.
   - `resolve_rcon_whitelist_args`: builds `+rconWhitelistAdd <ip>` launch args (into `RCON_WHITELIST_ARGS`) from the container's detected default gateway plus `PLUTAINER_RCON_WHITELIST`. **T5/T6 only** — see the IW4MAdmin note under `entrypoint.sh`. Disable the gateway entry with `PLUTAINER_RCON_WHITELIST_GATEWAY=false`.
   - `apply_rcon_password`: writes `PLUTAINER_RCON_PASSWORD` into `CONFIG_SOT_DIR/CONFIG_FILE`. **Opt-in and never destructive** — unset or empty is a no-op, so it can't null out a password the user set by hand. Rewrites the value on an existing `rcon_password` line (keeping its trailing `//` comment) or appends one. Uses python3, not sed: the value is arbitrary user input that would otherwise need escaping against sed's replacement metacharacters. There is deliberately **no default value** — a shipped placeholder would be a known credential on a port anyone can find by scanning for `getstatus` responders. Called by all three entrypoints after `ensure_config_present`.
   - `extract_rcon_password`: parses `rcon_password` from `CONFIG_PATH`. Handles double-quoted, single-quoted, and unquoted values. Strips `//` comments. On failure, prints a structured `[WARN]` (don't block startup) telling the user the accepted forms and not to set the password via `PLUTAINER_EXTRA_ARGS`.

6. **`migrate-v1-to-v2.sh`** — One-shot migration tool, run via `docker run --entrypoint`. Moves `app/gamefiles` → `app/runtime/gamefiles`, `app/plutonium` → `app/runtime/plutonium`, lifts top-level cfg files from known engine config dirs into `app/configs/` and replaces them with relative symlinks, clears stale `app/logs/` entries, writes `.plutainer-version=2`. Supports `--dry-run`.

6. **`log-watcher.sh`** — Background poller started by each entrypoint before `exec wine`. Discovers every `*.log` under `/home/plutainer/app/` (excluding `app/logs/` itself to avoid cycles) and maintains a hardlink at `/home/plutainer/app/logs/<basename>` to the active one. Active = newest mtime >= container boot time. Agnostic to log name. **Hardlinks since v3, not symlinks:** .NET's `FileInfo.Length` on a symlink is the link text's length, so IW4MAdmin reading through a `logs/` directory mount saw a constant size and never read an event; v2 could only document "mount the file". A hardlink is the file, so a directory mount works and follows a mod switch (the watcher relinks when the path changes or `! -ef`). Rotation is copy-truncate, so the inode, and the link, survive it. Where `ln` fails (the log is on another mount: `link(2)` gives `EXDEV` across bind mounts even on one disk, measured) it falls back to a relative symlink and says so. Disable with `PLUTAINER_LOG_SYMLINKS=false`; poll interval via `PLUTAINER_LOG_POLL_INTERVAL` (default 2s).

   Two knobs exist for the SteamCMD family, both set by `steamentry.sh` rather than by users:
   - `PLUTAINER_LOG_PRUNE_DIRS` (colon separated) keeps the poller out of a directory. A SteamCMD install is tens of thousands of files and would otherwise be walked every 2 seconds.
   - `PLUTAINER_LOG_ROTATE=false` disables rotation. Copy-truncate is only valid against an O_APPEND writer — see the rotation note under `steamentry.sh`.

7. **`healthcheck.sh`** — Sources `lib/core.sh` and resolves the port. CoD uses Quake3 `getstatus`/`getinfo`; SteamCMD games use Valve `A2S_INFO`; both require a non-empty map. Nebula has no public unauthenticated status query that reports the loaded save without joining, so its table deliberately selects the weaker TCP-connect check. Tries loopback then the container's own address. Enabled by default; disable with `PLUTAINER_HEALTHCHECK=false`. HEALTHCHECK uses `--start-period=5m`.

   **The first passing check on a cod server waits one log-watcher poll before it reports.** A sidecar behind `depends_on: condition: service_healthy` bind-mounts `app/logs/<name>.log` the instant the container turns healthy, and log-watcher places that symlink on its next poll, up to 2s later. A bind mount of a path that does not exist makes Docker create a directory there. Measured on BOIII: log written at :40.9, healthy at :41.7, IW4MAdmin started at :42.2, symlink at :42.8, so IW4MAdmin got a directory. IW5 hit the same race in another run. `/tmp/plutainer-healthy-once` marks that the wait is done; `entrypoint.sh` clears it with the hold file.

   **Why not RCON `status`, which it used before:** both queries are handled by the same connectionless-packet path in the same server frame loop, and both read the map from the same `mapname`/`sv_mapname` cvar, so their failure detection is identical — a stalled loop replies to neither, and a server that has lost its map reports no map to either. RCON only added a dependency on `rcon_password`, which every bundled seed ships empty, so a perfectly healthy first-run server could never report healthy. Match the map key case-insensitively: iw4x/t4/t5/t6 answer `mapname`, BO3 answers `MapName`.

   **`getstatus` first, `getinfo` second — the order is load-bearing in both directions.** IW5 (MW3) does not answer `getstatus` at all, only `getinfo`, so without the fallback a healthy IW5 server reports unhealthy forever. BO3 answers both, but its `infoResponse` advertises the *lobby's* map while `statusResponse` reports the map actually running (observed: `getinfo` → `mp_chinatown` while `getstatus` → `mp_spire` on the same server), so preferring `getinfo` would report the wrong map. Verified across iw4x, t4 MP/ZM, t6 MP/ZM, BO3 MP/ZM (all via `getstatus`) and iw5 (via `getinfo`).

8. **`rcon-cli`** — Interactive and one-shot remote console via `docker exec`. Calls `resolve_admin_endpoint` in `lib/core.sh`, which returns a protocol, port, credential and address list; the script is one small class per protocol and a dispatch table, so a new protocol is a class plus a table entry.

    "RCON" is kept as the command name because it is what people search for, but three different protocols hide behind it:

    | Family | Protocol | Transport | Credential source |
    | --- | --- | --- | --- |
    | Plutonium, IW4x, BOIII, CoD4x | Quake3 RCON | UDP, game port | `rcon_password` in the cfg |
    | Source (hl2dm) | Valve RCON | TCP, game port | `rcon_password` in the cfg |
    | 7 Days to Die | telnet console | TCP, `TelnetPort` | `TelnetPassword` in the XML |
| Insurgency: Sandstorm | Valve RCON | TCP, `[Rcon] ListenPort` | `[Rcon] Password` in `Game.ini` |

    `ADMIN_PROTOCOL=disabled` is a distinct answer from `none`: the game has a console but it is switched off in config, and the user gets told which setting to change.

9. **`protocols/`** — One module per wire protocol, split by protocol rather than by game because the mapping is many-to-many: Quake3 covers seven CoD titles, A2S covers every Steam-networked server regardless of engine, and querying is a different protocol from administering. `quake3.py` (query + rcon), `a2s.py` (query), `source_rcon.py` (admin), `telnet_admin.py` (admin). Which one a game uses is decided by the family tables in `lib/`, not here.

    **`protocols/quake3.py`** (was `pyquake3.py`) — Minimal Quake 3 connectionless-protocol client (UDP), trimmed from the upstream GPL library to the two paths in use: `query_values(query)` (unauthenticated `getstatus`/`getinfo`) backs the health check, `rcon()` backs `rcon-cli`. The upstream `Player`/`parse_players`/`rcon_update` machinery was removed — nothing consumed it.

    **An rcon command is sent once, never retried**: `map_rotate` blocks the server longer than the 1s query retry, and the resend rotated twice. Queries keep their retries. Because the retry also used to hide IW5 silently dropping a command that arrives within ~0.5s of the previous one (0.2s dropped, 0.5s answered), `rcon()` now spaces consecutive commands to a port by 1s, using a timestamp in `/tmp` that every `rcon-cli` call in the container shares.

    Two engine quirks live in `parse_packet`, both found the hard way:
    - **BO3 prefixes its `statusResponse` with a stray `0x44` byte** before the `\xff\xff\xff\xff` connectionless prefix. Demanding the prefix at offset 0 rejected it as `Malformed packet`, which is why **RCON never worked on BO3 at all** — the old healthcheck failed there regardless of password. The prefix is now located within an 8-byte window. (Measured on t7x, which Plutainer no longer ships; BOIII is the same engine and behaves the same way.)
    - **Not every reply has a payload:** t5's zombies build answers unexpected connectionless packets with a bare `disconnect` and no newline. That is now parsed as "type, empty body" so the caller reports "replied without a map name" instead of a parse error.

10. **`tools/refresh-seeds.sh`** — The only thing that should rewrite `seed-configs/`. Resolves each upstream repo's branch to a commit SHA, downloads that exact tarball, copies the per-repo subpaths, strips `*REFERENCE*` dirs and `.bat`/`.sh`/`README*`, appends the iw4x `sv_maprotation` block, applies `harden_rcon_for_docker` (below), and writes `seed-configs/<game>/SOURCE` with the commit.

    **`harden_rcon_for_docker` — two upstream defaults that are wrong inside a container.** `rcon_localhost_bypass` is forced to `1` where the cvar exists (t5 ships `0`, which subjects even loopback to whitelist and rate-limit checks; `rcon-cli` runs over loopback inside the container). And every `rconWhitelistAdd` line is commented out: the seeds ship example IPs from another network (`192.168.0.7`, `10.0.0.12`, `172.16.8.7`), and per upstream's own comment a *non-empty* whitelist admits only those plus loopback — so the placeholders silently block the sidecar IW4MAdmin the user is trying to connect. Verified on a live t4 server: RCON from the Docker gateway was dropped until that gateway's exact IP was whitelisted, and works with no manual step once the placeholders are gone. **Ranges are not an option** — `rconWhitelistAdd "172.16.0.0/12"` answers `Error: Invalid address`, only single addresses are accepted — and enumerating Docker gateways is futile since subnets are user-defined (`172.17.0.1`, `172.26.10.1`, …). Commenting them out restores upstream's own "empty = all IPs" default; RCON still requires the password, which every seed ships empty. Takes game names to refresh a subset; honours `GITHUB_TOKEN` for API rate limits.

    **Seeds are vendored, not fetched at build time.** Six `wget`s of six third-party repos meant any one of them disappearing broke the build for *every* game — and `alterware/t7x` 404'd during development, so this is not hypothetical. Worse, the `RUN` string never changed, so BuildKit cached the layer indefinitely: upstream edits were invisible until eviction and no image could say which revision it shipped. A `COPY` re-hashes on content, so updates are a reviewable commit. Five of the six upstream repos declare no license (`iw4x/iw4-server-configs` is BSD-3-Clause); the published images already redistributed these bytes, so vendoring changes nothing legally, but keep the attribution table in README.

## Volume Layout (v2)

```
/home/plutainer/gamefiles            # read-only host gamefiles bind
/home/plutainer/app/
  configs/                           # User-facing real *.cfg files (flat).
                                     # Edit here. Engine paths symlink in.
  logs/                              # Stable symlinks to active *.log files
                                     # (maintained by log-watcher.sh).
                                     # Sidecars (IW4MAdmin) mount this dir.
  scripts/ usermaps/ mods/           # v3: user-written files, linked from the
                                     # engine path (adopt_user_dir, below).
  runtime/
    gamefiles/                       # Symlinks into host gamefiles plus
                                     # writable game state (mods, .iwd, etc).
    plutonium/                       # Plutonium binaries + storage state.
    steam/<game>/                    # SteamCMD-managed install. SteamCMD owns
                                     # this and may replace any of it.
    gamedata/<game>/                 # Worlds, saves, logs. SteamCMD never
                                     # touches this — that is the whole point
                                     # of the split.
  .plutainer-version                 # "3" — layout marker (v3; v2 wrote "2").
/home/plutainer/.plutainer/          # Scripts, updaters, steamcmd, protocols,
                                     # seed-configs.
```

**User directories (v3), `adopt_user_dir` in `lib/fs.sh`.** What users write themselves (GSC scripts, BOIII Workshop maps, 7DTD mods) lives at `app/<name>`, and the engine path is a relative link to it, from the `COD_USER_DIRS`/`STEAM_USER_DIRS` table fields. Called on every start before staging, it is also the v2 → v3 migration: a real directory at the engine path is moved in by `mv` per entry (same device checked with `stat -c %d`, not by mountpoint), logged to `app/.plutainer-moves.log`, then replaced by the link. It is all or nothing: a bind mount at or inside the path (read from `/proc/self/mountinfo`, since a same-filesystem bind mount passes the device check), an unwritable folder, another filesystem, a link elsewhere or a name present on both sides leaves the path alone with a message, and a step that still fails puts back what moved (`_adopt_undo`). Each guard was measured. `ADOPT_DRY_RUN=1` previews; `migrate-v2-to-v3.sh [--dry-run]` wraps that for users. `mods/` (where `PLUTAINER_MOD=mods/<name>` points) is adopted for every title with mods; IW4x `*.info` playlists go to `configs/` instead, through `COD_EXTRA_CONFIGS` and `lift_and_link_extra_configs`, since they sit beside the cfgs. Left in `runtime/` by decision (server-written, or seeded and edited in place like nested configs): leaderboards, demos, 7DTD worlds, Nebula saves, T6 `gamesettings/`/`recipes/`, BOIII `master_servers.txt`, and mods a v2 user put in 7DTD's install `Mods/`, which also holds Steam's own. The marker becomes `3`, and `:v2-final` is built to accept it: a v2 image follows the links, so rolling back works (measured on t4mp, t6mp, iw4x, 7dtd, boiii). BOIII is the exception: v2's `link_dir_contents` replaces the `usermaps` link with a real directory of mount links, hiding maps that exist only in `app/usermaps` until v3 returns. That is also why adoption first deletes links into `PLUTAINER_SOURCE_DIR` (and dirs left empty): they are a rebuilt mirror, and without that a volume back from v2 would clash on every host map and never re-adopt.

Only paths measured to load through a link are listed, and only where no updater writes. **T4 reads user scripts from `storage/t4/raw/scripts/`, not `storage/t4/scripts/`** (a compile error planted in each showed only `raw/` loaded), and Plutonium's updater ships `raw/scripts/sp/`, so T4 adopts `raw/scripts/mp` alone. 7DTD loads `<UserDataFolder>/Mods` before the install's `Mods/`, which SteamCMD owns. BOIII's `usermaps` mirror goes into `app/usermaps` when the engine path is the link, since `link_dir_contents` would otherwise replace the link with a real directory.

**Config flow:** user edits `app/configs/<file>.cfg` → entrypoint places a relative symlink at the engine's expected path → game reads via symlink. RCON `writeconfig` writes through the symlink, modifying the real file in `configs/`.

## Game-Specific Behavior

For Plutonium, `BASE_GAME` is derived by stripping the last two chars from `PLUTAINER_GAME` (e.g., `t6zm` → `t6`). This drives:

- **Default ports**: iw4x, cod1, coduo, cod2, cod2x→28960, iw5→27016, t4/t5→28960, t6→4976, boiii→27017. SteamCMD games carry their port in the family table instead (7dtd→26900, hl2dm→27015, sandstorm→27102 with query port 27131), so `resolve_default_port` delegates rather than listing them.
- **Engine config dirs** (where the game reads `+exec`'d cfg files): t4 → `runtime/gamefiles/main/`, iw5 → `runtime/gamefiles/admin/`, iw4x → `runtime/gamefiles/userraw/`, boiii → `runtime/gamefiles/zone/`, cod1/cod2/cod2x → `runtime/gamefiles/main/`, coduo → `runtime/gamefiles/uo/`, others → `runtime/plutonium/storage/<base_game>/`.
- **Command args**: iw5 uses `+set sv_config` and `+start_map_rotate`; others use `+exec` and `+map_rotate`, except boiii, whose lobby script loads the first map. The map-rotate arg is opt-out family-wide via `PLUTAINER_MAP_ROTATE=false`.
- **Game-file symlinks** differ per base game (see the `cod_stage_*` hooks in `lib/cod.sh`).

## Compatibility surface

The `:v2` image is a **clean break** from `:latest`. The two share no env vars (other than the always-unique `PLUTO_SERVER_KEY`, `PLUTO_MAX_CLIENTS`, `IW4X_NET_LOG_IP`) and no volume layout. There is no env-var shim in `:v2` — setting a legacy `PLUTO_*`/`IW4X_*`/`ALTER_*` name makes the container refuse to start with the v2 name for each (`detect_legacy_env_vars`).

A v1 `app/` volume is refused on startup (`check_volume_version`) with explicit instructions to run `migrate-v1-to-v2.sh`.

## Restart behavior

Two distinct failure modes:

- **Configuration errors** (validation failures, missing env vars, missing config file, v1 volume, unknown game): `hold_indefinitely` → `exec sleep infinity`. Container stays `Up`; healthcheck eventually marks it unhealthy. No restart loop. User fixes and runs `docker restart <name>`.
- **Runtime crashes** (wine exits): `launch_game` wrapper catches the exit, sleeps 30s, then exits with the original return code. Docker's restart policy fires after that, giving ~1 restart per 30s instead of immediate churn.

**Stopping (v3): `STOPSIGNAL SIGTERM` with `catatonit` as PID 1.** v2 used SIGKILL and asked world-based games to add `stop_signal: SIGTERM` to compose; a compose file without it lost the world on every stop, silently.

SIGTERM alone would have broken the CoD stop: bash as PID 1 ignores an untrapped SIGTERM and defers a trapped one until its foreground child exits, so every stop would wait out the grace period. Under an init, bash is an ordinary process. Without a trap, SIGTERM kills it wherever it is (game, updater, SteamCMD download, hold, crash throttle), catatonit exits and the kernel ends the rest of the container. `launch_game_graceful` traps TERM and forwards it, so those games save. catatonit signals only its direct child, never the process group: Nebula must get SIGINT from its wrapper, not a SIGTERM straight to Wine. `tini` is not packaged for Arch; `catatonit` is (extra, 825 KB).

Measured, v3 against v2 (`docker stop`, no `stop_signal` in compose): t6zm held 208 vs 205 ms, mid-updater 318 vs 227 ms, running 313 vs 302 ms, in the crash throttle 265 vs 210 ms; 7DTD 2175 ms with 9 save files written, against 426 ms and none. Exit codes are 143 rather than 137.

The hang case needs no code: Docker sends SIGKILL itself once `stop_grace_period` expires.

Side effect: Sandstorm rewrites `Game.ini` from memory on every graceful exit, dropping ini comments, and every stop is now graceful.
