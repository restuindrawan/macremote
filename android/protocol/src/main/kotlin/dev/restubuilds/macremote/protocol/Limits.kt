package dev.restubuilds.macremote.protocol

import java.text.BreakIterator
import java.util.Locale

internal const val MAX_FRAME_BYTES = 1024 * 1024
internal const val MAX_HANDSHAKE_BYTES = 4 * 1024
internal const val MAX_IDENTIFIER_LENGTH = 128
internal const val KEY_LENGTH = 32

private const val MAX_POINTER_DELTA = 2_000.0
private const val MAX_CLICK_COUNT = 3
private const val MAX_MODIFIERS = 4

/** The checks the computer makes. A command that doesn't pass isn't worth sending. */
internal fun Command.isAcceptable(): Boolean = when (this) {
    is Command.PointerMove -> isDelta(dx) && isDelta(dy)
    is Command.Scroll -> isDelta(dx) && isDelta(dy)
    is Command.PointerClick -> count in 1..MAX_CLICK_COUNT
    is Command.SetVolume -> level in 0.0..1.0
    is Command.Text -> text.isNotEmpty() && characters(text).count() <= ProtocolLimits.MAX_TEXT_LENGTH
    is Command.PressKey -> modifiers.size <= MAX_MODIFIERS && modifiers.toSet().size == modifiers.size
    is Command.LaunchApp -> appID.isNotEmpty() && appID.codePointCount(0, appID.length) <= MAX_IDENTIFIER_LENGTH &&
        appID.all { it.isLetterOrDigit() || it in ".-_" }
    else -> true
}

private fun isDelta(value: Double) = value in -MAX_POINTER_DELTA..MAX_POINTER_DELTA

/**
 * A name from the other side, ready to show: one line, nothing invisible, at most 64 characters.
 * Whole characters are dropped or kept, so an emoji is never cut in half.
 */
internal fun cleanName(name: String, fallback: String): String =
    characters(name)
        .filter { character -> character.codePoints().noneMatch(::isInvisible) }
        .joinToString("")
        .trim { it == '\t' || it.category == CharCategory.SPACE_SEPARATOR }
        .let { characters(it).take(ProtocolLimits.MAX_NAME_LENGTH).joinToString("") }
        .ifEmpty { fallback }

private fun isInvisible(codePoint: Int): Boolean = when (Character.getType(codePoint).toByte()) {
    Character.CONTROL, Character.FORMAT, Character.LINE_SEPARATOR, Character.PARAGRAPH_SEPARATOR -> true
    else -> false
}

/** What a person sees as single characters. */
internal fun characters(text: String): Sequence<String> = sequence {
    val boundaries = BreakIterator.getCharacterInstance(Locale.ROOT).apply { setText(text) }
    var start = boundaries.first()
    var end = boundaries.next()
    while (end != BreakIterator.DONE) {
        yield(text.substring(start, end))
        start = end
        end = boundaries.next()
    }
}
