#!/usr/bin/env python
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

"""Checks whether this Mac has every library and symbol that an app needs.

usage: python check-app.py "/path/to/Thunderbird Daily.app"

Only reads files, and does not run the app. Works with the Python 2.7 that
comes with OS X 10.9, and with Python 3.
"""

from __future__ import print_function

import os
import struct
import sys

CPU_X86_64 = 0x01000007
LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB, LC_REEXPORT_DYLIB = 0xC, 0x80000018, 0x8000001F
LC_UPWARD_DYLIB, LC_LAZY_DYLIB = 0x80000023, 0x20
LC_SYMTAB, LC_DYSYMTAB = 0x2, 0xB
LOADS = (
    LC_LOAD_DYLIB,
    LC_LOAD_WEAK_DYLIB,
    LC_REEXPORT_DYLIB,
    LC_UPWARD_DYLIB,
    LC_LAZY_DYLIB,
)
MH_NO_REEXPORTED_DYLIBS = 0x100000


def cstring(data, offset):
    return bytes(data[offset : data.index(b"\0", offset)]).decode("utf-8", "replace")


class Image(object):
    def __init__(self, path):
        with open(path, "rb") as f:
            data = f.read()
        magic = data[:4]
        if magic == b"\xca\xfe\xba\xbe":
            for i in range(struct.unpack(">I", data[4:8])[0]):
                cpu, _, offset, size, _ = struct.unpack_from(">5I", data, 8 + 20 * i)
                if cpu == CPU_X86_64:
                    data = data[offset : offset + size]
                    break
        if data[:4] != b"\xcf\xfa\xed\xfe":
            raise ValueError("not a 64-bit Intel program")
        self.path = path
        # (command, name) in the order that symbols refer to them.
        self.libraries = []
        self.exports = set()
        # (symbol, library number, weak)
        self.imports = []
        ncmds, _, flags = struct.unpack_from("<3I", data, 16)
        self.no_reexports = bool(flags & MH_NO_REEXPORTED_DYLIBS)
        symtab = dysymtab = None
        offset = 32
        for _ in range(ncmds):
            cmd, size = struct.unpack_from("<II", data, offset)
            if cmd in LOADS:
                name = struct.unpack_from("<I", data, offset + 8)[0]
                self.libraries.append((cmd, cstring(data, offset + name)))
            elif cmd == LC_SYMTAB:
                symtab = struct.unpack_from("<4I", data, offset + 8)
            elif cmd == LC_DYSYMTAB:
                dysymtab = struct.unpack_from("<6I", data, offset + 8)
            offset += size
        if not symtab:
            return
        symoff, nsyms, stroff, _ = symtab
        # Local symbols come first and can be numerous.
        for i in range(dysymtab[2] if dysymtab else 0, nsyms):
            strx, kind, _, desc, value = struct.unpack_from(
                "<IBBHQ", data, symoff + 16 * i
            )
            # Skip debugging and local symbols.
            if kind & 0xE0 or not kind & 1:
                continue
            name = cstring(data, stroff + strx)
            if kind & 0xE == 0 and not value:
                self.imports.append((name, desc >> 8, bool(desc & 0x40)))
            elif not kind & 0x10:
                self.exports.add(name)


class Checker(object):
    def __init__(self, app, root):
        self.root = root
        self.images = {}
        self.app_files = {}
        self.programs = []
        for folder, _, names in os.walk(app):
            for name in names:
                path = os.path.join(folder, name)
                if os.path.islink(path):
                    continue
                with open(path, "rb") as f:
                    if f.read(4) not in (b"\xcf\xfa\xed\xfe", b"\xca\xfe\xba\xbe"):
                        continue
                try:
                    self.programs.append(self.load(path))
                except ValueError:
                    continue
                self.app_files[name] = path

    def load(self, path):
        path = os.path.realpath(path)
        if path not in self.images:
            self.images[path] = Image(path)
        return self.images[path]

    def find(self, name):
        if name.startswith("@"):
            path = self.app_files.get(os.path.basename(name))
        else:
            path = self.root + name
        if not path or not os.path.exists(path):
            return None
        return self.load(path)

    def provides(self, image, symbol, seen=None):
        """Like dyld: the library itself, then the ones it re-exports."""
        seen = seen if seen is not None else set()
        if image is None or image.path in seen:
            return False
        seen.add(image.path)
        if symbol in image.exports:
            return True
        if image.no_reexports:
            return False
        return any(
            self.provides(self.find(name), symbol, seen)
            for cmd, name in image.libraries
            if cmd == LC_REEXPORT_DYLIB
        )

    def everything(self, image, seen):
        """All libraries that get loaded with an image."""
        if image is None or image.path in seen:
            return seen
        seen[image.path] = image
        for _, name in image.libraries:
            self.everything(self.find(name), seen)
        return seen

    def run(self):
        problems = []
        checked = 0
        for image in self.programs:
            program = os.path.basename(image.path)
            for cmd, name in image.libraries:
                if cmd != LC_LOAD_WEAK_DYLIB and self.find(name) is None:
                    problems.append("%s: library %s is missing" % (program, name))
            loaded = None
            for symbol, number, weak in image.imports:
                if weak:
                    continue
                checked += 1
                if number == 0xFE:
                    if loaded is None:
                        loaded = self.everything(image, {})
                    if not any(symbol in i.exports for i in loaded.values()):
                        problems.append("%s: %s is not in any library" % (program, symbol))
                    continue
                if number == 0 or number > len(image.libraries):
                    continue
                cmd, name = image.libraries[number - 1]
                library = self.find(name)
                if library is None:
                    # Reported above, or optional.
                    continue
                if not self.provides(library, symbol):
                    problems.append("%s: %s is not in %s" % (program, symbol, name))
        return checked, problems


def main():
    args = sys.argv[1:]
    root = ""
    if len(args) == 3 and args[0] == "--root":
        root = args[1]
        args = args[2:]
    if len(args) != 1 or not os.path.isdir(args[0]):
        print(__doc__)
        return 2
    checked, problems = Checker(args[0], root).run()
    for problem in problems:
        print(problem)
    print("%d symbols checked, %d problems" % (checked, len(problems)))
    return 1 if problems else 0


if __name__ == "__main__":
    sys.exit(main())
