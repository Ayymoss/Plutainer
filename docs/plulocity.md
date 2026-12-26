# Plulocity

[Plulocity](https://github.com/Ayymoss/Plulocity) is a proxy for Call of Duty servers. Players join one address and move between the servers behind it without reconnecting. Works with every Call of Duty game Plutainer runs.

Each server behind it needs Plulocity's **agent**, a library the game loads. Plutainer has it built in. It is installed **only if you set `PLULOCITY_SECRET`**; without that, nothing of it goes near your server.

## Setting it up

```yaml
    environment:
      PLUTAINER_GAME: t6zm
      # ... as usual, and:
      PLULOCITY_SECRET: ${PLULOCITY_SECRET}   # the same for the proxy and all its servers
      PLULOCITY_AGENT_PORT: "28970"           # TCP, for the proxy only
      PLULOCITY_SERVER_NUMBER: "1"            # 0 to 15, different for each server of a network
```

**The network's server list entry is up to the proxy**, which has the key or token for it. So give the servers none: any text will do as `PLUTO_SERVER_KEY`, and leave `PLUTAINER_COD4X_AUTH_TOKEN` out. Only Black Ops multiplayer differs: there, one server has the key. See [Plulocity's quickstart](https://github.com/Ayymoss/Plulocity/blob/main/docs/quickstart.md#4-get-into-the-server-list).

**Do not publish the agent's port to the internet**, neither TCP nor UDP. Only the proxy needs to reach it. Neither does the game port need publishing: players come in through the proxy.

The proxy itself is a separate container. See [Plulocity's own documentation](https://github.com/Ayymoss/Plulocity/blob/main/docs/networks.md) for that, and for what each game needs.

The startup log says what was installed:

```
[INFO] Plulocity agent 1.0.0: runtime/plutonium/plugins/plulocity-agent.dll
[INFO]   sha256 43501cc5..., source https://github.com/Ayymoss/Plulocity
```

## The files

| Game | File, in `app/runtime/` |
| --- | --- |
| Plutonium (T4, T5, T6, IW5) | `plutonium/plugins/plulocity-agent.dll` |
| Black Ops III | `gamefiles/boiii/plugins/plulocity-agent.dll` |
| CoD4x | `gamefiles/plugins/plulocity-agent.so` |
| IW4x | `gamefiles/powrprof.dll` |

**`powrprof.dll` in an IW4x server is the agent.** IW4x has no plugins, so the agent takes the name of a Windows library that the game loads. Its file properties say what it is. Your own game files are mounted read-only and never touched.

The agents are open source and built by [Plulocity's pipeline](https://github.com/Ayymoss/Plulocity/blob/main/.github/workflows/agents.yml). The same source always gives the same file, so you can build one yourself and compare checksums.

## Common questions

**How do I remove it?** Remove `PLULOCITY_SECRET` and recreate the container. Plutainer deletes the file it installed.

**Can I use another version?** Put your file in the place above. Plutainer leaves a file alone that it did not install, and says so in the log. Delete yours to go back.

**`Holding back a Plutonium update` in the log.** The update has a build of the game that this image's agent does not work with. Taking it would take the server out of your network, so Plutainer stays on the installed version. Pull a newer image when there is one. Only servers with `PLULOCITY_SECRET` do this, and not with an agent of your own.

**`unsupported game binary` in the log.** This agent does not know this build of the game. People can still join the server through the proxy, but cannot be moved to it or away. Pull a newer image.

**`Could not install the Plulocity agent`.** The folder belongs to another user, often root after copying files in by hand. See [permissions](volumes-and-configs.md).
