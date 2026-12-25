package dev.restubuilds.macremote.remote

import dev.restubuilds.macremote.protocol.Frame
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.awaitCancellation
import kotlinx.coroutines.cancelAndJoin
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.yield
import java.io.BufferedInputStream
import java.io.DataInputStream
import java.io.IOException
import java.net.InetSocketAddress
import java.net.Socket

/** A connection that moves whole frames. It knows nothing about what's in them. */
internal interface Connection {
    /** Nothing happens unless the connection is ready. */
    fun send(frame: Frame)

    /** Ends the connection. The listener hears nothing from it afterwards. */
    fun close()

    interface Listener {
        fun onReady(address: Address)
        fun onFrame(frame: Frame)

        /** The connection failed or the computer closed it. */
        fun onClosed()
    }
}

/** Opens a connection to the first of [addresses] that answers. Returns at once. */
internal fun interface Connector {
    fun open(addresses: List<Address>, scope: CoroutineScope, listener: Connection.Listener): Connection
}

/** Frames over TCP. The listener is called on the thread of the scope, reading and writing happen elsewhere. */
internal class FrameConnection(
    private val addresses: List<Address>,
    private val scope: CoroutineScope,
    private val listener: Connection.Listener,
) : Connection {
    private val outgoing = Channel<ByteArray>(Channel.UNLIMITED)
    private var isReady = false
    private var job: Job? = null

    // Also used from the threads that read and write.
    private val lock = Any()
    private var isClosed = false
    private var socket: Socket? = null

    fun start() {
        job = scope.launch {
            // The listener hears nothing before open() has returned.
            yield()
            // Closing the socket is what ends a read or a connection attempt that's still waiting,
            // also when the whole scope is cancelled.
            val closing = launch(Dispatchers.IO, CoroutineStart.UNDISPATCHED) {
                try {
                    awaitCancellation()
                } finally {
                    closeSocket()
                }
            }
            try {
                val (connected, address) = withContext(Dispatchers.IO) { connect() }
                isReady = true
                launch(Dispatchers.IO) {
                    val output = connected.getOutputStream()
                    try {
                        for (bytes in outgoing) output.write(bytes)
                    } catch (_: IOException) {
                        // Reading fails too and reports it.
                        connected.close()
                    }
                }
                listener.onReady(address)
                val input = DataInputStream(BufferedInputStream(connected.getInputStream()))
                while (true) {
                    val frame = withContext(Dispatchers.IO) { Frame.read(input) } ?: break
                    listener.onFrame(frame)
                }
            } catch (_: IOException) {
                // Handled below, like a connection the computer closed.
            }
            closing.cancelAndJoin()
            listener.onClosed()
        }
    }

    override fun send(frame: Frame) {
        if (isReady) outgoing.trySend(frame.encode())
    }

    override fun close() {
        isReady = false
        job?.cancel()
    }

    private fun closeSocket() {
        synchronized(lock) {
            isClosed = true
            outgoing.close()
            try {
                socket?.close()
            } catch (_: IOException) {
                // It's gone either way.
            }
        }
    }

    private fun connect(): Pair<Socket, Address> {
        var failure = IOException("No address")
        for (address in addresses) {
            val socket = Socket()
            synchronized(lock) {
                if (isClosed) throw CancellationException()
                this.socket = socket
            }
            try {
                socket.tcpNoDelay = true
                socket.keepAlive = true
                socket.connect(InetSocketAddress(address.host, address.port), CONNECT_TIMEOUT_MILLIS / addresses.size)
                return socket to address
            } catch (error: Exception) {
                // Not only when nothing answers: an address can also be invalid or not allowed.
                socket.close()
                failure = IOException(error)
            }
        }
        throw failure
    }

    companion object {
        /** For all addresses together. */
        private const val CONNECT_TIMEOUT_MILLIS = 6_000

        val connector = Connector { addresses, scope, listener ->
            FrameConnection(addresses, scope, listener).also(FrameConnection::start)
        }
    }
}
