use std::{
    ffi::c_void,
    sync::{Arc, Mutex, PoisonError},
    thread,
};

use windows::{
    Win32::{
        Foundation::{HWND, LPARAM, S_OK, WPARAM},
        UI::{
            Controls::{
                TASKDIALOG_BUTTON, TASKDIALOG_NOTIFICATIONS, TASKDIALOGCONFIG,
                TDF_ALLOW_DIALOG_CANCELLATION, TDF_SIZE_TO_CONTENT, TDM_CLICK_BUTTON, TDN_CREATED,
                TDN_DESTROYED, TaskDialogIndirect,
            },
            WindowsAndMessaging::{
                HWND_TOPMOST, IDCANCEL, PostMessageW, SWP_NOMOVE, SWP_NOSIZE, SetForegroundWindow,
                SetWindowPos,
            },
        },
    },
    core::{HRESULT, PCWSTR},
};

use super::wide;
use crate::texts;

const ACTION: i32 = 100;

/// A window with a question or a hint.
#[derive(Default)]
pub struct Dialog {
    /// Empty for a window with only a text.
    pub heading: String,
    pub text: String,
    /// The button that does something. Nothing for a window that only tells something.
    pub action: Option<&'static str>,
    /// The other button. Enter, Esc and closing the window count as this one.
    pub close: &'static str,
}

impl Dialog {
    /// Shows it on a thread of its own, so nothing else has to wait for the answer: every
    /// window can be answered or closed while others are open. `answered` learns whether the
    /// person chose the action.
    pub fn open(self, answered: impl FnOnce(bool) + Send + 'static) -> OpenDialog {
        let open = OpenDialog::default();
        let window = open.window.clone();
        let thread = thread::Builder::new().name("dialog".into());
        // If there is no thread, `answered` is dropped, and the question ends unanswered.
        let _ = thread.spawn(move || answered(self.run(&window)));
        open
    }

    /// Shows it and waits until it's closed.
    pub fn show(self) {
        self.run(&Mutex::default());
    }

    fn run(self, window: &Mutex<Window>) -> bool {
        let title = wide(texts::APP_NAME);
        let heading = wide(&self.heading);
        let text = wide(&self.text);
        let action = self.action.map(wide);
        let close = wide(self.close);

        let mut buttons = vec![];
        if let Some(action) = &action {
            buttons.push(TASKDIALOG_BUTTON {
                nButtonID: ACTION,
                pszButtonText: PCWSTR(action.as_ptr()),
            });
        }
        buttons.push(TASKDIALOG_BUTTON {
            nButtonID: IDCANCEL.0,
            pszButtonText: PCWSTR(close.as_ptr()),
        });
        let config = TASKDIALOGCONFIG {
            cbSize: size_of::<TASKDIALOGCONFIG>() as u32,
            dwFlags: TDF_ALLOW_DIALOG_CANCELLATION | TDF_SIZE_TO_CONTENT,
            pszWindowTitle: PCWSTR(title.as_ptr()),
            pszMainInstruction: if self.heading.is_empty() {
                PCWSTR::null()
            } else {
                PCWSTR(heading.as_ptr())
            },
            pszContent: PCWSTR(text.as_ptr()),
            cButtons: buttons.len() as u32,
            pButtons: buttons.as_ptr(),
            nDefaultButton: IDCANCEL.0,
            pfCallback: Some(happened),
            lpCallbackData: (&raw const *window) as isize,
            ..Default::default()
        };
        let mut chosen = IDCANCEL.0;
        // SAFETY: All texts, the buttons and `window` stay valid until the call returns.
        let result = unsafe { TaskDialogIndirect(&config, Some(&mut chosen), None, None) };
        result.is_ok() && chosen == ACTION
    }
}

/// Closes the dialog when it's dropped, which counts as not choosing the action.
#[derive(Default)]
pub struct OpenDialog {
    window: Arc<Mutex<Window>>,
}

impl Drop for OpenDialog {
    fn drop(&mut self) {
        let mut window = self.window.lock().unwrap_or_else(PoisonError::into_inner);
        window.must_close = true;
        window.close();
    }
}

#[derive(Default)]
struct Window {
    /// The window's handle while it's open. A number, because handles stay on their thread.
    handle: Option<isize>,
    must_close: bool,
}

impl Window {
    fn close(&self) {
        if let Some(handle) = self.handle {
            let button = WPARAM(IDCANCEL.0 as usize);
            // SAFETY: The handle is only here while the window exists.
            let _ = unsafe {
                PostMessageW(
                    Some(HWND(handle as *mut c_void)),
                    TDM_CLICK_BUTTON.0 as u32,
                    button,
                    LPARAM(0),
                )
            };
        }
    }
}

/// Windows tells here what happens to a dialog.
unsafe extern "system" fn happened(
    handle: HWND,
    notification: u32,
    _: WPARAM,
    _: LPARAM,
    window: isize,
) -> HRESULT {
    // SAFETY: `Dialog::run` passes it and stays until the dialog is gone.
    let window = unsafe { &*(window as *const Mutex<Window>) };
    let mut window = window.lock().unwrap_or_else(PoisonError::into_inner);
    match TASKDIALOG_NOTIFICATIONS(notification as i32) {
        TDN_CREATED => {
            window.handle = Some(handle.0 as isize);
            if window.must_close {
                window.close();
            }
            // Setting the position sends messages to this thread, which end up here again.
            drop(window);
            // SAFETY: The dialog has just been created on this thread.
            unsafe {
                // Windows may keep another app in front. Then this one is at least visible.
                let _ = SetWindowPos(
                    handle,
                    Some(HWND_TOPMOST),
                    0,
                    0,
                    0,
                    0,
                    SWP_NOMOVE | SWP_NOSIZE,
                );
                let _ = SetForegroundWindow(handle);
            }
        }
        TDN_DESTROYED => window.handle = None,
        _ => {}
    }
    S_OK
}
