package dev.restubuilds.macremote.ui

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.disabled
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.min
import dev.restubuilds.macremote.R
import dev.restubuilds.macremote.remote.Remote
import dev.restubuilds.macremote.screen.NavigateButton
import dev.restubuilds.macremote.screen.RING_INNER_RATIO
import dev.restubuilds.macremote.screen.arrowAt
import dev.restubuilds.macremote.screen.press

@Composable
fun NavigateScreen(remote: Remote, enabled: Boolean) {
    ControlsLayout(
        enabled,
        listOf(
            NavigateButton.BACK to R.drawable.ic_arrow_back,
            NavigateButton.HOME to R.drawable.ic_home,
            NavigateButton.ESCAPE to R.drawable.ic_close,
        ).map { (button, icon) -> SideButton(button.label, icon) { remote.press(button) } },
    ) { modifier ->
        DirectionPad(enabled, { remote.press(it) }, modifier)
    }
}

/** A ring with the four arrows, which repeat while held, around the OK button. */
@Composable
private fun DirectionPad(enabled: Boolean, onPress: (NavigateButton) -> Unit, modifier: Modifier) {
    BoxWithConstraints(modifier, contentAlignment = Alignment.Center) {
        val size = min(min(maxWidth, maxHeight), 340.dp)
        val press by rememberUpdatedState(onPress)
        var pressed by remember { mutableStateOf<NavigateButton?>(null) }
        val highlight = MaterialTheme.colorScheme.surfaceContainerHighest

        Box(
            Modifier
                .size(size)
                .clip(CircleShape)
                .background(MaterialTheme.colorScheme.surfaceContainer)
                .border(0.5.dp, MaterialTheme.colorScheme.outlineVariant, CircleShape)
                .drawBehind { pressed?.let { drawPath(ringPart(it, this.size.minDimension), highlight) } }
                .pointerInput(enabled) {
                    if (!enabled) return@pointerInput
                    val radius = this.size.width / 2.0
                    detectHeldPresses(
                        onDown = { arrowAt(it.x - radius, it.y - radius, radius) },
                        onPressed = { arrow, _ -> pressed = arrow },
                        onReleased = { pressed = null },
                        onPress = { press(it) },
                    )
                },
            contentAlignment = Alignment.Center,
        ) {
            val away = size * ((1 + RING_INNER_RATIO.toFloat()) / 4)
            for ((arrow, icon) in arrows) {
                val x = when (arrow) { NavigateButton.LEFT -> -away; NavigateButton.RIGHT -> away; else -> 0.dp }
                val y = when (arrow) { NavigateButton.UP -> -away; NavigateButton.DOWN -> away; else -> 0.dp }
                // Touches go to the ring. This part is for TalkBack.
                Box(
                    Modifier
                        .offset(x, y)
                        .size(size * 0.26f)
                        .clearAndSetSemantics {
                            contentDescription = arrow.label
                            role = Role.Button
                            if (enabled) onClick { press(arrow); true } else disabled()
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(painterResource(icon), contentDescription = null, Modifier.size(size * 0.13f).alpha(if (enabled) 1f else 0.4f))
                }
            }
            PressButton(
                label = NavigateButton.SELECT.label,
                onPress = { press(NavigateButton.SELECT) },
                shape = CircleShape,
                color = MaterialTheme.colorScheme.primary,
                contentColor = MaterialTheme.colorScheme.onPrimary,
                enabled = enabled,
                modifier = Modifier.size(size * 0.38f),
            ) {
                // Part of the round button, so it doesn't grow with the phone's text size.
                val textSize = with(LocalDensity.current) { (size * 0.09f).toSp() }
                Text("OK", fontSize = textSize, fontWeight = FontWeight.Bold)
            }
        }
    }
}

private val arrows = listOf(
    NavigateButton.UP to R.drawable.ic_keyboard_arrow_up,
    NavigateButton.RIGHT to R.drawable.ic_keyboard_arrow_right,
    NavigateButton.DOWN to R.drawable.ic_keyboard_arrow_down,
    NavigateButton.LEFT to R.drawable.ic_keyboard_arrow_left,
)

private fun ringPart(arrow: NavigateButton, size: Float): Path {
    val centre = when (arrow) {
        NavigateButton.RIGHT -> 0f
        NavigateButton.DOWN -> 90f
        NavigateButton.LEFT -> 180f
        else -> 270f
    }
    val middle = Offset(size / 2, size / 2)
    return Path().apply {
        arcTo(Rect(middle, size / 2), centre - 44, 88f, forceMoveTo = true)
        arcTo(Rect(middle, size / 2 * RING_INNER_RATIO.toFloat()), centre + 44, -88f, forceMoveTo = false)
        close()
    }
}
