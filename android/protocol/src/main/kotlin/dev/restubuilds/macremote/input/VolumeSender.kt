package dev.restubuilds.macremote.input

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Sends the volume slider's level at most every 80 ms, and always the last one. */
class VolumeSender(private val scope: CoroutineScope, private val send: (Double) -> Unit) {
    private var waiting: Double? = null
    private var pause: Job? = null

    /** The finger is still on the slider. */
    fun slide(level: Double) {
        waiting = level.coerceIn(0.0, 1.0)
        if (pause?.isActive == true) return
        pause = scope.launch {
            while (true) {
                send(waiting ?: break)
                waiting = null
                delay(INTERVAL_MS)
            }
        }
    }

    /** The finger let go: this level counts. */
    fun release(level: Double) {
        pause?.cancel()
        waiting = null
        send(level.coerceIn(0.0, 1.0))
    }

    private companion object {
        const val INTERVAL_MS = 80L
    }
}
