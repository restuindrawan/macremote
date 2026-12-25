package dev.restubuilds.macremote.ui

import android.os.Build
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.darkColorScheme
import androidx.compose.runtime.Composable
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.graphics.Color
import dev.restubuilds.macremote.remote.Haptic

/** Calm in a dark room: nearly black, with a light grey accent, like the iPhone app. */
private val colors = darkColorScheme(
    primary = Color(0xFFDBDBDB),
    onPrimary = Color(0xFF0C0C0C),
    primaryContainer = Color(0xFF3A3A3C),
    onPrimaryContainer = Color(0xFFF2F2F2),
    secondary = Color(0xFFC7C7CC),
    onSecondary = Color(0xFF0C0C0C),
    secondaryContainer = Color(0xFF3A3A3C),
    onSecondaryContainer = Color(0xFFF2F2F2),
    tertiary = Color(0xFF7BD88F),
    onTertiary = Color(0xFF0C0C0C),
    background = Color(0xFF0E0E0E),
    onBackground = Color(0xFFF2F2F2),
    surface = Color(0xFF0E0E0E),
    onSurface = Color(0xFFF2F2F2),
    surfaceVariant = Color(0xFF2C2C2E),
    onSurfaceVariant = Color(0xFFAEAEB2),
    surfaceTint = Color(0xFFDBDBDB),
    surfaceContainerLowest = Color(0xFF090909),
    surfaceContainerLow = Color(0xFF161617),
    surfaceContainer = Color(0xFF1A1A1C),
    surfaceContainerHigh = Color(0xFF242426),
    surfaceContainerHighest = Color(0xFF2C2C2E),
    outline = Color(0xFF6C6C70),
    outlineVariant = Color(0xFF3A3A3C),
    error = Color(0xFFFF8A80),
    onError = Color(0xFF0C0C0C),
)

/** Always dark, whatever the phone's setting. */
@Composable
fun MacRemoteTheme(content: @Composable () -> Unit) = MaterialTheme(colorScheme = colors, content = content)

/** Feedback for the fingers that has nothing to do with a command. */
val LocalHaptics = staticCompositionLocalOf<(Haptic) -> Unit> { {} }

/** Needs no permission and follows the phone's own vibration setting. */
fun View.play(haptic: Haptic) {
    performHapticFeedback(
        when (haptic) {
            Haptic.TAP -> HapticFeedbackConstants.KEYBOARD_TAP
            Haptic.PRESS -> HapticFeedbackConstants.VIRTUAL_KEY
            Haptic.TICK -> HapticFeedbackConstants.CLOCK_TICK
            Haptic.SELECTION ->
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) HapticFeedbackConstants.SEGMENT_TICK
                else HapticFeedbackConstants.CLOCK_TICK
            Haptic.SUCCESS -> HapticFeedbackConstants.CONFIRM
            Haptic.WARNING -> HapticFeedbackConstants.LONG_PRESS
            Haptic.ERROR -> HapticFeedbackConstants.REJECT
        },
    )
}
