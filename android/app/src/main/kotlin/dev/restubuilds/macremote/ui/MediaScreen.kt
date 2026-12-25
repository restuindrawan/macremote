package dev.restubuilds.macremote.ui

import androidx.annotation.DrawableRes
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.toggleable
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Slider
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import dev.restubuilds.macremote.R
import dev.restubuilds.macremote.input.VolumeSender
import dev.restubuilds.macremote.protocol.Command
import dev.restubuilds.macremote.remote.Haptic
import dev.restubuilds.macremote.remote.Remote
import dev.restubuilds.macremote.remote.RemoteState
import dev.restubuilds.macremote.screen.MediaButton
import dev.restubuilds.macremote.screen.canChangeVolume
import dev.restubuilds.macremote.screen.press
import dev.restubuilds.macremote.screen.volumeNote
import kotlinx.coroutines.delay
import kotlin.math.roundToInt

@Composable
fun MediaScreen(remote: Remote, state: RemoteState) {
    Column(Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(horizontal = 16.dp, vertical = 8.dp)) {
        Row(
            Modifier.fillMaxWidth().padding(vertical = 24.dp),
            horizontalArrangement = Arrangement.spacedBy(24.dp, Alignment.CenterHorizontally),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            RoundButton(remote, state.controlsEnabled, MediaButton.PREVIOUS, R.drawable.ic_skip_previous, 64.dp)
            RoundButton(remote, state.controlsEnabled, MediaButton.PLAY_PAUSE, R.drawable.ic_play_pause, 92.dp, isMain = true)
            RoundButton(remote, state.controlsEnabled, MediaButton.NEXT, R.drawable.ic_skip_next, 64.dp)
        }
        VolumeSection(remote, state)
    }
}

@Composable
private fun RoundButton(
    remote: Remote,
    enabled: Boolean,
    button: MediaButton,
    @DrawableRes icon: Int,
    size: Dp,
    isMain: Boolean = false,
) = PressButton(
    label = button.label,
    onPress = { remote.press(button) },
    shape = CircleShape,
    color = if (isMain) MaterialTheme.colorScheme.primary else MaterialTheme.colorScheme.surfaceContainerHighest,
    contentColor = if (isMain) MaterialTheme.colorScheme.onPrimary else MaterialTheme.colorScheme.primary,
    enabled = enabled,
    modifier = Modifier.size(size),
) { Icon(painterResource(icon), contentDescription = null, Modifier.size(size * 0.45f)) }

@Composable
private fun VolumeSection(remote: Remote, state: RemoteState) {
    val haptics = LocalHaptics.current
    val scope = rememberCoroutineScope()
    val status = state.status
    val enabled = state.canChangeVolume
    val isMuted = status?.isMuted == true
    val known by rememberUpdatedState(status?.volume?.toFloat())
    var level by remember { mutableFloatStateOf(known ?: 0.5f) }
    var isSliding by remember { mutableStateOf(false) }
    val sender = remember(remote) { VolumeSender(scope) { remote.send(Command.SetVolume(it)) } }

    LaunchedEffect(known) { if (!isSliding) level = known ?: level }
    LaunchedEffect(isSliding) {
        // The computer's own level counts again, once it had time to follow.
        if (!isSliding) {
            delay(1000)
            level = known ?: level
        }
    }
    LaunchedEffect(enabled) { if (!enabled) isSliding = false }

    Section("Volume", note = status?.volumeNote) {
        Row(Modifier.padding(horizontal = 8.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
            StepButton(remote, enabled, MediaButton.VOLUME_DOWN, if (isMuted) R.drawable.ic_volume_off else R.drawable.ic_volume_down)
            Slider(
                value = level,
                onValueChange = {
                    isSliding = true
                    level = it
                    sender.slide(it.toDouble())
                },
                modifier = Modifier.weight(1f).padding(horizontal = 4.dp).semantics {
                    contentDescription = "Volume"
                    stateDescription = "${(level * 100).roundToInt()}%"
                },
                enabled = enabled,
                onValueChangeFinished = {
                    isSliding = false
                    sender.release(level.toDouble())
                    haptics(Haptic.SELECTION)
                },
            )
            StepButton(remote, enabled, MediaButton.VOLUME_UP, R.drawable.ic_volume_up)
        }
        Row(
            Modifier
                .fillMaxWidth()
                .toggleable(isMuted, enabled, Role.Switch) { remote.press(MediaButton.MUTE) }
                .alpha(if (enabled) 1f else 0.4f)
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(MediaButton.MUTE.label, Modifier.weight(1f))
            Switch(isMuted, onCheckedChange = null, enabled = enabled)
        }
        status?.outputDevice?.let { device ->
            Row(
                Modifier.fillMaxWidth().semantics(mergeDescendants = true) {}.padding(16.dp),
                horizontalArrangement = Arrangement.spacedBy(16.dp),
            ) {
                Text("Output", Modifier.weight(1f))
                Text(device, color = MaterialTheme.colorScheme.onSurfaceVariant, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
        }
    }
}

@Composable
private fun StepButton(remote: Remote, enabled: Boolean, button: MediaButton, @DrawableRes icon: Int) = PressButton(
    label = button.label,
    onPress = { remote.press(button) },
    shape = CircleShape,
    color = Color.Transparent,
    contentColor = MaterialTheme.colorScheme.onSurfaceVariant,
    enabled = enabled,
    modifier = Modifier.size(48.dp),
    repeats = button.repeats,
) { Icon(painterResource(icon), contentDescription = null) }
