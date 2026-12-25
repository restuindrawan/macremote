package dev.restubuilds.macremote.protocol

import java.nio.ByteBuffer
import java.security.GeneralSecurityException
import javax.crypto.Cipher

/**
 * Encryption after sign-in. A frame is `counter (8 bytes) ‖ ciphertext ‖ tag (16 bytes)`. Counters
 * have to arrive in order, so a repeated, missing or changed frame is refused.
 */
internal class SecureChannel(private val sendKey: ByteArray, private val receiveKey: ByteArray) {
    private var sendCounter = 0L
    private var receiveCounter = 0L

    fun seal(plaintext: ByteArray): ByteArray {
        val counter = counterBytes(sendCounter++)
        return counter + Crypto.chaCha20Poly1305(Cipher.ENCRYPT_MODE, sendKey, nonce(counter), counter + LABEL, plaintext)
    }

    fun open(frame: ByteArray): ByteArray {
        if (frame.size < COUNTER_SIZE + TAG_SIZE) decryptionFailed()
        val counter = frame.copyOf(COUNTER_SIZE)
        if (ByteBuffer.wrap(counter).getLong() != receiveCounter) {
            throw ProtocolException(ProtocolException.Reason.REPLAY, "A message arrived out of order or more than once.")
        }
        val sealed = frame.copyOfRange(COUNTER_SIZE, frame.size)
        val plaintext = try {
            Crypto.chaCha20Poly1305(Cipher.DECRYPT_MODE, receiveKey, nonce(counter), counter + LABEL, sealed)
        } catch (_: GeneralSecurityException) {
            decryptionFailed()
        }
        receiveCounter++
        return plaintext
    }

    override fun toString() = "SecureChannel"

    private fun decryptionFailed(): Nothing =
        throw ProtocolException(ProtocolException.Reason.DECRYPTION_FAILED, "A message failed its integrity check.")

    private fun counterBytes(value: Long) = ByteBuffer.allocate(COUNTER_SIZE).putLong(value).array()

    private fun nonce(counter: ByteArray) = ByteArray(4) + counter

    private companion object {
        const val COUNTER_SIZE = 8
        const val TAG_SIZE = 16
        val LABEL = "macremote.frame.v1".toByteArray()
    }
}
