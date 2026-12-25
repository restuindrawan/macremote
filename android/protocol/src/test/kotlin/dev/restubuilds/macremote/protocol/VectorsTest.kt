package dev.restubuilds.macremote.protocol

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.DynamicTest
import org.junit.jupiter.api.DynamicTest.dynamicTest
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.TestFactory
import java.io.DataInputStream

/** Every case that the released apps wrote down has to come out the same here. */
class VectorsTest {
    @Test
    fun `protocol version`() = assertEquals(Vectors.all.number("protocolVersion").toInt(), ProtocolLimits.VERSION)

    @TestFactory
    fun commands(): List<DynamicTest> = Vectors.list("commands").map { case ->
        val json = case.string("json")
        dynamicTest(json.take(120)) {
            val received = readCommand(json.toByteArray())
            assertEquals(json(json), json(MessageCodec.encode(received.command, received.id)))
            assertEquals(case.boolean("answeredOnSuccess"), !received.command.isStreaming)
            assertTrue(received.command.isAcceptable())
        }
    }

    @Test
    fun `the commands cover every key and action`() {
        val commands = Vectors.list("commands").map { readCommand(it.string("json").toByteArray()).command }
        assertEquals(Key.entries.toSet(), commands.filterIsInstance<Command.PressKey>().map { it.key }.toSet())
        assertEquals(NavigationAction.entries.toSet(), commands.filterIsInstance<Command.Navigation>().map { it.action }.toSet())
        assertEquals(MediaAction.entries.toSet(), commands.filterIsInstance<Command.Media>().map { it.action }.toSet())
        assertEquals(SystemAction.entries.toSet(), commands.filterIsInstance<Command.System>().map { it.action }.toSet())
    }

    @TestFactory
    fun acceptOrRefuse(): List<DynamicTest> = Vectors.list("acceptOrRefuse").map { case ->
        val bytes = case.string("json").toByteArray()
        dynamicTest(case.string("json").take(120)) {
            val type = (runCatching { json(bytes) }.getOrNull() as? JsonObject)?.stringOrNull("type")
            val isFromComputer = type == "event" || type == "response"
            when {
                isFromComputer && case.boolean("accepted") -> {
                    val message = MessageCodec.decode(bytes)
                    val expected = MessageCodec.decode(case.string("readAs").toByteArray())
                    // The released app didn't know the platform yet.
                    val comparable = if (message is ComputerMessage.Status) {
                        ComputerMessage.Status(message.status.copy(platform = null))
                    } else {
                        message
                    }
                    assertEquals(expected, comparable)
                }
                isFromComputer -> assertThrows(ProtocolException::class.java) { MessageCodec.decode(bytes) }
                case.boolean("accepted") -> {
                    val received = readCommand(bytes)
                    assertEquals(json(case.string("readAs")), json(MessageCodec.encode(received.command, received.id)))
                }
                else -> {
                    val refused = assertThrows(CommandRefused::class.java) { readCommand(bytes) }
                    assertEquals(case.string("errorCode"), refused.code.wire)
                    assertEquals(case.stringOrNull("answerID"), refused.answerID)
                    // The app doesn't understand it either.
                    assertThrows(ProtocolException::class.java) { MessageCodec.decode(bytes) }
                }
            }
        }
    }

    @TestFactory
    fun acceptOrRefuseHandshake(): List<DynamicTest> = Vectors.list("acceptOrRefuseHandshake").map { case ->
        val bytes = case.string("json").toByteArray()
        dynamicTest(case.string("json").take(120)) {
            if (case.boolean("accepted")) {
                assertEquals(json(case.string("readAs")), written(HandshakeMessage.decode(bytes)))
            } else {
                val refused = assertThrows(ProtocolException::class.java) { HandshakeMessage.decode(bytes) }
                val isVersion = case.string("error").startsWith("unsupportedVersion")
                assertEquals(isVersion, refused.reason == ProtocolException.Reason.UNSUPPORTED_VERSION)
            }
        }
    }

    @TestFactory
    fun messagesFromComputer(): List<DynamicTest> = Vectors.list("messagesFromComputer").map { case ->
        dynamicTest(case.string("name")) {
            val expected = json(case.string("json")) as JsonObject
            when (val message = MessageCodec.decode(case.string("json").toByteArray())) {
                is ComputerMessage.Status -> assertEquals(expected["payload"], json(written(message.status).toString()))
                is ComputerMessage.Response -> {
                    assertEquals(expected.string("id"), message.id)
                    assertEquals(expected.boolean("success"), message.error == null)
                    assertEquals(expected.objectOrNull("error")?.string("code"), message.error?.code?.wire)
                    assertEquals(expected.objectOrNull("error")?.string("message"), message.error?.message)
                }
                is ComputerMessage.Unused -> assertEquals(expected.string("event"), message.event)
            }
        }
    }

    @TestFactory
    fun namesCleaned(): List<DynamicTest> = Vectors.list("namesCleaned").mapIndexed { index, case ->
        dynamicTest("name $index") { assertEquals(case.string("output"), cleanName(case.string("input"), fallback = "Mac")) }
    }

    @TestFactory
    fun pairing(): List<DynamicTest> = Vectors.list("pairing").map { case ->
        dynamicTest(case.string("name")) {
            val messages = case.obj("messages")
            val keys = keyPair(case.hex("phonePrivateKey"), case.hex("phonePublicKey"))
            val client = PairingClient(case.string("deviceID"), case.string("deviceName"), keys, case.hex("phoneNonce"))
            assertEquals(json(messages.string("pair.request")), json(client.request()))
            assertEquals(json(messages.string("pair.reveal")), json(client.reveal()))
            assertArrayEquals(case.hex("sharedSecret"), Crypto.sharedSecret(keys.private, case.hex("computerPublicKey")))
            val commitment = json(client.request()) as JsonObject
            assertArrayEquals(case.hex("commitment"), commitment.obj("payload").bytes("commitment"))

            val challenge = HandshakeMessage.decode(messages.string("pair.challenge").toByteArray())
            val result = client.result(challenge as HandshakeMessage.PairChallenge)
            assertEquals(case.string("macID"), result.computerID)
            assertEquals(case.string("macName"), result.computerName)
            assertEquals(case.string("code"), result.code)
            assertArrayEquals(case.hex("credential"), result.credential)
            assertArrayEquals(case.hex("transcriptHash"), result.transcriptHash)

            assertEquals(HandshakeMessage.AwaitingApproval, HandshakeMessage.decode(messages.string("pair.awaitingApproval").toByteArray()))
            val complete = HandshakeMessage.decode(messages.string("pair.complete").toByteArray()) as HandshakeMessage.PairComplete
            assertArrayEquals(case.hex("confirmation"), complete.confirmation)
            assertTrue(result.isConfirmedBy(complete))
            complete.confirmation[31] = (complete.confirmation[31] + 1).toByte()
            assertFalse(result.isConfirmedBy(complete))
        }
    }

    @Test
    fun authentication() {
        val case = Vectors.all.obj("authentication")
        val messages = case.obj("messages")
        val keys = keyPair(case.hex("phonePrivateKey"), case.hex("phonePublicKey"))
        val client = AuthClient(case.string("deviceID"), case.string("macID"), case.hex("credential"), keys, case.hex("phoneNonce"))
        assertEquals(json(messages.string("auth.hello")), json(client.hello()))

        val challenge = HandshakeMessage.decode(messages.string("auth.challenge").toByteArray()) as HandshakeMessage.AuthChallenge
        assertArrayEquals(case.hex("computerProof"), challenge.proof)
        val signedIn = client.signIn(challenge)
        assertEquals(json(messages.string("auth.response")), json(signedIn.response))
        assertArrayEquals(case.hex("phoneProof"), (json(signedIn.response) as JsonObject).obj("payload").bytes("proof"))

        // The steps in between, for whoever has to find out where something goes wrong.
        val secret = Crypto.sharedSecret(keys.private, case.hex("computerPublicKey"))
        assertArrayEquals(case.hex("sharedSecret"), secret)
        val hash = Crypto.transcriptHash(
            "macremote.auth.v1", case.string("deviceID").toByteArray(), case.string("macID").toByteArray(),
            case.hex("phonePublicKey"), case.hex("computerPublicKey"), case.hex("phoneNonce"), case.hex("computerNonce"),
        )
        assertArrayEquals(case.hex("transcriptHash"), hash)
        for ((name, info) in mapOf(
            "proofKey" to "macremote.auth.proof.v1",
            "phoneToComputerKey" to "macremote.session.c2s.v1",
            "computerToPhoneKey" to "macremote.session.s2c.v1",
        )) {
            assertArrayEquals(case.hex(name), Crypto.deriveKey(case.hex("credential") + secret, hash, info), name)
        }

        // The channel from sign-in has the right keys in the right direction.
        val sent = Vectors.list("phoneToComputerFrames").first()
        assertEquals(sent.string("frame"), signedIn.channel.seal(sent.string("plaintext").toByteArray()).toHex())
        val received = Vectors.list("computerToPhoneFrames").first()
        assertEquals(received.string("plaintext"), signedIn.channel.open(received.hex("frame")).decodeToString())

        val failure = HandshakeMessage.decode(messages.string("failure").toByteArray())
        assertEquals(json(messages.string("failure")), written(failure))
    }

    @TestFactory
    fun phoneToComputerFrames() = frames("phoneToComputerFrames", "phoneToComputerKey")

    @TestFactory
    fun computerToPhoneFrames() = frames("computerToPhoneFrames", "computerToPhoneKey")

    private fun frames(name: String, keyName: String): List<DynamicTest> {
        val key = Vectors.all.obj("authentication").hex(keyName)
        val sender = SecureChannel(sendKey = key, receiveKey = ByteArray(KEY_LENGTH))
        val receiver = SecureChannel(sendKey = ByteArray(KEY_LENGTH), receiveKey = key)
        return Vectors.list(name).mapIndexed { index, case ->
            assertEquals(index, case.number("counter").toInt())
            val sealed = sender.seal(case.string("plaintext").toByteArray())
            val wire = Frame(Frame.Kind.ENCRYPTED, sealed).encode()
            val read = Frame.read(DataInputStream(case.hex("onTheWire").inputStream()))!!
            val opened = receiver.open(read.payload).decodeToString()
            dynamicTest("frame $index") {
                assertEquals(case.string("frame"), sealed.toHex())
                assertEquals(case.string("onTheWire"), wire.toHex())
                assertEquals(Frame.Kind.ENCRYPTED, read.kind)
                assertEquals(case.string("plaintext"), opened)
            }
        }
    }

    @Test
    fun `plain frame`() {
        val case = Vectors.all.obj("plainFrameOnTheWire")
        assertEquals(case.string("onTheWire"), Frame(Frame.Kind.PLAIN, case.string("json").toByteArray()).encode().toHex())
        val read = Frame.read(DataInputStream(case.hex("onTheWire").inputStream()))!!
        assertEquals(Frame.Kind.PLAIN, read.kind)
        assertEquals(case.string("json"), read.payload.decodeToString())
    }

    /** What the app understood, as the message it came from. */
    private fun written(message: HandshakeMessage) = when (message) {
        HandshakeMessage.AwaitingApproval ->
            json("""{"version":1,"type":"handshake","step":"pair.awaitingApproval","payload":{}}""")
        is HandshakeMessage.Refused -> json(
            """{"version":1,"type":"handshake","step":"failure",
                "payload":{"code":"${message.code.wire}","message":"${message.message}"}}""",
        )
        else -> error("Not in the test data")
    }

    private fun written(status: ComputerStatus) = buildJsonObject {
        fun text(name: String, value: String?) = put(name, value?.let(::JsonPrimitive) ?: JsonNull)
        text("macName", status.computerName)
        text("frontmostApp", status.frontApp)
        text("frontmostBundleID", status.frontAppID)
        text("outputDevice", status.outputDevice)
        text("platform", status.platform)
        put("volume", status.volume?.let(::JsonPrimitive) ?: JsonNull)
        put("isMuted", JsonPrimitive(status.isMuted))
        put("canControlVolume", JsonPrimitive(status.canControlVolume))
        put("inputPermissionGranted", JsonPrimitive(status.inputPermissionGranted))
    }
}
