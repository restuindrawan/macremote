package dev.restubuilds.macremote.screen

import dev.restubuilds.macremote.protocol.Command
import dev.restubuilds.macremote.protocol.ComputerStatus
import dev.restubuilds.macremote.protocol.Key
import dev.restubuilds.macremote.protocol.KeyModifier
import dev.restubuilds.macremote.protocol.MediaAction
import dev.restubuilds.macremote.protocol.MouseButton
import dev.restubuilds.macremote.protocol.NavigationAction
import dev.restubuilds.macremote.protocol.ProtocolLimits
import dev.restubuilds.macremote.remote.Haptic
import dev.restubuilds.macremote.remote.Remote
import dev.restubuilds.macremote.remote.RemoteState
import java.text.BreakIterator
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot

/** A button that sends one command. The [label] is also what TalkBack says. */
interface CommandButton {
    val label: String
    val command: Command
    val haptic: Haptic

    /** Keeps sending while it's held. */
    val repeats: Boolean
}

fun Remote.press(button: CommandButton) = perform(button.command, button.haptic)

enum class NavigateButton(
    override val label: String,
    action: NavigationAction,
    override val haptic: Haptic = Haptic.TAP,
    override val repeats: Boolean = false,
) : CommandButton {
    UP("Up", NavigationAction.UP, repeats = true),
    RIGHT("Right", NavigationAction.RIGHT, repeats = true),
    DOWN("Down", NavigationAction.DOWN, repeats = true),
    LEFT("Left", NavigationAction.LEFT, repeats = true),

    /** Shows `OK`. */
    SELECT("Select", NavigationAction.SELECT, Haptic.PRESS),
    BACK("Back", NavigationAction.BACK),
    HOME("Home", NavigationAction.HOME),
    ESCAPE("Esc", NavigationAction.ESCAPE),
    ;

    override val command = Command.Navigation(action)
}

/** The part of the direction pad's ring without the OK button. */
const val RING_INNER_RATIO = 0.44

/** The arrow at a point of the ring, measured from the centre. Null in the gaps and outside. */
fun arrowAt(x: Double, y: Double, radius: Double): NavigateButton? {
    if (hypot(x, y) !in radius * RING_INNER_RATIO..radius) return null
    val degrees = atan2(y, x) * 180 / PI
    return when {
        abs(degrees) <= 44 -> NavigateButton.RIGHT
        abs(degrees) >= 136 -> NavigateButton.LEFT
        abs(degrees - 90) <= 44 -> NavigateButton.DOWN
        abs(degrees + 90) <= 44 -> NavigateButton.UP
        else -> null
    }
}

enum class TrackpadButton(override val label: String, button: MouseButton) : CommandButton {
    CLICK("Click", MouseButton.LEFT),
    RIGHT_CLICK("Right Click", MouseButton.RIGHT),
    ;

    override val command = Command.PointerClick(button, 1)
    override val haptic get() = Haptic.TAP
    override val repeats get() = false
}

const val TYPE_LABEL = "Type on Computer"
const val HIDE_KEYBOARD_LABEL = "Hide Keyboard"

enum class MediaButton(
    override val label: String,
    override val command: Command,
    override val haptic: Haptic = Haptic.TAP,
    override val repeats: Boolean = false,
) : CommandButton {
    PREVIOUS("Previous", Command.Media(MediaAction.PREVIOUS)),
    PLAY_PAUSE("Play or Pause", Command.Media(MediaAction.PLAY_PAUSE), Haptic.PRESS),
    NEXT("Next", Command.Media(MediaAction.NEXT)),
    VOLUME_DOWN("Volume Down", Command.VolumeDown, repeats = true),
    VOLUME_UP("Volume Up", Command.VolumeUp, repeats = true),
    MUTE("Mute", Command.ToggleMute),
}

/** Whether slider, volume buttons and Mute are on. */
val RemoteState.canChangeVolume: Boolean get() = controlsEnabled && status?.canControlVolume == true

/** Below a volume that can't be changed. */
val ComputerStatus.volumeNote: String?
    get() = when {
        canControlVolume -> null
        outputDevice == null -> "This computer has no sound output."
        else -> "Use your TV or speaker remote for this output."
    }

enum class KeyButton(
    override val label: String,
    key: Key,
    override val repeats: Boolean = false,
) : CommandButton {
    ESCAPE("Esc", Key.ESCAPE),
    TAB("Tab", Key.TAB),
    SPACE("Space", Key.SPACE, repeats = true),
    ENTER("Enter", Key.RETURN),
    BACKSPACE("Backspace", Key.DELETE, repeats = true),
    FORWARD_DELETE("Fwd Delete", Key.FORWARD_DELETE, repeats = true),
    PAGE_UP("Page Up", Key.PAGE_UP, repeats = true),
    PAGE_DOWN("Page Down", Key.PAGE_DOWN, repeats = true),
    LEFT("Left", Key.LEFT, repeats = true),
    UP("Up", Key.UP, repeats = true),
    DOWN("Down", Key.DOWN, repeats = true),
    RIGHT("Right", Key.RIGHT, repeats = true),
    ;

    override val command = Command.PressKey(key)
    override val haptic get() = if (repeats) Haptic.TICK else Haptic.TAP
}

/** The keys of a shortcut as shown and as TalkBack says them. */
data class KeyHint(val shown: String, val spoken: String)

enum class Shortcut(
    override val label: String,
    key: Key,
    modifiers: List<KeyModifier>,
    private val mac: KeyHint,
    private val windows: KeyHint,
) : CommandButton {
    SEARCH("Search", Key.SPACE, listOf(KeyModifier.COMMAND), KeyHint("⌘ Space", "Command Space"), KeyHint("Win S", "Windows S")),
    SWITCH_APP("Switch App", Key.TAB, listOf(KeyModifier.COMMAND), KeyHint("⌘ Tab", "Command Tab"), KeyHint("Alt Tab", "Alt Tab")),
    FULL_SCREEN(
        "Full Screen", Key.F, listOf(KeyModifier.CONTROL, KeyModifier.COMMAND),
        KeyHint("⌃⌘F", "Control Command F"), KeyHint("F11", "F11"),
    ),
    VIDEO_FULL_SCREEN("Video Full Screen", Key.F, emptyList(), KeyHint("F", "F"), KeyHint("F", "F")),
    FIND("Find", Key.F, listOf(KeyModifier.COMMAND), KeyHint("⌘F", "Command F"), KeyHint("Ctrl F", "Control F")),
    ADDRESS_BAR("Address Bar", Key.L, listOf(KeyModifier.COMMAND), KeyHint("⌘L", "Command L"), KeyHint("Ctrl L", "Control L")),
    NEW_TAB("New Tab", Key.T, listOf(KeyModifier.COMMAND), KeyHint("⌘T", "Command T"), KeyHint("Ctrl T", "Control T")),
    CLOSE_TAB("Close Tab", Key.W, listOf(KeyModifier.COMMAND), KeyHint("⌘W", "Command W"), KeyHint("Ctrl W", "Control W")),
    RELOAD("Reload", Key.R, listOf(KeyModifier.COMMAND), KeyHint("⌘R", "Command R"), KeyHint("Ctrl R", "Control R")),
    QUIT_APP("Quit App", Key.Q, listOf(KeyModifier.COMMAND), KeyHint("⌘Q", "Command Q"), KeyHint("Alt F4", "Alt F4")),
    ;

    override val command = Command.PressKey(key, modifiers)

    /** Quit App: once it was confirmed. */
    override val haptic get() = if (needsConfirmation) Haptic.PRESS else Haptic.TAP
    override val repeats get() = false
    val needsConfirmation: Boolean get() = this == QUIT_APP

    fun hint(status: ComputerStatus?) = if (status?.isWindows == true) windows else mac
}

/** The question before Quit App. Nothing is sent until it's answered with yes. */
object QuitQuestion {
    const val TITLE = "Quit the frontmost app?"
    const val TEXT = "Unsaved changes in that app may be lost."
}

/** As much of [text] as fits into one message, without cutting a character in two. */
fun sendableText(text: String): String {
    val max = ProtocolLimits.MAX_TEXT_LENGTH
    if (text.length <= max) return text
    val characters = BreakIterator.getCharacterInstance().apply { setText(text) }
    return text.substring(0, if (characters.isBoundary(max)) max else characters.preceding(max))
}

/** Sends a finished text. False when it wasn't sent, so that it can stay in the field. */
fun Remote.sendText(text: String, pressEnter: Boolean): Boolean {
    val sendable = sendableText(text)
    if (sendable.isEmpty() || !perform(Command.Text(sendable), Haptic.PRESS)) return false
    if (pressEnter) send(Command.PressKey(Key.RETURN))
    return true
}
