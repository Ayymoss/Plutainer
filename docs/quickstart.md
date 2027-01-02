# Quickstart

One running server, start to finish. This sets up Black Ops II zombies; [step 2](#2-write-the-compose-file) says what to change for another game.

## Before you start

You need:

1. **An x86_64 (amd64) Linux host with Docker and Docker Compose.** On arm64, see [Architecture support](games.md#architecture-support).
2. **The game's files**, from a copy you own. Nothing is needed for 7 Days to Die, CS2, L4D2, HL2:DM and Sandstorm, which install themselves. [What each game needs](games.md#what-goes-in-the-gamefiles-mount).
3. **A key**, for some games:
   - **T4, T5, T6 and IW5:** a Plutonium server key, free from <https://platform.plutonium.pw/serverkeys>. The server does not start without one.
   - **CoD4x, CS2 and Sandstorm:** a token, only to appear in the server browser. [Which one](games.md#at-a-glance).
   - **All others:** none.

## 1. Make the folders

Put the game files anywhere on the host, such as `/opt/game-files/T6ServerFiles`, so that `zone/` is directly inside. Then make a folder for your servers, with one inside it for this server:

```sh
mkdir -p ~/servers/t6zm-1
cd ~/servers
sudo chown 1000:1000 t6zm-1
```

The container runs as user `1000` and must be able to write there. If you leave this out, Docker creates the folder as root and the server does not start.

## 2. Write the compose file

Save this as `docker-compose.yml` in `~/servers`, and correct the path to your game files:

```yaml
services:
  t6zm-1:
    image: ghcr.io/ayymoss/plutainer:latest
    container_name: t6zm-1
    restart: unless-stopped
    ports:
      - "4976:4976/udp"
    volumes:
      - /opt/game-files/T6ServerFiles:/home/plutainer/gamefiles:ro
      - ./t6zm-1:/home/plutainer/app
    environment:
      PLUTAINER_GAME: t6zm
      PLUTAINER_CONFIG_FILE: dedicated_zm.cfg
      PLUTO_SERVER_KEY: ${T6ZM_KEY}
      PLUTAINER_RCON_PASSWORD: ${T6ZM_RCON}
```

Put the secrets in a file named `.env` next to it:

```
T6ZM_KEY=your-key-here
T6ZM_RCON=pick-a-long-random-password
```

The RCON password lets you and your admin tools send commands to the server. Without one, RCON is off.

**For another game**, copy its block from [`examples/per-game.yml`](../examples/per-game.yml) instead.

## 3. Start it

```sh
docker compose up -d
docker compose logs -f
```

The first start downloads about 500 MB for Plutonium. Other games download [between nothing and 67 GB](troubleshooting.md#first-start-is-taking-forever). Press Ctrl+C to leave the log; the server keeps running.

## 4. Check it

```sh
docker ps
docker exec t6zm-1 rcon-cli status
```

`healthy` means that the server answers and has a map loaded. It can say `starting` for the first minutes. The second command shows the map and the players.

Anything else? The reason is usually the first `[ERROR]` line in `docker logs t6zm-1`. Look it up in [Troubleshooting](troubleshooting.md).

Players from outside need the UDP port open in your firewall, and forwarded if you are behind a router.

## 5. Edit the config

```sh
nano t6zm-1/configs/dedicated_zm.cfg
docker restart t6zm-1
```

Your configs are in `configs/`, the live logs in `logs/`, and your own scripts and mods go in `scripts/` and `mods/`. Leave `runtime/` alone. [More about the folders](volumes-and-configs.md).

After a change to `docker-compose.yml` or `.env`, run `docker compose up -d` instead: `docker restart` does not read them again.

## Next steps

- **Run more servers:** [`examples/multi-server.yml`](../examples/multi-server.yml). Each needs its own port and app folder. They can share the game files.
- **Send commands:** [RCON](rcon.md)
- **Add an admin tool:** [IW4MAdmin](iw4madmin.md)
- **Restart a server that hangs:** [Healthcheck & restarts](healthcheck.md#auto-restarting-unhealthy-servers)
- **Change a setting:** [Configuration](configuration.md)
