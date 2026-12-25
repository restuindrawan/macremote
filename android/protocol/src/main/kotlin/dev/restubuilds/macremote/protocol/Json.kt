package dev.restubuilds.macremote.protocol

import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.booleanOrNull
import kotlinx.serialization.json.doubleOrNull
import java.util.Base64

// Strict reading of the fields a message has to have. Extra fields are ignored.

internal fun parseMessage(bytes: ByteArray, maxBytes: Int): JsonObject {
    if (bytes.size > maxBytes) {
        throw ProtocolException(ProtocolException.Reason.TOO_LARGE, "Message too large (${bytes.size} bytes).")
    }
    val element = try {
        Json.parseToJsonElement(bytes.decodeToString(throwOnInvalidSequence = true))
    } catch (_: SerializationException) {
        malformed("Invalid JSON.")
    } catch (_: CharacterCodingException) {
        malformed("Invalid JSON.")
    }
    val message = element as? JsonObject ?: malformed("Invalid JSON.")
    val version = message.number("version")
    if (version != ProtocolLimits.VERSION.toDouble()) {
        throw ProtocolException(
            ProtocolException.Reason.UNSUPPORTED_VERSION,
            "Protocol version ${version.toLong()} isn’t supported. Update both apps to the same version.",
        )
    }
    return message
}

private fun JsonObject.field(name: String): JsonElement? = this[name].takeUnless { it is JsonNull }

private fun missing(name: String): Nothing = malformed("Missing or unexpected “$name”.")

internal fun JsonObject.objectOrNull(name: String): JsonObject? =
    field(name)?.let { it as? JsonObject ?: missing(name) }

internal fun JsonObject.obj(name: String): JsonObject = objectOrNull(name) ?: missing(name)

internal fun JsonObject.stringOrNull(name: String): String? =
    field(name)?.let { (it as? JsonPrimitive)?.takeIf(JsonPrimitive::isString)?.content ?: missing(name) }

internal fun JsonObject.string(name: String): String = stringOrNull(name) ?: missing(name)

internal fun JsonObject.numberOrNull(name: String): Double? =
    field(name)?.let { (it as? JsonPrimitive)?.takeUnless(JsonPrimitive::isString)?.doubleOrNull ?: missing(name) }

internal fun JsonObject.number(name: String): Double = numberOrNull(name) ?: missing(name)

internal fun JsonObject.boolean(name: String): Boolean =
    (field(name) as? JsonPrimitive)?.takeUnless(JsonPrimitive::isString)?.booleanOrNull ?: missing(name)

internal fun JsonObject.bytes(name: String): ByteArray = try {
    Base64.getDecoder().decode(string(name))
} catch (_: IllegalArgumentException) {
    malformed("Invalid JSON.")
}

internal fun base64(bytes: ByteArray) = JsonPrimitive(Base64.getEncoder().encodeToString(bytes))
