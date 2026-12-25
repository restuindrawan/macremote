# MacRemote Companion for Windows

Lets a phone with MacRemote control this PC: keyboard, pointer, media and volume. It runs as a small icon next to the clock. This is a first pilot version.

You need Windows 10 (version 1809 or later) or Windows 11 with a 64-bit Intel or AMD processor, and the phone in the same home network.

## Install

There is no installer. Put `macremote-companion.exe` in a folder where it can stay, such as Documents, and open it.

Windows may say “Windows protected your PC”. Choose **More info**, then **Run anyway**. It says so because the pilot isn't signed, so only do this with a file you got from this project.

## First start

1. A window tells you that Windows may ask about your network. Choose **Continue**.
2. If Windows asks, choose **Allow**. If you can pick a network type, pick **Private**.
3. The MacRemote icon appears next to the clock, maybe behind the **^** arrow.

## Pair a phone

1. Open MacRemote on the phone and choose this PC.
2. Check that the phone and the PC show the same code, then click **Pair** on the PC.

From then on the phone connects by itself whenever the companion runs. To take its access away, click the icon and choose **Phones**, the phone, then **Remove…**.

The iPhone app was made for the Mac, so it says “Mac” in some places where it means your PC.

## If the phone can't find the PC

Click the icon, then **This PC > Phone Can’t Find This PC…**. The usual reason is that Windows treats the home network as public, or that the firewall blocks the app. The window lists the steps for both.

## Known limits

- **Apps that run as administrator** can't be controlled. Windows doesn't allow it, and the phone tells you when it happens.
- **The lock screen and Windows' permission questions** need the PC's own keyboard or mouse.
- **Opening apps, sleep and turning off the display** don't work from the phone yet, and it doesn't show what is playing.
- **It doesn't start with Windows.** Open it again after a restart. Paired phones stay paired.
- **A paired phone controls the pointer**, so it could also click **Pair** for another phone. Turn off **Allow New Pairings** when all your phones are paired.

## Your data

The companion only talks to phones in your own network, and everything after pairing is encrypted. It keeps the paired phones in `%APPDATA%\MacRemote`, encrypted for your Windows account. It never writes down keys, codes or typed text.

To uninstall, quit MacRemote from its menu, then delete the .exe and that folder.

## For developers

Run these in this folder with the current stable Rust.

| Command | What it does |
|---|---|
| `cargo test --workspace --locked` | Tests, on any system |
| `cargo clippy --workspace --all-targets --locked -- -D warnings` | Lint. Add `--target x86_64-pc-windows-msvc` to check the Windows part from another system |
| `cargo build --release --locked -p companion` | On Windows, builds `target/release/macremote-companion.exe` |
| `cargo run -p companion --example pretend` | A pretend PC for phones, on any system. It only prints what it would do |

- `protocol` has the messages and the encryption. `protocol/vectors.json` in the repository's root holds the examples it must match.
- `companion` has everything else. `src/lib.rs` explains its parts, and only `src/win32` needs Windows.
- `tools/interop-phone` in the repository's root is a stand-in iPhone that uses the released app's own code. On a Mac, it tests the pretend PC: `swift run --package-path tools/interop-phone interop-phone windows/target/debug/examples/pretend`.
