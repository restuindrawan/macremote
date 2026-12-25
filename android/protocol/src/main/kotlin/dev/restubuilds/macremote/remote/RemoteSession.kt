package dev.restubuilds.macremote.remote

import dev.restubuilds.macremote.protocol.Command
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.StateFlow
import kotlin.time.TimeSource

/**
 * The real connection. [scope] has to run on one thread, the one that calls it.
 *
 * @param phoneName the name the computer shows while pairing
 */
class RemoteSession(
    private val scope: CoroutineScope,
    private val store: ComputerStore,
    private val discovery: Discovery,
    private val phoneName: String,
    private val time: TimeSource.WithComparableMarks = TimeSource.Monotonic,
) : Remote {
    override val state: StateFlow<RemoteState> get() = TODO()
    override val haptics: SharedFlow<Haptic> get() = TODO()
    override fun pair(computer: FoundComputer): Unit = TODO()
    override fun connect(computerID: String): Unit = TODO()
    override fun connectByAddress(host: String, port: Int): Unit = TODO()
    override fun pairAgain(): Unit = TODO()
    override fun cancelPairing(): Unit = TODO()
    override fun retryNow(): Unit = TODO()
    override fun forget(computerID: String): Unit = TODO()
    override fun perform(command: Command, feedback: Haptic?): Boolean = TODO()
    override fun send(command: Command): Boolean = TODO()
    override fun dismissCommandError(): Unit = TODO()
    override fun setForeground(isForeground: Boolean): Unit = TODO()
    override fun networkAvailable(): Unit = TODO()
}
