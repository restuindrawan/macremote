package dev.restubuilds.macremote.protocol

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

// How a computer reads a command. The app itself only writes them. VectorsTest checks this
// against the released apps, so that the pretend computer in the tests is as strict as a real one.

internal data class ReceivedCommand(val id: String, val command: Command)

/** [answerID] is null when the message had no usable identifier. */
internal class CommandRefused(val code: ErrorCode, val answerID: String?) : Exception()

internal fun readCommand(bytes: ByteArray): ReceivedCommand {
    val id = identifier(bytes)
    try {
        val message = parseMessage(bytes, MAX_FRAME_BYTES)
        if (id == null || message.string("type") != "command") malformed("Not a command.")
        val command = command(message.string("action"), message.stringOrNull("value"), message.objectOrNull("payload"), id)
        if (!command.isAcceptable()) throw CommandRefused(ErrorCode.INVALID_PARAMETERS, id)
        return ReceivedCommand(id, command)
    } catch (error: ProtocolException) {
        val isVersion = error.reason == ProtocolException.Reason.UNSUPPORTED_VERSION
        throw CommandRefused(if (isVersion) ErrorCode.UNSUPPORTED_VERSION else ErrorCode.INVALID_MESSAGE, id)
    }
}

private fun identifier(bytes: ByteArray): String? = try {
    (Json.parseToJsonElement(bytes.decodeToString()) as? JsonObject)?.stringOrNull("id")
        ?.takeIf { it.isNotEmpty() && it.length <= MAX_IDENTIFIER_LENGTH }
} catch (_: Exception) {
    null
}

private fun command(action: String, value: String?, payload: JsonObject?, id: String): Command {
    fun invalid(): Nothing = throw CommandRefused(ErrorCode.INVALID_PARAMETERS, id)
    fun button() = payload?.stringOrNull("button")?.let { wire ->
        MouseButton.entries.firstOrNull { it.wire == wire } ?: malformed("Unknown button.")
    }
    fun modifiers() = (payload?.get("modifiers") as? JsonArray).orEmpty().map { element ->
        KeyModifier.entries.firstOrNull { it.wire == (element as JsonPrimitive).content } ?: malformed("Unknown modifier.")
    }
    return when (action) {
        "navigation" -> Command.Navigation(NavigationAction.entries.firstOrNull { it.wire == value } ?: invalid())
        "media.playPause", "media.next", "media.previous", "media.seekForward", "media.seekBackward" ->
            Command.Media(MediaAction.entries.first { "media.${it.wire}" == action })
        "volume.up" -> Command.VolumeUp
        "volume.down" -> Command.VolumeDown
        "volume.toggleMute" -> Command.ToggleMute
        "volume.set" -> Command.SetVolume(payload?.numberOrNull("level") ?: invalid())
        "pointer.move" -> Command.PointerMove(payload?.numberOrNull("dx") ?: 0.0, payload?.numberOrNull("dy") ?: invalid())
        "pointer.scroll" -> Command.Scroll(payload?.numberOrNull("dx") ?: 0.0, payload?.numberOrNull("dy") ?: invalid())
        "pointer.click" -> Command.PointerClick(button() ?: MouseButton.LEFT, payload?.numberOrNull("count")?.toInt() ?: 1)
        "pointer.button" -> Command.PointerButton(
            button() ?: MouseButton.LEFT,
            if (payload?.get("pressed") == null) invalid() else payload.boolean("pressed"),
        )
        "keyboard.text" -> Command.Text(value ?: invalid())
        "keyboard.key" -> Command.PressKey(Key.entries.firstOrNull { it.wire == value } ?: invalid(), modifiers())
        "app.launch" -> Command.LaunchApp(value ?: invalid())
        "system.sleep" -> Command.System(SystemAction.SLEEP)
        "system.displaySleep" -> Command.System(SystemAction.DISPLAY_SLEEP)
        "status.refresh" -> Command.RefreshStatus
        "ping" -> Command.Ping
        else -> throw CommandRefused(ErrorCode.UNKNOWN_COMMAND, id)
    }
}
