package dev.restubuilds.macremote.protocol

import java.io.DataInputStream
import java.io.EOFException
import java.io.IOException
import java.nio.ByteBuffer

/** What travels over the connection: `kind (1 byte) ‖ length (4 bytes) ‖ payload`. */
internal class Frame(val kind: Kind, val payload: ByteArray) {
    enum class Kind(val wire: Byte) {
        /** JSON while pairing and signing in. */
        PLAIN(1),
        ENCRYPTED(2),
    }

    fun encode(): ByteArray =
        ByteBuffer.allocate(HEADER_SIZE + payload.size).put(kind.wire).putInt(payload.size).put(payload).array()

    override fun toString() = "Frame($kind, ${payload.size} bytes)"

    companion object {
        private const val HEADER_SIZE = 5

        /** Waits for the next frame. Null when the other side closed the connection between two frames. */
        fun read(input: DataInputStream): Frame? {
            val wireKind = input.read()
            if (wireKind == -1) return null
            val kind = Kind.entries.firstOrNull { it.wire.toInt() == wireKind } ?: throw IOException("Unknown kind of frame")
            val length = input.readInt()
            if (length !in 0..MAX_FRAME_BYTES) throw IOException("Frame too large")
            // In pieces, so that a length alone doesn't reserve the memory.
            val payload = input.readNBytes(length)
            if (payload.size != length) throw EOFException()
            return Frame(kind, payload)
        }
    }
}
