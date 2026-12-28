# Origin and changes

[한국어](ORIGIN.ko.md)

**Bareum Remote is a modified version of TailRemote.** Bareum Cloud (바름클라우드) modified it between **24 December 2026** and
**29 December 2026** (Korean time, the dates of our first commit and of the commit that adds this page).

This page records facts taken from git, the files and the public GitHub repositories, checked on 29 December 2026. It gives no legal
opinion. What could not be confirmed is listed at the end.

## Where the code comes from

### TailRemote: the base of this app

| | |
|---|---|
| Repository | https://github.com/LewisOrton/tailremote |
| Commit | [`f35f2523b973c085f096e1505306072e11428e99`](https://github.com/LewisOrton/tailremote/commit/f35f2523b973c085f096e1505306072e11428e99), 22 December 2026 01:55 (Korean time) |
| Version | 2.4.0, two commits after the tag `v2.4.0` |
| Copyright | "2025-2026 Lewis Orton" in `linux/packaging/deb/build-deb.sh`. `LICENSE` names no holder. cokactail's `NOTICE.md` writes it as "Copyright (C) Lewis Orton and TailRemote Contributors" |
| License | GNU AGPL 3.0 |
| Used in | The whole repository, except the files listed below as added |

### cokactail (CokacRemote): switching the input source with Caps Lock

| | |
|---|---|
| Repository | https://github.com/kstost/cokactail, itself a modified version of TailRemote |
| Commit | [`5ccc0c6d822233d9c9eec781a9400438c83714d3`](https://github.com/kstost/cokactail/commit/5ccc0c6d822233d9c9eec781a9400438c83714d3), 23 December 2026 08:42 (Korean time) |
| Version | 1.3.6, tag `cokacremote-v1.3.6` |
| Copyright | "Copyright (C) 2026 CokacRemote Contributors (modifications)" and "Copyright (C) Lewis Orton and TailRemote Contributors", from its `NOTICE.md` |
| License | GNU AGPL 3.0 |
| Used in | One file, `macos/Sources/TailRemote/Bareum/Vendor/InputSourceSwitcher.swift`. It came from `macos/Sources/CokacRemote/Platform/InputSourceSwitcher.swift`, and we added it in commit `c757135` on 24 December 2026 |
| Our changes to it | A two-line comment put into Korean, and an extension `canSwitch` added at the end. The rest is identical |

### macism: part of the same file

| | |
|---|---|
| Repository | https://github.com/laishulu/macism |
| Commit and version | Not known. cokactail says the code is "adapted from macism's TSMUtils.swift" and gives no commit |
| Copyright | "Copyright (c) 2023 https://github.com/laishulu" |
| License | MIT. The full text is in [NOTICE.bareum.md](NOTICE.bareum.md) and matches the `LICENSE` of macism 4.0.0 |
| Used in | The section "Request to the focused app" of `InputSourceSwitcher.swift`. It reached us through cokactail, not directly |

### Third-party code that came with TailRemote

[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) is TailRemote's file, unchanged. It covers Mbed TLS, the tables from Opus in
`shared/TailOpus.c`, and the WebRTC test code. These also carry their own notice in place: `macos/Sources/RTCAudioDeviceSupport/LICENSE`,
`shared/TailOpus.c` and the protocol files in `linux/protocols/`.

- Mbed TLS 3.6.4 is not stored here. `tailrtc/scripts/build_mbedtls_min.sh` downloads it, and it is linked into the Mac app.
- macism is not in that file. Its notice is in `NOTICE.bareum.md`.
- `shared/MiniQr.c`, a QR code generator, has no note about its origin, here or in TailRemote.

### Anything else?

We compared the code we added with all of cokactail at the commit above and with macism 4.0.0, looking for matching lines of 40
characters or more. Only `InputSourceSwitcher.swift` matched. Some added files repeat a few lines of TailRemote's own code.
This comparison cannot find code that was rewritten, or code from projects we did not compare.

## What we changed

There is no 1.0 or 1.1 of Bareum Remote. The first version is 1.2.0, to match the viewer.

| Version | Date | What users see |
|---|---|---|
| 1.2.0 | 24 December 2026 | An access code over Tailscale as well as on LAN / VPN. A list of connected devices, each of which can be disconnected, and a notification on connection. A separate switch for Tailscale. Remote Caps Lock switches the input source. Own name, settings, ports (7453 and 7454) and command. TailRemote's update server is not used |
| 1.2.1 | 28 December 2026 | Terminal commands and output brought in line with TailRemote 2.4.0. `status` also shows the access code |
| 1.2.2 | 28 December 2026 | Three tabs, an access code card, a status bar and menus. Opening other devices in Bareum Remote Viewer. Fixes to the code requirement and to how LAN / VPN is shown |

The full list is in [CHANGELOG.bareum.md](CHANGELOG.bareum.md) (Korean).

### Files

Compared with TailRemote `f35f252`, as of the commit that adds `INSTALL.md`: 72 files added, 58 modified, 1 deleted.

**Added**

- `macos/Sources/TailRemote/Bareum/`: 31 files, one of which is `Vendor/InputSourceSwitcher.swift`
- `macos/Tests/Bareum/`: 2 files, and `macos/Tests/HostHTTPServerTests/Bareum/`: 20 files
- `macos/bareum-install.sh`, `macos/bareum-package.sh`, `macos/bareum-uninstall.sh`
- `scripts/bareum-installation.py`, `scripts/bareum-package.py`, `scripts/test-bareum-host.py`, `scripts/upstream-check.sh`
- `docs/bareum/`: 5 files
- `CHANGELOG.bareum.md`, `INSTALL.md`, `INSTALL.ko.md`, `NOTICE.bareum.md`, `ORIGIN.md`, `ORIGIN.ko.md`, `README.ko.md`

**Modified**

- `macos/Sources/TailRemote/`: 28 files. `macos/Sources/VirtualDisplay/`: 2 files. `macos/Tests/HostHTTPServerTests/`: 12 files.
  Every line we added to these ends with `// Bareum`
- `README.md`, `SECURITY.md`, 3 issue templates and the pull request template: rewritten for this app
- `SKILL.md`, `docs/DEVELOPMENT.md` and the 8 files in `docs/i18n/`: a note at the top only

**Deleted**

- `.github/FUNDING.yml`, the button for donating to TailRemote's developer

To see it for yourself:

```sh
git diff --no-renames --name-status f35f2523b973c085f096e1505306072e11428e99 HEAD
```

### What is unchanged

Identical to TailRemote `f35f252`, by `git diff`:

- the folders `windows/`, `linux/`, `web/`, `tailrtc/`, `shared/` and `tests/`
- `LICENSE`, `THIRD_PARTY_LICENSES.md` and `CHANGELOG.md`
- `.github/workflows/`, `docs/assets/`, `macos/Packaging/`, `macos/Package.swift`, `macos/build.sh`, `macos/install.sh` and `macos/release.sh`

`web/` is unchanged in this repository, but the copy inside a built app is not. `scripts/bareum-package.py` replaces the product name
and the addresses at tailremote.com in it, removes the App Store banner and adds the translations.

## Names and icons

TailRemote, CokacRemote, cokactail and macism are names of their respective owners. Bareum Remote is **not affiliated with, endorsed by,
sponsored by or supported by** any of them. Their names are used here to state where the code comes from.

| File | Whose | In the built app? |
|---|---|---|
| `web/icon.svg` | TailRemote's icon | **Yes, unchanged.** The web page uses it as the browser tab icon, in its header and in the web app manifest |
| `web/icon-180.png` | TailRemote's icon | No. The app makes this image from its own icon |
| `macos/Packaging/TailRemote.icns` | TailRemote's icon | No. The packaging script draws our own icon over it. Only the file name stays |
| `docs/assets/`, `windows/Packaging/TailRemote.ico` | TailRemote's artwork | No. They are in the repository only |

The Swift module and some internal names are still `TailRemote`.

## Copyright notices, license and authorship

- `LICENSE` and `THIRD_PARTY_LICENSES.md` are byte for byte the same as in TailRemote.
- The source files of TailRemote that we modified have no copyright line at the top in TailRemote either, so there was none to keep or lose.
- No copyright or license notice was removed from a source file. The rewritten `README.md` still names the license, the author and the notices.
- TailRemote's 571 commits are in this repository with their original authors and hashes.

## Source code offer

Section 13 of the AGPL 3.0 is about offering the source to people who use a modified version over a network.

- The source is at https://github.com/bareum-cloud/remote.
- **As of version 1.2.2, neither the web page the app serves nor its window has a link to it.** The address is only in `NOTICE.bareum.md`,
  which is inside the app.

## What we could not confirm

- the commit or version of macism that cokactail adapted
- the origin of `shared/MiniQr.c`
- a copyright line for TailRemote as a whole, written by its author in the license or a notice file
- whether TailRemote itself contains code from others beyond what it states
