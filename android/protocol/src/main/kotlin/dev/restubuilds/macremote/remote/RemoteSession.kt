package dev.restubuilds.macremote.remote

import dev.restubuilds.macremote.protocol.AuthClient
import dev.restubuilds.macremote.protocol.Command
import dev.restubuilds.macremote.protocol.ComputerMessage
import dev.restubuilds.macremote.protocol.ErrorInfo
import dev.restubuilds.macremote.protocol.Frame
import dev.restubuilds.macremote.protocol.HandshakeMessage
import dev.restubuilds.macremote.protocol.MessageCodec
import dev.restubuilds.macremote.protocol.PairingClient
import dev.restubuilds.macremote.protocol.PairingResult
import dev.restubuilds.macremote.protocol.ProtocolException
import dev.restubuilds.macremote.protocol.SecureChannel
import dev.restubuilds.macremote.protocol.cleanName
import dev.restubuilds.macremote.protocol.isAcceptable
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.channels.BufferOverflow
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import java.util.UUID
import kotlin.time.ComparableTimeMark
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds
import kotlin.time.TimeSource

/**
 * The real connection. [scope] has to run on one thread, the one that calls it.
 *
 * It starts right away: it looks for computers and connects to the selected one.
 *
 * @param phoneName the name the computer shows while pairing
 */
class RemoteSession internal constructor(
    private val scope: CoroutineScope,
    private val store: ComputerStore,
    private val discovery: Discovery,
    private val phoneName: String,
    private val time: TimeSource.WithComparableMarks,
    private val connector: Connector,
) : Remote {
    constructor(
        scope: CoroutineScope,
        store: ComputerStore,
        discovery: Discovery,
        phoneName: String,
        time: TimeSource.WithComparableMarks = TimeSource.Monotonic,
    ) : this(scope, store, discovery, phoneName, time, FrameConnection.connector)

    /** Which computer the user wants. */
    private sealed interface Target {
        class Pair(val name: String, val addresses: List<Address>, val typedAddress: Address?) : Target
        class Paired(val computerID: String) : Target
    }

    private sealed interface Step {
        data object None : Step
        class PairingRequested(val client: PairingClient) : Step
        class CodeShown(val result: PairingResult) : Step
        class SigningIn(val client: AuthClient) : Step
        data object SignedIn : Step
    }

    private val _state = MutableStateFlow(RemoteState())
    override val state: StateFlow<RemoteState> = _state.asStateFlow()

    private val _haptics = MutableSharedFlow<Haptic>(extraBufferCapacity = 16, onBufferOverflow = BufferOverflow.DROP_OLDEST)
    override val haptics: SharedFlow<Haptic> = _haptics.asSharedFlow()

    private var target: Target? = null
    private var isForeground = true

    // One connection attempt. All of it goes away together.
    private var connection: Connection? = null
    private var connectedAddress: Address? = null
    private var step: Step = Step.None
    private var channel: SecureChannel? = null
    private var lastReceived: ComparableTimeMark = time.markNow()
    private var handshakeTimeout: Job? = null
    private var heartbeat: Job? = null

    private var retry: Job? = null
    private var recovery: Job? = null
    private val errorsShown = mutableMapOf<ErrorInfo, ComparableTimeMark>()

    init {
        publishComputers()
        scope.launch {
            discovery.found.collect {
                update { copy(found = it) }
                discoveryChanged()
            }
        }
        scope.launch { discovery.isBrowsing.collect { update { copy(isBrowsing = it) } } }
        discovery.start()
        store.selectedID?.let(::connect)
    }

    // What the user does

    override fun pair(computer: FoundComputer) = pair(computer.name, computer.addresses, typedAddress = null)

    override fun connect(computerID: String) {
        if (savedComputer(computerID) == null) return
        if ((target as? Target.Paired)?.computerID != computerID) update { copy(status = null) }
        store.selectedID = computerID
        target = Target.Paired(computerID)
        publishComputers()
        resetAttempts()
        begin()
    }

    override fun connectByAddress(host: String, port: Int) {
        val address = Address(host.trim(), port)
        if (address.host.isEmpty() || port !in 1..65535) return
        val known = store.computers.firstOrNull { it.typedAddress == address }
        if (known != null) {
            connect(known.id)
        } else {
            pair(address.host, listOf(address), typedAddress = address)
        }
    }

    override fun pairAgain() {
        val computer = store.selectedID?.let(::savedComputer) ?: return
        val addresses = foundAddresses(computer.id) ?: computer.typedAddress?.let(::listOf)
        if (addresses == null) {
            setPhase(Phase.Failed(Failures.notFound(computer.name)))
        } else {
            pair(computer.name, addresses, computer.typedAddress)
        }
    }

    override fun cancelPairing() {
        val phase = state.value.phase
        if (phase !is Phase.Pairing && phase !is Phase.Failed) return
        disconnect()
        val selected = store.selectedID?.let(::savedComputer)
        if (selected != null) {
            connect(selected.id)
        } else {
            becomeIdle()
        }
    }

    override fun retryNow() {
        resetAttempts()
        begin()
    }

    override fun forget(computerID: String) {
        if ((target as? Target.Paired)?.computerID == computerID) {
            disconnect()
            retry?.cancel()
            becomeIdle()
        }
        store.forget(computerID)
        if (store.selectedID?.let(::savedComputer) == null) {
            store.selectedID = store.computers.firstOrNull()?.id
        }
        publishComputers()
        if (target == null) store.selectedID?.let(::connect)
    }

    override fun setForeground(isForeground: Boolean) {
        if (this.isForeground == isForeground) return
        this.isForeground = isForeground
        val isPairing = state.value.isPairing
        if (isForeground) {
            discovery.start()
            resetAttempts()
            // An interrupted pairing doesn't start again by itself: the computer would ask once more.
            if (target is Target.Paired) {
                beginRecovery(Phase.Connecting)
                begin()
            }
        } else {
            retry?.cancel()
            disconnect()
            discovery.stop()
            if (isPairing) {
                setPhase(Phase.Failed(Failures.pairingInterrupted))
            } else if (target is Target.Paired) {
                setPhase(Phase.Connecting)
            }
        }
    }

    override fun networkAvailable() {
        if (!isForeground) return
        val phase = state.value.phase
        if (phase == Phase.Reconnecting || phase == Phase.Searching) {
            discovery.restart()
            resetAttempts()
            begin()
        }
    }

    // Commands

    override fun perform(command: Command, feedback: Haptic?): Boolean {
        val wasSent = send(command)
        if (wasSent) {
            feedback?.let(_haptics::tryEmit)
        } else if (!command.isStreaming && !state.value.isRecovering) {
            // During a quick reconnect a missed tap isn't worth an error.
            _haptics.tryEmit(Haptic.ERROR)
        }
        return wasSent
    }

    override fun send(command: Command): Boolean {
        if (!state.value.isConnected || !command.isAcceptable()) return false
        val connection = connection ?: return false
        val channel = channel ?: return false
        // The frame belongs to this connection. It's never sent again on another one.
        val message = MessageCodec.encode(command, UUID.randomUUID().toString())
        connection.send(Frame(Frame.Kind.ENCRYPTED, channel.seal(message)))
        return true
    }

    override fun dismissCommandError() = update { copy(commandError = null) }

    // Connecting

    private fun pair(name: String, addresses: List<Address>, typedAddress: Address?) {
        target = Target.Pair(name, addresses, typedAddress)
        update { copy(status = null) }
        begin()
    }

    private fun begin() {
        disconnect()
        retry?.cancel()
        if (!isForeground) return
        when (val target = target) {
            null -> return
            is Target.Pair -> {
                update { copy(computerName = target.name) }
                step = Step.PairingRequested(PairingClient(store.phoneID, phoneName))
                setPhase(Phase.Pairing(code = null))
                open(target.addresses)
            }
            is Target.Paired -> {
                val computer = savedComputer(target.computerID) ?: return becomeIdle()
                update { copy(computerName = computer.name) }
                val addresses = addresses(computer) ?: return setPhase(Phase.Searching)
                step = Step.SigningIn(AuthClient(store.phoneID, computer.id, computer.credential))
                if (state.value.phase != Phase.Reconnecting) setPhase(Phase.Connecting)
                open(addresses)
            }
        }
    }

    /**
     * Prefers where the computer was found just now, or last time when discovery hasn't caught up.
     * Takes turns with an address the user typed in.
     */
    private fun addresses(computer: SavedComputer): List<Address>? {
        val found = foundAddresses(computer.id) ?: computer.lastAddress?.let(::listOf)
        val typed = computer.typedAddress?.let(::listOf)
        return if (found != null && typed != null) {
            if (state.value.reconnectAttempts % 2 == 0) found else typed
        } else {
            found ?: typed
        }
    }

    private fun foundAddresses(computerID: String): List<Address>? =
        discovery.found.value.firstOrNull { it.id == computerID }?.addresses?.ifEmpty { null }

    private fun open(addresses: List<Address>) {
        val listener = Listener()
        connection = connector.open(addresses, scope, listener).also { listener.connection = it }
        startHandshakeTimeout(HANDSHAKE_TIMEOUT)
    }

    /** Hears only the current connection, not one that was given up. */
    private inner class Listener : Connection.Listener {
        var connection: Connection? = null
        private val isCurrent get() = connection != null && connection === this@RemoteSession.connection

        override fun onReady(address: Address) {
            if (isCurrent) connected(address)
        }

        override fun onFrame(frame: Frame) {
            if (isCurrent) receive(frame)
        }

        override fun onClosed() {
            if (isCurrent) connectionClosed()
        }
    }

    private fun connected(address: Address) {
        connectedAddress = address
        lastReceived = time.markNow()
        when (val step = step) {
            is Step.PairingRequested -> sendPlain(step.client.request())
            is Step.SigningIn -> sendPlain(step.client.hello())
            else -> Unit
        }
    }

    private fun connectionClosed() {
        if (state.value.isPairing) {
            fail(Failures.pairingDidNotFinish)
        } else {
            reconnectLater()
        }
    }

    private fun disconnect() {
        connection?.close()
        connection = null
        connectedAddress = null
        channel = null
        step = Step.None
        heartbeat?.cancel()
        handshakeTimeout?.cancel()
    }

    private fun fail(failure: Failure) {
        disconnect()
        retry?.cancel()
        setPhase(Phase.Failed(failure))
        _haptics.tryEmit(Haptic.ERROR)
    }

    private fun reconnectLater() {
        disconnect()
        if (!isForeground || target !is Target.Paired) return
        val attempts = state.value.reconnectAttempts
        update { copy(reconnectAttempts = attempts + 1) }
        setPhase(Phase.Reconnecting)
        retry?.cancel()
        retry = scope.launch {
            delay(RECONNECT_DELAYS[attempts.coerceAtMost(RECONNECT_DELAYS.lastIndex)])
            begin()
        }
    }

    private fun startHandshakeTimeout(duration: Duration) {
        handshakeTimeout?.cancel()
        handshakeTimeout = scope.launch {
            delay(duration)
            if (state.value.isPairing) {
                fail(Failures.noResponse)
            } else if (!state.value.isConnected) {
                reconnectLater()
            }
        }
    }

    // Pairing and signing in

    private fun sendPlain(message: ByteArray) {
        connection?.send(Frame(Frame.Kind.PLAIN, message))
    }

    private fun receive(frame: Frame) {
        lastReceived = time.markNow()
        when (frame.kind) {
            Frame.Kind.PLAIN -> receivePlain(frame.payload)
            Frame.Kind.ENCRYPTED -> receiveEncrypted(frame.payload)
        }
    }

    private fun receivePlain(payload: ByteArray) {
        try {
            handle(HandshakeMessage.decode(payload))
        } catch (error: ProtocolException) {
            fail(
                when (error.reason) {
                    ProtocolException.Reason.UNSUPPORTED_VERSION -> Failures.updateNeeded(error.message.orEmpty())
                    else -> Failures.unexpectedAnswer
                },
            )
        }
    }

    private fun handle(message: HandshakeMessage) {
        val step = step
        when {
            message is HandshakeMessage.Refused -> fail(Failures.refused(message, state.value.computerName ?: "The computer"))

            step is Step.PairingRequested && message is HandshakeMessage.PairChallenge -> {
                val result = orFail { step.client.result(message) } ?: return
                this.step = Step.CodeShown(result)
                sendPlain(step.client.reveal())
                update { copy(computerName = result.computerName) }
                setPhase(Phase.Pairing(result.code))
                _haptics.tryEmit(Haptic.PRESS)
            }

            // A person compares the codes now.
            step is Step.CodeShown && message is HandshakeMessage.AwaitingApproval -> startHandshakeTimeout(APPROVAL_TIMEOUT)

            step is Step.CodeShown && message is HandshakeMessage.PairComplete ->
                if (step.result.isConfirmedBy(message)) completePairing(step.result) else fail(Failures.notVerified)

            step is Step.SigningIn && message is HandshakeMessage.AuthChallenge -> {
                val signedIn = orFail { step.client.signIn(message) } ?: return
                channel = signedIn.channel
                this.step = Step.SignedIn
                sendPlain(signedIn.response)
                refreshName(step.client.computerID, message.computerName)
            }

            else -> fail(Failures.unexpectedAnswer)
        }
    }

    /** Refuses a computer whose keys, proof or identity aren't right. */
    private fun <T> orFail(block: () -> T): T? = try {
        block()
    } catch (error: ProtocolException) {
        fail(
            when (error.reason) {
                ProtocolException.Reason.UNEXPECTED_COMPUTER -> Failures.differentComputer
                else -> Failures.notVerified
            },
        )
        null
    }

    private fun completePairing(result: PairingResult) {
        val existing = savedComputer(result.computerID)
        val computer = SavedComputer(
            id = result.computerID,
            name = result.computerName,
            credential = result.credential,
            typedAddress = (target as? Target.Pair)?.typedAddress ?: existing?.typedAddress,
            lastAddress = connectedAddress ?: existing?.lastAddress,
        )
        store.save(computer)
        store.selectedID = computer.id
        target = Target.Paired(computer.id)
        publishComputers()
        resetAttempts()

        // Signs in with the new key on the same connection.
        val client = AuthClient(store.phoneID, computer.id, computer.credential)
        step = Step.SigningIn(client)
        setPhase(Phase.Connecting)
        sendPlain(client.hello())
        startHandshakeTimeout(HANDSHAKE_TIMEOUT)
    }

    private fun refreshName(computerID: String, name: String) {
        val computer = savedComputer(computerID) ?: return
        val newName = cleanName(name, fallback = computer.name)
        if (newName == computer.name) return
        store.save(computer.with(name = newName))
        update { copy(computerName = newName) }
        publishComputers()
    }

    // Connected

    private fun receiveEncrypted(payload: ByteArray) {
        val plaintext = try {
            (channel ?: return).open(payload)
        } catch (_: ProtocolException) {
            // Somebody changed or repeated a frame. Only a fresh connection can be trusted again.
            reconnectLater()
            return
        }
        if (!state.value.isConnected) markConnected()
        val message = try {
            MessageCodec.decode(plaintext)
        } catch (_: ProtocolException) {
            // A newer companion may send things this app doesn't know.
            return
        }
        when (message) {
            is ComputerMessage.Status -> update { copy(status = message.status) }
            is ComputerMessage.Response -> message.error?.let(::show)
            is ComputerMessage.Unused -> Unit
        }
    }

    private fun markConnected() {
        handshakeTimeout?.cancel()
        val isReconnect = state.value.phase == Phase.Reconnecting
        rememberAddress()
        resetAttempts()
        setPhase(Phase.Connected)
        startHeartbeat()
        if (!isReconnect) _haptics.tryEmit(Haptic.SUCCESS)
    }

    /** Only here, once the computer has proven who it is. */
    private fun rememberAddress() {
        val computer = (target as? Target.Paired)?.let { savedComputer(it.computerID) } ?: return
        val address = connectedAddress ?: return
        if (computer.lastAddress != address) store.save(computer.with(lastAddress = address))
    }

    private fun startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = scope.launch {
            while (isActive) {
                delay(PING_INTERVAL)
                if (lastReceived.elapsedNow() > MAX_SILENCE) {
                    reconnectLater()
                    return@launch
                }
                send(Command.Ping)
            }
        }
    }

    /** Shows an error once. When a held key keeps failing, the repeats only vibrate. */
    private fun show(error: ErrorInfo) {
        _haptics.tryEmit(Haptic.WARNING)
        if (state.value.commandError != null) return
        errorsShown.values.removeAll { it.elapsedNow() >= SAME_ERROR_INTERVAL }
        if (error in errorsShown) return
        errorsShown[error] = time.markNow()
        update { copy(commandError = error) }
    }

    private fun discoveryChanged() {
        val state = state.value
        val computerID = (target as? Target.Paired)?.computerID ?: return
        if (foundAddresses(computerID) == null) return
        // While trying again, the computer may have come back with a new address.
        if (state.phase == Phase.Searching || state.phase == Phase.Reconnecting && state.reconnectAttempts >= 2) begin()
    }

    // State

    private inline fun update(change: RemoteState.() -> RemoteState) {
        _state.value = _state.value.change()
    }

    private fun setPhase(phase: Phase) {
        val isTrying = phase == Phase.Connecting || phase == Phase.Reconnecting || phase == Phase.Searching
        if (isTrying && state.value.isConnected) {
            beginRecovery(phase)
        } else {
            if (!isTrying) recovery?.cancel()
            update { copy(phase = phase, isRecovering = isRecovering && isTrying) }
        }
    }

    private fun beginRecovery(phase: Phase) {
        update { copy(phase = phase, isRecovering = true) }
        recovery?.cancel()
        recovery = scope.launch {
            delay(RECOVERY_GRACE)
            update { copy(isRecovering = false) }
        }
    }

    private fun becomeIdle() {
        target = null
        update { copy(computerName = null, status = null) }
        setPhase(Phase.Idle)
    }

    private fun resetAttempts() = update { copy(reconnectAttempts = 0) }

    private fun savedComputer(id: String): SavedComputer? = store.computers.firstOrNull { it.id == id }

    private fun publishComputers() = update {
        copy(computers = store.computers.map { PairedComputer(it.id, it.name) }, selectedID = store.selectedID)
    }

    private val FoundComputer.addresses get() = hosts.map { Address(it, port) }

    private companion object {
        val HANDSHAKE_TIMEOUT = 10.seconds
        val APPROVAL_TIMEOUT = 130.seconds
        val PING_INTERVAL = 3.seconds
        val MAX_SILENCE = 9.seconds
        val RECOVERY_GRACE = 2.5.seconds
        val SAME_ERROR_INTERVAL = 20.seconds
        val RECONNECT_DELAYS = listOf(300.milliseconds, 1.seconds, 2.seconds, 4.seconds, 8.seconds)
    }
}
