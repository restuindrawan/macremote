package dev.restubuilds.macremote.screen

import dev.restubuilds.macremote.protocol.ComputerStatus
import dev.restubuilds.macremote.remote.Address
import dev.restubuilds.macremote.remote.Failure
import dev.restubuilds.macremote.remote.FoundComputer
import dev.restubuilds.macremote.remote.PairedComputer
import dev.restubuilds.macremote.remote.Phase
import dev.restubuilds.macremote.remote.RemoteState
import dev.restubuilds.macremote.screen.Replacement.Button
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** SPEC 2.4: the texts around the tabs, one test per row. */
class ScreenTextTest {
    private val studio = PairedComputer("a", "Studio")
    private val paired = RemoteState(computers = listOf(studio), selectedID = "a", computerName = "Studio")

    private fun assertReplaced(state: RemoteState, title: String, text: String, vararg buttons: Pair<String, Boolean>) {
        val replacement = state.replacement!!
        assertEquals(title, replacement.title)
        assertEquals(text, replacement.text)
        assertEquals(buttons.toList(), replacement.buttons.map { it.label to it.isMain })
    }

    @Test
    fun `nothing paired`() = assertReplaced(
        RemoteState(),
        "No Computer Paired",
        "Open MacRemote Companion on your computer to get started.",
        "Pair a Computer" to true,
    )

    @Test
    fun `not found yet`() = assertReplaced(
        paired.copy(phase = Phase.Searching),
        "Looking for Studio",
        "Open MacRemote Companion on the same Wi-Fi network.",
        "Choose Another Computer" to false,
    )

    @Test
    fun `four tries failed`() {
        assertNull(paired.copy(phase = Phase.Reconnecting, reconnectAttempts = 3).replacement)
        assertReplaced(
            paired.copy(phase = Phase.Reconnecting, reconnectAttempts = 4),
            "Can’t Reach Studio",
            "Check that your computer is awake and on the same Wi-Fi network.",
            "Try Again" to true, "Choose Another Computer" to false,
        )
    }

    @Test
    fun `pairing goes on`() = assertReplaced(
        RemoteState(phase = Phase.Pairing("482913"), computerName = "Studio"),
        "Pairing with Studio",
        "Click Pair on your computer if the codes match.",
        "Show Code" to false,
    )

    @Test
    fun `failed`() = assertReplaced(
        paired.copy(phase = Phase.Failed(Failure("Title", "Text"))),
        "Title", "Text", "Try Again" to true, "Choose Another Computer" to false,
    )

    @Test
    fun `failed because the phone was removed`() = assertReplaced(
        paired.copy(phase = Phase.Failed(Failure("Title", "Text", needsPairing = true))),
        "Title", "Text", "Pair Again" to true, "Choose Another Computer" to false,
    )

    @Test
    fun `the tabs stay while connecting and through a quick reconnect`() {
        for (phase in listOf(Phase.Connected, Phase.Connecting)) assertNull(paired.copy(phase = phase).replacement)
        assertNull(paired.copy(phase = Phase.Searching, isRecovering = true).replacement)
    }

    @Test
    fun `without a name it is your computer`() =
        assertEquals("Looking for Your Computer", RemoteState(phase = Phase.Searching).replacement!!.title)

    @Test
    fun `the top shows the name and the app in front`() {
        val status = ComputerStatus("Studio Mac", frontApp = "Safari", frontAppID = "com.apple.Safari")
        val state = paired.copy(phase = Phase.Connected, status = status)
        assertEquals("Studio Mac", state.title)
        assertEquals("Safari", state.subtitle)
        assertEquals("Studio Mac, controlling Safari", state.spokenTitle)
        assertEquals("Shows your computers", SPOKEN_TITLE_HINT)
        assertEquals("Safari", state.copy(phase = Phase.Reconnecting, isRecovering = true).subtitle)
        assertEquals("Reconnecting…", state.copy(phase = Phase.Reconnecting).subtitle)
    }

    @Test
    fun `MacRemote in front, or no app, reads Connected`() {
        val own = ComputerStatus("Studio", frontApp = "MacRemote Companion", frontAppID = "dev.restubuilds.MacRemote.Companion")
        for (status in listOf(own, ComputerStatus("Studio"))) {
            val state = paired.copy(phase = Phase.Connected, status = status)
            assertEquals("Connected", state.subtitle)
            assertEquals("Studio, Connected", state.spokenTitle)
        }
    }

    @Test
    fun `the connection in words`() {
        val texts = mapOf(
            Phase.Connected to "Connected",
            Phase.Connecting to "Connecting…",
            Phase.Reconnecting to "Reconnecting…",
            Phase.Searching to "Looking for Computer…",
            Phase.Pairing(null) to "Pairing…",
            Phase.Idle to "Not Connected",
            Phase.Failed(Failure("", "")) to "Not Connected",
        )
        for ((phase, text) in texts) assertEquals(text, paired.copy(phase = phase).subtitle)
        assertEquals("MacRemote", RemoteState().title)
    }

    @Test
    fun `the last entry below the title`() {
        assertEquals("Manage Computers…", paired.manageLabel)
        assertEquals("Pair a Computer…", RemoteState().manageLabel)
    }

    @Test
    fun `computers screen`() {
        val desk = PairedComputer("b", "Desk")
        val attic = PairedComputer("c", "Attic")
        fun found(id: String?, name: String) = FoundComputer(id, name, listOf("192.168.1.20"), 47863)
        val state = paired.copy(
            phase = Phase.Connected,
            computers = listOf(studio, desk, attic),
            found = listOf(found("a", "Studio"), found("b", "Desk"), found("d", "New"), found(null, "Unnamed")),
        )
        assertEquals(
            listOf(
                ComputerRow("a", "Studio", "Connected", true),
                ComputerRow("b", "Desk", "Nearby", false),
                ComputerRow("c", "Attic", "Not Nearby", false),
            ),
            state.computerRows,
        )
        assertEquals(listOf("New", "Unnamed"), state.unpairedNearby.map { it.name })
        assertEquals("No Other Computers", state.nothingNearby)
        assertEquals("Open MacRemote Companion on your computer.", RemoteState().nothingNearby)
    }

    @Test
    fun `forgetting asks first`() {
        assertEquals("Forget Studio?", forgetTitle("Studio"))
        assertEquals("Forget Computer", FORGET_LABEL)
        assertEquals(
            "You’ll need to pair again to control it. To fully revoke access, also remove this phone in MacRemote " +
                "Companion on the computer.",
            FORGET_TEXT,
        )
    }

    @Test
    fun `pairing screen from the request to connected`() {
        var progress = PairingProgress().next(Phase.Searching)
        assertFalse(progress.isShown)
        progress = progress.next(Phase.Pairing(null))
        assertTrue(progress.isShown)
        assertNull(progress.code)
        progress = progress.next(Phase.Pairing("482913"))
        assertEquals("482 913", shownCode(progress.code!!))
        assertEquals("Pairing code 4 8 2 9 1 3", spokenCode(progress.code!!))
        progress = progress.next(Phase.Connecting)
        assertTrue(progress.isShown)
        assertEquals("482913", progress.code)
        progress = progress.next(Phase.Connected)
        assertTrue(progress.isShown && progress.isDone)
        assertFalse(progress.cancelled().isShown)
    }

    @Test
    fun `pairing screen closes after a failure or Cancel and never shows an old code`() {
        val pairing = PairingProgress().next(Phase.Pairing("482913"))
        assertFalse(pairing.next(Phase.Failed(Failure("", ""))).isShown)
        assertFalse(pairing.cancelled().next(Phase.Connecting).isShown)
        assertFalse(pairing.cancelled().next(Phase.Connected).isDone)
        assertNull(pairing.next(Phase.Pairing(null)).code)
        assertFalse(pairing.toString().contains("482913"))
        // Connecting to a paired computer isn't pairing.
        assertFalse(PairingProgress().next(Phase.Connecting).next(Phase.Connected).isShown)
    }

    /** A-4 */
    @Test
    fun `an address needs a host and a port from 1 to 65535`() {
        assertEquals(Address("192.168.1.20", 47863), typedAddress(" 192.168.1.20 ", "47863"))
        assertEquals(Address("studio.local", 1), typedAddress("studio.local", "1"))
        assertEquals(Address("studio.local", 65535), typedAddress("studio.local", "65535"))
        assertEquals(Address("192.168.1.20", 50001), typedAddress("192.168.1.20:50001", "47863"))
        assertEquals(Address("fe80::1", 47863), typedAddress("fe80::1", "47863"))
        for (port in listOf("", "0", "65536", "99999999999", "-1", "+5", "4 7", "abc", "٤٧")) {
            assertNull(typedAddress("192.168.1.20", port), port)
        }
        for (host in listOf("", "   ", "my pc", ":47863", "192.168.1.20:")) assertNull(typedAddress(host, "47863"), host)
    }

    @Test
    fun `the way out of a failure`() {
        assertEquals(Button.TRY_AGAIN, Failure("", "").button)
        assertEquals(Button.PAIR_AGAIN, Failure("", "", needsPairing = true).button)
    }
}
