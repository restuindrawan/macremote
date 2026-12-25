package dev.restubuilds.macremote.protocol

enum class NavigationAction(val wire: String) {
    UP("up"), DOWN("down"), LEFT("left"), RIGHT("right"), SELECT("select"), BACK("back"), HOME("home"), ESCAPE("escape"),
}

enum class MediaAction(val wire: String) {
    PLAY_PAUSE("playPause"), NEXT("next"), PREVIOUS("previous"), SEEK_FORWARD("seekForward"), SEEK_BACKWARD("seekBackward"),
}

enum class MouseButton(val wire: String) { LEFT("left"), RIGHT("right") }

enum class KeyModifier(val wire: String) { COMMAND("command"), OPTION("option"), CONTROL("control"), SHIFT("shift") }

enum class SystemAction(val wire: String) { SLEEP("sleep"), DISPLAY_SLEEP("displaySleep") }

/** Keys the phone can press on the computer. Letters and digits use the ANSI layout position. */
enum class Key(val wire: String) {
    RETURN("return"), DELETE("delete"), FORWARD_DELETE("forwardDelete"), TAB("tab"), ESCAPE("escape"), SPACE("space"),
    UP("up"), DOWN("down"), LEFT("left"), RIGHT("right"),
    PAGE_UP("pageUp"), PAGE_DOWN("pageDown"), HOME("home"), END("end"),
    A("a"), B("b"), C("c"), D("d"), E("e"), F("f"), G("g"), H("h"), I("i"), J("j"), K("k"), L("l"), M("m"),
    N("n"), O("o"), P("p"), Q("q"), R("r"), S("s"), T("t"), U("u"), V("v"), W("w"), X("x"), Y("y"), Z("z"),
    DIGIT_0("0"), DIGIT_1("1"), DIGIT_2("2"), DIGIT_3("3"), DIGIT_4("4"),
    DIGIT_5("5"), DIGIT_6("6"), DIGIT_7("7"), DIGIT_8("8"), DIGIT_9("9"),
    LEFT_BRACKET("["), RIGHT_BRACKET("]"), COMMA(","), PERIOD("."), MINUS("-"), EQUAL("="),
}

/** Every action a computer is willing to run. */
sealed interface Command {
    data class Navigation(val action: NavigationAction) : Command
    data class Media(val action: MediaAction) : Command
    data object VolumeUp : Command
    data object VolumeDown : Command
    data object ToggleMute : Command

    /** Absolute level from 0 to 1. */
    data class SetVolume(val level: Double) : Command
    data class PointerMove(val dx: Double, val dy: Double) : Command
    data class PointerClick(val button: MouseButton, val count: Int = 1) : Command
    data class PointerButton(val button: MouseButton, val isPressed: Boolean) : Command
    data class Scroll(val dx: Double, val dy: Double) : Command
    data class Text(val text: String) : Command {
        // Typed text must never end up in a log.
        override fun toString() = "Text(${text.length} characters)"
    }
    data class PressKey(val key: Key, val modifiers: List<KeyModifier> = emptyList()) : Command {
        override fun toString() = "PressKey"
    }
    data class LaunchApp(val appID: String) : Command
    data class System(val action: SystemAction) : Command
    data object RefreshStatus : Command
    data object Ping : Command

    /** High-frequency commands that get no success response; failures are still reported. */
    val isStreaming: Boolean get() = this is PointerMove || this is Scroll
}

/** The computer's state, sent whenever it changes. */
data class ComputerStatus(
    val computerName: String,
    /** Name of the app in front, which receives keys and clicks. */
    val frontApp: String? = null,
    val frontAppID: String? = null,
    /** Volume from 0 to 1, or null when the output doesn't report it. */
    val volume: Double? = null,
    val isMuted: Boolean = false,
    val canControlVolume: Boolean = false,
    val outputDevice: String? = null,
    val inputPermissionGranted: Boolean = false,
    /** `windows` for a PC. A Mac doesn't send it. */
    val platform: String? = null,
) {
    val isWindows: Boolean get() = platform == "windows"
}

/** Error codes carried in command responses. */
enum class ErrorCode(val wire: String) {
    INVALID_MESSAGE("invalidMessage"), UNSUPPORTED_VERSION("unsupportedVersion"), UNKNOWN_COMMAND("unknownCommand"),
    INVALID_PARAMETERS("invalidParameters"), PERMISSION_REQUIRED("permissionRequired"), UNSUPPORTED("unsupported"),
    FAILED("failed"), RATE_LIMITED("rateLimited"), UNAUTHORIZED("unauthorized"),

    /** Any code this app doesn't know. */
    UNKNOWN("unknown"),
}

data class ErrorInfo(val code: ErrorCode, val message: String)

object ProtocolLimits {
    const val VERSION = 1
    const val DEFAULT_PORT = 47863
    const val SERVICE_TYPE = "_macremote._tcp"
    const val MAX_TEXT_LENGTH = 512
    const val MAX_NAME_LENGTH = 64
}
