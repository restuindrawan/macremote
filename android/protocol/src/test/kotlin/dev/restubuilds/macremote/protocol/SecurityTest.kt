package dev.restubuilds.macremote.protocol

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Test
import java.io.DataInputStream
import java.io.IOException

/** What must be refused, beyond the shared test data. */
class SecurityTest {
    private val key = ByteArray(KEY_LENGTH) { 7 }
    private val sender = SecureChannel(sendKey = key, receiveKey = key)
    private val receiver = SecureChannel(sendKey = key, receiveKey = key)

    private fun reason(block: () -> Unit) = assertThrows(ProtocolException::class.java) { block() }.reason

    @Test
    fun `a repeated or skipped frame is refused`() {
        val first = sender.seal("one".toByteArray())
        val second = sender.seal("two".toByteArray())
        assertEquals(ProtocolException.Reason.REPLAY, reason { receiver.open(second) })
        assertEquals("one", receiver.open(first).decodeToString())
        assertEquals(ProtocolException.Reason.REPLAY, reason { receiver.open(first) })
        assertEquals("two", receiver.open(second).decodeToString())
    }

    @Test
    fun `a changed or short frame is refused`() {
        val frame = sender.seal("text".toByteArray())
        for (index in 8 until frame.size) {
            val changed = frame.copyOf().also { it[index] = (it[index] + 1).toByte() }
            assertEquals(ProtocolException.Reason.DECRYPTION_FAILED, reason { receiver.open(changed) })
        }
        assertEquals(ProtocolException.Reason.DECRYPTION_FAILED, reason { receiver.open(frame.copyOf(23)) })
        assertEquals("text", receiver.open(frame).decodeToString())
    }

    @Test
    fun `public keys that give everyone the same secret are refused`() {
        val phone = Crypto.newKeyPair()
        assertEquals(ProtocolException.Reason.MALFORMED, reason { Crypto.sharedSecret(phone.private, ByteArray(32)) })
        val one = ByteArray(32).also { it[0] = 1 }
        assertEquals(ProtocolException.Reason.MALFORMED, reason { Crypto.sharedSecret(phone.private, one) })
        assertEquals(ProtocolException.Reason.MALFORMED, reason { Crypto.sharedSecret(phone.private, ByteArray(31)) })
    }

    @Test
    fun `a challenge with a short nonce or no identifier is refused`() {
        val client = PairingClient("phone", "Phone")
        val publicKey = Crypto.rawPublicKey(Crypto.newKeyPair().public)
        fun challenge(id: String, nonce: ByteArray) = HandshakeMessage.PairChallenge(id, "PC", publicKey, nonce)
        assertEquals(ProtocolException.Reason.MALFORMED, reason { client.result(challenge("pc", ByteArray(31))) })
        assertEquals(ProtocolException.Reason.MALFORMED, reason { client.result(challenge("", ByteArray(32))) })
        assertEquals(ProtocolException.Reason.MALFORMED, reason { client.result(challenge("x".repeat(129), ByteArray(32))) })
        assertEquals("PC", client.result(challenge("x".repeat(128), ByteArray(32))).computerName)
    }

    @Test
    fun `messages over the limit are refused`() {
        val message = """{"version":1,"type":"handshake","step":"pair.awaitingApproval","x":"${"x".repeat(4096)}"}"""
        assertEquals(ProtocolException.Reason.TOO_LARGE, reason { HandshakeMessage.decode(message.toByteArray()) })
    }

    @Test
    fun `frames over the limit, of an unknown kind or cut off are refused`() {
        fun read(vararg bytes: Int) = Frame.read(DataInputStream(bytes.map(Int::toByte).toByteArray().inputStream()))
        assertThrows(IOException::class.java) { read(2, 0, 0x10, 0, 1) }
        assertThrows(IOException::class.java) { read(2, 0xff, 0xff, 0xff, 0xff) }
        assertThrows(IOException::class.java) { read(3, 0, 0, 0, 0) }
        assertThrows(IOException::class.java) { read(1, 0, 0, 0, 2, 65) }
        assertThrows(IOException::class.java) { read(1, 0, 0) }
        assertNull(read())
        assertEquals(0, read(1, 0, 0, 0, 0)!!.payload.size)
    }

    @Test
    fun `nothing secret in texts for logs`() {
        val secret = "hunter2"
        assertFalse(Command.Text(secret).toString().contains(secret))
        assertFalse(Command.PressKey(Key.Q).toString().contains("q", ignoreCase = true))
        val client = PairingClient("phone", "Phone")
        val challenge = HandshakeMessage.PairChallenge("pc", "PC", Crypto.rawPublicKey(Crypto.newKeyPair().public), ByteArray(32))
        val result = client.result(challenge)
        assertEquals("PairingResult", result.toString())
        assertEquals("SecureChannel", sender.toString())
        assertEquals("Frame(PLAIN, 7 bytes)", Frame(Frame.Kind.PLAIN, secret.toByteArray()).toString())
    }
}
