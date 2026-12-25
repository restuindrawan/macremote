package dev.restubuilds.macremote.screen

import dev.restubuilds.macremote.remote.Address
import dev.restubuilds.macremote.remote.Failure
import dev.restubuilds.macremote.remote.FoundComputer
import dev.restubuilds.macremote.remote.Phase
import dev.restubuilds.macremote.remote.RemoteState

// The Computers screen, pairing and typing an address.

/** The way out of a failure. */
val Failure.button: Replacement.Button
    get() = if (needsPairing) Replacement.Button.PAIR_AGAIN else Replacement.Button.TRY_AGAIN

data class ComputerRow(val id: String, val name: String, val detail: String, val isSelected: Boolean)

/** Rows under My Computers. */
val RemoteState.computerRows: List<ComputerRow>
    get() = computers.map { computer ->
        val isSelected = computer.id == selectedID
        val detail = when {
            isSelected -> statusText
            found.any { it.id == computer.id } -> "Nearby"
            else -> "Not Nearby"
        }
        ComputerRow(computer.id, computer.name, detail, isSelected)
    }

/** Rows under Nearby: found, but not paired yet. */
val RemoteState.unpairedNearby: List<FoundComputer>
    get() = found.filter { candidate -> computers.none { it.id == candidate.id } }

/** Shown under Nearby when there's nothing to list. */
val RemoteState.nothingNearby: String
    get() = if (computers.isEmpty()) "Open MacRemote Companion on your computer." else "No Other Computers"

/** The last entry of the list below the title. */
val RemoteState.manageLabel: String get() = if (computers.isEmpty()) "Pair a Computer…" else "Manage Computers…"

fun forgetTitle(name: String) = "Forget $name?"
const val FORGET_LABEL = "Forget Computer"
const val FORGET_TEXT = "You’ll need to pair again to control it. To fully revoke access, also remove this phone in " +
    "MacRemote Companion on the computer."

const val COMPARE_CODES = "Click Pair on your computer if the codes match."

/** `482913` as people read it: `482 913`. */
fun shownCode(code: String) = code.chunked(3).joinToString(" ")

fun spokenCode(code: String) = "Pairing code " + code.toList().joinToString(" ")

/** What the pairing screen shows from the first request until just after the computer connected. */
data class PairingProgress(
    private val wasStarted: Boolean = false,
    private val lastCode: String? = null,
    private val phase: Phase = Phase.Idle,
    /** Paired and connected. Goes away a moment later, when the screen closes. */
    val isDone: Boolean = false,
) {
    /** Also between the approval and the first connection. */
    val isShown: Boolean get() = phase is Phase.Pairing || isDone || (wasStarted && phase == Phase.Connecting)

    val code: String? get() = if (phase is Phase.Pairing) phase.code else lastCode

    fun next(phase: Phase): PairingProgress = when (phase) {
        is Phase.Pairing -> PairingProgress(wasStarted = true, lastCode = phase.code, phase = phase)
        Phase.Connected -> PairingProgress(phase = phase, isDone = wasStarted || isDone)
        is Phase.Failed, Phase.Idle -> PairingProgress(phase = phase)
        else -> copy(phase = phase, isDone = false)
    }

    /** After Cancel, connecting to the computer used before isn't part of pairing. */
    fun cancelled() = PairingProgress()

    // The code must never end up in a log.
    override fun toString() = "PairingProgress"
}

/**
 * The typed address, or null while it can't be right. The computer's menu shows
 * `192.168.1.20:47863`, so a port typed with the address counts too.
 */
fun typedAddress(host: String, port: String): Address? {
    var name = host.trim()
    var number = port.trim()
    if (name.count { it == ':' } == 1) {
        number = name.substringAfter(':')
        name = name.substringBefore(':')
    }
    if (name.isEmpty() || name.any { it.isWhitespace() }) return null
    if (number.isEmpty() || number.length > 5 || number.any { it !in '0'..'9' }) return null
    return number.toInt().takeIf { it in 1..65535 }?.let { Address(name, it) }
}
