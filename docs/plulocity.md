# Plulocity

[Plulocity](https://github.com/Ayymoss/Plulocity) is a proxy for Call of Duty servers. Players join one address and move between the servers behind it without reconnecting. Works with every Call of Duty game Plutainer runs.

Each server behind it needs Plulocity's **agent**, a library the game loads. The proxy hands it over each time the server starts, so newer agents come with an update of the proxy. This happens **only if you set `PLULOCITY_PROXY`**; without that, nothing of it goes near your server.

## Setting it up

```yaml
    environment:
      PLUTAINER_GAME: t6zm
      # ... as usual, and:
      PLULOCITY_PROXY: ${PLULOCITY_PROXY}     # the line your proxy shows, the same for all its servers
      PLULOCITY_AGENT_PORT: "28970"           # TCP, for the proxy only
      PLULOCITY_SERVER_NUMBER: "1"            # 0 to 15, different for each server of a network
```

**Where the line comes from:** the proxy makes it by itself. Its command `agents` shows it, and so does this, before anything else runs:

```sh
docker compose run --rm proxy /config/proxy.json agents
```

It says how to recognise your proxy and what to answer it, so the two talk encrypted and a server takes orders from nobody else. There is no certificate to make or renew. Keep it as secret as a password, and back up the proxy's `config` folder: without the key in there the line changes, and every server needs the new one.

**The network's server list entry is up to the proxy**, which has the key or token for it. So give the servers none: any text will do as `PLUTO_SERVER_KEY`, and leave `PLUTAINER_COD4X_AUTH_TOKEN` out. Only Black Ops multiplayer differs: there, one server has the key. See [Plulocity's quickstart](https://github.com/Ayymoss/Plulocity/blob/main/docs/quickstart.md#4-get-into-the-server-list).

**Do not publish the agent's port to the internet**, neither TCP nor UDP. Only the proxy needs to reach it. Neither does the game port need publishing: players come in through the proxy.

The proxy itself is a separate container. See [Plulocity's own documentation](https://github.com/Ayymoss/Plulocity/blob/main/docs/networks.md) for that, and for what each game needs.

**The first start waits for the proxy**, for as long as it takes. Later ones wait up to 15 seconds, and then use the agent from last time.

**With `PLULOCITY_PROXY` set, the server never runs without its agent**, as anyone could then join it past the proxy. The log says what is missing. If a setting is wrong, the container [holds](healthcheck.md) until you correct it. `PLULOCITY_AGENT_PORT` with an empty `PLULOCITY_PROXY` counts as wrong, too.

The startup log says what was installed:

```
[INFO] Plulocity agent: asking the proxy for it...
[INFO] Plulocity agent 1.0.0: runtime/plutonium/plugins/plulocity-agent.dll
[INFO]   sha256 43501cc5..., source https://github.com/Ayymoss/Plulocity
```

## The files

| Game | File, in `app/runtime/` |
| --- | --- |
| Plutonium (T4, T5, T6, IW5) | `plutonium/plugins/plulocity-agent.dll` |
| Black Ops III | `gamefiles/boiii/plugins/plulocity-agent.dll` |
| CoD4x | `gamefiles/plugins/plulocity-agent.so` |
| CoD1, United Offensive, CoD2, CoD2x | `gamefiles/plulocity-agent.so` |
| IW4x | `gamefiles/powrprof.dll` |

**`powrprof.dll` in an IW4x server is the agent.** IW4x has no plugins, so the agent takes the name of a Windows library that the game loads. Its file properties say what it is. Your own game files are mounted read-only and never touched.

The agents are open source and built by [Plulocity's pipeline](https://github.com/Ayymoss/Plulocity/blob/main/.github/workflows/agents.yml). The same source always gives the same file, so you can build one yourself and compare checksums.

## Common questions

**How do I remove it?** Remove `PLULOCITY_PROXY` and `PLULOCITY_AGENT_PORT`, and recreate the container. Plutainer deletes the file it installed.

**How do I update it?** Update the proxy. Once a server is empty, the proxy has it stop, and Plutainer starts the game again with the new agent, in the same container and whatever its `restart:` policy is. The game's version stays, except that Plutonium is updated as at any start. `"updateAgents": false` in the proxy's `network.json` turns that off: then restart the server yourself. It also does not happen with `init: true` or `pid:` in your compose file, as Plutainer cannot start over then, nor with an agent that you put there yourself.

**What if a new agent does not work?** If the game ends within two minutes after it was started with one, four times in a row (eight for World at War, which often fails to start by itself), or it hangs from the start for about five minutes, Plutainer goes back to the last one that ran for two minutes. The log says so. It stays with that until the proxy hands over yet another.

**Can I use another version?** Put your file in the place above. Plutainer leaves a file alone that it did not install, says so in the log, and does not wait for the proxy. Delete yours to go back. A file that is not a whole library is replaced.

**`has not loaded` in the log.** The game has answered for half a minute, but nothing listens on `PLULOCITY_AGENT_PORT`, so it has left the agent's file out. Mostly that is a file for another game that somebody put there. The game is ended, as anyone could join it past the proxy, and the container [holds](healthcheck.md) until you have deleted that file and restarted it. After a new agent from the proxy, the server goes back to the last one instead.

**`still waiting for the proxy` in the log.** The proxy is not running, cannot reach `PLULOCITY_AGENT_PORT`, or has not got this server in its `network.json`. If it is another proxy than the one in `PLULOCITY_PROXY`, or its key has changed, the log says so. If the server is for another game than the network, the proxy's log does.

**`Holding back a Plutonium update` in the log.** The update has a build of the game that the agent does not work with. Taking it would take the server out of your network, so Plutainer stays on the installed version. Update the proxy when there is a newer one, then restart the server. Only servers with `PLULOCITY_PROXY` do this, and not with an agent of your own.

**`unsupported game binary` in the log.** This agent does not know this build of the game, so it stops the server. Plutainer goes back to the last agent that worked, if there is another. Otherwise the container ends after 30 seconds, and with a `restart:` policy starts again and asks the proxy for a newer agent. So update the proxy. To run the server without one until then, remove `PLULOCITY_PROXY` and `PLULOCITY_AGENT_PORT`.

**`Could not install the Plulocity agent`.** The server does not start if there is none from before. The folder belongs to another user, often root after copying files in by hand. See [permissions](volumes-and-configs.md).
