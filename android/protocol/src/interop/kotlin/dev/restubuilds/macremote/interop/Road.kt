package dev.restubuilds.macremote.interop

import java.io.IOException
import java.net.InetAddress
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.net.Socket
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.ConcurrentLinkedQueue
import kotlin.concurrent.thread

/** The network between the phone and the computer, which can break in different ways. */
class Road(private val computerPort: Int) : AutoCloseable {
    /** What the computer sends gets lost. */
    @Volatile
    var losesAnswers = false

    /** What the phone sends gets lost. */
    @Volatile
    var losesCommands = false

    /** How connections ended, to explain a failure. */
    val endings: MutableCollection<String> = ConcurrentLinkedQueue()

    val port: Int
    private var entrance: ServerSocket
    private val sockets: MutableSet<Socket> = ConcurrentHashMap.newKeySet()

    init {
        entrance = listen(0)
        port = entrance.localPort
    }

    /** Ends every connection. New ones work. */
    fun drop() {
        sockets.forEach { it.close() }
        sockets.clear()
    }

    /** Nobody gets through any more, as with a computer that's off. */
    fun block() {
        entrance.close()
        drop()
    }

    fun unblock() {
        entrance = listen(port)
    }

    override fun close() = block()

    private fun listen(port: Int): ServerSocket {
        val socket = ServerSocket()
        socket.reuseAddress = true
        socket.bind(InetSocketAddress(InetAddress.getLoopbackAddress(), port))
        thread(isDaemon = true) {
            while (!socket.isClosed) {
                val phone = try {
                    socket.accept()
                } catch (_: IOException) {
                    break
                }
                connect(phone)
            }
        }
        return socket
    }

    private fun connect(phone: Socket) {
        val computer = try {
            Socket(InetAddress.getLoopbackAddress(), computerPort)
        } catch (error: IOException) {
            endings += "no way to the computer: $error"
            phone.close()
            return
        }
        for (socket in listOf(phone, computer)) {
            socket.tcpNoDelay = true
            sockets += socket
        }
        carry("from the phone", phone, computer) { losesCommands }
        carry("from the computer", computer, phone) { losesAnswers }
    }

    private fun carry(what: String, from: Socket, to: Socket, loses: () -> Boolean) {
        thread(isDaemon = true) {
            val buffer = ByteArray(64 * 1024)
            try {
                while (true) {
                    val count = from.getInputStream().read(buffer)
                    if (count < 0) {
                        endings += "$what: closed"
                        break
                    }
                    if (!loses()) to.getOutputStream().write(buffer, 0, count)
                }
            } catch (error: IOException) {
                // Closed on one side, so both end.
                endings += "$what: $error"
            }
            for (socket in listOf(from, to)) {
                socket.close()
                sockets -= socket
            }
        }
    }
}
