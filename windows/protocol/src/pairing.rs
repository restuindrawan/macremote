//! Pairing: a key exchange that a person confirms by comparing six digits.
//!
//! The phone first sends a commitment to its key and nonce and shows them only after the
//! computer has sent its own. So nobody in between can try keys until the digits match.

use crate::{
    ProtocolError, Secret,
    crypto::{self, Ephemeral, Transcript},
    handshake::{PairChallenge, PairComplete, PairRequest, PairReveal},
    limits::KEY_BYTES,
    text,
};

/// A finished key exchange. Nothing is trusted before the person confirms the code.
pub struct PairingResult {
    pub peer_id: String,
    pub peer_name: String,
    /// The long-term secret of this phone and this computer.
    pub credential: Secret,
    code: String,
    hash: [u8; KEY_BYTES],
}

impl PairingResult {
    /// The six digits both devices show.
    pub fn code(&self) -> &str {
        &self.code
    }

    /// The digits in two groups, for example “482 913”.
    pub fn formatted_code(&self) -> String {
        format!("{} {}", &self.code[..3], &self.code[3..])
    }

    /// What the computer sends once the person has confirmed.
    pub fn completion(&self) -> PairComplete {
        PairComplete {
            confirmation: crypto::mac(&self.credential, CONFIRM, &self.hash).into(),
        }
    }

    /// The phone's check that the computer has the same credential.
    pub fn verify(&self, complete: &PairComplete) -> Result<(), ProtocolError> {
        if crypto::verify_mac(
            &complete.confirmation,
            &self.credential,
            CONFIRM,
            &self.hash,
        ) {
            Ok(())
        } else {
            Err(ProtocolError::InvalidProof)
        }
    }
}

const CONFIRM: &str = "macremote.pair.confirm.v1";

fn commitment(public_key: &[u8], nonce: &[u8]) -> [u8; KEY_BYTES] {
    crypto::sha256(&[b"macremote.pair.commitment.v1", public_key, nonce])
}

/// The computer's side.
pub struct PairingServer {
    computer_id: String,
    computer_name: String,
    request: PairRequest,
    own: Ephemeral,
}

impl PairingServer {
    pub fn new(
        computer_id: &str,
        computer_name: &str,
        request: PairRequest,
        own: Ephemeral,
    ) -> Result<Self, ProtocolError> {
        crypto::check_identifier(&request.device_id, "device identifier")?;
        if request.commitment.len() != KEY_BYTES {
            return Err(ProtocolError::malformed("Invalid commitment."));
        }
        Ok(Self {
            computer_id: computer_id.to_owned(),
            computer_name: computer_name.to_owned(),
            request,
            own,
        })
    }

    pub fn challenge(&self) -> PairChallenge {
        PairChallenge {
            computer_id: self.computer_id.clone(),
            computer_name: self.computer_name.clone(),
            public_key: self.own.public_key().to_vec(),
            nonce: self.own.nonce().to_vec(),
        }
    }

    pub fn finish(&self, reveal: &PairReveal) -> Result<PairingResult, ProtocolError> {
        crypto::check_nonce(&reveal.nonce)?;
        let shared = self.own.agree(&reveal.public_key)?;
        let expected = commitment(&reveal.public_key, &reveal.nonce);
        if !crypto::equal(&expected, &self.request.commitment) {
            return Err(ProtocolError::CommitmentMismatch);
        }

        let hash = transcript(
            &self.request.device_id,
            &self.computer_id,
            [&reveal.public_key, self.own.public_key()],
            [&reveal.nonce, self.own.nonce()],
        );
        Ok(result(
            shared.as_bytes(),
            hash,
            self.request.device_id.clone(),
            text::sanitized_name(&self.request.device_name, "Phone"),
        ))
    }
}

/// The phone's side.
pub struct PairingClient {
    device_id: String,
    device_name: String,
    own: Ephemeral,
}

impl PairingClient {
    pub fn new(device_id: &str, device_name: &str, own: Ephemeral) -> Self {
        Self {
            device_id: device_id.to_owned(),
            device_name: text::sanitized_name(device_name, "Phone"),
            own,
        }
    }

    pub fn request(&self) -> PairRequest {
        PairRequest {
            device_id: self.device_id.clone(),
            device_name: self.device_name.clone(),
            commitment: commitment(self.own.public_key(), self.own.nonce()).into(),
        }
    }

    pub fn finish(
        &self,
        challenge: &PairChallenge,
    ) -> Result<(PairReveal, PairingResult), ProtocolError> {
        crypto::check_identifier(&challenge.computer_id, "computer identifier")?;
        crypto::check_nonce(&challenge.nonce)?;
        let shared = self.own.agree(&challenge.public_key)?;

        let hash = transcript(
            &self.device_id,
            &challenge.computer_id,
            [self.own.public_key(), &challenge.public_key],
            [self.own.nonce(), &challenge.nonce],
        );
        let reveal = PairReveal {
            public_key: self.own.public_key().to_vec(),
            nonce: self.own.nonce().to_vec(),
        };
        let result = result(
            shared.as_bytes(),
            hash,
            challenge.computer_id.clone(),
            text::sanitized_name(&challenge.computer_name, "Computer"),
        );
        Ok((reveal, result))
    }
}

/// Phone first, computer second, in both lists.
fn transcript(
    device_id: &str,
    computer_id: &str,
    public_keys: [&[u8]; 2],
    nonces: [&[u8]; 2],
) -> [u8; KEY_BYTES] {
    Transcript::new("macremote.pair.v1")
        .add(device_id)
        .add(computer_id)
        .add(public_keys[0])
        .add(public_keys[1])
        .add(nonces[0])
        .add(nonces[1])
        .hash()
}

fn result(
    shared: &[u8; KEY_BYTES],
    hash: [u8; KEY_BYTES],
    peer_id: String,
    peer_name: String,
) -> PairingResult {
    let code_key = crypto::derive(shared, &hash, "macremote.pair.code.v1");
    let digest = crypto::mac(&code_key, "", &hash);
    let number = u32::from_be_bytes([digest[0], digest[1], digest[2], digest[3]]) % 1_000_000;
    PairingResult {
        peer_id,
        peer_name,
        credential: crypto::derive(shared, &hash, "macremote.pair.credential.v1"),
        code: format!("{number:06}"),
        hash,
    }
}
