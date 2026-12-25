//! The building blocks of pairing and sign-in: X25519, SHA-256, HKDF and HMAC.

use std::fmt;

use hkdf::Hkdf;
use hmac::{Hmac, KeyInit, Mac};
use sha2::{Digest, Sha256};
use subtle::ConstantTimeEq;
use x25519_dalek::{PublicKey, SharedSecret, StaticSecret};
use zeroize::Zeroize;

use crate::{ProtocolError, limits::KEY_BYTES, text};

/// 32 secret bytes. Wiped from memory after use, compared in constant time, never printed.
#[derive(Clone)]
pub struct Secret([u8; KEY_BYTES]);

impl Secret {
    pub fn new(bytes: [u8; KEY_BYTES]) -> Self {
        Self(bytes)
    }

    pub fn from_slice(bytes: &[u8]) -> Option<Self> {
        bytes.try_into().ok().map(Self)
    }

    pub fn as_bytes(&self) -> &[u8; KEY_BYTES] {
        &self.0
    }
}

impl Drop for Secret {
    fn drop(&mut self) {
        self.0.zeroize();
    }
}

impl PartialEq for Secret {
    fn eq(&self, other: &Self) -> bool {
        self.0.ct_eq(&other.0).into()
    }
}

impl Eq for Secret {}

impl fmt::Debug for Secret {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str("Secret(…)")
    }
}

/// A key pair and a nonce for one single exchange.
pub struct Ephemeral {
    private_key: StaticSecret,
    public_key: [u8; KEY_BYTES],
    nonce: [u8; KEY_BYTES],
}

impl Ephemeral {
    pub fn random() -> Self {
        let mut private_key = random_bytes();
        let ephemeral = Self::fixed(private_key, random_bytes());
        private_key.zeroize();
        ephemeral
    }

    /// Known values, only for checking the test data in `protocol/vectors.json`.
    pub fn fixed(private_key: [u8; KEY_BYTES], nonce: [u8; KEY_BYTES]) -> Self {
        let private_key = StaticSecret::from(private_key);
        let public_key = PublicKey::from(&private_key).to_bytes();
        Self {
            private_key,
            public_key,
            nonce,
        }
    }

    pub fn public_key(&self) -> &[u8; KEY_BYTES] {
        &self.public_key
    }

    pub fn nonce(&self) -> &[u8; KEY_BYTES] {
        &self.nonce
    }

    /// The secret shared with the owner of `public_key`. Keys that would always give the same
    /// secret are refused, as CryptoKit does.
    pub(crate) fn agree(&self, public_key: &[u8]) -> Result<SharedSecret, ProtocolError> {
        let invalid = || ProtocolError::malformed("Invalid public key.");
        let public_key: [u8; KEY_BYTES] = public_key.try_into().map_err(|_| invalid())?;
        let shared = self.private_key.diffie_hellman(&public_key.into());
        if shared.was_contributory() {
            Ok(shared)
        } else {
            Err(invalid())
        }
    }
}

/// The handshake values in a fixed order, each with its length in front, so derived keys
/// belong to exactly this exchange.
pub(crate) struct Transcript(Sha256);

impl Transcript {
    pub fn new(label: &str) -> Self {
        Self(Sha256::new()).add(label)
    }

    pub fn add(mut self, item: impl AsRef<[u8]>) -> Self {
        let item = item.as_ref();
        self.0.update((item.len() as u32).to_be_bytes());
        self.0.update(item);
        self
    }

    pub fn hash(self) -> [u8; KEY_BYTES] {
        self.0.finalize().into()
    }
}

pub(crate) fn random_bytes() -> [u8; KEY_BYTES] {
    let mut bytes = [0; KEY_BYTES];
    // Without random numbers nothing here is safe, so there is no way to go on.
    getrandom::fill(&mut bytes).expect("the system has a random number generator");
    bytes
}

pub(crate) fn sha256(parts: &[&[u8]]) -> [u8; KEY_BYTES] {
    let mut hash = Sha256::new();
    for part in parts {
        hash.update(part);
    }
    hash.finalize().into()
}

pub(crate) fn derive(material: &[u8], salt: &[u8], purpose: &str) -> Secret {
    let mut key = Secret([0; KEY_BYTES]);
    Hkdf::<Sha256>::new(Some(salt), material)
        .expand(purpose.as_bytes(), &mut key.0)
        .expect("32 bytes is a valid length");
    key
}

pub(crate) fn mac(key: &Secret, label: &str, data: &[u8]) -> [u8; KEY_BYTES] {
    start_mac(key, label, data).finalize().into_bytes().into()
}

/// Constant-time check of a code made by [`mac`].
pub(crate) fn verify_mac(code: &[u8], key: &Secret, label: &str, data: &[u8]) -> bool {
    start_mac(key, label, data).verify_slice(code).is_ok()
}

fn start_mac(key: &Secret, label: &str, data: &[u8]) -> Hmac<Sha256> {
    let mut mac = Hmac::<Sha256>::new_from_slice(&key.0).expect("any key length works");
    mac.update(label.as_bytes());
    mac.update(data);
    mac
}

pub(crate) fn equal(a: &[u8], b: &[u8]) -> bool {
    a.ct_eq(b).into()
}

pub(crate) fn check_nonce(nonce: &[u8]) -> Result<(), ProtocolError> {
    if nonce.len() == KEY_BYTES {
        Ok(())
    } else {
        Err(ProtocolError::malformed("Invalid nonce."))
    }
}

pub(crate) fn check_identifier(id: &str, what: &str) -> Result<(), ProtocolError> {
    if text::is_identifier(id) {
        Ok(())
    } else {
        Err(ProtocolError::malformed(format!("Invalid {what}.")))
    }
}
