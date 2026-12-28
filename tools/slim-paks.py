#!/usr/bin/env python3
"""Copy a Call of Duty, United Offensive or Call of Duty 2 install, keeping only
what a dedicated server reads.

    python3 slim-paks.py <game folder> <new folder>

A pure server tells every player the checksums of its paks, and the engine
works those out from the checksum of each file listed inside them. So the paks
must all stay, and must keep listing every file with its original size and
checksum. What a server never opens is the contents of images, sounds and
videos, so those are written as empty while their entries are kept.

Measured on the Steam versions: CoD1 with United Offensive 2.1 GB -> 361 MB,
CoD2 3.5 GB -> 887 MB. The servers reported the same pak checksums as with the
full files, loaded every stock map, and real Steam clients joined.

The source is only read. The result is for servers, never for playing.
"""
import concurrent.futures
import os
import shutil
import struct
import sys
import zipfile

MEDIA = (".dds", ".tga", ".jpg", ".iwi", ".wav", ".mp3", ".bik", ".roq")
PAKS = (".pk3", ".iwd")
EMPTY = b"\x03\x00"  # a deflate stream with nothing in it


def slim(job):
    src, dst = job
    directory = []
    with zipfile.ZipFile(src) as pak, open(src, "rb") as raw, open(dst, "wb") as out:
        for i in pak.infolist():
            name = i.orig_filename.encode("cp437", "replace")
            if i.file_size and i.filename.lower().endswith(MEDIA):
                method, body = zipfile.ZIP_DEFLATED, EMPTY
            else:
                # Copied as stored, never unpacked. The local header's name and
                # extra lengths can differ from the directory's, so read them.
                raw.seek(i.header_offset)
                n_len, x_len = struct.unpack("<HH", raw.read(30)[26:30])
                raw.seek(i.header_offset + 30 + n_len + x_len)
                method, body = i.compress_type, raw.read(i.compress_size)
            y, mo, d, h, mi, s = i.date_time
            stamp = (h << 11 | mi << 5 | s // 2, (y - 1980) << 9 | mo << 5 | d)
            sizes = (i.CRC, len(body), i.file_size)
            offset = out.tell()
            out.write(struct.pack("<4s5H3L2H", b"PK\3\4", 20, 0, method, *stamp, *sizes, len(name), 0) + name + body)
            directory.append(
                struct.pack("<4s6H3L5H2L", b"PK\1\2", 20, 20, 0, method, *stamp, *sizes,
                            len(name), 0, 0, 0, i.internal_attr, i.external_attr, offset) + name)
        start = out.tell()
        out.write(b"".join(directory))
        out.write(struct.pack("<4s4H2LH", b"PK\5\6", 0, 0, len(directory), len(directory), out.tell() - start, start, 0))

    def listing(path):
        with zipfile.ZipFile(path) as z:
            return [(i.orig_filename, i.CRC, i.file_size) for i in z.infolist()]
    if listing(src) != listing(dst):
        raise RuntimeError("%s does not list the same files as the original" % dst)
    return os.path.getsize(src), os.path.getsize(dst)


def main():
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    src, dst = map(os.path.abspath, sys.argv[1:])
    if not os.path.isdir(src):
        sys.exit("No such folder: %s" % src)
    if os.path.exists(dst) and os.listdir(dst):
        sys.exit("%s is not empty. Give a new folder; the originals are never changed." % dst)
    if (dst + os.sep).startswith(src + os.sep):
        sys.exit("The new folder must not be inside the game folder.")

    jobs = []
    for entry in sorted(os.listdir(src)):
        path = os.path.join(src, entry)
        if entry.lower() == "localization.txt":
            os.makedirs(dst, exist_ok=True)
            shutil.copyfile(path, os.path.join(dst, entry))
        elif entry.lower() in ("main", "uo") and os.path.isdir(path):
            os.makedirs(os.path.join(dst, entry), exist_ok=True)
            jobs += [(os.path.join(path, f), os.path.join(dst, entry, f))
                     for f in sorted(os.listdir(path)) if f.lower().endswith(PAKS)]
    if not jobs:
        sys.exit("No main/ or uo/ folder with .pk3 or .iwd files in %s." % src)

    before = after = 0
    with concurrent.futures.ProcessPoolExecutor(min(4, os.cpu_count() or 1)) as pool:
        for (old, new), (path, _) in zip(pool.map(slim, jobs), jobs):
            before, after = before + old, after + new
            print("%6d MB -> %4d MB  %s" % (old >> 20, new >> 20, os.path.relpath(path, src)))
    print("%d paks, %d MB -> %d MB, in %s" % (len(jobs), before >> 20, after >> 20, dst))


if __name__ == "__main__":
    main()
