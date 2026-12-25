//! Sign-in: runs on every connection of a paired phone.
//!
//! Both sides add a fresh key and nonce. The proofs and session keys come from the paired
//! credential and that fresh exchange, so each side proves who it is, and a credential that
//! leaks later doesn't open old sessions.

use zeroize::Zeroize;

use crate::{
    ProtocolError, Secret, SecureChannel,
    crypto::{self, Ephemeral, Transcript},
    handshake::{AuthChallenge, AuthHello, AuthResponse},
    limits::KEY_BYTES,
};

struct SessionKeys {
    proof: Secret,
    phone_to_computer: Secret,
    computer_to_phone: Secret,
    hash: [u8; KEY_BYTES],
}

impl SessionKeys {
    /// Phone first, computer second, in both lists.
    fn derive(
        credential: &Secret,
        shared: &[u8; KEY_BYTES],
        device_id: &str,
        computer_id: &str,
        public_keys: [&[u8]; 2],
        nonces: [&[u8]; 2],
    ) -> Self {
        let hash = Transcript::new("macremote.auth.v1")
            .add(device_id)
            .add(computer_id)
            .add(public_keys[0])
            .add(public_keys[1])
            .add(nonces[0])
            .add(nonces[1])
            .hash();

        let mut material = [0; KEY_BYTES * 2];
        material[..KEY_BYTES].copy_from_slice(credential.as_bytes());
        material[KEY_BYTES..].copy_from_slice(shared);
        let keys = Self {
            proof: crypto::derive(&material, &hash, "macremote.auth.proof.v1"),
            phone_to_computer: crypto::derive(&material, &hash, "macremote.session.c2s.v1"),
            computer_to_phone: crypto::derive(&material, &hash, "macremote.session.s2c.v1"),
            hash,
        };
        material.zeroize();
        keys
    }
}

/// The computer's side.
pub struct AuthServer {
    keys: SessionKeys,
    challenge: AuthChallenge,
}

impl AuthServer {
    pub fn new(
        computer_id: &str,
        computer_name: &str,
        hello: &AuthHello,
        credential: &Secret,
        own: Ephemeral,
    ) -> Result<Self, ProtocolError> {
        crypto::check_identifier(&hello.device_id, "device identifier")?;
        crypto::check_nonce(&hello.nonce)?;
        let shared = own.agree(&hello.public_key)?;
        let keys = SessionKeys::derive(
            credential,
            shared.as_bytes(),
            &hello.device_id,
            computer_id,
            [&hello.public_key, own.public_key()],
            [&hello.nonce, own.nonce()],
        );
        let challenge = AuthChallenge {
            computer_id: computer_id.to_owned(),
            computer_name: computer_name.to_owned(),
            public_key: own.public_key().to_vec(),
            nonce: own.nonce().to_vec(),
            proof: crypto::mac(&keys.proof, "server", &keys.hash).into(),
        };
        Ok(Self { keys, challenge })
    }

    pub fn challenge(&self) -> &AuthChallenge {
        &self.challenge
    }

    /// Checks the phone's proof and opens the encrypted channel.
    pub fn finish(&self, response: &AuthResponse) -> Result<SecureChannel, ProtocolError> {
        if !crypto::verify_mac(&response.proof, &self.keys.proof, "client", &self.keys.hash) {
            return Err(ProtocolError::InvalidProof);
        }
        Ok(SecureChannel::new(
            &self.keys.computer_to_phone,
            &self.keys.phone_to_computer,
        ))
    }
}

/// The phone's side.
pub struct AuthClient {
    device_id: String,
    computer_id: String,
    credential: Secret,
    own: Ephemeral,
}

impl AuthClient {
    pub fn new(device_id: &str, computer_id: &str, credential: Secret, own: Ephemeral) -> Self {
        Self {
            device_id: device_id.to_owned(),
            computer_id: computer_id.to_owned(),
            credential,
            own,
        }
    }

    pub fn hello(&self) -> AuthHello {
        AuthHello {
            device_id: self.device_id.clone(),
            public_key: self.own.public_key().to_vec(),
            nonce: self.own.nonce().to_vec(),
        }
    }

    /// Checks the computer's proof, answers it and opens the encrypted channel.
    pub fn finish(
        &self,
        challenge: &AuthChallenge,
    ) -> Result<(AuthResponse, SecureChannel), ProtocolError> {
        if challenge.computer_id != self.computer_id {
            return Err(ProtocolError::UnexpectedPeer);
        }
        crypto::check_nonce(&challenge.nonce)?;
        let shared = self.own.agree(&challenge.public_key)?;
        let keys = SessionKeys::derive(
            &self.credential,
            shared.as_bytes(),
            &self.device_id,
            &challenge.computer_id,
            [self.own.public_key(), &challenge.public_key],
            [self.own.nonce(), &challenge.nonce],
        );
        if !crypto::verify_mac(&challenge.proof, &keys.proof, "server", &keys.hash) {
            return Err(ProtocolError::InvalidProof);
        }
        let response = AuthResponse {
            proof: crypto::mac(&keys.proof, "client", &keys.hash).into(),
        };
        let channel = SecureChannel::new(&keys.phone_to_computer, &keys.computer_to_phone);
        Ok((response, channel))
    }
}
