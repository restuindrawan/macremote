use serde_json::{Map, Value, json};

use crate::{
    Command, ErrorCode, ErrorInfo, ProtocolError, VERSION,
    json::{self, Object},
    text,
};

/// A message inside the encrypted session.
#[derive(Clone, Debug, PartialEq)]
pub enum Envelope {
    Command { id: String, command: Command },
    Response(Response),
    Event(Event),
}

/// The answer to one command.
#[derive(Clone, Debug, PartialEq)]
pub struct Response {
    pub id: String,
    /// Nothing when the command worked.
    pub error: Option<ErrorInfo>,
}

impl Response {
    pub fn success(id: impl Into<String>) -> Self {
        Self {
            id: id.into(),
            error: None,
        }
    }

    pub fn failure(id: impl Into<String>, error: ErrorInfo) -> Self {
        Self {
            id: id.into(),
            error: Some(error),
        }
    }
}

/// News from the computer.
#[derive(Clone, Debug, PartialEq)]
pub enum Event {
    Status(ComputerStatus),
    Apps(Vec<AppInfo>),
    /// Nothing when no media is playing, or when the computer doesn't share it.
    NowPlaying(Option<NowPlaying>),
}

#[derive(Clone, Debug, Default, PartialEq)]
pub struct ComputerStatus {
    pub name: String,
    /// The app that receives keys right now.
    pub front_app: Option<String>,
    pub front_app_id: Option<String>,
    /// From 0 to 1, or nothing when there is no sound output.
    pub volume: Option<f64>,
    pub is_muted: bool,
    pub can_control_volume: bool,
    pub output_device: Option<String>,
    /// Whether keys and pointer commands can work.
    pub input_allowed: bool,
    /// Such as `windows`, so phones can show the right keys. Only for sending: reading a
    /// status leaves it out, as the released apps do.
    pub platform: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct AppInfo {
    pub id: String,
    pub name: String,
    pub is_running: bool,
    /// Small PNG.
    pub icon: Option<Vec<u8>>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct NowPlaying {
    pub title: String,
    pub subtitle: Option<String>,
    pub app_name: String,
    pub app_id: String,
    /// Nothing when the source doesn't say.
    pub is_playing: Option<bool>,
}

impl Envelope {
    pub fn decode(bytes: &[u8]) -> Result<Self, ProtocolError> {
        let value = json::parse(bytes)?;
        let message = Object::read(&value, "")?;
        check_version(&message)?;

        let kind = message.field("type", json::string)?;
        match kind.as_str() {
            "command" => {
                let id = message.field("id", json::string)?;
                if !text::is_identifier(&id) {
                    return Err(ProtocolError::malformed("Invalid command identifier."));
                }
                let command = Command::read(&message)?;
                Ok(Self::Command { id, command })
            }
            "response" => {
                let id = message.field("id", json::string)?;
                let success = message.field("success", json::flag)?;
                let error = message.optional("error", read_error)?;
                let error = (!success).then(|| {
                    error
                        .unwrap_or_else(|| ErrorInfo::new(ErrorCode::Failed, "The command failed."))
                });
                Ok(Self::Response(Response { id, error }))
            }
            "event" => Event::read(&message).map(Self::Event),
            other => Err(ProtocolError::malformed(format!(
                "Unknown message type “{other}”."
            ))),
        }
    }

    pub fn encode(&self) -> Vec<u8> {
        json::encode(&match self {
            Self::Command { id, command } => {
                let (action, value, payload) = command.write();
                object([
                    ("version", Some(json!(VERSION))),
                    ("type", Some(json!("command"))),
                    ("id", Some(json!(id))),
                    ("action", Some(json!(action))),
                    ("value", value.map(|value| json!(value))),
                    ("payload", payload),
                ])
            }
            Self::Response(response) => object([
                ("version", Some(json!(VERSION))),
                ("type", Some(json!("response"))),
                ("id", Some(json!(response.id))),
                ("success", Some(json!(response.error.is_none()))),
                (
                    "error",
                    response.error.as_ref().map(
                        |error| json!({ "code": error.code.name(), "message": error.message }),
                    ),
                ),
            ]),
            Self::Event(event) => {
                let (name, payload) = event.write();
                json!({ "version": VERSION, "type": "event", "event": name, "payload": payload })
            }
        })
    }
}

impl Event {
    fn read(message: &Object) -> Result<Self, ProtocolError> {
        let name = message.field("event", json::string)?;
        match name.as_str() {
            "mac.status" => message.field("payload", read_status).map(Self::Status),
            "apps.list" => {
                let payload = message.field("payload", Object::read)?;
                payload
                    .field("apps", |value, path| json::list(value, path, read_app))
                    .map(Self::Apps)
            }
            "media.nowPlaying" => {
                let payload = message.field("payload", Object::read)?;
                payload
                    .optional("item", read_now_playing)
                    .map(Self::NowPlaying)
            }
            _ => Err(ProtocolError::UnknownEvent(name)),
        }
    }

    fn write(&self) -> (&'static str, Value) {
        match self {
            Self::Status(status) => (
                "mac.status",
                object([
                    ("macName", Some(json!(status.name))),
                    ("frontmostApp", status.front_app.as_ref().map(|v| json!(v))),
                    (
                        "frontmostBundleID",
                        status.front_app_id.as_ref().map(|v| json!(v)),
                    ),
                    ("volume", status.volume.map(|v| json!(v))),
                    ("isMuted", Some(json!(status.is_muted))),
                    ("canControlVolume", Some(json!(status.can_control_volume))),
                    (
                        "outputDevice",
                        status.output_device.as_ref().map(|v| json!(v)),
                    ),
                    ("inputPermissionGranted", Some(json!(status.input_allowed))),
                    ("platform", status.platform.as_ref().map(|v| json!(v))),
                ]),
            ),
            Self::Apps(apps) => {
                let apps: Vec<_> = apps
                    .iter()
                    .map(|app| {
                        object([
                            ("bundleID", Some(json!(app.id))),
                            ("name", Some(json!(app.name))),
                            ("isRunning", Some(json!(app.is_running))),
                            ("icon", app.icon.as_ref().map(|icon| json::base64(icon))),
                        ])
                    })
                    .collect();
                ("apps.list", json!({ "apps": apps }))
            }
            Self::NowPlaying(item) => {
                let item = item.as_ref().map(|item| {
                    object([
                        ("title", Some(json!(item.title))),
                        ("subtitle", item.subtitle.as_ref().map(|v| json!(v))),
                        ("appName", Some(json!(item.app_name))),
                        ("bundleID", Some(json!(item.app_id))),
                        ("isPlaying", item.is_playing.map(|v| json!(v))),
                    ])
                });
                ("media.nowPlaying", object([("item", item)]))
            }
        }
    }
}

/// The identifier of a command that couldn't be read, so the answer still finds its command.
pub fn probe_id(bytes: &[u8]) -> Option<String> {
    let value = json::parse(bytes).ok()?;
    let id = value.get("id")?.as_str()?;
    text::is_identifier(id).then(|| id.to_owned())
}

/// The first check of every message, so a newer app gets the right explanation.
pub(crate) fn check_version(message: &Object) -> Result<(), ProtocolError> {
    match message.field("version", json::whole)? {
        VERSION => Ok(()),
        other => Err(ProtocolError::UnsupportedVersion(other)),
    }
}

/// A JSON object without the fields that have no value.
fn object<const N: usize>(fields: [(&str, Option<Value>); N]) -> Value {
    let fields: Map<_, _> = fields
        .into_iter()
        .filter_map(|(key, value)| Some((key.to_owned(), value?)))
        .collect();
    Value::Object(fields)
}

fn read_error(value: &Value, path: &str) -> Result<ErrorInfo, ProtocolError> {
    let error = Object::read(value, path)?;
    let code = error.field("code", json::string)?;
    Ok(ErrorInfo {
        code: ErrorCode::from_name(&code).unwrap_or(ErrorCode::Unknown),
        message: error.field("message", json::string)?,
    })
}

fn read_status(value: &Value, path: &str) -> Result<ComputerStatus, ProtocolError> {
    let status = Object::read(value, path)?;
    Ok(ComputerStatus {
        name: status.field("macName", json::string)?,
        front_app: status.optional("frontmostApp", json::string)?,
        front_app_id: status.optional("frontmostBundleID", json::string)?,
        volume: status.optional("volume", json::number)?,
        is_muted: status.field("isMuted", json::flag)?,
        can_control_volume: status.field("canControlVolume", json::flag)?,
        output_device: status.optional("outputDevice", json::string)?,
        input_allowed: status.field("inputPermissionGranted", json::flag)?,
        platform: None,
    })
}

fn read_app(value: &Value, path: &str) -> Result<AppInfo, ProtocolError> {
    let app = Object::read(value, path)?;
    Ok(AppInfo {
        id: app.field("bundleID", json::string)?,
        name: app.field("name", json::string)?,
        is_running: app.field("isRunning", json::flag)?,
        icon: app.optional("icon", json::bytes)?,
    })
}

fn read_now_playing(value: &Value, path: &str) -> Result<NowPlaying, ProtocolError> {
    let item = Object::read(value, path)?;
    Ok(NowPlaying {
        title: item.field("title", json::string)?,
        subtitle: item.optional("subtitle", json::string)?,
        app_name: item.field("appName", json::string)?,
        app_id: item.field("bundleID", json::string)?,
        is_playing: item.optional("isPlaying", json::flag)?,
    })
}
