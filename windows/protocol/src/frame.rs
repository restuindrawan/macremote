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

        let header = Header::parse(header, max_bytes)?;
        let mut content = vec![0; header.length];
        match reader.read_exact(&mut content) {
            Ok(()) => Ok(Some(header.frame(content))),
            Err(error) if error.kind() == ErrorKind::UnexpectedEof => Ok(None),
            Err(error) => Err(error),
        }
    }

    /// Takes the first frame out of the bytes that have arrived so far, or nothing while it
    /// isn't complete. Refuses the same frames as [`Frame::read`], as soon as their header is
    /// there.
    pub fn take(arrived: &mut Vec<u8>, max_bytes: usize) -> io::Result<Option<Self>> {
        let Some(&header) = arrived.first_chunk() else {
            return Ok(None);
        };
        let header = Header::parse(header, max_bytes)?;
        let end = HEADER_SIZE + header.length;
        if arrived.len() < end {
            return Ok(None);
        }
        let content = arrived[HEADER_SIZE..end].to_vec();
        arrived.drain(..end);
        Ok(Some(header.frame(content)))
    }
}

/// What comes before the content.
struct Header {
    is_encrypted: bool,
    length: usize,
}

impl Header {
    fn parse(bytes: [u8; HEADER_SIZE], max_length: usize) -> io::Result<Self> {
        let [kind, length @ ..] = bytes;
        let is_encrypted = match kind {
            PLAIN => false,
            ENCRYPTED => true,
            _ => return Err(io::Error::new(ErrorKind::InvalidData, "unknown frame kind")),
        };
        let length = u32::from_be_bytes(length) as usize;
        if length > max_length {
            return Err(io::Error::new(ErrorKind::InvalidData, "frame too large"));
        }
        Ok(Self {
            is_encrypted,
            length,
        })
    }

    fn frame(self, content: Vec<u8>) -> Frame {
        if self.is_encrypted {
            Frame::Encrypted(content)
        } else {
            Frame::Plain(content)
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
    fn takes_frames_out_as_soon_as_they_are_complete() {
        let frames = [Frame::Plain(b"{}".to_vec()), Frame::Encrypted(vec![7; 300])];
        let mut arrived = vec![];
        let mut taken = vec![];
        for byte in frames.iter().flat_map(Frame::to_wire) {
            arrived.push(byte);
            taken.extend(Frame::take(&mut arrived, 300).unwrap());
        }
        assert_eq!(taken, frames);
        assert!(arrived.is_empty());

        // Several at once come out one by one.
        arrived.extend(frames.iter().flat_map(Frame::to_wire));
        for frame in frames {
            assert_eq!(Frame::take(&mut arrived, 300).unwrap(), Some(frame));
        }
        assert_eq!(Frame::take(&mut arrived, 300).unwrap(), None);
    }

    #[test]
    fn refuses_unknown_kinds_and_oversized_frames_before_reading_them() {
        let unknown = [3, 0, 0, 0, 1];
        let oversized = [1, 0, 0, 0x40, 0x01];
        for bytes in [unknown, oversized] {
            for error in [
                Frame::read(&mut bytes.as_slice(), 16 * 1024).unwrap_err(),
                Frame::take(&mut bytes.to_vec(), 16 * 1024).unwrap_err(),
            ] {
                assert_eq!(error.kind(), ErrorKind::InvalidData);
            }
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
