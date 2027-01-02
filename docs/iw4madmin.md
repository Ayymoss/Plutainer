# IW4MAdmin

Running [IW4MAdmin](https://github.com/RaidMax/IW4M-Admin) with Plutainer servers.

> **Are your servers behind [Plulocity](plulocity.md)?** Then IW4MAdmin needs none of this setup: no RCON passwords, no logs and no server entries. It gets everything from the proxy, from IW4MAdmin 2027.1.2.1 on. Follow [Plulocity's guide](https://github.com/Ayymoss/Plulocity/blob/main/docs/iw4madmin.md). Of this page, only [the game scripts](#its-game-scripts) are still of use.

## What IW4MAdmin needs from each server

1. **An RCON password:** set `PLUTAINER_RCON_PASSWORD`. At least 8 characters for CoD4x.
2. **The game log:** mount the server's `logs/` folder into IW4MAdmin's container.
3. **The server's port**, reachable from IW4MAdmin.

## Compose

[`examples/with-iw4madmin.yml`](../examples/with-iw4madmin.yml) has a complete setup to copy. This is IW4MAdmin's part of it, beside a server `t6zm-1`:

```yaml
  iw4madmin:
    image: ghcr.io/raidmax/iw4madmin:latest
    container_name: iw4madmin
    restart: unless-stopped
    ports: ["1624:1624"]
    environment:
      - PUID=1000
      - PGID=1000
      - TZ=Europe/London
    volumes:
      - ./IW4MAdmin/Configuration:/app/Configuration
      - ./IW4MAdmin/Plugins:/app/Plugins
      - ./IW4MAdmin/Localization:/app/Localization
      - ./IW4MAdmin/Database:/app/Database
      - ./IW4MAdmin/Log:/app/Log
      - ./t6zm-1/logs:/gamelogs/t6zm-1/logs:ro
    depends_on:
      t6zm-1:
        condition: service_healthy
    networks: [iw4m-net]
```

**Keep `depends_on`.** IW4MAdmin ends if a server does not answer when it starts, and a server's first start can take minutes.

**Create `IW4MAdminSettings.json` first** (below). IW4MAdmin does not start in a container without it.

## Server entries

In `IW4MAdmin/Configuration/IW4MAdminSettings.json`, with your **host's IP** and the published port:

```json
{
  "Servers": [
    {
      "IPAddress": "10.0.0.5",
      "Port": 4976,
      "Password": "your-rcon-password",
      "ManualLogPath": "/gamelogs/t6zm-1/logs/games_zm.log",
      "RConParserVersion": "Plutonium T6 Parser (2024)",
      "EventParserVersion": "Plutonium T6 Parser (2024)"
    }
  ]
}
```

`ManualLogPath` is the path inside IW4MAdmin's container.

### Parsers and log names

Use the parser's name for both `RConParserVersion` and `EventParserVersion`. The log names are those of the default configs (`g_log`).

| Game | Parser | Log file |
| --- | --- | --- |
| `t4mp` | `Plutonium T4 MP Parser` | `games_mp.log` |
| `t4sp` | `Plutonium T4 CO-OP/Zombies Parser` | `games_zm.log`, co-op `games_coop.log` |
| `t5mp` | `Plutonium T5 Parser (2025)` | `games_mp.log` |
| `t5sp` | `Plutonium T5 Parser (2025)` | `games_sp.log` |
| `t6mp` | `Plutonium T6 Parser (2024)` | `games_mp.log` |
| `t6zm` | `Plutonium T6 Parser (2024)` | `games_zm.log` |
| `iw5mp` | `Plutonium IW5 Parser` | `games_mp.log` |
| `iw4x` | `IW4x Parser` | `games_mp.log` |
| `boiii` | `BOIII Parser` | `games_mp.log`, zombies `games_zm.log` |
| `cod4x` | `CoD4x Parser` | `games_mp.log` |
| `cod1` | `Call of Duty Parser` | `games_mp.log` |
| `coduo` | `Call of Duty: United Offensive Parser` | `games_mp.log` |
| `cod2`, `cod2x` | `Call of Duty 2 Parser` | `games_mp.log` |

Those for `cod1`, `coduo` and `cod2` are in IW4MAdmin 2027.1.2.1 and later. So is `EzzBOIII Parser`, another one for `boiii`, which shows players why they were kicked and can mute them.

### 7 Days to Die Telnet endpoint

IW4MAdmin itself has no parser for 7 Days to Die. If you have a plugin that adds one, give it a private address of the host and the [Telnet port](games.md#7-days-to-die-7dtd) 8081, not the game port. The log is `server-output.log`.

## Its game scripts

IW4MAdmin has scripts for the Call of Duty games: for commands such as `!god` and `!noclip`, and for zombie statistics. Plutainer can install them and keep them up to date:

```yaml
environment:
  PLUTAINER_IW4MADMIN_SCRIPTS: "true"
```

| Value | Which ones, at every start |
| --- | --- |
| `true` | Those of the release that GitHub marks as [latest](https://github.com/RaidMax/IW4M-Admin/releases/latest). That is never one marked as a pre-release |
| A tag, branch or commit | Those of that version. Write a tag exactly as GitHub shows it, such as `2027.1.2.1-prerelease`. With a branch such as `develop` they can change at every start |
| Unset | None. Those that Plutainer installed are removed |

Take the version that your IW4MAdmin is. Those from before 2027.1.2.1 do not work with this: Plutainer leaves everything as it is, and says so in the log.

- **Scripts you installed yourself** are moved to `app/replaced-scripts/`, as a server with two copies does not start. So are changed ones. To keep your own changes, leave this off.
- **Other scripts of yours** are left alone.
- **Without internet**, the ones from the last start stay.
- **CoD1, United Offensive and CoD2x** only start scripts from a mod. Without a `PLUTAINER_MOD`, Plutainer makes one, `mods/iw4madmin`. Players download nothing for it, but server browsers show the server as modded.
- **If you have your own `_callbacksetup` script** on CoD4x, CoD1, United Offensive or CoD2, nothing is installed, as that file also has to start these. Add the lines with `thread` from [IW4MAdmin's](https://github.com/RaidMax/IW4M-Admin/tree/develop/GameFiles/GameInterface) to yours, and install the scripts by hand.

## The symlink trap: no events at all

**IW4MAdmin shows the server online, but never sees chat, joins or `!commands`.** It logs no error either. Then `ManualLogPath` is probably a symlink: IW4MAdmin takes the length of the link for the size of the log, which never grows, so it never reads it.

Since v3, `logs/` has hardlinks, so this only happens if:

- **you run v2** (`:v2-final`) and mount the `logs/` folder. Mount the log file instead:

  ```yaml
  - ./t6zm-1/logs/games_zm.log:/gamelogs/t6zm-1/logs/games_zm.log:ro
  ```

- **the server's log says** `symlink (no hardlink possible: the log is on another mount)`. Remove your extra mount inside `runtime/`, or mount the file as above.

## The whitelist rule that catches everyone

**T5 and T6 fail while your other games work:**

```
Not monitoring server due to uncorrectable errors [10.0.0.5:4976]
NetworkException: Reached maximum retry attempts to send RCon data to server
```

T5 and T6 only answer `getinfo`, with which IW4MAdmin starts, to addresses on their RCON whitelist. That is so even with an empty whitelist, and when RCON itself works.

**On the same host there is nothing to do.** Plutainer whitelists the server container's Docker gateway at every start, which is where a request from another Docker network comes from.

**If IW4MAdmin is on another machine,** add its address. Ranges such as `172.16.0.0/12` do not work:

```yaml
environment:
  PLUTAINER_RCON_WHITELIST: "10.0.0.20"
```

**Keep IW4MAdmin on another Docker network than the servers,** as in the example. That is what this is tested with.

`PLUTAINER_RCON_WHITELIST_GATEWAY=false` leaves out the gateway. As soon as there is an entry, T5 and T6 also take RCON commands only from those addresses and from inside the container.
