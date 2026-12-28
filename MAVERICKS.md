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

- The toolchain PowerFox is built with. PowerFox expects its C++ runtime in
  `/opt/pfx-toolchain/x86_64-apple-darwin10/lib` (`libc++`, `libc++abi` and
  `libunwind`). It is not part of the PowerFox source tree. Set
  `PFX_TOOLCHAIN` if it is elsewhere.
- A Rust toolchain, 1.90 or later, whose standard library supports 10.9. The
  one from rustup requires 10.12.
- A macOS SDK. The tree asks for 26.5.
- When cross-compiling, the CoreUI and CoreSymbolication private frameworks.

The result runs on 10.9, but the compiler and SDK need a newer Mac or a Linux
host.

## Building

Check this branch out as `comm` inside the PowerFox tree, then create a
`mozconfig` there. A symlink does not work, because Cargo resolves paths
through it.

```
. "$topsrcdir/comm/mail/config/mozconfigs/macosx64/mavericks"
```

Add `CC`, `CXX`, `RUSTC` and `CARGO` for your toolchain, and set
`MACOS_SDK_DIR` (and `MACOS_PRIVATE_FRAMEWORKS_DIR`) in the environment.

```
./mach build
./mach package
```

`mach package` adds the C++ runtime to the app. The app from `mach build` or
`mach run` alone does not contain it.

## What is different from Thunderbird 153.3.1

- `third_party/rust`: PowerFox's crate patches, which Thunderbird needs in its
  own vendored copy, with `rust/Cargo.lock` and `rust/checksums.json` updated.
- `third_party/openpgp.configure`: below 10.12, Botan does not use
  `CCRandomGenerateBytes`, `getentropy`, `clock_gettime` or `arc4random`. Its
  system RNG reads `/dev/random`.
- `third_party/rnp`: a missing `stdlib.h` include.
- `mail/app`, `mail/installer`: minimum system version, library search path and
  bundled C++ runtime, as PowerFox does for `browser/`.

The updater is disabled, because official updates require 10.15. Security fixes
only arrive by moving this branch and PowerFox to a newer 153 ESR release.
