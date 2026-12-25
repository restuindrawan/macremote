# MacRemote for Android

Controls a Mac or a Windows PC from an Android phone: keyboard, pointer, media and volume. This is a first pilot version.

You need a phone with Android 13 or later, in the same home network as the computer. On the computer runs MacRemote Companion, version 1.0.0 for a Mac or the pilot for a Windows PC.

## Install

The app isn't in a store. You install a file that ends in `.apk`.

1. Get the file onto the phone, for example with a cable or your own cloud storage.
2. Open it on the phone, for example in the app **Files**.
3. Android asks whether that app may install unknown apps. Choose **Settings**, turn on **Allow from this source** and go back.
4. Choose **Install**. If Google Play Protect says it doesn't know the app, choose **More details**, then **Install anyway**. It says so because the pilot isn't in the store, so only do this with a file you got from this project.
5. Turn **Allow from this source** off again.

The words differ a little from phone to phone.

With a computer instead: turn on **USB debugging** on the phone and run `adb install app-debug.apk`.

## First start

1. Open MacRemote Companion on your computer.
2. Open MacRemote on the phone and choose the computer under **Nearby**.
3. Check that both show the same code, then click **Pair** on the computer.

From then on the phone connects by itself. The app doesn't ask for any permission.

**The computer isn't in the list?** Choose **Connect by Address…** and type the address and port from the MacRemote menu on the computer. On a Windows PC, that menu also has the steps for the firewall. A guest Wi-Fi often keeps devices apart, so use the normal one.

## Known limits

- **Opening apps, sleep and turning off the display** aren't there yet, and the app doesn't show what is playing.
- **No settings, no light look and nothing special for tablets.** Texts are in English.
- **On a Wi-Fi without internet**, Android may use mobile data instead and not reach the computer. Turn mobile data off for that time.
- **With a VPN on the phone**, the computer may not be reachable.
- **On a PC**, apps that run as administrator and the lock screen can't be controlled.
- **A paired phone controls the pointer**, so it could also click **Pair** for another phone. Turn off **Allow New Pairings** when all your phones are paired.
- **Updates:** Android only updates the app with a file that was built on the same computer. With a file from somewhere else, uninstall the app first and pair again.

## Your data

The app only talks to your computer in your own network, and everything after pairing is encrypted. It keeps the paired computers encrypted, with a key that stays in the phone's Keystore, and leaves them out of backups. It never writes down keys, codes or typed text, and collects nothing.

To take the phone's access away, remove it in MacRemote Companion on the computer. **Forget Computer** in the app only removes it from the phone.

## For developers

You need Java 21 and the Android SDK with `platforms;android-36` and `build-tools;36.0.0`. Set `JAVA_HOME` and `ANDROID_HOME`, then run these in this folder.

| Command | What it does |
|---|---|
| `./gradlew :protocol:test` | Tests, without a phone |
| `./gradlew :app:lintDebug` | Android's own checks |
| `./gradlew :app:assembleDebug` | Builds `app/build/outputs/apk/debug/app-debug.apk` |
| `bash tools/interop-computer/run.sh` | In the repository's root, on a Mac: the app's connection against a stand-in Mac that uses the released app's own code, and against the pretend PC when `windows/` is there |

- `protocol` has everything that doesn't need Android: messages, encryption, the connection, gestures and the texts. `protocol/vectors.json` in the repository's root holds the examples it must match.
- `app` has the screens, finding computers and storage.

The icons are [Material Symbols](https://github.com/google/material-design-icons) by Google, under the [Apache License 2.0](https://www.apache.org/licenses/LICENSE-2.0).
