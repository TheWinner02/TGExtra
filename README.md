# TGExtraFE
A simple Telegram iOS Tweak.

To Open Tweak menu : Longpress screen with 3 finger (if no flex injected) of 4 fingers.

## Screenshots

![Screenshot 1](Screenshots/1.png)
![Screenshot 2](Screenshots/2.png)

## Features

- Disable Ads
- Ghost Mode
- No Read Receipt for messages and Stories
- Allow saving Protected Content (compatibility depends on the Telegram build)
- Keep messages visible when they are deleted by the sender
- Open disappearing media without starting the server-side deletion timer
- Disable screenshot notifications and protected-screen overlays
- Confirm before starting audio and video calls


## Sideload package

TGExtraFE keeps local copies of [SideloadFix](https://github.com/TheWinner02/SideloadFix/releases/tag/release) and [NSEFix](https://github.com/TheWinner02/NSEFix/releases/tag/release) in `vendor/sideload`. Build with `TGEXTRAFE_SIDELOAD_PACKAGE=1` to verify their SHA-256 checksums and include them under `Library/Application Support/TGExtraFE/Sideload` in the DEB. The IPA workflow uses this option and takes both libraries from the package. For local IPA preparation, extract the three dylibs from the DEB and include all three in the app before signing. Keep the existing extension patch step for clients that use it.

## Ubuntu workflows

**Build TGExtraFE DEB (Linux)** builds arm64 rootful, rootless and RootHide packages. **Build and Patch IPA (Linux)** takes the HTTPS URL of a decrypted arm64 IPA, builds the sideload DEB and uploads a patched IPA for signing. Both run on Ubuntu 24.04. Use the macOS workflows for arm64e builds and release publication.

The DEB keeps the package identifier `com.choco.tg` for upgrades. On the first launch after upgrading in the same app container, the tweak copies existing preferences and retained-message records to the new keys. For sideloading, start with an IPA that has no existing copy of the tweak and keep the installed app’s bundle identifier to retain its data.

## Disclaimer

This project is an **independent modification (tweak)** for the Telegram app. I am **not affiliated, associated, authorized, endorsed by, or in any way officially connected with Telegram Messenger LLP**, or any of its subsidiaries or affiliates.

This tweak is created solely for **personal and educational purposes**. Use it at your own risk.

**I do not take any responsibility for any issues, damages, or consequences** resulting from the use or misuse of this tweak. If something breaks, it's not my problem.
