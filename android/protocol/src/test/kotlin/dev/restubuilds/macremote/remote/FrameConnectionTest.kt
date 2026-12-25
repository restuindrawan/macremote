package dev.restubuilds.macremote.remote

import dev.restubuilds.macremote.protocol.Frame
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.delay
import kotlinx.coroutines.job
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import java.io.DataInputStream
import java.net.InetAddress
import java.net.ServerSocket
import java.net.Socket
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

/** Real sockets, on this computer only. */
class FrameConnectionTest {
    private class Events : Connection.Listener {
        val all = Channel<String>(Channel.UNLIMITED)

        override fun onReady(address: Address) {
            all.trySend("ready")
        }

        override fun onFrame(frame: Frame) {
            all.trySend("${frame.kind} ${frame.payload.decodeToString()}")
        }

        override fun onClosed() {
            all.trySend("closed")
        }
    }

    private class Setup(val server: ServerSocket, val scope: CoroutineScope, val events: Events) {
        val address = Address("127.0.0.1", server.localPort)

        fun open(vararg addresses: Address = arrayOf(address)) = FrameConnection.connector.open(addresses.toList(), scope, events)

        suspend fun next() = events.all.receive()

        suspend fun accept(): Socket {
            // Elsewhere, because the connection needs this thread to get started.
            val socket = withContext(Dispatchers.IO) { server.accept() }
            socket.soTimeout = 5_000
            assertEquals("ready", next())
            return socket
        }
    }

    private fun connectionTest(body: suspend Setup.() -> Unit) = runBlocking {
        withTimeout(10.seconds) {
            val scope = CoroutineScope(coroutineContext + Job(coroutineContext.job))
            ServerSocket(0, 5, InetAddress.getLoopbackAddress()).use { server ->
                server.soTimeout = 5_000
                Setup(server, scope, Events()).body()
            }
            scope.coroutineContext.job.cancelAndJoin()
        }
    }

    private fun bytes(vararg values: Int) = values.map(Int::toByte).toByteArray()

    @Test
    fun `moves frames in both directions, in any pieces`() = connectionTest {
        val connection = open()
        val socket = accept()
        connection.send(Frame(Frame.Kind.PLAIN, "one".toByteArray()))
        connection.send(Frame(Frame.Kind.ENCRYPTED, "two".toByteArray()))
        val input = DataInputStream(socket.getInputStream())
        assertEquals("one", Frame.read(input)!!.payload.decodeToString())
        assertEquals("two", Frame.read(input)!!.payload.decodeToString())

        val output = socket.getOutputStream()
        for (byte in Frame(Frame.Kind.PLAIN, "slow".toByteArray()).encode()) {
            output.write(byte.toInt())
            delay(1.milliseconds)
        }
        output.write(Frame(Frame.Kind.PLAIN, "a".toByteArray()).encode() + Frame(Frame.Kind.ENCRYPTED, "b".toByteArray()).encode())
        assertEquals("PLAIN slow", next())
        assertEquals("PLAIN a", next())
        assertEquals("ENCRYPTED b", next())
        socket.close()
        assertEquals("closed", next())
    }

    @Test
    fun `ends after a frame that's too large or unknown`() {
        for (header in listOf(bytes(2, 0, 0x10, 0, 1), bytes(7, 0, 0, 0, 0))) connectionTest {
            open()
            val socket = accept()
            socket.getOutputStream().write(header)
            assertEquals("closed", next())
            assertEquals(-1, socket.getInputStream().read())
        }
    }

    @Test
    fun `tells nobody after closing`() = connectionTest {
        val connection = open()
        val socket = accept()
        connection.close()
        connection.send(Frame(Frame.Kind.PLAIN, "late".toByteArray()))
        assertEquals(-1, socket.getInputStream().read())
        delay(50.milliseconds)
        assertNull(events.all.tryReceive().getOrNull())
    }

    @Test
    fun `closes when the scope ends`() = connectionTest {
        open()
        val socket = accept()
        scope.coroutineContext.job.cancelAndJoin()
        assertEquals(-1, socket.getInputStream().read())
        assertNull(events.all.tryReceive().getOrNull())
    }

    @Test
    fun `tries the next address`() = connectionTest {
        val refused = ServerSocket(0, 1, InetAddress.getLoopbackAddress()).use { it.localPort }
        open(Address("127.0.0.1", refused), address)
        accept()
    }

    @Test
    fun `an address that can't work counts as closed`() = connectionTest {
        open(Address("127.0.0.1", 70_000))
        assertEquals("closed", next())
        open(*emptyArray())
        assertEquals("closed", next())
    }
}
