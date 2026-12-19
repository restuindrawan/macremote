# Protocol (version 1)

Every message carries `"version": 1`. Peers reject any other version.

## Framing

Each frame on the TCP stream is:

```text
kind (1 byte) ‖ length (4 bytes, big-endian) ‖ payload
```

| kind | Payload | Used for |
| --- | --- | --- |
| `0x01` | UTF-8 JSON | Handshake (pairing and authentication), plaintext |
| `0x02` | Encrypted envelope | Everything after authentication |

Size limits:

| What | Limit |
| --- | --- |
| Any frame | 1 MiB |
| Frames the Mac accepts from a phone | 16 KiB |
| Handshake messages | 4 KiB |

## Handshake messages

```json
{"version":1,"type":"handshake","step":"pair.request","payload":{…}}
```

| Step | Direction | Payload |
| --- | --- | --- |
| `pair.request` | phone → Mac | `deviceID`, `deviceName`, `commitment` |
| `pair.challenge` | Mac → phone | `macID`, `macName`, `publicKey`, `nonce` |
| `pair.reveal` | phone → Mac | `publicKey`, `nonce` |
| `pair.awaitingApproval` | Mac → phone | none |
| `pair.complete` | Mac → phone | `confirmation` |
| `auth.hello` | phone → Mac | `deviceID`, `publicKey`, `nonce` |
| `auth.challenge` | Mac → phone | `macID`, `macName`, `publicKey`, `nonce`, `proof` |
| `auth.response` | phone → Mac | `proof` |
| `failure` | Mac → phone | `code`, `message` |

Binary values are base64 in JSON.

Failure codes: `unknownDevice`, `pairingRejected`, `pairingDisabled`, `pairingBusy`, `rateLimited`, `invalidProof`, `unsupportedVersion`, `timeout`, `malformed`.

After `pair.complete`, the phone sends `auth.hello` on the same connection. See [security.md](security.md) for the cryptography.

## Session envelopes

After `auth.response`, every frame is a sealed `Envelope`.

### Command (phone → Mac)

```json
{"version":1,"type":"command","id":"6F1C…","action":"navigation","value":"up"}
{"version":1,"type":"command","id":"…","action":"media.playPause"}
{"version":1,"type":"command","id":"…","action":"pointer.move","payload":{"dx":4.5,"dy":-2}}
```

| action | value | payload |
| --- | --- | --- |
| `navigation` | `up` `down` `left` `right` `select` `back` `home` `escape` | none |
| `media.playPause` `media.next` `media.previous` `media.seekForward` `media.seekBackward` | none | none |
| `volume.up` `volume.down` `volume.toggleMute` | none | none |
| `volume.set` | none | `level` (0–1) |
| `pointer.move` | none | `dx`, `dy` (points, ±2000) |
| `pointer.click` | none | `button` (`left`/`right`), `count` (1–3) |
| `pointer.button` | none | `button`, `pressed` |
| `pointer.scroll` | none | `dx`, `dy` (pixels) |
| `keyboard.text` | text (1–512 characters) | none |
| `keyboard.key` | key name, for example `return` or `w` | `modifiers` (`command`, `option`, `control`, `shift`) |
| `app.launch` | bundle ID from the app list | none |
| `system.sleep` `system.displaySleep` | none | none |
| `status.refresh` | none | none |
| `ping` | none | none |

### Response (Mac → phone)

```json
{"version":1,"type":"response","id":"6F1C…","success":true}
{"version":1,"type":"response","id":"…","success":false,
 "error":{"code":"permissionRequired","message":"On your Mac, allow …"}}
```

Error codes: `invalidMessage`, `unsupportedVersion`, `unknownCommand`, `invalidParameters`, `permissionRequired`, `unsupported`, `failed`, `rateLimited`, `unauthorized`. Peers decode unknown codes as `unknown`.

### Events (Mac → phone)

```json
{"version":1,"type":"event","event":"mac.status","payload":{
  "macName":"MacBook Air","frontmostApp":"Music","frontmostBundleID":"com.apple.Music",
  "volume":0.5,"isMuted":false,"canControlVolume":true,
  "outputDevice":"MacBook Air Speakers","inputPermissionGranted":true}}
{"version":1,"type":"event","event":"apps.list","payload":{"apps":[
  {"bundleID":"com.apple.Music","name":"Music","isRunning":true,"icon":"<base64 PNG>"}]}}
{"version":1,"type":"event","event":"media.nowPlaying","payload":{"item":{
  "title":"Midnight City","subtitle":"M83","appName":"Music","bundleID":"com.apple.Music","isPlaying":true}}}
```

`media.nowPlaying` has `"item": null` when nothing is playing or **Show What's Playing** is off on the Mac.

The Mac sends all three events right after authentication. It sends `mac.status` again whenever the status changes, `apps.list` whenever apps launch or quit, and `media.nowPlaying` whenever the playing item changes. Phones ignore events they don't recognize.

## Ordering, duplicates, and delays

- **Order:** TCP delivers in order. `SecureChannel` also rejects any frame whose counter isn't the next one expected, so replayed, reordered, or duplicated frames close the session.
- **Duplicate IDs:** the Mac caches the last 128 responses. A command that reuses an ID gets the cached response and isn't run again.
- **Streaming commands:** `pointer.move` and `pointer.scroll` get no success response. Failures are still reported.
- **Delays:** the phone never queues commands while disconnected, so stale input can't arrive after a reconnect.
- **Rate limit:** the Mac drops frames beyond 400 per second per session.
