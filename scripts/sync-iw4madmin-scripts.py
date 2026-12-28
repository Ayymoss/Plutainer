#!/usr/bin/env python3
"""Installs IW4MAdmin's game scripts, its game interface and zombie statistics:

    sync-iw4madmin-scripts.py GAME WANTED GAME_DIR PLUTONIUM_DIR STATE_DIR ASIDE_DIR [MOD]

WANTED is empty to take away what this installed earlier, "true" for those of IW4MAdmin's latest release, or a branch,
tag or commit of its repository. Which files and where they go is in that version's GameFiles/install.json, so a change
of the scripts never needs a change here.

Two copies of a script stop a server from starting, and people may have older ones, or have them in another folder that
the game also loads. So every place the game loads from is searched. A copy that this did not install goes to ASIDE_DIR,
out of the game's reach, and is never deleted. If one cannot be moved, nothing is installed.

Always exits with 0: without the scripts, the server still runs.
"""
import concurrent.futures, datetime, hashlib, json, os, re, sys, urllib.error, urllib.request

REPOSITORY = "RaidMax/IW4M-Admin"
SOURCES = f"https://raw.githubusercontent.com/{REPOSITORY}"
LARGEST = 4 << 20
SCRIPT_PLACE = re.compile(r"[\w./-]+")
SCRIPT = re.compile(r"[\w{}./-]+\.(gsc|gsx|gsh)")


class Stop(Exception):
    """Why nothing is changed, for the log"""


def say(text, kind="INFO"):
    print(f"[{kind}] IW4MAdmin scripts: {text}", file=sys.stderr if kind == "WARN" else sys.stdout, flush=True)


def fetch(url):
    request = urllib.request.Request(url, headers={"User-Agent": "Plutainer/3"})
    with urllib.request.urlopen(request, timeout=20) as response:
        data = response.read(LARGEST + 1)
        if len(data) > LARGEST:
            raise Stop(f"{url} is too large")
        return response.geturl(), data


def digest(data):
    return hashlib.sha256(data).hexdigest()


def digest_of(path):
    try:
        with open(path, "rb") as file:
            return digest(file.read())
    except OSError:
        return None


class Installer:
    def __init__(self, game, game_dir, plutonium_dir, state_dir, aside_dir, mod):
        self.game, self.game_dir, self.plutonium_dir, self.aside_dir, self.mod = game, game_dir, plutonium_dir, aside_dir, mod
        self.record = os.path.join(state_dir, "iw4madmin-scripts.json")
        self.aside = None
        self.moved = []
        try:
            with open(self.record, encoding="utf-8") as file:
                self.ours = json.load(file)
        except (OSError, ValueError):
            self.ours = {}  # place: checksum of what was installed there
        # what the server has to be started with, for cod_launch_activision: name, value and the game's own value on each line
        self.settings = os.path.join(state_dir, "iw4madmin-scripts.set")

    def place(self, name):
        """Where a place of the list is on this server"""
        if name.startswith("/") or ".." in name.split("/"):
            raise Stop(f"the list has a place outside of the server: {name}")
        return os.path.join(self.plutonium_dir if name.startswith("storage/") else self.game_dir, *name.split("/"))

    def is_ours(self, name):
        return name in self.ours and digest_of(self.place(name)) == self.ours[name]

    def save(self):
        os.makedirs(os.path.dirname(self.record), exist_ok=True)
        with open(self.record, "w", encoding="utf-8") as file:
            json.dump(self.ours, file, indent=2)

    def save_settings(self, settings):
        """By name, the value for the scripts and the game's own"""
        for name, values in settings.items():
            if not re.fullmatch(r"\w+", name) or len(values) != 2 or not all(SCRIPT_PLACE.fullmatch(value) and ".." not in value for value in values):
                raise Stop(f"the list has a setting that is not one: {name}")
        lines = {name: f"{name} {value} {own}\n" for name, (value, own) in settings.items()}
        # The game saves them, and does not start if what they name is gone. So one that was ever set gets the game's own
        try:
            with open(self.settings, encoding="utf-8") as file:
                for name, _, own in map(str.split, file):
                    lines.setdefault(name, f"{name} {own} {own}\n")
        except (OSError, ValueError):
            pass
        if lines:
            with open(self.settings, "w", encoding="utf-8") as file:
                file.writelines(lines.values())

    def remove(self, names, why):
        for name in list(names):
            if self.is_ours(name):
                os.remove(self.place(name))
                say(f"removed {name}{why}")
            self.ours.pop(name, None)

    # ---- getting them ----

    def version(self, wanted):
        if wanted.lower() not in ("1", "true", "yes", "on", "latest"):
            if not re.fullmatch(r"[\w./-]{1,100}", wanted) or ".." in wanted:
                raise Stop(f"\"{wanted}\" is not a branch, tag or commit")
            return wanted
        url, _ = fetch(f"https://github.com/{REPOSITORY}/releases/latest")
        return url.rstrip("/").rsplit("/", 1)[-1]

    def download(self, version, behind_plulocity):
        try:
            listed = json.loads(fetch(f"{SOURCES}/{version}/GameFiles/install.json")[1])
        except urllib.error.HTTPError as error:
            if error.code == 404:
                raise Stop(f"there is no IW4MAdmin {version}, or it is from before this could install them") from error
            raise
        own = listed["games"].get(self.game)
        if own is None:
            raise Stop(f"there are none for {self.game}")

        if "unmodded" in own and not self.mod:
            own = own["unmodded"]

        def places(game, *kinds):
            mod = self.mod or game.get("mod") or "{mod}"  # for other games it stays unknown
            return {place.replace("{mod}", mod): source for kind in kinds for place, source in game.get(kind, {}).items()}

        files = places(own, "files", *(["plulocity"] if behind_plulocity else []))
        for name in [*files, *files.values()]:
            if not SCRIPT.fullmatch(name) or ".." in name:
                raise Stop(f"the list has something that is not a script: {name}")
        sources = sorted(set(files.values()))
        with concurrent.futures.ThreadPoolExecutor(8) as pool:
            contents = dict(zip(sources, pool.map(lambda source: fetch(f"{SOURCES}/{version}/GameFiles/{source}")[1], sources)))

        kinds_of = [game for whole in listed["games"].values() for game in (whole, whole.get("unmodded", {}))]
        everywhere = [places(game, "files", "plulocity") for game in kinds_of]
        yields = {place.replace("{mod}", self.mod or own.get("mod", "")) for place in own.get("yields", [])}
        # by any name they have or had, but not that of a file which belongs to the game itself
        known = {os.path.basename(place).lower() for places_ in everywhere for place in places_} | {name.lower() for name in listed.get("former", [])}
        known -= {os.path.basename(place).lower() for place in yields}
        return {place: contents[source] for place, source in files.items()}, {p for places_ in everywhere for p in places_}, known, own.get("look", []), yields, own.get("set", {})

    # ---- what is there already ----

    def copies(self, look, known):
        """Every file by one of these names where the game may load it from, through links as the game does"""
        seen = set()
        for root in look:
            for folder, folders, names in os.walk(self.place(root), followlinks=True):
                real = os.path.realpath(folder)
                if real in seen:
                    folders.clear()
                    continue
                seen.add(real)
                for name in names:
                    # Black Ops III's compiled ones, installed under the name they are downloaded with
                    if name.lower().replace(".compiled.", ".") in known:
                        yield os.path.join(folder, name)

    def put_aside(self, path):
        shown = os.path.relpath(path, self.plutonium_dir if path.startswith(self.plutonium_dir + os.sep) else self.game_dir)
        if os.path.islink(path):
            target = os.readlink(path)
            try:
                os.unlink(path)
            except OSError as error:
                raise Stop(f"{shown} would be loaded as well and cannot be taken away ({error.strerror})") from error
            self.moved.append((None, path, target))
            say(f"{shown} is left out: it is a copy from your game files, and two of them would stop the server", "WARN")
            return
        self.aside = self.aside or os.path.join(self.aside_dir, datetime.datetime.now().strftime("%Y-%m-%d_%H%M%S"))
        to = os.path.join(self.aside, shown)
        try:
            os.makedirs(os.path.dirname(to), exist_ok=True)
            os.replace(path, to)
        except OSError as error:
            raise Stop(f"{shown} would be loaded as well and cannot be moved ({error.strerror}). Take it away by hand") from error
        self.moved.append((to, path, None))

    def put_back(self):
        for to, path, target in reversed(self.moved):
            try:
                os.symlink(target, path) if to is None else os.replace(to, path)
            except OSError as error:
                say(f"could not put {path} back from {to or target} ({error.strerror})", "WARN")

    # ---- all together ----

    def install(self, wanted, behind_plulocity):
        version = self.version(wanted)
        files, everywhere, known, look, yields, settings = self.download(version, behind_plulocity)

        for name in yields & files.keys():
            path = self.place(name)
            if os.path.lexists(path) and not self.is_ours(name) and digest_of(path) != digest(files[name]):
                raise Stop(f"you have a {name} of your own, which they need to be started from. See docs/iw4madmin.md for the lines to add, and how to install them by hand")

        ours = {os.path.realpath(self.place(name)): name for name in self.ours}
        wanted_at = {os.path.realpath(self.place(name)): name for name in files}
        elsewhere = {os.path.realpath(self.place(name)) for name in everywhere if "{mod}" not in name}
        try:
            for path in list(self.copies(look, known)):
                real = os.path.realpath(path)
                name = wanted_at.get(real) or ours.get(real)
                if name and (self.is_ours(name) or name in files and digest_of(path) == digest(files[name])):
                    continue
                if real in elsewhere and real not in wanted_at:
                    continue  # where it belongs, for the other mode of this game
                self.put_aside(path)
        except Stop:
            self.put_back()
            raise

        self.remove([name for name in self.ours if name not in files], ", which this version no longer has here")
        changed = 0
        for name, data in files.items():
            path = self.place(name)
            if digest_of(path) != digest(data):
                os.makedirs(os.path.dirname(path), exist_ok=True)
                with open(path + ".new", "wb") as file:
                    file.write(data)
                os.replace(path + ".new", path)
                changed += 1
            self.ours[name] = digest(data)
        self.save()
        self.save_settings(settings)
        aside = [m for m in self.moved if m[0]]
        if aside:
            say(f"you had {len(aside)} from before or in another folder. Two copies would stop the server, so yours are now in {self.aside}:", "WARN")
            for to, _, _ in aside:
                say(f"  {os.path.relpath(to, self.aside)}", "WARN")
        say(f"{len(files)} of {version}, {changed} of them new or changed")


def main():
    game, wanted, game_dir, plutonium_dir, state_dir, aside_dir, *mod = sys.argv[1:]
    installer = Installer(game, game_dir, plutonium_dir, state_dir, aside_dir, mod[0] if mod else "")
    try:
        if wanted.strip().lower() in ("", "0", "false", "no", "off"):
            if installer.ours:
                installer.remove(installer.ours, "")
                installer.save()
                installer.save_settings({})
            return
        installer.install(wanted.strip(), bool(os.environ.get("PLULOCITY_PROXY")))
    except (Stop, OSError, ValueError, KeyError) as error:  # OSError has the network's too
        there = sum(installer.is_ours(name) for name in installer.ours)
        say(f"{error if isinstance(error, Stop) else f'could not get them ({error})'}. " + (f"The {there} from before stay" if there else "The server starts without them"), "WARN")


if __name__ == "__main__":
    main()
