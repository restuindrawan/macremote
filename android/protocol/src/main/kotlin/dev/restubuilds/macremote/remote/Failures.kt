package dev.restubuilds.macremote.remote

import dev.restubuilds.macremote.protocol.ErrorCode
import dev.restubuilds.macremote.protocol.ErrorInfo
import dev.restubuilds.macremote.protocol.HandshakeFailureCode
import dev.restubuilds.macremote.protocol.HandshakeMessage

/** The texts for everything that stops a connection. */
internal object Failures {
    val differentComputer = Failure(
        "A Different Computer Answered",
        "The computer at this address isn’t the one you paired with. Choose your computer again from the list.",
    )
    val notVerified = Failure(
        "Couldn’t Verify Your Computer",
        "The secure connection couldn’t be confirmed. Try again, and pair again if this keeps happening.",
    )
    val noResponse = Failure(
        "No Response from Your Computer",
        "The computer didn’t respond. Make sure MacRemote Companion is running and allowed in the computer’s firewall, " +
            "then try again.",
    )
    val pairingDidNotFinish = Failure(
        "Pairing Didn’t Finish",
        "The connection to the computer closed. Make sure MacRemote Companion is running, then try again.",
    )
    val pairingInterrupted = Failure(
        "Pairing Interrupted",
        "Pairing stopped when MacRemote moved to the background. Try again.",
    )
    val unexpectedAnswer = updateNeeded("The computer sent an unexpected response.")

    fun updateNeeded(message: String) =
        Failure("Update Needed", "MacRemote and MacRemote Companion need matching versions. $message")

    fun notFound(name: String) = Failure(
        "Can’t Find $name",
        "Make sure MacRemote Companion is running and both devices are on the same Wi-Fi network.",
    )

    fun refused(refusal: HandshakeMessage.Refused, name: String): Failure = when (refusal.code) {
        HandshakeFailureCode.UNKNOWN_DEVICE -> Failure(
            "Pair Again with $name",
            "$name no longer recognizes this phone. It may have been removed on the computer.",
            needsPairing = true,
        )
        HandshakeFailureCode.PAIRING_REJECTED ->
            Failure("Pairing Declined", "The code wasn’t confirmed on the computer. Try again.")
        HandshakeFailureCode.PAIRING_DISABLED -> Failure(
            "Pairing Is Turned Off",
            "Turn on Allow New Pairings in the MacRemote menu on your computer, then try again.",
        )
        HandshakeFailureCode.PAIRING_BUSY -> Failure(
            "Computer Is Busy",
            "The computer is already pairing with another device. Try again in a moment.",
        )
        HandshakeFailureCode.RATE_LIMITED -> Failure("Too Many Attempts", "Wait a minute before trying to pair again.")
        HandshakeFailureCode.TIMEOUT -> Failure("Pairing Timed Out", "Nobody confirmed the code on the computer. Try again.")
        HandshakeFailureCode.UNSUPPORTED_VERSION -> updateNeeded(refusal.message)
        HandshakeFailureCode.INVALID_PROOF, HandshakeFailureCode.MALFORMED, HandshakeFailureCode.UNKNOWN -> notVerified
    }
}

/** The title above the computer's message after a command failed. */
val ErrorInfo.title: String
    get() = when (code) {
        ErrorCode.PERMISSION_REQUIRED -> "Allow Control on Your Computer"
        ErrorCode.UNSUPPORTED -> "Not Available on This Computer"
        else -> "Couldn’t Do That"
    }
