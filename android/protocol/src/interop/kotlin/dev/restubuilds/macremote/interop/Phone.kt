package dev.restubuilds.macremote.interop

import dev.restubuilds.macremote.remote.ComputerStore
import dev.restubuilds.macremote.remote.Discovery
import dev.restubuilds.macremote.remote.Failure
import dev.restubuilds.macremote.remote.FoundComputer
import dev.restubuilds.macremote.remote.Haptic
import dev.restubuilds.macremote.remote.Phase
import dev.restubuilds.macremote.remote.RemoteSession
import dev.restubuilds.macremote.remote.RemoteState
import dev.restubuilds.macremote.remote.SavedComputer
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
import java.util.UUID
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

/** A running app: the real connection code with storage and discovery that need no phone. */
class Phone private constructor(val store: MemoryStore, private val scope: CoroutineScope) : AutoCloseable {
    val discovery = FixedDiscovery()
    private val haptics = mutableListOf<Haptic>()
    val session = RemoteSession(scope, store, discovery, NAME)
    val state: RemoteState get() = session.state.value

    init {
        scope.launch(start = CoroutineStart.UNDISPATCHED) { session.haptics.collect { haptics += it } }
    }

    /** What the person has felt so far. */
    suspend fun feedback(): List<Haptic> {
        // It comes a moment after the state has changed.
        delay(50.milliseconds)
        return haptics.toList()
    }

    suspend fun until(what: String, limit: Duration = 8.seconds, reached: (RemoteState) -> Boolean): RemoteState =
        withTimeoutOrNull(limit) { session.state.first(reached) } ?: fail("waited for “$what”, but the phone says $state")

    suspend fun untilConnected(limit: Duration = 8.seconds) = until("connected", limit) { it.isConnected }

    suspend fun untilDisconnected(limit: Duration = 8.seconds) = until("not connected", limit) { !it.isConnected }

    suspend fun expectFailure(expected: Failure, limit: Duration = 8.seconds) {
        val phase = until("a failure", limit) { it.phase is Phase.Failed }.phase
        expect("what the phone shows", (phase as Phase.Failed).failure, expected)
    }

    /** Goes until both sides show the code, and checks that it's the same. */
    suspend fun comparesCode(computer: Computer) {
        val phase = until("a code") { (it.phase as? Phase.Pairing)?.code != null }.phase
        val code = (phase as Phase.Pairing).code ?: fail("no code")
        expect("the code", computer.next("pair"), "${code.take(3)} ${code.drop(3)} $NAME")
    }

    override fun close() {
        session.setForeground(false)
        scope.cancel()
    }

    companion object {
        const val NAME = "Stand-in Android"

        /** Opens the app. [store] has what an earlier start saved. */
        suspend fun open(store: MemoryStore = MemoryStore(), found: List<FoundComputer> = emptyList()): Phone {
            val phone = Phone(store, CoroutineScope(currentCoroutineContext() + SupervisorJob()))
            phone.discovery.found.value = found
            phone.session.setForeground(true)
            return phone
        }
    }
}

class MemoryStore : ComputerStore {
    override val phoneID = UUID.randomUUID().toString()
    override var computers = emptyList<SavedComputer>()
        private set
    override var selectedID: String? = null

    override fun save(computer: SavedComputer) {
        val known = computers.any { it.id == computer.id }
        computers = if (known) computers.map { if (it.id == computer.id) computer else it } else computers + computer
    }

    override fun forget(computerID: String) {
        computers = computers.filter { it.id != computerID }
        if (selectedID == computerID) selectedID = computers.firstOrNull()?.id
    }
}

class FixedDiscovery : Discovery {
    override val found = MutableStateFlow(emptyList<FoundComputer>())
    override val isBrowsing = MutableStateFlow(false)

    override fun start() {
        isBrowsing.value = true
    }

    override fun stop() {
        isBrowsing.value = false
    }

    override fun restart() = start()
}
