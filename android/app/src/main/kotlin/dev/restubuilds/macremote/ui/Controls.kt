package dev.restubuilds.macremote.ui

import android.content.res.Configuration
import androidx.annotation.DrawableRes
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Icon
import androidx.compose.material3.LocalContentColor
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.ripple
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.getValue
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

val Margin = 20.dp
private val Spacing = 12.dp

private const val REPEAT_AFTER_MS = 400L
private const val REPEAT_EVERY_MS = 100L
private const val OFF_ALPHA = 0.4f

@Composable
fun isLandscape() = LocalConfiguration.current.orientation == Configuration.ORIENTATION_LANDSCAPE

/**
 * One call for a tap when the finger lifts. A finger that stays gets a call after a moment and
 * then again and again until it lifts. [onDown] says what is under the finger, or null.
 */
suspend fun <T : Any> PointerInputScope.detectHeldPresses(
    onDown: (Offset) -> T?,
    onPressed: (T, Offset) -> Unit,
    onReleased: (wasCancelled: Boolean) -> Unit,
    onPress: (T) -> Unit,
) = coroutineScope {
    val scope = this
    awaitEachGesture {
        val down = awaitFirstDown()
        val target = onDown(down.position) ?: return@awaitEachGesture
        var hasRepeated = false
        var wasCancelled = true
        onPressed(target, down.position)
        val repeating = scope.launch {
            delay(REPEAT_AFTER_MS)
            while (true) {
                hasRepeated = true
                onPress(target)
                delay(REPEAT_EVERY_MS)
            }
        }
        try {
            val up = waitForUpOrCancellation()
            repeating.cancel()
            if (up != null) {
                up.consume()
                wasCancelled = false
                if (!hasRepeated) onPress(target)
            }
        } finally {
            repeating.cancel()
            onReleased(wasCancelled)
        }
    }
}

/** Any button of the four tabs. [label] is what TalkBack says. */
@Composable
fun PressButton(
    label: String,
    onPress: () -> Unit,
    shape: Shape,
    color: Color,
    contentColor: Color,
    enabled: Boolean,
    modifier: Modifier = Modifier,
    repeats: Boolean = false,
    content: @Composable BoxScope.() -> Unit,
) {
    val source = remember { MutableInteractionSource() }
    val press by rememberUpdatedState(onPress)
    val gesture = if (repeats) {
        Modifier
            .indication(source, ripple())
            .pointerInput(enabled) {
                if (!enabled) return@pointerInput
                var shown: PressInteraction.Press? = null
                detectHeldPresses(
                    onDown = { },
                    onPressed = { _, position -> shown = PressInteraction.Press(position).also { source.tryEmit(it) } },
                    onReleased = { wasCancelled ->
                        shown?.let {
                            source.tryEmit(if (wasCancelled) PressInteraction.Cancel(it) else PressInteraction.Release(it))
                        }
                    },
                    onPress = { press() },
                )
            }
    } else {
        Modifier.clickable(source, ripple(), enabled) { press() }
    }
    Box(
        modifier
            .clearAndSetSemantics {
                contentDescription = label
                role = Role.Button
                if (enabled) onClick { press(); true } else disabled()
            }
            .alpha(if (enabled) 1f else OFF_ALPHA)
            .clip(shape)
            .background(color)
            .then(gesture),
        contentAlignment = Alignment.Center,
    ) {
        CompositionLocalProvider(LocalContentColor provides contentColor) { content() }
    }
}

/** A button of the row below the direction pad or the trackpad. */
class SideButton(
    val label: String,
    @param:DrawableRes val icon: Int,
    val isOn: Boolean = false,
    val onPress: () -> Unit,
)

/** The main control fills the space, its buttons are below it, or beside it in landscape. */
@Composable
fun ControlsLayout(enabled: Boolean, buttons: List<SideButton>, main: @Composable (Modifier) -> Unit) {
    @Composable
    fun button(button: SideButton, modifier: Modifier) = PressButton(
        label = button.label,
        onPress = button.onPress,
        shape = RoundedCornerShape(50),
        color = if (button.isOn) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceContainerHighest,
        contentColor = if (button.isOn) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.primary,
        enabled = enabled,
        modifier = modifier.height(56.dp),
    ) {
        Icon(painterResource(button.icon), contentDescription = null, Modifier.size(28.dp))
    }

    if (isLandscape()) {
        Row(
            Modifier.fillMaxSize().padding(horizontal = Margin, vertical = Spacing),
            horizontalArrangement = Arrangement.spacedBy(Margin),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            main(Modifier.weight(1f).fillMaxHeight())
            Column(Modifier.width(112.dp), verticalArrangement = Arrangement.spacedBy(Spacing)) {
                buttons.forEach { button(it, Modifier.fillMaxWidth()) }
            }
        }
    } else {
        Column(
            Modifier.fillMaxSize().padding(start = Margin, end = Margin, top = 8.dp, bottom = Margin),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            main(Modifier.weight(1f).fillMaxWidth())
            Row(horizontalArrangement = Arrangement.spacedBy(Spacing)) {
                buttons.forEach { button(it, Modifier.weight(1f)) }
            }
        }
    }
}

/** A group in a list: a heading over a rounded card. */
@Composable
fun Section(title: String?, modifier: Modifier = Modifier, note: String? = null, content: @Composable ColumnScope.() -> Unit) {
    Column(modifier.fillMaxWidth()) {
        if (title != null) {
            Text(
                title,
                Modifier.padding(start = 16.dp, top = 16.dp, bottom = 8.dp).semantics { heading() },
                style = MaterialTheme.typography.titleMedium,
            )
        }
        Surface(Modifier.fillMaxWidth(), RoundedCornerShape(20.dp), MaterialTheme.colorScheme.surfaceContainer) {
            Column(content = content)
        }
        if (note != null) {
            Text(
                note,
                Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                style = MaterialTheme.typography.bodySmall,
            )
        }
    }
}

/** A line of a [Section] that does something. */
@Composable
fun ActionRow(
    label: String,
    enabled: Boolean,
    onPress: () -> Unit,
    @DrawableRes icon: Int? = null,
    color: Color = MaterialTheme.colorScheme.onSurface,
    spokenDetail: String? = null,
    trailing: (@Composable () -> Unit)? = null,
) {
    Row(
        Modifier
            .fillMaxWidth()
            .clearAndSetSemantics {
                contentDescription = label
                role = Role.Button
                if (spokenDetail != null) stateDescription = spokenDetail
                if (enabled) onClick { onPress(); true } else disabled()
            }
            .clickable(enabled = enabled, onClick = onPress)
            .alpha(if (enabled) 1f else OFF_ALPHA)
            .padding(horizontal = 16.dp, vertical = 14.dp),
        horizontalArrangement = Arrangement.spacedBy(16.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (icon != null) Icon(painterResource(icon), contentDescription = null, tint = color)
        Text(label, Modifier.weight(1f), color = color)
        trailing?.invoke()
    }
}
