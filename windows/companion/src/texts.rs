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
pub const NO_SOUND_OUTPUT: &str = "This PC has no sound output device.";

pub fn volume_is_fixed(device: Option<&str>) -> String {
    let device = device.unwrap_or("this device");
    format!(
        "The current output ({device}) doesn’t allow volume control from the PC. \
         Use your TV or speaker remote."
    )
}
