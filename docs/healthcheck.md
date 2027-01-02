# Healthcheck & restarts

## What "healthy" means

The server answers a status query and **names a loaded map**. So a process that runs without a map is not healthy. Nebula has no such query, so for it a server that listens on its port is enough.

The check needs no RCON password. To run it yourself and see the reason:

```sh
docker exec <container> ./healthcheck.sh
```

```
[OK] Health check passed: t6zm is responsive on port 4976 (map: zm_buried (via getstatus)).
```

It runs once a minute, and three failures in a row make the container `unhealthy`. In the first five minutes failures do not count, and `docker ps` shows `starting`. A download that takes longer, such as that of CS2 (67 GB), shows as `unhealthy` until it is done.

`PLUTAINER_HEALTHCHECK=false` turns the check off.

## Restart behaviour

**If a setting is wrong**, such as a missing key or config, the container prints the reason and holds: it stays `Up` and does not restart, so that you can read it. It turns `unhealthy`, and `docker inspect --format '{{json .State.Health}}' <container>` shows the reason too. Fix it, then:

- if you changed the compose file or `.env`: `docker compose up -d`;
- if you changed files in the volume: `docker restart <container>`.

**If the game ends**, Plutainer waits 30 seconds and ends the container, and your `restart:` policy starts it again.

**If Black Ops (`t5mp`, `t5sp`) hangs when it quits**, which it often does, Plutainer notices within about half a minute and ends it. The log says `The game was quitting, but hangs`.

**When you stop it** with `docker stop`:

- Call of Duty servers stop at once. They have nothing to save.
- SteamCMD games and Nebula save first. Docker ends them after 10 seconds if they are not done. For a large world, set `stop_grace_period: 90s`.

## Auto-restarting unhealthy servers

Docker restarts a container that ends, but not one that is `unhealthy`. Add [Autoheal](https://github.com/willfarrell/docker-autoheal) for that:

```yaml
  autoheal:
    image: willfarrell/autoheal
    restart: unless-stopped
    environment:
      - AUTOHEAL_CONTAINER_LABEL=autoheal
    volumes:
      - /var/run/docker.sock:/var/run/docker.sock
```

and label the servers that it should watch:

```yaml
    labels:
      - autoheal=true
```

- **Add it after the first start.** It would interrupt a long download again and again.
- **It also restarts a container that holds** because of a wrong setting, which fixes nothing. If a server keeps restarting, read its log first.
- **It has access to Docker**, and so to the whole host.
