# MacRemote

Control a Mac from your iPhone over local Wi-Fi: no account, no cloud, and no extra remote, keyboard, or mouse.

- **MacRemote** (iOS 26.1+): a Liquid Glass remote with Navigate, Trackpad, Media, and Keyboard tabs, in portrait and landscape.
- **MacRemote Companion** (macOS 26+): a menu bar app that the iPhone discovers, pairs with, and controls.

See [docs/product-plan.md](docs/product-plan.md) for the product plan.

## What works

| Area | Status |
| --- | --- |
| Bonjour discovery, plus connecting by address as a fallback | ✅ |
| Pairing: a code shown on both devices, approved on the Mac | ✅ |
| Mutual authentication and encryption on every connection | ✅ |
| D-pad with hold-to-repeat, Select, Back, Home, Esc | ✅ |
| Play/Pause, Next, Previous, sent to the app whose title the iPhone shows: Music, TV, Spotify, VLC, QuickTime, or YouTube in a browser | ✅ |
| What's playing, with the app's icon (opt-in, through AppleScript) | ✅ |
| Volume slider, steps, and mute through Core Audio, with the on-screen HUD when allowed | ✅ |
| Trackpad: move, tap/double-tap/right-click, two-finger scroll, hold-to-drag with drag lock | ✅ |
| Live typing, Send Text, special keys, shortcuts | ✅ |
| App launcher with icons, Sleep Display, Sleep Mac (with confirmation) | ✅ |
| Auto-reconnect: backoff, heartbeat, network-change and foreground triggers | ✅ |
| Menu bar: status, paired devices with Remove, Open at Login, permission setup | ✅ |

## Repository layout

```text
apps/
  MacRemote-iOS/        iPhone app (SwiftUI)
  MacRemote-macOS/      Menu bar companion (SwiftUI + AppKit)
  Shared/               App icon (Icon Composer), shared by both apps
packages/
  MacRemoteProtocol/    Shared Swift package
    MacRemoteProtocol   Messages, pairing, authentication, encryption, validation
    MacRemoteCore       Network.framework transport and Keychain storage
    Tests/              Protocol, security, and transport tests
tests/
  MacRemoteUITests/     Live end-to-end smoke test (opt-in)
docs/                   Architecture, protocol, security, permissions
scripts/                Icon generator (`swift scripts/generate-icons.swift`), install scripts
project.yml             XcodeGen project definition
```

## Build and run

Requirements: Xcode 26 or later (built with Xcode 27.2), and [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).

```sh
xcodegen generate          # regenerate MacRemote.xcodeproj after editing project.yml
open MacRemote.xcodeproj
```

1. Run the **MacRemoteCompanion** scheme. A remote icon appears in the menu bar.
2. Run the **MacRemote** scheme on your iPhone (or a simulator) on the same Wi-Fi network.
3. On the iPhone, tap your Mac under **Nearby**. Check that both devices show the same code, then click **Pair** on the Mac.
4. Allow keyboard and pointer control by following the card in the MacRemote menu. On macOS 27.3 and later, go to **Privacy & Security → System & App Protection Override**, click **+**, and add MacRemote Companion. Earlier versions use **Privacy & Security → Accessibility**. Navigation, typing, the trackpad, and media keys need this. Volume, app launching, and sleep work without it. See [docs/permissions.md](docs/permissions.md).

Signing uses the team in `project.yml` (`DEVELOPMENT_TEAM`); change it to your own team ID, and the `dev.restubuilds` bundle ID prefix to one you own. Installing on an iPhone needs your Apple ID signed in under Xcode → Settings → Accounts. With a free Personal Team, the first launch needs Settings → General → VPN & Device Management → Trust on the phone, and builds expire after 7 days; run `scripts/install-ios.sh` again to renew. Run the companion from `/Applications` (`scripts/install-mac.sh`) so Spotlight finds it and Open at Login keeps working; Spotlight doesn't index the `.build` folder. Keep the companion signed with a real team: macOS pins the keyboard and pointer permission and Keychain access to the code signature, so ad-hoc builds lose both on every rebuild.

### Command line

```sh
# Protocol, security, and transport tests
cd packages/MacRemoteProtocol && swift test

# Build both apps
xcodebuild -scheme MacRemoteCompanion -destination 'platform=macOS' build
xcodebuild -scheme MacRemote -destination 'platform=iOS Simulator,name=iPhone 18 Pro Max' build

# Build the companion, install it in /Applications, and open it
scripts/install-mac.sh

# Build, install, and launch on a connected, unlocked iPhone
scripts/install-ios.sh

# Live end-to-end test: needs the companion running and someone to click Pair on the Mac
TEST_RUNNER_MACREMOTE_LIVE=1 xcodebuild test -scheme MacRemote \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro Max'
```

## Docs

- [Architecture](docs/architecture.md): components, connection lifecycle, design decisions
- [Protocol](docs/protocol.md): message formats, commands, events, error codes
- [Security](docs/security.md): pairing, authentication, encryption, threat model
- [Permissions](docs/permissions.md): what macOS and iOS ask for, and why
- [Changelog](CHANGELOG.md): what changed in each release

## License

MIT. See [LICENSE](LICENSE).
