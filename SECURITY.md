# Security

This page is about Bareum Remote, the Mac app in this repository. It is a modified version of TailRemote and is not
affiliated with it.

## Report a problem

Please do not open a public issue for a security problem. Use GitHub's private report instead:

**[Report a vulnerability](https://github.com/bareum-cloud/remote/security/advisories/new)**
(the repository's **Security** tab → **Report a vulnerability**)

Only you and the maintainers can see it. Please include:

- the app version (app menu → **About Bareum Remote**) and the macOS version
- how you connected (Tailscale or LAN / VPN), and with what (Bareum Remote Viewer or which browser)
- what happens, and the steps to make it happen

Leave out access codes, passwords, cookies and real host names. The output of `bareum-remote status` contains the access code, so do
not paste it as it is. Do not attach memory dumps.

이 문서의 신고는 한국어로 쓰셔도 됩니다.

## Supported versions

Fixes go into the latest version only. The app does not check for updates, so a fix reaches you when you download the new release or build the new source.

The unsigned Windows test build shares TailRemote's settings and service. App updates are disabled.
The Windows test build and unchanged Linux code are outside Mac support.

If the problem is also in [TailRemote](https://github.com/LewisOrton/tailremote) itself, please report it to that project too, in
the way it describes there.

## How access works

- **Tailscale (port 7453).** The app publishes an HTTPS address inside your Tailscale network with Tailscale Serve. It refuses to do so
  while Tailscale Funnel makes that port public. The access code is required by default.
- **LAN / VPN (port 7454).** Sign-in and connection setup use plain HTTP. The access code is always required.
- **Access code.** Six characters from a set of 32. The app counts failed sign-ins in a rolling 60-second window, separately by
  connection type and IP address. Five failures block further code checks. Three failures from sign-in links block further link attempts
  within that same window. A successful sign-in clears the failure record. When the table is full, new peers share a limit.
- **Sign-in cookie.** It holds a value derived from the code, not the code itself, and lasts up to 30 days. A new code makes it invalid.
- **Screen, sound and input** use WebRTC encryption on both paths.
- **Remote Unlock** uses a small background service on this Mac. It accepts input only from the signed app and needs a build signed with a
  certificate.
- The app has no telemetry and, as built by `macos/bareum-package.sh`, no update check.

## What belongs here

- reaching the screen, input, clipboard or files without the access code while the code is required
- a session that stays open after a new code is made or the device is disconnected
- getting past the limit on wrong codes
- the access code appearing in a log, or being sent to a remote computer
- another program on this Mac using the Remote Unlock service

## Known limits

These are known and described in the [README](README.md):

- On LAN / VPN, someone on the same network can read the code or the cookie, or alter the connection setup. Use it only on a network
  you trust or inside a VPN, and never open the port to the internet.
- With the code turned off for Tailscale, every device that can reach this Mac on your Tailscale network can control it.
- Someone who has signed in can do what a person at this Mac can do, including copying files.
- After a crash, the Tailscale address can stay registered until the app starts again or you run `bareum-remote unpublish`.
