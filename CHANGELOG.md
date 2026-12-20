# Changelog

All notable changes to MacRemote are listed here. The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and versions follow [Semantic Versioning](https://semver.org/).

## [1.0.0] - 2026-12-20

The first release: control a Mac from an iPhone over local Wi-Fi, with no account and no cloud.

### iPhone app

- **Navigate:** a D-pad with hold-to-repeat arrows and OK, plus Back, Home, and Esc.
- **Trackpad:** the pointer follows your finger from the first touch.
  - Tap to click, tap again quickly to double- or triple-click, and tap with two fingers to right-click.
  - Drag two fingers to scroll, with optional natural scrolling.
  - Touch and hold to drag, with drag lock: lift your finger and touch again to keep dragging across several swipes.
  - Adjustable pointer speed, with extra horizontal speed in portrait.
- **Media:**
  - What's playing on the Mac, with the app's icon, plus Play/Pause, Next, and Previous.
  - A volume slider, mute, and the current output device.
  - An app launcher.
  - A media bar above the tabs, so playback controls are a tap away from any tab.
- **Keyboard:** live typing, and Send Text with an optional Return.
  - Special keys, plus shortcuts such as Spotlight, Switch App, Find, and New Tab.
  - Sleep Display and Sleep Mac, both with confirmation.
- **Layout:** every tab works in portrait and landscape.
- **Look:** a Graphite design with neutral backgrounds, Liquid Glass controls, and Light, Dark, or System appearance. It's calm in a dark room.
- **Connection:** finds Macs with Bonjour, or connects by address. It reconnects automatically after network changes and when you come back to the app.

### Mac companion

- **Menu bar app:**
  - Shows the connection status and the paired iPhones.
  - Options: Allow New Pairings, Show What's Playing, and Open at Login.
  - Shows this Mac's address for connecting manually.
- **Media control:** Play/Pause, Next, and Previous go to the app whose title the iPhone shows, so the title and the controls always match:
  - Music, TV, Spotify, VLC, or QuickTime.
  - A video site such as YouTube or Netflix in Safari, Chrome, Edge, Brave, or Arc.
- **Permission setup:** a short setup card for keyboard and pointer control. It uses System & App Protection Override on macOS 27.3 and later, and Accessibility before that.
- **Icons:** the app icon supports the dark, clear, and tinted appearances, and the menu bar icon shows whether an iPhone is connected.

### Security

- **Pairing:** a 6-digit code shown on both devices and approved on the Mac, using an X25519 key exchange with a commitment.
- **Every connection:** mutual authentication, ChaCha20-Poly1305 encryption, and replay protection.
- **Commands:** validated and rate-limited on the Mac.

### Requirements

- **Devices:** iOS 26.1 or later, and macOS 26 or later.
- **Building:** Xcode 26 or later, and XcodeGen. See the [README](README.md#build-and-run).

[1.0.0]: https://github.com/restuindrawan/macremote/releases/tag/v1.0.0
