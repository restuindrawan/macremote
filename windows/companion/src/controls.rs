use std::time::{Duration, Instant};

use macremote_protocol::{
    Command, ComputerStatus, ErrorCode, ErrorInfo, MouseButton, SystemAction, VolumeAction,
};

use crate::{
    computer::{Computer, Input, Point, Screen, Sound, WHEEL_NOTCH},
    keys, texts,
};

/// Moves arrive milliseconds apart, often before the pointer has caught up with the last one.
/// For this long the last target counts instead of the reported place, which would drop part
/// of the movement.
const TARGET_LIFETIME: Duration = Duration::from_millis(100);

/// Browsers scroll 100 points per notch, so content follows the finger there.
const WHEEL_PER_POINT: f64 = WHEEL_NOTCH as f64 / 100.0;

const VOLUME_STEPS: f64 = 16.0;

/// Runs commands from phones on a computer.
pub struct Controls<C> {
    computer: C,
    held: Vec<MouseButton>,
    /// Scrolling too small for the wheel so far, so slow scrolling adds up. Up and right.
    wheel_rest: (f64, f64),
    target: Option<(Point, Instant)>,
    last_click: Option<Click>,
}

struct Click {
    button: MouseButton,
    /// Which click in a row it was.
    number: i64,
    at: Instant,
}

impl<C: Computer> Controls<C> {
    pub fn new(computer: C) -> Self {
        Self {
            computer,
            held: Vec::new(),
            wheel_rest: (0.0, 0.0),
            target: None,
            last_click: None,
        }
    }

    /// Runs a command that has passed `validate`.
    pub fn run(&mut self, command: &Command, now: Instant) -> Result<(), ErrorInfo> {
        match command {
            Command::Navigation(action) => self.press(keys::navigation(*action)),
            Command::Media(action) => self.press(keys::media(*action)),
            Command::Volume(action) => self.change_volume(*action),
            Command::PointerMove { dx, dy } => self.move_pointer(*dx, *dy, now),
            Command::PointerClick { button, count } => self.click(*button, *count, now),
            Command::PointerButton { button, pressed } => self.hold(*button, *pressed),
            Command::Scroll { dx, dy } => self.scroll(*dx, *dy),
            Command::Text(text) => self.computer.send(&keys::typing(text)),
            Command::Key { key, modifiers } => {
                let keys = keys::shortcut(*key, modifiers);
                // On the desktop these ask whether to shut down, and Enter would say yes.
                if keys == keys::QUIT_APP && self.computer.front_app().is_none() {
                    return Err(ErrorInfo::new(ErrorCode::Failed, texts::NO_APP_TO_QUIT));
                }
                self.press(&keys)
            }
            Command::LaunchApp(_) => Err(unsupported(texts::NO_APPS)),
            Command::System(SystemAction::Sleep) => Err(unsupported(texts::NO_SLEEP)),
            Command::System(SystemAction::DisplaySleep) => {
                Err(unsupported(texts::NO_DISPLAY_SLEEP))
            }
            Command::RefreshStatus | Command::Ping => Ok(()),
        }
    }

    /// Lets go of held buttons, for example when a phone disconnects while dragging.
    pub fn release_buttons(&mut self) {
        for button in std::mem::take(&mut self.held) {
            // Nobody is left to tell when it fails.
            let _ = self.computer.send(&[Input::Button {
                button,
                down: false,
            }]);
        }
    }

    pub fn status(&self, name: &str) -> ComputerStatus {
        let sound = self.computer.sound();
        ComputerStatus {
            name: name.to_owned(),
            front_app: self.computer.front_app(),
            front_app_id: None,
            volume: sound.as_ref().and_then(|sound| sound.level),
            is_muted: sound.as_ref().is_some_and(|sound| sound.is_muted),
            can_control_volume: sound.as_ref().is_some_and(|sound| sound.is_adjustable),
            output_device: sound.and_then(|sound| sound.device),
            input_allowed: true,
            platform: Some("windows".into()),
        }
    }

    fn press(&mut self, keys: &[keys::VirtualKey]) -> Result<(), ErrorInfo> {
        self.computer.send(&keys::press(keys))
    }

    fn move_pointer(&mut self, dx: f64, dy: f64, now: Instant) -> Result<(), ErrorInfo> {
        let from = match self.target {
            Some((target, at)) if now.duration_since(at) < TARGET_LIFETIME => target,
            _ => self
                .computer
                .pointer()
                .ok_or_else(|| ErrorInfo::new(ErrorCode::Failed, texts::INPUT_BLOCKED))?,
        };
        let target = moved(from, dx, dy, &self.computer.screens());
        self.target = Some((target, now));
        self.computer.send(&[Input::PointerTo {
            x: target.x.floor() as i32,
            y: target.y.floor() as i32,
        }])
    }

    /// The phone sends 1, then 2, then 3 for taps in quick succession. Windows counts clicks
    /// itself, so only the ones it still needs are sent: usually one, or two for a double
    /// click whose first tap came too long ago.
    fn click(&mut self, button: MouseButton, count: i64, now: Instant) -> Result<(), ErrorInfo> {
        let in_time = self.computer.double_click_time();
        let already = match &self.last_click {
            Some(last) if last.button == button && now.duration_since(last.at) < in_time => {
                last.number
            }
            _ => 0,
        };
        let clicks = (count - already).max(1);
        self.last_click = Some(Click {
            button,
            number: count,
            at: now,
        });

        let click = [true, false].map(|down| Input::Button { button, down });
        self.computer.send(&click.repeat(clicks as usize))
    }

    fn hold(&mut self, button: MouseButton, down: bool) -> Result<(), ErrorInfo> {
        if self.held.contains(&button) == down {
            return Ok(());
        }
        if down {
            self.held.push(button);
        } else {
            self.held.retain(|held| *held != button);
        }
        self.computer.send(&[Input::Button { button, down }])
    }

    /// `dy` moves the content down and `dx` moves it to the right, as on the Mac.
    fn scroll(&mut self, dx: f64, dy: f64) -> Result<(), ErrorInfo> {
        // Windows counts sideways the other way: its wheel turns right to see more on the right.
        let up = self.wheel_rest.0 + dy * WHEEL_PER_POINT;
        let right = self.wheel_rest.1 - dx * WHEEL_PER_POINT;
        self.wheel_rest = (up.fract(), right.fract());

        let (up, right) = (up.trunc() as i32, right.trunc() as i32);
        if up == 0 && right == 0 {
            return Ok(());
        }
        self.computer.send(&[Input::Wheel { up, right }])
    }

    fn change_volume(&mut self, action: VolumeAction) -> Result<(), ErrorInfo> {
        let sound = self
            .computer
            .sound()
            .ok_or_else(|| ErrorInfo::new(ErrorCode::Failed, texts::NO_SOUND_OUTPUT))?;
        if !sound.is_adjustable {
            return Err(unsupported(texts::volume_is_fixed(sound.device.as_deref())));
        }
        match action {
            VolumeAction::Up => self.set_volume(next_volume(&sound, 1.0), &sound),
            VolumeAction::Down => self.set_volume(next_volume(&sound, -1.0), &sound),
            VolumeAction::Set(level) => self.set_volume(level, &sound),
            VolumeAction::ToggleMute => self.computer.set_muted(!sound.is_muted),
        }
    }

    fn set_volume(&mut self, level: f64, sound: &Sound) -> Result<(), ErrorInfo> {
        self.computer.set_volume(level)?;
        if level > 0.0 && sound.is_muted {
            self.computer.set_muted(false)?;
        }
        Ok(())
    }
}

fn unsupported(message: impl Into<String>) -> ErrorInfo {
    ErrorInfo::new(ErrorCode::Unsupported, message)
}

/// One step up or down, landing on whole steps.
fn next_volume(sound: &Sound, direction: f64) -> f64 {
    let step = sound.level.unwrap_or(0.5) * VOLUME_STEPS + direction;
    (step.round() / VOLUME_STEPS).clamp(0.0, 1.0)
}

/// Where the pointer goes: as far as on a normal screen, whatever its scale, and never
/// outside all screens.
fn moved(from: Point, dx: f64, dy: f64, screens: &[Screen]) -> Point {
    let screen = screens.iter().find(|screen| screen.contains(from));
    let scale = screen.map_or(1.0, |screen| screen.scale);
    let target = Point {
        x: from.x + dx * scale,
        y: from.y + dy * scale,
    };
    if screens.iter().any(|screen| screen.contains(target)) {
        return target;
    }
    match screen.or(screens.first()) {
        Some(screen) => Point {
            x: target.x.clamp(screen.left, screen.right - 1.0),
            y: target.y.clamp(screen.top, screen.bottom - 1.0),
        },
        None => target,
    }
}

#[cfg(test)]
mod tests {
    use macremote_protocol::{Key, KeyModifier, MediaAction, MouseButton::*, NavigationAction};

    use super::*;
    use crate::{
        keys::VirtualKey,
        pretend::{Did, PretendComputer, Record},
    };

    fn controls() -> (Controls<PretendComputer>, Record) {
        let record = Record::default();
        (Controls::new(PretendComputer::new(record.writer())), record)
    }

    fn sent(input: impl Into<Vec<Input>>) -> Did {
        Did::Sent(input.into())
    }

    fn clicks(button: MouseButton, count: usize) -> Did {
        sent(
            [true, false]
                .map(|down| Input::Button { button, down })
                .repeat(count),
        )
    }

    /// The pretend computer has one screen of 1920 × 1080 and the pointer in its middle.
    fn pointer_to(x: i32, y: i32) -> Did {
        sent([Input::PointerTo { x, y }])
    }

    fn move_by(dx: f64, dy: f64) -> Command {
        Command::PointerMove { dx, dy }
    }

    #[test]
    fn navigation_and_media_press_their_keys() {
        let (mut controls, record) = controls();
        let now = Instant::now();
        for command in [
            Command::Navigation(NavigationAction::Back),
            Command::Media(MediaAction::PlayPause),
            Command::Key {
                key: Key::A,
                modifiers: vec![],
            },
        ] {
            controls.run(&command, now).unwrap();
        }
        assert_eq!(
            record.take(),
            [
                sent(keys::press(&[VirtualKey::Alt, VirtualKey::Left])),
                sent(keys::press(&[VirtualKey::PlayPause])),
                sent(keys::press(&[VirtualKey::A])),
            ]
        );
    }

    #[test]
    fn an_app_quits_only_when_one_is_in_front() {
        let (mut controls, record) = controls();
        let quit = Command::Key {
            key: Key::Q,
            modifiers: vec![KeyModifier::Command],
        };
        controls.run(&quit, Instant::now()).unwrap();
        assert_eq!(record.take(), [sent(keys::press(&keys::QUIT_APP))]);

        controls.computer.front_app = None;
        let error = controls.run(&quit, Instant::now()).unwrap_err();
        assert_eq!(
            error,
            ErrorInfo::new(ErrorCode::Failed, texts::NO_APP_TO_QUIT)
        );
        assert_eq!(record.take(), []);
    }

    #[test]
    fn slow_moves_add_up_while_the_pointer_lags_behind() {
        let (mut controls, record) = controls();
        let start = Instant::now();
        for step in 0..4 {
            let now = start + Duration::from_millis(step * 16);
            controls.run(&move_by(0.4, -0.4), now).unwrap();
        }
        assert_eq!(
            record.take(),
            [
                pointer_to(960, 539),
                pointer_to(960, 539),
                pointer_to(961, 538),
                pointer_to(961, 538),
            ]
        );
    }

    #[test]
    fn after_a_pause_the_pointer_starts_where_the_mouse_left_it() {
        let (mut controls, record) = controls();
        let start = Instant::now();
        controls.run(&move_by(10.0, 0.0), start).unwrap();
        controls.computer.pointer = Point { x: 100.0, y: 200.0 };
        controls
            .run(&move_by(10.0, 0.0), start + TARGET_LIFETIME)
            .unwrap();
        assert_eq!(record.take(), [pointer_to(970, 540), pointer_to(110, 200)]);
    }

    #[test]
    fn moves_follow_the_scale_and_stay_on_the_screens() {
        // A big screen at 200%, a small one to its left that starts lower.
        let screens = [
            Screen {
                left: 0.0,
                top: 0.0,
                right: 3840.0,
                bottom: 2160.0,
                scale: 2.0,
            },
            Screen {
                left: -1280.0,
                top: 1000.0,
                right: 0.0,
                bottom: 1720.0,
                scale: 1.0,
            },
        ];
        let to = |x, y, dx, dy| {
            let point = moved(Point { x, y }, dx, dy, &screens);
            (point.x, point.y)
        };
        assert_eq!(to(100.0, 100.0, 10.0, 5.0), (120.0, 110.0));
        assert_eq!(to(-100.0, 1100.0, 10.0, 5.0), (-90.0, 1105.0));
        // Across the shared edge, and against an edge without a neighbor.
        assert_eq!(to(5.0, 1100.0, -10.0, 0.0), (-15.0, 1100.0));
        assert_eq!(to(5.0, 100.0, -10.0, 0.0), (0.0, 100.0));
        assert_eq!(to(3839.0, 2159.0, 10.0, 10.0), (3839.0, 2159.0));
        // Outside every screen, for example right after one was unplugged.
        assert_eq!(to(9000.0, 50.0, 1.0, 1.0), (3839.0, 51.0));
    }

    #[test]
    fn quick_taps_are_one_click_each_because_windows_counts_them() {
        let (mut controls, record) = controls();
        let start = Instant::now();
        let mut tap = |count, at| {
            let command = Command::PointerClick {
                button: Left,
                count,
            };
            controls
                .run(&command, start + Duration::from_millis(at))
                .unwrap();
            record.take()
        };
        assert_eq!(tap(1, 0), [clicks(Left, 1)]);
        assert_eq!(tap(2, 200), [clicks(Left, 1)]);
        assert_eq!(tap(3, 400), [clicks(Left, 1)]);
        // A new tap starts over.
        assert_eq!(tap(1, 450), [clicks(Left, 1)]);
        // The first tap is too long ago for Windows, so both clicks are needed.
        assert_eq!(tap(2, 1_000), [clicks(Left, 2)]);
    }

    #[test]
    fn a_double_click_without_a_first_tap_is_complete() {
        let (mut controls, record) = controls();
        let now = Instant::now();
        for (button, count) in [(Left, 1), (Right, 2)] {
            controls
                .run(&Command::PointerClick { button, count }, now)
                .unwrap();
        }
        assert_eq!(record.take(), [clicks(Left, 1), clicks(Right, 2)]);
    }

    #[test]
    fn held_buttons_are_pressed_once_and_released() {
        let (mut controls, record) = controls();
        let now = Instant::now();
        let hold = |pressed| Command::PointerButton {
            button: Left,
            pressed,
        };
        let down = sent([Input::Button {
            button: Left,
            down: true,
        }]);
        let up = sent([Input::Button {
            button: Left,
            down: false,
        }]);

        for pressed in [false, true, true, false, false, true] {
            controls.run(&hold(pressed), now).unwrap();
        }
        assert_eq!(record.take(), [down.clone(), up.clone(), down]);
        controls.release_buttons();
        controls.release_buttons();
        assert_eq!(record.take(), [up]);
    }

    #[test]
    fn scrolling_keeps_the_rest_and_turns_sideways_around() {
        let (mut controls, record) = controls();
        let now = Instant::now();
        let mut scroll = |dx, dy| {
            controls.run(&Command::Scroll { dx, dy }, now).unwrap();
            record.take()
        };
        assert_eq!(
            scroll(100.0, 50.0),
            [sent([Input::Wheel {
                up: 60,
                right: -120
            }])]
        );
        assert_eq!(scroll(0.0, 0.5), []);
        assert_eq!(scroll(0.0, 0.5), [sent([Input::Wheel { up: 1, right: 0 }])]);
    }

    #[test]
    fn volume_moves_in_sixteen_steps_and_unmutes() {
        let (mut controls, record) = controls();
        let now = Instant::now();
        let change = |controls: &mut Controls<_>, action| {
            controls.run(&Command::Volume(action), now).unwrap();
            record.take()
        };
        assert_eq!(
            change(&mut controls, VolumeAction::Up),
            [Did::SetVolume(0.5625)]
        );
        assert_eq!(
            change(&mut controls, VolumeAction::ToggleMute),
            [Did::SetMuted(true)]
        );
        assert_eq!(
            change(&mut controls, VolumeAction::Set(0.97)),
            [Did::SetVolume(0.97), Did::SetMuted(false)]
        );
        for expected in [1.0, 1.0] {
            assert_eq!(
                change(&mut controls, VolumeAction::Up),
                [Did::SetVolume(expected)]
            );
        }

        change(&mut controls, VolumeAction::ToggleMute);
        assert_eq!(
            change(&mut controls, VolumeAction::Set(0.0)),
            [Did::SetVolume(0.0)],
            "zero stays muted"
        );
    }

    #[test]
    fn volume_problems_are_explained() {
        let (mut controls, record) = controls();
        let now = Instant::now();
        let up = Command::Volume(VolumeAction::Up);

        controls.computer.sound.as_mut().unwrap().is_adjustable = false;
        let error = controls.run(&up, now).unwrap_err();
        assert_eq!(error.code, ErrorCode::Unsupported);
        assert!(error.message.contains("Pretend speakers"));

        controls.computer.sound = None;
        let error = controls.run(&up, now).unwrap_err();
        assert_eq!(
            error,
            ErrorInfo::new(ErrorCode::Failed, texts::NO_SOUND_OUTPUT)
        );
        assert_eq!(record.take(), []);

        let status = controls.status("PC");
        assert_eq!(status.platform.as_deref(), Some("windows"));
        assert_eq!(status.volume, None);
        assert!(!status.can_control_volume);
    }

    #[test]
    fn what_the_pilot_leaves_out_is_refused_and_does_nothing() {
        let (mut controls, record) = controls();
        for command in [
            Command::LaunchApp("win-1f2e3d4c".into()),
            Command::System(SystemAction::Sleep),
            Command::System(SystemAction::DisplaySleep),
        ] {
            let error = controls.run(&command, Instant::now()).unwrap_err();
            assert_eq!(error.code, ErrorCode::Unsupported);
        }
        assert_eq!(record.take(), []);
    }
}
