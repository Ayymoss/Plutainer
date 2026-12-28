#!/usr/bin/env python3
"""Waits for Plulocity's proxy to hand over this server's agent: receive-agent.py PORT GAME FOLDER PATIENCE

The proxy keeps connecting to the agent's port. Until the game has started, this is there instead, so it takes no
setting or port of its own. It speaks what agents speak: TLS, where the proxy has the server's part though it is the one
who connects, and in it Protobuf messages, each after its length in four bytes. link.proto in Plulocity explains them.
PLULOCITY_PROXY is a line that the proxy shows: "fingerprint.secret", and another after a comma while its key is being
changed. The proxy is known by its certificate's fingerprint alone, and is only then told the secret.

FOLDER is replaced once all files are there. PATIENCE is in seconds, or 0 to wait for as long as it takes.
Exits with 0 if it has the agent, 1 if nobody came, and 2 if it cannot listen.
"""
import base64, collections, hashlib, os, re, shutil, socket, ssl, struct, sys, threading, time

MOST = 16 << 20
NAME = re.compile(r"[A-Za-z0-9][A-Za-z0-9._-]{0,63}")
HELLO, COMMAND, RESULT, ALIVE = 1, 4, 5, 6


def say(text, level="INFO"): print(f"[{level}] Plulocity agent: {text}", file=sys.stderr if level != "INFO" else sys.stdout, flush=True)


# ---- messages ----

def varint(n):
    out = b""
    while n > 127: out += bytes((n & 127 | 128,)); n >>= 7
    return out + bytes((n,))


def pack(*fields):
    """(number, value) with an int, text or bytes."""
    out = b""
    for number, value in fields:
        if isinstance(value, int): out += varint(number << 3) + varint(value); continue
        value = value.encode() if isinstance(value, str) else value; out += varint(number << 3 | 2) + varint(len(value)) + value
    return out


def unpack(data):
    """The last value for each number. Raises ValueError or IndexError if it is not a message."""
    at, out = 0, {}
    def number():
        nonlocal at
        value = 0
        for shift in range(0, 70, 7):
            b = data[at]; at += 1; value |= (b & 127) << shift
            if b < 128: return value
        raise ValueError
    while at < len(data):
        key = number()
        if key & 7 == 0: value = number()
        elif key & 7 == 2:
            size = number(); value = data[at:at + size]; at += size
            if len(value) != size: raise ValueError
        else: raise ValueError
        out[key >> 3] = value
    return out


def send(connection, data): connection.sendall(struct.pack("<I", len(data)) + data)


def read(connection):
    def exactly(size):
        data = bytearray()
        while len(data) < size:
            if not (part := connection.recv(min(65536, size - len(data)))): raise ConnectionError
            data += part
        return bytes(data)
    size, = struct.unpack("<I", exactly(4))
    if size > MOST: raise ValueError
    return unpack(exactly(size))


# ---- handing over ----

class Receiver:
    def __init__(self, keys, game, folder):
        self.keys, self.game, self.folder = keys, game, folder
        self.lock, self.finished, self.done = threading.Lock(), threading.Event(), False
        self.strangers, self.all, self.said = collections.deque(), set(), set()

    def once(self, text, level="WARN"):
        with self.lock:
            if text in self.said: return
            self.said.add(text)
        say(text, level)

    def listen(self, door, most=64):
        """Each has a thread, as a silent one would hold up everyone else, and only so many: the oldest makes room."""
        while not self.finished.is_set():
            try: connection, sender = door.accept()
            except OSError:
                if self.finished.is_set() or door.fileno() < 0: return
                time.sleep(.1); continue  # such as when there are too many connections
            with self.lock:
                self.all.add(connection); self.strangers.append(connection)
                old = self.strangers.popleft() if len(self.strangers) > most else None
            if old: self.hang_up(old)
            try: threading.Thread(target=self.serve, args=(connection, sender[0]), daemon=True).start()
            except RuntimeError:  # too many threads
                with self.lock:
                    if connection in self.strangers: self.strangers.remove(connection)
                self.hang_up(connection)

    def hang_up(self, connection):
        """Without leaving the port taken for a minute, as the game needs it next."""
        try:
            connection.setsockopt(socket.SOL_SOCKET, socket.SO_LINGER, struct.pack("ii", 1, 0)); connection.shutdown(socket.SHUT_RDWR)
        except OSError: pass
        connection.close()
        with self.lock: self.all.discard(connection)

    def serve(self, plain, sender):
        connection = plain
        try:
            context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT); context.check_hostname = False; context.verify_mode = ssl.CERT_NONE
            plain.settimeout(5)
            with self.lock:  # the new object has the connection from here on, so it is the one to hang up
                if plain not in self.strangers: return
                self.all.discard(plain); self.strangers.remove(plain)
                connection = context.wrap_socket(plain, do_handshake_on_connect=False); self.all.add(connection); self.strangers.append(connection)
            try: connection.do_handshake()
            finally:
                with self.lock:
                    if connection in self.strangers: self.strangers.remove(connection)
            shown = base64.urlsafe_b64encode(hashlib.sha256(connection.getpeercert(binary_form=True)).digest()).decode().rstrip("=")
            if shown not in self.keys:
                return self.once(f"{sender} wants to be the proxy of this server, but is not the one in PLULOCITY_PROXY. If it is yours, its key has changed: put the line in there that the proxy's command \"agents\" shows")
            send(connection, pack((1, HELLO), (7, pack((1, 1), (2, self.keys[shown]), (3, "Plutainer"), (4, self.game), (10, 1))))); read(connection); connection.settimeout(20); self.take(connection)
        except (OSError, ValueError, IndexError):
            pass  # the proxy tries again
        finally:
            self.hang_up(connection)
            if self.done: self.finished.set()  # also if the proxy went away before it was told

    def take(self, connection):
        files = {}
        while not self.finished.is_set():
            message = read(connection)
            if message.get(1) != COMMAND: continue
            ask = unpack(message.get(7, b"")); argument = ask.get(1, b"").decode(); refused = ""
            match message.get(6, b"").decode():
                case "agent.file" if NAME.fullmatch(argument) and len(files) < 8: files[argument] = ask.get(2, b"")
                case "agent.done" if files:
                    with self.lock:
                        if self.done or self.finished.is_set(): return
                        try: self.keep(files, argument)
                        except OSError as e: say(f"could not keep it: {e}", "WARN"); return self.finished.set()
                        self.done = True
                case _: refused = "not something that a server without its agent can do"
            send(connection, pack((1, RESULT), (5, message.get(5, 0)), (7, pack((1, bool(refused) + 0), (2, refused)))))
            if self.done:
                connection.settimeout(.5)
                try: connection.recv(1)  # until the proxy has read that
                except OSError: pass
                return self.finished.set()

    def keep(self, files, version):
        new = self.folder + ".new"; shutil.rmtree(new, ignore_errors=True); os.makedirs(new)
        for name, body in {**files, "VERSION": version.encode() + b"\n", "GAME": self.game.encode() + b"\n"}.items():
            with open(os.path.join(new, name), "wb") as f: f.write(body)
        shutil.rmtree(self.folder, ignore_errors=True); os.replace(new, self.folder)


def main():
    port, game, folder, patience = int(sys.argv[1]), sys.argv[2], sys.argv[3], float(sys.argv[4])
    keys = dict(key.split(".", 1) for key in re.split(r"[\s,]+", os.environ.get("PLULOCITY_PROXY", "")) if "." in key)
    if not keys: say("PLULOCITY_PROXY is cut short. Put the line in there that the proxy's command \"agents\" shows", "WARN"); return 2
    try: door = socket.create_server(("0.0.0.0", port), backlog=64)
    except OSError as e: say(f"cannot listen on port {port}: {e}", "WARN"); return 2
    receiver = Receiver(keys, game, folder); threading.Thread(target=receiver.listen, args=(door,), daemon=True).start(); began = time.monotonic()
    while not receiver.finished.wait(min(60, patience or 60)):
        if patience and time.monotonic() - began >= patience: break
        if not patience or patience > 60: say("still waiting for the proxy. If it is running, its log may say why it does not hand it over")
    try: door.shutdown(socket.SHUT_RDWR)
    except OSError: pass
    door.close()
    with receiver.lock: receiver.finished.set(); left = list(receiver.all)  # not in the middle of replacing the files
    for connection in left: receiver.hang_up(connection)
    return 0 if receiver.done else 1


if __name__ == "__main__": sys.exit(main())
