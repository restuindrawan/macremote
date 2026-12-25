//! Every sentence the companion shows, on phones and on the PC, so the wording can change in
//! one place.

/// Shown when the system doesn't tell the PC's name.
pub const COMPUTER_FALLBACK_NAME: &str = "Windows PC";

// Pairing and sign-in, shown on the phone.
pub const PAIRING_OFF: &str = "Pairing is turned off on this PC.";
pub const PAIRING_BUSY: &str = "Another device is pairing.";
pub const PAIRING_TOO_OFTEN: &str = "Too many pairing attempts.";
pub const PAIRING_INVALID: &str = "Invalid pairing request.";
pub const PAIRING_UNVERIFIED: &str = "The pairing exchange couldn’t be verified.";
pub const PAIRING_DECLINED: &str = "Pairing was declined on the PC.";
pub const PAIRING_UNANSWERED: &str = "Nobody confirmed the code on the PC.";
pub const UNKNOWN_PHONE: &str = "This phone isn’t paired with this PC.";
pub const SIGN_IN_INVALID: &str = "Invalid authentication request.";
pub const SIGN_IN_FAILED: &str = "Authentication failed.";
pub const SETUP_TOO_SLOW: &str = "The connection took too long to set up.";
pub const UNREADABLE: &str = "The message couldn’t be read.";
pub const UNEXPECTED_STEP: &str = "Unexpected handshake step.";

pub fn other_version(own: i64) -> String {
    format!("This PC speaks protocol version {own}.")
}

// Answers to commands, shown on the phone.
pub const NO_APPS: &str = "Opening apps doesn’t work on Windows PCs yet.";
pub const NO_SLEEP: &str = "Putting a Windows PC to sleep doesn’t work yet.";
pub const NO_DISPLAY_SLEEP: &str = "Turning off a Windows PC’s display doesn’t work yet.";
pub const INPUT_BLOCKED: &str =
    "Windows blocked the input. Unlock the PC or close the question that is open on it.";
pub const NO_APP_TO_QUIT: &str = "There’s no open app in front to quit.";
pub const NO_SOUND_OUTPUT: &str = "This PC has no sound output device.";

pub fn volume_is_fixed(device: Option<&str>) -> String {
    let device = device.unwrap_or("this device");
    format!(
        "The current output ({device}) doesn’t allow volume control from the PC. \
         Use your TV or speaker remote."
    )
}

pub fn volume_refused(error: impl std::fmt::Display) -> String {
    format!("Couldn’t change the volume (error {error}).")
}

/// `app` is nothing when Windows doesn't tell its name.
pub fn runs_as_administrator(app: Option<&str>) -> String {
    let app = app.unwrap_or("The app in front");
    format!(
        "{app} runs as administrator, so MacRemote can’t control it. \
         Use the PC’s own keyboard or mouse."
    )
}

// The menu behind the icon next to the clock.
pub const APP_NAME: &str = "MacRemote Companion";
pub const STARTING: &str = "Starting…";
pub const READY: &str = "Ready";
pub const ONE_PHONE_CONNECTED: &str = "1 phone connected";
pub const NOT_SAVED: &str =
    "Couldn’t save your phones. They may need to pair again after a restart.";
pub const PHONES: &str = "Phones";
pub const NO_PHONES: &str = "No Paired Phones";
pub const CONNECTED: &str = "Connected";
pub const NOT_CONNECTED: &str = "Not Connected";
pub const REMOVE_ELLIPSIS: &str = "Remove…";
pub const HOW_TO_PAIR: &str = "To pair, open MacRemote on your phone and choose this PC.";
pub const HOW_TO_PAIR_ANOTHER: &str =
    "To pair another phone, open MacRemote on it and choose this PC.";
pub const HOW_TO_ALLOW: &str = "Turn on Allow New Pairings to pair a phone.";
pub const ALLOW_PAIRING: &str = "Allow New Pairings";
pub const THIS_PC: &str = "This PC";
pub const NO_ADDRESS: &str = "Address: Not available";
pub const CANNOT_FIND: &str = "Phone Can’t Find This PC…";
pub const QUIT_APP: &str = "Quit MacRemote";
pub const TOOLTIP: &str = "MacRemote";
pub const TOOLTIP_CONNECTED: &str = "MacRemote, phone connected";

pub fn phones_connected(count: usize) -> String {
    format!("{count} phones connected")
}

pub fn unavailable(reason: &str) -> String {
    format!("Unavailable: {reason}")
}

pub fn name_line(name: &str) -> String {
    format!("Name: {name}")
}

pub fn address_line(address: &str) -> String {
    format!("Address: {address}")
}

// Windows and notifications on the PC.
pub const FIRST_START: &str = "Let your phone find this PC";
pub const FIRST_START_DETAILS: &str = "Windows may now ask whether MacRemote Companion can use \
     your network. Choose Allow. If you can pick a network type, pick Private.";
pub const CONTINUE: &str = "Continue";
pub const READY_TITLE: &str = "MacRemote is ready";
pub const ALREADY_RUNNING: &str = "MacRemote Companion is already running. Its icon is next to \
     the clock, maybe behind the ^ arrow.";
pub const PAIR: &str = "Pair";
pub const DO_NOT_PAIR: &str = "Don’t Pair";
pub const REMOVE_DETAILS: &str =
    "This phone will be disconnected and must pair again to control this PC.";
pub const REMOVE: &str = "Remove";
pub const CANCEL: &str = "Cancel";
pub const CANNOT_READ: &str = "MacRemote Companion can’t read its paired phones and has to quit.";
pub const CANNOT_READ_DETAILS: &str = "Restart the PC and try again. If that doesn’t help, delete \
     the folder %APPDATA%\\MacRemote and pair your phones again.";
pub const QUIT: &str = "Quit";
pub const OK: &str = "OK";

pub fn ready_details(name: &str) -> String {
    format!(
        "Open MacRemote on your phone and choose {name}. \
         The MacRemote icon is next to the clock, maybe behind the ^ arrow."
    )
}

pub fn pair_question(phone: &str) -> String {
    format!("Pair “{phone}”?")
}

pub fn pair_details(code: &str) -> String {
    format!(
        "Make sure your phone shows the same code. Paired phones can control this PC’s keyboard, \
         pointer, and media.\n\n{code}"
    )
}

pub fn remove_question(phone: &str) -> String {
    format!("Remove “{phone}”?")
}

/// The last step needs an address, so it's missing without one.
pub fn finding_help(address: Option<(&str, u16)>) -> String {
    let mut help = "1. Connect the phone and the PC to the same home network.\n\n\
         2. In Settings > Network & internet, open your Wi-Fi or Ethernet and choose Private \
         network. Only do this for a network you trust.\n\n\
         3. In Windows Security > Firewall & network protection > Allow an app through firewall, \
         choose Change settings and tick MacRemote Companion with Private. Windows may ask for an \
         administrator."
        .to_owned();
    if let Some((address, port)) = address {
        help += &format!(
            "\n\n4. Still not there? On the phone, choose Connect by Address and type {address} \
             and port {port}."
        );
    }
    help
}
