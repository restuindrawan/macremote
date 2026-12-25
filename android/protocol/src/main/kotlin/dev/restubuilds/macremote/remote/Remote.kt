package dev.restubuilds.macremote.remote

import dev.restubuilds.macremote.protocol.Command
import dev.restubuilds.macremote.protocol.ComputerStatus
import dev.restubuilds.macremote.protocol.ErrorInfo
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow

// What the connection and the screens know about each other. The screens only use Remote, so
// they also run with a pretend one. Everything here is called on one thread, on Android the
// main thread.

/** The connection to the selected computer. */
interface Remote {
    val state: StateFlow<RemoteState>

    /** Feedback for the fingers. */
    val haptics: SharedFlow<Haptic>

    /** Starts pairing with a computer found on the network. */
    fun pair(computer: FoundComputer)

    /** Connects to a paired computer and makes it the selected one. */
    fun connect(computerID: String)

    /** Connects by address. A computer that isn't paired yet gets paired. */
    fun connectByAddress(host: String, port: Int)

    /** Pairs again with the selected computer after it forgot this phone. */
    fun pairAgain()

    /** Leaves pairing or a failure and goes back to the selected computer, if there is one. */
    fun cancelPairing()

    fun retryNow()

    fun forget(computerID: String)

    /** Sends a command with a vibration: [feedback] when it was sent, an error when it wasn't. */
    fun perform(command: Command, feedback: Haptic? = Haptic.TAP): Boolean

    /** Sends a command without a vibration. False when not connected: nothing is kept for later. */
    fun send(command: Command): Boolean

    fun dismissCommandError()

    /** The app came to the front or went to the background. */
    fun setForeground(isForeground: Boolean)

    /** The phone has a network again, or another one. */
    fun networkAvailable()
}

data class RemoteState(
    val phase: Phase = Phase.Idle,
    /** True for a short time after a lost connection, so that a quick reconnect disables nothing. */
    val isRecovering: Boolean = false,
    /** The computer being connected to or controlled. */
    val computerName: String? = null,
    val status: ComputerStatus? = null,
    /** A command failure waiting to be shown. */
    val commandError: ErrorInfo? = null,
    val reconnectAttempts: Int = 0,
    val computers: List<PairedComputer> = emptyList(),
    val selectedID: String? = null,
    val found: List<FoundComputer> = emptyList(),
    val isBrowsing: Boolean = false,
) {
    val isConnected: Boolean get() = phase == Phase.Connected

    /** Whether controls look and respond normally: connected, or briefly reconnecting. */
    val controlsEnabled: Boolean get() = isConnected || isRecovering

    val isPairing: Boolean get() = phase is Phase.Pairing

    val selected: PairedComputer? get() = computers.firstOrNull { it.id == selectedID }
}

sealed interface Phase {
    /** No computer selected. */
    data object Idle : Phase

    /** Waiting for the selected computer to appear on the network. */
    data object Searching : Phase
    data object Connecting : Phase

    /** [code] is there once keys are exchanged, as six digits: `482913`. */
    data class Pairing(val code: String?) : Phase {
        override fun toString() = "Pairing"
    }
    data object Connected : Phase

    /** Lost the connection; trying again without the user. */
    data object Reconnecting : Phase

    /** Stopped. The user has to do something. */
    data class Failed(val failure: Failure) : Phase
}

/** [title] and [message] are ready to show. */
data class Failure(val title: String, val message: String, val needsPairing: Boolean = false)

enum class Haptic { TAP, PRESS, TICK, SELECTION, SUCCESS, WARNING, ERROR }

/** A paired computer as the screens see it, without its key. */
data class PairedComputer(val id: String, val name: String)

/** A computer found on the network. [id] is missing when it doesn't announce one. */
data class FoundComputer(val id: String?, val name: String, val hosts: List<String>, val port: Int)

/** Where a computer was reached. */
data class Address(val host: String, val port: Int)

/** Finds computers on the network. */
interface Discovery {
    val found: StateFlow<List<FoundComputer>>
    val isBrowsing: StateFlow<Boolean>

    fun start()

    fun stop()

    fun restart()
}

/** A paired computer with its key, as it's saved. */
class SavedComputer(
    val id: String,
    val name: String,
    val credential: ByteArray,
    /** Typed in by the user. */
    val typedAddress: Address? = null,
    /** Where it was found last, so that a reconnect doesn't have to wait for discovery. */
    val lastAddress: Address? = null,
) {
    fun with(
        name: String = this.name,
        typedAddress: Address? = this.typedAddress,
        lastAddress: Address? = this.lastAddress,
    ) = SavedComputer(id, name, credential, typedAddress, lastAddress)

    override fun toString() = "SavedComputer"
}

/** Keeps the paired computers, encrypted on Android. */
interface ComputerStore {
    /** A random identifier for this phone, made once. */
    val phoneID: String
    val computers: List<SavedComputer>
    var selectedID: String?

    /** Adds a computer or replaces the one with the same ID. */
    fun save(computer: SavedComputer)

    /** Removes a computer with its key. */
    fun forget(computerID: String)
}
