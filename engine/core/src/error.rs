//! The error of the engine. CONTRACTS.md section 10 lists the codes.

use pitwall_protocol::pb;

/// An error with a code of the protocol and a text for people and logs.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
#[error("{code:?}: {message}")]
pub struct EngineError {
    pub code: pb::ErrorCode,
    pub message: String,
}

impl EngineError {
    pub fn new(code: pb::ErrorCode, message: impl Into<String>) -> EngineError {
        EngineError {
            code,
            message: message.into(),
        }
    }

    pub fn invalid(message: impl Into<String>) -> EngineError {
        EngineError::new(pb::ErrorCode::InvalidArgument, message)
    }

    pub fn not_found(message: impl Into<String>) -> EngineError {
        EngineError::new(pb::ErrorCode::NotFound, message)
    }

    /// An error of the engine itself. `cause` goes into the message, so that
    /// it is never dropped.
    pub fn internal(what: &str, cause: impl std::fmt::Display) -> EngineError {
        EngineError::new(pb::ErrorCode::Internal, format!("{what}: {cause}"))
    }

    /// The protobuf form.
    pub fn to_pb(&self) -> pb::Error {
        pb::Error {
            code: self.code as i32,
            message: self.message.clone(),
        }
    }
}
