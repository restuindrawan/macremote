package dev.restubuilds.macremote.protocol

/** A message that can't be read or trusted. The text never contains keys or what was typed. */
internal class ProtocolException(val reason: Reason, message: String) : Exception(message) {
    enum class Reason {
        UNSUPPORTED_VERSION, MALFORMED, UNKNOWN_EVENT, TOO_LARGE, DECRYPTION_FAILED, REPLAY, INVALID_PROOF, UNEXPECTED_COMPUTER,
    }
}

internal fun malformed(detail: String): Nothing =
    throw ProtocolException(ProtocolException.Reason.MALFORMED, "The message couldn’t be read: $detail")
