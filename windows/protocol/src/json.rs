//! Reads JSON with the same rules and error sentences as the Swift package.

use base64::{Engine, engine::general_purpose::STANDARD};
use serde_json::{Map, Value};

use crate::ProtocolError;

pub(crate) fn parse(bytes: &[u8]) -> Result<Value, ProtocolError> {
    serde_json::from_slice(bytes).map_err(|_| invalid())
}

pub(crate) fn encode(message: &Value) -> Vec<u8> {
    message.to_string().into_bytes()
}

pub(crate) fn base64(bytes: &[u8]) -> Value {
    Value::String(STANDARD.encode(bytes))
}

/// For a value of the right type that means nothing here, such as an unknown button.
pub(crate) fn invalid() -> ProtocolError {
    ProtocolError::malformed("Invalid JSON.")
}

fn unexpected(path: &str) -> ProtocolError {
    ProtocolError::malformed(format!("Unexpected value for “{path}”."))
}

/// A JSON object and where it sits in the message. Fields nobody asks for are ignored.
pub(crate) struct Object<'a> {
    fields: &'a Map<String, Value>,
    path: String,
}

impl<'a> Object<'a> {
    pub fn read(value: &'a Value, path: &str) -> Result<Self, ProtocolError> {
        let fields = value.as_object().ok_or_else(|| unexpected(path))?;
        Ok(Self {
            fields,
            path: path.to_owned(),
        })
    }

    /// A field that has to be there.
    pub fn field<T>(&self, key: &str, read: Reader<'a, T>) -> Result<T, ProtocolError> {
        let value = self
            .fields
            .get(key)
            .ok_or_else(|| ProtocolError::malformed(format!("Missing “{key}”.")))?;
        read(value, &join(&self.path, key))
    }

    /// A field that may be missing or `null`.
    pub fn optional<T>(&self, key: &str, read: Reader<'a, T>) -> Result<Option<T>, ProtocolError> {
        match self.fields.get(key) {
            None | Some(Value::Null) => Ok(None),
            Some(value) => read(value, &join(&self.path, key)).map(Some),
        }
    }
}

type Reader<'a, T> = fn(&'a Value, &str) -> Result<T, ProtocolError>;

fn join(path: &str, key: &str) -> String {
    if path.is_empty() {
        key.to_owned()
    } else {
        format!("{path}.{key}")
    }
}

pub(crate) fn string(value: &Value, path: &str) -> Result<String, ProtocolError> {
    value
        .as_str()
        .map(str::to_owned)
        .ok_or_else(|| unexpected(path))
}

pub(crate) fn flag(value: &Value, path: &str) -> Result<bool, ProtocolError> {
    value.as_bool().ok_or_else(|| unexpected(path))
}

pub(crate) fn number(value: &Value, path: &str) -> Result<f64, ProtocolError> {
    value.as_f64().ok_or_else(|| unexpected(path))
}

/// A whole number. `2.0` counts as one, `2.5` doesn't.
pub(crate) fn whole(value: &Value, path: &str) -> Result<i64, ProtocolError> {
    if let Some(number) = value.as_i64() {
        return Ok(number);
    }
    let number = number(value, path)?;
    // Beyond 2^53 a float no longer stands for one exact whole number.
    if number.fract() == 0.0 && number.abs() <= 9_007_199_254_740_992.0 {
        Ok(number as i64)
    } else {
        Err(invalid())
    }
}

/// Binary data written as base64.
pub(crate) fn bytes(value: &Value, path: &str) -> Result<Vec<u8>, ProtocolError> {
    let text = value.as_str().ok_or_else(|| unexpected(path))?;
    STANDARD.decode(text).map_err(|_| invalid())
}

/// Every item of a list, read the same way.
pub(crate) fn list<'a, T>(
    value: &'a Value,
    path: &str,
    read: Reader<'a, T>,
) -> Result<Vec<T>, ProtocolError> {
    value
        .as_array()
        .ok_or_else(|| unexpected(path))?
        .iter()
        .enumerate()
        .map(|(index, item)| read(item, &format!("{path}.Index {index}")))
        .collect()
}
