use windows::{
    Win32::{
        Foundation::{HWND, LPARAM, WPARAM},
        System::LibraryLoader::GetModuleHandleW,
        UI::{
            Controls::{LIM_SMALL, LoadIconMetric},
            Shell::{
                NIF_ICON, NIF_INFO, NIF_MESSAGE, NIF_SHOWTIP, NIF_TIP, NIIF_NONE, NIM_ADD,
                NIM_DELETE, NIM_MODIFY, NIM_SETVERSION, NOTIFY_ICON_DATA_FLAGS,
                NOTIFY_ICON_MESSAGE, NOTIFYICON_VERSION_4, NOTIFYICONDATAW, Shell_NotifyIconW,
            },
            WindowsAndMessaging::{
                AppendMenuW, CreatePopupMenu, DestroyIcon, DestroyMenu, HICON, HMENU,
                IDI_APPLICATION, LoadIconW, MF_CHECKED, MF_GRAYED, MF_POPUP, MF_SEPARATOR,
                MF_STRING, PostMessageW, SetForegroundWindow, TPM_BOTTOMALIGN, TPM_NONOTIFY,
                TPM_RETURNCMD, TPM_RIGHTBUTTON, TrackPopupMenu, WM_NULL,
            },
        },
    },
    core::{PCWSTR, Result},
};

use super::wide;
use crate::menu::{Action, Item};

/// The number of the app's icon in the .exe, see `build.rs`.
const APP_ICON: PCWSTR = PCWSTR(1 as _);

/// The icon next to the clock.
pub struct Tray {
    window: HWND,
    /// What the icon's clicks arrive as.
    message: u32,
    icon: HICON,
    is_own_icon: bool,
    tooltip: &'static str,
}

impl Tray {
    pub fn new(window: HWND, message: u32, tooltip: &'static str) -> Self {
        // SAFETY: Both load an icon by its number, the second one from Windows itself.
        let (icon, is_own_icon) = unsafe {
            let own = GetModuleHandleW(None)
                .and_then(|module| LoadIconMetric(Some(module.into()), APP_ICON, LIM_SMALL));
            match own {
                Ok(icon) => (icon, true),
                Err(_) => (LoadIconW(None, IDI_APPLICATION).unwrap_or_default(), false),
            }
        };
        let tray = Self {
            window,
            message,
            icon,
            is_own_icon,
            tooltip,
        };
        tray.add();
        tray
    }

    /// Adds the icon, or does nothing when it's there.
    pub fn add(&self) {
        self.tell(NIM_ADD, self.appearance());
        self.tell(NIM_SETVERSION, self.data(NOTIFY_ICON_DATA_FLAGS(0)));
    }

    pub fn set_tooltip(&mut self, tooltip: &'static str) {
        if self.tooltip != tooltip {
            self.tooltip = tooltip;
            self.tell(NIM_MODIFY, self.appearance());
        }
    }

    pub fn notify(&self, title: &str, text: &str) {
        let mut data = self.data(NIF_INFO);
        fill(&mut data.szInfoTitle, title);
        fill(&mut data.szInfo, text);
        data.dwInfoFlags = NIIF_NONE;
        self.tell(NIM_MODIFY, data);
    }

    fn appearance(&self) -> NOTIFYICONDATAW {
        let mut data = self.data(NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP);
        data.uCallbackMessage = self.message;
        data.hIcon = self.icon;
        fill(&mut data.szTip, self.tooltip);
        data
    }

    fn data(&self, flags: NOTIFY_ICON_DATA_FLAGS) -> NOTIFYICONDATAW {
        let mut data = NOTIFYICONDATAW {
            cbSize: size_of::<NOTIFYICONDATAW>() as u32,
            hWnd: self.window,
            uID: 1,
            uFlags: flags,
            ..Default::default()
        };
        data.Anonymous.uVersion = NOTIFYICON_VERSION_4;
        data
    }

    fn tell(&self, message: NOTIFY_ICON_MESSAGE, data: NOTIFYICONDATAW) {
        // Fails while the taskbar isn't there. It announces itself when it's back.
        // SAFETY: `data` is complete and has its size.
        let _ = unsafe { Shell_NotifyIconW(message, &data) };
    }
}

impl Drop for Tray {
    fn drop(&mut self) {
        self.tell(NIM_DELETE, self.data(NOTIFY_ICON_DATA_FLAGS(0)));
        if self.is_own_icon {
            // SAFETY: It's ours, and nothing shows it any more.
            let _ = unsafe { DestroyIcon(self.icon) };
        }
    }
}

/// Copies as much as fits. The zero at the end is there already.
fn fill(target: &mut [u16], text: &str) {
    let room = target.len() - 1;
    for (target, unit) in target[..room].iter_mut().zip(text.encode_utf16()) {
        *target = unit;
    }
}

/// Shows the menu at this place and waits until the person has chosen something or closed it.
pub fn choose(window: HWND, items: &[Item], x: i32, y: i32) -> Option<Action> {
    let mut actions = vec![];
    let menu = Menu::new(items, &mut actions).ok()?;
    // SAFETY: The window belongs to this thread, and the menu exists.
    let number = unsafe {
        // Without both of these, the menu stays open when the person clicks somewhere else.
        let _ = SetForegroundWindow(window);
        let number = TrackPopupMenu(
            menu.0,
            TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN,
            x,
            y,
            None,
            window,
            None,
        );
        let _ = PostMessageW(Some(window), WM_NULL, WPARAM(0), LPARAM(0));
        number.0
    };
    // 0 means that nothing was chosen.
    let index = usize::try_from(number).ok()?.checked_sub(1)?;
    actions.get(index).cloned().cloned()
}

struct Menu(HMENU);

impl Menu {
    /// Item number 1 stands for the first action, and so on.
    fn new<'a>(items: &'a [Item], actions: &mut Vec<&'a Action>) -> Result<Self> {
        // SAFETY: Texts stay valid during the calls, which copy them. A menu inside another
        // one belongs to that one as soon as it's added.
        unsafe {
            let menu = Self(CreatePopupMenu()?);
            for item in items {
                match item {
                    Item::Text(text) => {
                        let text = label(text);
                        AppendMenuW(menu.0, MF_STRING | MF_GRAYED, 0, PCWSTR(text.as_ptr()))?;
                    }
                    Item::Choice {
                        label: text,
                        is_checked,
                        action,
                    } => {
                        actions.push(action);
                        let mut flags = MF_STRING;
                        if *is_checked {
                            flags |= MF_CHECKED;
                        }
                        let text = label(text);
                        AppendMenuW(menu.0, flags, actions.len(), PCWSTR(text.as_ptr()))?;
                    }
                    Item::Menu { label: text, items } => {
                        let inside = Self::new(items, actions)?;
                        let text = label(text);
                        let handle = inside.0.0 as usize;
                        AppendMenuW(menu.0, MF_POPUP, handle, PCWSTR(text.as_ptr()))?;
                        std::mem::forget(inside);
                    }
                    Item::Separator => AppendMenuW(menu.0, MF_SEPARATOR, 0, PCWSTR::null())?,
                }
            }
            Ok(menu)
        }
    }
}

impl Drop for Menu {
    fn drop(&mut self) {
        // SAFETY: It's ours, and it's closed.
        let _ = unsafe { DestroyMenu(self.0) };
    }
}

/// A single `&` would underline the next letter.
fn label(text: &str) -> Vec<u16> {
    wide(&text.replace('&', "&&"))
}
