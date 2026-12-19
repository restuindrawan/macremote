# MacRemote

> An iPhone-first remote controller for a Mac used as a living-room
> media console.

-   **Project status:** Planning
-   **Document version:** 0.1
-   **Last updated:** 2026-12-16
-   **Initial target hardware:** iPhone + MacBook Air M2
-   **Primary connection:** Local Wi-Fi
-   **Cloud dependency:** None for the initial release

## 1. Product vision

MacRemote lets a user control a Mac from an iPhone without buying a
separate keyboard, mouse, remote, or other HID peripheral.

The Mac runs a small companion application in the background. The iPhone
runs the controller interface. The two devices discover and communicate
with each other over the local network.

The initial product is designed around couch-based media control, but it
should also provide general-purpose navigation, trackpad, and keyboard
features.

### Product principles

1.  **Phone-first:** The iPhone is the primary and only controller
    required.
2.  **Local-first:** Core functionality works on the same local network
    without an account or cloud service.
3.  **Lightweight Mac companion:** The macOS app should run quietly in
    the background and avoid unnecessary dependencies.
4.  **Permission transparency:** Explain why macOS permissions are
    needed and request them only when a feature requires them.
5.  **Reliable controls:** Commands should be responsive, predictable,
    and recover gracefully from network interruptions.
6.  **Extensible integrations:** Media-player support should be modular
    rather than tightly coupled to one application.

## 2. Target users and primary use case

### Primary user

Someone who uses a Mac connected to a television or external display as
a media console and wants to control it from an iPhone.

### Core use case

1.  The user installs MacRemote Companion on the Mac.
2.  The user installs MacRemote on the iPhone.
3.  Both devices join the same Wi-Fi network.
4.  The iPhone discovers the Mac.
5.  The user pairs the devices.
6.  The user controls navigation, playback, and volume from the iPhone.

### Out of scope for the first release

-   Building a streaming service or media library.
-   Replacing Plex, Jellyfin, VLC, or browser streaming services.
-   Requiring a hosted backend, user account, or subscription.
-   Supporting remote control over the public internet.
-   Supporting Android or Windows in the initial MVP.

## 3. Product architecture

MacRemote consists of two applications and a shared communication
protocol.

``` text
┌─────────────────────────────┐
│       MacRemote iOS         │
│                             │
│  SwiftUI controller         │
│  Navigation / Media         │
│  Trackpad / Keyboard        │
│  Pairing and device list    │
└──────────────┬──────────────┘
               │
       Local Wi-Fi network
       Bonjour + WebSocket
               │
┌──────────────▼──────────────┐
│    MacRemote Companion      │
│                             │
│  Device discovery           │
│  Pairing and authentication │
│  Command router             │
│  System control adapters    │
│  Media application adapters │
│  Menu bar and preferences   │
└─────────────────────────────┘

       Shared protocol package
       Versioned JSON messages
```

### Technology choices

  -----------------------------------------------------------------------
  Area                    Proposed technology     Notes
  ----------------------- ----------------------- -----------------------
  iPhone application      SwiftUI                 Native iOS interface
                                                  and haptics

  macOS companion         Swift + SwiftUI/AppKit  Menu bar application
                                                  and background services

  Device discovery        Bonjour /               Local network discovery
                          Network.framework       

  Transport               WebSocket over          Persistent,
                          Network.framework or a  bidirectional
                          well-supported          connection
                          WebSocket               
                          implementation          

  Message format          JSON                    Versioned command and
                                                  event messages

  Shared definitions      Swift Package           Shared message models
                                                  and validation

  Local preferences       UserDefaults / Keychain Settings and pairing
                                                  credentials

  Distribution            Signed macOS and iOS    Developer signing
                          builds                  requirements to be
                                                  assessed
  -----------------------------------------------------------------------

**Implementation note:** Prefer Apple's Network framework where
practical. The transport abstraction should keep the application
protocol independent of the networking implementation.

## 4. Feature scope

### MVP: Core remote

The first milestone should prove that the iPhone can discover, pair
with, and reliably send commands to the Mac.

-   [ ] Discover Mac companion automatically on the local network.
-   [ ] Show available Macs and connection status.
-   [ ] Pair an iPhone with a Mac.
-   [ ] Authenticate subsequent connections.
-   [ ] Provide directional navigation controls.
-   [ ] Provide Select / OK, Back, Home, and Escape actions.
-   [ ] Provide Play / Pause, Previous, and Next actions.
-   [ ] Provide volume controls.
-   [ ] Reconnect after temporary network interruption.
-   [ ] Show useful connection and permission errors.

### Phase 2: General-purpose input

-   [ ] Virtual trackpad.
-   [ ] Mouse movement and click.
-   [ ] Two-finger scrolling.
-   [ ] Keyboard input.
-   [ ] Common keyboard shortcuts.
-   [ ] App launcher.
-   [ ] Mac sleep command.
-   [ ] Connection and Mac status details.

### Phase 3: Media integrations

-   [ ] VLC integration.
-   [ ] Plex integration, subject to supported APIs and configuration.
-   [ ] Jellyfin integration, subject to supported APIs and
    configuration.
-   [ ] Spotify integration, subject to supported APIs and
    configuration.
-   [ ] Browser media controls.
-   [ ] Application-specific remote layouts.
-   [ ] Playback title, artwork, and progress where supported.

### Phase 4: Personalization and expansion

-   [ ] Customizable remote layouts.
-   [ ] Haptic feedback settings.
-   [ ] Light and dark appearance.
-   [ ] Multiple saved Mac devices.
-   [ ] Custom shortcuts and actions.
-   [ ] Optional remote access outside the local network, designed and
    secured separately.

## 5. iPhone experience

The controller should prioritize large, reachable controls and minimal
interaction.

### Main navigation

Use a simple bottom navigation structure:

1.  **Navigate:** D-pad, Select, Back, Home, Escape.
2.  **Trackpad:** Pointer movement, click, and scrolling.
3.  **Media:** Playback, seeking, and volume.
4.  **Keyboard:** Text entry and shortcuts.

### UX principles

-   Dark appearance by default, with system appearance support where
    practical.
-   Large touch targets suitable for one-handed use.
-   Haptic feedback for important actions, with a setting to disable it.
-   Clear connected/disconnected state.
-   Keep frequently used controls available without deep navigation.
-   Avoid accidental activation of destructive or system-level actions.
-   Make the active Mac and active media target visible.

### Initial screen outline

``` text
┌─────────────────────────────┐
│ MacRemote           ● Mac   │
│                             │
│         Navigation          │
│                             │
│              ↑              │
│         ←   OK   →          │
│              ↓              │
│                             │
│      Back       Home        │
│                             │
│  ─────────────────────────  │
│  ◀◀       ▶ / ❚❚       ▶▶  │
│                             │
│  Navigate  Trackpad  Media  │
└─────────────────────────────┘
```

This is a functional layout direction, not a final visual specification.

## 6. macOS companion behavior

The companion should be a lightweight menu bar application.

### Responsibilities

-   Advertise its availability using Bonjour.
-   Accept authenticated connections from paired iPhones.
-   Validate and route incoming commands.
-   Execute only explicitly supported actions.
-   Report connection and relevant application state.
-   Provide settings for pairing, permissions, and startup behavior.
-   Offer a clear way to disconnect or revoke paired devices.

### Lifecycle

-   The user launches the companion manually for the first time.
-   The app explains local network access and other permissions when
    needed.
-   The user can enable launch at login.
-   The app runs in the menu bar while active.
-   The user can quit the companion at any time.

Do not silently install persistence mechanisms or bypass macOS
permission prompts.

## 7. macOS permissions and platform constraints

Request permissions only when the user enables a feature that requires
them.

  -----------------------------------------------------------------------
  Capability                          Likely requirement or constraint
  ----------------------------------- -----------------------------------
  Local network discovery and         Local Network privacy permission
  communication                       

  Global mouse and keyboard event     Accessibility permission
  injection                           

  Media control                       Depends on the target application
                                      and available supported interfaces

  Volume control                      CoreAudio APIs; verify behavior on
                                      target macOS versions

  Launch at login                     User-approved login item

  Wake from sleep                     Hardware and network dependent; not
                                      guaranteed
  -----------------------------------------------------------------------

### Important constraints

-   iOS apps cannot generally impersonate a Bluetooth keyboard or mouse
    through a public general-purpose HID interface. A Mac companion is
    therefore the practical architecture.
-   macOS does not provide one universal public API that guarantees
    control of every third-party media player.
-   Global input simulation must use supported macOS mechanisms and
    user-granted permissions.
-   A sleeping Mac may not respond to ordinary application-level network
    commands. Wake-on-LAN support depends on hardware, power state, and
    network configuration.
-   Avoid private APIs and undocumented system behavior.

## 8. Pairing, networking, and security

### Discovery

Use Bonjour to advertise and discover the companion on the local
network. Discovery should identify the service and connection endpoint
without exposing sensitive information.

### Pairing flow

1.  The iPhone discovers a Mac.
2.  The user selects the Mac.
3.  The Mac displays a pairing code or QR code.
4.  The iPhone submits the pairing proof.
5.  Both devices establish a device-specific credential.
6.  The credential is stored securely and used for future authenticated
    connections.
7.  The user can revoke a paired device from the Mac companion.

### Security requirements

-   Require explicit pairing before accepting control commands.
-   Use device-specific credentials rather than a shared hardcoded
    secret.
-   Store credentials in Keychain where appropriate.
-   Protect the transport with TLS where supported by the chosen local
    networking design.
-   Validate message types, payload sizes, and command parameters.
-   Reject unknown commands and unsupported protocol versions.
-   Rate-limit pairing attempts.
-   Provide a visible list of paired devices and a revoke action.
-   Never expose an unauthenticated command endpoint.
-   Do not log pairing secrets or sensitive message contents.

## 9. Communication protocol

Use a versioned JSON protocol with explicit message types.

### Example: navigation command

``` json
{
  "version": 1,
  "type": "command",
  "id": "command-unique-id",
  "action": "navigation",
  "value": "up"
}
```

### Example: media command

``` json
{
  "version": 1,
  "type": "command",
  "id": "command-unique-id",
  "action": "media.playPause"
}
```

### Example: command response

``` json
{
  "version": 1,
  "type": "response",
  "id": "command-unique-id",
  "success": true
}
```

### Example: companion status event

``` json
{
  "version": 1,
  "type": "event",
  "event": "connection.status",
  "payload": {
    "connected": true,
    "deviceName": "MacBook Air"
  }
}
```

### Protocol requirements

-   Include a protocol version in every message.
-   Include a unique command identifier for request/response
    correlation.
-   Validate every message before execution.
-   Define acknowledgements and error codes.
-   Distinguish commands, responses, and asynchronous events.
-   Define behavior for duplicate, delayed, and out-of-order messages.
-   Keep application-specific media commands behind adapters.

## 10. Suggested repository structure

``` text
MacRemote/
├── apps/
│   ├── MacRemote-iOS/
│   │   ├── App/
│   │   ├── Features/
│   │   │   ├── DeviceDiscovery/
│   │   │   ├── Pairing/
│   │   │   ├── Navigation/
│   │   │   ├── Trackpad/
│   │   │   ├── Media/
│   │   │   └── Keyboard/
│   │   ├── Networking/
│   │   ├── DesignSystem/
│   │   └── Resources/
│   │
│   └── MacRemote-macOS/
│       ├── App/
│       ├── MenuBar/
│       ├── Services/
│       │   ├── Discovery/
│       │   ├── Networking/
│       │   ├── Pairing/
│       │   └── Permissions/
│       ├── Controllers/
│       │   ├── Navigation/
│       │   ├── Input/
│       │   ├── Volume/
│       │   └── Media/
│       └── Integrations/
│           ├── VLC/
│           ├── Plex/
│           ├── Jellyfin/
│           └── Browser/
│
├── packages/
│   └── MacRemoteProtocol/
│
├── docs/
│   ├── product-plan.md
│   ├── architecture.md
│   ├── protocol.md
│   ├── security.md
│   └── permissions.md
│
├── tests/
│   ├── ProtocolTests/
│   └── IntegrationTests/
│
└── README.md
```

The exact Xcode project and Swift Package layout can be adjusted to the
selected build tooling.

## 11. Development plan

Estimates are for an initial solo-development effort and should be
revised after a technical spike.

  Milestone   Scope                                            Estimate
  ----------- --------------------------------------------- -----------
  M0          Validate macOS input and media-control APIs     1--2 days
  M1          Companion, discovery, and connection            1--2 days
  M2          iPhone remote and navigation controls           2--3 days
  M3          Media and volume controls                       1--2 days
  M4          Trackpad and keyboard                           2--3 days
  M5          Pairing, security, and polish                   2--3 days

### M0: Technical validation

Before committing to the full implementation, prove the riskiest
platform capabilities:

-   Can the companion advertise itself and be discovered from the
    iPhone?
-   Can both apps establish a persistent local connection?
-   Can a user-granted macOS Accessibility permission support the
    required input actions?
-   Which media controls can be implemented reliably using supported
    APIs?
-   What macOS and iOS deployment targets are practical?

This spike prevents the design from depending on unsupported or
unreliable system behavior.

## 12. MVP acceptance criteria

The MVP is complete when:

-   [ ] The iPhone discovers the Mac companion on the same local
    network.
-   [ ] The user can pair the devices without creating an account.
-   [ ] Subsequent connections require authentication.
-   [ ] The iPhone displays accurate connection status.
-   [ ] Directional controls trigger their intended supported actions.
-   [ ] Select, Back, Home, and Escape work as specified.
-   [ ] Media controls work with at least one explicitly supported media
    target.
-   [ ] Volume controls work on the target Mac configuration.
-   [ ] The app handles temporary Wi-Fi disconnection and reconnection.
-   [ ] The companion can run in the menu bar.
-   [ ] Launch at login is optional and user-controlled.
-   [ ] Required macOS permissions are explained and requested
    appropriately.
-   [ ] No cloud account, database, or additional physical peripheral is
    required.

## 13. Risks and mitigations

  -----------------------------------------------------------------------
  Risk                                Mitigation
  ----------------------------------- -----------------------------------
  macOS input permissions create      Explain permissions in context and
  setup friction                      provide a clear setup screen

  Media controls vary between         Use a modular adapter architecture
  applications                        and document supported targets

  Bonjour discovery is blocked or     Provide manual connection by local
  unreliable                          address as a fallback

  Network interruptions interrupt     Add connection state,
  commands                            acknowledgements, and reconnection
                                      logic

  iOS background execution is         Keep the initial experience
  restricted                          foreground-first and reconnect when
                                      reopened

  Sleeping Mac cannot receive         Treat wake support as optional and
  commands                            configuration-dependent

  Signing and distribution are        Validate development signing early
  complicated                         and document installation steps
  -----------------------------------------------------------------------

## 14. First implementation sprint

The first sprint should deliver one complete vertical slice:

1.  Create the macOS menu bar companion.
2.  Advertise the companion over Bonjour.
3.  Create a minimal iOS app that discovers it.
4.  Pair the iPhone with the Mac.
5.  Establish an authenticated local connection.
6.  Send one navigation command.
7.  Execute the command using an explicitly supported macOS mechanism.
8.  Display the result and connection state on the iPhone.

Do not build all remote screens before this vertical slice works.

## 15. Decisions to confirm during implementation

These are implementation choices, not blockers for the product concept:

-   Minimum supported iOS version.
-   Minimum supported macOS version.
-   Whether to use Network.framework directly or a WebSocket
    abstraction.
-   Exact media integration strategy for each supported application.
-   Whether distribution will be through TestFlight, direct development
    installation, or the App Store.
-   Whether optional internet-based remote access is ever needed.

## 16. Definition of success

MacRemote succeeds when the user can sit on the couch, open the
controller on their iPhone, select their Mac, and comfortably navigate
and control supported media without reaching for a separate keyboard,
mouse, or remote.

The first release should be small, dependable, private, and genuinely
useful. Expand only after the core control experience is proven.
