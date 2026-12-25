package dev.restubuilds.macremote.protocol

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject

/** What the computer says once the connection is encrypted. */
internal sealed interface ComputerMessage {
    /** The answer to a command. [error] is null when it worked. */
    data class Response(val id: String, val error: ErrorInfo?) : ComputerMessage
    data class Status(val status: ComputerStatus) : ComputerMessage

    /** Known, but this app doesn't use it yet: apps and what's playing. */
    data class Unused(val event: String) : ComputerMessage
}

internal object MessageCodec {
    fun encode(command: Command, id: String): ByteArray {
        val payload = payload(command)
        return buildJsonObject {
            put("version", JsonPrimitive(ProtocolLimits.VERSION))
            put("type", JsonPrimitive("command"))
            put("id", JsonPrimitive(id))
            put("action", JsonPrimitive(action(command)))
            value(command)?.let { put("value", JsonPrimitive(it)) }
            if (payload.isNotEmpty()) put("payload", JsonObject(payload))
        }.toString().toByteArray()
    }

    fun decode(bytes: ByteArray): ComputerMessage {
        val message = parseMessage(bytes, MAX_FRAME_BYTES)
        return when (val type = message.string("type")) {
            "response" -> {
                val id = message.string("id")
                val succeeded = message.boolean("success")
                val error = message.objectOrNull("error")?.let(::error)
                ComputerMessage.Response(id, if (succeeded) null else error ?: ErrorInfo(ErrorCode.FAILED, "The command failed."))
            }
            "event" -> when (val event = message.string("event")) {
                "mac.status" -> ComputerMessage.Status(status(message.obj("payload")))
                "apps.list", "media.nowPlaying" -> ComputerMessage.Unused(event)
                else -> throw ProtocolException(ProtocolException.Reason.UNKNOWN_EVENT, "Unknown event “$event”.")
            }
            else -> malformed("Unknown message type “$type”.")
        }
    }

    private fun action(command: Command): String = when (command) {
        is Command.Navigation -> "navigation"
        is Command.Media -> "media.${command.action.wire}"
        Command.VolumeUp -> "volume.up"
        Command.VolumeDown -> "volume.down"
        Command.ToggleMute -> "volume.toggleMute"
        is Command.SetVolume -> "volume.set"
        is Command.PointerMove -> "pointer.move"
        is Command.PointerClick -> "pointer.click"
        is Command.PointerButton -> "pointer.button"
        is Command.Scroll -> "pointer.scroll"
        is Command.Text -> "keyboard.text"
        is Command.PressKey -> "keyboard.key"
        is Command.LaunchApp -> "app.launch"
        is Command.System -> "system.${command.action.wire}"
        Command.RefreshStatus -> "status.refresh"
        Command.Ping -> "ping"
    }

    private fun value(command: Command): String? = when (command) {
        is Command.Navigation -> command.action.wire
        is Command.Text -> command.text
        is Command.PressKey -> command.key.wire
        is Command.LaunchApp -> command.appID
        else -> null
    }

    private fun payload(command: Command): Map<String, JsonElement> = when (command) {
        is Command.SetVolume -> mapOf("level" to JsonPrimitive(command.level))
        is Command.PointerMove -> mapOf("dx" to JsonPrimitive(command.dx), "dy" to JsonPrimitive(command.dy))
        is Command.Scroll -> mapOf("dx" to JsonPrimitive(command.dx), "dy" to JsonPrimitive(command.dy))
        is Command.PointerClick -> mapOf("button" to JsonPrimitive(command.button.wire), "count" to JsonPrimitive(command.count))
        is Command.PointerButton ->
            mapOf("button" to JsonPrimitive(command.button.wire), "pressed" to JsonPrimitive(command.isPressed))
        is Command.PressKey ->
            if (command.modifiers.isEmpty()) emptyMap()
            else mapOf("modifiers" to JsonArray(command.modifiers.map { JsonPrimitive(it.wire) }))
        else -> emptyMap()
    }

    private fun error(json: JsonObject): ErrorInfo {
        val code = json.string("code")
        return ErrorInfo(ErrorCode.entries.firstOrNull { it.wire == code } ?: ErrorCode.UNKNOWN, json.string("message"))
    }

    private fun status(json: JsonObject) = ComputerStatus(
        computerName = json.string("macName"),
        frontApp = json.stringOrNull("frontmostApp"),
        frontAppID = json.stringOrNull("frontmostBundleID"),
        volume = json.numberOrNull("volume"),
        isMuted = json.boolean("isMuted"),
        canControlVolume = json.boolean("canControlVolume"),
        outputDevice = json.stringOrNull("outputDevice"),
        inputPermissionGranted = json.boolean("inputPermissionGranted"),
        platform = json.stringOrNull("platform"),
    )
}
