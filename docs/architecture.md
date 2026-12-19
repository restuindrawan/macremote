# Architecture

```text
┌──────────────────────────────┐            ┌──────────────────────────────────┐
│ MacRemote (iOS)              │            │ MacRemote Companion (macOS)      │
│                              │  Bonjour   │                                  │
│ DiscoveryService (NWBrowser) │◀──────────▶│ CompanionServer (NWListener)     │
│ RemoteSession                │  TCP +     │   └ ClientSession (per phone)    │
│   pairing · auth · heartbeat │  framed,   │ PairingCoordinator + panel       │
│   reconnect · commands       │  encrypted │ CommandRouter                    │
│ Navigate/Trackpad/Media/Keys │            │   Input · Media · Volume · Apps  │
│ PairedMacStore (Keychain)    │            │ PairedDeviceStore (Keychain)     │
└──────────────┬───────────────┘            └────────────────┬─────────────────┘
               └────────── MacRemoteProtocol package ─────────┘
                 messages · pairing · auth · SecureChannel · FrameConnection
```

## Shared package

`packages/MacRemoteProtocol` has two library targets:

- **MacRemoteProtocol** is pure Swift and CryptoKit with no networking. It contains the versioned `Envelope` (commands, responses, events), `HandshakeMessage`, `PairingClient`/`PairingServer`, `AuthClient`/`AuthServer`, `SecureChannel`, `CommandValidator`, and `RecentCommandCache`.
- **MacRemoteCore** holds the Network.framework transport (`FrameConnection`, `RemoteNetwork`) and `KeychainStore`.

The application protocol doesn't depend on the transport. `FrameConnection` moves opaque frames, so changing the transport doesn't touch message handling.

## Transport decision

Both apps use Network.framework directly: TCP with a 5-byte frame header (`kind ‖ length`).

The plan proposed WebSocket. Network.framework's WebSocket client needs a `ws://` URL endpoint and aborts when it connects to a Bonjour service endpoint or a bare host and port. Using WebSocket would mean resolving the service, closing that connection, and reconnecting by URL, which adds latency and IPv6 link-local edge cases. Framed TCP connects straight to the Bonjour endpoint. `TransportTests.connectsToBonjourServiceEndpoint` covers this path.

TCP uses `noDelay`, keepalive, and the `responsiveData` service class for low input latency.

## Connection lifecycle (iPhone)

```text
idle ─select Mac─▶ searching ─found─▶ connecting ─auth ok─▶ connected
                       ▲                  │                    │
                       └──── reconnecting ◀─ lost / timeout ───┘
nearby Mac ─tap─▶ pairing(code) ─approved─▶ connecting ─▶ connected
                       └─ declined / timeout ─▶ failed (user retries)
```

- **Endpoint choice:** the live Bonjour result for the paired Mac ID (from the TXT record), or a saved manual address. The app alternates between them on repeated failures.
- **Heartbeat:** the phone pings every 3 s and treats 9 s of silence as a lost connection. The Mac closes sessions that are silent for 30 s.
- **Reconnect:** backoff of 0.3, 1, 2, 4, then 8 s. It retries immediately when the network path recovers, when the Mac reappears on Bonjour, or when the app returns to the foreground.
- **Background:** the app disconnects cleanly in the background and reconnects on return (foreground-first, as the plan recommends).

## Mac companion

- **Menu bar only** (`LSUIElement`), with automatic termination disabled so it keeps listening.
- **Port:** 47863 when free, otherwise one the system picks. The menu shows the address for manual connection.
- **One `ClientSession` per connection.** Sessions run handshake timeouts, rate limiting (400 frames/s), validation, and duplicate-command caching. When a phone disconnects mid-drag, held mouse buttons are released.
- **`CommandRouter`** executes only the actions listed in `Command`:
  - Keys, pointer, and text: Quartz Event Services (`CGEvent`)
  - Play/Pause, Next, Previous: sent to the media target (see below), or as system media keys when there isn't one
  - Volume: Core Audio on the default output device. When Accessibility is allowed, the step keys use hardware volume events so the on-screen HUD appears.
  - Home: opens Mission Control. Back: ⌘[. Select: Return.
  - Apps: `NSWorkspace`, limited to apps in the advertised catalog
  - Sleep: `pmset displaysleepnow` / `pmset sleepnow`
- **Media target** (`Integrations/NowPlayingService.swift`, `Integrations/MediaAdapters.swift`): macOS has no public API for another app's Now Playing item, and media keys go to whichever app macOS picks. When **Show What's Playing** is on, the companion asks supported players and the frontmost browser through AppleScript (`osascript`) every 2 s while an iPhone is connected, and picks one target. The iPhone shows its title and controls it:
  1. The frontmost app, if it's a player with something loaded (Music, TV, Spotify, VLC, QuickTime).
  2. The frontmost browser, if it's showing a media site (Safari, Chrome, Edge, Brave, Arc).
  3. A player that's playing, then one that's paused, keeping the previous choice.
  4. A browser in the background showing a media site, when no player has anything loaded. It's controlled with media keys, since keystrokes go to the frontmost app.
  5. Otherwise, the system media keys.

  Players get their own AppleScript commands (`playpause`, `next track`, …). YouTube gets its keyboard shortcuts (K, Shift+N, Shift+P), so another app holding the media keys can't intercept them. Other media sites use media keys. The frontmost app is re-checked at command time, so switching apps on the Mac takes effect immediately.
- **Status events** are pushed when the frontmost app, volume, mute, output device, or permission changes, coalesced over 120 ms.

## Concurrency

App targets use Swift 6 with main-actor default isolation and Approachable Concurrency. Network.framework callbacks run on the main queue and hop in with `MainActor.assumeIsolated`. Traffic is small enough that the main actor is never a bottleneck.
