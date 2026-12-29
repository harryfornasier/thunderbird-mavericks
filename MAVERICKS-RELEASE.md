An unofficial build of Thunderbird 153.3.1 ESR for old Macs that Mozilla's version no longer supports. It runs on [PowerFox](https://powerfox.jazzzny.me), a version of Firefox ESR adapted to older systems.

> **Early test build.** It starts and opens a profile on OS X 10.9. Sending and receiving mail, calendars and OpenPGP have not been tested yet. Back up your mail first, and use a new profile.

## Requirements

- **OS X 10.9 Mavericks or later**
- A 64-bit Intel Mac

It has only been tested on 10.9. Newer versions of macOS are untested. If yours can run the [official Thunderbird](https://www.thunderbird.net), use that instead.

## Installing

1. Download and unpack `thunderbird-153.3.1.en-US.mac.tar.gz`.
2. Move **Thunderbird Daily** to Applications.
3. The app is not signed. The first time, right-click it and choose **Open**.

To create a separate profile, run this in Terminal:

```
"/Applications/Thunderbird Daily.app/Contents/MacOS/thunderbird" -P
```

Do not open a profile that you still need in an older Thunderbird. Once a newer version has used it, older versions may refuse to open it.

## Good to know

- **No automatic updates.** Mozilla's updates need macOS 10.15 or later, so the updater is not included. Check here for new versions.
- **Security.** This is based on Firefox 153.3 ESR and does not have security fixes that were released later. OS X 10.9 itself no longer gets fixes either.
- The app is called "Thunderbird Daily" because it uses the branding for unofficial builds. It is not a Daily build.
- Messages about `GPU Helper` and `Connection invalid` in Terminal or Console are expected.

## If it does not start

Run [`check-app.py`](https://github.com/harryfornasier/thunderbird-mavericks/blob/578b159234a2adffb70d7e0df15a15b7ed4effed/mail/config/mavericks/check-app.py) on the Mac. It lists anything the app needs that your system does not have. `sendmsg_x` and `recvmsg_x` may be listed and are harmless.

```
python check-app.py "/Applications/Thunderbird Daily.app"
```

Include its output when you report a problem.

## What was changed

- The app, its OpenPGP library and its Rust libraries were adapted to OS X 10.9.
- System functions that 10.9 lacks, and a current C++ library, are included.
- A small helper restarts the app, which normally needs the updater.

## Source code

- Thunderbird with these changes: [`578b1592`](https://github.com/harryfornasier/thunderbird-mavericks/tree/578b159234a2adffb70d7e0df15a15b7ed4effed), based on `THUNDERBIRD_153_3_1esr_RELEASE`
- PowerFox: [powerfox.jazzzny.me](https://powerfox.jazzzny.me), branch `powerfox-esr153` at commit `f2c1215d70e57b46359b9d748856baa72235a368`
- Build instructions: [`MAVERICKS.md`](https://github.com/harryfornasier/thunderbird-mavericks/blob/578b159234a2adffb70d7e0df15a15b7ed4effed/MAVERICKS.md)

Thanks to Jazzzny for PowerFox, i3roly for Firefox Dynasty, which PowerFox builds on, and the MacPorts Legacy Support project.

SHA-256 of the download: `fb88e74c670db6b46703723a7d6f5f4330db07ead532de96d99338fefb3ab136`

This is not an official Mozilla or Thunderbird release, and neither project supports it. Please do not report problems with it to them.
