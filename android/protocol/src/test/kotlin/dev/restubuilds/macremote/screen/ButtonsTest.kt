package dev.restubuilds.macremote.screen

import dev.restubuilds.macremote.protocol.Command
import dev.restubuilds.macremote.protocol.ComputerStatus
import dev.restubuilds.macremote.protocol.Key
import dev.restubuilds.macremote.protocol.KeyModifier.COMMAND
import dev.restubuilds.macremote.protocol.KeyModifier.CONTROL
import dev.restubuilds.macremote.protocol.MediaAction
import dev.restubuilds.macremote.protocol.MouseButton
import dev.restubuilds.macremote.protocol.NavigationAction
import dev.restubuilds.macremote.remote.FoundComputer
import dev.restubuilds.macremote.remote.Haptic
import dev.restubuilds.macremote.remote.Phase
import dev.restubuilds.macremote.remote.Remote
import dev.restubuilds.macremote.remote.RemoteState
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class ButtonsTest {
    /** Notes what is sent. */
    private class FakeRemote(var isConnected: Boolean = true) : Remote {
        val performed = mutableListOf<Pair<Command, Haptic?>>()
        val sent = mutableListOf<Command>()
        override val state = MutableStateFlow(RemoteState())
        override val haptics = MutableSharedFlow<Haptic>()
        override fun perform(command: Command, feedback: Haptic?) = isConnected.also { if (it) performed += command to feedback }
        override fun send(command: Command) = isConnected.also { if (it) sent += command }
        override fun pair(computer: FoundComputer) = Unit
        override fun connect(computerID: String) = Unit
        override fun connectByAddress(host: String, port: Int) = Unit
        override fun pairAgain() = Unit
        override fun cancelPairing() = Unit
        override fun retryNow() = Unit
        override fun forget(computerID: String) = Unit
        override fun dismissCommandError() = Unit
        override fun setForeground(isForeground: Boolean) = Unit
        override fun networkAvailable() = Unit
    }

    private data class Row(val label: String, val command: Command, val haptic: Haptic, val repeats: Boolean = false)

    private fun assertButtons(buttons: List<CommandButton>, vararg rows: Row) {
        val remote = FakeRemote()
        buttons.forEach { remote.press(it) }
        assertEquals(rows.map { it.command to it.haptic }, remote.performed)
        assertEquals(rows.toList(), buttons.map { Row(it.label, it.command, it.haptic, it.repeats) })
    }

    /** A-8 */
    @Test
    fun `navigate sends what the iPhone sends`() = assertButtons(
        NavigateButton.entries,
        Row("Up", Command.Navigation(NavigationAction.UP), Haptic.TAP, repeats = true),
        Row("Right", Command.Navigation(NavigationAction.RIGHT), Haptic.TAP, repeats = true),
        Row("Down", Command.Navigation(NavigationAction.DOWN), Haptic.TAP, repeats = true),
        Row("Left", Command.Navigation(NavigationAction.LEFT), Haptic.TAP, repeats = true),
        Row("Select", Command.Navigation(NavigationAction.SELECT), Haptic.PRESS),
        Row("Back", Command.Navigation(NavigationAction.BACK), Haptic.TAP),
        Row("Home", Command.Navigation(NavigationAction.HOME), Haptic.TAP),
        Row("Esc", Command.Navigation(NavigationAction.ESCAPE), Haptic.TAP),
    )

    @Test
    fun `trackpad buttons send what the iPhone sends`() = assertButtons(
        TrackpadButton.entries,
        Row("Click", Command.PointerClick(MouseButton.LEFT, 1), Haptic.TAP),
        Row("Right Click", Command.PointerClick(MouseButton.RIGHT, 1), Haptic.TAP),
    )

    @Test
    fun `media sends what the iPhone sends`() = assertButtons(
        MediaButton.entries,
        Row("Previous", Command.Media(MediaAction.PREVIOUS), Haptic.TAP),
        Row("Play or Pause", Command.Media(MediaAction.PLAY_PAUSE), Haptic.PRESS),
        Row("Next", Command.Media(MediaAction.NEXT), Haptic.TAP),
        Row("Volume Down", Command.VolumeDown, Haptic.TAP, repeats = true),
        Row("Volume Up", Command.VolumeUp, Haptic.TAP, repeats = true),
        Row("Mute", Command.ToggleMute, Haptic.TAP),
    )

    @Test
    fun `keys send what the iPhone sends`() = assertButtons(
        KeyButton.entries,
        Row("Esc", Command.PressKey(Key.ESCAPE), Haptic.TAP),
        Row("Tab", Command.PressKey(Key.TAB), Haptic.TAP),
        Row("Space", Command.PressKey(Key.SPACE), Haptic.TICK, repeats = true),
        Row("Enter", Command.PressKey(Key.RETURN), Haptic.TAP),
        Row("Backspace", Command.PressKey(Key.DELETE), Haptic.TICK, repeats = true),
        Row("Fwd Delete", Command.PressKey(Key.FORWARD_DELETE), Haptic.TICK, repeats = true),
        Row("Page Up", Command.PressKey(Key.PAGE_UP), Haptic.TICK, repeats = true),
        Row("Page Down", Command.PressKey(Key.PAGE_DOWN), Haptic.TICK, repeats = true),
        Row("Left", Command.PressKey(Key.LEFT), Haptic.TICK, repeats = true),
        Row("Up", Command.PressKey(Key.UP), Haptic.TICK, repeats = true),
        Row("Down", Command.PressKey(Key.DOWN), Haptic.TICK, repeats = true),
        Row("Right", Command.PressKey(Key.RIGHT), Haptic.TICK, repeats = true),
    )

    @Test
    fun `shortcuts send what the iPhone sends`() = assertButtons(
        Shortcut.entries,
        Row("Search", Command.PressKey(Key.SPACE, listOf(COMMAND)), Haptic.TAP),
        Row("Switch App", Command.PressKey(Key.TAB, listOf(COMMAND)), Haptic.TAP),
        Row("Full Screen", Command.PressKey(Key.F, listOf(CONTROL, COMMAND)), Haptic.TAP),
        Row("Video Full Screen", Command.PressKey(Key.F), Haptic.TAP),
        Row("Find", Command.PressKey(Key.F, listOf(COMMAND)), Haptic.TAP),
        Row("Address Bar", Command.PressKey(Key.L, listOf(COMMAND)), Haptic.TAP),
        Row("New Tab", Command.PressKey(Key.T, listOf(COMMAND)), Haptic.TAP),
        Row("Close Tab", Command.PressKey(Key.W, listOf(COMMAND)), Haptic.TAP),
        Row("Reload", Command.PressKey(Key.R, listOf(COMMAND)), Haptic.TAP),
        Row("Quit App", Command.PressKey(Key.Q, listOf(COMMAND)), Haptic.PRESS),
    )

    /** A-9: the screen asks for exactly this one. */
    @Test
    fun `only Quit App asks first`() {
        assertEquals(listOf(Shortcut.QUIT_APP), Shortcut.entries.filter { it.needsConfirmation })
        assertEquals("Quit the frontmost app?", QuitQuestion.TITLE)
        assertEquals("Unsaved changes in that app may be lost.", QuitQuestion.TEXT)
    }

    /** A-11 */
    @Test
    fun `key hints for a PC and a Mac`() {
        val windows = ComputerStatus("PC", platform = "windows")
        assertEquals(
            listOf("Win S", "Alt Tab", "F11", "F", "Ctrl F", "Ctrl L", "Ctrl T", "Ctrl W", "Ctrl R", "Alt F4"),
            Shortcut.entries.map { it.hint(windows).shown },
        )
        for (mac in listOf(ComputerStatus("Mac"), null)) {
            assertEquals(
                listOf("⌘ Space", "⌘ Tab", "⌃⌘F", "F", "⌘F", "⌘L", "⌘T", "⌘W", "⌘R", "⌘Q"),
                Shortcut.entries.map { it.hint(mac).shown },
            )
        }
        assertEquals("Control Command F", Shortcut.FULL_SCREEN.hint(null).spoken)
        assertEquals("Windows S", Shortcut.SEARCH.hint(windows).spoken)
    }

    /** A-17 */
    @Test
    fun `volume that can't be changed is off and says why`() {
        val connected = RemoteState(phase = Phase.Connected)
        fun state(canControl: Boolean, device: String?) =
            connected.copy(status = ComputerStatus("PC", canControlVolume = canControl, outputDevice = device))

        val normal = state(true, "Speakers")
        assertTrue(normal.canChangeVolume)
        assertNull(normal.status!!.volumeNote)
        assertFalse(normal.copy(phase = Phase.Reconnecting).canChangeVolume)

        val television = state(false, "TV")
        assertFalse(television.canChangeVolume)
        assertEquals("Use your TV or speaker remote for this output.", television.status!!.volumeNote)

        val nothing = state(false, null)
        assertFalse(nothing.canChangeVolume)
        assertEquals("This computer has no sound output.", nothing.status!!.volumeNote)
        assertFalse(connected.canChangeVolume)
    }

    @Test
    fun `the arrows cover the ring with small gaps`() {
        assertEquals(NavigateButton.UP, arrowAt(0.0, -70.0, 100.0))
        assertEquals(NavigateButton.DOWN, arrowAt(10.0, 70.0, 100.0))
        assertEquals(NavigateButton.LEFT, arrowAt(-70.0, 10.0, 100.0))
        assertEquals(NavigateButton.LEFT, arrowAt(-70.0, -10.0, 100.0))
        assertEquals(NavigateButton.RIGHT, arrowAt(70.0, 0.0, 100.0))
        assertNull(arrowAt(50.0, 50.0, 100.0))
        assertNull(arrowAt(0.0, 20.0, 100.0))
        assertNull(arrowAt(0.0, 101.0, 100.0))
    }

    @Test
    fun `sending a text`() {
        val remote = FakeRemote()
        assertTrue(remote.sendText("hello", pressEnter = true))
        assertTrue(remote.sendText("again", pressEnter = false))
        assertEquals(listOf<Pair<Command, Haptic?>>(Command.Text("hello") to Haptic.PRESS, Command.Text("again") to Haptic.PRESS), remote.performed)
        assertEquals(listOf<Command>(Command.PressKey(Key.RETURN)), remote.sent)
        assertFalse(remote.sendText("", pressEnter = true))
    }

    @Test
    fun `a text without a connection stays in the field and sends no Enter later`() {
        val remote = FakeRemote(isConnected = false)
        assertFalse(remote.sendText("hello", pressEnter = true))
        remote.isConnected = true
        assertTrue(remote.performed.isEmpty() && remote.sent.isEmpty())
    }

    @Test
    fun `a long text ends between two characters`() {
        assertEquals(512, sendableText("a".repeat(600)).length)
        assertEquals("a".repeat(511), sendableText("a".repeat(511) + "👍" + "b"))
        assertEquals("a".repeat(510) + "👍", sendableText("a".repeat(510) + "👍" + "b"))
    }
}
