#!/usr/bin/env python3
"""Waits for Plulocity's proxy to hand over this server's agent: receive-agent.py PORT GAME FOLDER PATIENCE

The proxy keeps asking for a server's agent at the agent's port. Until the game has started, this answers there
instead, so it takes no setting or port of its own. A request is "<secret> <command> <argument> <length>\\n" and as many
bytes. Only these are answered, and anything else is hung up on, which to the proxy is a server that is down:

  agent - 0            which game this server needs it for
  file NAME LENGTH     one of its files
  done VERSION 0       that was all

FOLDER is replaced once all of it is there. PATIENCE is in seconds, or 0 to wait for as long as it takes.
Exits with 0 if it has the agent, 1 if nobody came, and 2 if it cannot listen.
"""
import hmac, os, re, shutil, socket, struct, sys, time

MOST = 16 << 20
NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,63}")


def say(text, level="INFO"): print(f"[{level}] Plulocity agent: {text}", file=sys.stderr if level != "INFO" else sys.stdout, flush=True)


def read(connection, end):
    """The request, or None if it is none. The secret is compared before anything else is taken in."""
    def more(size):
        connection.settimeout(max(.01, end - time.monotonic()))
        if not (data := connection.recv(size)): raise ConnectionError
        return data
    head = b""
    while not head.endswith(b"\n"):
        if len(head) > 512: return None
        head += more(1)
    words = head.decode("latin-1").split()
    if len(words) != 4 or not words[3].isdigit() or int(words[3]) > MOST: return None
    if not hmac.compare_digest(words[0].encode("latin-1"), os.environ["PLULOCITY_SECRET"].encode()): return "secret", "", b""
    body = bytearray()
    while len(body) < int(words[3]): body += more(min(65536, int(words[3]) - len(body)))
    return words[1], words[2], bytes(body)


def finish(connection):
    """Without leaving the port taken for a minute, as the game needs it next."""
    try:
        connection.shutdown(socket.SHUT_WR); connection.settimeout(.5); connection.recv(1)
    except OSError: pass
    connection.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0)); connection.close()


def receive(door, game, folder, patience):
    began = time.monotonic(); told = began; asked = None; wrong = False; files = {}
    new = folder + ".new"
    while True:
        now = time.monotonic()
        if patience and now - began > patience: return False
        if now - told >= 60: told = now; say("still waiting for the proxy. If it is running, its log may say why it does not hand it over")
        # Older ones only ask what they ask of a running server.
        if asked and now - asked > 15: asked = float("inf"); say("the proxy is there, but does not hand out agents. Update it: this image needs a newer one", "WARN")
        door.settimeout(1)
        try: connection, sender = door.accept()
        except TimeoutError: continue
        answer = None; done = False
        try:
            match read(connection, time.monotonic() + 20):
                case "secret", _, _:
                    if not wrong: wrong = True; say(f"{sender[0]} asked with another PLULOCITY_SECRET than this server's", "WARN")
                case "agent", _, _: files = {}; asked = float("inf"); answer = game
                case "file", name, body if NAME.fullmatch(name) and len(files) < 8: files[name] = body; answer = ""
                case "done", version, _ if files:
                    shutil.rmtree(new, ignore_errors=True); os.makedirs(new)
                    for name, body in {**files, "VERSION": version.encode() + b"\n", "GAME": game.encode() + b"\n"}.items():
                        with open(os.path.join(new, name), "wb") as f: f.write(body)
                    shutil.rmtree(folder, ignore_errors=True); os.replace(new, folder); answer = ""; done = True
                case None: pass
                case _: asked = asked or now
            if answer is not None: connection.sendall(f"ok 0 {answer}\n".encode())
        except OSError as e:
            # A broken connection is the proxy's to repeat. Not being able to write is not.
            if e.filename: say(f"could not keep it: {e}", "WARN"); finish(connection); return False
        finish(connection)
        if done: return True


def main():
    port, game, folder, patience = int(sys.argv[1]), sys.argv[2], sys.argv[3], float(sys.argv[4])
    try: door = socket.create_server(("0.0.0.0", port), backlog=64)
    except OSError as e: say(f"cannot listen on port {port}: {e}", "WARN"); return 2
    with door: return 0 if receive(door, game, folder, patience) else 1


if __name__ == "__main__": sys.exit(main())
