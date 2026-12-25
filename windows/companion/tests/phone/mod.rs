//! A phone that pairs, signs in and sends commands, whatever connects it to the companion.

use macremote_protocol::{
    AuthClient, Command, Envelope, Ephemeral, Frame, HandshakeMessage, PairingClient,
    PairingResult, Secret, SecureChannel,
};

pub trait Line {
    fn send(&mut self, frame: Frame);
    /// The next frame, or nothing when no more comes.
    fn receive(&mut self) -> Option<Frame>;

    fn say(&mut self, message: HandshakeMessage) {
        self.send(Frame::Plain(message.encode()));
    }

    fn hear(&mut self) -> HandshakeMessage {
        match self.receive() {
            Some(Frame::Plain(message)) => HandshakeMessage::decode(&message).unwrap(),
            other => panic!("not a handshake message: {other:?}"),
        }
    }
}

/// Gets to the point where both sides show the code and the person has to decide.
pub fn ask_to_pair(line: &mut impl Line, phone_id: &str) -> PairingResult {
    let client = PairingClient::new(phone_id, "Anna’s iPhone", Ephemeral::random());
    line.say(HandshakeMessage::PairRequest(client.request()));
    let HandshakeMessage::PairChallenge(challenge) = line.hear() else {
        panic!("the request was refused");
    };
    let (reveal, result) = client.finish(&challenge).unwrap();
    line.say(HandshakeMessage::PairReveal(reveal));
    assert_eq!(line.hear(), HandshakeMessage::PairAwaitingApproval);
    result
}

/// Checks that the companion really agreed and keeps the credential.
pub fn finish_pairing(line: &mut impl Line, result: &PairingResult) -> Secret {
    let HandshakeMessage::PairComplete(complete) = line.hear() else {
        panic!("not paired");
    };
    result.verify(&complete).unwrap();
    result.credential.clone()
}

pub fn sign_in(
    line: &mut impl Line,
    phone_id: &str,
    computer_id: &str,
    credential: &Secret,
) -> SignedIn {
    let client = AuthClient::new(
        phone_id,
        computer_id,
        credential.clone(),
        Ephemeral::random(),
    );
    line.say(HandshakeMessage::AuthHello(client.hello()));
    let HandshakeMessage::AuthChallenge(challenge) = line.hear() else {
        panic!("the sign-in was refused");
    };
    let (response, channel) = client.finish(&challenge).unwrap();
    line.say(HandshakeMessage::AuthResponse(response));
    SignedIn {
        channel,
        commands: 0,
    }
}

pub struct SignedIn {
    pub channel: SecureChannel,
    commands: usize,
}

impl SignedIn {
    /// Sends a command and returns its identifier.
    pub fn send(&mut self, line: &mut impl Line, command: Command) -> String {
        self.commands += 1;
        let id = format!("command-{}", self.commands);
        let message = Envelope::Command {
            id: id.clone(),
            command,
        };
        line.send(Frame::Encrypted(self.channel.seal(&message.encode())));
        id
    }

    pub fn receive(&mut self, line: &mut impl Line) -> Option<Envelope> {
        match line.receive()? {
            Frame::Encrypted(frame) => {
                let message = self.channel.open(&frame).unwrap();
                Some(Envelope::decode(&message).unwrap())
            }
            Frame::Plain(_) => panic!("plain after the sign-in"),
        }
    }
}
