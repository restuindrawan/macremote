//! A computer that only tells what it would do. Tests use it, and so does
//! `examples/pretend.rs`, which lets phones connect to a system that isn't Windows.

use std::{
    fmt,
    sync::{Arc, Mutex},
    time::Duration,
};

use macremote_protocol::{ErrorInfo, MouseButton};

use crate::{
    computer::{Computer, Input, Point, Screen, Sound},
    store::Storage,
};

/// What a real computer would have done.
#[derive(Clone, Debug, PartialEq)]
pub enum Did {
    Sent(Vec<Input>),
    SetVolume(f64),
    SetMuted(bool),
}

/// For people. Typed text shows only as a number of characters, as it may be a password.
impl fmt::Display for Did {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::SetVolume(level) => write!(f, "volume {level}"),
            Self::SetMuted(muted) => write!(f, "muted {muted}"),
            Self::Sent(input) => {
                f.write_str("input")?;
                let mut characters = 0;
                for (index, item) in input.iter().enumerate() {
                    if let Input::Character { down, .. } = item {
                        characters += usize::from(*down);
                        let goes_on = matches!(input.get(index + 1), Some(Input::Character { .. }));
                        if !goes_on {
                            write!(f, " typed:{characters}")?;
                            characters = 0;
                        }
                        continue;
                    }
                    match item {
                        Input::Key { key, down } => write!(f, " {}{key:?}", sign(*down))?,
                        Input::Button { button, down } => {
                            let button = match button {
                                MouseButton::Left => "LeftButton",
                                MouseButton::Right => "RightButton",
                            };
                            write!(f, " {}{button}", sign(*down))?;
                        }
                        Input::PointerTo { x, y } => write!(f, " pointer:{x},{y}")?,
                        Input::Wheel { up, right } => write!(f, " wheel:{up},{right}")?,
                        Input::Character { .. } => {}
                    }
                }
                Ok(())
            }
        }
    }
}

fn sign(down: bool) -> char {
    if down { '+' } else { '-' }
}

pub struct PretendComputer {
    pub pointer: Point,
    pub screens: Vec<Screen>,
    pub front_app: Option<String>,
    pub sound: Option<Sound>,
    /// When set, every input fails with it.
    pub input_error: Option<ErrorInfo>,
    tell: Box<dyn FnMut(Did) + Send>,
}

impl PretendComputer {
    pub fn new(tell: impl FnMut(Did) + Send + 'static) -> Self {
        Self {
            pointer: Point { x: 960.0, y: 540.0 },
            screens: vec![Screen {
                left: 0.0,
                top: 0.0,
                right: 1920.0,
                bottom: 1080.0,
                scale: 1.0,
            }],
            front_app: Some("Pretend app".into()),
            sound: Some(Sound {
                device: Some("Pretend speakers".into()),
                level: Some(0.5),
                is_muted: false,
                is_adjustable: true,
            }),
            input_error: None,
            tell: Box::new(tell),
        }
    }
}

impl Computer for PretendComputer {
    fn send(&mut self, input: &[Input]) -> Result<(), ErrorInfo> {
        if let Some(error) = &self.input_error {
            return Err(error.clone());
        }
        for item in input {
            if let Input::PointerTo { x, y } = *item {
                self.pointer = Point {
                    x: x.into(),
                    y: y.into(),
                };
            }
        }
        (self.tell)(Did::Sent(input.to_vec()));
        Ok(())
    }

    fn pointer(&self) -> Option<Point> {
        Some(self.pointer)
    }

    fn screens(&self) -> Vec<Screen> {
        self.screens.clone()
    }

    fn double_click_time(&self) -> Duration {
        Duration::from_millis(500)
    }

    fn front_app(&self) -> Option<String> {
        self.front_app.clone()
    }

    fn sound(&self) -> Option<Sound> {
        self.sound.clone()
    }

    fn set_volume(&mut self, level: f64) -> Result<(), ErrorInfo> {
        if let Some(sound) = &mut self.sound {
            sound.level = Some(level);
        }
        (self.tell)(Did::SetVolume(level));
        Ok(())
    }

    fn set_muted(&mut self, muted: bool) -> Result<(), ErrorInfo> {
        if let Some(sound) = &mut self.sound {
            sound.is_muted = muted;
        }
        (self.tell)(Did::SetMuted(muted));
        Ok(())
    }
}

/// Keeps what a pretend computer did until a test looks at it.
#[derive(Clone, Default)]
pub struct Record(Arc<Mutex<Vec<Did>>>);

impl Record {
    pub fn writer(&self) -> impl FnMut(Did) + Send + 'static {
        let record = self.clone();
        move |did| record.0.lock().expect("no test panicked in here").push(did)
    }

    /// Everything since the last look.
    pub fn take(&self) -> Vec<Did> {
        std::mem::take(&mut *self.0.lock().expect("no test panicked in here"))
    }
}

/// Keeps the paired phones in memory only, so they are gone at the end. Clones share them.
#[derive(Clone, Default)]
pub struct MemoryStorage(Arc<Mutex<Option<Vec<u8>>>>);

impl Storage for MemoryStorage {
    fn load(&mut self) -> std::io::Result<Option<Vec<u8>>> {
        Ok(self.0.lock().expect("no test panicked in here").clone())
    }

    fn save(&mut self, content: &[u8]) -> std::io::Result<()> {
        *self.0.lock().expect("no test panicked in here") = Some(content.to_vec());
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::keys::{self, VirtualKey};

    #[test]
    fn describes_input_without_the_typed_text() {
        let describe = |input: Vec<Input>| Did::Sent(input).to_string();
        assert_eq!(
            describe(keys::press(&[VirtualKey::Alt, VirtualKey::Left])),
            "input +Alt +Left -Left -Alt"
        );
        assert_eq!(
            describe(keys::typing("secret\nabc")),
            "input typed:6 +Enter -Enter typed:3"
        );
        assert_eq!(
            describe(vec![
                Input::PointerTo { x: -5, y: 7 },
                Input::Button {
                    button: MouseButton::Left,
                    down: true
                },
                Input::Wheel { up: 120, right: -3 },
            ]),
            "input pointer:-5,7 +LeftButton wheel:120,-3"
        );
        assert_eq!(Did::SetVolume(0.5625).to_string(), "volume 0.5625");
    }
}
