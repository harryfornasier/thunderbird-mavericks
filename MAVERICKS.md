# Thunderbird for OS X 10.9 Mavericks

This branch is Thunderbird 153.3.1 ESR with the changes needed to build it on
top of [PowerFox](https://powerfox.jazzzny.me), which provides the
10.9-compatible Gecko.

| Part | Version |
| --- | --- |
| Thunderbird (`comm/`) | `THUNDERBIRD_153_3_1esr_RELEASE` |
| PowerFox | branch `powerfox-esr153` at `f2c1215d70e5`, based on `FIREFOX_153_3_0esr` |

The two must match. Thunderbird 153.3.1 pins `FIREFOX_153_3_0esr`, so do not
update one without the other.

## Requirements

A Linux x86_64 host. The commands below are for Ubuntu 24.04. The result runs
on 10.9, but cannot be built there.

```
apt-get install clang-20 lld-20 llvm-20 libclang-20-dev cmake ninja-build rsync \
  wasi-libc libc++-20-dev-wasm32 libclang-rt-20-dev-wasm32
rustup toolchain install 1.95.0 --target x86_64-apple-darwin
cargo install cbindgen
```

Newer Rust versions may not work: configure rejects 1.100.

## Building

Check this branch out as `comm` inside the PowerFox tree. A symlink does not
work, because Cargo resolves paths through it.

Build the toolchain into `/opt/pfx-toolchain`. This downloads about 225 MB,
including the macOS SDK that the tree pins, from Apple.

```
comm/mail/config/mavericks/build-toolchain.sh
```

Create a `mozconfig` in the PowerFox tree. The file it includes lists the
environment variables for tools in other places.

```
. "$topsrcdir/comm/mail/config/mozconfigs/macosx64/mavericks"
```

```
./mach build
./mach package
```

`mach package` adds the C++ runtime to the app. The app from `mach build` alone
does not contain it.

## The toolchain

PowerFox is built with a toolchain that is not in its source tree. This one is
a replacement for it, not a copy:

- `libMacportsLegacySupport.a` has the system functions that 10.9 lacks, such
  as `clock_gettime` and `openat`. The compiler wrappers link it into
  everything, which also makes the standard library of rustup's Rust usable
  although it is built for 10.12.
- `libc++` and `libc++abi` from LLVM are bundled with the app. They use the
  system's unwinder.
- The SDK's CoreFoundation is changed. Apple moved classes such as
  `NSUserDefaults` there from Foundation over time, and the SDK does not say
  where 10.9 has them. dyld looks for them in all loaded libraries instead.

## Checking a build

This lists the libraries and symbols that the app needs and the Mac does not
have. Run it on the 10.9 Mac. It works with the Python that comes with 10.9.

```
python check-app.py "/path/to/Thunderbird Daily.app"
```

The script is in `mail/config/mavericks`. `sendmsg_x` and `recvmsg_x` may be
listed. That is harmless, because Gecko checks for them before using them.

## What is different from Thunderbird 153.3.1

- `third_party/rust`: PowerFox's crate patches, which Thunderbird needs in its
  own vendored copy, with `rust/Cargo.lock` and `rust/checksums.json` updated.
- `third_party/openpgp.configure`: below 10.12, Botan does not use
  `CCRandomGenerateBytes`, `getentropy`, `clock_gettime` or `arc4random`. Its
  system RNG reads `/dev/random`.
- `third_party/rnp`: a missing `stdlib.h` include.
- `mail/app`, `mail/installer`: minimum system version, library search path and
  bundled C++ runtime, as PowerFox does for `browser/`.
- `mail/app/relauncher`: restarts the application, which otherwise needs the
  updater.

The updater is disabled, because official updates require 10.15. Security fixes
only arrive by moving this branch and PowerFox to a newer 153 ESR release.
