use std::{
    cell::RefCell, collections::HashMap, ffi::c_void, path::Path, ptr, slice, time::Duration,
};

use windows::{
    Win32::{
        Foundation::{E_ACCESSDENIED, HWND, LPARAM, POINT, RECT},
        Graphics::Gdi::{EnumDisplayMonitors, GetMonitorInfoW, HDC, HMONITOR, MONITORINFO},
        Storage::FileSystem::{GetFileVersionInfoSizeW, GetFileVersionInfoW, VerQueryValueW},
        System::StationsAndDesktops::{
            CloseDesktop, DESKTOP_CONTROL_FLAGS, DESKTOP_READOBJECTS, OpenInputDesktop,
        },
        UI::{
            HiDpi::{GetDpiForMonitor, MDT_EFFECTIVE_DPI},
            Input::KeyboardAndMouse::{
                GetDoubleClickTime, INPUT, INPUT_0, INPUT_KEYBOARD, INPUT_MOUSE, KEYBD_EVENT_FLAGS,
                KEYBDINPUT, KEYEVENTF_EXTENDEDKEY, KEYEVENTF_KEYUP, KEYEVENTF_UNICODE,
                MAPVK_VK_TO_VSC, MOUSE_EVENT_FLAGS, MOUSEEVENTF_ABSOLUTE, MOUSEEVENTF_HWHEEL,
                MOUSEEVENTF_LEFTDOWN, MOUSEEVENTF_LEFTUP, MOUSEEVENTF_MOVE, MOUSEEVENTF_RIGHTDOWN,
                MOUSEEVENTF_RIGHTUP, MOUSEEVENTF_VIRTUALDESK, MOUSEEVENTF_WHEEL, MOUSEINPUT,
                MapVirtualKeyW, SendInput, VIRTUAL_KEY,
            },
            WindowsAndMessaging::{
                EnumChildWindows, GetClassNameW, GetCursorPos, GetForegroundWindow,
                GetSystemMetrics, SM_CXVIRTUALSCREEN, SM_CYVIRTUALSCREEN, SM_SWAPBUTTON,
                SM_XVIRTUALSCREEN, SM_YVIRTUALSCREEN, WindowFromPoint,
            },
        },
    },
    core::{BOOL, PCWSTR, w},
};

use macremote_protocol::{ErrorCode, ErrorInfo, MouseButton};

use super::{
    process::{self, Process},
    sound, wide,
};
use crate::{
    computer::{Computer, Input, Point, Screen, Sound},
    texts,
    win32_parts::{absolute, is_app, releases},
};

/// The PC this runs on.
pub struct ThisPc {
    /// How much Windows trusts the companion itself.
    level: Option<u32>,
    /// The names of apps by the path of their .exe. Reading one takes a while.
    names: RefCell<HashMap<String, String>>,
    held: Vec<MouseButton>,
}

impl ThisPc {
    pub fn new() -> Self {
        let own = Process::open(process::own_id()).and_then(|process| process.level());
        Self {
            level: own.ok(),
            names: RefCell::default(),
            held: vec![],
        }
    }

    /// Windows drops input for these without telling, so this finds out before.
    fn check(&self, input: &[Input]) -> Result<(), ErrorInfo> {
        // Letting go never does harm.
        if input.iter().all(is_release) {
            return Ok(());
        }
        if !desktop_takes_input() {
            return Err(blocked());
        }
        let window = match input.iter().find(|item| !is_release(item)) {
            // Moving works everywhere.
            None | Some(Input::PointerTo { .. }) => return Ok(()),
            // SAFETY: Neither has requirements. Both return nothing when there is no window.
            Some(Input::Button { .. } | Input::Wheel { .. }) => unsafe {
                cursor().map_or_else(HWND::default, |cursor| WindowFromPoint(cursor))
            },
            Some(_) => unsafe { GetForegroundWindow() },
        };
        if self.is_above_us(window) {
            let name = self.app_name(window);
            return Err(failed(&texts::runs_as_administrator(name.as_deref())));
        }
        Ok(())
    }

    fn is_above_us(&self, window: HWND) -> bool {
        let Some(process) = process::id_of(window).and_then(|id| Process::open(id).ok()) else {
            return false;
        };
        match (process.level(), self.level) {
            (Ok(level), Some(own)) => level > own,
            (Err(error), _) => error.code() == E_ACCESSDENIED,
            (Ok(_), None) => false,
        }
    }

    /// The name of the app that shows this window, as the Task Manager has it.
    fn app_name(&self, window: HWND) -> Option<String> {
        let path = app_path(window)?;
        let mut names = self.names.borrow_mut();
        if let Some(name) = names.get(&path) {
            return Some(name.clone());
        }
        let name = description(&path).or_else(|| Some(program(&path)?.to_owned()))?;
        names.insert(path, name.clone());
        Some(name)
    }
}

impl Computer for ThisPc {
    fn send(&mut self, input: &[Input]) -> Result<(), ErrorInfo> {
        self.check(input)?;
        let (sent, all) = send(input);
        // A wheel that turns both ways takes two, but then it's the only input.
        let arrived = &input[..sent.min(input.len())];
        for item in arrived {
            if let Input::Button { button, down } = *item {
                self.held.retain(|held| *held != button);
                if down {
                    self.held.push(button);
                }
            }
        }
        if sent == all {
            return Ok(());
        }

        let releases = releases(arrived);
        send(&releases);
        self.held.retain(|&button| {
            !releases.contains(&Input::Button {
                button,
                down: false,
            })
        });
        Err(blocked())
    }

    fn pointer(&self) -> Option<Point> {
        let cursor = cursor()?;
        Some(Point {
            x: cursor.x.into(),
            y: cursor.y.into(),
        })
    }

    fn screens(&self) -> Vec<Screen> {
        let mut screens: Vec<Screen> = vec![];
        let result = LPARAM((&raw mut screens) as isize);
        // SAFETY: `add_screen` runs only during this call and gets a pointer to `screens`.
        let _ = unsafe { EnumDisplayMonitors(None, None, Some(add_screen), result) };
        screens
    }

    fn double_click_time(&self) -> Duration {
        // SAFETY: Always works.
        Duration::from_millis(unsafe { GetDoubleClickTime() }.into())
    }

    fn front_app(&self) -> Option<String> {
        // SAFETY: Always works, and returns nothing while no window is in front.
        let window = unsafe { GetForegroundWindow() };
        if process::id_of(window)? == process::own_id() {
            return None;
        }
        let path = app_path(window);
        // Another person's or Windows' own program may keep its path for itself.
        let program = path.as_deref().and_then(program).unwrap_or_default();
        if !is_app(program, &class(window)) {
            return None;
        }
        self.app_name(window)
    }

    fn sound(&self) -> Option<Sound> {
        sound::current()
    }

    fn set_volume(&mut self, level: f64) -> Result<(), ErrorInfo> {
        sound::set_volume(level).map_err(|error| volume_refused(&error))
    }

    fn set_muted(&mut self, muted: bool) -> Result<(), ErrorInfo> {
        sound::set_muted(muted).map_err(|error| volume_refused(&error))
    }
}

impl Drop for ThisPc {
    /// Lets go of buttons even if the server has failed.
    fn drop(&mut self) {
        for &button in &self.held {
            send(&[Input::Button {
                button,
                down: false,
            }]);
        }
    }
}

fn failed(message: &str) -> ErrorInfo {
    ErrorInfo::new(ErrorCode::Failed, message)
}

fn blocked() -> ErrorInfo {
    failed(texts::INPUT_BLOCKED)
}

fn volume_refused(error: &windows::core::Error) -> ErrorInfo {
    failed(&texts::volume_refused(format_args!(
        "0x{:08X}",
        error.code().0
    )))
}

fn is_release(input: &Input) -> bool {
    matches!(
        input,
        Input::Key { down: false, .. }
            | Input::Character { down: false, .. }
            | Input::Button { down: false, .. }
    )
}

/// Not while the PC is locked or Windows asks for permission.
fn desktop_takes_input() -> bool {
    // SAFETY: Closes the handle right after it was opened.
    unsafe {
        match OpenInputDesktop(DESKTOP_CONTROL_FLAGS(0), false, DESKTOP_READOBJECTS) {
            Ok(desktop) => {
                let _ = CloseDesktop(desktop);
                true
            }
            Err(_) => false,
        }
    }
}

fn cursor() -> Option<POINT> {
    let mut cursor = POINT::default();
    // SAFETY: `cursor` receives the place.
    unsafe { GetCursorPos(&mut cursor) }.ok()?;
    Some(cursor)
}

/// Returns how many inputs have arrived and how many there were.
fn send(input: &[Input]) -> (usize, usize) {
    let inputs: Vec<INPUT> = input.iter().flat_map(to_windows).flatten().collect();
    if inputs.is_empty() {
        return (0, 0);
    }
    // SAFETY: Every item is complete, and its size is right.
    let sent = unsafe { SendInput(&inputs, size_of::<INPUT>() as i32) };
    (sent as usize, inputs.len())
}

fn to_windows(input: &Input) -> [Option<INPUT>; 2] {
    let one = |input| [Some(input), None];
    match *input {
        Input::Key { key, down } => {
            let code = key.code();
            let mut flags = KEYBD_EVENT_FLAGS(0);
            if key.is_extended() {
                flags |= KEYEVENTF_EXTENDEDKEY;
            }
            // Some programs only look at the place on the keyboard.
            // SAFETY: Only looks it up, and returns 0 for keys without one.
            let place = unsafe { MapVirtualKeyW(code.into(), MAPVK_VK_TO_VSC) };
            one(keyboard(code, place as u16, flags, down))
        }
        Input::Character { unit, down } => one(keyboard(0, unit, KEYEVENTF_UNICODE, down)),
        Input::PointerTo { x, y } => {
            // SAFETY: Always works.
            let desktop =
                |start, size| unsafe { (GetSystemMetrics(start), GetSystemMetrics(size)) };
            let (left, width) = desktop(SM_XVIRTUALSCREEN, SM_CXVIRTUALSCREEN);
            let (top, height) = desktop(SM_YVIRTUALSCREEN, SM_CYVIRTUALSCREEN);
            one(mouse(
                absolute(x, left, width),
                absolute(y, top, height),
                0,
                MOUSEEVENTF_MOVE | MOUSEEVENTF_ABSOLUTE | MOUSEEVENTF_VIRTUALDESK,
            ))
        }
        Input::Button { button, down } => {
            // SAFETY: Always works.
            let is_swapped = unsafe { GetSystemMetrics(SM_SWAPBUTTON) } != 0;
            // Windows swaps this input as well, so swapping it here means the main button.
            let is_left = (button == MouseButton::Left) != is_swapped;
            let flags = match (is_left, down) {
                (true, true) => MOUSEEVENTF_LEFTDOWN,
                (true, false) => MOUSEEVENTF_LEFTUP,
                (false, true) => MOUSEEVENTF_RIGHTDOWN,
                (false, false) => MOUSEEVENTF_RIGHTUP,
            };
            one(mouse(0, 0, 0, flags))
        }
        Input::Wheel { up, right } => {
            let turn = |amount, flags| (amount != 0).then(|| mouse(0, 0, amount, flags));
            [turn(up, MOUSEEVENTF_WHEEL), turn(right, MOUSEEVENTF_HWHEEL)]
        }
    }
}

fn keyboard(key: u16, scan: u16, flags: KEYBD_EVENT_FLAGS, down: bool) -> INPUT {
    INPUT {
        r#type: INPUT_KEYBOARD,
        Anonymous: INPUT_0 {
            ki: KEYBDINPUT {
                wVk: VIRTUAL_KEY(key),
                wScan: scan,
                dwFlags: if down { flags } else { flags | KEYEVENTF_KEYUP },
                time: 0,
                dwExtraInfo: 0,
            },
        },
    }
}

fn mouse(x: i32, y: i32, wheel: i32, flags: MOUSE_EVENT_FLAGS) -> INPUT {
    INPUT {
        r#type: INPUT_MOUSE,
        Anonymous: INPUT_0 {
            mi: MOUSEINPUT {
                dx: x,
                dy: y,
                // Negative amounts turn the other way.
                mouseData: wheel.cast_unsigned(),
                dwFlags: flags,
                time: 0,
                dwExtraInfo: 0,
            },
        },
    }
}

unsafe extern "system" fn add_screen(
    monitor: HMONITOR,
    _: HDC,
    _: *mut RECT,
    screens: LPARAM,
) -> BOOL {
    let mut info = MONITORINFO {
        cbSize: size_of::<MONITORINFO>() as u32,
        ..Default::default()
    };
    let (mut dpi, mut same) = (96, 96);
    // SAFETY: `ThisPc::screens` passes a pointer to its list and waits.
    unsafe {
        if GetMonitorInfoW(monitor, &mut info).as_bool() {
            let _ = GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &mut dpi, &mut same);
            let screens = &mut *(screens.0 as *mut Vec<Screen>);
            screens.push(Screen {
                left: info.rcMonitor.left.into(),
                top: info.rcMonitor.top.into(),
                right: info.rcMonitor.right.into(),
                bottom: info.rcMonitor.bottom.into(),
                scale: f64::from(dpi) / 96.0,
            });
        }
    }
    true.into()
}

fn class(window: HWND) -> String {
    let mut class = [0; 256];
    // SAFETY: Windows writes no more than fits, and returns the length.
    let length = unsafe { GetClassNameW(window, &mut class) };
    String::from_utf16_lossy(&class[..length.max(0) as usize])
}

/// The .exe of the app that shows this window.
fn app_path(window: HWND) -> Option<String> {
    let path = Process::open(process::id_of(window)?).ok()?.path().ok()?;
    // Apps from the Store have their window inside one of Windows' own.
    if !program(&path)?.eq_ignore_ascii_case("ApplicationFrameHost") {
        return Some(path);
    }
    let mut search = Search {
        frame: process::id_of(window)?,
        app: None,
    };
    let result = LPARAM((&raw mut search) as isize);
    // SAFETY: `find_app` runs only during this call and gets a pointer to `search`.
    let _ = unsafe { EnumChildWindows(Some(window), Some(find_app), result) };
    let app = search
        .app
        .and_then(|id| Process::open(id).ok()?.path().ok());
    app.or(Some(path))
}

struct Search {
    frame: u32,
    app: Option<u32>,
}

unsafe extern "system" fn find_app(window: HWND, search: LPARAM) -> BOOL {
    // SAFETY: `app_path` passes a pointer to its search and waits.
    let search = unsafe { &mut *(search.0 as *mut Search) };
    search.app = process::id_of(window).filter(|&id| id != search.frame);
    // Goes on until there is one.
    search.app.is_none().into()
}

/// The file name without `.exe`.
fn program(path: &str) -> Option<&str> {
    Path::new(path).file_stem()?.to_str()
}

/// What the .exe says it is, like `Microsoft Edge`.
fn description(path: &str) -> Option<String> {
    let path = wide(path);
    let path = PCWSTR(path.as_ptr());
    // SAFETY: Windows fills `info`, and `find` only returns pointers into it.
    unsafe {
        let size = GetFileVersionInfoSizeW(path, None);
        if size == 0 {
            return None;
        }
        let mut info = vec![0_u8; size as usize];
        GetFileVersionInfoW(path, None, size, info.as_mut_ptr().cast()).ok()?;

        let find = |what: PCWSTR| {
            let mut found: *mut c_void = ptr::null_mut();
            let mut length = 0;
            let is_there =
                VerQueryValueW(info.as_ptr().cast(), what, &mut found, &mut length).as_bool();
            (is_there && !found.is_null() && length > 0).then_some((found, length as usize))
        };
        let (language, bytes) = find(w!("\\VarFileInfo\\Translation"))?;
        if bytes < 4 {
            return None;
        }
        let [language, encoding] = ptr::read_unaligned(language.cast::<[u16; 2]>());
        let place = wide(&format!(
            "\\StringFileInfo\\{language:04x}{encoding:04x}\\FileDescription"
        ));
        let (text, length) = find(PCWSTR(place.as_ptr()))?;
        let text = slice::from_raw_parts(text.cast::<u16>(), length);
        let text = String::from_utf16_lossy(text);
        let text = text.trim_end_matches('\0').trim();
        (!text.is_empty()).then(|| text.to_owned())
    }
}
