//! The real computer: Windows 10 and 11.
//!
//! The app runs on two threads. The first one owns everything the person sees, in [`app`].
//! The second one runs the server and is the only one that presses keys, in [`computer`].

mod address;
mod app;
mod computer;
mod dialog;
mod discovery;
mod process;
mod sound;
mod storage;
mod tray;

use windows::{
    Win32::{
        Foundation::{CloseHandle, ERROR_ALREADY_EXISTS, GetLastError, HANDLE},
        System::{
            SystemInformation::{ComputerNamePhysicalDnsHostname, GetComputerNameExW},
            Threading::CreateMutexW,
        },
    },
    core::{PWSTR, w},
};

use macremote_protocol::sanitized_name;

use crate::{store::Store, texts};
use dialog::Dialog;
use storage::Folder;

/// Runs the companion until the person quits it.
pub fn run() {
    // Kept until the end, so a second start notices the first one.
    let Some(_only_one) = OnlyOne::claim() else {
        return tell("", texts::ALREADY_RUNNING, texts::OK);
    };

    let opened = Folder::new().and_then(|folder| {
        let is_first_start = folder.is_empty()?;
        Ok((Store::open(folder)?, is_first_start))
    });
    let Ok((store, is_first_start)) = opened else {
        return tell(texts::CANNOT_READ, texts::CANNOT_READ_DETAILS, texts::QUIT);
    };

    // Windows asks about the firewall as soon as the server listens.
    if is_first_start {
        tell(
            texts::FIRST_START,
            texts::FIRST_START_DETAILS,
            texts::CONTINUE,
        );
    }

    let host = computer_name().unwrap_or_default();
    let name = sanitized_name(&host, texts::COMPUTER_FALLBACK_NAME);
    if let Err(error) = app::run(store, &name, &host, is_first_start) {
        tell("", &texts::unavailable(&error.to_string()), texts::QUIT);
    }
}

/// Shows a window with one button and waits until it's closed.
fn tell(heading: &str, text: &str, close: &'static str) {
    let dialog = Dialog {
        heading: heading.into(),
        text: text.into(),
        action: None,
        close,
    };
    dialog.show();
}

/// Belongs to the only companion that runs in this session.
struct OnlyOne(HANDLE);

impl OnlyOne {
    fn claim() -> Option<Self> {
        // SAFETY: Takes a constant name. The last error is read before anything else runs.
        let (mutex, error) = unsafe {
            let mutex = CreateMutexW(None, false, w!("Local\\MacRemoteCompanion"));
            (mutex, GetLastError())
        };
        // Without the mutex, two companions are better than none.
        let mutex = Self(mutex.unwrap_or_default());
        (error != ERROR_ALREADY_EXISTS).then_some(mutex)
    }
}

impl Drop for OnlyOne {
    fn drop(&mut self) {
        if !self.0.is_invalid() {
            // SAFETY: The handle is ours and nobody uses it after this.
            let _ = unsafe { CloseHandle(self.0) };
        }
    }
}

/// The name that people see in Windows' settings, in upper and lower case.
fn computer_name() -> Option<String> {
    let mut name = [0; 256];
    let mut length = name.len() as u32;
    let buffer = PWSTR(name.as_mut_ptr());
    // SAFETY: `length` is the size of the buffer. Windows sets it to the length of the name.
    unsafe { GetComputerNameExW(ComputerNamePhysicalDnsHostname, Some(buffer), &mut length) }
        .ok()?;
    Some(String::from_utf16_lossy(name.get(..length as usize)?))
}

/// Text as Windows wants it, with a zero at the end.
fn wide(text: &str) -> Vec<u16> {
    text.encode_utf16().chain([0]).collect()
}
