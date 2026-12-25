//! Every rule a connected phone meets, with a clock that moves only when a test says so.

mod phone;

use std::{
    cell::RefCell,
    collections::{BTreeMap, BTreeSet, VecDeque},
    rc::Rc,
    time::{Duration, Instant},
};

use companion::{
    computer::{Computer, Input, Point, Screen, Sound},
    hub::{APPROVAL_TIME, Approval, Effect, Hub, Overview, SessionId},
    keys::{self, VirtualKey},
    pretend::{Did, MemoryStorage, PretendComputer, Record},
    store::Store,
    texts,
};
use macremote_protocol::{
    Command, ComputerStatus, Envelope, Ephemeral, ErrorCode, ErrorInfo, Event, FailureCode, Frame,
    HandshakeFailure, HandshakeMessage, MouseButton, NavigationAction, PairingClient, Response,
    Secret, SystemAction, VolumeAction,
};
use phone::{Line, SignedIn, ask_to_pair, finish_pairing, sign_in};

const ANNA: &str = "phone-anna";
const BEN: &str = "phone-ben";

const NAVIGATE_LEFT: Command = Command::Navigation(NavigationAction::Left);
const VOLUME_UP: Command = Command::Volume(VolumeAction::Up);
const NUDGE: Command = Command::PointerMove { dx: 1.0, dy: 0.0 };

const fn seconds(seconds: u64) -> Duration {
    Duration::from_secs(seconds)
}

const fn millis(millis: u64) -> Duration {
    Duration::from_millis(millis)
}

/// The companion with everything around it.
struct Pc {
    hub: Hub<SharedComputer>,
    computer: SharedComputer,
    storage: MemoryStorage,
    record: Record,
    now: Instant,
    next_line: SessionId,
    open: BTreeSet<SessionId>,
    /// What the phones haven't read yet.
    sent: BTreeMap<SessionId, VecDeque<Frame>>,
    /// What the person is asked right now.
    question: Option<Approval>,
}

impl Pc {
    fn new() -> Self {
        Self::with(MemoryStorage::default())
    }

    fn with(storage: MemoryStorage) -> Self {
        let record = Record::default();
        let computer = SharedComputer(Rc::new(RefCell::new(PretendComputer::new(record.writer()))));
        let store = Store::open(storage.clone()).unwrap();
        Self {
            hub: Hub::new("Living room PC", APPROVAL_TIME, store, computer.clone()),
            computer,
            storage,
            record,
            now: Instant::now(),
            next_line: 0,
            open: BTreeSet::new(),
            sent: BTreeMap::new(),
            question: None,
        }
    }

    fn connect(&mut self) -> SessionId {
        self.next_line += 1;
        self.open.insert(self.next_line);
        self.hub.opened(self.next_line, self.now);
        self.next_line
    }

    /// The phone goes away.
    fn hang_up(&mut self, id: SessionId) {
        self.open.remove(&id);
        self.hub.lost(id);
        self.carry_out();
    }

    fn line(&mut self, id: SessionId) -> Wire<'_> {
        Wire { pc: self, id }
    }

    fn wait(&mut self, time: Duration) {
        let end = self.now + time;
        while let Some(due) = self.hub.deadline().filter(|due| *due <= end) {
            self.now = self.now.max(due);
            self.hub.tick(self.now);
            self.carry_out();
        }
        self.now = end;
    }

    fn answer(&mut self, approved: bool) {
        let question = self.question.as_ref().expect("nobody asked").id;
        self.hub.decide(question, approved, self.now);
        self.carry_out();
    }

    fn overview(&mut self) -> Overview {
        self.hub.next_overview().expect("nothing changed")
    }

    fn carry_out(&mut self) {
        while let Some(effect) = self.hub.next_effect() {
            match effect {
                Effect::Send(id, frame) => {
                    assert!(self.open.contains(&id), "sent to a closed connection");
                    self.sent.entry(id).or_default().push_back(frame);
                }
                Effect::Close(id) => assert!(self.open.remove(&id), "closed twice"),
                Effect::Ask(approval) => {
                    assert!(self.question.replace(approval).is_none(), "asked twice");
                }
                Effect::Dismiss(id) => {
                    let question = self.question.take().expect("dismissed twice");
                    assert_eq!(question.id, id);
                }
            }
        }
    }

    /// Pairs a phone and returns its credential. The connection stays open for the sign-in.
    fn pair(&mut self, line: SessionId, phone_id: &str) -> Secret {
        let result = ask_to_pair(&mut self.line(line), phone_id);
        self.answer(true);
        finish_pairing(&mut self.line(line), &result)
    }

    fn sign_in(&mut self, line: SessionId, phone_id: &str, credential: &Secret) -> SignedIn {
        let computer_id = self.hub.computer_id().to_owned();
        let mut phone = sign_in(&mut self.line(line), phone_id, &computer_id, credential);
        let greeting: Vec<Envelope> =
            std::iter::from_fn(|| phone.receive(&mut self.line(line))).collect();
        assert_eq!(
            greeting,
            [
                Envelope::Event(Event::Status(self.status())),
                Envelope::Event(Event::Apps(vec![])),
                Envelope::Event(Event::NowPlaying(None)),
            ]
        );
        phone
    }

    /// Pairs a phone and signs it in.
    fn connected(&mut self, phone_id: &str) -> (SessionId, SignedIn) {
        let line = self.connect();
        let credential = self.pair(line, phone_id);
        let phone = self.sign_in(line, phone_id, &credential);
        (line, phone)
    }

    fn status(&self) -> ComputerStatus {
        let sound = self.computer.sound().unwrap();
        ComputerStatus {
            name: "Living room PC".into(),
            front_app: self.computer.front_app(),
            front_app_id: None,
            volume: sound.level,
            is_muted: sound.is_muted,
            can_control_volume: true,
            output_device: sound.device,
            input_allowed: true,
            platform: None,
        }
    }

    /// The phone gets this failure, and the connection closes a moment later.
    fn assert_rejected(&mut self, line: SessionId, code: FailureCode, message: &str) {
        assert_eq!(
            self.line(line).hear(),
            HandshakeMessage::Failure(HandshakeFailure::new(code, message))
        );
        // Whatever the phone says now changes nothing.
        self.line(line)
            .say(HandshakeMessage::PairRequest(new_phone().request()));
        self.wait(millis(249));
        assert!(
            self.open.contains(&line),
            "the failure needs time to arrive"
        );
        self.wait(millis(1));
        assert!(!self.open.contains(&line));
        assert_eq!(self.line(line).receive(), None);
    }
}

fn new_phone() -> PairingClient {
    PairingClient::new("phone-new", "New phone", Ephemeral::random())
}

/// One end of a connection, as the phone uses it.
struct Wire<'a> {
    pc: &'a mut Pc,
    id: SessionId,
}

impl Line for Wire<'_> {
    fn send(&mut self, frame: Frame) {
        self.pc.hub.received(self.id, &frame, self.pc.now);
        self.pc.carry_out();
    }

    fn receive(&mut self) -> Option<Frame> {
        self.pc.sent.get_mut(&self.id)?.pop_front()
    }
}

/// Lets a test change the computer while the hub uses it.
#[derive(Clone)]
struct SharedComputer(Rc<RefCell<PretendComputer>>);

impl Computer for SharedComputer {
    fn send(&mut self, input: &[Input]) -> Result<(), ErrorInfo> {
        self.0.borrow_mut().send(input)
    }
    fn pointer(&self) -> Option<Point> {
        self.0.borrow().pointer()
    }
    fn screens(&self) -> Vec<Screen> {
        self.0.borrow().screens()
    }
    fn double_click_time(&self) -> Duration {
        self.0.borrow().double_click_time()
    }
    fn front_app(&self) -> Option<String> {
        self.0.borrow().front_app()
    }
    fn sound(&self) -> Option<Sound> {
        self.0.borrow().sound()
    }
    fn set_volume(&mut self, level: f64) -> Result<(), ErrorInfo> {
        self.0.borrow_mut().set_volume(level)
    }
    fn set_muted(&mut self, muted: bool) -> Result<(), ErrorInfo> {
        self.0.borrow_mut().set_muted(muted)
    }
}

// Pairing

#[test]
fn a_phone_pairs_once_and_signs_in_again_even_after_a_restart() {
    let mut pc = Pc::new();
    assert!(pc.overview().phones.is_empty());

    let line = pc.connect();
    let result = ask_to_pair(&mut pc.line(line), ANNA);
    let question = pc.question.as_ref().unwrap();
    assert_eq!(question.phone_name, "Anna’s iPhone");
    assert_eq!(question.code, result.formatted_code(), "both show the same");
    pc.answer(true);
    let credential = finish_pairing(&mut pc.line(line), &result);
    pc.sign_in(line, ANNA, &credential);

    let overview = pc.overview();
    assert_eq!(overview.phones.len(), 1);
    assert_eq!(overview.phones[0].id, ANNA);
    assert_eq!(overview.phones[0].name, "Anna’s iPhone");
    assert!(overview.phones[0].is_connected);

    pc.hang_up(line);
    assert!(!pc.overview().phones[0].is_connected);
    let line = pc.connect();
    pc.sign_in(line, ANNA, &credential);

    let mut restarted = Pc::with(pc.storage.clone());
    assert_eq!(restarted.hub.computer_id(), pc.hub.computer_id());
    let line = restarted.connect();
    restarted.sign_in(line, ANNA, &credential);
}

#[test]
fn a_declined_phone_stays_out() {
    let mut pc = Pc::new();
    let line = pc.connect();
    let result = ask_to_pair(&mut pc.line(line), ANNA);
    pc.answer(false);
    pc.assert_rejected(line, FailureCode::PairingRejected, texts::PAIRING_DECLINED);
    assert!(pc.overview().phones.is_empty());

    // Its side of the credential is worth nothing.
    let line = pc.connect();
    pc.line(line).say(hello(ANNA, &result.credential));
    pc.assert_rejected(line, FailureCode::UnknownDevice, texts::UNKNOWN_PHONE);
}

#[test]
fn no_answer_for_two_minutes_means_no() {
    let mut pc = Pc::new();
    let line = pc.connect();
    ask_to_pair(&mut pc.line(line), ANNA);
    pc.wait(APPROVAL_TIME - millis(1));
    assert!(pc.question.is_some());
    assert_eq!(pc.line(line).receive(), None, "no other limit in between");

    pc.wait(millis(1));
    assert!(pc.question.is_none());
    pc.assert_rejected(line, FailureCode::Timeout, texts::PAIRING_UNANSWERED);
}

#[test]
fn the_question_closes_when_the_phone_goes_away() {
    let mut pc = Pc::new();
    let line = pc.connect();
    ask_to_pair(&mut pc.line(line), ANNA);
    let old_question = pc.question.as_ref().unwrap().id;
    pc.hang_up(line);
    assert!(pc.question.is_none());

    // A late click on the old question must not let the next phone in.
    let line = pc.connect();
    ask_to_pair(&mut pc.line(line), BEN);
    pc.hub.decide(old_question, true, pc.now);
    pc.carry_out();
    assert!(pc.question.is_some());
    assert_eq!(pc.line(line).receive(), None);
    assert!(pc.overview().phones.is_empty());
}

#[test]
fn only_one_phone_pairs_at_a_time() {
    let mut pc = Pc::new();
    let (first, second, third) = (pc.connect(), pc.connect(), pc.connect());

    // The second one has already started when the first one is faster.
    let slow = new_phone();
    pc.line(second)
        .say(HandshakeMessage::PairRequest(slow.request()));
    let HandshakeMessage::PairChallenge(challenge) = pc.line(second).hear() else {
        panic!("the request was refused");
    };
    let result = ask_to_pair(&mut pc.line(first), ANNA);
    let (reveal, _) = slow.finish(&challenge).unwrap();
    pc.line(second).say(HandshakeMessage::PairReveal(reveal));
    pc.assert_rejected(second, FailureCode::PairingBusy, texts::PAIRING_BUSY);

    pc.line(third)
        .say(HandshakeMessage::PairRequest(new_phone().request()));
    pc.assert_rejected(third, FailureCode::PairingBusy, texts::PAIRING_BUSY);

    pc.answer(true);
    finish_pairing(&mut pc.line(first), &result);
}

#[test]
fn five_attempts_a_minute_are_enough() {
    let mut pc = Pc::new();
    for _ in 0..5 {
        let line = pc.connect();
        ask_to_pair(&mut pc.line(line), ANNA);
        pc.hang_up(line);
        pc.wait(seconds(10));
    }

    let line = pc.connect();
    pc.line(line)
        .say(HandshakeMessage::PairRequest(new_phone().request()));
    pc.assert_rejected(line, FailureCode::RateLimited, texts::PAIRING_TOO_OFTEN);

    // The first attempt is a minute old, so there is room for one more.
    pc.wait(seconds(10));
    let line = pc.connect();
    ask_to_pair(&mut pc.line(line), ANNA);
}

#[test]
fn pairing_can_be_turned_off_for_good() {
    let mut pc = Pc::new();
    let (_, _) = pc.connected(ANNA);
    pc.hub.allow_pairing(false);
    assert!(!pc.overview().allows_pairing);

    let mut pc = Pc::with(pc.storage.clone());
    let overview = pc.overview();
    assert!(!overview.allows_pairing);
    assert_eq!(overview.phones.len(), 1, "paired phones still work");
    let line = pc.connect();
    pc.line(line)
        .say(HandshakeMessage::PairRequest(new_phone().request()));
    pc.assert_rejected(line, FailureCode::PairingDisabled, texts::PAIRING_OFF);
}

#[test]
fn a_reveal_that_doesnt_match_the_request_is_refused() {
    let mut pc = Pc::new();
    let line = pc.connect();
    pc.line(line)
        .say(HandshakeMessage::PairRequest(new_phone().request()));
    let HandshakeMessage::PairChallenge(challenge) = pc.line(line).hear() else {
        panic!("the request was refused");
    };
    let (someone_else, _) = new_phone().finish(&challenge).unwrap();
    pc.line(line)
        .say(HandshakeMessage::PairReveal(someone_else));
    pc.assert_rejected(line, FailureCode::InvalidProof, texts::PAIRING_UNVERIFIED);
    assert!(pc.question.is_none());
}

// Signing in

fn hello(phone_id: &str, credential: &Secret) -> HandshakeMessage {
    let client = macremote_protocol::AuthClient::new(
        phone_id,
        "doesn’t matter yet",
        credential.clone(),
        Ephemeral::random(),
    );
    HandshakeMessage::AuthHello(client.hello())
}

#[test]
fn a_wrong_proof_is_refused() {
    let mut pc = Pc::new();
    let line = pc.connect();
    let credential = pc.pair(line, ANNA);
    let client = macremote_protocol::AuthClient::new(
        ANNA,
        pc.hub.computer_id(),
        credential,
        Ephemeral::random(),
    );
    pc.line(line)
        .say(HandshakeMessage::AuthHello(client.hello()));
    let HandshakeMessage::AuthChallenge(challenge) = pc.line(line).hear() else {
        panic!("the sign-in was refused");
    };
    let (mut response, _) = client.finish(&challenge).unwrap();
    response.proof[0] ^= 0xFF;
    pc.line(line).say(HandshakeMessage::AuthResponse(response));
    pc.assert_rejected(line, FailureCode::InvalidProof, texts::SIGN_IN_FAILED);
    assert!(!pc.overview().phones[0].is_connected);
}

#[test]
fn setting_up_takes_at_most_fifteen_seconds_without_the_person() {
    let mut pc = Pc::new();
    let silent = pc.connect();
    pc.wait(millis(14_999));
    assert_eq!(pc.line(silent).receive(), None);
    pc.wait(millis(1));
    pc.assert_rejected(silent, FailureCode::Timeout, texts::SETUP_TOO_SLOW);

    // A step doesn't give more time, but the question does.
    let line = pc.connect();
    pc.wait(seconds(14));
    ask_to_pair(&mut pc.line(line), ANNA);
    pc.wait(seconds(100));
    pc.answer(true);
    assert!(matches!(
        pc.line(line).hear(),
        HandshakeMessage::PairComplete(_)
    ));
    pc.wait(millis(14_999));
    assert_eq!(pc.line(line).receive(), None);
    pc.wait(millis(1));
    pc.assert_rejected(line, FailureCode::Timeout, texts::SETUP_TOO_SLOW);
}

#[test]
fn messages_that_make_no_sense_are_refused() {
    let mut pc = Pc::new();
    let refused = |pc: &mut Pc, message: &[u8], code, text: &str| {
        let line = pc.connect();
        pc.line(line).send(Frame::Plain(message.to_vec()));
        pc.assert_rejected(line, code, text);
    };
    refused(&mut pc, b"{", FailureCode::Malformed, texts::UNREADABLE);
    refused(
        &mut pc,
        &[b' '; 4 * 1024 + 1],
        FailureCode::Malformed,
        texts::UNREADABLE,
    );
    refused(
        &mut pc,
        br#"{"version":2,"type":"handshake","step":"auth.hello","payload":{}}"#,
        FailureCode::UnsupportedVersion,
        "This PC speaks protocol version 1.",
    );
    refused(
        &mut pc,
        &HandshakeMessage::PairAwaitingApproval.encode(),
        FailureCode::Malformed,
        texts::UNEXPECTED_STEP,
    );

    // Also while the person is asked, who then has nothing left to decide.
    let line = pc.connect();
    ask_to_pair(&mut pc.line(line), ANNA);
    pc.line(line)
        .say(HandshakeMessage::PairRequest(new_phone().request()));
    assert!(pc.question.is_none());
    pc.assert_rejected(line, FailureCode::Malformed, texts::UNEXPECTED_STEP);
}

// The encrypted connection

#[test]
fn anything_wrong_with_the_encryption_closes_at_once() {
    let mut pc = Pc::new();
    let ping = |id: &str| {
        Envelope::Command {
            id: id.into(),
            command: Command::Ping,
        }
        .encode()
    };

    let line = pc.connect();
    pc.line(line).send(Frame::Encrypted(ping("early")));
    assert!(!pc.open.contains(&line), "encrypted before the sign-in");

    let (line, mut phone) = pc.connected(ANNA);
    let frame = Frame::Encrypted(phone.channel.seal(&ping("once")));
    pc.line(line).send(frame.clone());
    assert!(phone.receive(&mut pc.line(line)).is_some());
    pc.line(line).send(frame);
    assert!(!pc.open.contains(&line), "repeated");

    let (line, mut phone) = pc.connected(ANNA);
    let _skipped = phone.channel.seal(&ping("skipped"));
    let frame = Frame::Encrypted(phone.channel.seal(&ping("next")));
    pc.line(line).send(frame);
    assert!(!pc.open.contains(&line), "out of order");

    let (line, _phone) = pc.connected(ANNA);
    pc.line(line)
        .say(HandshakeMessage::PairRequest(new_phone().request()));
    assert!(!pc.open.contains(&line), "plain after the sign-in");
    assert_eq!(pc.line(line).receive(), None);
}

#[test]
fn thirty_seconds_of_silence_end_the_connection() {
    let mut pc = Pc::new();
    let (line, mut phone) = pc.connected(ANNA);
    pc.wait(seconds(29));
    phone.send(&mut pc.line(line), Command::Ping);
    pc.wait(millis(29_999));
    assert!(pc.open.contains(&line));
    pc.wait(millis(1));
    assert!(!pc.open.contains(&line));
}

#[test]
fn a_flood_is_dropped_and_the_connection_stays() {
    let mut pc = Pc::new();
    let (line, mut phone) = pc.connected(ANNA);
    pc.record.take();
    for _ in 0..450 {
        phone.send(&mut pc.line(line), NUDGE);
    }
    assert_eq!(pc.record.take().len(), 400);

    pc.wait(millis(1_001));
    let id = phone.send(&mut pc.line(line), NAVIGATE_LEFT);
    assert_eq!(
        phone.receive(&mut pc.line(line)),
        Some(Envelope::Response(Response::success(id)))
    );
}

#[test]
fn a_removed_phone_is_disconnected_and_unknown() {
    let mut pc = Pc::new();
    let (anna, _) = pc.connected(ANNA);
    let (ben, _) = pc.connected(BEN);
    let credential = pc.pair_again(ANNA);
    let still_signing_in = pc.connect();
    pc.line(still_signing_in).say(hello(ANNA, &credential));

    pc.hub.remove(ANNA);
    pc.carry_out();
    assert!(!pc.open.contains(&anna));
    assert!(!pc.open.contains(&still_signing_in));
    assert!(pc.open.contains(&ben));
    let overview = pc.overview();
    assert_eq!(overview.phones.len(), 1);
    assert_eq!(overview.phones[0].id, BEN);

    let line = pc.connect();
    pc.line(line).say(hello(ANNA, &credential));
    pc.assert_rejected(line, FailureCode::UnknownDevice, texts::UNKNOWN_PHONE);
}

#[test]
fn quitting_disconnects_everyone() {
    let mut pc = Pc::new();
    pc.connected(ANNA);
    let line = pc.connect();
    ask_to_pair(&mut pc.line(line), BEN);
    pc.hub.quit();
    pc.carry_out();
    assert!(pc.open.is_empty());
    assert!(pc.question.is_none());
}

impl Pc {
    /// Pairs on a connection of its own, which is gone afterwards.
    fn pair_again(&mut self, phone_id: &str) -> Secret {
        let line = self.connect();
        let credential = self.pair(line, phone_id);
        self.hang_up(line);
        credential
    }
}

// Commands

#[test]
fn commands_run_and_are_answered() {
    let mut pc = Pc::new();
    let (line, mut phone) = pc.connected(ANNA);
    let id = phone.send(&mut pc.line(line), NAVIGATE_LEFT);
    assert_eq!(
        phone.receive(&mut pc.line(line)),
        Some(Envelope::Response(Response::success(id)))
    );
    assert_eq!(
        pc.record.take(),
        [Did::Sent(keys::press(&[VirtualKey::Left]))]
    );
}

#[test]
fn a_repeated_command_gets_the_first_answer_and_runs_once() {
    let mut pc = Pc::new();
    let (line, mut phone) = pc.connected(ANNA);
    let command = Envelope::Command {
        id: "same".into(),
        command: VOLUME_UP,
    }
    .encode();
    for _ in 0..3 {
        let frame = Frame::Encrypted(phone.channel.seal(&command));
        pc.line(line).send(frame);
        assert_eq!(
            phone.receive(&mut pc.line(line)),
            Some(Envelope::Response(Response::success("same")))
        );
    }
    assert_eq!(pc.record.take(), [Did::SetVolume(0.5625)]);
}

#[test]
fn streams_are_answered_only_when_they_fail() {
    let mut pc = Pc::new();
    let (line, mut phone) = pc.connected(ANNA);
    phone.send(&mut pc.line(line), NUDGE);
    phone.send(&mut pc.line(line), Command::Scroll { dx: 0.0, dy: 9.0 });
    assert_eq!(phone.receive(&mut pc.line(line)), None);
    assert_eq!(pc.record.take().len(), 2);

    let blocked = ErrorInfo::new(ErrorCode::Failed, texts::INPUT_BLOCKED);
    pc.computer.0.borrow_mut().input_error = Some(blocked.clone());
    let id = phone.send(&mut pc.line(line), NUDGE);
    assert_eq!(
        phone.receive(&mut pc.line(line)),
        Some(Envelope::Response(Response::failure(id, blocked)))
    );
}

#[test]
fn commands_that_cant_run_say_why() {
    let mut pc = Pc::new();
    let (line, mut phone) = pc.connected(ANNA);
    let mut answer_to = |phone: &mut SignedIn, message: &[u8]| {
        let frame = Frame::Encrypted(phone.channel.seal(message));
        pc.line(line).send(frame);
        match phone.receive(&mut pc.line(line)) {
            Some(Envelope::Response(Response {
                error: Some(error), ..
            })) => Some(error.code),
            None => None,
            other => panic!("not refused: {other:?}"),
        }
    };

    let sleep = Envelope::Command {
        id: "sleep".into(),
        command: Command::System(SystemAction::Sleep),
    };
    assert_eq!(
        answer_to(&mut phone, &sleep.encode()),
        Some(ErrorCode::Unsupported)
    );
    let too_far = Envelope::Command {
        id: "far".into(),
        command: Command::PointerMove {
            dx: 9_999.0,
            dy: 0.0,
        },
    };
    assert_eq!(
        answer_to(&mut phone, &too_far.encode()),
        Some(ErrorCode::InvalidParameters)
    );
    let from_the_future = br#"{"version":1,"type":"command","id":"new","action":"teleport"}"#;
    assert_eq!(
        answer_to(&mut phone, from_the_future),
        Some(ErrorCode::UnknownCommand)
    );
    assert_eq!(
        answer_to(&mut phone, b"nothing readable"),
        None,
        "without an identifier there is nothing to answer"
    );
    assert_eq!(pc.record.take(), []);
    assert!(pc.open.contains(&line));
}

#[test]
fn held_buttons_are_released_when_the_phone_goes_away() {
    let mut pc = Pc::new();
    let (line, mut phone) = pc.connected(ANNA);
    let button = MouseButton::Left;
    phone.send(
        &mut pc.line(line),
        Command::PointerButton {
            button,
            pressed: true,
        },
    );
    pc.record.take();
    pc.hang_up(line);
    assert_eq!(
        pc.record.take(),
        [Did::Sent(vec![Input::Button {
            button,
            down: false
        }])]
    );
}

// Status

/// Everything the phone was told since the last look.
fn news(pc: &mut Pc, line: SessionId, phone: &mut SignedIn) -> Vec<ComputerStatus> {
    std::iter::from_fn(|| phone.receive(&mut pc.line(line)))
        .filter_map(|message| match message {
            Envelope::Event(Event::Status(status)) => Some(status),
            _ => None,
        })
        .collect()
}

#[test]
fn every_phone_hears_what_changed_once() {
    let mut pc = Pc::new();
    let (anna, mut annas_phone) = pc.connected(ANNA);
    let (ben, mut bens_phone) = pc.connected(BEN);
    pc.wait(seconds(5));
    assert_eq!(news(&mut pc, anna, &mut annas_phone), [], "nothing new");

    // By a phone: soon.
    annas_phone.send(&mut pc.line(anna), VOLUME_UP);
    pc.wait(millis(120));
    let louder = pc.status();
    assert_eq!(louder.volume, Some(0.5625));
    let heard = [
        news(&mut pc, anna, &mut annas_phone),
        news(&mut pc, ben, &mut bens_phone),
    ];
    assert_eq!(heard, [vec![louder.clone()], vec![louder]]);

    // At the computer: within a second.
    pc.computer.0.borrow_mut().front_app = Some("Netflix".into());
    pc.wait(seconds(1));
    let netflix = pc.status();
    assert_eq!(netflix.front_app.as_deref(), Some("Netflix"));
    let heard = [
        news(&mut pc, anna, &mut annas_phone),
        news(&mut pc, ben, &mut bens_phone),
    ];
    assert_eq!(heard, [vec![netflix.clone()], vec![netflix]]);

    pc.wait(seconds(5));
    assert_eq!(news(&mut pc, anna, &mut annas_phone), []);
}

#[test]
fn a_phone_can_ask_for_the_status() {
    let mut pc = Pc::new();
    let (line, mut phone) = pc.connected(ANNA);
    pc.computer.0.borrow_mut().front_app = None;
    let id = phone.send(&mut pc.line(line), Command::RefreshStatus);
    let answers: Vec<Envelope> = std::iter::from_fn(|| phone.receive(&mut pc.line(line))).collect();
    assert_eq!(
        answers,
        [
            Envelope::Event(Event::Status(pc.status())),
            Envelope::Event(Event::Apps(vec![])),
            Envelope::Response(Response::success(id)),
        ]
    );
    pc.wait(seconds(1));
    assert_eq!(news(&mut pc, line, &mut phone), [], "it knows already");
}

#[test]
fn nothing_is_due_while_nobody_is_connected() {
    let mut pc = Pc::new();
    assert_eq!(pc.hub.deadline(), None);
    let (line, _) = pc.connected(ANNA);
    assert!(pc.hub.deadline().is_some());
    pc.hang_up(line);
    pc.wait(seconds(2));
    assert_eq!(pc.hub.deadline(), None);
}
