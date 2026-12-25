@file:OptIn(ExperimentalCoroutinesApi::class)

package dev.restubuilds.macremote.remote

import dev.restubuilds.macremote.protocol.Command
import dev.restubuilds.macremote.protocol.Crypto
import dev.restubuilds.macremote.protocol.Frame
import dev.restubuilds.macremote.protocol.MAX_HANDSHAKE_BYTES
import dev.restubuilds.macremote.protocol.ReceivedCommand
import dev.restubuilds.macremote.protocol.SecureChannel
import dev.restubuilds.macremote.protocol.bytes
import dev.restubuilds.macremote.protocol.obj
import dev.restubuilds.macremote.protocol.parseMessage
import dev.restubuilds.macremote.protocol.readCommand
import dev.restubuilds.macremote.protocol.string
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.testTimeSource
import java.nio.ByteBuffer
import java.util.Base64

// The other side of the connection, in memory and in virtual time.

/** A computer with MacRemote Companion. It checks the phone as strictly as a real one. */
internal class PretendComputer(var id: String = "pc-1", var name: String = "Living Room PC") {
    /** The phones it knows, with their keys. */
    val phones = mutableMapOf<String, ByteArray>()

    /** Everything the phone told it to do, except pings. */
    val commands = mutableListOf<Command>()
    var pings = 0
    var lastCode: String? = null

    /** Refuses with this code and message instead of answering. */
    var refusal: Pair<String, String>? = null
    var isSilent = false
    var wrongConfirmation = false
    var wrongProof = false
    var commandError: Pair<String, String>? = null

    inner class Side(private val connection: PretendConnection) {
        private val keys = Crypto.newKeyPair()
        private val publicKey = Crypto.rawPublicKey(keys.public)
        private val nonce = Crypto.randomBytes()
        private var phoneID = ""
        private var commitment = ByteArray(0)
        private var credential = ByteArray(0)
        private var hash = ByteArray(0)
        private var expectedProof = ByteArray(0)
        private var pending: SecureChannel? = null
        var channel: SecureChannel? = null
            private set

        fun receive(frame: Frame) {
            if (isSilent) return
            when (frame.kind) {
                Frame.Kind.PLAIN -> receivePlain(frame.payload)
                Frame.Kind.ENCRYPTED -> receive(readCommand(channel!!.open(frame.payload)))
            }
        }

        private fun receivePlain(bytes: ByteArray) {
            val message = parseMessage(bytes, MAX_HANDSHAKE_BYTES)
            val payload = message.obj("payload")
            refusal?.let { (code, text) -> return refuse(code, text) }
            when (message.string("step")) {
                "pair.request" -> {
                    phoneID = payload.string("deviceID")
                    commitment = payload.bytes("commitment")
                    plain("pair.challenge", """"macID":"$id","macName":"$name","publicKey":"${text(publicKey)}","nonce":"${text(nonce)}"""")
                }
                "pair.reveal" -> {
                    val phoneKey = payload.bytes("publicKey")
                    val phoneNonce = payload.bytes("nonce")
                    check(Crypto.sha256("macremote.pair.commitment.v1".toByteArray() + phoneKey + phoneNonce).contentEquals(commitment))
                    val secret = Crypto.sharedSecret(keys.private, phoneKey)
                    hash = Crypto.transcriptHash(
                        "macremote.pair.v1", phoneID.toByteArray(), id.toByteArray(), phoneKey, publicKey, phoneNonce, nonce,
                    )
                    val digest = Crypto.hmac(Crypto.deriveKey(secret, hash, "macremote.pair.code.v1"), hash)
                    val number = Integer.toUnsignedLong(ByteBuffer.wrap(digest).getInt()) % 1_000_000
                    lastCode = "%06d".format(number)
                    credential = Crypto.deriveKey(secret, hash, "macremote.pair.credential.v1")
                    plain("pair.awaitingApproval", "")
                }
                "auth.hello" -> {
                    phoneID = payload.string("deviceID")
                    val key = phones[phoneID] ?: return refuse("unknownDevice", "This phone isn’t paired with this PC.")
                    val phoneKey = payload.bytes("publicKey")
                    hash = Crypto.transcriptHash(
                        "macremote.auth.v1", phoneID.toByteArray(), id.toByteArray(), phoneKey, publicKey, payload.bytes("nonce"), nonce,
                    )
                    val secret = key + Crypto.sharedSecret(keys.private, phoneKey)
                    val proofKey = Crypto.deriveKey(secret, hash, "macremote.auth.proof.v1")
                    val proof = Crypto.hmac(proofKey, "server", if (wrongProof) ByteArray(32) else hash)
                    expectedProof = Crypto.hmac(proofKey, "client", hash)
                    pending = SecureChannel(
                        sendKey = Crypto.deriveKey(secret, hash, "macremote.session.s2c.v1"),
                        receiveKey = Crypto.deriveKey(secret, hash, "macremote.session.c2s.v1"),
                    )
                    plain(
                        "auth.challenge",
                        """"macID":"$id","macName":"$name","publicKey":"${text(publicKey)}","nonce":"${text(nonce)}","proof":"${text(proof)}"""",
                    )
                }
                "auth.response" -> {
                    check(Crypto.matches(expectedProof, payload.bytes("proof")))
                    channel = pending
                    sendStatus("Notepad")
                }
            }
        }

        /** The person at the computer confirms the code. */
        fun approve() {
            val confirmation = Crypto.hmac(credential, "macremote.pair.confirm.v1", if (wrongConfirmation) ByteArray(32) else hash)
            phones[phoneID] = credential
            plain("pair.complete", """"confirmation":"${text(confirmation)}"""")
        }

        private fun receive(received: ReceivedCommand) {
            if (received.command == Command.Ping) pings++ else commands += received.command
            val error = commandError.takeIf { received.command != Command.Ping }
            when {
                error != null -> encrypted(
                    """{"version":1,"type":"response","id":"${received.id}","success":false,
                        "error":{"code":"${error.first}","message":"${error.second}"}}""",
                )
                !received.command.isStreaming ->
                    encrypted("""{"version":1,"type":"response","id":"${received.id}","success":true}""")
            }
        }

        fun sendStatus(frontApp: String) = encrypted(
            """{"version":1,"type":"event","event":"mac.status","payload":{"macName":"$name","frontmostApp":"$frontApp",
                "isMuted":false,"canControlVolume":true,"inputPermissionGranted":true,"platform":"windows"}}""",
        )

        fun refuse(code: String, message: String) = plain("failure", """"code":"$code","message":"$message"""")

        fun plain(step: String, payload: String) =
            plain("""{"version":1,"type":"handshake","step":"$step","payload":{$payload}}""")

        fun plain(json: String) = connection.deliver(Frame(Frame.Kind.PLAIN, json.toByteArray()))

        fun encrypted(json: String) = connection.deliver(Frame(Frame.Kind.ENCRYPTED, channel!!.seal(json.toByteArray())))
    }

    private fun text(bytes: ByteArray) = Base64.getEncoder().encodeToString(bytes)
}

internal class PretendConnection(
    val addresses: List<Address>,
    /** Virtual milliseconds. */
    val openedAt: Long,
    private val scope: CoroutineScope,
    private val listener: Connection.Listener,
) : Connection {
    var computer: PretendComputer.Side? = null
        private set
    val sent = mutableListOf<Frame>()
    var isClosed = false
        private set

    /** The steps the phone sent before encryption. */
    val steps get() = sent.filter { it.kind == Frame.Kind.PLAIN }
        .map { parseMessage(it.payload, MAX_HANDSHAKE_BYTES).string("step") }

    fun answer(address: Address, computer: PretendComputer) {
        this.computer = computer.Side(this)
        listener.onReady(address)
    }

    /** Also delivers after closing, like a frame that was already on its way. The session has to ignore it. */
    fun deliver(frame: Frame) {
        scope.launch { listener.onFrame(frame) }
    }

    /** The other side or the network ends it. */
    fun drop() {
        scope.launch { listener.onClosed() }
    }

    override fun send(frame: Frame) {
        check(!isClosed) { "Sent on a closed connection" }
        sent += frame
        computer?.let { side -> scope.launch { side.receive(frame) } }
    }

    override fun close() {
        isClosed = true
    }
}

/** Addresses without a computer refuse the connection, or never answer when [isUnreachable]. */
internal class PretendNetwork(private val test: TestScope) : Connector {
    val computers = mutableMapOf<Address, PretendComputer>()
    val connections = mutableListOf<PretendConnection>()
    var isUnreachable = false

    override fun open(addresses: List<Address>, scope: CoroutineScope, listener: Connection.Listener): Connection {
        val connection = PretendConnection(addresses, test.currentTime, scope, listener)
        connections += connection
        scope.launch {
            val address = addresses.firstOrNull(computers::containsKey)
            when {
                isUnreachable -> Unit
                address != null -> connection.answer(address, computers.getValue(address))
                else -> listener.onClosed()
            }
        }
        return connection
    }
}

internal class MemoryStore : ComputerStore {
    override val phoneID = "phone-1"
    override var computers = emptyList<SavedComputer>()
        private set
    override var selectedID: String? = null
    var saves = 0
        private set

    override fun save(computer: SavedComputer) {
        saves++
        val index = computers.indexOfFirst { it.id == computer.id }
        computers = if (index < 0) computers + computer else computers.toMutableList().also { it[index] = computer }
    }

    override fun forget(computerID: String) {
        computers = computers.filterNot { it.id == computerID }
    }
}

internal class PretendDiscovery : Discovery {
    override val found = MutableStateFlow(emptyList<FoundComputer>())
    override val isBrowsing = MutableStateFlow(false)
    var restarts = 0
        private set

    override fun start() {
        isBrowsing.value = true
    }

    override fun stop() {
        isBrowsing.value = false
        found.value = emptyList()
    }

    override fun restart() {
        restarts++
    }
}

/** A phone with its session, and the network it's on. */
internal class Phone(val test: TestScope) {
    val network = PretendNetwork(test)
    val store = MemoryStore()
    val discovery = PretendDiscovery()
    val haptics = mutableListOf<Haptic>()

    val session by lazy {
        RemoteSession(test.backgroundScope, store, discovery, "Test Phone", test.testTimeSource, network).also { session ->
            test.backgroundScope.launch(UnconfinedTestDispatcher(test.testScheduler)) { session.haptics.collect(haptics::add) }
        }
    }
    val state get() = session.state.value
    val phase get() = state.phase
    val failure get() = (phase as? Phase.Failed)?.failure
    val connection get() = network.connections.last()

    /** Puts a computer on the network at an address. */
    fun computer(id: String = "pc-1", name: String = "Living Room PC", address: Address = ADDRESS) =
        PretendComputer(id, name).also { network.computers[address] = it }

    /** Pairs with a computer without going through pairing. */
    fun remember(computer: PretendComputer, typed: Address? = null, last: Address? = ADDRESS) {
        val credential = Crypto.randomBytes()
        computer.phones[store.phoneID] = credential
        store.save(SavedComputer(computer.id, computer.name, credential, typed, last))
        store.selectedID = computer.id
    }

    fun find(computer: PretendComputer, address: Address = ADDRESS) = FoundComputer(computer.id, computer.name, listOf(address.host), address.port)

    /** Starts with a paired computer and waits until it's connected. */
    fun connected(): PretendComputer {
        val computer = computer()
        remember(computer)
        session
        test.runCurrent()
        check(phase == Phase.Connected) { "Not connected: $phase" }
        return computer
    }

    /** Starts pairing and stops where the code is on both screens. */
    fun showingCode(): PretendComputer {
        val computer = computer()
        session.pair(find(computer))
        test.runCurrent()
        check((phase as? Phase.Pairing)?.code != null) { "No code: $phase" }
        return computer
    }

    companion object {
        val ADDRESS = Address("192.168.1.20", 47863)
        val OTHER_ADDRESS = Address("10.0.0.5", 47863)
    }
}

internal fun phoneTest(body: suspend Phone.() -> Unit) = runTest { Phone(this).body() }
