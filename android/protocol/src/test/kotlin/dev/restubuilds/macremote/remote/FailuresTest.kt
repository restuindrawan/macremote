@file:OptIn(ExperimentalCoroutinesApi::class)

package dev.restubuilds.macremote.remote

import dev.restubuilds.macremote.protocol.ErrorCode
import dev.restubuilds.macremote.protocol.ErrorInfo
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import kotlin.time.Duration.Companion.milliseconds
import kotlin.time.Duration.Companion.seconds

/** Everything that stops a connection, with its exact text. */
class FailuresTest {
    private fun Phone.assertFailed(title: String, message: String, needsPairing: Boolean = false) {
        assertEquals(Failure(title, message, needsPairing), failure)
        assertTrue(connection.isClosed)
    }

    /** The computer refuses to pair. */
    private fun refused(code: String, title: String, message: String) = phoneTest {
        val computer = computer().apply { refusal = code to "Text from the computer." }
        session.pair(find(computer))
        test.runCurrent()
        assertFailed(title, message)
        assertEquals(Haptic.ERROR, haptics.last())
        assertEquals(0, store.saves)
    }

    @Test
    fun `pairing declined`() = phoneTest {
        showingCode()
        connection.computer!!.refuse("pairingRejected", "Pairing was declined on the PC.")
        test.runCurrent()
        assertFailed("Pairing Declined", "The code wasn’t confirmed on the computer. Try again.")
        assertEquals(0, store.saves)
    }

    @Test
    fun `pairing timed out`() = phoneTest {
        showingCode()
        connection.computer!!.refuse("timeout", "Nobody confirmed the code on the PC.")
        test.runCurrent()
        assertFailed("Pairing Timed Out", "Nobody confirmed the code on the computer. Try again.")
        assertEquals(0, store.saves)
    }

    @Test
    fun `pairing turned off`() = refused(
        "pairingDisabled",
        "Pairing Is Turned Off",
        "Turn on Allow New Pairings in the MacRemote menu on your computer, then try again.",
    )

    @Test
    fun `computer busy`() = refused(
        "pairingBusy",
        "Computer Is Busy",
        "The computer is already pairing with another device. Try again in a moment.",
    )

    @Test
    fun `too many attempts`() = refused("rateLimited", "Too Many Attempts", "Wait a minute before trying to pair again.")

    @Test
    fun `phone removed on the computer, then paired again`() = phoneTest {
        val computer = computer()
        remember(computer)
        computer.phones.clear()
        session
        test.runCurrent()
        assertFailed(
            "Pair Again with Living Room PC",
            "Living Room PC no longer recognizes this phone. It may have been removed on the computer.",
            needsPairing = true,
        )
        discovery.found.value = listOf(find(computer))
        session.pairAgain()
        test.runCurrent()
        assertEquals(Phase.Pairing(computer.lastCode), phase)
        connection.computer!!.approve()
        test.runCurrent()
        assertEquals(Phase.Connected, phase)
        assertEquals(1, store.computers.size)
    }

    @Test
    fun `another computer answers`() = phoneTest {
        val computer = computer()
        remember(computer)
        computer.id = "pc-2"
        session
        test.runCurrent()
        assertFailed(
            "A Different Computer Answered",
            "The computer at this address isn’t the one you paired with. Choose your computer again from the list.",
        )
    }

    private val notVerified = Failure(
        "Couldn’t Verify Your Computer",
        "The secure connection couldn’t be confirmed. Try again, and pair again if this keeps happening.",
    )

    @Test
    fun `not verified`() {
        for (code in listOf("invalidProof", "malformed", "brandNew")) refused(code, notVerified.title, notVerified.message)
    }

    @Test
    fun `wrong confirmation`() = phoneTest {
        showingCode().wrongConfirmation = true
        connection.computer!!.approve()
        test.runCurrent()
        assertFailed(notVerified.title, notVerified.message)
    }

    @Test
    fun `update needed, said by the computer`() = refused(
        "unsupportedVersion",
        "Update Needed",
        "MacRemote and MacRemote Companion need matching versions. Text from the computer.",
    )

    @Test
    fun `update needed, seen by the phone`() = phoneTest {
        showingCode()
        connection.computer!!.plain("""{"version":2,"type":"handshake","step":"pair.complete","payload":{}}""")
        test.runCurrent()
        assertFailed(
            "Update Needed",
            "MacRemote and MacRemote Companion need matching versions. " +
                "Protocol version 2 isn’t supported. Update both apps to the same version.",
        )
    }

    @Test
    fun `unexpected answer`() {
        for (json in listOf(
            """{"version":1,"type":"handshake","step":"pair.other","payload":{}}""",
            """{"version":1,"type":"handshake","step":"auth.response","payload":{}}""",
            """{"version":1,"type":"handshake","step":"pair.challenge","payload":{}}""",
            "not json",
        )) phoneTest {
            showingCode()
            connection.computer!!.plain(json)
            test.runCurrent()
            assertFailed(
                "Update Needed",
                "MacRemote and MacRemote Companion need matching versions. The computer sent an unexpected response.",
            )
        }
    }

    @Test
    fun `no response`() = phoneTest {
        val computer = computer().apply { isSilent = true }
        session.pair(find(computer))
        test.advanceTimeBy(10.seconds)
        assertEquals(Phase.Pairing(null), phase)
        test.runCurrent()
        assertFailed(
            "No Response from Your Computer",
            "The computer didn’t respond. Make sure MacRemote Companion is running and allowed in the computer’s firewall, " +
                "then try again.",
        )
    }

    @Test
    fun `no response while the codes are compared takes longer`() = phoneTest {
        showingCode()
        test.advanceTimeBy(130.seconds)
        assertTrue(state.isPairing)
        test.advanceTimeBy(1.milliseconds)
        assertEquals("No Response from Your Computer", failure?.title)
    }

    @Test
    fun `connection closes while pairing`() = phoneTest {
        showingCode()
        connection.drop()
        test.runCurrent()
        assertFailed(
            "Pairing Didn’t Finish",
            "The connection to the computer closed. Make sure MacRemote Companion is running, then try again.",
        )
        assertEquals(0, store.saves)
    }

    @Test
    fun `app goes to the background while pairing`() = phoneTest {
        val computer = showingCode()
        session.setForeground(false)
        val interrupted = "Pairing stopped when MacRemote moved to the background. Try again."
        assertFailed("Pairing Interrupted", interrupted)

        // It's still there when the user comes back, and Try Again gets a new code.
        session.setForeground(true)
        test.runCurrent()
        assertFailed("Pairing Interrupted", interrupted)
        assertEquals(1, network.connections.size)
        session.retryNow()
        test.runCurrent()
        assertEquals(Phase.Pairing(computer.lastCode), phase)
    }

    @Test
    fun `computer to pair again with isn't found`() = phoneTest {
        val computer = computer()
        remember(computer)
        computer.phones.clear()
        session
        test.runCurrent()
        session.pairAgain()
        assertFailed(
            "Can’t Find Living Room PC",
            "Make sure MacRemote Companion is running and both devices are on the same Wi-Fi network.",
        )
    }

    @Test
    fun `titles after a button`() {
        fun title(code: ErrorCode) = ErrorInfo(code, "").title
        assertEquals("Allow Control on Your Computer", title(ErrorCode.PERMISSION_REQUIRED))
        assertEquals("Not Available on This Computer", title(ErrorCode.UNSUPPORTED))
        for (code in ErrorCode.entries - ErrorCode.PERMISSION_REQUIRED - ErrorCode.UNSUPPORTED) {
            assertEquals("Couldn’t Do That", title(code))
        }
    }
}
