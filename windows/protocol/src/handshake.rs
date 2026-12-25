//! Messages before the encrypted session starts. They travel as plain JSON and carry only
//! public keys, nonces and proofs, never secrets.

use serde_json::{Value, json};

use crate::{
    ProtocolError, VERSION,
    envelope::check_version,
    json::{self, Object, base64},
    limits,
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PairRequest {
    pub device_id: String,
    pub device_name: String,
    /// SHA-256 of the phone's public key and nonce, which it shows later.
    pub commitment: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PairChallenge {
    pub computer_id: String,
    pub computer_name: String,
    pub public_key: Vec<u8>,
    pub nonce: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PairReveal {
    pub public_key: Vec<u8>,
    pub nonce: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PairComplete {
    /// Shows that the computer has the same credential as the phone.
    pub confirmation: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AuthHello {
    pub device_id: String,
    pub public_key: Vec<u8>,
    pub nonce: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AuthChallenge {
    pub computer_id: String,
    pub computer_name: String,
    pub public_key: Vec<u8>,
    pub nonce: Vec<u8>,
    pub proof: Vec<u8>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AuthResponse {
    pub proof: Vec<u8>,
}

wire_names! {
    FailureCode {
        UnknownDevice = "unknownDevice",
        PairingRejected = "pairingRejected",
        PairingDisabled = "pairingDisabled",
        PairingBusy = "pairingBusy",
        RateLimited = "rateLimited",
        InvalidProof = "invalidProof",
        UnsupportedVersion = "unsupportedVersion",
        Timeout = "timeout",
        Malformed = "malformed",
        /// Any code this build doesn't know.
        Unknown = "unknown",
    }
}

/// Why the computer ends the handshake, as told to the phone.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct HandshakeFailure {
    pub code: FailureCode,
    pub message: String,
}

impl HandshakeFailure {
    pub fn new(code: FailureCode, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum HandshakeMessage {
    PairRequest(PairRequest),
    PairChallenge(PairChallenge),
    PairReveal(PairReveal),
    PairAwaitingApproval,
    PairComplete(PairComplete),
    AuthHello(AuthHello),
    AuthChallenge(AuthChallenge),
    AuthResponse(AuthResponse),
    Failure(HandshakeFailure),
}

impl HandshakeMessage {
    pub fn step(&self) -> &'static str {
        match self {
            Self::PairRequest(_) => "pair.request",
            Self::PairChallenge(_) => "pair.challenge",
            Self::PairReveal(_) => "pair.reveal",
            Self::PairAwaitingApproval => "pair.awaitingApproval",
            Self::PairComplete(_) => "pair.complete",
            Self::AuthHello(_) => "auth.hello",
            Self::AuthChallenge(_) => "auth.challenge",
            Self::AuthResponse(_) => "auth.response",
            Self::Failure(_) => "failure",
        }
    }

    pub fn decode(bytes: &[u8]) -> Result<Self, ProtocolError> {
        if bytes.len() > limits::HANDSHAKE_BYTES {
            return Err(ProtocolError::FrameTooLarge(bytes.len()));
        }
        let value = json::parse(bytes)?;
        let message = Object::read(&value, "")?;
        check_version(&message)?;
        if message.field("type", json::string)? != "handshake" {
            return Err(ProtocolError::malformed("Expected a handshake message."));
        }

        let step = message.field("step", json::string)?;
        if step == "pair.awaitingApproval" {
            return Ok(Self::PairAwaitingApproval);
        }
        let payload = || message.field("payload", Object::read);
        Ok(match step.as_str() {
            "pair.request" => {
                let payload = payload()?;
                Self::PairRequest(PairRequest {
                    device_id: payload.field("deviceID", json::string)?,
                    device_name: payload.field("deviceName", json::string)?,
                    commitment: payload.field("commitment", json::bytes)?,
                })
            }
            "pair.challenge" => {
                let payload = payload()?;
                Self::PairChallenge(PairChallenge {
                    computer_id: payload.field("macID", json::string)?,
                    computer_name: payload.field("macName", json::string)?,
                    public_key: payload.field("publicKey", json::bytes)?,
                    nonce: payload.field("nonce", json::bytes)?,
                })
            }
            "pair.reveal" => {
                let payload = payload()?;
                Self::PairReveal(PairReveal {
                    public_key: payload.field("publicKey", json::bytes)?,
                    nonce: payload.field("nonce", json::bytes)?,
                })
            }
            "pair.complete" => Self::PairComplete(PairComplete {
                confirmation: payload()?.field("confirmation", json::bytes)?,
            }),
            "auth.hello" => {
                let payload = payload()?;
                Self::AuthHello(AuthHello {
                    device_id: payload.field("deviceID", json::string)?,
                    public_key: payload.field("publicKey", json::bytes)?,
                    nonce: payload.field("nonce", json::bytes)?,
                })
            }
            "auth.challenge" => {
                let payload = payload()?;
                Self::AuthChallenge(AuthChallenge {
                    computer_id: payload.field("macID", json::string)?,
                    computer_name: payload.field("macName", json::string)?,
                    public_key: payload.field("publicKey", json::bytes)?,
                    nonce: payload.field("nonce", json::bytes)?,
                    proof: payload.field("proof", json::bytes)?,
                })
            }
            "auth.response" => Self::AuthResponse(AuthResponse {
                proof: payload()?.field("proof", json::bytes)?,
            }),
            "failure" => {
                let payload = payload()?;
                let code = payload.field("code", json::string)?;
                Self::Failure(HandshakeFailure {
                    code: FailureCode::from_name(&code).unwrap_or(FailureCode::Unknown),
                    message: payload.field("message", json::string)?,
                })
            }
            _ => {
                return Err(ProtocolError::malformed(format!(
                    "Unknown handshake step “{step}”."
                )));
            }
        })
    }

    pub fn encode(&self) -> Vec<u8> {
        json::encode(&json!({
            "version": VERSION,
            "type": "handshake",
            "step": self.step(),
            "payload": self.payload(),
        }))
    }

    fn payload(&self) -> Value {
        match self {
            Self::PairRequest(request) => json!({
                "deviceID": request.device_id,
                "deviceName": request.device_name,
                "commitment": base64(&request.commitment),
            }),
            Self::PairChallenge(challenge) => json!({
                "macID": challenge.computer_id,
                "macName": challenge.computer_name,
                "publicKey": base64(&challenge.public_key),
                "nonce": base64(&challenge.nonce),
            }),
            Self::PairReveal(reveal) => json!({
                "publicKey": base64(&reveal.public_key),
                "nonce": base64(&reveal.nonce),
            }),
            Self::PairAwaitingApproval => json!({}),
            Self::PairComplete(complete) => json!({
                "confirmation": base64(&complete.confirmation),
            }),
            Self::AuthHello(hello) => json!({
                "deviceID": hello.device_id,
                "publicKey": base64(&hello.public_key),
                "nonce": base64(&hello.nonce),
            }),
            Self::AuthChallenge(challenge) => json!({
                "macID": challenge.computer_id,
                "macName": challenge.computer_name,
                "publicKey": base64(&challenge.public_key),
                "nonce": base64(&challenge.nonce),
                "proof": base64(&challenge.proof),
            }),
            Self::AuthResponse(response) => json!({ "proof": base64(&response.proof) }),
            Self::Failure(failure) => json!({
                "code": failure.code.name(),
                "message": failure.message,
            }),
        }
    }
}
