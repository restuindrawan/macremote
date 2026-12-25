package dev.restubuilds.macremote.protocol

import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import java.io.File
import java.security.KeyPair
import java.security.KeyFactory
import java.security.spec.X509EncodedKeySpec

/** What the released apps produced, from `protocol/vectors.json`. */
internal object Vectors {
    val all: JsonObject = Json.parseToJsonElement(File(System.getProperty("macremote.vectors")).readText()) as JsonObject

    fun list(name: String): List<JsonObject> = (all.getValue(name) as JsonArray).map { it as JsonObject }
}

internal fun JsonObject.hex(name: String): ByteArray = string(name).chunked(2).map { it.toInt(16).toByte() }.toByteArray()

internal fun ByteArray.toHex() = joinToString("") { "%02x".format(it) }

internal fun json(text: String): JsonElement = comparable(Json.parseToJsonElement(text))

internal fun json(bytes: ByteArray): JsonElement = json(bytes.decodeToString())

/** So that `2000` equals `2000.0`, and a missing field equals null. */
private fun comparable(element: JsonElement): JsonElement = when (element) {
    is JsonObject -> JsonObject(element.filterValues { it !is JsonNull }.mapValues { comparable(it.value) })
    is JsonArray -> JsonArray(element.map(::comparable))
    is JsonPrimitive -> element.takeUnless { it.isString }?.doubleOrNull?.let(::JsonPrimitive) ?: element
}

/** A fixed key pair. Only for tests. */
internal fun keyPair(privateKey: ByteArray, publicKey: ByteArray): KeyPair {
    // The prefix of an X25519 key, taken from a real one.
    val prefix = Crypto.newKeyPair().public.encoded.dropLast(KEY_LENGTH).toByteArray()
    val public = KeyFactory.getInstance("XDH").generatePublic(X509EncodedKeySpec(prefix + publicKey))
    return KeyPair(public, Crypto.privateKey(privateKey))
}
