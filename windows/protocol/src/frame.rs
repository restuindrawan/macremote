use std::io::{self, ErrorKind, Read};

/// Kind (1 byte) and length (4 bytes, big-endian).
pub const HEADER_SIZE: usize = 5;

const PLAIN: u8 = 0x01;
const ENCRYPTED: u8 = 0x02;

/// One message on the TCP connection: `kind ‖ length ‖ content`.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Frame {
    /// A handshake message as plain JSON.
    Plain(Vec<u8>),
    /// A message of the encrypted session.
    Encrypted(Vec<u8>),
}

impl Frame {
    pub fn to_wire(&self) -> Vec<u8> {
        let (kind, content) = match self {
            Self::Plain(content) => (PLAIN, content),
            Self::Encrypted(content) => (ENCRYPTED, content),
        };
        let mut bytes = Vec::with_capacity(HEADER_SIZE + content.len());
        bytes.push(kind);
        bytes.extend_from_slice(&(content.len() as u32).to_be_bytes());
        bytes.extend_from_slice(content);
        bytes
    }

    /// Reads the next frame, or nothing when the other side closed the connection.
    ///
    /// An unknown kind or more than `max_bytes` is an error, before any content is read.
    pub fn read(reader: &mut impl Read, max_bytes: usize) -> io::Result<Option<Self>> {
        let mut header = [0; HEADER_SIZE];
        match reader.read_exact(&mut header) {
            Ok(()) => {}
            Err(error) if error.kind() == ErrorKind::UnexpectedEof => return Ok(None),
            Err(error) => return Err(error),
        }

        let [kind, length @ ..] = header;
        let length = u32::from_be_bytes(length) as usize;
        if length > max_bytes {
            return Err(io::Error::new(ErrorKind::InvalidData, "frame too large"));
        }
        let frame = match kind {
            PLAIN => Self::Plain,
            ENCRYPTED => Self::Encrypted,
            _ => return Err(io::Error::new(ErrorKind::InvalidData, "unknown frame kind")),
        };

        let mut content = vec![0; length];
        match reader.read_exact(&mut content) {
            Ok(()) => Ok(Some(frame(content))),
            Err(error) if error.kind() == ErrorKind::UnexpectedEof => Ok(None),
            Err(error) => Err(error),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_frames_until_the_end() {
        let frames = [
            Frame::Plain(b"{}".to_vec()),
            Frame::Encrypted(vec![]),
            Frame::Encrypted(vec![7; 300]),
        ];
        let bytes: Vec<u8> = frames.iter().flat_map(Frame::to_wire).collect();
        let mut reader = bytes.as_slice();
        for frame in frames {
            assert_eq!(Frame::read(&mut reader, 300).unwrap(), Some(frame));
        }
        assert_eq!(Frame::read(&mut reader, 300).unwrap(), None);
    }

    #[test]
    fn refuses_unknown_kinds_and_oversized_frames_before_reading_them() {
        let unknown = [3, 0, 0, 0, 1, 0];
        let oversized = [1, 0, 0, 0x40, 0x01];
        for bytes in [unknown.as_slice(), oversized.as_slice()] {
            let error = Frame::read(&mut { bytes }, 16 * 1024).unwrap_err();
            assert_eq!(error.kind(), ErrorKind::InvalidData);
        }
    }

    #[test]
    fn a_connection_cut_inside_a_frame_is_just_closed() {
        let whole = Frame::Plain(b"hello".to_vec()).to_wire();
        for end in [2, 7] {
            assert_eq!(Frame::read(&mut &whole[..end], 100).unwrap(), None);
        }
    }
}
