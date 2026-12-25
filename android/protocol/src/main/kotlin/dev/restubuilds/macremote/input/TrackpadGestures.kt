package dev.restubuilds.macremote.input

import dev.restubuilds.macremote.protocol.Command
import dev.restubuilds.macremote.protocol.MouseButton
import dev.restubuilds.macremote.remote.Haptic
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.min

/**
 * Turns touches into pointer commands, with the same feel as the iPhone app.
 *
 * - One finger moves the pointer. A quick tap clicks; taps in quick succession double- and
 *   triple-click.
 * - Two fingers scroll. A quick two-finger tap right-clicks.
 * - Holding one finger still starts a drag. Lifting the finger keeps the drag for a moment, so
 *   touching again continues it. A tap drops it.
 *
 * Positions are in dp, times in milliseconds. [send] is for moves and scrolls, [perform] for
 * everything that gives feedback to the fingers.
 */
class TrackpadGestures(
    private val send: (Command) -> Unit,
    private val perform: (Command, Haptic) -> Unit,
    private val onDragging: (Boolean) -> Unit,
    private val scope: CoroutineScope,
    /** Whether the surface is taller than wide. */
    private val portrait: () -> Boolean,
) {
    private class Point(val x: Double, val y: Double)

    private val fingers = LinkedHashMap<Long, Point>()

    // The current gesture: from the first finger down to the last finger up.
    private var gestureStart = 0L
    private var travel = 0.0
    private var maxFingers = 0
    private var pendingX = 0.0
    private var pendingY = 0.0
    private var isMoving = false

    private var isDragging = false
    private var movedWhileDragging = false

    /** The gesture started while a lifted drag was waiting, so a tap drops the drag. */
    private var resumedDrag = false
    private var holdJob: Job? = null
    private var releaseJob: Job? = null

    private var lastTapTime: Long? = null
    private var tapCount = 0

    fun down(id: Long, x: Float, y: Float, timeMs: Long) {
        if (fingers.isEmpty()) beginGesture(timeMs)
        fingers[id] = Point(x.toDouble(), y.toDouble())
        maxFingers = maxOf(maxFingers, fingers.size)
        if (fingers.size == 1 && !isDragging) scheduleHold() else holdJob?.cancel()
    }

    /** One finger moved. The surface moves by the centre of all fingers. */
    fun move(id: Long, x: Float, y: Float, @Suppress("UNUSED_PARAMETER") timeMs: Long) {
        val old = fingers[id] ?: return
        val dx = (x - old.x) / fingers.size
        val dy = (y - old.y) / fingers.size
        if (dx == 0.0 && dy == 0.0) return
        fingers[id] = Point(x.toDouble(), y.toDouble())
        travel += hypot(dx, dy)
        if (travel > HOLD_SLOP) holdJob?.cancel()
        when (fingers.size) {
            1 -> movePointer(dx, dy)
            2 -> send(Command.Scroll(dx * SCROLL_GAIN, dy * SCROLL_GAIN))
        }
    }

    fun up(id: Long, x: Float, y: Float, timeMs: Long) {
        move(id, x, y, timeMs)
        // The next move counts from the fingers that are left, so nothing jumps.
        if (fingers.remove(id) == null || fingers.isNotEmpty()) return
        holdJob?.cancel()
        val isTap = timeMs - gestureStart < TAP_MS && travel < TAP_SLOP

        if (isDragging) {
            // A tap drops a waiting drag; a hold released without moving is a long click.
            if ((resumedDrag && isTap) || !movedWhileDragging) endDrag() else scheduleRelease()
            return
        }
        if (!isTap) return
        if (maxFingers >= 2) {
            perform(Command.PointerClick(MouseButton.RIGHT, 1), Haptic.PRESS)
        } else {
            val last = lastTapTime
            tapCount = if (last != null && timeMs - last < MULTI_CLICK_MS) min(tapCount + 1, 3) else 1
            lastTapTime = timeMs
            perform(Command.PointerClick(MouseButton.LEFT, tapCount), Haptic.TAP)
        }
    }

    /** The system took the touches away. */
    fun cancel() = reset()

    /** Forgets all fingers and lets go of the button. For leaving the screen. */
    fun reset() {
        holdJob?.cancel()
        fingers.clear()
        endDrag()
    }

    private fun beginGesture(timeMs: Long) {
        gestureStart = timeMs
        travel = 0.0
        maxFingers = 0
        pendingX = 0.0
        pendingY = 0.0
        isMoving = false
        resumedDrag = isDragging
        releaseJob?.cancel()
    }

    private fun movePointer(dx: Double, dy: Double) {
        var x = dx
        var y = dy
        if (!isMoving) {
            pendingX += dx
            pendingY += dy
            // Ignored at first, so taps don't nudge the pointer.
            if (hypot(pendingX, pendingY) < MOVE_THRESHOLD) return
            isMoving = true
            x = pendingX
            y = pendingY
        }
        if (isDragging) movedWhileDragging = true
        // The computer's screen is wide and an upright phone narrow.
        val sideways = if (portrait()) PORTRAIT_HORIZONTAL_GAIN else 1.0
        send(Command.PointerMove(accelerated(x) * sideways, accelerated(y)))
    }

    /** Slow movements stay precise; fast swipes cover more distance. */
    private fun accelerated(value: Double) = value * SPEED * (1 + min(abs(value), 40.0) * 0.06)

    private fun scheduleHold() {
        holdJob?.cancel()
        holdJob = scope.launch {
            delay(HOLD_MS)
            if (fingers.size != 1 || travel > HOLD_SLOP || isDragging) return@launch
            isDragging = true
            movedWhileDragging = false
            resumedDrag = false
            onDragging(true)
            perform(Command.PointerButton(MouseButton.LEFT, isPressed = true), Haptic.PRESS)
        }
    }

    private fun scheduleRelease() {
        releaseJob?.cancel()
        releaseJob = scope.launch {
            delay(DRAG_LOCK_MS)
            endDrag()
        }
    }

    private fun endDrag() {
        if (isDragging) {
            isDragging = false
            movedWhileDragging = false
            onDragging(false)
            perform(Command.PointerButton(MouseButton.LEFT, isPressed = false), Haptic.TICK)
        }
        releaseJob?.cancel()
    }

    private companion object {
        const val SPEED = 1.4
        const val SCROLL_GAIN = 1.6
        const val PORTRAIT_HORIZONTAL_GAIN = 1.4
        const val HOLD_MS = 450L
        const val HOLD_SLOP = 6.0
        const val TAP_MS = 300L
        const val TAP_SLOP = 10.0
        const val MULTI_CLICK_MS = 350L
        const val MOVE_THRESHOLD = 3.0
        const val DRAG_LOCK_MS = 800L
    }
}
