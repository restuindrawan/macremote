// Without it, Windows opens a console window next to the app.
#![cfg_attr(windows, windows_subsystem = "windows")]

#[cfg(windows)]
fn main() {
    companion::win32::run();
}

#[cfg(not(windows))]
fn main() {
    eprintln!(
        "MacRemote for Windows runs on Windows. To try phones with a pretend PC, run\n\
         cargo run -p companion --example pretend"
    );
    std::process::exit(1);
}
