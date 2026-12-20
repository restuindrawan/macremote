# MacRemote

[![Build](https://github.com/restuindrawan/macremote/actions/workflows/build.yml/badge.svg)](https://github.com/restuindrawan/macremote/actions/workflows/build.yml)

Control your Mac from your iPhone over local Wi-Fi. No account, no cloud.

- **MacRemote** for iPhone (iOS 26.1+): a D-pad, trackpad, media controls, and keyboard.
- **MacRemote Companion** for Mac (macOS 26+): a menu bar app that your iPhone pairs with.

## Features

- **Navigate:** a D-pad, plus Back, Home, and Esc.
- **Trackpad:** click, right-click, scroll, and drag.
- **Media:** what's playing, playback controls, volume, and an app launcher.
- **Keyboard:** live typing, special keys, shortcuts, and sleep.
- **Security:** you approve pairing on the Mac, and every connection is encrypted.

## Install

**Download** the Mac companion and the iPhone app from the [latest release](https://github.com/restuindrawan/macremote/releases/latest). Its notes explain how to open them.

**Or build from source** with Xcode 26 or later and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`):

1. In `project.yml`, set `DEVELOPMENT_TEAM` to your team ID, and replace the `dev.restubuilds` bundle ID prefix with your own. A free Personal Team works.
2. Run `xcodegen generate`.
3. Run `scripts/install-mac.sh` to install the companion in `/Applications`.
4. Connect and unlock your iPhone, then run `scripts/install-ios.sh`.

With a Personal Team, trust the app on your iPhone in **Settings → General → VPN & Device Management**, and run `scripts/install-ios.sh` again every 7 days.

## Pair

1. On the iPhone, choose your Mac. Check that both devices show the same code, then click **Pair** on the Mac.
2. Follow the card in the MacRemote menu to allow keyboard and pointer control.

## Docs

- [Development](docs/development.md): repository layout, commands, and tests
- [Architecture](docs/architecture.md), [Protocol](docs/protocol.md), and [Security](docs/security.md)
- [Permissions](docs/permissions.md): what macOS and iOS ask for, and why
- [Changelog](CHANGELOG.md)

## License

MIT. See [LICENSE](LICENSE).
