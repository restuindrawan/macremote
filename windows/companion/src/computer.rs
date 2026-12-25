use std::time::Duration;

use macremote_protocol::{ErrorInfo, MouseButton};

use crate::keys::VirtualKey;

/// The computer that phones control.
pub trait Computer {
    /// Passes input on to the app in front, in this order and with nothing in between.
    fn send(&mut self, input: &[Input]) -> Result<(), ErrorInfo>;

    /// Where the pointer is, unless the system doesn't say.
    fn pointer(&self) -> Option<Point>;
    fn screens(&self) -> Vec<Screen>;
    /// Two clicks within this time count as a double click.
    fn double_click_time(&self) -> Duration;

    /// The name of the app that receives keys right now. Nothing when that is the desktop, the
    /// taskbar or the companion itself.
    fn front_app(&self) -> Option<String>;

    /// The sound output in use, if there is one.
    fn sound(&self) -> Option<Sound>;
    fn set_volume(&mut self, level: f64) -> Result<(), ErrorInfo>;
    fn set_muted(&mut self, muted: bool) -> Result<(), ErrorInfo>;
}

/// One thing a keyboard or a mouse does.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Input {
    Key {
        key: VirtualKey,
        down: bool,
    },
    /// One UTF-16 unit of typed text, whatever keyboard layout is active.
    Character {
        unit: u16,
        down: bool,
    },
    /// A pixel on the whole desktop, across all screens.
    PointerTo {
        x: i32,
        y: i32,
    },
    Button {
        button: MouseButton,
        down: bool,
    },
    /// [`WHEEL_NOTCH`] is one notch of a mouse wheel.
    Wheel {
        up: i32,
        right: i32,
    },
}

pub const WHEEL_NOTCH: i32 = 120;

/// A place on the whole desktop in pixels. Keeps fractions, so slow moves add up.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Point {
    pub x: f64,
    pub y: f64,
}

/// A monitor's place on the whole desktop in pixels. `right` and `bottom` are just outside.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Screen {
    pub left: f64,
    pub top: f64,
    pub right: f64,
    pub bottom: f64,
    /// 1.5 for a monitor that shows everything at 150%.
    pub scale: f64,
}

impl Screen {
    pub fn contains(&self, point: Point) -> bool {
        (self.left..self.right).contains(&point.x) && (self.top..self.bottom).contains(&point.y)
    }
}

#[derive(Clone, Debug, PartialEq)]
pub struct Sound {
    pub device: Option<String>,
    /// From 0 to 1, or nothing when the output doesn't say.
    pub level: Option<f64>,
    pub is_muted: bool,
    pub is_adjustable: bool,
}
