use chacha20poly1305::{
    ChaCha20Poly1305, KeyInit, Nonce,
    aead::{Aead, Payload},
};

use crate::{ProtocolError, Secret};

const COUNTER_BYTES: usize = 8;
const TAG_BYTES: usize = 16;

/// The encrypted session.
///
/// A frame is `counter (8 bytes, big-endian) ‖ ciphertext ‖ tag (16 bytes)`, sealed with
/// ChaCha20-Poly1305 and the counter as nonce. Counters have to arrive strictly in order, so
/// repeated, reordered or changed frames are refused.
pub struct SecureChannel {
    send: Direction,
    receive: Direction,
}

struct Direction {
    cipher: ChaCha20Poly1305,
    next: u64,
}

impl Direction {
    fn new(key: &Secret) -> Self {
        Self {
            cipher: ChaCha20Poly1305::new(key.as_bytes().into()),
            next: 0,
        }
    }
}

impl SecureChannel {
    pub(crate) fn new(send: &Secret, receive: &Secret) -> Self {
        Self {
            send: Direction::new(send),
            receive: Direction::new(receive),
        }
    }

    pub fn seal(&mut self, message: &[u8]) -> Vec<u8> {
        let counter = self.send.next.to_be_bytes();
        self.send.next += 1;
        let sealed = self
            .send
            .cipher
            .encrypt(
                &nonce(counter),
                Payload {
                    msg: message,
                    aad: &extra_data(counter),
                },
            )
            .expect("messages are far below the cipher's limit");
        [counter.as_slice(), &sealed].concat()
    }

    /// The expected counter stays the same when a frame is refused.
    pub fn open(&mut self, frame: &[u8]) -> Result<Vec<u8>, ProtocolError> {
        if frame.len() < COUNTER_BYTES + TAG_BYTES {
            return Err(ProtocolError::DecryptionFailed);
        }
        let (counter, sealed) = frame
            .split_first_chunk::<COUNTER_BYTES>()
            .ok_or(ProtocolError::DecryptionFailed)?;
        if u64::from_be_bytes(*counter) != self.receive.next {
            return Err(ProtocolError::ReplayDetected);
        }
        let message = self
            .receive
            .cipher
            .decrypt(
                &nonce(*counter),
                Payload {
                    msg: sealed,
                    aad: &extra_data(*counter),
                },
            )
            .map_err(|_| ProtocolError::DecryptionFailed)?;
        self.receive.next += 1;
        Ok(message)
    }
}

fn nonce(counter: [u8; COUNTER_BYTES]) -> Nonce {
    let mut nonce = [0; 12];
    nonce[4..].copy_from_slice(&counter);
    nonce.into()
}

fn extra_data(counter: [u8; COUNTER_BYTES]) -> Vec<u8> {
    [counter.as_slice(), b"macremote.frame.v1"].concat()
}
