package dev.restubuilds.macremote.storage

import dev.restubuilds.macremote.remote.Address
import dev.restubuilds.macremote.remote.SavedComputer
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test

class VaultStoreTest {
    private class Memory(var data: ByteArray? = null, var broken: Boolean = false) : Vault {
        override fun read() = data
        override fun write(data: ByteArray) = !broken.also { if (!it) this.data = data }
        override fun clear() {
            data = null
        }
    }

    private val key = ByteArray(32) { it.toByte() }
    private val mac = SavedComputer("mac", "Mac “Grüße”", key, Address("192.168.1.20", 47863), Address("fe80::1%wlan0", 5000))
    private val pc = SavedComputer("pc", "PC", key)

    @Test
    fun `everything is there after a restart`() {
        val memory = Memory()
        val store = VaultStore(memory)
        store.save(mac)
        store.save(pc)
        store.selectedID = "pc"
        val again = VaultStore(memory)
        assertEquals(store.phoneID, again.phoneID)
        assertEquals("pc", again.selectedID)
        assertEquals(listOf("mac", "pc"), again.computers.map { it.id })
        val read = again.computers[0]
        assertEquals(mac.name, read.name)
        assertArrayEquals(key, read.credential)
        assertEquals(mac.typedAddress, read.typedAddress)
        assertEquals(mac.lastAddress, read.lastAddress)
        assertNull(again.computers[1].typedAddress)
    }

    @Test
    fun `saving again replaces the computer`() {
        val store = VaultStore(Memory())
        store.save(mac)
        store.save(pc)
        store.save(mac.with(name = "New"))
        assertEquals(listOf("New", "PC"), store.computers.map { it.name })
    }

    @Test
    fun `a forgotten computer and its key are gone`() {
        val memory = Memory()
        val store = VaultStore(memory)
        store.save(mac)
        store.selectedID = "mac"
        store.forget("mac")
        assertNull(store.selectedID)
        assertFalse(memory.data!!.decodeToString().contains("credential"))
        assertEquals(0, VaultStore(memory).computers.size)
    }

    @Test
    fun `a forgotten key is gone even when saving fails`() {
        val memory = Memory()
        val store = VaultStore(memory)
        store.save(mac)
        memory.broken = true
        store.forget("mac")
        assertNull(memory.data)
    }

    @Test
    fun `damaged data starts empty and is only replaced by the next save`() {
        val memory = Memory("{\"phoneID\":\"x\"".encodeToByteArray())
        val store = VaultStore(memory)
        assertEquals(0, store.computers.size)
        assertEquals("{\"phoneID\":\"x\"", memory.data!!.decodeToString())
        store.save(pc)
        assertEquals(1, VaultStore(memory).computers.size)
    }
}
