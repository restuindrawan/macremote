package dev.restubuilds.macremote.input

import dev.restubuilds.macremote.protocol.Command
import dev.restubuilds.macremote.protocol.Command.PointerButton
import dev.restubuilds.macremote.protocol.Command.PointerClick
import dev.restubuilds.macremote.protocol.Command.PointerMove
import dev.restubuilds.macremote.protocol.Command.PressKey
import dev.restubuilds.macremote.protocol.Command.Scroll
import dev.restubuilds.macremote.protocol.Command.Text
import dev.restubuilds.macremote.protocol.Key
import dev.restubuilds.macremote.protocol.MouseButton.LEFT
import dev.restubuilds.macremote.protocol.MouseButton.RIGHT
import dev.restubuilds.macremote.remote.Haptic
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.currentTime
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

@OptIn(ExperimentalCoroutinesApi::class)
class TrackpadGesturesTest {
    private class Pad(private val test: TestScope, portrait: Boolean = false) {
        val sent = mutableListOf<Command>()
        val felt = mutableListOf<Haptic>()
        var dragging = false
        val gestures = TrackpadGestures(
            send = { sent += it },
            perform = { command, haptic -> sent += command; felt += haptic },
            onDragging = { dragging = it },
            scope = test.backgroundScope,
            portrait = { portrait },
        )

        fun down(id: Long, x: Float, y: Float) = gestures.down(id, x, y, test.currentTime)
        fun move(id: Long, x: Float, y: Float) = gestures.move(id, x, y, test.currentTime)
        fun up(id: Long, x: Float, y: Float) = gestures.up(id, x, y, test.currentTime)
        fun pass(ms: Long) {
            test.advanceTimeBy(ms)
            test.runCurrent()
        }

        fun tap() {
            down(1, 10f, 10f)
            pass(50)
            up(1, 10f, 10f)
        }
    }

    private val press = PointerButton(LEFT, true)
    private val release = PointerButton(LEFT, false)

    @Test
    fun `a tap clicks and doesn't move the pointer`() = runTest {
        val pad = Pad(this)
        pad.down(1, 10f, 10f)
        pad.move(1, 11f, 11f)
        pad.pass(100)
        pad.up(1, 12f, 11f)
        assertEquals(listOf<Command>(PointerClick(LEFT, 1)), pad.sent)
        assertEquals(listOf(Haptic.TAP), pad.felt)
    }

    @Test
    fun `quick taps count to three, slow ones start again`() = runTest {
        val pad = Pad(this)
        repeat(4) { pad.tap(); pad.pass(100) }
        pad.pass(400)
        pad.tap()
        assertEquals(listOf(1, 2, 3, 3, 1).map { PointerClick(LEFT, it) }, pad.sent)
    }

    @Test
    fun `the first tap ever is a single click`() = runTest {
        val pad = Pad(this)
        pad.gestures.down(1, 0f, 0f, 0)
        pad.gestures.up(1, 0f, 0f, 10)
        assertEquals(listOf<Command>(PointerClick(LEFT, 1)), pad.sent)
    }

    @Test
    fun `a long touch is no tap`() = runTest {
        val pad = Pad(this)
        pad.down(1, 0f, 0f)
        pad.pass(301)
        pad.up(1, 0f, 0f)
        assertEquals(emptyList<Command>(), pad.sent)
    }

    @Test
    fun `two fingers tap right`() = runTest {
        val pad = Pad(this)
        pad.down(1, 0f, 0f)
        pad.down(2, 50f, 0f)
        pad.pass(80)
        pad.up(1, 0f, 0f)
        pad.up(2, 50f, 0f)
        assertEquals(listOf<Command>(PointerClick(RIGHT, 1)), pad.sent)
        assertEquals(listOf(Haptic.PRESS), pad.felt)
    }

    @Test
    fun `moves start after 3 dp with everything so far`() = runTest {
        val pad = Pad(this)
        pad.down(1, 0f, 0f)
        pad.move(1, 2f, 0f)
        assertEquals(emptyList<Command>(), pad.sent)
        pad.move(1, 4f, 0f)
        pad.move(1, 4f, 1f)
        assertMove(4 * 1.4 * (1 + 4 * 0.06), 0.0, pad.sent[0])
        assertMove(0.0, 1.4 * 1.06, pad.sent[1])
    }

    @Test
    fun `speed is capped and sideways is faster on an upright phone`() = runTest {
        val pad = Pad(this, portrait = true)
        pad.down(1, 0f, 0f)
        pad.move(1, 100f, -50f)
        assertMove(100 * 1.4 * 3.4 * 1.4, -50 * 1.4 * 3.4, pad.sent.single())
    }

    @Test
    fun `two fingers scroll with the content following`() = runTest {
        val pad = Pad(this)
        pad.down(1, 0f, 0f)
        pad.down(2, 50f, 0f)
        pad.move(1, 0f, 10f)
        pad.move(2, 50f, 10f)
        val scrolls = pad.sent.map { it as Scroll }
        assertEquals(16.0, scrolls.sumOf { it.dy }, 1e-6)
        assertEquals(0.0, scrolls.sumOf { it.dx }, 1e-6)
    }

    @Test
    fun `lifting one of two fingers doesn't jump`() = runTest {
        val pad = Pad(this)
        pad.down(1, 0f, 0f)
        pad.down(2, 200f, 0f)
        pad.move(2, 200f, 40f)
        pad.pass(400)
        pad.up(1, 0f, 0f)
        pad.sent.clear()
        pad.move(2, 200f, 44f)
        assertMove(0.0, 4 * 1.4 * 1.24, pad.sent.single())
    }

    @Test
    fun `three fingers do nothing`() = runTest {
        val pad = Pad(this)
        for (id in 1L..3L) pad.down(id, id * 40f, 0f)
        for (id in 1L..3L) pad.move(id, id * 40f, 60f)
        for (id in 1L..3L) pad.up(id, id * 40f, 60f)
        // The finger that is lifted second scrolls by nothing, and nothing is clicked.
        assertEquals(emptyList<Command>(), pad.sent)
    }

    @Test
    fun `hold, move and lift drags, and lets go 800 ms later`() = runTest {
        val pad = Pad(this)
        pad.down(1, 0f, 0f)
        pad.move(1, 2f, 0f)
        pad.pass(449)
        assertTrue(pad.sent.isEmpty())
        pad.pass(1)
        assertEquals(listOf<Command>(press), pad.sent)
        assertTrue(pad.dragging)
        pad.move(1, 20f, 0f)
        pad.up(1, 20f, 0f)
        pad.pass(799)
        assertTrue(pad.dragging)
        pad.pass(1)
        assertEquals(release, pad.sent.last())
        assertEquals(false, pad.dragging)
        assertEquals(listOf(Haptic.PRESS, Haptic.TICK), pad.felt)
    }

    @Test
    fun `touching again within 800 ms continues the drag`() = runTest {
        val pad = Pad(this)
        pad.startDrag()
        pad.up(1, 20f, 0f)
        pad.pass(500)
        pad.down(2, 0f, 0f)
        pad.pass(2000)
        pad.move(2, 30f, 0f)
        assertTrue(pad.dragging)
        pad.up(2, 30f, 0f)
        pad.pass(800)
        assertEquals(1, pad.sent.count { it == press })
        assertEquals(1, pad.sent.count { it == release })
    }

    @Test
    fun `a tap drops a waiting drag without a click`() = runTest {
        val pad = Pad(this)
        pad.startDrag()
        pad.up(1, 20f, 0f)
        pad.pass(200)
        pad.tap()
        assertEquals(release, pad.sent.last())
        assertEquals(0, pad.sent.count { it is PointerClick })
        pad.pass(2000)
        assertEquals(1, pad.sent.count { it == release })
    }

    @Test
    fun `hold without moving is a long click`() = runTest {
        val pad = Pad(this)
        pad.down(1, 0f, 0f)
        pad.pass(600)
        pad.up(1, 0f, 0f)
        assertEquals(listOf<Command>(press, release), pad.sent)
    }

    @Test
    fun `moving early or a second finger never starts a drag`() = runTest {
        val pad = Pad(this)
        pad.down(1, 0f, 0f)
        pad.move(1, 7f, 0f)
        pad.pass(1000)
        pad.up(1, 7f, 0f)
        pad.down(1, 0f, 0f)
        pad.down(2, 9f, 0f)
        pad.pass(1000)
        assertEquals(0, pad.sent.count { it is PointerButton })
    }

    @Test
    fun `cancelled touches and leaving the screen let go of the button`() = runTest {
        for (end in listOf(TrackpadGestures::cancel, TrackpadGestures::reset)) {
            val pad = Pad(this)
            pad.startDrag()
            end(pad.gestures)
            assertEquals(release, pad.sent.last())
            pad.pass(2000)
            assertEquals(1, pad.sent.count { it == release })
        }
    }

    @Test
    fun `leaving the screen lets go although the scope is already over`() = runTest {
        val pad = Pad(this)
        pad.startDrag()
        pad.up(1, 20f, 0f)
        pad.gestures.reset()
        assertEquals(release, pad.sent.last())
    }

    private fun Pad.startDrag() {
        down(1, 0f, 0f)
        pass(450)
        move(1, 20f, 0f)
    }

    private fun assertMove(dx: Double, dy: Double, command: Command) {
        command as PointerMove
        assertEquals(dx, command.dx, 1e-6)
        assertEquals(dy, command.dy, 1e-6)
    }
}

class LiveTypingTest {
    private val sent = mutableListOf<Command>()
    private var connected = true
    private val typing = LiveTyping { if (connected) sent.add(it) else false }
    private val backspace = PressKey(Key.DELETE)

    @Test
    fun `letters are sent as they come`() {
        typing.changed("", "h")
        typing.changed("h", "hi")
        assertEquals(listOf<Command>(Text("h"), Text("i")), sent)
        assertEquals("hi", typing.echo.value)
    }

    @Test
    fun `a corrected word deletes and types only what differs`() {
        typing.changed("teh", "the ")
        assertEquals(listOf(backspace, backspace, Text("he ")), sent)
    }

    @Test
    fun `an emoji family and a skin tone are one Backspace each`() {
        typing.changed("a👨‍👩‍👧‍👦", "a")
        typing.changed("👍🏽", "")
        assertEquals(listOf<Command>(backspace, backspace), sent)
    }

    @Test
    fun `an accent added to a letter replaces the letter`() {
        typing.changed("e", "e\u0301")
        assertEquals(listOf(backspace, Text("e\u0301")), sent)
    }

    @Test
    fun `line breaks and tabs are keys`() {
        typing.changed("", "a\tb\r\nc")
        typing.enter()
        assertEquals(
            listOf(Text("a"), PressKey(Key.TAB), Text("b"), PressKey(Key.RETURN), Text("c"), PressKey(Key.RETURN)),
            sent,
        )
        assertEquals("a⇥b⏎c⏎", typing.echo.value)
    }

    @Test
    fun `Backspace on an empty field still reaches the computer`() {
        typing.backspace()
        assertEquals(listOf<Command>(backspace), sent)
        assertEquals("", typing.echo.value)
    }

    @Test
    fun `long pastes are split without breaking a character`() {
        val text = "👍🏽".repeat(300)
        typing.changed("", text)
        val parts = sent.map { (it as Text).text }
        assertTrue(parts.all { it.length <= 512 && it.length % 4 == 0 })
        assertEquals(text, parts.joinToString(""))
        assertEquals("👍🏽".repeat(80), typing.echo.value)
    }

    @Test
    fun `nothing more of a change is sent once the connection is gone`() {
        connected = false
        typing.changed("abc", "xyz")
        assertEquals(emptyList<Command>(), sent)
        assertEquals("", typing.echo.value)
    }
}

@OptIn(ExperimentalCoroutinesApi::class)
class VolumeSenderTest {
    @Test
    fun `sends at most every 80 ms and always the last level`() = runTest {
        val sent = mutableListOf<Pair<Long, Double>>()
        val sender = VolumeSender(backgroundScope) { sent += currentTime to it }
        for (step in 0..20) {
            sender.slide(step / 100.0)
            advanceTimeBy(10)
            runCurrent()
        }
        sender.release(0.7)
        advanceTimeBy(1000)
        assertEquals(0.7, sent.last().second)
        assertEquals(4, sent.size)
        assertTrue(sent.dropLast(1).zipWithNext().all { (a, b) -> b.first - a.first >= 80 })
    }

    @Test
    fun `a finger resting on the slider still gets its last level through`() = runTest {
        val sent = mutableListOf<Double>()
        val sender = VolumeSender(backgroundScope) { sent += it }
        sender.slide(0.1)
        runCurrent()
        sender.slide(0.2)
        sender.slide(1.4)
        advanceTimeBy(500)
        assertEquals(listOf(0.1, 1.0), sent)
    }
}
