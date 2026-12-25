package dev.restubuilds.macremote.screen

import dev.restubuilds.macremote.remote.Phase
import dev.restubuilds.macremote.remote.RemoteState

/** Shown instead of the tabs when the controls can't be used. */
data class Replacement(
    val kind: Kind,
    val title: String,
    val text: String,
    /** The first one stands out when [Button.isMain]. */
    val buttons: List<Button>,
) {
    enum class Kind { NOTHING_PAIRED, SEARCHING, UNREACHABLE, PAIRING, FAILED }

    enum class Button(val label: String, val isMain: Boolean = false) {
        PAIR("Pair a Computer", isMain = true),
        TRY_AGAIN("Try Again", isMain = true),
        PAIR_AGAIN("Pair Again", isMain = true),
        SHOW_CODE("Show Code"),
        CHOOSE_ANOTHER("Choose Another Computer"),
    }
}

/** Failed tries before the controls give way to an explanation. */
const val TRIES_BEFORE_UNREACHABLE = 4

/** What replaces the tabs, or null when they are shown. Shown doesn't mean switched on. */
val RemoteState.replacement: Replacement?
    get() {
        val name = computerName ?: selected?.name ?: "Your Computer"
        return when (val phase = phase) {
            Phase.Connected, Phase.Connecting -> null
            Phase.Reconnecting -> if (reconnectAttempts < TRIES_BEFORE_UNREACHABLE) null else Replacement(
                Replacement.Kind.UNREACHABLE,
                "Can’t Reach $name",
                "Check that your computer is awake and on the same Wi-Fi network.",
                listOf(Replacement.Button.TRY_AGAIN, Replacement.Button.CHOOSE_ANOTHER),
            )
            Phase.Idle -> Replacement(
                Replacement.Kind.NOTHING_PAIRED,
                "No Computer Paired",
                "Open MacRemote Companion on your computer to get started.",
                listOf(Replacement.Button.PAIR),
            )
            // A quick reconnect after coming back to the app changes nothing on the screen.
            Phase.Searching -> if (isRecovering) null else Replacement(
                Replacement.Kind.SEARCHING,
                "Looking for $name",
                "Open MacRemote Companion on the same Wi-Fi network.",
                listOf(Replacement.Button.CHOOSE_ANOTHER),
            )
            is Phase.Pairing -> Replacement(
                Replacement.Kind.PAIRING,
                "Pairing with $name",
                COMPARE_CODES,
                listOf(Replacement.Button.SHOW_CODE),
            )
            is Phase.Failed -> Replacement(
                Replacement.Kind.FAILED,
                phase.failure.title,
                phase.failure.message,
                listOf(phase.failure.button, Replacement.Button.CHOOSE_ANOTHER),
            )
        }
    }

/** The computer being controlled, for the top of every tab. */
val RemoteState.title: String
    get() = status?.computerName ?: computerName ?: selected?.name ?: "MacRemote"

/** The connection in a few words. */
val RemoteState.statusText: String
    get() = when (phase) {
        Phase.Connected -> "Connected"
        Phase.Connecting -> "Connecting…"
        Phase.Reconnecting -> "Reconnecting…"
        Phase.Searching -> "Looking for Computer…"
        is Phase.Pairing -> "Pairing…"
        is Phase.Failed, Phase.Idle -> "Not Connected"
    }

/** The app that gets keys and clicks. MacRemote itself in front says nothing useful. */
private val RemoteState.controlledApp: String?
    get() = status?.frontApp?.takeIf {
        controlsEnabled && status.frontAppID?.startsWith("dev.restubuilds.MacRemote") != true
    }

/** Below the title: the app in front, or the connection. */
val RemoteState.subtitle: String get() = controlledApp ?: statusText

/** The title for TalkBack. */
val RemoteState.spokenTitle: String
    get() = controlledApp?.let { "$title, controlling $it" } ?: "$title, $statusText"

const val SPOKEN_TITLE_HINT = "Shows your computers"
