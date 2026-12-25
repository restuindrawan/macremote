package dev.restubuilds.macremote.ui

import android.content.Context
import android.graphics.Rect
import android.text.Editable
import android.text.InputType
import android.text.Selection
import android.text.SpannableStringBuilder
import android.view.KeyCharacterMap
import android.view.KeyEvent
import android.view.View
import android.view.inputmethod.BaseInputConnection
import android.view.inputmethod.EditorInfo
import android.view.inputmethod.InputConnection
import android.view.inputmethod.InputMethodManager
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.size
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import dev.restubuilds.macremote.input.LiveTyping
import kotlinx.coroutines.flow.dropWhile
import kotlinx.coroutines.flow.first

/**
 * Shows the phone's keyboard while [isActive] and passes everything typed on to [typing].
 * There is nothing to see here: the text appears on the computer.
 */
@Composable
fun LiveTypingField(isActive: Boolean, onActiveChange: (Boolean) -> Unit, typing: LiveTyping) {
    val activeChange by rememberUpdatedState(onActiveChange)
    AndroidView(
        factory = { LiveTypingView(it) },
        modifier = Modifier.size(1.dp).alpha(0f),
        update = { view ->
            view.typing = typing
            view.onClosed = { activeChange(false) }
            view.setActive(isActive)
        },
        onRelease = { it.setActive(false) },
    )
    DisposableEffect(typing) { onDispose { typing.clear() } }

    // Closing the keyboard with the phone's own button ends typing too.
    val keyboard = WindowInsets.ime
    val density = LocalDensity.current
    LaunchedEffect(isActive, density) {
        if (!isActive) return@LaunchedEffect
        snapshotFlow { keyboard.getBottom(density) > 0 }.dropWhile { !it }.first { !it }
        activeChange(false)
    }
}

/**
 * Holds the text that keyboards expect to edit. Each change goes to [typing] as before and after,
 * so words a keyboard still composes, or replaces later, arrive correctly. Backspace with nothing
 * before the cursor is passed on as such.
 */
private class LiveTypingView(context: Context) : View(context) {
    var typing: LiveTyping? = null
    var onClosed: () -> Unit = {}

    private val manager = context.getSystemService(InputMethodManager::class.java)
    private val text: Editable = SpannableStringBuilder()
    private var isActive = false

    /** What [typing] knows. */
    private var passedOn = ""
    private var openEdits = 0

    init {
        isFocusable = true
        isFocusableInTouchMode = true
        importantForAccessibility = IMPORTANT_FOR_ACCESSIBILITY_NO
        importantForAutofill = IMPORTANT_FOR_AUTOFILL_NO
        defaultFocusHighlightEnabled = false
        Selection.setSelection(text, 0)
    }

    fun setActive(active: Boolean) {
        if (active == isActive) return
        isActive = active
        if (active) {
            forgetText()
            post {
                if (isActive && requestFocus()) manager.showSoftInput(this, 0)
            }
        } else if (isFocused) {
            // Without focus another field has the keyboard now, and keeps it.
            manager.hideSoftInputFromWindow(windowToken, 0)
            clearFocus()
        }
    }

    override fun onFocusChanged(gainFocus: Boolean, direction: Int, previouslyFocusedRect: Rect?) {
        super.onFocusChanged(gainFocus, direction, previouslyFocusedRect)
        if (!gainFocus && isActive) {
            isActive = false
            onClosed()
        }
    }

    override fun onDetachedFromWindow() {
        // Leaving the tab closes the keyboard. The focus is gone by now, so setActive wouldn't.
        manager.hideSoftInputFromWindow(windowToken, 0)
        super.onDetachedFromWindow()
    }

    override fun onCheckIsTextEditor() = true

    override fun onCreateInputConnection(outAttrs: EditorInfo): InputConnection {
        openEdits = 0
        outAttrs.inputType = InputType.TYPE_CLASS_TEXT or InputType.TYPE_TEXT_FLAG_NO_SUGGESTIONS or
            InputType.TYPE_TEXT_FLAG_MULTI_LINE
        outAttrs.imeOptions = EditorInfo.IME_ACTION_NONE or EditorInfo.IME_FLAG_NO_ENTER_ACTION or
            EditorInfo.IME_FLAG_NO_FULLSCREEN or EditorInfo.IME_FLAG_NO_EXTRACT_UI or
            // The keyboard shouldn't remember what is typed on the computer.
            EditorInfo.IME_FLAG_NO_PERSONALIZED_LEARNING
        outAttrs.initialSelStart = Selection.getSelectionStart(text)
        outAttrs.initialSelEnd = Selection.getSelectionEnd(text)
        outAttrs.setInitialSurroundingText(text)
        return Connection()
    }

    override fun onKeyDown(keyCode: Int, event: KeyEvent) = typeKey(event) || super.onKeyDown(keyCode, event)

    /** Keys from a real keyboard, and from on-screen ones that send keys instead of text. */
    private fun typeKey(event: KeyEvent): Boolean {
        when (event.keyCode) {
            KeyEvent.KEYCODE_DEL -> backspace()
            KeyEvent.KEYCODE_ENTER, KeyEvent.KEYCODE_NUMPAD_ENTER -> insert("\n")
            KeyEvent.KEYCODE_TAB -> insert("\t")
            else -> {
                val character = event.unicodeChar
                val isAccent = character and KeyCharacterMap.COMBINING_ACCENT != 0
                if (character == 0 || isAccent || event.isCtrlPressed || event.isMetaPressed) return false
                insert(String(Character.toChars(character)))
            }
        }
        return true
    }

    private fun insert(added: String) {
        BaseInputConnection.removeComposingSpans(text)
        val start = selectionStart
        text.replace(start, selectionEnd, added)
        Selection.setSelection(text, start + added.length)
        changed()
    }

    private fun backspace() {
        BaseInputConnection.removeComposingSpans(text)
        val start = selectionStart
        val end = selectionEnd
        when {
            start < end -> text.delete(start, end)
            start > 0 -> text.delete(start - LiveTyping.characters(text.substring(0, start)).last().length, start)
            else -> {
                typing?.backspace()
                return
            }
        }
        changed()
    }

    private val selectionStart get() = minOf(Selection.getSelectionStart(text), Selection.getSelectionEnd(text)).coerceAtLeast(0)
    private val selectionEnd get() = maxOf(Selection.getSelectionStart(text), Selection.getSelectionEnd(text)).coerceAtLeast(0)

    private fun changed() {
        if (openEdits > 0) return
        val now = text.toString()
        val before = passedOn
        if (now != before) {
            passedOn = now
            typing?.changed(before, now)
        }
        val composingStart = BaseInputConnection.getComposingSpanStart(text)
        if (now.length > LONG_TEXT && composingStart < 0) {
            // Backspace works without it too.
            forgetText()
            manager.restartInput(this)
        } else {
            manager.updateSelection(
                this, selectionStart, selectionEnd, composingStart, BaseInputConnection.getComposingSpanEnd(text),
            )
        }
    }

    private fun forgetText() {
        text.clear()
        BaseInputConnection.removeComposingSpans(text)
        Selection.setSelection(text, 0)
        passedOn = ""
    }

    private inner class Connection : BaseInputConnection(this, true) {
        override fun getEditable() = text

        // Every edit of BaseInputConnection is wrapped in these two.
        override fun beginBatchEdit(): Boolean {
            openEdits++
            return true
        }

        override fun endBatchEdit(): Boolean {
            if (openEdits == 0) return false
            openEdits--
            changed()
            return openEdits > 0
        }

        override fun deleteSurroundingText(beforeLength: Int, afterLength: Int): Boolean {
            if (beforeLength > 0 && selectionStart == 0 && selectionEnd == 0) typing?.backspace()
            return super.deleteSurroundingText(beforeLength, afterLength)
        }

        override fun deleteSurroundingTextInCodePoints(beforeLength: Int, afterLength: Int): Boolean {
            val start = selectionStart
            val end = selectionEnd
            val before = minOf(beforeLength, Character.codePointCount(text, 0, start))
            val after = minOf(afterLength, Character.codePointCount(text, end, text.length))
            return deleteSurroundingText(
                if (start == 0) beforeLength else start - Character.offsetByCodePoints(text, start, -before),
                Character.offsetByCodePoints(text, end, after) - end,
            )
        }

        override fun performEditorAction(actionCode: Int): Boolean {
            insert("\n")
            return true
        }

        override fun sendKeyEvent(event: KeyEvent): Boolean =
            if (event.action == KeyEvent.ACTION_DOWN && typeKey(event)) true else super.sendKeyEvent(event)
    }

    private companion object {
        const val LONG_TEXT = 1000
    }
}
