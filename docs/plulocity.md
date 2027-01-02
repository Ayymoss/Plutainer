# Plulocity

[Plulocity](https://github.com/Ayymoss/Plulocity) is a proxy for Call of Duty servers. Players join one address and move between the servers behind it without reconnecting. It works with every Call of Duty game that Plutainer runs.

**Starting from nothing?** [Plulocity's quickstart](https://github.com/Ayymoss/Plulocity/blob/main/docs/quickstart.md) sets up two Plutainer servers, the proxy and IW4MAdmin with one command. This page is about servers that you have already.

## Setting it up

1. Set up the proxy, with your servers in its `network.json`: see [Setting up networks](https://github.com/Ayymoss/Plulocity/blob/main/docs/networks.md).

2. Have it show the line for its servers. It is the same for all of them, and as secret as a password:

   ```sh
   docker compose run --rm proxy agents
   ```

3. Give each server that line, such as from `.env`, and recreate it:

   ```yaml
       environment:
         PLUTAINER_GAME: t6zm
         # ... as usual, and:
         PLUTAINER_EXTRA_ARGS: "-lan"            # Plutonium's games. The proxy checks who players are
         PLUTO_SERVER_KEY: not-listed            # any text, as the proxy has the key
         PLULOCITY_PROXY: ${PLULOCITY_PROXY}
         PLULOCITY_AGENT_PORT: "28970"           # TCP, for the proxy only
   ```

4. Remove the server's `ports:`. Players come in through the proxy, and **nobody else may reach the game's port or the agent's**.

What other games need instead of `-lan`, and Black Ops multiplayer, where one server keeps its key, is in [Plulocity's list](https://github.com/Ayymoss/Plulocity/blob/main/docs/quickstart.md#another-game).

## What happens then

The proxy hands each server Plulocity's **agent**, a library that the game loads. The log says which:

```
[INFO] Plulocity agent: asking the proxy for it...
[INFO] Plulocity agent 1.0.0: runtime/plutonium/plugins/plulocity-agent.dll
```

- **The first start waits for the proxy**, for as long as it takes. Later ones wait up to 15 seconds, and then use the agent from last time.
- **The server never runs without its agent**, as anyone could then join it past the proxy. If a setting is wrong, the container [holds](healthcheck.md) until you correct it, and the log says what it is.
- **Without `PLULOCITY_PROXY`**, nothing of this goes near your server.

## The files

| Game | File, in `app/runtime/` |
| --- | --- |
| Plutonium (T4, T5, T6, IW5) | `plutonium/plugins/plulocity-agent.dll` |
| Black Ops III | `gamefiles/boiii/plugins/plulocity-agent.dll` |
| CoD4x | `gamefiles/plugins/plulocity-agent.so` |
| CoD1, United Offensive, CoD2, CoD2x | `gamefiles/plulocity-agent.so` |
| IW4x | `gamefiles/powrprof.dll` |

**`powrprof.dll` in an IW4x server is the agent.** IW4x has no plugins, so the agent takes the name of a Windows library that the game loads. Its file properties say what it is. Your own game files are mounted read-only and never touched.

The agents are open source and built by [Plulocity's pipeline](https://github.com/Ayymoss/Plulocity/blob/main/.github/workflows/agents.yml).

## Common questions

**How do I remove it?** Remove `PLULOCITY_PROXY` and `PLULOCITY_AGENT_PORT`, and recreate the container. Plutainer deletes the file it installed.

**How do I update it?** Update the proxy. Once a server is empty, it restarts its game with the new agent, in the same container. To restart servers yourself instead, set `"updateAgents": false` in the proxy's `network.json`. With `init: true` or `pid:` in your compose file you always have to.

**What if a new agent does not work?** If the game keeps ending within two minutes, or hangs from the start, Plutainer goes back to the last agent that worked, and the log says so.

**Can I use another version?** Put your file in the place above. Plutainer leaves a file alone that it did not install, and does not wait for the proxy. Delete yours to go back.

**`has not loaded` in the log.** The game runs, but has left the agent's file out. Mostly that is a file for another game that somebody put there. Delete it and restart the container.

**`still waiting for the proxy` in the log.** The proxy is not running, cannot reach `PLULOCITY_AGENT_PORT`, or does not have this server in its `network.json`. If `PLULOCITY_PROXY` is another proxy's line, the log says so.

**`Holding back a Plutonium update` in the log.** The agent does not work with the new build yet, so the server stays on the old one. Update the proxy when there is a newer one.

**`unsupported game binary` in the log.** This agent does not know this build of the game, so it stops the server. Update the proxy. To run the server without one until then, remove `PLULOCITY_PROXY` and `PLULOCITY_AGENT_PORT`.

**`Could not install the Plulocity agent`.** The folder belongs to another user, often root after copying files in by hand. See [permissions](volumes-and-configs.md#permissions).
