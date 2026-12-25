package dev.restubuilds.macremote.protocol

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.nio.ByteBuffer
import java.security.KeyPair

// Pairing and sign-in, the phone's side. The formulas are in docs/protocol.md and docs/security.md.

internal enum class HandshakeFailureCode(val wire: String) {
    UNKNOWN_DEVICE("unknownDevice"), PAIRING_REJECTED("pairingRejected"), PAIRING_DISABLED("pairingDisabled"),
    PAIRING_BUSY("pairingBusy"), RATE_LIMITED("rateLimited"), INVALID_PROOF("invalidProof"),
    UNSUPPORTED_VERSION("unsupportedVersion"), TIMEOUT("timeout"), MALFORMED("malformed"), UNKNOWN("unknown"),
}

/** What the computer says before the connection is encrypted. */
internal sealed interface HandshakeMessage {
    class PairChallenge(val computerID: String, val computerName: String, val publicKey: ByteArray, val nonce: ByteArray) :
        HandshakeMessage
    data object AwaitingApproval : HandshakeMessage
    class PairComplete(val confirmation: ByteArray) : HandshakeMessage
    class AuthChallenge(
        val computerID: String,
        val computerName: String,
        val publicKey: ByteArray,
        val nonce: ByteArray,
        val proof: ByteArray,
    ) : HandshakeMessage
    class Refused(val code: HandshakeFailureCode, val message: String) : HandshakeMessage

    companion object {
        fun decode(bytes: ByteArray): HandshakeMessage {
            val message = parseMessage(bytes, MAX_HANDSHAKE_BYTES)
            if (message.string("type") != "handshake") malformed("Expected a handshake message.")
            return when (val step = message.string("step")) {
                "pair.challenge" -> message.obj("payload").let {
                    PairChallenge(it.string("macID"), it.string("macName"), it.bytes("publicKey"), it.bytes("nonce"))
                }
                "pair.awaitingApproval" -> AwaitingApproval
                "pair.complete" -> PairComplete(message.obj("payload").bytes("confirmation"))
                "auth.challenge" -> message.obj("payload").let {
                    AuthChallenge(
                        it.string("macID"), it.string("macName"), it.bytes("publicKey"), it.bytes("nonce"), it.bytes("proof"),
                    )
                }
                "failure" -> message.obj("payload").let { payload ->
                    val code = payload.string("code")
                    Refused(
                        HandshakeFailureCode.entries.firstOrNull { it.wire == code } ?: HandshakeFailureCode.UNKNOWN,
                        payload.string("message"),
                    )
                }
                else -> malformed("Unknown handshake step “$step”.")
            }
        }
    }
}

private fun handshake(step: String, vararg payload: Pair<String, JsonElement>): ByteArray = JsonObject(
    mapOf(
        "version" to JsonPrimitive(ProtocolLimits.VERSION),
        "type" to JsonPrimitive("handshake"),
        "step" to JsonPrimitive(step),
        "payload" to JsonObject(mapOf(*payload)),
    ),
).toString().toByteArray()

private fun requireNonce(nonce: ByteArray) {
    if (nonce.size != KEY_LENGTH) malformed("Invalid nonce.")
}

/** What both sides have in common after exchanging keys. Not trusted before a person compared [code]. */
internal class PairingResult(
    val computerID: String,
    val computerName: String,
    /** Six digits. */
    val code: String,
    val credential: ByteArray,
    val transcriptHash: ByteArray,
) {
    /** Whether the computer has the same key. Checked before anything is saved. */
    fun isConfirmedBy(message: HandshakeMessage.PairComplete): Boolean =
        Crypto.matches(Crypto.hmac(credential, "macremote.pair.confirm.v1", transcriptHash), message.confirmation)

    override fun toString() = "PairingResult"
}

internal class PairingClient(
    private val phoneID: String,
    private val phoneName: String,
    private val keyPair: KeyPair = Crypto.newKeyPair(),
    private val nonce: ByteArray = Crypto.randomBytes(),
) {
    private val publicKey = Crypto.rawPublicKey(keyPair.public)

    /** Promises a key without showing it yet, so nobody in between can pick one that gives the same code. */
    fun request(): ByteArray = handshake(
        "pair.request",
        "deviceID" to JsonPrimitive(phoneID),
        "deviceName" to JsonPrimitive(cleanName(phoneName, "Android Phone")),
        "commitment" to base64(Crypto.sha256("macremote.pair.commitment.v1".toByteArray() + publicKey + nonce)),
    )

    fun reveal(): ByteArray = handshake("pair.reveal", "publicKey" to base64(publicKey), "nonce" to base64(nonce))

    fun result(challenge: HandshakeMessage.PairChallenge): PairingResult {
        val computerID = challenge.computerID
        if (computerID.isEmpty() || characters(computerID).count() > MAX_IDENTIFIER_LENGTH) malformed("Invalid computer identifier.")
        requireNonce(challenge.nonce)
        val secret = Crypto.sharedSecret(keyPair.private, challenge.publicKey)
        val hash = Crypto.transcriptHash(
            "macremote.pair.v1",
            phoneID.toByteArray(), computerID.toByteArray(), publicKey, challenge.publicKey, nonce, challenge.nonce,
        )
        val digest = Crypto.hmac(Crypto.deriveKey(secret, hash, "macremote.pair.code.v1"), hash)
        val number = Integer.toUnsignedLong(ByteBuffer.wrap(digest).getInt()) % 1_000_000
        return PairingResult(
            computerID = computerID,
            computerName = cleanName(challenge.computerName, "Computer"),
            code = number.toString().padStart(6, '0'),
            credential = Crypto.deriveKey(secret, hash, "macremote.pair.credential.v1"),
            transcriptHash = hash,
        )
    }
}

/** Sign-in with the key from pairing. Both sides prove that they have it. */
internal class AuthClient(
    private val phoneID: String,
    val computerID: String,
    private val credential: ByteArray,
    private val keyPair: KeyPair = Crypto.newKeyPair(),
    private val nonce: ByteArray = Crypto.randomBytes(),
) {
    private val publicKey = Crypto.rawPublicKey(keyPair.public)

    class SignedIn(val response: ByteArray, val channel: SecureChannel)

    fun hello(): ByteArray = handshake(
        "auth.hello",
        "deviceID" to JsonPrimitive(phoneID),
        "publicKey" to base64(publicKey),
        "nonce" to base64(nonce),
    )

    fun signIn(challenge: HandshakeMessage.AuthChallenge): SignedIn {
        if (challenge.computerID != computerID) {
            throw ProtocolException(ProtocolException.Reason.UNEXPECTED_COMPUTER, "Connected to a different computer than expected.")
        }
        requireNonce(challenge.nonce)
        val secret = Crypto.sharedSecret(keyPair.private, challenge.publicKey)
        val hash = Crypto.transcriptHash(
            "macremote.auth.v1",
            phoneID.toByteArray(), computerID.toByteArray(), publicKey, challenge.publicKey, nonce, challenge.nonce,
        )
        fun key(info: String) = Crypto.deriveKey(credential + secret, hash, info)

        val proofKey = key("macremote.auth.proof.v1")
        if (!Crypto.matches(Crypto.hmac(proofKey, "server", hash), challenge.proof)) {
            throw ProtocolException(ProtocolException.Reason.INVALID_PROOF, "The computer couldn’t prove it’s paired.")
        }
        return SignedIn(
            response = handshake("auth.response", "proof" to base64(Crypto.hmac(proofKey, "client", hash))),
            channel = SecureChannel(sendKey = key("macremote.session.c2s.v1"), receiveKey = key("macremote.session.s2c.v1")),
        )
    }
}
