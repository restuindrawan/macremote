use serde_json::{Value, json};

use crate::{
    ProtocolError,
    json::{self, Object},
    limits, text,
};

wire_names! {
    NavigationAction {
        Up = "up",
        Down = "down",
        Left = "left",
        Right = "right",
        Select = "select",
        Back = "back",
        Home = "home",
        Escape = "escape",
    }
}

wire_names! {
    MediaAction {
        PlayPause = "playPause",
        Next = "next",
        Previous = "previous",
        SeekForward = "seekForward",
        SeekBackward = "seekBackward",
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum VolumeAction {
    Up,
    Down,
    ToggleMute,
    /// Level from 0 to 1.
    Set(f64),
}

wire_names! {
    MouseButton {
        Left = "left",
        Right = "right",
    }
}

wire_names! {
    /// Modifier keys, named as on the phone's Mac keyboard.
    KeyModifier {
        Command = "command",
        Option = "option",
        Control = "control",
        Shift = "shift",
    }
}

wire_names! {
    SystemAction {
        Sleep = "sleep",
        DisplaySleep = "displaySleep",
    }
}

wire_names! {
    /// Keys a phone can press.
    Key {
        Return = "return",
        /// Removes the character before the cursor.
        Delete = "delete",
        /// Removes the character after the cursor.
        ForwardDelete = "forwardDelete",
        Tab = "tab",
        Escape = "escape",
        Space = "space",
        Up = "up",
        Down = "down",
        Left = "left",
        Right = "right",
        PageUp = "pageUp",
        PageDown = "pageDown",
        Home = "home",
        End = "end",
        A = "a", B = "b", C = "c", D = "d", E = "e", F = "f", G = "g", H = "h", I = "i",
        J = "j", K = "k", L = "l", M = "m", N = "n", O = "o", P = "p", Q = "q", R = "r",
        S = "s", T = "t", U = "u", V = "v", W = "w", X = "x", Y = "y", Z = "z",
        Digit0 = "0", Digit1 = "1", Digit2 = "2", Digit3 = "3", Digit4 = "4",
        Digit5 = "5", Digit6 = "6", Digit7 = "7", Digit8 = "8", Digit9 = "9",
        LeftBracket = "[",
        RightBracket = "]",
        Comma = ",",
        Period = ".",
        Minus = "-",
        Equal = "=",
    }
}

/// Everything a phone can ask for.
#[derive(Clone, Debug, PartialEq)]
pub enum Command {
    Navigation(NavigationAction),
    Media(MediaAction),
    Volume(VolumeAction),
    PointerMove {
        dx: f64,
        dy: f64,
    },
    PointerClick {
        button: MouseButton,
        count: i64,
    },
    PointerButton {
        button: MouseButton,
        pressed: bool,
    },
    Scroll {
        dx: f64,
        dy: f64,
    },
    Text(String),
    Key {
        key: Key,
        modifiers: Vec<KeyModifier>,
    },
    LaunchApp(String),
    System(SystemAction),
    RefreshStatus,
    Ping,
}

impl Command {
    /// Commands that arrive many times a second. They get no answer when they work, only when
    /// they fail.
    pub fn is_streaming(&self) -> bool {
        matches!(self, Self::PointerMove { .. } | Self::Scroll { .. })
    }

    /// Whether the command presses keys or moves the pointer.
    pub fn needs_input_access(&self) -> bool {
        match self {
            Self::Navigation(action) => *action != NavigationAction::Home,
            Self::Media(_)
            | Self::PointerMove { .. }
            | Self::PointerClick { .. }
            | Self::PointerButton { .. }
            | Self::Scroll { .. }
            | Self::Text(_)
            | Self::Key { .. } => true,
            Self::Volume(_)
            | Self::LaunchApp(_)
            | Self::System(_)
            | Self::RefreshStatus
            | Self::Ping => false,
        }
    }

    /// Checks the values. A computer does this before it runs anything.
    pub fn validate(&self) -> Result<(), ProtocolError> {
        match self {
            Self::PointerMove { dx, dy } | Self::Scroll { dx, dy } => {
                check_delta(*dx, "dx")?;
                check_delta(*dy, "dy")
            }
            Self::PointerClick { count, .. } => check(
                (1..=limits::CLICK_COUNT).contains(count),
                format!("Click count must be 1 to {}.", limits::CLICK_COUNT),
            ),
            Self::Volume(VolumeAction::Set(level)) => check(
                (0.0..=1.0).contains(level),
                "Volume must be between 0 and 1.",
            ),
            Self::Text(text) => {
                check(!text.is_empty(), "Text is empty.")?;
                check(
                    text::length(text) <= limits::TEXT_LENGTH,
                    format!("Text is longer than {} characters.", limits::TEXT_LENGTH),
                )
            }
            Self::Key { modifiers, .. } => {
                let repeated = modifiers
                    .iter()
                    .enumerate()
                    .any(|(index, modifier)| modifiers[..index].contains(modifier));
                check(
                    modifiers.len() <= limits::MODIFIERS && !repeated,
                    "Invalid modifier keys.",
                )
            }
            Self::LaunchApp(id) => check(text::is_app_identifier(id), "Invalid app identifier."),
            Self::Navigation(_)
            | Self::Media(_)
            | Self::Volume(_)
            | Self::PointerButton { .. }
            | Self::System(_)
            | Self::RefreshStatus
            | Self::Ping => Ok(()),
        }
    }

    /// Reads `action`, `value` and `payload`.
    pub(crate) fn read(message: &Object) -> Result<Self, ProtocolError> {
        let action = message.field("action", json::string)?;
        let value = message.optional("value", json::string)?;
        let payload = message
            .optional("payload", Payload::read)?
            .unwrap_or_default();

        let value =
            || value.ok_or_else(|| ProtocolError::parameters(format!("“{action}” needs a value.")));
        let missing = |name: &str| ProtocolError::parameters(format!("“{action}” needs “{name}”."));

        Ok(match action.as_str() {
            "navigation" => {
                let value = value()?;
                Self::Navigation(NavigationAction::from_name(&value).ok_or_else(|| {
                    ProtocolError::parameters(format!("Unknown navigation “{value}”."))
                })?)
            }
            "volume.up" => Self::Volume(VolumeAction::Up),
            "volume.down" => Self::Volume(VolumeAction::Down),
            "volume.toggleMute" => Self::Volume(VolumeAction::ToggleMute),
            "volume.set" => Self::Volume(VolumeAction::Set(
                payload.level.ok_or_else(|| missing("level"))?,
            )),
            "pointer.move" => Self::PointerMove {
                dx: payload.dx.ok_or_else(|| missing("dx"))?,
                dy: payload.dy.ok_or_else(|| missing("dy"))?,
            },
            "pointer.click" => Self::PointerClick {
                button: payload.button.unwrap_or(MouseButton::Left),
                count: payload.count.unwrap_or(1),
            },
            "pointer.button" => Self::PointerButton {
                button: payload.button.unwrap_or(MouseButton::Left),
                pressed: payload.pressed.ok_or_else(|| missing("pressed"))?,
            },
            "pointer.scroll" => Self::Scroll {
                dx: payload.dx.unwrap_or(0.0),
                dy: payload.dy.ok_or_else(|| missing("dy"))?,
            },
            "keyboard.text" => Self::Text(value()?),
            "keyboard.key" => {
                let value = value()?;
                Self::Key {
                    key: Key::from_name(&value).ok_or_else(|| {
                        ProtocolError::parameters(format!("Unknown key “{value}”."))
                    })?,
                    modifiers: payload.modifiers.unwrap_or_default(),
                }
            }
            "app.launch" => Self::LaunchApp(value()?),
            "status.refresh" => Self::RefreshStatus,
            "ping" => Self::Ping,
            other => {
                let media = other
                    .strip_prefix("media.")
                    .and_then(MediaAction::from_name);
                let system = other
                    .strip_prefix("system.")
                    .and_then(SystemAction::from_name);
                match (media, system) {
                    (Some(media), _) => Self::Media(media),
                    (_, Some(system)) => Self::System(system),
                    _ => return Err(ProtocolError::UnknownAction(action)),
                }
            }
        })
    }

    /// The `action`, `value` and `payload` of the message.
    pub(crate) fn write(&self) -> (String, Option<&str>, Option<Value>) {
        match self {
            Self::Navigation(action) => ("navigation".into(), Some(action.name()), None),
            Self::Media(action) => (format!("media.{}", action.name()), None, None),
            Self::Volume(VolumeAction::Up) => ("volume.up".into(), None, None),
            Self::Volume(VolumeAction::Down) => ("volume.down".into(), None, None),
            Self::Volume(VolumeAction::ToggleMute) => ("volume.toggleMute".into(), None, None),
            Self::Volume(VolumeAction::Set(level)) => {
                ("volume.set".into(), None, Some(json!({ "level": level })))
            }
            Self::PointerMove { dx, dy } => (
                "pointer.move".into(),
                None,
                Some(json!({ "dx": dx, "dy": dy })),
            ),
            Self::PointerClick { button, count } => (
                "pointer.click".into(),
                None,
                Some(json!({ "button": button.name(), "count": count })),
            ),
            Self::PointerButton { button, pressed } => (
                "pointer.button".into(),
                None,
                Some(json!({ "button": button.name(), "pressed": pressed })),
            ),
            Self::Scroll { dx, dy } => (
                "pointer.scroll".into(),
                None,
                Some(json!({ "dx": dx, "dy": dy })),
            ),
            Self::Text(text) => ("keyboard.text".into(), Some(text), None),
            Self::Key { key, modifiers } => {
                let names: Vec<_> = modifiers.iter().map(|modifier| modifier.name()).collect();
                let payload = (!names.is_empty()).then(|| json!({ "modifiers": names }));
                ("keyboard.key".into(), Some(key.name()), payload)
            }
            Self::LaunchApp(id) => ("app.launch".into(), Some(id), None),
            Self::System(action) => (format!("system.{}", action.name()), None, None),
            Self::RefreshStatus => ("status.refresh".into(), None, None),
            Self::Ping => ("ping".into(), None, None),
        }
    }
}

fn check(is_fine: bool, problem: impl Into<String>) -> Result<(), ProtocolError> {
    if is_fine {
        Ok(())
    } else {
        Err(ProtocolError::parameters(problem))
    }
}

fn check_delta(value: f64, name: &str) -> Result<(), ProtocolError> {
    check(
        value.abs() <= limits::POINTER_DELTA,
        format!("“{name}” is out of range."),
    )
}

/// The optional extra values of a command.
#[derive(Default)]
struct Payload {
    dx: Option<f64>,
    dy: Option<f64>,
    button: Option<MouseButton>,
    count: Option<i64>,
    pressed: Option<bool>,
    modifiers: Option<Vec<KeyModifier>>,
    level: Option<f64>,
}

impl Payload {
    fn read(value: &Value, path: &str) -> Result<Self, ProtocolError> {
        let payload = Object::read(value, path)?;
        Ok(Self {
            dx: payload.optional("dx", json::number)?,
            dy: payload.optional("dy", json::number)?,
            button: payload.optional("button", |value, path| {
                MouseButton::from_name(&json::string(value, path)?).ok_or_else(json::invalid)
            })?,
            count: payload.optional("count", json::whole)?,
            pressed: payload.optional("pressed", json::flag)?,
            modifiers: payload.optional("modifiers", |value, path| {
                json::list(value, path, |value, path| {
                    KeyModifier::from_name(&json::string(value, path)?).ok_or_else(json::invalid)
                })
            })?,
            level: payload.optional("level", json::number)?,
        })
    }
}
