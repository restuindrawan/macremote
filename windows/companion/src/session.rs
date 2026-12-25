use std::{
    mem,
    ops::ControlFlow,
    time::{Duration, Instant},
};

use macremote_protocol::{
    AuthServer, Command, ComputerStatus, Envelope, Ephemeral, Event, FailureCode, Frame,
    HandshakeFailure, HandshakeMessage, PairingResult, PairingServer, ProtocolError,
    RecentResponses, Response, SecureChannel, VERSION, probe_id,
};

use crate::{
    computer::Computer,
    hub::{Approval, Effect, SessionId, Shared},
    store::Phone,
    texts,
};

/// For pairing or signing in, without the time the person takes to compare the code.
const SETUP_TIME: Duration = Duration::from_secs(15);
/// Lets a failure reach the phone before the connection closes.
const FAREWELL_TIME: Duration = Duration::from_millis(250);
/// Phones send something every few seconds.
const LONGEST_SILENCE: Duration = Duration::from_secs(30);
/// Generous for pointer moves. More than that is dropped.
const FRAMES_PER_SECOND: u32 = 400;
/// Lets the computer catch up before phones hear what a command changed.
const SETTLE_TIME: Duration = Duration::from_millis(120);

/// `Break` closes the connection.
type Flow = ControlFlow<()>;

/// What the person said about a new phone.
#[derive(Clone, Copy, PartialEq, Eq)]
pub(crate) enum Answer {
    Pair,
    Decline,
    /// Nothing in time.
    None,
}

/// One connection: pairs a phone or signs it in, then runs its commands.
pub(crate) struct Session {
    id: SessionId,
    step: Step,
    /// When this step is over if nothing arrives.
    deadline: Option<Instant>,
}

enum Step {
    /// The phone may ask to pair or to sign in.
    AwaitingHello,
    Pairing(PairingServer),
    AwaitingApproval(PairingResult),
    SigningIn {
        phone_id: String,
        server: AuthServer,
    },
    Connected(Connected),
    /// The phone was told what went wrong. The connection closes in a moment.
    Rejected,
}

impl Session {
    pub fn new(id: SessionId, now: Instant) -> Self {
        Self {
            id,
            step: Step::AwaitingHello,
            deadline: Some(now + SETUP_TIME),
        }
    }

    pub fn is_connected(&self) -> bool {
        matches!(self.step, Step::Connected(_))
    }

    /// The paired phone at the other end, also while it still signs in.
    pub fn phone_id(&self) -> Option<&str> {
        match &self.step {
            Step::SigningIn { phone_id, .. } => Some(phone_id),
            Step::Connected(connected) => Some(&connected.phone_id),
            _ => None,
        }
    }

    pub fn deadline(&self) -> Option<Instant> {
        self.deadline
    }

    pub fn tick<C: Computer>(&mut self, shared: &mut Shared<C>, now: Instant) -> Flow {
        if self.deadline.is_none_or(|deadline| now < deadline) {
            return Flow::Continue(());
        }
        if matches!(self.step, Step::Connected(_) | Step::Rejected) {
            return Flow::Break(());
        }
        let failure = HandshakeFailure::new(FailureCode::Timeout, texts::SETUP_TOO_SLOW);
        self.reject(failure, shared, now);
        Flow::Continue(())
    }

    pub fn receive<C: Computer>(
        &mut self,
        frame: &Frame,
        shared: &mut Shared<C>,
        now: Instant,
    ) -> Flow {
        match (frame, &mut self.step) {
            (Frame::Encrypted(frame), Step::Connected(connected)) => {
                connected.receive(frame, shared, now)?;
                self.deadline = Some(now + LONGEST_SILENCE);
            }
            // Encrypted before the sign-in, or plain after it.
            (Frame::Encrypted(_), _) | (Frame::Plain(_), Step::Connected(_)) => {
                return Flow::Break(());
            }
            (Frame::Plain(_), Step::Rejected) => {}
            (Frame::Plain(message), _) => {
                if let Err(failure) = self.shake_hands(message, shared, now) {
                    self.reject(failure, shared, now);
                }
            }
        }
        Flow::Continue(())
    }

    /// The person's answer about this phone.
    pub fn answered<C: Computer>(&mut self, answer: Answer, shared: &mut Shared<C>, now: Instant) {
        let Step::AwaitingApproval(result) = &self.step else {
            return;
        };
        let refusal = match answer {
            Answer::Pair => None,
            Answer::Decline => Some((FailureCode::PairingRejected, texts::PAIRING_DECLINED)),
            Answer::None => Some((FailureCode::Timeout, texts::PAIRING_UNANSWERED)),
        };
        if let Some((code, message)) = refusal {
            self.reject(HandshakeFailure::new(code, message), shared, now);
            return;
        }
        shared.store.add(Phone {
            id: result.peer_id.clone(),
            name: result.peer_name.clone(),
            credential: result.credential.clone(),
        });
        shared.has_changed = true;
        self.send(HandshakeMessage::PairComplete(result.completion()), shared);
        // The phone signs in next, on the same connection.
        self.step = Step::AwaitingHello;
        self.deadline = Some(now + SETUP_TIME);
    }

    /// Tells a connected phone the status, unless it already knows it.
    pub fn update<C>(&mut self, status: &ComputerStatus, shared: &mut Shared<C>) {
        if let Step::Connected(connected) = &mut self.step
            && connected.known_status != *status
        {
            connected.send_status(status.clone(), shared);
        }
    }

    /// Answers one step of pairing or signing in.
    fn shake_hands<C: Computer>(
        &mut self,
        message: &[u8],
        shared: &mut Shared<C>,
        now: Instant,
    ) -> Result<(), HandshakeFailure> {
        let message = HandshakeMessage::decode(message).map_err(|error| match error {
            ProtocolError::UnsupportedVersion(_) => HandshakeFailure::new(
                FailureCode::UnsupportedVersion,
                texts::other_version(VERSION),
            ),
            _ => HandshakeFailure::new(FailureCode::Malformed, texts::UNREADABLE),
        })?;

        // Every step happens once, so an error from here on leaves nothing to go on with.
        match (mem::replace(&mut self.step, Step::Rejected), message) {
            (Step::AwaitingHello, HandshakeMessage::PairRequest(request)) => {
                shared.pairing.admit(shared.store.allows_pairing(), now)?;
                let server = PairingServer::new(
                    shared.store.computer_id(),
                    &shared.name,
                    request,
                    Ephemeral::random(),
                )
                .map_err(|_| {
                    HandshakeFailure::new(FailureCode::Malformed, texts::PAIRING_INVALID)
                })?;
                self.send(HandshakeMessage::PairChallenge(server.challenge()), shared);
                self.step = Step::Pairing(server);
            }

            (Step::Pairing(server), HandshakeMessage::PairReveal(reveal)) => {
                let result = server.finish(&reveal).map_err(|_| {
                    HandshakeFailure::new(FailureCode::InvalidProof, texts::PAIRING_UNVERIFIED)
                })?;
                let approval = shared.pairing.ask(self.id, now)?;
                self.send(HandshakeMessage::PairAwaitingApproval, shared);
                shared.effects.push_back(Effect::Ask(Approval {
                    id: approval,
                    phone_name: result.peer_name.clone(),
                    code: result.formatted_code(),
                }));
                self.step = Step::AwaitingApproval(result);
                // The question has a time limit of its own.
                self.deadline = None;
            }

            (Step::AwaitingHello, HandshakeMessage::AuthHello(hello)) => {
                let phone = shared.store.phone(&hello.device_id).ok_or_else(|| {
                    HandshakeFailure::new(FailureCode::UnknownDevice, texts::UNKNOWN_PHONE)
                })?;
                let server = AuthServer::new(
                    shared.store.computer_id(),
                    &shared.name,
                    &hello,
                    &phone.credential,
                    Ephemeral::random(),
                )
                .map_err(|_| {
                    HandshakeFailure::new(FailureCode::Malformed, texts::SIGN_IN_INVALID)
                })?;
                let challenge = server.challenge().clone();
                self.send(HandshakeMessage::AuthChallenge(challenge), shared);
                self.step = Step::SigningIn {
                    phone_id: hello.device_id,
                    server,
                };
            }

            (Step::SigningIn { phone_id, server }, HandshakeMessage::AuthResponse(response)) => {
                let channel = server.finish(&response).map_err(|_| {
                    HandshakeFailure::new(FailureCode::InvalidProof, texts::SIGN_IN_FAILED)
                })?;
                let connected = Connected::greet(self.id, phone_id, channel, shared, now);
                self.step = Step::Connected(connected);
                self.deadline = Some(now + LONGEST_SILENCE);
            }

            _ => {
                return Err(HandshakeFailure::new(
                    FailureCode::Malformed,
                    texts::UNEXPECTED_STEP,
                ));
            }
        }
        Ok(())
    }

    fn reject<C>(&mut self, failure: HandshakeFailure, shared: &mut Shared<C>, now: Instant) {
        shared.withdraw_question(self.id);
        self.send(HandshakeMessage::Failure(failure), shared);
        self.step = Step::Rejected;
        self.deadline = Some(now + FAREWELL_TIME);
    }

    fn send<C>(&self, message: HandshakeMessage, shared: &mut Shared<C>) {
        let frame = Frame::Plain(message.encode());
        shared.effects.push_back(Effect::Send(self.id, frame));
    }
}

/// A phone that has signed in.
struct Connected {
    session: SessionId,
    phone_id: String,
    channel: SecureChannel,
    answers: RecentResponses,
    known_status: ComputerStatus,
    /// Since when `frames` counts.
    counting_since: Instant,
    frames: u32,
}

impl Connected {
    /// Tells the phone all about the computer. It counts as connected with the first of these.
    fn greet<C: Computer>(
        session: SessionId,
        phone_id: String,
        channel: SecureChannel,
        shared: &mut Shared<C>,
        now: Instant,
    ) -> Self {
        let mut connected = Self {
            session,
            phone_id,
            channel,
            answers: RecentResponses::default(),
            known_status: ComputerStatus::default(),
            counting_since: now,
            frames: 0,
        };
        connected.send_status(shared.status(), shared);
        connected.send_apps(shared);
        connected.send(Envelope::Event(Event::NowPlaying(None)), shared);
        shared.look_by(now + SETTLE_TIME);
        shared.has_changed = true;
        connected
    }

    fn receive<C: Computer>(&mut self, frame: &[u8], shared: &mut Shared<C>, now: Instant) -> Flow {
        if now.duration_since(self.counting_since) > Duration::from_secs(1) {
            self.counting_since = now;
            self.frames = 0;
        }
        self.frames += 1;

        // Changed, repeated or out of order: someone else may be sending.
        let Ok(message) = self.channel.open(frame) else {
            return Flow::Break(());
        };
        // Not before, because the channel has to see every frame.
        if self.frames > FRAMES_PER_SECOND {
            return Flow::Continue(());
        }

        match Envelope::decode(&message) {
            Ok(Envelope::Command { id, command }) => self.run(id, &command, shared, now),
            // Only computers send answers and events.
            Ok(_) => {}
            Err(error) => {
                if let Some(id) = probe_id(&message) {
                    let answer = Response::failure(id, (&error).into());
                    self.send(Envelope::Response(answer), shared);
                }
            }
        }
        Flow::Continue(())
    }

    fn run<C: Computer>(
        &mut self,
        id: String,
        command: &Command,
        shared: &mut Shared<C>,
        now: Instant,
    ) {
        // The phone repeats a command when the answer got lost. It must not run twice.
        if let Some(answer) = self.answers.get(&id).cloned() {
            self.send(Envelope::Response(answer), shared);
            return;
        }

        let result = command
            .validate()
            .map_err(|error| (&error).into())
            .and_then(|()| shared.controls.run(command, now));
        match command {
            Command::RefreshStatus => {
                self.send_status(shared.status(), shared);
                self.send_apps(shared);
            }
            Command::Ping => {}
            _ if command.is_streaming() => {
                if result.is_ok() {
                    return;
                }
            }
            _ => shared.look_by(now + SETTLE_TIME),
        }

        let answer = match result {
            Ok(()) => Response::success(id),
            Err(error) => Response::failure(id, error),
        };
        self.answers.record(answer.clone());
        self.send(Envelope::Response(answer), shared);
    }

    fn send_status<C>(&mut self, status: ComputerStatus, shared: &mut Shared<C>) {
        self.known_status = status.clone();
        self.send(Envelope::Event(Event::Status(status)), shared);
    }

    /// Opening apps comes later, so there are none to choose from.
    fn send_apps<C>(&mut self, shared: &mut Shared<C>) {
        self.send(Envelope::Event(Event::Apps(vec![])), shared);
    }

    fn send<C>(&mut self, message: Envelope, shared: &mut Shared<C>) {
        let frame = Frame::Encrypted(self.channel.seal(&message.encode()));
        shared.effects.push_back(Effect::Send(self.session, frame));
    }
}
