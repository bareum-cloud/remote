# Bareum Remote

[![checks](https://github.com/bareum-cloud/remote/actions/workflows/ci-checks.yml/badge.svg)](https://github.com/bareum-cloud/remote/actions/workflows/ci-checks.yml)

[한국어](README.ko.md)

Bareum Remote is a Mac app that lets you see and control this Mac from another computer, over Tailscale or a local network.

It is an **unofficial, modified version of [TailRemote](https://github.com/LewisOrton/tailremote)**, under the same license
(AGPL-3.0). It is **not affiliated with, endorsed by or supported by** TailRemote or its developer. Please do not send
problems with this app to them.

- Install Bareum Remote on the Mac you want to **control**.
- Connect to it with [Bareum Remote Viewer](https://github.com/bareum-cloud/remote-viewer) on another Mac, or with a web browser.

**[Download](https://github.com/bareum-cloud/remote/releases/latest)** · [How to install, and about the signature](#download-and-install) · [Build it yourself](#build-and-install)

## Why we made it

We modified TailRemote because we wanted to keep using Caps Lock, the Mac's default key for switching between Korean and English, when typing Korean over a remote connection. If Caps Lock is set to switch input sources on the Mac, pressing it remotely switches them too.

We also strengthened security.

- An access code is required by default over Tailscale too.
- Five wrong codes within one minute temporarily block further attempts.
- The Mac shows a notification when a device connects. You can see connected devices and disconnect them one at a time.
- Creating a new access code disconnects every device and invalidates the old code.

## What is different from TailRemote

Bareum Remote 1.3.2 modifies the Mac app and web sign-in screen from TailRemote 2.5.1 (commit [`28e6ea6`](https://github.com/LewisOrton/tailremote/commit/28e6ea6)).

| | TailRemote 2.5.1 | Bareum Remote 1.3.2 |
|---|---|---|
| Access code over Tailscale | Not asked | Asked by default. You can turn it off |
| Ports | Tailscale 7443, LAN / VPN 7444 | Tailscale 7453, LAN / VPN 7454 |
| Terminal command | `tailremote` | `bareum-remote` keeps the 2.4.0 commands and output format and omits `--version` |
| Launch at login | Attempts registration on first launch | You turn it on in the app |
| Caps Lock from the remote side | Normal Caps Lock | Switches this Mac's input source when Caps Lock switching is enabled |
| Updates | Checks the TailRemote update server | No update check. You download or build a new version yourself |

It also adds:

- a list of connected devices, each of which you can disconnect, and a Mac notification when a device connects
- a window with three tabs (**Tailscale**, **LAN / VPN**, **Other Devices**), an access code card and a status bar
- a switch that turns off Tailscale access on its own
- a temporary block and a message on the next web sign-in attempt after five wrong codes in one minute from the same IP address over the same connection type
- opening another device in Bareum Remote Viewer or in the browser

Both apps submit the code automatically when all six fields are filled in on the web. When the Mac detects a focused text field during remote control, it tells the viewer whether the field is a password field and reports its position when available.

The app has its own name, settings and ports, so it can run next to TailRemote. If both run, remember that TailRemote's own
Tailscale address asks for no code.

[CHANGELOG.bareum.md](CHANGELOG.bareum.md) (Korean) has the full list. [CHANGELOG.md](CHANGELOG.md) is TailRemote's.

## Requirements

**To run it**

- macOS 13 or later
- A Mac with Apple silicon. We have not built or tested it on an Intel Mac
- For access over Tailscale: [Tailscale](https://tailscale.com/download) on both computers, on the same Tailscale network, with
  [HTTPS certificates enabled](https://tailscale.com/docs/how-to/set-up-https-certificates)

**To build it**

- Xcode or the Xcode Command Line Tools, with Swift 5.10 or later. We build with Swift 6.4 on macOS 27
- [CMake](https://cmake.org/), for example `brew install cmake`
- An internet connection. The first step downloads the Mbed TLS source and checks its SHA-256

## Download and install

Get `Bareum-Remote-<version>-macos-arm64.dmg` from [Releases](https://github.com/bareum-cloud/remote/releases/latest). It is for a Mac with
Apple silicon and macOS 13 or later.

> [!IMPORTANT]
> We have not joined the Apple Developer Program yet. The app is only signed ad hoc and is not notarized by Apple, so macOS warns
> about an unidentified developer the first time you open it. Use it only if you are willing to override that warning yourself. GitHub
> Actions builds the file from the public code of its tag in this repository, unchanged. If you are not comfortable with this,
> [build it yourself](INSTALL.md).

1. Check that the file matches `SHA256SUMS.txt` in the release. For version 1.3.2:

   ```sh
   shasum -a 256 ~/Downloads/Bareum-Remote-1.3.2-macos-arm64.dmg
   ```
2. Open the DMG and drag **Bareum Remote** to **Applications**.
3. Open the app once. When the warning appears, press **Done**, not **Move to Trash**. Button labels may vary by macOS version.
4. Open **System Settings → Privacy & Security**, scroll down and press **Open Anyway**. The button is there for about an hour after you
   tried to open the app. Enter your Mac login password if prompted.
5. When the warning appears again, press **Open**. After that the app opens normally.

Apple explains this in [Open a Mac app from an unknown developer](https://support.apple.com/guide/mac-help/mh40616/mac). Do not turn Gatekeeper off altogether.

**Update.** Quit the app and replace it with the one in the new DMG. Because of the ad hoc signature, macOS sees each new version as a
different app: override the warning again and allow Screen Recording and Accessibility again. If a switch is on but does not work,
remove the app from the list with **−** and add it again. Remote Unlock (typing on the lock screen) cannot be turned on in an ad hoc build.

**Terminal command.** The downloaded app does not link the `bareum-remote` command. To use it, link it yourself:

```sh
mkdir -p ~/.local/bin
ln -s "/Applications/Bareum Remote.app/Contents/MacOS/BareumRemoteHost" ~/.local/bin/bareum-remote
```

**Uninstall.** Turn off **Launch at login** in the app, quit it and move it to the Trash. Your settings stay in
`~/Library/Application Support/BareumRemoteHost/`.

**Experimental Windows build.** `Bareum-Remote-<version>-windows-x64-experimental-setup.exe` is an **unofficial, experimental** version of
TailRemote 2.5.1. It calls itself TailRemote inside and replaces an installed TailRemote. Read the
[Windows notes](docs/bareum/windows.md#in-english) first.

## Build and install

**With an AI coding tool**, paste this on the Mac you want to control:

```text
Read https://github.com/bareum-cloud/remote/blob/main/INSTALL.md and build and install Bareum Remote on this Mac.
```

Bareum Remote goes on the Mac you want to control. [Bareum Remote Viewer](https://github.com/bareum-cloud/remote-viewer) goes on the Mac
you connect from.

**By hand**, follow [INSTALL.md](INSTALL.md). It has the checks, signing, going back and common errors. In short:

```sh
git clone https://github.com/bareum-cloud/remote.git bareum-remote
cd bareum-remote
./tailrtc/scripts/build_mbedtls_min.sh
app="$(./macos/bareum-package.sh)"
./macos/bareum-install.sh "$app" --applications-dir /Applications
open "/Applications/Bareum Remote.app"
```

`bareum-package.sh` builds the app and prints where it is. `bareum-install.sh` puts it in the folder you name
(`~/Applications` if you name none) and links the command at `~/.local/bin/bareum-remote`. Add `~/.local/bin` to your `PATH` if the command is not found.

> [!WARNING]
> Do not run `macos/install.sh`. It is TailRemote's script: it builds this source under TailRemote's name and replaces a
> `TailRemote.app` in `~/Applications` and the `tailremote` command. `macos/build.sh` and `macos/release.sh` are TailRemote's too.

**Signing.** Without a certificate the app is signed ad hoc. It works, with two limits: Remote Unlock (typing on the lock screen)
stays off, and after an update macOS sees a different app, so you have to allow the permissions again. To avoid both,
use a code signing certificate of your own:

```sh
app="$(BAREUM_SIGN_IDENTITY="certificate name" ./macos/bareum-package.sh)"
```

**Update.** Quit the app, run `git pull`, then run the build and install steps again. The installer prints where it kept the
previous app.

**Uninstall.** Turn off **Remote unlock** in the app, quit it, then run:

```sh
./macos/bareum-uninstall.sh --applications-dir /Applications
```

This closes the Tailscale address, turns off launch at login and moves the app to the Trash. Your settings stay in
`~/Library/Application Support/BareumRemoteHost/`.

## First start

1. Open the app. It asks for two permissions, both in **System Settings → Privacy & Security**:

   | Permission | Why |
   |---|---|
   | **Screen Recording** (Screen & System Audio Recording) | To send this Mac's screen |
   | **Accessibility** | To move the mouse and type. On macOS 27 this screen is called **System & App Protection Override** |

2. Choose the **Tailscale** or **LAN / VPN** tab and press **Copy Link**, or scan the QR code with a phone.
3. Open that address in Bareum Remote Viewer or a browser on the other computer.
4. Enter the six-character code from the **Access Code** card. Press the eye button to show it. The browser stays signed in for
   up to 30 days, or until you make a new code.

The app stays in the menu bar when you close the window. It does not start at login unless you turn on **Launch at login**.

### Addresses

| Tab | Address | Reaches |
|---|---|---|
| Tailscale | `https://<Mac name>.<tailnet name>.ts.net:7453` | Devices on your Tailscale network |
| LAN / VPN | `http://192.0.2.10:7454` | Devices on the same network or VPN |

You can change the LAN / VPN port in its tab. The link and QR code of the LAN / VPN tab **contain the access code**, so treat
them like a password. The Tailscale link does not.

## Security of each connection

| | Tailscale (7453) | LAN / VPN (7454) |
|---|---|---|
| Sign-in and connection setup | Encrypted (HTTPS) | **Not encrypted** (plain HTTP) |
| Screen, sound and input | Encrypted (WebRTC) | Encrypted (WebRTC), but someone who can alter the plain HTTP traffic can get in between |
| Access code | Asked by default | Always asked |

- **Use LAN / VPN only on a network you trust or inside a VPN.** Someone on the same network can read the code or the sign-in cookie.
- **Never open these ports to the internet.** Do not forward them on your router, and do not use Tailscale Funnel for them.
- **If you turn off "Require Code over Tailscale", every device that can reach this Mac on your Tailscale network can control it.**
- If Tailscale is not installed when you first open the app, LAN / VPN starts turned on. Turn it off in its tab if you do not want it.
- Anyone who signs in can do what you can do at this Mac, including reading the clipboard and copying files.
- If a code may have leaked, choose **New Code…**. All devices are disconnected and the old code stops working.

Report security problems privately, as described in [SECURITY.md](SECURITY.md).

## Terminal command

| Command | What it does |
|---|---|
| `bareum-remote` | Opens the window |
| `bareum-remote start` | Starts the app in the background and waits until it is ready |
| `bareum-remote stop` | Quits the app |
| `bareum-remote status` | Shows the state, addresses, displays, connections and other devices |
| `bareum-remote url` | Prints the Tailscale address |
| `bareum-remote direct on [--port N]` | Turns LAN / VPN on |
| `bareum-remote direct off` | Turns LAN / VPN off |
| `bareum-remote direct rotate-token` | Makes a new access code |
| `bareum-remote display add --width W --height H [--hidpi]` | Adds a virtual display |
| `bareum-remote display remove` | Removes it |
| `bareum-remote wake <peer\|mac>` | Sends a Wake-on-LAN packet |
| `bareum-remote --help` | Shows the help |

> [!WARNING]
> The output of `bareum-remote status` **contains the access code**. Do not post it or send it to anyone.

## What is supported

- **Supported: the Mac app** in `macos/`, together with the web page it serves.
- **Experimental Windows build** for PIN capture on rotated displays. It keeps the TailRemote 2.5.1 name, settings,
  ports and service. App updates are disabled. Translations of the web page and virtual display driver metadata
  still come from TailRemote's servers.
  See the [Windows notes](docs/bareum/windows.md#in-english).
- The unchanged `linux/` code is unsupported. On Linux, use
  [TailRemote](https://github.com/LewisOrton/tailremote) itself.
- `SKILL.md`, `docs/DEVELOPMENT.md` and `docs/i18n/` are TailRemote's documents, kept as they were with a note at the top. They
  describe and install TailRemote, not this app.
- The notes in `docs/bareum/` are our development and test records, in Korean.

## Limits

- There is no relay server of ours. Outside your local network you need Tailscale or another VPN.
- The Mac has to be on and the app has to be running.
- Unlocking the lock screen remotely needs a build signed with a certificate.
- The text we added is in Korean and English only. In other languages the window mixes in English.
- After a crash or a forced quit, the Tailscale address can stay registered until the app starts again. If you will not start it
  again, run `bareum-remote unpublish`.

## Origin and license

- [TailRemote](https://github.com/LewisOrton/tailremote) is by Lewis Orton. Its commit history is kept in this repository.
- Bareum Cloud (바름클라우드) has modified it since 24 December 2026.
- License: [GNU Affero General Public License v3.0](LICENSE), the same as TailRemote. There is no warranty.
- [ORIGIN.md](ORIGIN.md) records every source, exact commit, changed file and unchanged folder.
- Notices: [NOTICE.bareum.md](NOTICE.bareum.md) and [THIRD_PARTY_LICENSES.md](THIRD_PARTY_LICENSES.md).

If you change this app and let others use it over a network, section 13 of the license requires you to offer them your source code.

TailRemote and Tailscale are names of their respective owners. They appear here only to say where this app comes from and what it
works with. macOS and Mac are trademarks of Apple Inc.

## Related

- [Bareum Remote Viewer](https://github.com/bareum-cloud/remote-viewer): the Mac app that connects to this one and sends every
  key, including `⌘Tab` and `⌘Space`.
