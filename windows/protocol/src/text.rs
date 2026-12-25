use unicode_general_category::{GeneralCategory, get_general_category};
use unicode_segmentation::UnicodeSegmentation;

use crate::limits;

/// Length in characters as people see them, which is how Swift counts.
pub(crate) fn length(text: &str) -> usize {
    text.graphemes(true).count()
}

/// Whether the text can be a device, computer or command identifier.
pub fn is_identifier(text: &str) -> bool {
    !text.is_empty() && length(text) <= limits::IDENTIFIER_LENGTH
}

/// Whether the text can be an app identifier: letters, digits, `.`, `-` and `_`.
pub(crate) fn is_app_identifier(text: &str) -> bool {
    is_identifier(text)
        && text
            .chars()
            .all(|c| matches!(c, '.' | '-' | '_') || is_alphanumeric(c))
}

/// A name that is safe to show: no line breaks or invisible characters, 64 characters at most.
pub fn sanitized_name(name: &str, fallback: &str) -> String {
    let visible: String = name
        .graphemes(true)
        .filter(|character| !character.chars().any(is_hidden))
        .collect();
    let trimmed = visible.trim_matches(is_space);
    let limited: String = trimmed.graphemes(true).take(limits::NAME_LENGTH).collect();
    if limited.is_empty() {
        fallback.to_owned()
    } else {
        limited
    }
}

/// Control and format characters, plus the two line breaks that are neither.
fn is_hidden(c: char) -> bool {
    matches!(c, '\u{2028}' | '\u{2029}')
        || matches!(
            get_general_category(c),
            GeneralCategory::Control | GeneralCategory::Format
        )
}

fn is_space(c: char) -> bool {
    c == '\t' || get_general_category(c) == GeneralCategory::SpaceSeparator
}

/// Letters, marks and numbers, like Foundation's `CharacterSet.alphanumerics`.
fn is_alphanumeric(c: char) -> bool {
    use GeneralCategory::*;
    matches!(
        get_general_category(c),
        UppercaseLetter
            | LowercaseLetter
            | TitlecaseLetter
            | ModifierLetter
            | OtherLetter
            | NonspacingMark
            | SpacingMark
            | EnclosingMark
            | DecimalNumber
            | LetterNumber
            | OtherNumber
    )
}
