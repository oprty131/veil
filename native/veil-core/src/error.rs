use serde::Serialize;
use thiserror::Error;

#[derive(Debug, Error)]
pub enum CoreError {
    #[error("{message}")]
    Api { status: u16, code: String, message: String },
    #[error("{0}")]
    Network(String),
    #[error("{0}")]
    BadRequest(String),
    #[error("{0}")]
    Io(String),
    #[error("The server sent an unexpected response: {0}")]
    Decode(String),
    #[error("Not signed in")]
    SignedOut,
    #[error("Upload cancelled")]
    Cancelled,
}

#[derive(Debug, Clone, Serialize)]
pub struct ErrorPayload {
    pub code: String,
    pub message: String,
}

impl CoreError {
    pub fn payload(&self) -> ErrorPayload {
        match self {
            CoreError::Api { code, message, .. } => ErrorPayload { code: code.clone(), message: message.clone() },
            CoreError::Network(message) => ErrorPayload { code: "network".into(), message: message.clone() },
            CoreError::BadRequest(message) => ErrorPayload { code: "bad_request".into(), message: message.clone() },
            CoreError::Io(message) => ErrorPayload { code: "io".into(), message: message.clone() },
            CoreError::Decode(message) => ErrorPayload { code: "decode".into(), message: message.clone() },
            CoreError::SignedOut => ErrorPayload { code: "unauthorized".into(), message: "Not signed in".into() },
            CoreError::Cancelled => ErrorPayload { code: "cancelled".into(), message: "Upload cancelled".into() },
        }
    }
}

impl From<std::io::Error> for CoreError {
    fn from(value: std::io::Error) -> Self { CoreError::Io(value.to_string()) }
}

impl From<serde_json::Error> for CoreError {
    fn from(value: serde_json::Error) -> Self { CoreError::Decode(value.to_string()) }
}
