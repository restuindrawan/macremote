use std::fmt;

/// What can go wrong while reading, checking or securing messages.
///
/// The sentences match the Swift package, because phones show them as they are.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum ProtocolError {
    UnsupportedVersion(i64),
    Malformed(String),
    UnknownAction(String),
    UnknownEvent(String),
    InvalidParameters(String),
    FrameTooLarge(usize),
    DecryptionFailed,
    ReplayDetected,
    CommitmentMismatch,
    InvalidProof,
    UnexpectedPeer,
}

impl ProtocolError {
    pub(crate) fn malformed(detail: impl Into<String>) -> Self {
        Self::Malformed(detail.into())
    }

    pub(crate) fn parameters(detail: impl Into<String>) -> Self {
        Self::InvalidParameters(detail.into())
    }
}

impl fmt::Display for ProtocolError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::UnsupportedVersion(version) => write!(
                f,
                "Protocol version {version} isn't supported. Update both apps to the same version."
            ),
            Self::Malformed(detail) => write!(f, "The message couldn't be read: {detail}"),
            Self::UnknownAction(action) => write!(f, "Unknown command “{action}”."),
            Self::UnknownEvent(event) => write!(f, "Unknown event “{event}”."),
            Self::InvalidParameters(detail) => write!(f, "Invalid command parameters: {detail}"),
            Self::FrameTooLarge(size) => write!(f, "Message too large ({size} bytes)."),
            Self::DecryptionFailed => f.write_str("A message failed its integrity check."),
            Self::ReplayDetected => {
                f.write_str("A message arrived out of order or more than once.")
            }
            Self::CommitmentMismatch => f.write_str("The pairing exchange was tampered with."),
            Self::InvalidProof => f.write_str("The other device couldn't prove it's paired."),
            Self::UnexpectedPeer => f.write_str("Connected to a different computer than expected."),
        }
    }
}

impl std::error::Error for ProtocolError {}

wire_names! {
    /// Error codes in answers to commands.
    ErrorCode {
        InvalidMessage = "invalidMessage",
        UnsupportedVersion = "unsupportedVersion",
        UnknownCommand = "unknownCommand",
        InvalidParameters = "invalidParameters",
        PermissionRequired = "permissionRequired",
        Unsupported = "unsupported",
        Failed = "failed",
        RateLimited = "rateLimited",
        Unauthorized = "unauthorized",
        /// Any code this build doesn't know.
        Unknown = "unknown",
    }
}

/// Why a command failed, as told to the phone.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct ErrorInfo {
    pub code: ErrorCode,
    pub message: String,
}

impl ErrorInfo {
    pub fn new(code: ErrorCode, message: impl Into<String>) -> Self {
        Self {
            code,
            message: message.into(),
        }
    }
}

impl From<&ProtocolError> for ErrorInfo {
    fn from(error: &ProtocolError) -> Self {
        let code = match error {
            ProtocolError::UnsupportedVersion(_) => ErrorCode::UnsupportedVersion,
            ProtocolError::UnknownAction(_) => ErrorCode::UnknownCommand,
            ProtocolError::InvalidParameters(_) => ErrorCode::InvalidParameters,
            _ => ErrorCode::InvalidMessage,
        };
        Self::new(code, error.to_string())
    }
}
