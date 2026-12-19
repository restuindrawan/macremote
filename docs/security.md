# Security

MacRemote lets a phone type and click on a Mac, so nothing is accepted until the phone pairs and authenticates.

## Pairing

The phone and Mac pair with a commitment-based X25519 exchange and a six-digit comparison code, similar to Bluetooth numeric comparison:

1. **Phone → Mac:** `commitment = SHA-256(label ‖ phonePublicKey ‖ phoneNonce)`.
2. **Mac → phone:** `macPublicKey` and `macNonce`.
3. **Phone → Mac:** the phone reveals `phonePublicKey` and `phoneNonce`. The Mac checks them against the commitment.
4. Both sides compute:
   - `shared = X25519(…)`
   - `transcript = SHA-256(deviceID, macID, both keys, both nonces)`, with length-prefixed fields
   - `credential = HKDF(shared, salt: transcript, info: "credential")`, 32 bytes
   - `code = HMAC(HKDF(shared, transcript, "code"), transcript) mod 10⁶`
5. The phone shows the code. The Mac shows it in an approval window with the phone's name. The person at the Mac clicks **Pair** only if the codes match.
6. **Mac → phone:** `pair.complete` with `HMAC(credential, transcript)`. The phone checks it, then both sides store the credential in the Keychain.

**Why the code resists a man in the middle.** An attacker who relays traffic ends up with two different transcripts. The commitment fixes the phone's key before the attacker sees the Mac's nonce, so the attacker can't search for keys that make both codes match. Each attempt succeeds with probability 10⁻⁶, and the Mac allows five pairing attempts per minute. The credential is never sent; both sides derive it.

**Mac-side controls:**

- One pending pairing at a time.
- Requests expire after 120 s.
- **Allow New Pairings** can turn pairing off entirely.
- Closing the approval window declines the request.

## Authentication on every connection

| Step | Message |
| --- | --- |
| phone → Mac | `auth.hello`: device ID, ephemeral X25519 key, nonce |
| Mac → phone | `auth.challenge`: Mac ID, ephemeral key, nonce, `proof_mac` |
| phone → Mac | `auth.response`: `proof_phone` |

Both sides derive these values from the credential and the ephemeral exchange:

```text
ikm         = credential ‖ X25519(ephemeral keys)
transcript  = SHA-256(deviceID, macID, keys, nonces)
proofKey    = HKDF(ikm, transcript, "proof")
proof_mac   = HMAC(proofKey, "server" ‖ transcript)
proof_phone = HMAC(proofKey, "client" ‖ transcript)
session key = HKDF(ikm, transcript, "c2s") and HKDF(ikm, transcript, "s2c")
```

- **Mutual:** the Mac proves itself first. The phone also checks that the Mac ID matches the paired Mac.
- **Forward secrecy:** fresh ephemeral keys on every connection.
- **Unknown devices** get `unknownDevice`, and the connection closes.

## Session encryption

`SecureChannel` uses ChaCha20-Poly1305. Each direction has its own key and a 64-bit counter, which serves as the nonce and is authenticated with the frame. A frame that fails authentication or arrives out of sequence closes the session.

TLS wasn't used because Network.framework TLS needs either certificates, which are awkward to create on device, or pre-shared keys configured per listener. The channel above gives the same properties: confidentiality, integrity, replay protection, mutual authentication, and forward secrecy.

## Other safeguards

- **Validation:** every command is checked before it runs. Text length, pointer ranges, click counts, volume range, modifier sets, and bundle IDs are all bounded.
- **Allowed actions:** only `Command` cases execute. App launches are limited to the advertised catalog.
- **Size and rate limits:** 16 KiB inbound frames on the Mac, 4 KiB handshakes, 400 frames/s, and up to 8 simultaneous connections.
- **Timeouts:** 15 s for the handshake, 30 s of inactivity for a session.
- **Discovery:** the Bonjour TXT record holds only a random Mac ID and the protocol version.
- **Storage:** credentials live in the Keychain (`AfterFirstUnlockThisDeviceOnly`). Nothing logs secrets or message contents.
- **Revocation:** **Remove** in the Mac menu deletes the credential and disconnects that phone at once. **Forget** on the phone deletes its copy.

## Out of scope

- Access from outside the local network
- Wake-on-LAN
- Protection against someone who already has a paired, unlocked phone
