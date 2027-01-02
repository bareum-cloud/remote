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
| Commit | [`28e6ea60d7825843161a8447ddccc0a96d4c4b8b`](https://github.com/LewisOrton/tailremote/commit/28e6ea60d7825843161a8447ddccc0a96d4c4b8b), 27 December 2026 05:35 (Korean time) |
| Version | Tag `v2.5.1` |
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

[THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md) comes unchanged from TailRemote and covers Mbed TLS and the Opus tables in `shared/TailOpus.c`. That source file and the protocol files in `linux/protocols/` also carry notices.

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
| 1.2.3 | 29 December 2026 | Bareum artwork across the app bundle, source links in the web and Mac interfaces, bundled third-party notices, and checks for macOS builds |
| 1.3.0 | 29 December 2026 | Merged TailRemote 2.5.1, preserved input order and unreadable settings, and added a web sign-in limit message. The terminal keeps the 2.4.0 format |
| 1.3.1 | 2 January 2027 | Builds downloadable installers. Closes the file when a download from the Mac is cut off. The experimental Windows build carries the source link, the notice of changes and an unofficial label |
| 1.3.2 | 2 January 2027 | Fixes files downloaded from the Mac app being cut short at the end. 1.3.1 was not released; its changes are included in 1.3.2 |

The full list is in [CHANGELOG.bareum.md](CHANGELOG.bareum.md) (Korean).

### Files

The list covers Bareum Remote 1.3.2 and the experimental Windows build based on TailRemote `28e6ea6`.

**Added**

- `macos/Sources/TailRemote/Bareum/`, including `Vendor/InputSourceSwitcher.swift` and the source offer in the About panel
- `macos/Tests/Bareum/` and `macos/Tests/HostHTTPServerTests/Bareum/`
- `macos/Packaging/BareumSourceURL.txt`
- `macos/bareum-install.sh`, `macos/bareum-package.sh`, `macos/bareum-uninstall.sh`
- `scripts/bareum-installation.py`, `scripts/bareum-package.py`, `scripts/test-bareum-host.py`, `scripts/upstream-check.sh`
- `scripts/bareum_artwork.py`, `scripts/bareum_source_offer.py`, `scripts/bareum-source.css` and `scripts/test-bareum-package.py`
- `scripts/bareum-ctest.sh`, `scripts/bareum-dmg.sh`, `scripts/bareum-release-check.sh` and `docs/releases/`
- `docs/bareum/` includes the [Windows test and rollback notes](docs/bareum/windows.md).
- `.github/workflows/bareum-windows.yml` adapts the upstream Windows build for manual runs and releases.
- `windows/Bareum.cmake`, `Bareum*.h` under `windows/host/` and `windows/tests/test_bareum_*.cpp`
- `CHANGELOG.bareum.md`, `INSTALL.md`, `INSTALL.ko.md`, `NOTICE.bareum.md`, `ORIGIN.md`, `ORIGIN.ko.md`, `README.ko.md`

**Modified**

- The Windows host and panel change secure desktop capture and disable application updates. The Windows build
  scripts, version resource and installer label it as an unofficial test build, and the package carries the notice of changes and the source link. [Changed lines](docs/bareum/원본-고친-줄.tsv) lists each modified file.

- `macos/Sources/TailRemote/`: 30 files. `macos/Sources/VirtualDisplay/`: 2 files. `macos/Tests/HostHTTPServerTests/`: 11 files.
  Every line we added to these ends with `// Bareum`
- `web/panels.js` distinguishes the attempt limit from a connection failure after sign-in.
- `README.md`, `SECURITY.md`, 3 issue templates and the pull request template: rewritten for this app
- `SKILL.md`, `docs/DEVELOPMENT.md` and the 8 files in `docs/i18n/`: a note at the top only
- `macos/build.sh` can defer web minification so the Bareum packager can add the source links before bundling JavaScript.
- `scripts/minify-web.py` can keep the local translation files in the bundle.
- `.github/workflows/ci-checks.yml` runs the TailRTC C tests with ASan and UBSan and verifies a Bareum Remote macOS bundle.
- `tests/macos/test_release_contract.py` checks the current Bareum bundle step as well as the inherited release script.

**Deleted**

- `.github/FUNDING.yml`, the button for donating to TailRemote's developer
- `.github/workflows/close-prs.yml`, which commented on and closed external PRs under the TailRemote name
- `.github/workflows/build-windows.yml`, which built TailRemote artifacts. `.github/workflows/release.yml` did too; it is now a new workflow
  that makes the releases of Bareum Remote

To see it for yourself:

```sh
git diff --no-renames --name-status 28e6ea60d7825843161a8447ddccc0a96d4c4b8b HEAD
```

### What is unchanged

Identical to TailRemote `28e6ea6`, by `git diff`:

- the folders `linux/`, `tailrtc/` and `shared/`
- `LICENSE`, `THIRD_PARTY_LICENSES.md` and `CHANGELOG.md`
- `docs/assets/`, the original files in `macos/Packaging/`, `macos/Package.swift`, `macos/install.sh` and `macos/release.sh`

`scripts/bareum-package.py` replaces the product name, TailRemote URLs and icons in the bundled copy of `web/`, removes the
App Store banner, and adds the source offer before minification. It keeps the updated translation files in that copy.

## Names and icons

TailRemote, CokacRemote, cokactail and macism are names of their respective owners. Bareum Remote is **not affiliated with, endorsed by,
sponsored by or supported by** any of them. Their names are used here to state where the code comes from.

| File | Whose | In the built app? |
|---|---|---|
| `web/icon.svg` | TailRemote's icon | Replaced by Bareum Remote's artwork for the browser tab, connection card and web app manifest |
| `web/icon-180.png` | TailRemote's icon | Replaced by a 180 × 180 PNG of Bareum Remote's artwork for the web app manifest and Apple touch icon |
| `macos/Packaging/TailRemote.icns` | TailRemote's icon | No. The packaging script draws our own icon over it. Only the file name stays |
| Mac menu bar icon | Drawn from TailRemote's logo in the original app | The app uses a monochrome version of Bareum Remote's artwork |
| `docs/assets/`, `windows/Packaging/TailRemote.ico` | TailRemote's artwork | The Windows build uses the original Windows icon |

The Swift module and some internal names are still `TailRemote`.
Packaging checks SHA-256 hashes for the original artwork and verifies the bundled icons, web app manifest and startup screen references.

## Copyright notices, license and authorship

- `LICENSE` and `THIRD_PARTY_LICENSES.md` are byte for byte the same as in TailRemote.
- The app bundle includes `LICENSE`, `NOTICE.bareum.md` and `THIRD_PARTY_LICENSES.md`. The notice carries the full Apache
  License 2.0 text for the statically linked Mbed TLS library.
- The source files of TailRemote that we modified have no copyright line at the top in TailRemote either, so there was none to keep or lose.
- No copyright or license notice was removed from a source file. The rewritten `README.md` still names the license, the author and the notices.
- This repository retains all 705 commits through TailRemote 2.5.1 with their original authors and hashes.

## Source code offer

Section 13 of the AGPL 3.0 is about offering the source to people who use a modified version over a network.

- The source is at https://github.com/bareum-cloud/remote.
- Starting with 1.2.3, **Source code · AGPL-3.0** is available in English and Korean on the web sign-in screen, in the stream settings
  after connecting and in About Bareum Remote. The web links suppress the referrer and open separately from the remote session.
- If you build a modified version, set `macos/Packaging/BareumSourceURL.txt` to the HTTPS address for that version's source code.
  Packaging fails if the URL is empty or invalid.

## What we could not confirm

- the commit or version of macism that cokactail adapted
- the origin of `shared/MiniQr.c`
- a copyright line for TailRemote as a whole, written by its author in the license or a notice file
- whether TailRemote itself contains code from others beyond what it states
