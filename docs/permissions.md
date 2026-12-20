# Permissions

The apps ask for each permission only when the feature that needs it is first used.

## macOS: MacRemote Companion

| Permission | Needed for | When it's requested |
| --- | --- | --- |
| **Local Network** | Bonjour advertising and accepting connections from the iPhone | macOS asks the first time the companion advertises |
| **Keyboard and pointer control** (the `PostEvent` privilege) | Navigation keys, typing, shortcuts, the trackpad, media keys, and the volume HUD | The first time a phone sends input-related commands, or from the setup card in the menu |
| **Automation** (one prompt per app) | **Show What's Playing**: the title shown on the iPhone, and controlling that same app. Reads Music, TV, Spotify, VLC, and QuickTime, plus the active tab of Safari, Chrome, Edge, Brave, or Arc when it's in front | Only after you turn on Show What's Playing in the menu: for players the first time each is running, for browsers the first time each is in front |
| **Login Items** | Optional **Open at Login** | Only when you turn it on in the menu. Some systems need approval in Login Items settings. |

Where that privilege lives depends on the macOS version:

- **macOS 27.3 and later:** Privacy & Security → **System & App Protection Override**. Requesting access no longer shows a prompt or adds the app to the list. Click **+**, choose MacRemote Companion (it appears under "Recently requested"), then pick one:
  - **Bypass System Protections:** works with any app. Asks for your password.
  - **Choose Apps:** works only in the apps you pick. Set each one to **At Any Time**; **Ask First** prompts on the Mac for every app, which doesn't work from the couch. No public API reports per-app grants, so click **Confirm** next to **Chose specific apps instead?** in the menu to stop the setup card from showing.
- **Earlier versions:** Privacy & Security → **Accessibility**.

These work without it:

- Volume through Core Audio
- App launching
- Sleep Display and Sleep Mac
- Status updates

When a command needs this privilege and it isn't granted, the Mac replies `permissionRequired` with the setting to open. The phone shows that message.

The companion checks both `CGPreflightPostEventAccess()` and `AXIsProcessTrusted()` every 2 seconds. The first can keep reporting the state from launch, so the setup card also offers **Relaunch**.

**Notes:**

- macOS pins the grant to the code signature of the build you approved. If the signature changes (for example, from an ad-hoc build to a team-signed one), the switch in System Settings stays on but the grant stops working. Sign with a stable Apple Development or Developer ID identity. To recover, remove MacRemote Companion from the list with − and add it again, or run `tccutil reset Accessibility dev.restubuilds.MacRemoteCompanion`.
- The companion isn't sandboxed. Posting system-wide keyboard and mouse events requires that. It's meant for direct distribution with a Developer ID, not the Mac App Store.
- **Volume:** HDMI and some USB outputs don't expose a settable volume. The phone then says to use the TV or speaker remote.

## iOS: MacRemote

| Permission | Needed for | When it's requested |
| --- | --- | --- |
| **Local Network** | Finding and connecting to the Mac | The first time the app browses for Macs |

If Local Network access is denied, the Macs screen explains how to turn it on and links to Settings. Connecting by address also needs Local Network access.

## Platform constraints

- An iPhone can't act as a Bluetooth keyboard or mouse through public APIs, so the Mac companion is required.
- No public API controls every media player. Media keys reach the system Now Playing app. App-specific control belongs in `MediaAdapter` implementations.
- A sleeping Mac doesn't receive network commands. MacRemote can put the Mac to sleep but can't wake it.
