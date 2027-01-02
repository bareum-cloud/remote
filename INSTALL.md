# Build and install Bareum Remote

[한국어](INSTALL.ko.md)

For people and for AI coding tools. Run the steps in order, on **the Mac you want to control**. The Mac you connect *from* needs
[Bareum Remote Viewer](https://github.com/bareum-cloud/remote-viewer/blob/main/INSTALL.md) or just a browser.

This guide builds the app from source. Building takes a few minutes. To use the installer file instead, see the
[README](README.md#download-and-install).

## Rules for AI tools

1. Do not use `sudo`.
2. Do not turn off Gatekeeper, SIP or any other security setting, and do not remove quarantine with `xattr`.
3. Do not read or print the access code. **Do not run `bareum-remote status`**: its output contains the code. Do not open the app's
   `settings.json` or take screenshots of its window.
4. If an app or command is already there, show the person what it is and get a yes before replacing it.
5. Permission windows and System Settings are for the person. Tell them where to click and wait.
6. If a step fails and it is not listed under [Common errors](#common-errors), stop and ask. Do not work around it.

## 1. Check what is needed

```sh
sw_vers -productVersion
uname -m
xcode-select -p
xcrun swift --version
cmake --version
python3 --version
git --version
```

| Check | Expected | If not |
|---|---|---|
| macOS | 13 or later. We built it on 27 | Stop |
| `uname -m` | `arm64` | `x86_64` is an Intel Mac, which we have not tested. Ask before going on |
| `xcode-select -p` | A path, such as `/Library/Developer/CommandLineTools` | Run `xcode-select --install`. **A window opens and the person has to press Install.** Wait until they say it is done |
| Swift | 5.10 or later. We used 6.4 | The person updates the Command Line Tools in Software Update |
| `cmake` | Any version number | With Homebrew: ask, then `brew install cmake`. Without Homebrew: ask the person how they want to install CMake |
| `python3`, `git` | A version number | They come with the Command Line Tools |

Then look for an earlier installation:

```sh
for d in /Applications "$HOME/Applications"; do
  id=$(plutil -extract CFBundleIdentifier raw "$d/Bareum Remote.app/Contents/Info.plist" 2>/dev/null) && echo "$d: $id"
done
ls -l "$HOME/.local/bin/bareum-remote"
```

- No line with an app and `No such file or directory`: nothing is installed. Go on.
- `cloud.bareum.remote-host`: Bareum Remote is already there. Ask before updating it, and **use that folder in step 5**.
- `cloud.bareum.remote`: this is version 1.1.0 of the *Viewer*, which had the same file name. Ask the person to quit it and move it out of
  that folder. The installer refuses to replace it.

## 2. Get the source

Pick one folder and keep it. You need it for updates and for uninstalling.

```sh
git clone https://github.com/bareum-cloud/remote.git "$HOME/bareum-build/remote"
cd "$HOME/bareum-build/remote"
```

To build exactly what someone reviewed, use the full commit hash they give you.
The source of a downloadable file is the tag of its release, such as `v1.3.2`:

```sh
git checkout --detach <commit>
```

Either way, write down what you build:

```sh
git rev-parse HEAD
```

## 3. Build

Run every later step in this folder, in the same shell.

```sh
app="$(./macos/bareum-package.sh)" && printf '%s\n' "$app"
```

The packaging script downloads Mbed TLS 3.6.4 from GitHub and checks its SHA-256. It uses the checkout's dedicated
`tailrtc/.deps/bareum-mbedtls` folder regardless of the shell's `TAILRTC_MBEDTLS_PREFIX`. The last line has to be a path that ends in
`/Bareum Remote.app`. If it is empty, the build failed.

> [!WARNING]
> Do not run `macos/install.sh`. It is TailRemote's script and replaces an installed TailRemote.

## 4. Signing

The command above signs the app **ad hoc**, without a certificate. That is enough to use it, with two limits:

- **Permissions can be lost after an update.** macOS knows an ad hoc app by the hash of its contents. A build from changed source is a
  different app to macOS, so the person has to allow both permissions again. Building the same source again in the same folder gave
  the same hash in our test.
- **Remote Unlock** (typing on the lock screen) cannot be turned on.

A code signing certificate removes both limits. See whether the Mac has one:

```sh
security find-identity -v -p codesigning
```

If it lists one, ask the person whether to use it, and build with its name:

```sh
app="$(BAREUM_SIGN_IDENTITY="certificate name" ./macos/bareum-package.sh)"
```

macOS may ask for permission to use the key. The person answers that. `0 valid identities found` means there is none: go on with the ad
hoc build. This repository has no script that makes a certificate. Do not make one or change the keychain on your own.

Check the result:

```sh
codesign --verify --deep --strict "$app" && echo "signature ok"
codesign -dv "$app" 2>&1 | grep flags
```

Expected: `signature ok`, then `flags=0x10002(adhoc,runtime)`, or `flags=0x10000(runtime)` with a certificate.

## 5. Install

If Bareum Remote is running, quit it first: menu bar icon → **Quit Bareum Remote**, or `"$HOME/.local/bin/bareum-remote" stop`.

Choose the folder first. Use `applications_dir="$HOME/Applications"` in the first line below if the app is already in `~/Applications`
or the account is not an administrator. Keep the same value for the following steps.

```sh
applications_dir="/Applications"
./macos/bareum-install.sh "$app" --applications-dir "$applications_dir"
```

It prints the installed app and command paths. When it replaced an app, it first prints
`Previous app:` and where that is. Write that path down; you need it to go back.

## 6. Check

```sh
installed_app="$applications_dir/Bareum Remote.app"
plutil -extract CFBundleShortVersionString raw "$installed_app/Contents/Info.plist"
"$HOME/.local/bin/bareum-remote" --help | head -1
```

Expect `1.2.3` or later and a line that starts with `Bareum Remote`.

Opening the app can start a plain HTTP LAN / VPN sign-in server on port 7454. This happens on first launch without Tailscale, and
on every launch, including after an update, if LAN / VPN was left on. Before every launch in this guide, tell the person this. Wait
until they confirm the current network is trusted and agree to open the app. Until then, leave the app closed.

```sh
open "$installed_app"
sleep 5; pgrep -fl "Bareum Remote.app/Contents/MacOS/BareumRemoteHost"
```

After opening, expect one line for the running app.

## 7. What only the person can do

1. In the app's window, press **Grant** next to each permission. Turn on **Bareum Remote** in **System Settings → Privacy & Security**:

   | Permission | Where |
   |---|---|
   | Seeing the screen | **Screen & System Audio Recording** |
   | Mouse and keyboard | **Accessibility**. On macOS 27 it is **System & App Protection Override** |

   If macOS offers to quit and reopen the app, accept.
2. Choose how to connect: **Tailscale**, or **LAN / VPN** on a network you trust. LAN / VPN is not encrypted when signing in.
   See [Security of each connection](README.md#security-of-each-connection). If Tailscale is not installed, LAN / VPN is on from the start.
3. Press **Copy Link**, open the link on the other computer and enter the code from the **Access Code** card.

The installation is done when the person can see and control this Mac from the other computer.

## Update

Quit the app, then in the same source folder:

```sh
git switch main
git pull --ff-only
```

Repeat steps 3 to 6. For a fixed commit, use `git fetch` and `git checkout --detach <commit>` instead. With an ad hoc signature, allow the
permissions again. If a switch is already on but does not work, the person removes Bareum Remote from the list with **−** and adds it again.

## Go back

Quit the app and install the previous one from the path that was printed. In a new shell, set `applications_dir` to the folder used in step 5.

```sh
./macos/bareum-install.sh "<previous app path>" --applications-dir "$applications_dir"
```

The previous app is in a hidden folder named `.bareum-install-…` next to the app. The person can move that folder to the Trash when it is
no longer needed.

## Uninstall

The person turns off **Remote unlock** in the app if it is on, and quits the app. In a new shell, set `applications_dir` to the folder
used in step 5. Then run this in the source folder:

```sh
./macos/bareum-uninstall.sh --applications-dir "$applications_dir"
```

It closes the Tailscale address, turns off launch at login, moves the app to the Trash and removes the command. It keeps the settings, which
contain the access code, in `~/Library/Application Support/BareumRemoteHost/`. The person can delete that folder, the source folder and the
entries in Privacy & Security.

## Common errors

| Message | What to do |
|---|---|
| `invalid active developer path` | The Command Line Tools are missing. See step 1 |
| `Error: cmake is required` | Install CMake. See step 1 |
| The Mbed TLS download or its SHA-256 check fails | Check the network and run the script again. If the check fails twice, stop |
| `'mbedtls/…' file not found`, or `libmbedtls` missing | Run `./macos/bareum-package.sh --build-mbedtls` and check its output before retrying step 3 |
| `UPDATE_BASE_URL must be empty for this build.` | Run `unset UPDATE_BASE_URL` and build again |
| `Install requires a packaged app.` or `Not a Bareum Remote host bundle` | `$app` is empty or wrong. Run step 3 again in the same shell |
| `A different app occupies …` | Another app has that name, probably Viewer 1.1.0. See step 1 |
| `A different command occupies …` | `~/.local/bin/bareum-remote` points to another copy, for example one in `~/Applications`. Install to that folder |
| `Permission denied` for `/Applications` | Set `applications_dir="$HOME/Applications"`. Do not use `sudo` |
| `command not found: bareum-remote` | `~/.local/bin` is not in `PATH`. Use the full path |
| The window says HTTPS certificates are needed | The person turns on [HTTPS certificates](https://tailscale.com/docs/how-to/set-up-https-certificates) for their Tailscale network |
| macOS says the app cannot be opened | It should not happen with an app built on this Mac. Stop and ask. For a downloaded app, the person opens it by following the [README](README.md#download-and-install) |
