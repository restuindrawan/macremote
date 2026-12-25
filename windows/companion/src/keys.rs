//! What the phone's keys and buttons mean on Windows.

use macremote_protocol::{Key, KeyModifier, MediaAction, NavigationAction};

use crate::computer::Input;

/// Windows' virtual key codes, as far as phones need them.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
#[repr(u16)]
#[rustfmt::skip]
pub enum VirtualKey {
    Backspace = 0x08,
    Tab = 0x09,
    Enter = 0x0D,
    Shift = 0x10,
    Ctrl = 0x11,
    Alt = 0x12,
    Escape = 0x1B,
    Space = 0x20,
    PageUp = 0x21,
    PageDown = 0x22,
    End = 0x23,
    Home = 0x24,
    Left = 0x25,
    Up = 0x26,
    Right = 0x27,
    Down = 0x28,
    Delete = 0x2E,
    Digit0 = 0x30, Digit1, Digit2, Digit3, Digit4, Digit5, Digit6, Digit7, Digit8, Digit9,
    A = 0x41, B, C, D, E, F, G, H, I, J, K, L, M, N, O, P, Q, R, S, T, U, V, W, X, Y, Z,
    Windows = 0x5B,
    F4 = 0x73,
    F11 = 0x7A,
    NextTrack = 0xB0,
    PreviousTrack = 0xB1,
    PlayPause = 0xB3,
    Equal = 0xBB,
    Comma = 0xBC,
    Minus = 0xBD,
    Period = 0xBE,
    LeftBracket = 0xDB,
    RightBracket = 0xDD,
}

use VirtualKey as V;

impl VirtualKey {
    pub fn code(self) -> u16 {
        self as u16
    }

    /// Whether Windows expects the "extended" mark. Without it these keys count as the ones
    /// on the number pad, which act differently with Shift or Num Lock.
    pub fn is_extended(self) -> bool {
        matches!(
            self,
            V::PageUp
                | V::PageDown
                | V::End
                | V::Home
                | V::Left
                | V::Up
                | V::Right
                | V::Down
                | V::Delete
                | V::Windows
                | V::NextTrack
                | V::PreviousTrack
                | V::PlayPause
        )
    }
}

/// Closes the window in front, which quits most apps.
pub const QUIT_APP: [VirtualKey; 2] = [V::Alt, V::F4];

/// Presses the keys in this order and releases them the other way round.
pub fn press(keys: &[VirtualKey]) -> Vec<Input> {
    let down = keys.iter().map(|&key| Input::Key { key, down: true });
    let up = keys
        .iter()
        .rev()
        .map(|&key| Input::Key { key, down: false });
    down.chain(up).collect()
}

/// Text as characters. Line breaks press Enter and tabs press Tab, as apps expect.
pub fn typing(text: &str) -> Vec<Input> {
    let mut input = Vec::new();
    let mut previous = '\0';
    for character in text.chars() {
        match character {
            // Windows ends lines with both, which is still one line break.
            '\n' if previous == '\r' => {}
            '\n' | '\r' => input.extend(press(&[V::Enter])),
            '\t' => input.extend(press(&[V::Tab])),
            _ => {
                for &mut unit in character.encode_utf16(&mut [0; 2]) {
                    input.push(Input::Character { unit, down: true });
                    input.push(Input::Character { unit, down: false });
                }
            }
        }
        previous = character;
    }
    input
}

pub fn navigation(action: NavigationAction) -> &'static [VirtualKey] {
    match action {
        NavigationAction::Up => &[V::Up],
        NavigationAction::Down => &[V::Down],
        NavigationAction::Left => &[V::Left],
        NavigationAction::Right => &[V::Right],
        NavigationAction::Select => &[V::Enter],
        NavigationAction::Escape => &[V::Escape],
        // Back in browsers, Explorer and most apps.
        NavigationAction::Back => &[V::Alt, V::Left],
        // Opens Start, and closes it when pressed again.
        NavigationAction::Home => &[V::Windows],
    }
}

pub fn media(action: MediaAction) -> &'static [VirtualKey] {
    match action {
        MediaAction::PlayPause => &[V::PlayPause],
        MediaAction::Next => &[V::NextTrack],
        MediaAction::Previous => &[V::PreviousTrack],
        MediaAction::SeekForward => &[V::Right],
        MediaAction::SeekBackward => &[V::Left],
    }
}

/// The Windows shortcut for one from the phone's Mac keyboard.
pub fn shortcut(key: Key, modifiers: &[KeyModifier]) -> Vec<VirtualKey> {
    use KeyModifier::{Command, Control, Option, Shift};
    let only = |wanted: &[KeyModifier]| {
        modifiers.len() == wanted.len() && wanted.iter().all(|item| modifiers.contains(item))
    };

    // Shortcuts that mean the same with other keys.
    match key {
        Key::Space if only(&[Command]) => return vec![V::Windows, V::S],
        Key::Tab if only(&[Command]) => return vec![V::Alt, V::Tab],
        Key::Q if only(&[Command]) => return QUIT_APP.to_vec(),
        Key::F if only(&[Command, Control]) => return vec![V::F11],
        _ => {}
    }

    let mut keys = Vec::new();
    if modifiers.contains(&Command) || modifiers.contains(&Control) {
        keys.push(V::Ctrl);
    }
    if modifiers.contains(&Option) {
        keys.push(V::Alt);
    }
    if modifiers.contains(&Shift) {
        keys.push(V::Shift);
    }
    keys.push(single(key));
    keys
}

fn single(key: Key) -> VirtualKey {
    match key {
        Key::Return => V::Enter,
        Key::Delete => V::Backspace,
        Key::ForwardDelete => V::Delete,
        Key::Tab => V::Tab,
        Key::Escape => V::Escape,
        Key::Space => V::Space,
        Key::Up => V::Up,
        Key::Down => V::Down,
        Key::Left => V::Left,
        Key::Right => V::Right,
        Key::PageUp => V::PageUp,
        Key::PageDown => V::PageDown,
        Key::Home => V::Home,
        Key::End => V::End,
        Key::A => V::A,
        Key::B => V::B,
        Key::C => V::C,
        Key::D => V::D,
        Key::E => V::E,
        Key::F => V::F,
        Key::G => V::G,
        Key::H => V::H,
        Key::I => V::I,
        Key::J => V::J,
        Key::K => V::K,
        Key::L => V::L,
        Key::M => V::M,
        Key::N => V::N,
        Key::O => V::O,
        Key::P => V::P,
        Key::Q => V::Q,
        Key::R => V::R,
        Key::S => V::S,
        Key::T => V::T,
        Key::U => V::U,
        Key::V => V::V,
        Key::W => V::W,
        Key::X => V::X,
        Key::Y => V::Y,
        Key::Z => V::Z,
        Key::Digit0 => V::Digit0,
        Key::Digit1 => V::Digit1,
        Key::Digit2 => V::Digit2,
        Key::Digit3 => V::Digit3,
        Key::Digit4 => V::Digit4,
        Key::Digit5 => V::Digit5,
        Key::Digit6 => V::Digit6,
        Key::Digit7 => V::Digit7,
        Key::Digit8 => V::Digit8,
        Key::Digit9 => V::Digit9,
        Key::LeftBracket => V::LeftBracket,
        Key::RightBracket => V::RightBracket,
        Key::Comma => V::Comma,
        Key::Period => V::Period,
        Key::Minus => V::Minus,
        Key::Equal => V::Equal,
    }
}

#[cfg(test)]
mod tests {
    use macremote_protocol::KeyModifier::{Command, Control, Option, Shift};

    use super::*;

    #[test]
    fn letters_and_digits_have_the_codes_windows_expects() {
        assert_eq!(V::A.code(), u16::from(b'A'));
        assert_eq!(V::Z.code(), u16::from(b'Z'));
        assert_eq!(V::Digit0.code(), u16::from(b'0'));
        assert_eq!(V::Digit9.code(), u16::from(b'9'));
    }

    #[test]
    fn letters_and_digits_stay_what_they_are() {
        for &key in Key::ALL {
            let mut name = key.name().chars();
            if let (Some(letter), None) = (name.next(), name.next())
                && letter.is_ascii_alphanumeric()
            {
                let code = letter.to_ascii_uppercase() as u16;
                assert_eq!(single(key).code(), code, "{key:?}");
            }
        }
    }

    #[test]
    fn mac_shortcuts_become_windows_shortcuts() {
        let cases: [(Key, &[KeyModifier], &[VirtualKey]); 12] = [
            (Key::C, &[Command], &[V::Ctrl, V::C]),
            (Key::Digit1, &[Command], &[V::Ctrl, V::Digit1]),
            (Key::C, &[Control], &[V::Ctrl, V::C]),
            (Key::T, &[Shift, Command], &[V::Ctrl, V::Shift, V::T]),
            (Key::C, &[Control, Command], &[V::Ctrl, V::C]),
            (Key::Left, &[Option], &[V::Alt, V::Left]),
            (Key::Space, &[Command], &[V::Windows, V::S]),
            (Key::Tab, &[Command], &[V::Alt, V::Tab]),
            (Key::Q, &[Command], &[V::Alt, V::F4]),
            (Key::F, &[Control, Command], &[V::F11]),
            (Key::F, &[Command, Control], &[V::F11]),
            (Key::F, &[], &[V::F]),
        ];
        for (key, modifiers, expected) in cases {
            assert_eq!(shortcut(key, modifiers), expected, "{modifiers:?} {key:?}");
        }
    }

    #[test]
    fn the_remote_presses_what_its_buttons_say() {
        use NavigationAction as N;
        for (action, keys) in [
            (N::Up, &[V::Up][..]),
            (N::Down, &[V::Down]),
            (N::Left, &[V::Left]),
            (N::Right, &[V::Right]),
            (N::Select, &[V::Enter]),
            (N::Escape, &[V::Escape]),
            (N::Back, &[V::Alt, V::Left]),
            (N::Home, &[V::Windows]),
        ] {
            assert_eq!(navigation(action), keys, "{action:?}");
        }
    }

    #[test]
    fn every_key_goes_up_again_in_reverse_order() {
        let down = |key| Input::Key { key, down: true };
        let up = |key| Input::Key { key, down: false };
        assert_eq!(
            press(&[V::Ctrl, V::Shift, V::T]),
            [
                down(V::Ctrl),
                down(V::Shift),
                down(V::T),
                up(V::T),
                up(V::Shift),
                up(V::Ctrl)
            ]
        );
    }

    #[test]
    fn typing_keeps_every_character() {
        let units: Vec<u16> = typing("Grüße 👍🏽")
            .into_iter()
            .filter_map(|input| match input {
                Input::Character { unit, down: true } => Some(unit),
                Input::Character { down: false, .. } => None,
                other => panic!("unexpected {other:?}"),
            })
            .collect();
        assert_eq!(String::from_utf16(&units).unwrap(), "Grüße 👍🏽");
    }

    #[test]
    fn line_breaks_and_tabs_press_keys() {
        let keys = |text| -> Vec<_> {
            typing(text)
                .into_iter()
                .filter_map(|input| match input {
                    Input::Key { key, down: true } => Some(key),
                    _ => None,
                })
                .collect()
        };
        assert_eq!(keys("a\nb"), [V::Enter]);
        assert_eq!(keys("a\r\nb"), [V::Enter]);
        assert_eq!(keys("a\r\n\r\nb"), [V::Enter, V::Enter]);
        assert_eq!(keys("a\n\nb\tc"), [V::Enter, V::Enter, V::Tab]);
    }
}
