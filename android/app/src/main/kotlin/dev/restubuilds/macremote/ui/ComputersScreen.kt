package dev.restubuilds.macremote.ui

import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CenterAlignedTopAppBar
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.res.painterResource
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import dev.restubuilds.macremote.R
import dev.restubuilds.macremote.protocol.ProtocolLimits
import dev.restubuilds.macremote.remote.Address
import dev.restubuilds.macremote.remote.Phase
import dev.restubuilds.macremote.remote.Remote
import dev.restubuilds.macremote.remote.RemoteState
import dev.restubuilds.macremote.screen.COMPARE_CODES
import dev.restubuilds.macremote.screen.ComputerRow
import dev.restubuilds.macremote.screen.FORGET_LABEL
import dev.restubuilds.macremote.screen.FORGET_TEXT
import dev.restubuilds.macremote.screen.PairingProgress
import dev.restubuilds.macremote.screen.Replacement
import dev.restubuilds.macremote.screen.button
import dev.restubuilds.macremote.screen.computerRows
import dev.restubuilds.macremote.screen.forgetTitle
import dev.restubuilds.macremote.screen.nothingNearby
import dev.restubuilds.macremote.screen.shownCode
import dev.restubuilds.macremote.screen.spokenCode
import dev.restubuilds.macremote.screen.typedAddress
import dev.restubuilds.macremote.screen.unpairedNearby

/** Paired and nearby computers, and pairing. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ComputersScreen(remote: Remote, state: RemoteState, pairing: PairingProgress, onCancelPairing: () -> Unit, onClose: () -> Unit) {
    Scaffold(
        topBar = {
            CenterAlignedTopAppBar(
                title = { Text(if (pairing.isShown) "Pair Computer" else "Computers") },
                navigationIcon = {
                    if (!pairing.isShown) {
                        IconButton(onClose) { Icon(painterResource(R.drawable.ic_close), contentDescription = "Close") }
                    } else if (!pairing.isDone) {
                        TextButton(onCancelPairing) { Text("Cancel") }
                    }
                },
            )
        },
    ) { padding ->
        if (pairing.isShown) Pairing(state.computerName ?: "Computer", pairing, padding)
        else ComputerList(remote, state, padding, onClose)
    }
}

@Composable
private fun ComputerList(remote: Remote, state: RemoteState, padding: PaddingValues, onClose: () -> Unit) {
    var isTypingAddress by rememberSaveable { mutableStateOf(false) }
    var forgetting by remember { mutableStateOf<ComputerRow?>(null) }

    Column(
        Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(padding)
            .padding(start = 16.dp, end = 16.dp, bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        (state.phase as? Phase.Failed)?.failure?.let { failure ->
            Section(null) {
                Row(Modifier.padding(16.dp), horizontalArrangement = Arrangement.spacedBy(16.dp)) {
                    Icon(painterResource(R.drawable.ic_warning), contentDescription = null, tint = Warning)
                    Column(Modifier.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite }) {
                        Text(failure.title)
                        Secondary(failure.message)
                    }
                }
                val button = failure.button
                ActionRow(
                    button.label,
                    enabled = true,
                    onPress = { if (button == Replacement.Button.PAIR_AGAIN) remote.pairAgain() else remote.retryNow() },
                    color = MaterialTheme.colorScheme.primary,
                )
            }
        }

        if (state.computers.isNotEmpty()) {
            Section("My Computers") {
                for (row in state.computerRows) {
                    PairedComputerRow(
                        row,
                        onChoose = { if (row.isSelected && state.isConnected) onClose() else remote.connect(row.id) },
                        onForget = { forgetting = row },
                    )
                }
            }
        }

        Section("Nearby") {
            val nearby = state.unpairedNearby
            if (nearby.isEmpty()) {
                Row(
                    Modifier.fillMaxWidth().padding(16.dp),
                    horizontalArrangement = Arrangement.spacedBy(16.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(Modifier.weight(1f)) { Secondary(state.nothingNearby) }
                    if (state.isBrowsing) {
                        CircularProgressIndicator(Modifier.size(20.dp).clearAndSetSemantics {}, strokeWidth = 2.dp)
                    }
                }
            }
            for (computer in nearby) {
                ActionRow(computer.name, enabled = true, onPress = { remote.pair(computer) }, icon = R.drawable.ic_computer)
            }
        }

        Section(null) {
            ActionRow("Connect by Address…", enabled = true, onPress = { isTypingAddress = true }, icon = R.drawable.ic_link)
        }
    }

    if (isTypingAddress) {
        AddressDialog(
            onConnect = {
                isTypingAddress = false
                remote.connectByAddress(it.host, it.port)
            },
            onCancel = { isTypingAddress = false },
        )
    }
    forgetting?.let { row ->
        AlertDialog(
            onDismissRequest = { forgetting = null },
            confirmButton = {
                TextButton(onClick = {
                    forgetting = null
                    remote.forget(row.id)
                }) { Text(FORGET_LABEL, color = MaterialTheme.colorScheme.error) }
            },
            dismissButton = { TextButton(onClick = { forgetting = null }) { Text("Cancel") } },
            title = { Text(forgetTitle(row.name)) },
            text = { Text(FORGET_TEXT) },
        )
    }
}

private val Warning = Color(0xFFFFB340)

@Composable
private fun Secondary(text: String) =
    Text(text, color = MaterialTheme.colorScheme.onSurfaceVariant, style = MaterialTheme.typography.bodyMedium)

@Composable
private fun PairedComputerRow(row: ComputerRow, onChoose: () -> Unit, onForget: () -> Unit) {
    var isMenuOpen by remember { mutableStateOf(false) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Row(
            Modifier
                .weight(1f)
                .clickable(role = Role.Button, onClick = onChoose)
                .padding(start = 16.dp, top = 12.dp, bottom = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(16.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(painterResource(R.drawable.ic_computer), contentDescription = null)
            Column(Modifier.weight(1f)) {
                Text(row.name)
                Secondary(row.detail)
            }
            if (row.isSelected) Icon(painterResource(R.drawable.ic_check), contentDescription = "Selected")
        }
        Box {
            IconButton({ isMenuOpen = true }) {
                Icon(painterResource(R.drawable.ic_more_vert), contentDescription = "More for ${row.name}")
            }
            DropdownMenu(isMenuOpen, onDismissRequest = { isMenuOpen = false }) {
                DropdownMenuItem(
                    text = { Text(FORGET_LABEL) },
                    onClick = {
                        isMenuOpen = false
                        onForget()
                    },
                    leadingIcon = { Icon(painterResource(R.drawable.ic_delete), contentDescription = null) },
                )
            }
        }
    }
}

@Composable
private fun AddressDialog(onConnect: (Address) -> Unit, onCancel: () -> Unit) {
    var host by rememberSaveable { mutableStateOf("") }
    var port by rememberSaveable { mutableStateOf(ProtocolLimits.DEFAULT_PORT.toString()) }
    val address = typedAddress(host, port)
    AlertDialog(
        onDismissRequest = onCancel,
        confirmButton = { TextButton({ address?.let(onConnect) }, enabled = address != null) { Text("Connect") } },
        dismissButton = { TextButton(onCancel) { Text("Cancel") } },
        title = { Text("Connect by Address") },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                OutlinedTextField(
                    host,
                    { host = it },
                    label = { Text("Address") },
                    placeholder = { Text("192.168.1.20") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(
                        capitalization = KeyboardCapitalization.None,
                        autoCorrectEnabled = false,
                        keyboardType = KeyboardType.Uri,
                    ),
                )
                OutlinedTextField(
                    port,
                    { port = it },
                    label = { Text("Port") },
                    singleLine = true,
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Number),
                )
                Secondary("Shown in the MacRemote menu on your computer.")
            }
        },
    )
}

@Composable
private fun Pairing(name: String, pairing: PairingProgress, padding: PaddingValues) {
    val code = pairing.code
    Column(
        Modifier.fillMaxSize().verticalScroll(rememberScrollState()).padding(padding).padding(horizontal = 32.dp, vertical = 48.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(24.dp),
    ) {
        Icon(
            painterResource(if (pairing.isDone) R.drawable.ic_check_circle else R.drawable.ic_devices),
            contentDescription = null,
            Modifier.size(64.dp),
            tint = if (pairing.isDone) MaterialTheme.colorScheme.tertiary else MaterialTheme.colorScheme.primary,
        )
        Column(
            Modifier.semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                if (pairing.isDone) "Paired with $name" else "Pair with $name",
                style = MaterialTheme.typography.headlineSmall,
                textAlign = TextAlign.Center,
            )
            if (!pairing.isDone) {
                Text(
                    if (code == null) "Connecting securely…" else COMPARE_CODES,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                    textAlign = TextAlign.Center,
                )
            }
        }
        if (!pairing.isDone) {
            Box(Modifier.height(96.dp), contentAlignment = Alignment.Center) {
                if (code == null) {
                    CircularProgressIndicator(Modifier.clearAndSetSemantics {})
                } else {
                    val shape = RoundedCornerShape(20.dp)
                    Text(
                        shownCode(code),
                        Modifier
                            .border(1.dp, MaterialTheme.colorScheme.outlineVariant, shape)
                            .padding(horizontal = 28.dp, vertical = 16.dp)
                            .clearAndSetSemantics {
                                contentDescription = spokenCode(code)
                                liveRegion = LiveRegionMode.Polite
                            },
                        fontSize = 40.sp,
                        fontWeight = FontWeight.SemiBold,
                        letterSpacing = 3.sp,
                        maxLines = 1,
                    )
                }
            }
        }
    }
}
