# RCON

Sending commands to a running server.

## Set a password first

**RCON is off until you set a password:**

```yaml
environment:
  PLUTAINER_RCON_PASSWORD: ${RCON_PASSWORD}
```

Run `docker compose up -d` to apply it. Plutainer writes it where the game wants it, and turns the console on if that is needed. Without the variable, or with an empty one, your config stays as it is, so you can also set the password there and restart.

Use a long, random one: on most games RCON is on the same port as the game, for everyone to try.

## rcon-cli

It is in the image, and finds the port and password by itself:

```sh
# one command
docker exec t6zm-1 rcon-cli status

# interactive
docker exec -i t6zm-1 rcon-cli
```

It works on every game but [Nebula](#nebula).

## Where each game has it

| Game | Protocol | Port | Password in the config |
| --- | --- | --- | --- |
| Plutonium, IW4x, BOIII, CoD4x, CoD2 | Quake3 RCON (UDP) | game port | `rcon_password` |
| CoD1, United Offensive | Quake3 RCON (UDP) | game port | **`rconPassword`** |
| CS2, L4D2, HL2:DM | Source RCON (TCP) | game port | `rcon_password` |
| 7 Days to Die | Telnet (TCP) | `TelnetPort`, 8081 | `TelnetPassword`, and `TelnetEnabled` |
| Insurgency: Sandstorm | Source RCON (TCP) | `ListenPort`, 27015 | `Password` and `bEnabled` under `[Rcon]` in `Game.ini` |

- **CoD1 and United Offensive** ignore a line with `rcon_password`, and say `No rconpassword set on the server`.
- **CoD4x** ignores passwords shorter than 8 characters, and says `No rconpassword set on server or password is shorter than 8 characters`.

## Password formats it understands

In the Call of Duty configs, all of these work:

```
set  rcon_password "your_password_here"
seta rcon_password 'also_works'
set  rcon_password unquoted_also_ok
rcon_password "without_set"
```

Lines that start with `//` do not count. If there are several, the last one does. A password in `PLUTAINER_EXTRA_ARGS` is not found.

## Who is allowed to send RCON

`rcon-cli` always works, as it runs inside the container. From outside, anyone with the password can send commands, except on **T5 and T6**, which only take them from whitelisted addresses. Plutainer whitelists the Docker gateway, for tools on the same host. For a tool on **another machine**, add its address:

```yaml
environment:
  PLUTAINER_RCON_WHITELIST: "10.0.0.20,10.0.0.21"
```

Only single addresses work. A range such as `172.16.0.0/12` gives `Error: Invalid address`. [More about the whitelist](iw4madmin.md#the-whitelist-rule-that-catches-everyone).

## Rate limiting

- **CoD1 and United Offensive** ignore commands that come less than a second apart. `rcon-cli` waits by itself; do the same in your own scripts.
- **T4, T5, T6 and IW5** have `rcon_rate_limit "500"` in their default configs, in milliseconds for each address. If commands of IW4MAdmin's game interface get lost, set it to `100`.

## Nebula

Nebula has no RCON. Set `PLUTAINER_NEBULA_REMOTE_PASSWORD`, join the game, and type in its chat `/server login <password>`. Then you can use `/server save`, `/server load`, `/server list` and `/server info`.
