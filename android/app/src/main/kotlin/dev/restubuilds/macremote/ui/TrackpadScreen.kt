package dev.restubuilds.macremote.ui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.systemGestureExclusion
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.changedToDownIgnoreConsumed
import androidx.compose.ui.input.pointer.changedToUpIgnoreConsumed
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.unit.dp
import dev.restubuilds.macremote.R
import dev.restubuilds.macremote.input.LiveTyping
import dev.restubuilds.macremote.input.TrackpadGestures
import dev.restubuilds.macremote.remote.Haptic
import dev.restubuilds.macremote.remote.Remote
import dev.restubuilds.macremote.screen.HIDE_KEYBOARD_LABEL
import dev.restubuilds.macremote.screen.TYPE_LABEL
import dev.restubuilds.macremote.screen.TrackpadButton
import dev.restubuilds.macremote.screen.press

@Composable
fun TrackpadScreen(remote: Remote, enabled: Boolean) {
    val haptics = LocalHaptics.current
    var isTyping by remember { mutableStateOf(false) }
    val typing = remember(remote) { LiveTyping { remote.perform(it, Haptic.TICK) } }
    LaunchedEffect(enabled) { if (!enabled) isTyping = false }

    LiveTypingField(isTyping, { isTyping = it }, typing)
    ControlsLayout(
        enabled,
        listOf(
            SideButton(TrackpadButton.CLICK.label, R.drawable.ic_ads_click) { remote.press(TrackpadButton.CLICK) },
            SideButton(
                if (isTyping) HIDE_KEYBOARD_LABEL else TYPE_LABEL,
                if (isTyping) R.drawable.ic_keyboard_hide else R.drawable.ic_keyboard,
                isOn = isTyping,
            ) {
                isTyping = !isTyping
                haptics(Haptic.TAP)
            },
            SideButton(TrackpadButton.RIGHT_CLICK.label, R.drawable.ic_right_click) { remote.press(TrackpadButton.RIGHT_CLICK) },
        ),
    ) { modifier -> TouchSurface(remote, enabled, modifier) }
}

@Composable
private fun TouchSurface(remote: Remote, enabled: Boolean, modifier: Modifier) {
    val scope = rememberCoroutineScope()
    val isPortrait by rememberUpdatedState(!isLandscape())
    var isDragging by remember { mutableStateOf(false) }
    var wasTouched by rememberSaveable { mutableStateOf(false) }
    val gestures = remember(remote) {
        TrackpadGestures(
            send = { remote.send(it) },
            perform = { command, haptic -> remote.perform(command, haptic) },
            onDragging = { isDragging = it },
            scope = scope,
            portrait = { isPortrait },
        )
    }
    // Leaving the tab lets go of the button.
    DisposableEffect(gestures) { onDispose { gestures.reset() } }

    val shape = RoundedCornerShape(28.dp)
    Box(
        modifier
            .clearAndSetSemantics {
                contentDescription = "Trackpad. Move one finger to move the pointer. Tap to click."
                if (enabled) onClick { remote.press(TrackpadButton.CLICK); true } else disabled()
            }
            .alpha(if (enabled) 1f else 0.4f)
            .clip(shape)
            .background(MaterialTheme.colorScheme.surfaceContainer)
            .border(0.5.dp, MaterialTheme.colorScheme.outlineVariant, shape)
            // A swipe from the edge moves the pointer and doesn't leave the app.
            .systemGestureExclusion()
            .pointerInput(gestures, enabled) { if (enabled) passTouches(gestures) { wasTouched = true } },
        contentAlignment = Alignment.Center,
    ) {
        AnimatedVisibility(!wasTouched, enter = fadeIn(), exit = fadeOut()) { Hints() }
        AnimatedVisibility(
            isDragging,
            Modifier.align(Alignment.TopCenter).padding(top = 16.dp),
            enter = fadeIn(),
            exit = fadeOut(),
        ) {
            Surface(shape = RoundedCornerShape(50), color = MaterialTheme.colorScheme.surfaceContainerHighest) {
                Row(
                    Modifier.padding(horizontal = 14.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Icon(painterResource(R.drawable.ic_drag_pan), contentDescription = null)
                    Text("Dragging")
                }
            }
        }
    }
}

private suspend fun PointerInputScope.passTouches(gestures: TrackpadGestures, onTouch: () -> Unit) {
    val pixels = density
    awaitPointerEventScope {
        try {
            while (true) {
                for (change in awaitPointerEvent().changes) {
                    val id = change.id.value
                    val x = change.position.x / pixels
                    val y = change.position.y / pixels
                    when {
                        change.changedToDownIgnoreConsumed() -> {
                            onTouch()
                            gestures.down(id, x, y, change.uptimeMillis)
                        }
                        // Compose reports touches the system took away as lifted and already used.
                        change.changedToUpIgnoreConsumed() ->
                            if (change.isConsumed) gestures.cancel() else gestures.up(id, x, y, change.uptimeMillis)
                        else -> gestures.move(id, x, y, change.uptimeMillis)
                    }
                    change.consume()
                }
            }
        } finally {
            gestures.cancel()
        }
    }
}

@Composable
private fun Hints() {
    Column(Modifier.padding(24.dp), verticalArrangement = Arrangement.spacedBy(14.dp)) {
        for ((icon, text) in listOf(
            R.drawable.ic_touch_app to "Move one finger to move the pointer",
            R.drawable.ic_ads_click to "Tap to click, tap with two fingers to right-click",
            R.drawable.ic_mouse to "Drag two fingers to scroll",
            R.drawable.ic_drag_pan to "Touch and hold, then move to drag",
        )) {
            Row(horizontalArrangement = Arrangement.spacedBy(12.dp), verticalAlignment = Alignment.CenterVertically) {
                Icon(painterResource(icon), contentDescription = null, tint = MaterialTheme.colorScheme.onSurfaceVariant)
                Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)
            }
        }
    }
}
