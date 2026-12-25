package dev.restubuilds.macremote.storage

import dev.restubuilds.macremote.remote.Address
import dev.restubuilds.macremote.remote.ComputerStore
import dev.restubuilds.macremote.remote.SavedComputer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.addJsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.intOrNull
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.put
import kotlinx.serialization.json.putJsonArray
import kotlinx.serialization.json.putJsonObject
import java.util.Base64
import java.util.UUID

/** A place that keeps one piece of data safe. */
interface Vault {
    /** What was written last, or null if there is nothing or it can't be read. */
    fun read(): ByteArray?

    /** False when it couldn't be kept. */
    fun write(data: ByteArray): Boolean

    /** Removes everything for good. */
    fun clear()
}

/** The paired computers and this phone's identifier in one [vault]. */
class VaultStore(private val vault: Vault) : ComputerStore {
    override var phoneID: String = ""
        private set
    override var computers: List<SavedComputer> = emptyList()
        private set
    private var selected: String? = null
    override var selectedID: String?
        get() = selected
        set(value) {
            if (selected == value) return
            selected = value
            write()
        }

    init {
        vault.read()?.let(::load)
        if (phoneID.isEmpty()) phoneID = UUID.randomUUID().toString()
    }

    override fun save(computer: SavedComputer) {
        val index = computers.indexOfFirst { it.id == computer.id }
        computers = if (index < 0) computers + computer else computers.toMutableList().also { it[index] = computer }
        write()
    }

    override fun forget(computerID: String) {
        computers = computers.filter { it.id != computerID }
        if (selected == computerID) selected = null
        // A key that should be gone must not stay in an old file.
        if (!write()) vault.clear()
    }

    private fun write(): Boolean {
        val json = buildJsonObject {
            put("phoneID", phoneID)
            put("selectedID", selectedID)
            putJsonArray("computers") {
                for (computer in computers) addJsonObject {
                    put("id", computer.id)
                    put("name", computer.name)
                    put("credential", Base64.getEncoder().encodeToString(computer.credential))
                    for ((key, address) in listOf("typed" to computer.typedAddress, "last" to computer.lastAddress)) {
                        if (address != null) putJsonObject(key) {
                            put("host", address.host)
                            put("port", address.port)
                        }
                    }
                }
            }
        }
        return vault.write(json.toString().encodeToByteArray())
    }

    private fun load(data: ByteArray) {
        try {
            val json = Json.parseToJsonElement(data.decodeToString()).jsonObject
            val loaded = json.getValue("computers").jsonArray.map { computer(it.jsonObject) }
            phoneID = json.getValue("phoneID").jsonPrimitive.content
            computers = loaded
            selected = json.string("selectedID")
        } catch (_: RuntimeException) {
            // Damaged data counts as none. Nothing about its content goes into a log.
        }
    }

    private fun computer(json: JsonObject) = SavedComputer(
        id = json.getValue("id").jsonPrimitive.content,
        name = json.getValue("name").jsonPrimitive.content,
        credential = Base64.getDecoder().decode(json.getValue("credential").jsonPrimitive.content),
        typedAddress = json.address("typed"),
        lastAddress = json.address("last"),
    )

    private fun JsonObject.string(key: String) = (get(key) as? JsonPrimitive)?.takeIf { it.isString }?.content

    private fun JsonObject.address(key: String): Address? {
        val json = get(key) as? JsonObject ?: return null
        return Address(json.string("host") ?: return null, json["port"]?.jsonPrimitive?.intOrNull ?: return null)
    }
}
