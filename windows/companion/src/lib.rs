//! MacRemote for Windows: phones on the same network pair with this PC and control it.
//!
//! Behaves like the Mac companion in `apps/MacRemote-macOS`, so the released iPhone app
//! works with it. From the network to the keys:
//!
//! - [`server`] accepts phones and moves frames between them and the hub.
//! - [`hub`] holds every session, limit and timer. It does no input or output itself and is
//!   told the time, so tests can try all of it without waiting.
//! - [`controls`] turns commands into keys, pointer moves and volume changes.
//! - [`menu`] is what the person sees behind the icon next to the clock.
//! - [`computer`] is all the companion needs from the system: `win32` is the real one and
//!   [`pretend`] one that only tells what it would do, on any system.

#![deny(unsafe_code)]

pub mod computer;
pub mod controls;
pub mod hub;
pub mod keys;
pub mod menu;
mod pairing;
pub mod pretend;
pub mod server;
mod session;
pub mod store;
pub mod texts;
#[cfg(windows)]
#[allow(unsafe_code)]
pub mod win32;
pub mod win32_parts;
