package dev.restubuilds.macremote.ui

import androidx.activity.compose.BackHandler
import androidx.annotation.DrawableRes
import androidx.compose.animation.Crossfade
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.waitForUpOrCancellation
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.WindowInsetsSides
import androidx.compose.foundation.layout.consumeWindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.only
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Button
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationRail
import androidx.compose.material3.NavigationRailDefaults
import androidx.compose.material3.NavigationRailItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalView
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import dev.restubuilds.macremote.R
import dev.restubuilds.macremote.remote.Haptic
import dev.restubuilds.macremote.remote.Remote
import dev.restubuilds.macremote.remote.RemoteState
import dev.restubuilds.macremote.remote.title
import dev.restubuilds.macremote.screen.PairingProgress
import dev.restubuilds.macremote.screen.Replacement
import dev.restubuilds.macremote.screen.SPOKEN_TITLE_HINT
import dev.restubuilds.macremote.screen.manageLabel
import dev.restubuilds.macremote.screen.replacement
import dev.restubuilds.macremote.screen.spokenTitle
import dev.restubuilds.macremote.screen.subtitle
import dev.restubuilds.macremote.screen.title
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map

private enum class Tab(val label: String, @param:DrawableRes val icon: Int) {
    NAVIGATE("Navigate", R.drawable.ic_gamepad),
    TRACKPAD("Trackpad", R.drawable.ic_touch_app),
    MEDIA("Media", R.drawable.ic_play_circle),
    KEYBOARD("Keyboard", R.drawable.ic_keyboard),
}

/** Everything the app shows. */
@Composable
fun MacRemoteApp(remote: Remote) {
    val view = LocalView.current
    val state by remote.state.collectAsStateWithLifecycle()
    var tab by rememberSaveable { mutableStateOf(Tab.NAVIGATE) }
    var draft by remember { mutableStateOf("") }
    // The first start goes straight to the list of computers.
    var showsComputers by rememberSaveable { mutableStateOf(state.computers.isEmpty() && !state.isConnected) }
    var pairing by remember { mutableStateOf(PairingProgress()) }

    LaunchedEffect(remote, view) { remote.haptics.collect { view.play(it) } }
    LaunchedEffect(remote) {
        remote.state.map { it.phase }.distinctUntilChanged().collect { pairing = pairing.next(it) }
    }
    LaunchedEffect(state.isPairing) { if (state.isPairing) showsComputers = true }
    LaunchedEffect(pairing.isDone) {
        if (!pairing.isDone) return@LaunchedEffect
        delay(PAIRED_MS)
        showsComputers = false
        delay(CLOSING_MS)
        pairing = pairing.cancelled()
    }

    fun cancelPairing() {
        pairing = pairing.cancelled()
        remote.cancelPairing()
    }

    MacRemoteTheme {
        CompositionLocalProvider(LocalHaptics provides { view.play(it) }) {
            Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                Crossfade(showsComputers) { computers ->
                    if (computers) {
                        ComputersScreen(remote, state, pairing, ::cancelPairing) { showsComputers = false }
                    } else {
                        Tabs(remote, state, tab, { tab = it }, draft, { draft = it }) { showsComputers = true }
                    }
                }
                BackHandler(showsComputers) {
                    if (pairing.isShown && !pairing.isDone) cancelPairing() else showsComputers = false
                }
            }
            state.commandError?.let { error ->
                AlertDialog(
                    onDismissRequest = remote::dismissCommandError,
                    confirmButton = { TextButton(remote::dismissCommandError) { Text("OK") } },
                    title = { Text(error.title) },
                    text = { Text(error.message) },
                )
            }
        }
    }
}

private const val PAIRED_MS = 1100L
private const val CLOSING_MS = 400L

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun Tabs(
    remote: Remote,
    state: RemoteState,
    tab: Tab,
    onTab: (Tab) -> Unit,
    draft: String,
    onDraftChange: (String) -> Unit,
    onShowComputers: () -> Unit,
) {
    val isLandscape = isLandscape()
    Row {
        // Beside the controls in landscape, where the height is short.
        if (isLandscape) {
            NavigationRail {
                Column(Modifier.verticalScroll(rememberScrollState()), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    for (item in Tab.entries) {
                        NavigationRailItem(
                            selected = item == tab,
                            onClick = { onTab(item) },
                            icon = { Icon(painterResource(item.icon), contentDescription = null) },
                            label = { Text(item.label) },
                        )
                    }
                }
            }
        }
        Scaffold(
            // The rail already keeps clear of a camera cutout on its side.
            if (isLandscape) Modifier.weight(1f).consumeWindowInsets(NavigationRailDefaults.windowInsets.only(WindowInsetsSides.Start))
            else Modifier.weight(1f),
            topBar = { CenterAlignedTopAppBar(title = { ComputerTitle(remote, state, onShowComputers) }) },
            bottomBar = {
                if (!isLandscape) {
                    NavigationBar {
                        for (item in Tab.entries) {
                            NavigationBarItem(
                                selected = item == tab,
                                onClick = { onTab(item) },
                                icon = { Icon(painterResource(item.icon), contentDescription = null) },
                                label = { Text(item.label) },
                            )
                        }
                    }
                }
            },
        ) { padding ->
            val replacement = state.replacement
            Box(
                Modifier
                    .padding(padding)
                    .consumeWindowInsets(padding)
                    .imePadding()
                    .fillMaxSize()
                    .errorTaps(replacement == null && !state.controlsEnabled),
            ) {
                if (replacement != null) {
                    ReplacementView(replacement) { button ->
                        when (button) {
                            Replacement.Button.TRY_AGAIN -> remote.retryNow()
                            Replacement.Button.PAIR_AGAIN -> remote.pairAgain()
                            Replacement.Button.PAIR, Replacement.Button.SHOW_CODE, Replacement.Button.CHOOSE_ANOTHER -> onShowComputers()
                        }
                    }
                } else {
                    when (tab) {
                        Tab.NAVIGATE -> NavigateScreen(remote, state.controlsEnabled)
                        Tab.TRACKPAD -> TrackpadScreen(remote, state.controlsEnabled)
                        Tab.MEDIA -> MediaScreen(remote, state)
                        Tab.KEYBOARD -> KeyboardScreen(remote, state, draft, onDraftChange)
                    }
                }
            }
        }
    }
}

/** A tap on a control that's off vibrates as an error, instead of doing nothing. */
@Composable
private fun Modifier.errorTaps(areControlsOff: Boolean): Modifier {
    val haptics = LocalHaptics.current
    return if (!areControlsOff) this else pointerInput(haptics) {
        awaitEachGesture {
            // Only watches: scrolling still works.
            awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            if (waitForUpOrCancellation(PointerEventPass.Initial) != null) haptics(Haptic.ERROR)
        }
    }
}

/** The computer's name over the app in front. Tapping it lists the paired computers. */
@Composable
private fun ComputerTitle(remote: Remote, state: RemoteState, onShowComputers: () -> Unit) {
    var isOpen by remember { mutableStateOf(false) }
    val spoken = state.spokenTitle
    Box {
        Column(
            Modifier
                .clearAndSetSemantics {
                    contentDescription = "$spoken. $SPOKEN_TITLE_HINT"
                    role = Role.Button
                    onClick { isOpen = true; true }
                }
                .clip(MaterialTheme.shapes.medium)
                .clickable { isOpen = true }
                .padding(horizontal = 12.dp, vertical = 4.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Row(verticalAlignment = Alignment.CenterVertically) {
                Text(
                    state.title,
                    Modifier.weight(1f, fill = false),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    style = MaterialTheme.typography.titleMedium,
                )
                Icon(painterResource(R.drawable.ic_expand_more), contentDescription = null, Modifier.size(20.dp))
            }
            Text(
                state.subtitle,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                style = MaterialTheme.typography.bodySmall,
            )
        }
        DropdownMenu(isOpen, onDismissRequest = { isOpen = false }) {
            for (computer in state.computers) {
                val isSelected = computer.id == state.selectedID
                DropdownMenuItem(
                    text = { Text(computer.name) },
                    onClick = {
                        isOpen = false
                        if (!isSelected || !state.isConnected) remote.connect(computer.id)
                    },
                    modifier = Modifier.semantics { selected = isSelected },
                    trailingIcon = {
                        if (isSelected) Icon(painterResource(R.drawable.ic_check), contentDescription = null)
                    },
                )
            }
            if (state.computers.isNotEmpty()) HorizontalDivider()
            DropdownMenuItem(
                text = { Text(state.manageLabel) },
                onClick = {
                    isOpen = false
                    onShowComputers()
                },
                leadingIcon = { Icon(painterResource(R.drawable.ic_computer), contentDescription = null) },
            )
        }
    }
}

/** Says why there are no controls, and what to do. */
@Composable
private fun ReplacementView(replacement: Replacement, onButton: (Replacement.Button) -> Unit) {
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        Column(
            Modifier.verticalScroll(rememberScrollState()).padding(32.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(
                painterResource(
                    when (replacement.kind) {
                        Replacement.Kind.NOTHING_PAIRED, Replacement.Kind.SEARCHING -> R.drawable.ic_computer
                        Replacement.Kind.UNREACHABLE -> R.drawable.ic_wifi_off
                        Replacement.Kind.PAIRING -> R.drawable.ic_devices
                        Replacement.Kind.FAILED -> R.drawable.ic_warning
                    },
                ),
                contentDescription = null,
                Modifier.size(56.dp),
                tint = MaterialTheme.colorScheme.onSurfaceVariant,
            )
            Column(
                Modifier.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(replacement.title, style = MaterialTheme.typography.titleLarge, textAlign = TextAlign.Center)
                Text(
                    replacement.text,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    style = MaterialTheme.typography.bodyMedium,
                    textAlign = TextAlign.Center,
                )
            }
            for (button in replacement.buttons) {
                if (button.isMain) Button({ onButton(button) }) { Text(button.label) }
                else TextButton({ onButton(button) }) { Text(button.label) }
            }
        }
    }
}
