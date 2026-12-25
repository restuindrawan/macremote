package dev.restubuilds.macremote.interop

import dev.restubuilds.macremote.protocol.Command
import dev.restubuilds.macremote.protocol.ComputerStatus
import dev.restubuilds.macremote.protocol.ErrorCode
import dev.restubuilds.macremote.protocol.ErrorInfo
import dev.restubuilds.macremote.protocol.Key
import dev.restubuilds.macremote.protocol.KeyModifier
import dev.restubuilds.macremote.protocol.MediaAction
import dev.restubuilds.macremote.protocol.MouseButton
import dev.restubuilds.macremote.protocol.NavigationAction
import dev.restubuilds.macremote.protocol.SystemAction
import dev.restubuilds.macremote.remote.Address
import dev.restubuilds.macremote.remote.Failure
import dev.restubuilds.macremote.remote.FoundComputer
import dev.restubuilds.macremote.remote.Haptic
import dev.restubuilds.macremote.remote.Phase
import java.io.File
import java.util.Base64
import kotlin.time.Duration.Companion.seconds

class Scenario(val name: String, val run: suspend () -> Unit)

/** What has to work between the app and a computer, each with a fresh computer and phone. */
class Scenarios(private val kind: Kind, private val program: File) {
    val all: List<Scenario> = buildList {
        add("pairs, signs in and uses every command", ::everything)
        add("comes back without pairing", ::comesBack)
        add("pairs and comes back by address", ::byAddress)
        add("stays out when the person says no", ::declined)
        add("stays out when nobody answers", ::expired, approvalSeconds = 1)
        add("can cancel pairing", ::cancelled)
        add("can’t pair when pairing is off", ::pairingOff)
        add("waits when another phone is pairing", ::busy)
        add("can’t try to pair too often", ::tooOften)
        add("pairs again after the computer removed it", ::removed)
        add("forgets a computer", ::forgets)
        add("notices when the connection ends while pairing", ::pairingInterrupted)
        add("gives up pairing with a computer that doesn’t answer", ::noAnswer)
        add("reconnects when the computer goes silent", ::silent)
        add("reconnects when the computer is back", ::unreachable)
        add("never sends a tap twice or later", ::noTapTwice)
        if (kind == Kind.MAC) {
            add("refuses a wrong confirmation", ::wrongConfirmation)
            add("refuses a wrong proof", ::wrongProof)
            add("refuses another computer", ::wrongComputer)
            add("reconnects after a repeated, damaged or oversized frame", ::brokenFrames)
            add("takes large frames and ignores what it doesn’t know", ::unusualMessages)
            add("shows what the Mac can’t do", ::refusals)
        }
    }

    /** What the scenario has to work with. */
    private inner class Setting(val computer: Computer, val road: Road) {
        val found = FoundComputer(computer.id, computer.name, listOf("127.0.0.1"), road.port)

        suspend fun pair(phone: Phone) {
            phone.session.pair(found)
            phone.comparesCode(computer)
            computer.tell("y")
            phone.untilConnected()
        }

        /** Leaves the app, and calls [change] while it's away. */
        suspend fun leaveAndReturn(phone: Phone, change: suspend () -> Unit = {}) {
            phone.session.setForeground(false)
            expect("connected in the background", phone.state.isConnected, false)
            untilPhones(PAIRED)
            change()
            phone.session.setForeground(true)
        }

        suspend fun untilPhones(phones: String) {
            var shown = computer.next("phones:")
            while (shown != phones) shown = computer.next("phones:")
        }

        /** Uses a command that has a different action from the ones before. */
        suspend fun expectWorks(phone: Phone) {
            expect("a tap was sent", phone.session.perform(Command.Navigation(NavigationAction.UP)), true)
            expect("the next command", computer.nextAction(), if (kind == Kind.MAC) "navigation up" else "input +Up -Up")
        }
    }

    private fun MutableList<Scenario>.add(name: String, run: suspend (Setting, Phone) -> Unit, approvalSeconds: Int = 120) {
        this += Scenario("${kind.label}: the phone $name") {
            Computer(kind, program, approvalSeconds).use { computer ->
                computer.start()
                Road(computer.port).use { road ->
                    Phone.open().use { phone ->
                        val setting = Setting(computer, road)
                        phone.discovery.found.value = listOf(setting.found)
                        try {
                            run(setting, phone)
                        } catch (failure: TestFailure) {
                            fail("${failure.message}\n  computer: ${computer.said.toList().takeLast(8)}\n  network: ${road.endings.toList()}")
                        }
                    }
                }
            }
        }
    }

    // MARK: - Pairing, commands, coming back

    private suspend fun everything(setting: Setting, phone: Phone) {
        val computer = setting.computer
        expect("the first screen", phone.state.phase, Phase.Idle)
        setting.pair(phone)
        expect("the saved computer", phone.store.computers.map { it.id to it.name }, listOf(computer.id to computer.name))
        expect("the selected computer", phone.store.selectedID, computer.id)
        expect("the name on the phone", phone.state.computerName, computer.name)
        expect("feedback", phone.feedback().count { it == Haptic.SUCCESS }, 1)

        val status = phone.until("a status") { it.status != null }.status ?: fail("no status")
        when (kind) {
            Kind.MAC -> expect(
                "the status", status,
                ComputerStatus(computer.name, "TV", "com.apple.TV", 0.5, false, true, "Stand-in Speakers", true, null),
            )
            Kind.PC -> expect(
                "the status", status.copy(frontAppID = null),
                ComputerStatus(computer.name, "Pretend app", null, 0.5, false, true, "Pretend speakers", true, "windows"),
            )
        }

        for ((command, action) in if (kind == Kind.MAC) macActions else windowsActions) {
            expect("$command was sent", phone.session.perform(command), true)
            expect("$command", computer.nextAction(), action)
        }
        for (key in Key.entries) {
            for (modifiers in listOf(emptyList(), KeyModifier.entries.toList())) {
                phone.session.perform(Command.PressKey(key, modifiers))
                val action = computer.nextAction()
                if (kind == Kind.MAC) {
                    expect("a key", action, (listOf("key", key.wire) + modifiers.map { it.wire }).joinToString(" "))
                } else if (!action.startsWith("input +")) {
                    fail("${key.wire} did “$action”")
                }
            }
        }
        expect("problems after all commands", phone.state.commandError, null)

        phone.session.send(Command.RefreshStatus)
        phone.until("the new volume") { it.status?.volume == 0.25 && it.status?.isMuted == true }
        if (kind == Kind.MAC) {
            expect("the last command", computer.nextAction(), "refresh")
            computer.next("ping")
        } else {
            // What the pilot leaves out.
            phone.session.perform(Command.LaunchApp("com.apple.TV"))
            phone.until("a message") { it.commandError != null }
            expect(
                "the message", phone.state.commandError,
                ErrorInfo(ErrorCode.UNSUPPORTED, "Opening apps doesn’t work on Windows PCs yet."),
            )
        }
        computer.expectNoAction()
    }

    private suspend fun comesBack(setting: Setting, phone: Phone) {
        val computer = setting.computer
        setting.pair(phone)
        setting.expectWorks(phone)

        // Leaves the app and returns.
        setting.leaveAndReturn(phone)
        phone.untilConnected(3.seconds)
        setting.expectWorks(phone)

        // The connection breaks. The controls stay on, and success isn't felt again.
        val successes = phone.feedback().count { it == Haptic.SUCCESS }
        setting.road.drop()
        phone.untilDisconnected()
        expect("controls right after the connection broke", phone.state.controlsEnabled, true)
        phone.untilConnected(3.seconds)
        expect("feedback after a reconnect", phone.feedback().count { it == Haptic.SUCCESS }, successes)
        setting.expectWorks(phone)

        // The app starts again, and discovery hasn't found anything yet.
        phone.close()
        Phone.open(phone.store).use { restarted ->
            restarted.untilConnected()
            setting.expectWorks(restarted)
        }
        computer.expectNoAction()
        expect("questions on the computer", computer.rest("pair"), emptyList<String>())
    }

    private suspend fun byAddress(setting: Setting, phone: Phone) {
        phone.discovery.found.value = emptyList()
        phone.session.connectByAddress("127.0.0.1", setting.road.port)
        phone.comparesCode(setting.computer)
        setting.computer.tell("y")
        phone.untilConnected()
        expect("the saved address", phone.store.computers.single().typedAddress, Address("127.0.0.1", setting.road.port))
        setting.expectWorks(phone)

        phone.close()
        Phone.open(phone.store).use { restarted ->
            restarted.untilConnected()
            // The same address again connects and doesn't pair.
            restarted.session.connectByAddress("127.0.0.1", setting.road.port)
            restarted.untilConnected()
            setting.expectWorks(restarted)
        }
        expect("questions on the computer", setting.computer.rest("pair"), emptyList<String>())
    }

    private suspend fun declined(setting: Setting, phone: Phone) {
        phone.session.pair(setting.found)
        phone.comparesCode(setting.computer)
        setting.computer.tell("n")
        phone.expectFailure(Failure("Pairing Declined", "The code wasn’t confirmed on the computer. Try again."))
        expectNothingSaved(phone)
        phone.session.cancelPairing()
        expect("after closing the message", phone.state.phase, Phase.Idle)
        setting.pair(phone)
    }

    private suspend fun expired(setting: Setting, phone: Phone) {
        phone.session.pair(setting.found)
        phone.comparesCode(setting.computer)
        phone.expectFailure(
            when (kind) {
                // A Mac says the same as for “Don't Pair”.
                Kind.MAC -> Failure("Pairing Declined", "The code wasn’t confirmed on the computer. Try again.")
                Kind.PC -> Failure("Pairing Timed Out", "Nobody confirmed the code on the computer. Try again.")
            },
        )
        expectNothingSaved(phone)
    }

    private suspend fun cancelled(setting: Setting, phone: Phone) {
        phone.session.pair(setting.found)
        phone.comparesCode(setting.computer)
        phone.session.cancelPairing()
        expect("after cancelling", phone.state.phase, Phase.Idle)
        setting.computer.next("pair over", 2.seconds)
        expectNothingSaved(phone)
    }

    private suspend fun pairingOff(setting: Setting, phone: Phone) {
        setting.computer.tell("pairing off")
        phone.session.pair(setting.found)
        phone.expectFailure(
            Failure(
                "Pairing Is Turned Off",
                "Turn on Allow New Pairings in the MacRemote menu on your computer, then try again.",
            ),
        )
        expectNothingSaved(phone)
        expect("questions on the computer", setting.computer.rest("pair"), emptyList<String>())
        setting.computer.tell("pairing on")
        phone.session.retryNow()
        phone.comparesCode(setting.computer)
        setting.computer.tell("y")
        phone.untilConnected()
    }

    private suspend fun busy(setting: Setting, phone: Phone) {
        phone.session.pair(setting.found)
        phone.comparesCode(setting.computer)
        Phone.open().use { second ->
            second.session.pair(setting.found)
            second.expectFailure(
                Failure(
                    "Computer Is Busy",
                    "The computer is already pairing with another device. Try again in a moment.",
                ),
            )
        }
        setting.computer.tell("y")
        phone.untilConnected()
    }

    private suspend fun tooOften(setting: Setting, phone: Phone) {
        repeat(5) {
            phone.session.pair(setting.found)
            phone.comparesCode(setting.computer)
            phone.session.cancelPairing()
            setting.computer.next("pair over")
        }
        phone.session.pair(setting.found)
        phone.expectFailure(Failure("Too Many Attempts", "Wait a minute before trying to pair again."))
    }

    private suspend fun removed(setting: Setting, phone: Phone) {
        val computer = setting.computer
        setting.pair(phone)
        val credential = phone.store.computers.single().credential
        computer.tell("remove 1")
        phone.expectFailure(
            Failure(
                "Pair Again with ${computer.name}",
                "${computer.name} no longer recognizes this phone. It may have been removed on the computer.",
                needsPairing = true,
            ),
        )
        phone.session.pairAgain()
        phone.comparesCode(computer)
        computer.tell("y")
        phone.untilConnected()
        expect("a new key", phone.store.computers.single().credential.contentEquals(credential), false)
        setting.expectWorks(phone)
    }

    private suspend fun forgets(setting: Setting, phone: Phone) {
        setting.pair(phone)
        phone.session.forget(setting.computer.id)
        expect("after forgetting", phone.state.phase, Phase.Idle)
        expectNothingSaved(phone)
        setting.untilPhones(PAIRED)
        expect("a tap was sent", phone.session.perform(Command.Navigation(NavigationAction.UP)), false)
        setting.computer.expectNoAction()
    }

    private suspend fun pairingInterrupted(setting: Setting, phone: Phone) {
        phone.session.pair(setting.found)
        phone.comparesCode(setting.computer)
        setting.road.drop()
        phone.expectFailure(
            Failure(
                "Pairing Didn’t Finish",
                "The connection to the computer closed. Make sure MacRemote Companion is running, then try again.",
            ),
        )
        setting.computer.next("pair over")

        phone.session.retryNow()
        phone.comparesCode(setting.computer)
        phone.session.setForeground(false)
        phone.expectFailure(
            Failure("Pairing Interrupted", "Pairing stopped when MacRemote moved to the background. Try again."),
        )
        setting.computer.next("pair over")
        expectNothingSaved(phone)
    }

    private fun expectNothingSaved(phone: Phone) {
        expect("saved computers", phone.store.computers, emptyList<Any>())
        expect("the selected computer", phone.store.selectedID, null)
    }

    // MARK: - A bad connection

    private suspend fun noAnswer(setting: Setting, phone: Phone) {
        setting.road.losesAnswers = true
        phone.session.pair(setting.found)
        phone.expectFailure(
            Failure(
                "No Response from Your Computer",
                "The computer didn’t respond. Make sure MacRemote Companion is running and allowed in the " +
                    "computer’s firewall, then try again.",
            ),
            limit = 12.seconds,
        )
        expectNothingSaved(phone)
    }

    private suspend fun silent(setting: Setting, phone: Phone) {
        setting.pair(phone)
        setting.road.losesAnswers = true
        phone.untilDisconnected(14.seconds)
        setting.road.losesAnswers = false
        // The try that fell into the silence takes up to 10 s to end.
        phone.untilConnected(14.seconds)
        setting.expectWorks(phone)
    }

    private suspend fun unreachable(setting: Setting, phone: Phone) {
        setting.pair(phone)
        setting.road.block()
        // From here on the phone shows “Can’t Reach”.
        phone.until("four tries", 20.seconds) { it.reconnectAttempts >= 4 }
        expect("controls", phone.state.controlsEnabled, false)
        val before = phone.feedback()
        expect("a tap was sent", phone.session.perform(Command.Navigation(NavigationAction.RIGHT)), false)
        setting.road.unblock()
        phone.untilConnected(20.seconds)
        expect("feedback for a tap without a connection", phone.feedback(), before + Haptic.ERROR)
        setting.expectWorks(phone)
        setting.computer.expectNoAction()
    }

    private suspend fun noTapTwice(setting: Setting, phone: Phone) {
        val computer = setting.computer
        setting.pair(phone)

        // The computer gets a tap, but its answer never arrives.
        setting.road.losesAnswers = true
        expect("a tap was sent", phone.session.perform(Command.Navigation(NavigationAction.RIGHT)), true)
        expect("the tap", computer.nextAction(), if (kind == Kind.MAC) "navigation right" else "input +Right -Right")
        setting.road.drop()
        setting.road.losesAnswers = false
        phone.untilDisconnected()
        // Taps without a connection are gone.
        expect("a tap was sent", phone.session.perform(Command.Navigation(NavigationAction.LEFT)), false)
        expect("text was sent", phone.session.send(Command.Text("later")), false)
        phone.untilConnected()
        setting.expectWorks(phone)

        // A tap that gets lost on the way stays lost.
        setting.road.losesCommands = true
        phone.session.perform(Command.Navigation(NavigationAction.DOWN))
        setting.road.drop()
        setting.road.losesCommands = false
        phone.untilDisconnected()
        phone.untilConnected()
        setting.expectWorks(phone)
        computer.expectNoAction()
    }

    // MARK: - A Mac that misbehaves

    private suspend fun wrongConfirmation(setting: Setting, phone: Phone) {
        setting.computer.tell("wrong confirmation")
        phone.session.pair(setting.found)
        phone.comparesCode(setting.computer)
        setting.computer.tell("y")
        phone.expectFailure(NOT_VERIFIED)
        expectNothingSaved(phone)
        expectHeard(setting.computer, "pair.request", "pair.reveal")
    }

    private suspend fun wrongProof(setting: Setting, phone: Phone) = refusesSignIn(setting, phone, "wrong proof", NOT_VERIFIED)

    private suspend fun wrongComputer(setting: Setting, phone: Phone) = refusesSignIn(
        setting, phone, "wrong id",
        Failure(
            "A Different Computer Answered",
            "The computer at this address isn’t the one you paired with. Choose your computer again from the list.",
        ),
    )

    private suspend fun refusesSignIn(setting: Setting, phone: Phone, misbehavior: String, failure: Failure) {
        val computer = setting.computer
        setting.pair(phone)
        val saved = phone.store.computers.single()
        setting.leaveAndReturn(phone) {
            computer.heard()
            computer.tell(misbehavior)
        }
        phone.expectFailure(failure)
        expectHeard(computer, "auth.hello")
        expect("the saved name", phone.store.computers.single().name, saved.name)

        // It was only this once.
        phone.session.retryNow()
        phone.untilConnected()
        setting.expectWorks(phone)
    }

    /** Checks that the phone hung up after these messages, without another word. */
    private suspend fun expectHeard(computer: Computer, vararg messages: String) {
        computer.next("closed")
        computer.expectNoAction()
        expect("what the phone said", computer.heard(), messages.toList())
    }

    private suspend fun brokenFrames(setting: Setting, phone: Phone) {
        setting.pair(phone)
        for (frame in listOf("repeat frame", "damaged frame", "oversized frame")) {
            setting.computer.heard()
            setting.computer.tell(frame)
            phone.untilDisconnected(2.seconds)
            phone.untilConnected()
            expect("signing in after a $frame", setting.computer.heard(), listOf("auth.hello", "auth.response"))
            setting.expectWorks(phone)
        }
    }

    private suspend fun unusualMessages(setting: Setting, phone: Phone) {
        setting.pair(phone)
        val status = phone.until("a status") { it.status != null }.status
        setting.computer.heard()
        setting.computer.tell("large frame")
        setting.computer.tell("unknown event")
        // Its answer comes after all of that.
        phone.session.perform(Command.SetVolume(0.75))
        expect("the command", setting.computer.nextAction(), "volume set 0.75")
        phone.until("the new volume") { it.status?.volume == 0.75 }
        expect("the status", phone.state.status, status?.copy(volume = 0.75))
        expect("messages for the person", phone.state.commandError, null)
        expect("signing in again", setting.computer.heard(), emptyList<String>())
    }

    private suspend fun refusals(setting: Setting, phone: Phone) {
        val computer = setting.computer
        setting.pair(phone)

        phone.session.perform(Command.LaunchApp("com.example.missing"))
        expectMessage(phone, ErrorCode.UNSUPPORTED, "That app isn’t available on this Mac.")
        phone.session.dismissCommandError()
        expect("after OK", phone.state.commandError, null)

        computer.tell("permission off")
        phone.until("the new status") { it.status?.inputPermissionGranted == false }
        // Moves have no answer, unless they fail.
        phone.session.send(Command.PointerMove(1.0, 1.0))
        expectMessage(
            phone, ErrorCode.PERMISSION_REQUIRED,
            "On your Mac, allow MacRemote Companion in System Settings → Privacy & Security → Accessibility.",
        )
        phone.session.dismissCommandError()

        computer.tell("volume fixed")
        phone.until("the new status") { it.status?.canControlVolume == false && it.status?.volume == null }
        phone.session.perform(Command.VolumeUp)
        expectMessage(
            phone, ErrorCode.UNSUPPORTED,
            "The current output (Stand-in Speakers) doesn’t allow volume control from the Mac. Use your TV or speaker remote.",
        )
        phone.session.dismissCommandError()

        // The same one again within 20 s only vibrates.
        val warnings = phone.feedback().count { it == Haptic.WARNING }
        computer.rest(Computer.ACTION)
        phone.session.perform(Command.VolumeUp)
        expect("the command", computer.nextAction(), "volume up")
        // The new status comes after the answer.
        computer.tell("permission on")
        phone.until("the new status") { it.status?.inputPermissionGranted == true }
        expect("warnings", phone.feedback().count { it == Haptic.WARNING }, warnings + 1)
        expect("the message", phone.state.commandError, null)
    }

    private suspend fun expectMessage(phone: Phone, code: ErrorCode, message: String) {
        expect("the message", phone.until("a message") { it.commandError != null }.commandError, ErrorInfo(code, message))
    }

    private companion object {
        /** How the computer lists the phone when it's gone. */
        const val PAIRED = Phone.NAME

        val NOT_VERIFIED = Failure(
            "Couldn’t Verify Your Computer",
            "The secure connection couldn’t be confirmed. Try again, and pair again if this keeps happening.",
        )

        const val TEXT = "Grüße 1 < 2 “ok” 👍🏽\n\"second\" \\ line /\t👨‍👩‍👧"

        /** Every kind of command and what a Mac gets. Leaves the volume at 0.25 and the sound off. */
        val macActions: List<Pair<Command, String>> =
            NavigationAction.entries.map { Command.Navigation(it) to "navigation ${it.wire}" } +
                MediaAction.entries.map { Command.Media(it) to "media ${it.wire}" } +
                listOf(
                    Command.VolumeUp to "volume up",
                    Command.VolumeDown to "volume down",
                    Command.SetVolume(0.25) to "volume set 0.25",
                    Command.ToggleMute to "volume toggleMute",
                    Command.PointerMove(10.5, -20.0) to "move 10.5 -20.0",
                    Command.PointerClick(MouseButton.LEFT) to "click left 1",
                    Command.PointerClick(MouseButton.LEFT, 2) to "click left 2",
                    Command.PointerClick(MouseButton.LEFT, 3) to "click left 3",
                    Command.PointerClick(MouseButton.RIGHT) to "click right 1",
                    Command.PointerButton(MouseButton.LEFT, true) to "button left down",
                    Command.PointerButton(MouseButton.LEFT, false) to "button left up",
                    Command.Scroll(-3.0, 100.25) to "scroll -3.0 100.25",
                    Command.Text(TEXT) to "text ${Base64.getEncoder().encodeToString(TEXT.toByteArray())}",
                    Command.LaunchApp("com.apple.TV") to "launch com.apple.TV",
                    Command.System(SystemAction.SLEEP) to "system sleep",
                    Command.System(SystemAction.DISPLAY_SLEEP) to "system displaySleep",
                )

        /** The same for a PC, from table 1 of the pilot's specification. */
        val windowsActions: List<Pair<Command, String>> = listOf(
            Command.Navigation(NavigationAction.UP) to "input +Up -Up",
            Command.Navigation(NavigationAction.DOWN) to "input +Down -Down",
            Command.Navigation(NavigationAction.LEFT) to "input +Left -Left",
            Command.Navigation(NavigationAction.RIGHT) to "input +Right -Right",
            Command.Navigation(NavigationAction.SELECT) to "input +Enter -Enter",
            Command.Navigation(NavigationAction.BACK) to "input +Alt +Left -Left -Alt",
            Command.Navigation(NavigationAction.HOME) to "input +Windows -Windows",
            Command.Navigation(NavigationAction.ESCAPE) to "input +Escape -Escape",
            Command.Media(MediaAction.PLAY_PAUSE) to "input +PlayPause -PlayPause",
            Command.Media(MediaAction.NEXT) to "input +NextTrack -NextTrack",
            Command.Media(MediaAction.PREVIOUS) to "input +PreviousTrack -PreviousTrack",
            Command.Media(MediaAction.SEEK_FORWARD) to "input +Right -Right",
            Command.Media(MediaAction.SEEK_BACKWARD) to "input +Left -Left",
            Command.VolumeUp to "volume 0.5625",
            Command.VolumeDown to "volume 0.5",
            Command.SetVolume(0.25) to "volume 0.25",
            Command.ToggleMute to "muted true",
            Command.PointerMove(10.0, -20.0) to "input pointer:970,520",
            Command.PointerClick(MouseButton.LEFT) to "input +LeftButton -LeftButton",
            Command.PointerClick(MouseButton.RIGHT) to "input +RightButton -RightButton",
            Command.PointerButton(MouseButton.LEFT, true) to "input +LeftButton",
            Command.PointerButton(MouseButton.LEFT, false) to "input -LeftButton",
            Command.Scroll(0.0, 100.0) to "input wheel:120,0",
            Command.Text("Grüße 👋\n") to "input typed:8 +Enter -Enter",
            Command.PressKey(Key.C, listOf(KeyModifier.COMMAND)) to "input +Ctrl +C -C -Ctrl",
            Command.PressKey(Key.TAB, listOf(KeyModifier.COMMAND)) to "input +Alt +Tab -Tab -Alt",
            Command.PressKey(Key.DELETE) to "input +Backspace -Backspace",
        )
    }
}
