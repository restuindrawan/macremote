package dev.restubuilds.macremote.input

import dev.restubuilds.macremote.protocol.Command
import dev.restubuilds.macremote.protocol.Key
import dev.restubuilds.macremote.protocol.ProtocolLimits
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import java.text.BreakIterator

/**
 * Sends what the phone's keyboard does to a hidden text field straight to the computer. Android
 * keyboards may replace whole words, so a change is sent as Backspaces and the new characters.
 *
 * [send] returns false when there's no connection. Then the rest of that change is dropped.
 */
class LiveTyping(private val send: (Command) -> Boolean) {
    private val typed = MutableStateFlow("")

    /** What was typed lately, only for showing it. */
    val echo: StateFlow<String> get() = typed

    /** The text field went from [before] to [after]. */
    fun changed(before: String, after: String) {
        if (before == after) return
        val old = characters(before)
        val new = characters(after)
        var same = 0
        while (same < old.size && same < new.size && old[same] == new[same]) same++
        repeat(old.size - same) { if (!backspace()) return }
        insert(new.subList(same, new.size))
    }

    fun enter() {
        press(Key.RETURN, "⏎")
    }

    /** Also for an empty text field: the computer may still have something to delete. */
    fun backspace(): Boolean {
        if (!send(Command.PressKey(Key.DELETE))) return false
        typed.value = characters(typed.value).dropLast(1).joinToString("")
        return true
    }

    fun clear() {
        typed.value = ""
    }

    private fun insert(characters: List<String>) {
        val run = StringBuilder()
        fun flush(): Boolean {
            if (run.isEmpty()) return true
            val text = run.toString()
            run.clear()
            return send(Command.Text(text)).also { if (it) show(text) }
        }
        for (character in characters) {
            val key = when (character) {
                "\n", "\r\n", "\r" -> Key.RETURN to "⏎"
                "\t" -> Key.TAB to "⇥"
                else -> null
            }
            if (key != null) {
                if (!flush() || !press(key.first, key.second)) return
                continue
            }
            // One character longer than a message can be isn't a real one.
            if (character.length > ProtocolLimits.MAX_TEXT_LENGTH) continue
            if (run.length + character.length > ProtocolLimits.MAX_TEXT_LENGTH && !flush()) return
            run.append(character)
        }
        flush()
    }

    private fun press(key: Key, sign: String): Boolean =
        send(Command.PressKey(key)).also { if (it) show(sign) }

    private fun show(text: String) {
        typed.value = characters(typed.value + text).takeLast(ECHO_LENGTH).joinToString("")
    }

    companion object {
        private const val ECHO_LENGTH = 80

        /** The text split into what a person sees as one character, and one Backspace deletes. */
        fun characters(text: String): List<String> {
            val iterator = BreakIterator.getCharacterInstance()
            iterator.setText(text)
            val result = ArrayList<String>()
            var start = iterator.first()
            var end = iterator.next()
            while (end != BreakIterator.DONE) {
                result += text.substring(start, end)
                start = end
                end = iterator.next()
            }
            return result
        }
    }
}
