# Development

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
scripts/                Install scripts and the icon generator
project.yml             XcodeGen project definition
```

## Commands

```sh
# Regenerate MacRemote.xcodeproj after editing project.yml
xcodegen generate

# Protocol, security, and transport tests
cd packages/MacRemoteProtocol && swift test

# Build the companion, install it in /Applications, and open it
scripts/install-mac.sh

# Build, install, and launch on a connected, unlocked iPhone
scripts/install-ios.sh

# Regenerate the app icon and menu bar icons
swift scripts/generate-icons.swift

# Live end-to-end test: needs the companion running and someone to click Pair on the Mac
TEST_RUNNER_MACREMOTE_LIVE=1 xcodebuild test -scheme MacRemote \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro Max'
```

## Signing

- **Keep the companion signed with a real team.** macOS ties the keyboard and pointer permission and Keychain access to the code signature, so ad-hoc builds lose both on every rebuild.
- **Run the companion from `/Applications`.** `scripts/install-mac.sh` puts it there, so Spotlight finds it and Open at Login keeps working. Spotlight doesn't index the `.build` folder.

## Continuous integration

[`.github/workflows/build.yml`](../.github/workflows/build.yml) runs on every push to `main` and every pull request. It runs the protocol tests and builds both apps without signing, with Xcode 26.6 and 27.2.

[`.github/workflows/release.yml`](../.github/workflows/release.yml) runs when a release is published. It builds both apps and attaches them to the release, with checksums:

- **Mac companion:** a zip of the app, signed ad hoc, for Apple silicon and Intel.
- **iPhone app:** an unsigned IPA for sideloading tools, which sign it when they install it.

It fails if the tag doesn't match `MARKETING_VERSION` in `project.yml`, so bump the version before tagging. To add builds to an existing release, run the workflow from the Actions tab with the release's tag.
