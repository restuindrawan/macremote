//! The server over real TCP.

mod phone;

use std::{
    io::{ErrorKind, Read, Write},
    net::{Ipv4Addr, TcpStream},
    sync::mpsc,
    thread::{self, JoinHandle},
    time::Duration,
};

use companion::{
    hub::{APPROVAL_TIME, Approval, ApprovalId, Hub, Overview},
    pretend::{MemoryStorage, PretendComputer, Record},
    server::{Request, Requests, Server, State, Ui},
    store::Store,
};
use macremote_protocol::{
    Command, Envelope, Event, Frame, NavigationAction, Response, limits::COMMAND_FRAME_BYTES,
};
use phone::{Line, ask_to_pair, finish_pairing, sign_in};

/// Much longer than anything here takes.
const PATIENCE: Duration = Duration::from_secs(10);

/// A running companion whose person allows everyone.
struct Companion {
    port: u16,
    computer_id: String,
    record: Record,
    requests: Requests,
    thread: Option<JoinHandle<()>>,
}

impl Companion {
    fn start(preferred_port: u16) -> Self {
        let record = Record::default();
        let store = Store::open(MemoryStorage::default()).unwrap();
        let computer = PretendComputer::new(record.writer());
        let hub = Hub::new("Living room PC", APPROVAL_TIME, store, computer);
        let computer_id = hub.computer_id().to_owned();
        let (server, requests) = Server::new(preferred_port).unwrap();
        let (states, next_state) = mpsc::channel();
        let ui = Agreeable {
            states,
            requests: requests.clone(),
        };
        let thread = thread::spawn(move || server.run(hub, ui).unwrap());
        let State::Ready { port } = next_state.recv_timeout(PATIENCE).unwrap() else {
            panic!("nothing listens");
        };
        Self {
            port,
            computer_id,
            record,
            requests,
            thread: Some(thread),
        }
    }

    fn connect(&self) -> TcpStream {
        let stream = TcpStream::connect((Ipv4Addr::LOCALHOST, self.port)).unwrap();
        stream.set_read_timeout(Some(PATIENCE)).unwrap();
        stream
    }

    fn quit(&mut self) {
        self.requests.send(Request::Quit);
        if let Some(thread) = self.thread.take() {
            thread.join().unwrap();
        }
    }
}

impl Drop for Companion {
    fn drop(&mut self) {
        self.quit();
    }
}

struct Agreeable {
    states: mpsc::Sender<State>,
    requests: Requests,
}

impl Ui for Agreeable {
    fn show_state(&mut self, state: State) {
        let _ = self.states.send(state);
    }
    fn show_overview(&mut self, _: Overview) {}
    fn ask(&mut self, approval: Approval) {
        self.requests.send(Request::Decide {
            approval: approval.id,
            approved: true,
        });
    }
    fn dismiss(&mut self, _: ApprovalId) {}
}

impl Line for TcpStream {
    fn send(&mut self, frame: Frame) {
        self.write_all(&frame.to_wire()).unwrap();
    }
    fn receive(&mut self) -> Option<Frame> {
        Frame::read(self, 1024 * 1024).unwrap()
    }
}

/// The companion hangs up without another word.
fn assert_closed(stream: &mut TcpStream) {
    match stream.read(&mut [0; 1]) {
        Ok(0) => {}
        // What a system says when something was still on its way.
        Err(error)
            if matches!(
                error.kind(),
                ErrorKind::ConnectionReset | ErrorKind::ConnectionAborted
            ) => {}
        other => panic!("still open: {other:?}"),
    }
}

#[test]
fn a_phone_pairs_signs_in_and_controls_the_computer() {
    let companion = Companion::start(0);
    let mut line = companion.connect();
    let result = ask_to_pair(&mut line, "phone");
    let credential = finish_pairing(&mut line, &result);

    // On the same connection first, on a new one later.
    for mut line in [line, companion.connect()] {
        let mut phone = sign_in(&mut line, "phone", &companion.computer_id, &credential);
        assert!(matches!(
            phone.receive(&mut line),
            Some(Envelope::Event(Event::Status(status))) if status.name == "Living room PC"
        ));
        assert!(matches!(
            phone.receive(&mut line),
            Some(Envelope::Event(Event::Apps(_)))
        ));
        assert!(matches!(
            phone.receive(&mut line),
            Some(Envelope::Event(Event::NowPlaying(None)))
        ));

        companion.record.take();
        let id = phone.send(&mut line, Command::Navigation(NavigationAction::Left));
        assert_eq!(
            phone.receive(&mut line),
            Some(Envelope::Response(Response::success(id)))
        );
        assert_eq!(companion.record.take().len(), 1);
    }
}

#[test]
fn frames_may_arrive_in_pieces() {
    let companion = Companion::start(0);
    let mut line = companion.connect();
    line.set_nodelay(true).unwrap();
    for byte in Frame::Plain(b"{".to_vec()).to_wire() {
        line.write_all(&[byte]).unwrap();
        thread::sleep(Duration::from_millis(5));
    }
    assert!(matches!(line.receive(), Some(Frame::Plain(_))));
    assert_closed(&mut line);
}

#[test]
fn unknown_and_oversized_frames_close_the_connection() {
    let companion = Companion::start(0);
    let too_large = u32::try_from(COMMAND_FRAME_BYTES + 1)
        .unwrap()
        .to_be_bytes();
    for start in [[&[1], &too_large[..]].concat(), vec![9, 0, 0, 0, 0]] {
        let mut line = companion.connect();
        line.write_all(&start).unwrap();
        assert_closed(&mut line);
    }
}

#[test]
fn eight_phones_are_the_most() {
    let companion = Companion::start(0);
    let mut lines: Vec<TcpStream> = (0..8).map(|_| companion.connect()).collect();
    assert_closed(&mut companion.connect());

    lines.pop();
    // The companion may need a moment to notice.
    let makes_room = (0..100).any(|_| {
        thread::sleep(Duration::from_millis(20));
        let mut line = companion.connect();
        line.write_all(&Frame::Plain(b"{".to_vec()).to_wire())
            .is_ok()
            && matches!(Frame::read(&mut line, 1024), Ok(Some(_)))
    });
    assert!(makes_room);
}

#[test]
fn another_port_is_used_when_the_preferred_one_is_taken() {
    let first = Companion::start(0);
    let second = Companion::start(first.port);
    assert_ne!(second.port, first.port);
    second.connect();
}

#[test]
fn quitting_closes_every_connection() {
    let mut companion = Companion::start(0);
    let mut line = companion.connect();
    line.send(Frame::Plain(b"{".to_vec()));
    assert!(line.receive().is_some());
    companion.quit();
    assert_closed(&mut line);
    assert!(TcpStream::connect((Ipv4Addr::LOCALHOST, companion.port)).is_err());
}
