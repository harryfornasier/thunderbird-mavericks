#!/bin/bash
# This Source Code Form is subject to the terms of the Mozilla Public
# License, v. 2.0. If a copy of the MPL was not distributed with this
# file, You can obtain one at http://mozilla.org/MPL/2.0/.

# Builds the x86_64 OS X 10.9 cross toolchain on Linux. See MAVERICKS.md.
#
# usage: build-toolchain.sh [prefix]
#
# Environment:
#   LLVM_BIN       directory with clang, lld and the LLVM tools, version 20
#   WORK           scratch directory (default: <prefix>/work)
#   MACOS_SDK_DIR  copy this SDK instead of downloading Apple's

set -euo pipefail

PREFIX=$(realpath -m "${1:-/opt/pfx-toolchain}")
LLVM_BIN=${LLVM_BIN:-/usr/lib/llvm-20/bin}
WORK=$(realpath -m "${WORK:-$PREFIX/work}")
JOBS=${JOBS:-$(nproc)}
HERE=$(dirname "$(realpath "$0")")
TOPSRCDIR=${TOPSRCDIR:-$(realpath "$HERE/../../../..")}

TRIPLE=x86_64-apple-darwin10
MIN=10.9
ROOT=$PREFIX/$TRIPLE

LLVM_VERSION=20.1.8
LLVM_URL=http://archive.ubuntu.com/ubuntu/pool/universe/l/llvm-toolchain-20/llvm-toolchain-20_$LLVM_VERSION.orig.tar.bz2
LLVM_SHA256=2c089e4d8c4a99883360fa0afd4306e5d152c9a32994758765a9e84b9e7a969d
MPLS_URL=https://github.com/macports/macports-legacy-support
MPLS_REV=6772b312cb20287b4d97e029bf4e0b636e9c2465

mkdir -p "$PREFIX/bin" "$ROOT/lib" "$ROOT/include" "$WORK"

step() { echo "== $*"; }

# SDK, from the same package that Mozilla's own toolchain task uses. It is
# changed below, so an SDK in another place is copied.
SDK=$PREFIX/MacOSX26.5.sdk
if [ ! -e "$SDK/SDKSettings.plist" ]; then
  step "macOS SDK"
  if [ -n "${MACOS_SDK_DIR:-}" ]; then
    cp -a "$(realpath "$MACOS_SDK_DIR")" "$SDK"
  else
    mapfile -t sdk_args < <(sed -n '/^macosx64-sdk-26.5:/,/^$/s/^            - //p' \
      "$TOPSRCDIR/taskcluster/kinds/toolchain/macos-sdk.yml" | head -3)
    PYTHONPATH=$TOPSRCDIR/python/mozbuild python3 \
      "$TOPSRCDIR/taskcluster/scripts/misc/unpack-sdk.py" "${sdk_args[@]}" "$SDK"
  fi
fi

# Over time, Apple moved classes and constants from Foundation to
# CoreFoundation. The SDK does not say which ones 10.9 still has in Foundation,
# and dyld only looks in the library that the linker recorded. Remove them from
# the SDK's CoreFoundation, and let dyld look for them in all libraries.
python3 - "$SDK" "$ROOT/lib/dynamic-lookup.txt" <<'PY'
import os
import re
import sys

sdk, output = sys.argv[1:]
path = os.path.realpath(
    f"{sdk}/System/Library/Frameworks/CoreFoundation.framework/CoreFoundation.tbd"
)
if not os.path.exists(path + ".orig"):
    os.rename(path, path + ".orig")
with open(path + ".orig") as f:
    text = f.read()

symbols = set()


def edit(match):
    key, names = match[1], re.findall(r"'[^']*'|[^\s,]+", match[2])
    if key == "objc-classes":
        for name in names:
            symbols.update((f"_OBJC_CLASS_$_{name}", f"_OBJC_METACLASS_$_{name}"))
        return ""
    if key == "objc-eh-types":
        symbols.update(f"_OBJC_EHTYPE_$_{name}" for name in names)
        return ""
    moved = {name for name in names if name.startswith("_NS")}
    symbols.update(moved)
    return "    symbols: [ %s ]\n" % ", ".join(n for n in names if n not in moved)


text = re.sub(
    r"^ +(symbols|objc-classes|objc-eh-types): +\[(.*?)\]\n",
    edit,
    text,
    flags=re.M | re.S,
)
assert "_OBJC_CLASS_$_NSArray" in symbols
with open(path, "w") as f:
    f.write(text)
with open(output, "w") as f:
    f.writelines(f"-U {name}\n" for name in sorted(symbols))
PY

step "sources"
LLVM_SRC=$WORK/llvm-project-llvmorg-$LLVM_VERSION
if [ ! -e "$LLVM_SRC/.extracted" ]; then
  tarball=$WORK/$(basename "$LLVM_URL")
  if ! echo "$LLVM_SHA256  $tarball" | sha256sum -c --status 2>/dev/null; then
    curl -fL -o "$tarball" "$LLVM_URL"
    echo "$LLVM_SHA256  $tarball" | sha256sum -c
  fi
  dirs=()
  for d in cmake libc libcxx libcxxabi llvm/cmake llvm/utils/llvm-lit runtimes compiler-rt/lib/builtins; do
    dirs+=("$(basename "$LLVM_SRC")/$d")
  done
  tar -xjf "$tarball" -C "$WORK" "${dirs[@]}"
  touch "$LLVM_SRC/.extracted"
fi
MPLS_SRC=$WORK/macports-legacy-support
if [ ! -d "$MPLS_SRC" ]; then
  git init -q "$MPLS_SRC"
  git -C "$MPLS_SRC" fetch -q --depth 1 "$MPLS_URL" "$MPLS_REV"
  git -C "$MPLS_SRC" checkout -q FETCH_HEAD
fi

TARGET_FLAGS=(--target=x86_64-apple-darwin -isysroot "$SDK" "-mmacosx-version-min=$MIN")

# Compiles sources to a static library: archive, flags, --, sources.
static_lib() {
  local archive=$1 flags=() objdir
  shift
  while [ "$1" != -- ]; do flags+=("$1"); shift; done
  shift
  objdir=$WORK/obj-$(basename "$archive" .a)
  rm -rf "$objdir" "$archive"
  mkdir -p "$objdir"
  printf '%s\0' "$@" | xargs -0 -P "$JOBS" -I{} sh -c \
    'src=$1; objdir=$2; shift 2; exec "$@" -c "$src" -o "$objdir/$(basename "$src").o"' \
    sh {} "$objdir" "$LLVM_BIN/clang" "${TARGET_FLAGS[@]}" -Os -fPIC -fvisibility=hidden "${flags[@]}"
  "$LLVM_BIN/llvm-ar" --format=darwin rcs "$archive" "$objdir"/*.o
}

step "legacy support library"
# Only the library is needed later: the SDK already declares these functions.
mapfile -t srcs < <(find "$MPLS_SRC/src" -maxdepth 1 \( -name '*.c' -o -name '*.S' \) ! -name add_symbols.c)
static_lib "$ROOT/lib/libMacportsLegacySupport.a" -isystem "$MPLS_SRC/include" -w -- "${srcs[@]}" "$HERE/random.c"

# Needed for @available, and for 128-bit arithmetic.
step "compiler builtins"
B=$LLVM_SRC/compiler-rt/lib/builtins
static_lib "$ROOT/lib/libclang_rt.osx.a" -w -DVISIBILITY_HIDDEN -- \
  "$B"/{os_version_check,udivti3,umodti3,udivmodti4,divti3,modti3,divmodti4,muloti4,multi3,mulodi4}.c \
  "$B"/{fixunsdfti,fixunssfti,fixdfti,fixsfti,floattidf,floattisf,floatuntidf,floatuntisf,ashlti3,ashrti3,lshrti3,clzti2,ctzti2,popcountti2,popcountdi2}.c

# These use this toolchain's libc++ and static libraries before the SDK's.
# The support library provides functions the SDK marks as newer, so that is not an error.
step "compiler wrappers"
for tool in clang clang++; do
  cxx=
  # _LIBCPP_DISABLE_AVAILABILITY: libc++ is bundled with the application.
  [ $tool = clang++ ] && cxx="-nostdinc++ -isystem \"\$root/include/c++/v1\" -D_LIBCPP_DISABLE_AVAILABILITY"
  cat > "$PREFIX/bin/$TRIPLE-$tool" <<E
#!/bin/sh
root=\$(dirname "\$(dirname "\$(realpath "\$0")")")/$TRIPLE
exec "\${LLVM_BIN:-$LLVM_BIN}/$tool" --start-no-unused-arguments \\
  --target=x86_64-apple-darwin -mmacosx-version-min=$MIN -fuse-ld=lld \\
  $cxx \\
  -L"\$root/lib" -lMacportsLegacySupport -lclang_rt.osx \\
  -Wl,@"\$root/lib/dynamic-lookup.txt" \\
  --end-no-unused-arguments "\$@" -Wno-error=unguarded-availability-new
E
  chmod +x "$PREFIX/bin/$TRIPLE-$tool"
done

# libc++ and libc++abi use the system's unwinder, like the Objective-C runtime.
step "libc++"
rm -rf "$WORK/libcxx-build" "$ROOT/include/c++"
cmake -G Ninja -S "$LLVM_SRC/runtimes" -B "$WORK/libcxx-build" \
  -DCMAKE_BUILD_TYPE=Release \
  -DCMAKE_SYSTEM_NAME=Darwin \
  -DCMAKE_SYSTEM_PROCESSOR=x86_64 \
  -DCMAKE_OSX_SYSROOT="$SDK" \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN \
  -DCMAKE_OSX_ARCHITECTURES=x86_64 \
  -DCMAKE_C_COMPILER="$PREFIX/bin/$TRIPLE-clang" \
  -DCMAKE_CXX_COMPILER="$PREFIX/bin/$TRIPLE-clang++" \
  -DCMAKE_ASM_COMPILER="$PREFIX/bin/$TRIPLE-clang" \
  -DCMAKE_AR="$LLVM_BIN/llvm-ar" \
  -DCMAKE_RANLIB="$LLVM_BIN/llvm-ranlib" \
  -DCMAKE_INSTALL_NAME_TOOL="$LLVM_BIN/llvm-install-name-tool" \
  -DCMAKE_INSTALL_PREFIX="$ROOT" \
  -DCMAKE_INSTALL_NAME_DIR=@executable_path \
  -DCMAKE_BUILD_WITH_INSTALL_NAME_DIR=ON \
  -DLLVM_ENABLE_RUNTIMES='libcxx;libcxxabi' \
  -DLLVM_INCLUDE_TESTS=OFF \
  -DLIBCXX_ENABLE_STATIC=OFF \
  -DLIBCXX_INCLUDE_BENCHMARKS=OFF \
  -DLIBCXX_INCLUDE_TESTS=OFF \
  -DLIBCXX_USE_COMPILER_RT=OFF \
  -DLIBCXX_ENABLE_VENDOR_AVAILABILITY_ANNOTATIONS=OFF \
  -DLIBCXXABI_ENABLE_STATIC=OFF \
  -DLIBCXXABI_INCLUDE_TESTS=OFF \
  -DLIBCXXABI_USE_LLVM_UNWINDER=OFF > "$WORK/libcxx-configure.log"
# Install separately: the wrappers would find half-installed headers.
for targets in "cxx cxxabi" "install-cxx install-cxxabi"; do
  # shellcheck disable=SC2086
  ninja -C "$WORK/libcxx-build" -j "$JOBS" $targets > "$WORK/libcxx-build.log" ||
    { tail -50 "$WORK/libcxx-build.log"; exit 1; }
done

# CMake refuses @rpath when cross-compiling, and lld cannot re-export libc++abi
# correctly: it ignores -reexported_symbols_list, and for -reexport_library it
# adds a second load command without counting it, so that every later library
# has the wrong number and dyld looks for symbols in the wrong one.
python3 - "$ROOT/lib/libc++.1.0.dylib" "$ROOT/lib/libc++abi.1.0.dylib" <<'PY'
import struct
import sys

LC_LOAD_DYLIB, LC_ID_DYLIB, LC_REEXPORT_DYLIB = 0xC, 0xD, 0x8000001F
MH_NO_REEXPORTED_DYLIBS = 0x100000
OLD, NEW = b"@executable_path/", b"@rpath/"

for path in sys.argv[1:]:
    with open(path, "rb") as f:
        data = bytearray(f.read())
    magic, ncmds = struct.unpack_from("<I12xI", data)
    assert magic == 0xFEEDFACF
    offset = 32
    reexports = 0
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, offset)
        assert cmd != LC_REEXPORT_DYLIB
        if cmd in (LC_LOAD_DYLIB, LC_ID_DYLIB):
            start = offset + struct.unpack_from("<I", data, offset + 8)[0]
            end = offset + size
            name = bytes(data[start:end]).rstrip(b"\0")
            if name.startswith(OLD):
                name = NEW + name[len(OLD) :]
                data[start:end] = name.ljust(end - start, b"\0")
            if cmd == LC_LOAD_DYLIB and name == b"@rpath/libc++abi.1.dylib":
                struct.pack_into("<I", data, offset, LC_REEXPORT_DYLIB)
                reexports += 1
        offset += size
    assert reexports == (0 if "libc++abi" in path else 1)
    if reexports:
        flags = struct.unpack_from("<I", data, 24)[0]
        struct.pack_into("<I", data, 24, flags & ~MH_NO_REEXPORTED_DYLIBS)
    with open(path, "wb") as f:
        f.write(data)
PY

step "link test"
cat > "$WORK/test.cpp" <<'CPP'
#include <iostream>
#include <stdexcept>
int main() {
  try {
    throw std::runtime_error("ok");
  } catch (const std::exception& e) {
    std::cout << e.what() << std::endl;
  }
}
CPP
"$PREFIX/bin/$TRIPLE-clang++" -isysroot "$SDK" "$WORK/test.cpp" -o "$WORK/test"
if "$LLVM_BIN/llvm-nm" -m -u "$ROOT/lib/libc++.1.0.dylib" | grep -q "_malloc (from libc++abi)"; then
  echo "libc++ has wrong library numbers" >&2
  exit 1
fi

echo "Toolchain ready in $PREFIX, SDK in $SDK"
