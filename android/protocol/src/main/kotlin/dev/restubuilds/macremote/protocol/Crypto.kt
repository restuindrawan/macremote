package dev.restubuilds.macremote.protocol

import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.security.GeneralSecurityException
import java.security.KeyFactory
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.PrivateKey
import java.security.PublicKey
import java.security.SecureRandom
import java.security.spec.PKCS8EncodedKeySpec
import java.security.spec.X509EncodedKeySpec
import javax.crypto.Cipher
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.IvParameterSpec
import javax.crypto.spec.SecretKeySpec

/** The formulas of the protocol, with what Java and Android have built in. */
internal object Crypto {
    private const val HMAC = "HmacSHA256"

    // Java wants keys in an envelope; the protocol sends the 32 bytes inside.
    private val PUBLIC_KEY_PREFIX = byteArrayOf(0x30, 0x2a, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x6e, 0x03, 0x21, 0x00)
    private val PRIVATE_KEY_PREFIX =
        byteArrayOf(0x30, 0x2e, 0x02, 0x01, 0x00, 0x30, 0x05, 0x06, 0x03, 0x2b, 0x65, 0x6e, 0x04, 0x22, 0x04, 0x20)

    private val random = SecureRandom()

    fun randomBytes(count: Int = KEY_LENGTH) = ByteArray(count).also(random::nextBytes)

    /** A new key for one exchange. X25519 is the default of XDH on Android and in the JDK. */
    fun newKeyPair(): KeyPair = KeyPairGenerator.getInstance("XDH").generateKeyPair()

    fun rawPublicKey(key: PublicKey): ByteArray = key.encoded.takeLast(KEY_LENGTH).toByteArray()

    fun privateKey(raw: ByteArray): PrivateKey =
        KeyFactory.getInstance("XDH").generatePrivate(PKCS8EncodedKeySpec(PRIVATE_KEY_PREFIX + raw))

    fun sharedSecret(privateKey: PrivateKey, otherPublicKey: ByteArray): ByteArray {
        if (otherPublicKey.size != KEY_LENGTH) malformed("Invalid public key.")
        val secret = try {
            val other = KeyFactory.getInstance("XDH").generatePublic(X509EncodedKeySpec(PUBLIC_KEY_PREFIX + otherPublicKey))
            KeyAgreement.getInstance("XDH").run {
                init(privateKey)
                doPhase(other, true)
                generateSecret()
            }
        } catch (_: GeneralSecurityException) {
            malformed("Invalid public key.")
        }
        // Some keys give the same result with every other key.
        if (secret.all { it == 0.toByte() }) malformed("Invalid public key.")
        return secret
    }

    fun sha256(data: ByteArray): ByteArray = MessageDigest.getInstance("SHA-256").digest(data)

    fun hmac(key: ByteArray, data: ByteArray): ByteArray = Mac.getInstance(HMAC).run {
        init(SecretKeySpec(key, HMAC))
        doFinal(data)
    }

    fun hmac(key: ByteArray, label: String, data: ByteArray) = hmac(key, label.toByteArray() + data)

    /** Compares without giving away through its duration how much was right. */
    fun matches(expected: ByteArray, actual: ByteArray): Boolean = MessageDigest.isEqual(expected, actual)

    /** HKDF-SHA256 for one block, which is all the protocol needs. */
    fun deriveKey(secret: ByteArray, salt: ByteArray, info: String): ByteArray =
        hmac(hmac(salt, secret), info.toByteArray() + byteArrayOf(1))

    /** SHA-256 over all parts, each with its length in front. */
    fun transcriptHash(label: String, vararg parts: ByteArray): ByteArray {
        val bytes = ByteArrayOutputStream()
        for (part in listOf(label.toByteArray(), *parts)) {
            bytes.write(ByteBuffer.allocate(Int.SIZE_BYTES).putInt(part.size).array())
            bytes.write(part)
        }
        return sha256(bytes.toByteArray())
    }

    fun chaCha20Poly1305(mode: Int, key: ByteArray, nonce: ByteArray, extraData: ByteArray, input: ByteArray): ByteArray =
        Cipher.getInstance(cipherName).run {
            init(mode, SecretKeySpec(key, "ChaCha20"), IvParameterSpec(nonce))
            updateAAD(extraData)
            doFinal(input)
        }

    /** Android and the JDK call the same cipher by different names. */
    private val cipherName: String by lazy {
        val names = listOf("ChaCha20/Poly1305/NoPadding", "ChaCha20-Poly1305")
        names.firstOrNull { name ->
            try {
                Cipher.getInstance(name)
                true
            } catch (_: GeneralSecurityException) {
                false
            }
        } ?: names.last()
    }
}
