package dev.restubuilds.macremote.ui

import android.content.Context
import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.focus.onFocusChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import dev.restubuilds.macremote.R
import dev.restubuilds.macremote.input.LiveTyping
import dev.restubuilds.macremote.protocol.ComputerStatus
import dev.restubuilds.macremote.remote.Haptic
import dev.restubuilds.macremote.remote.Remote
import dev.restubuilds.macremote.remote.RemoteState
import dev.restubuilds.macremote.screen.HIDE_KEYBOARD_LABEL
import dev.restubuilds.macremote.screen.KeyButton
import dev.restubuilds.macremote.screen.QuitQuestion
import dev.restubuilds.macremote.screen.Shortcut
import dev.restubuilds.macremote.screen.TYPE_LABEL
import dev.restubuilds.macremote.screen.press
import dev.restubuilds.macremote.screen.sendText
import dev.restubuilds.macremote.screen.sendableText

/** [draft] is kept outside, so that it's still there after a look at another tab. */
@Composable
fun KeyboardScreen(remote: Remote, state: RemoteState, draft: String, onDraftChange: (String) -> Unit) {
    val enabled = state.controlsEnabled
    val haptics = LocalHaptics.current
    var isTyping by remember { mutableStateOf(false) }
    val typing = remember(remote) { LiveTyping { remote.perform(it, Haptic.TICK) } }
    LaunchedEffect(enabled) { if (!enabled) isTyping = false }

    LiveTypingField(isTyping, { isTyping = it }, typing)
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(start = 16.dp, end = 16.dp, bottom = 24.dp),
    ) {
        Section("Live Typing") {
            ActionRow(
                if (isTyping) HIDE_KEYBOARD_LABEL else TYPE_LABEL,
                enabled,
                onPress = {
                    isTyping = !isTyping
                    haptics(Haptic.TAP)
                },
                icon = if (isTyping) R.drawable.ic_keyboard_hide else R.drawable.ic_keyboard,
            )
            val echo by typing.echo.collectAsState()
            if (isTyping || echo.isNotEmpty()) {
                Text(
                    echo.ifEmpty { "Start typing…" },
                    Modifier.padding(start = 16.dp, end = 16.dp, bottom = 16.dp).semantics {
                        contentDescription = if (echo.isEmpty()) "Nothing typed yet" else "Recently typed: $echo"
                    },
                    color = if (echo.isEmpty()) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.onSurface,
                    fontFamily = FontFamily.Monospace,
                )
            }
        }
        SendTextSection(remote, enabled, draft, onDraftChange, onFocus = { isTyping = false })
        KeysSection(remote, enabled)
        ShortcutsSection(remote, enabled, state.status)
    }
}

@Composable
private fun SendTextSection(
    remote: Remote,
    enabled: Boolean,
    draft: String,
    onDraftChange: (String) -> Unit,
    onFocus: () -> Unit,
) {
    val settings = LocalContext.current.let { context ->
        remember(context) { context.getSharedPreferences("settings", Context.MODE_PRIVATE) }
    }
    var pressEnter by remember { mutableStateOf(settings.getBoolean(PRESS_ENTER, true)) }
    fun submit() {
        if (remote.sendText(draft, pressEnter)) onDraftChange("")
    }

    Section("Send Text") {
        OutlinedTextField(
            value = draft,
            // Stops at the longest text one message can carry, so nothing gets lost unseen.
            onValueChange = { onDraftChange(sendableText(it)) },
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 16.dp, end = 16.dp, top = 16.dp)
                .onFocusChanged { if (it.isFocused) onFocus() },
            enabled = enabled,
            placeholder = { Text("Text to send") },
            trailingIcon = if (draft.isEmpty()) null else {
                {
                    IconButton(onClick = ::submit, enabled = enabled) {
                        Icon(painterResource(R.drawable.ic_send), contentDescription = "Send")
                    }
                }
            },
            singleLine = true,
            shape = RoundedCornerShape(16.dp),
            keyboardOptions = KeyboardOptions(
                capitalization = KeyboardCapitalization.None,
                autoCorrectEnabled = false,
                imeAction = ImeAction.Send,
            ),
            keyboardActions = KeyboardActions(onSend = { submit() }),
        )
        Row(
            Modifier
                .fillMaxWidth()
                .toggleable(pressEnter, enabled, Role.Switch) {
                    pressEnter = it
                    settings.edit().putBoolean(PRESS_ENTER, it).apply()
                }
                .alpha(if (enabled) 1f else 0.4f)
                .padding(16.dp),
            horizontalArrangement = Arrangement.spacedBy(16.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text("Press Enter After Sending", Modifier.weight(1f))
            Switch(pressEnter, onCheckedChange = null, enabled = enabled)
        }
    }
}

private const val PRESS_ENTER = "pressEnterAfterSending"

@Composable
private fun KeysSection(remote: Remote, enabled: Boolean) {
    val columns = if (isLandscape()) 6 else 4
    Section("Keys") {
        Column(Modifier.padding(12.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
            for (row in KeyButton.entries.chunked(columns)) {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    for (key in row) KeyCap(remote, enabled, key, Modifier.weight(1f))
                }
            }
        }
    }
}

@Composable
private fun KeyCap(remote: Remote, enabled: Boolean, key: KeyButton, modifier: Modifier) = PressButton(
    label = key.label,
    onPress = { remote.press(key) },
    shape = RoundedCornerShape(12.dp),
    color = MaterialTheme.colorScheme.secondaryContainer,
    contentColor = MaterialTheme.colorScheme.onSecondaryContainer,
    enabled = enabled,
    modifier = modifier.heightIn(min = 56.dp),
    repeats = key.repeats,
) {
    Column(
        Modifier.padding(horizontal = 2.dp, vertical = 6.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        Icon(painterResource(key.icon), contentDescription = null)
        Text(key.label, maxLines = 1, overflow = TextOverflow.Ellipsis, style = MaterialTheme.typography.labelSmall)
    }
}

@Composable
private fun ShortcutsSection(remote: Remote, enabled: Boolean, status: ComputerStatus?) {
    val haptics = LocalHaptics.current
    var question by remember { mutableStateOf<Shortcut?>(null) }

    Section("Shortcuts") {
        for (shortcut in Shortcut.entries) {
            val hint = shortcut.hint(status)
            ActionRow(
                shortcut.label,
                enabled,
                onPress = {
                    if (shortcut.needsConfirmation) {
                        haptics(Haptic.WARNING)
                        question = shortcut
                    } else {
                        remote.press(shortcut)
                    }
                },
                icon = shortcut.icon,
                spokenDetail = hint.spoken,
            ) {
                Text(
                    hint.shown,
                    Modifier
                        .background(MaterialTheme.colorScheme.secondaryContainer, RoundedCornerShape(6.dp))
                        .padding(horizontal = 8.dp, vertical = 3.dp),
                    style = MaterialTheme.typography.labelLarge,
                )
            }
        }
    }

    question?.let { shortcut ->
        AlertDialog(
            onDismissRequest = { question = null },
            confirmButton = {
                TextButton(onClick = {
                    question = null
                    remote.press(shortcut)
                }) { Text(shortcut.label, color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { question = null }) { Text("Cancel") } },
            title = { Text(QuitQuestion.TITLE) },
            text = { Text(QuitQuestion.TEXT) },
        )
    }
}

private val KeyButton.icon: Int
    @DrawableRes get() = when (this) {
        KeyButton.ESCAPE -> R.drawable.ic_close
        KeyButton.TAB -> R.drawable.ic_keyboard_tab
        KeyButton.SPACE -> R.drawable.ic_space_bar
        KeyButton.ENTER -> R.drawable.ic_keyboard_return
        KeyButton.BACKSPACE -> R.drawable.ic_backspace
        KeyButton.FORWARD_DELETE -> R.drawable.ic_delete
        KeyButton.PAGE_UP -> R.drawable.ic_vertical_align_top
        KeyButton.PAGE_DOWN -> R.drawable.ic_vertical_align_bottom
        KeyButton.LEFT -> R.drawable.ic_arrow_back
        KeyButton.UP -> R.drawable.ic_arrow_upward
        KeyButton.DOWN -> R.drawable.ic_arrow_downward
        KeyButton.RIGHT -> R.drawable.ic_arrow_forward
    }

private val Shortcut.icon: Int
    @DrawableRes get() = when (this) {
        Shortcut.SEARCH -> R.drawable.ic_search
        Shortcut.SWITCH_APP -> R.drawable.ic_swap_horiz
        Shortcut.FULL_SCREEN -> R.drawable.ic_fullscreen
        Shortcut.VIDEO_FULL_SCREEN -> R.drawable.ic_smart_display
        Shortcut.FIND -> R.drawable.ic_find_in_page
        Shortcut.ADDRESS_BAR -> R.drawable.ic_link
        Shortcut.NEW_TAB -> R.drawable.ic_add
        Shortcut.CLOSE_TAB -> R.drawable.ic_tab_close
        Shortcut.RELOAD -> R.drawable.ic_refresh
        Shortcut.QUIT_APP -> R.drawable.ic_logout
    }
