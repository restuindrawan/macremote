@file:OptIn(ExperimentalCoroutinesApi::class)

package dev.restubuilds.macremote.remote

import dev.restubuilds.macremote.protocol.Command
import dev.restubuilds.macremote.protocol.ErrorCode
import dev.restubuilds.macremote.protocol.ErrorInfo
import dev.restubuilds.macremote.protocol.Frame
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import kotlin.time.Duration
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

class RemoteSessionTest {
    /** Also runs what is due at the end of the time. */
    private fun Phone.wait(duration: Duration) {
        test.advanceTimeBy(duration)
        test.runCurrent()
    }

    private fun Phone.loseConnection() {
        network.computers.clear()
        connection.drop()
        test.runCurrent()
    }

    // Pairing

    @Test
    fun `pairs, saves and connects`() = phoneTest {
        val computer = computer()
        session.pair(find(computer))
        assertEquals(Phase.Pairing(null), phase)
        assertEquals("Living Room PC", state.computerName)
        test.runCurrent()
        assertEquals(Phase.Pairing(computer.lastCode), phase)
        assertEquals(listOf(Haptic.PRESS), haptics)
        assertEquals(0, store.saves)

        connection.computer!!.approve()
        test.runCurrent()
        assertEquals(Phase.Connected, phase)
        assertEquals(listOf(Haptic.PRESS, Haptic.SUCCESS), haptics)
        assertEquals(listOf(PairedComputer("pc-1", "Living Room PC")), state.computers)
        assertEquals("pc-1", state.selectedID)
        assertEquals("Notepad", state.status?.frontApp)
        val saved = store.computers.single()
        assertArrayEquals(computer.phones["phone-1"], saved.credential)
        assertEquals(Phone.ADDRESS, saved.lastAddress)
        assertNull(saved.typedAddress)
        // Pairing and signing in share one connection.
        assertEquals(1, network.connections.size)
    }

    @Test
    fun `wrong confirmation saves nothing and sends nothing`() = phoneTest {
        showingCode().wrongConfirmation = true
        connection.computer!!.approve()
        test.runCurrent()
        assertEquals(0, store.saves)
        assertNull(store.selectedID)
        assertFalse(session.send(Command.VolumeUp))
        assertEquals(listOf("pair.request", "pair.reveal"), connection.steps)
        assertEquals(2, connection.sent.size)
    }

    private fun refusesToSignIn(change: PretendComputer.() -> Unit) = phoneTest {
        val computer = computer()
        remember(computer)
        val saves = store.saves
        computer.change()
        session
        test.runCurrent()
        assertTrue(phase is Phase.Failed)
        assertEquals(saves, store.saves)
        assertFalse(session.send(Command.VolumeUp))
        assertEquals(listOf("auth.hello"), connection.steps)
        assertEquals(1, connection.sent.size)
        // It doesn't keep trying by itself.
        wait(60.seconds)
        assertEquals(1, network.connections.size)
    }

    @Test
    fun `wrong proof saves nothing and sends nothing`() = refusesToSignIn { wrongProof = true }

    @Test
    fun `wrong computer saves nothing and sends nothing`() = refusesToSignIn {
        id = "pc-2"
        name = "Impostor"
    }

    @Test
    fun `encrypted frames before sign-in are ignored`() = phoneTest {
        showingCode()
        connection.deliver(Frame(Frame.Kind.ENCRYPTED, ByteArray(40)))
        test.runCurrent()
        assertTrue(state.isPairing)
    }

    @Test
    fun `cancelled pairing saves nothing`() = phoneTest {
        showingCode()
        session.cancelPairing()
        assertEquals(Phase.Idle, phase)
        assertNull(state.computerName)
        assertTrue(connection.isClosed)
        connection.computer!!.approve()
        test.runCurrent()
        assertEquals(Phase.Idle, phase)
        assertEquals(0, store.saves)
        assertEquals(1, network.connections.size)
    }

    @Test
    fun `cancelled pairing goes back to the selected computer`() = phoneTest {
        connected()
        val other = computer("pc-2", "Office", Phone.OTHER_ADDRESS)
        session.pair(find(other, Phone.OTHER_ADDRESS))
        test.runCurrent()
        assertTrue(state.isPairing)
        session.cancelPairing()
        test.runCurrent()
        assertEquals(Phase.Connected, phase)
        assertEquals("Living Room PC", state.computerName)
        assertEquals(1, store.computers.size)
    }

    // Connecting

    @Test
    fun `waits for discovery when it knows no address`() = phoneTest {
        val computer = computer()
        remember(computer, last = null)
        session
        test.runCurrent()
        assertEquals(Phase.Searching, phase)
        assertTrue(state.isBrowsing)
        // Another computer doesn't count.
        discovery.found.value = listOf(FoundComputer("pc-9", "Other", listOf("10.0.0.9"), 1))
        test.runCurrent()
        assertEquals(Phase.Searching, phase)
        discovery.found.value = listOf(find(computer))
        test.runCurrent()
        assertEquals(Phase.Connected, phase)
        assertEquals(Phone.ADDRESS, store.computers.single().lastAddress)
    }

    @Test
    fun `a new name on the computer is taken over`() = phoneTest {
        val computer = computer()
        remember(computer)
        computer.name = "Cinema"
        session
        test.runCurrent()
        assertEquals("Cinema", state.computerName)
        assertEquals("Cinema", store.computers.single().name)
        assertEquals("Cinema", state.selected?.name)
    }

    @Test
    fun `connects by address to an unknown computer`() = phoneTest {
        computer(address = Phone.OTHER_ADDRESS)
        session.connectByAddress(" 10.0.0.5 ", 47863)
        test.runCurrent()
        assertTrue(state.isPairing)
        connection.computer!!.approve()
        test.runCurrent()
        assertEquals(Phase.Connected, phase)
        assertEquals(Phone.OTHER_ADDRESS, store.computers.single().typedAddress)
    }

    @Test
    fun `connects by address to a known computer`() = phoneTest {
        val computer = computer(address = Phone.OTHER_ADDRESS)
        remember(computer, typed = Phone.OTHER_ADDRESS, last = null)
        store.selectedID = null
        session
        test.runCurrent()
        assertEquals(Phase.Idle, phase)
        session.connectByAddress("10.0.0.5", 47863)
        test.runCurrent()
        assertEquals(Phase.Connected, phase)
        assertEquals("pc-1", state.selectedID)
        assertEquals(listOf("auth.hello", "auth.response"), connection.steps)
    }

    @Test
    fun `an impossible address does nothing`() = phoneTest {
        session.connectByAddress("  ", 47863)
        session.connectByAddress("10.0.0.5", 0)
        session.connectByAddress("10.0.0.5", 65536)
        assertEquals(Phase.Idle, phase)
        assertEquals(0, network.connections.size)
    }

    @Test
    fun `switches between computers`() = phoneTest {
        val first = connected()
        val second = computer("pc-2", "Office", Phone.OTHER_ADDRESS)
        remember(second, last = Phone.OTHER_ADDRESS)
        val old = connection
        session.connect("pc-2")
        assertNull(state.status)
        assertTrue(old.isClosed)
        test.runCurrent()
        assertEquals("Office", state.computerName)
        assertTrue(session.send(Command.VolumeUp))
        test.runCurrent()
        assertEquals(listOf<Command>(Command.VolumeUp), second.commands)
        assertEquals(emptyList<Command>(), first.commands)
        // Something the first one sent earlier no longer changes anything.
        old.computer!!.sendStatus("Old")
        test.runCurrent()
        assertEquals("Notepad", state.status?.frontApp)
    }

    // Reconnecting

    @Test
    fun `tries again after 0,3 then 1, 2, 4 and 8 seconds`() = phoneTest {
        connected()
        network.connections.clear()
        network.computers.clear()
        session.retryNow()
        test.runCurrent()
        wait(24.seconds)
        val times = network.connections.map { it.openedAt }
        assertEquals(listOf(0L, 300, 1_300, 3_300, 7_300, 15_300, 23_300), times)
        assertEquals(Phase.Reconnecting, phase)
        assertEquals(7, state.reconnectAttempts)
    }

    @Test
    fun `an attempt without an answer ends after 10 seconds`() = phoneTest {
        connected()
        network.isUnreachable = true
        connection.drop()
        wait(300.milliseconds)
        assertEquals(2, network.connections.size)
        wait(10.seconds)
        assertTrue(connection.isClosed)
        assertEquals(2, state.reconnectAttempts)
        wait(1.seconds)
        assertEquals(3, network.connections.size)
    }

    @Test
    fun `takes turns between the found and the typed address`() = phoneTest {
        val computer = PretendComputer()
        remember(computer, typed = Phone.OTHER_ADDRESS)
        session
        wait(4.seconds)
        assertEquals(
            listOf(Phone.ADDRESS, Phone.OTHER_ADDRESS, Phone.ADDRESS, Phone.OTHER_ADDRESS),
            network.connections.map { it.addresses.single() },
        )
    }

    @Test
    fun `prefers where discovery finds it now`() = phoneTest {
        val computer = computer(address = Phone.OTHER_ADDRESS)
        remember(computer, last = Phone.ADDRESS)
        discovery.found.value = listOf(find(computer, Phone.OTHER_ADDRESS))
        session
        test.runCurrent()
        assertEquals(Phase.Connected, phase)
        assertEquals(Phone.OTHER_ADDRESS, store.computers.single().lastAddress)
    }

    @Test
    fun `reconnects by itself, without a vibration`() = phoneTest {
        val computer = connected()
        haptics.clear()
        loseConnection()
        assertEquals(Phase.Reconnecting, phase)
        assertEquals("Notepad", state.status?.frontApp)
        network.computers[Phone.ADDRESS] = computer
        wait(300.milliseconds)
        assertEquals(Phase.Connected, phase)
        assertEquals(0, state.reconnectAttempts)
        assertFalse(state.isRecovering)
        assertEquals(emptyList<Haptic>(), haptics)
    }

    @Test
    fun `discovery helps only after the second failed attempt`() = phoneTest {
        val computer = connected()
        loseConnection()
        network.computers[Phone.OTHER_ADDRESS] = computer
        discovery.found.value = listOf(find(computer, Phone.ADDRESS))
        test.runCurrent()
        assertEquals(1, network.connections.size)
        wait(300.milliseconds)
        assertEquals(2, state.reconnectAttempts)
        discovery.found.value = listOf(find(computer, Phone.OTHER_ADDRESS))
        test.runCurrent()
        assertEquals(Phase.Connected, phase)
        assertEquals(300, test.currentTime)
    }

    @Test
    fun `pings, and gives up on a silent computer`() = phoneTest {
        val computer = connected()
        wait(30.seconds)
        assertEquals(10, computer.pings)
        assertEquals(Phase.Connected, phase)
        computer.isSilent = true
        // Exactly 9 seconds of silence are still fine.
        wait(9.seconds)
        assertEquals(Phase.Connected, phase)
        wait(3.seconds)
        assertEquals(Phase.Reconnecting, phase)
        assertTrue(network.connections.first().isClosed)
        computer.isSilent = false
        wait(300.milliseconds)
        assertEquals(Phase.Connected, phase)
    }

    @Test
    fun `controls stay on for two and a half seconds`() = phoneTest {
        connected()
        assertFalse(state.isRecovering)
        loseConnection()
        assertTrue(state.controlsEnabled)
        wait(2.499.seconds)
        assertTrue(state.controlsEnabled)
        wait(1.milliseconds)
        assertFalse(state.controlsEnabled)
        assertEquals(Phase.Reconnecting, phase)
    }

    @Test
    fun `a damaged or repeated frame ends the connection`() = phoneTest {
        val computer = connected()
        val first = connection
        val frame = Frame(Frame.Kind.ENCRYPTED, first.computer!!.channel!!.seal("{}".toByteArray()))
        first.deliver(frame)
        test.runCurrent()
        assertEquals(Phase.Connected, phase)
        first.deliver(frame)
        test.runCurrent()
        assertEquals(Phase.Reconnecting, phase)
        assertTrue(first.isClosed)
        wait(300.milliseconds)
        assertEquals(Phase.Connected, phase)
        assertEquals(emptyList<Command>(), computer.commands)
    }

    @Test
    fun `unknown events are ignored`() = phoneTest {
        connected()
        connection.computer!!.encrypted("""{"version":1,"type":"event","event":"pc.battery","payload":{}}""")
        connection.computer!!.encrypted("""{"version":1,"type":"event","event":"media.nowPlaying","payload":{}}""")
        connection.computer!!.sendStatus("Edge")
        test.runCurrent()
        assertEquals(Phase.Connected, phase)
        assertEquals("Edge", state.status?.frontApp)
    }

    // Background and network

    @Test
    fun `background closes the connection and foreground brings it back`() = phoneTest {
        connected()
        haptics.clear()
        session.setForeground(false)
        test.runCurrent()
        assertTrue(connection.isClosed)
        assertEquals(Phase.Connecting, phase)
        assertFalse(state.isBrowsing)
        assertFalse(session.send(Command.VolumeUp))
        wait(600.seconds)
        assertEquals(1, network.connections.size)
        assertFalse(state.controlsEnabled)

        session.setForeground(true)
        assertTrue(state.controlsEnabled)
        test.runCurrent()
        assertTrue(state.isBrowsing)
        assertEquals(Phase.Connected, phase)
        assertEquals(2, network.connections.size)
    }

    @Test
    fun `nothing reconnects in the background`() = phoneTest {
        connected()
        loseConnection()
        session.setForeground(false)
        session.networkAvailable()
        session.retryNow()
        wait(60.seconds)
        assertEquals(1, network.connections.size)
        assertEquals(0, discovery.restarts)
    }

    @Test
    fun `network back tries again at once`() = phoneTest {
        val computer = connected()
        session.networkAvailable()
        assertEquals(1, network.connections.size)
        loseConnection()
        wait(10.seconds)
        assertEquals(5, state.reconnectAttempts)
        network.computers[Phone.ADDRESS] = computer
        val before = test.currentTime
        session.networkAvailable()
        test.runCurrent()
        assertEquals(1, discovery.restarts)
        assertEquals(Phase.Connected, phase)
        assertEquals(before, test.currentTime)
    }

    // Commands

    @Test
    fun `sends commands with a vibration`() = phoneTest {
        val computer = connected()
        haptics.clear()
        assertTrue(session.perform(Command.VolumeUp))
        assertTrue(session.perform(Command.ToggleMute, Haptic.PRESS))
        assertTrue(session.perform(Command.VolumeDown, null))
        assertTrue(session.send(Command.PointerMove(1.5, -2.0)))
        test.runCurrent()
        assertEquals(
            listOf(Command.VolumeUp, Command.ToggleMute, Command.VolumeDown, Command.PointerMove(1.5, -2.0)),
            computer.commands,
        )
        assertEquals(listOf(Haptic.TAP, Haptic.PRESS), haptics)
    }

    @Test
    fun `a tap without a connection vibrates as an error, but not during a quick reconnect`() = phoneTest {
        connected()
        haptics.clear()
        loseConnection()
        assertFalse(session.perform(Command.VolumeUp))
        assertEquals(emptyList<Haptic>(), haptics)
        wait(3.seconds)
        assertFalse(session.perform(Command.VolumeUp))
        assertFalse(session.perform(Command.Scroll(0.0, 1.0)))
        assertEquals(listOf(Haptic.ERROR), haptics)
    }

    @Test
    fun `a command the computer would refuse isn't sent`() = phoneTest {
        val computer = connected()
        assertFalse(session.send(Command.Text("")))
        assertFalse(session.send(Command.Text("a".repeat(513))))
        assertFalse(session.send(Command.SetVolume(1.5)))
        assertFalse(session.send(Command.PointerMove(Double.NaN, 0.0)))
        test.runCurrent()
        assertEquals(emptyList<Command>(), computer.commands)
        assertEquals(Phase.Connected, phase)
    }

    @Test
    fun `a tap is never sent twice`() = phoneTest {
        val computer = connected()
        // This one leaves the phone, but the connection breaks before an answer.
        assertTrue(session.perform(Command.VolumeUp))
        connection.drop()
        test.runCurrent()
        assertEquals(1, computer.commands.size)
        // And this one never leaves it.
        assertFalse(session.perform(Command.ToggleMute))
        wait(300.milliseconds)
        assertEquals(Phase.Connected, phase)
        wait(30.seconds)
        assertEquals(listOf<Command>(Command.VolumeUp), computer.commands)
        assertEquals(1, network.connections.first().sent.count { it.kind == Frame.Kind.ENCRYPTED })
    }

    @Test
    fun `a tap lost with the connection isn't sent on the next one`() = phoneTest {
        val computer = connected()
        computer.isSilent = true
        assertTrue(session.perform(Command.VolumeUp))
        connection.drop()
        test.runCurrent()
        computer.isSilent = false
        wait(30.seconds)
        assertEquals(Phase.Connected, phase)
        assertEquals(emptyList<Command>(), computer.commands)
    }

    // Errors after a command

    @Test
    fun `shows the same error once in 20 seconds`() = phoneTest {
        val computer = connected()
        haptics.clear()
        val error = ErrorInfo(ErrorCode.UNSUPPORTED, "No volume control.")
        fun fail(code: String, message: String) {
            computer.commandError = code to message
            session.send(Command.VolumeUp)
            test.runCurrent()
        }
        fail("unsupported", error.message)
        assertEquals(error, state.commandError)
        // Nothing replaces an error that is on the screen.
        fail("failed", "Something else.")
        assertEquals(error, state.commandError)

        session.dismissCommandError()
        assertNull(state.commandError)
        wait(19.seconds)
        fail("unsupported", error.message)
        assertNull(state.commandError)
        // Another one is news.
        fail("failed", "Something else.")
        assertEquals(ErrorInfo(ErrorCode.FAILED, "Something else."), state.commandError)
        session.dismissCommandError()
        fail("unsupported", error.message)
        assertNull(state.commandError)

        wait(1.seconds)
        fail("unsupported", error.message)
        assertEquals(error, state.commandError)
        assertEquals(List(6) { Haptic.WARNING }, haptics)
    }

    // Forgetting

    @Test
    fun `forgets the only computer`() = phoneTest {
        connected()
        session.forget("pc-1")
        assertTrue(connection.isClosed)
        assertEquals(Phase.Idle, phase)
        assertNull(state.computerName)
        assertNull(state.status)
        assertNull(state.selectedID)
        assertEquals(emptyList<PairedComputer>(), state.computers)
        assertEquals(emptyList<SavedComputer>(), store.computers)
        wait(60.seconds)
        assertEquals(1, network.connections.size)
    }

    @Test
    fun `forgetting while reconnecting stops it`() = phoneTest {
        connected()
        loseConnection()
        session.forget("pc-1")
        wait(60.seconds)
        assertEquals(Phase.Idle, phase)
        assertEquals(1, network.connections.size)
    }

    @Test
    fun `forgetting the selected computer goes to the next one`() = phoneTest {
        val second = computer("pc-2", "Office", Phone.OTHER_ADDRESS)
        remember(second, last = Phone.OTHER_ADDRESS)
        connected()
        session.forget("pc-1")
        test.runCurrent()
        assertEquals("pc-2", store.selectedID)
        assertEquals("Office", state.computerName)
        assertEquals(Phase.Connected, phase)
    }

    @Test
    fun `forgetting another computer changes nothing here`() = phoneTest {
        remember(PretendComputer("pc-2", "Office"))
        connected()
        session.forget("pc-2")
        test.runCurrent()
        assertEquals(Phase.Connected, phase)
        assertEquals(1, network.connections.size)
        assertEquals(listOf("pc-1"), state.computers.map { it.id })
    }
}
