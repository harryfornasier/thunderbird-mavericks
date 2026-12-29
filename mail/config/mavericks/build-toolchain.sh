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
#   MACOS_SDK_DIR  use this SDK instead of downloading Apple's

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

# SDK, from the same package that Mozilla's own toolchain task uses.
if [ -z "${MACOS_SDK_DIR:-}" ]; then
  MACOS_SDK_DIR=$PREFIX/MacOSX26.5.sdk
  if [ ! -e "$MACOS_SDK_DIR/SDKSettings.plist" ]; then
    step "macOS SDK"
    mapfile -t sdk_args < <(sed -n '/^macosx64-sdk-26.5:/,/^$/s/^            - //p' \
      "$TOPSRCDIR/taskcluster/kinds/toolchain/macos-sdk.yml" | head -3)
    PYTHONPATH=$TOPSRCDIR/python/mozbuild python3 \
      "$TOPSRCDIR/taskcluster/scripts/misc/unpack-sdk.py" "${sdk_args[@]}" "$MACOS_SDK_DIR"
  fi
fi
SDK=$(realpath "$MACOS_SDK_DIR")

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
  --end-no-unused-arguments "\$@" -Wno-error=unguarded-availability-new
E
  chmod +x "$PREFIX/bin/$TRIPLE-$tool"
done

# libc++ and libc++abi use the system's unwinder, like the Objective-C runtime.
step "libc++"
# lld ignores -reexported_symbols_list, so re-export all of libc++abi. This has
# to be a link option, to come before the first mention of libc++abi.
# shellcheck disable=SC2016
sed -i 's/target_link_libraries(cxxabi-reexports INTERFACE .*/target_link_options(cxxabi-reexports INTERFACE "-Wl,-reexport_library,$<TARGET_FILE:cxxabi_shared>")/' \
  "$LLVM_SRC/libcxxabi/src/CMakeLists.txt"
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

# CMake refuses @rpath when cross-compiling, and llvm-install-name-tool does not
# support LC_REEXPORT_DYLIB. The new names are shorter, so pad them with NULs.
perl -0777 -pi -e \
  's{\@executable_path/(libc\+\+(?:abi)?\.1\.dylib)}{"\@rpath/$1" . "\0" x 10}ge' \
  "$ROOT/lib/libc++.1.0.dylib" "$ROOT/lib/libc++abi.1.0.dylib"

if ! "$LLVM_BIN/llvm-objdump" --macho --private-headers "$ROOT/lib/libc++.1.0.dylib" |
  grep -A2 LC_REEXPORT_DYLIB | grep -q libc++abi; then
  echo "libc++ does not re-export libc++abi" >&2
  exit 1
fi

echo "Toolchain ready in $PREFIX, SDK in $SDK"
