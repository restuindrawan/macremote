//! MacRemote's messages, pairing, sign-in and encryption.
//!
//! Does exactly what the Swift package `packages/MacRemoteProtocol` does, so a phone
//! can't tell the computers apart. `protocol/vectors.json` holds what that package
//! produces, and `tests/vectors.rs` checks this library against every case in it.
//!
//! The names on the wire stay as they are: a Windows PC also sends `macID`, `macName`
//! and `mac.status`.

#[macro_use]
mod names;

mod auth;
mod channel;
mod command;
mod crypto;
mod envelope;
mod error;
mod frame;
mod handshake;
mod json;
mod pairing;
mod recent;
mod text;

pub use auth::{AuthClient, AuthServer};
pub use channel::SecureChannel;
pub use command::{
    Command, Key, KeyModifier, MediaAction, MouseButton, NavigationAction, SystemAction,
    VolumeAction,
};
pub use crypto::{Ephemeral, Secret};
pub use envelope::{AppInfo, ComputerStatus, Envelope, Event, NowPlaying, Response, probe_id};
pub use error::{ErrorCode, ErrorInfo, ProtocolError};
pub use frame::{Frame, HEADER_SIZE};
pub use handshake::{
    AuthChallenge, AuthHello, AuthResponse, FailureCode, HandshakeFailure, HandshakeMessage,
    PairChallenge, PairComplete, PairRequest, PairReveal,
};
pub use pairing::{PairingClient, PairingResult, PairingServer};
pub use recent::RecentResponses;
pub use text::{is_identifier, sanitized_name};

/// Carried in every message. Any other version is refused.
pub const VERSION: i64 = 1;
/// What phones look for on the local network.
pub const SERVICE_TYPE: &str = "_macremote._tcp";
/// The port to try first. Phones use it when someone types an address.
pub const DEFAULT_PORT: u16 = 47863;

/// Keys of the discovery record. It never carries secrets.
pub mod txt_key {
    /// Random, stable identifier of this computer.
    pub const COMPUTER_ID: &str = "id";
    pub const VERSION: &str = "v";
}

pub mod limits {
    /// Largest frame either side sends.
    pub const FRAME_BYTES: usize = 1024 * 1024;
    /// Largest frame a computer accepts from a phone.
    pub const COMMAND_FRAME_BYTES: usize = 16 * 1024;
    /// Largest plain handshake message.
    pub const HANDSHAKE_BYTES: usize = 4 * 1024;
    /// Counted in characters as people see them, like every text limit here.
    pub const TEXT_LENGTH: usize = 512;
    pub const NAME_LENGTH: usize = 64;
    pub const IDENTIFIER_LENGTH: usize = 128;
    pub const POINTER_DELTA: f64 = 2_000.0;
    pub const CLICK_COUNT: i64 = 3;
    pub const MODIFIERS: usize = 4;
    /// Public keys, nonces, proofs and derived keys.
    pub const KEY_BYTES: usize = 32;
}
