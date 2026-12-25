use std::{
    collections::BTreeMap,
    io::{self, ErrorKind, Read, Write},
    net::{Ipv4Addr, Ipv6Addr, SocketAddr},
    sync::{Arc, mpsc},
    time::{Duration, Instant},
};

use macremote_protocol::{Frame, limits::COMMAND_FRAME_BYTES};
use mio::{
    Events, Interest, Poll, Registry, Token, Waker,
    net::{TcpListener, TcpStream},
};
use socket2::{Domain, SockRef, Socket, TcpKeepalive, Type};

use crate::{
    computer::Computer,
    hub::{Approval, ApprovalId, Effect, Hub, Overview, SessionId},
};

/// Also counts phones that are still signing in.
const MOST_CONNECTIONS: usize = 8;
/// A phone that leaves this much unread is gone. Everything it gets is small.
const MOST_UNSENT_BYTES: usize = 64 * 1024;
const RETRY_TIME: Duration = Duration::from_secs(3);

const LISTENER: Token = Token(0);
const REQUESTS: Token = Token(1);
const FIRST_SESSION: SessionId = 2;

/// Where the person at the computer sees what happens and gets asked.
pub trait Ui {
    fn show_state(&mut self, state: State);
    fn show_overview(&mut self, overview: Overview);
    /// The answer comes back as [`Request::Decide`].
    fn ask(&mut self, approval: Approval);
    /// The question is over. Closes it if it's still open.
    fn dismiss(&mut self, approval: ApprovalId);
}

/// Whether phones can connect.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum State {
    Ready {
        port: u16,
    },
    /// For the system's reason. The server tries again soon.
    Unavailable(String),
}

/// What the person at the computer wants.
#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Request {
    Decide {
        approval: ApprovalId,
        approved: bool,
    },
    AllowPairing(bool),
    /// Forgets the phone with this identifier.
    Remove(String),
    Quit,
}

/// Passes requests to a running server, from any thread.
#[derive(Clone)]
pub struct Requests {
    sender: mpsc::Sender<Request>,
    waker: Arc<Waker>,
}

impl Requests {
    pub fn send(&self, request: Request) {
        // Fails only after the server has quit, and then nothing is left to do.
        if self.sender.send(request).is_ok() {
            let _ = self.waker.wake();
        }
    }
}

/// Lets phones connect over TCP. Everything happens on the thread that calls [`Server::run`].
pub struct Server {
    poll: Poll,
    requests: mpsc::Receiver<Request>,
    /// Works only as long as it's kept.
    _waker: Arc<Waker>,
    preferred_port: u16,
    listener: Option<TcpListener>,
    /// When to listen again after a failure.
    retry_at: Option<Instant>,
    connections: BTreeMap<SessionId, Connection>,
    next_session: SessionId,
}

impl Server {
    /// Uses any other free port when the preferred one is taken.
    pub fn new(preferred_port: u16) -> io::Result<(Self, Requests)> {
        let poll = Poll::new()?;
        let waker = Arc::new(Waker::new(poll.registry(), REQUESTS)?);
        let (sender, requests) = mpsc::channel();
        let server = Self {
            poll,
            requests,
            _waker: waker.clone(),
            preferred_port,
            listener: None,
            retry_at: None,
            connections: BTreeMap::new(),
            next_session: FIRST_SESSION,
        };
        Ok((server, Requests { sender, waker }))
    }

    /// Serves phones until [`Request::Quit`].
    pub fn run<C: Computer>(mut self, mut hub: Hub<C>, mut ui: impl Ui) -> io::Result<()> {
        let mut events = Events::with_capacity(64);
        self.listen(&mut ui);
        loop {
            self.carry_out(&mut hub, &mut ui);

            match self.poll.poll(&mut events, self.waiting_time(&hub)) {
                Err(error) if error.kind() == ErrorKind::Interrupted => {}
                result => result?,
            }
            let now = Instant::now();
            for event in &events {
                match event.token() {
                    LISTENER => self.accept(&mut hub, &mut ui, now),
                    REQUESTS => {}
                    // Tries both ways, because reading and writing also tell what is wrong.
                    Token(id) => {
                        if let Some(connection) = self.connections.get_mut(&id) {
                            connection.may_have_more = true;
                            if connection.flush().is_err() {
                                self.lose(id, &mut hub);
                            }
                        }
                    }
                }
            }
            self.read(&mut hub, now);

            while let Ok(request) = self.requests.try_recv() {
                match request {
                    Request::Decide { approval, approved } => hub.decide(approval, approved, now),
                    Request::AllowPairing(allowed) => hub.allow_pairing(allowed),
                    Request::Remove(phone_id) => hub.remove(&phone_id),
                    Request::Quit => {
                        hub.quit();
                        self.carry_out(&mut hub, &mut ui);
                        return Ok(());
                    }
                }
            }

            hub.tick(now);
            if self.retry_at.is_some_and(|at| at <= now) {
                self.listen(&mut ui);
            }
        }
    }

    /// How long nothing is due, or forever.
    fn waiting_time<C: Computer>(&self, hub: &Hub<C>) -> Option<Duration> {
        if self
            .connections
            .values()
            .any(|connection| connection.may_have_more)
        {
            return Some(Duration::ZERO);
        }
        let next = hub.deadline().into_iter().chain(self.retry_at).min()?;
        Some(next.saturating_duration_since(Instant::now()))
    }

    fn carry_out<C: Computer>(&mut self, hub: &mut Hub<C>, ui: &mut impl Ui) {
        while let Some(effect) = hub.next_effect() {
            match effect {
                Effect::Send(id, frame) => {
                    if let Some(connection) = self.connections.get_mut(&id)
                        && connection.send(&frame).is_err()
                    {
                        self.lose(id, hub);
                    }
                }
                Effect::Close(id) => {
                    self.connections.remove(&id);
                }
                Effect::Ask(approval) => ui.ask(approval),
                Effect::Dismiss(approval) => ui.dismiss(approval),
            }
        }
        if let Some(overview) = hub.next_overview() {
            ui.show_overview(overview);
        }
    }

    fn listen(&mut self, ui: &mut impl Ui) {
        self.retry_at = None;
        match start_listening(self.preferred_port, self.poll.registry()) {
            Ok((listener, port)) => {
                self.listener = Some(listener);
                ui.show_state(State::Ready { port });
            }
            Err(error) => self.retry_later(&error, ui),
        }
    }

    fn retry_later(&mut self, error: &io::Error, ui: &mut impl Ui) {
        self.listener = None;
        self.retry_at = Some(Instant::now() + RETRY_TIME);
        ui.show_state(State::Unavailable(error.to_string()));
    }

    fn accept<C: Computer>(&mut self, hub: &mut Hub<C>, ui: &mut impl Ui, now: Instant) {
        while let Some(listener) = &self.listener {
            let stream = match listener.accept() {
                Ok((stream, _)) => stream,
                Err(error) => match error.kind() {
                    ErrorKind::WouldBlock => return,
                    // This phone has given up already. The next one may not have.
                    ErrorKind::ConnectionAborted
                    | ErrorKind::ConnectionReset
                    | ErrorKind::Interrupted => continue,
                    _ => return self.retry_later(&error, ui),
                },
            };
            if self.connections.len() >= MOST_CONNECTIONS {
                continue;
            }
            let id = self.next_session;
            if let Ok(connection) = Connection::new(stream, id, self.poll.registry()) {
                self.next_session += 1;
                self.connections.insert(id, connection);
                hub.opened(id, now);
            }
        }
    }

    /// Reads a part from every phone that may have sent something, so all get their turn.
    fn read<C: Computer>(&mut self, hub: &mut Hub<C>, now: Instant) {
        let mut lost = vec![];
        for (&id, connection) in &mut self.connections {
            if connection.may_have_more
                && connection
                    .read(|frame| hub.received(id, &frame, now))
                    .is_err()
            {
                lost.push(id);
            }
        }
        for id in lost {
            self.lose(id, hub);
        }
    }

    fn lose<C: Computer>(&mut self, id: SessionId, hub: &mut Hub<C>) {
        self.connections.remove(&id);
        hub.lost(id);
    }
}

fn start_listening(preferred_port: u16, registry: &Registry) -> io::Result<(TcpListener, u16)> {
    // Windows keeps some ports for itself, so any error means that another one may work.
    let mut listener = bind(preferred_port).or_else(|_| bind(0))?;
    registry.register(&mut listener, LISTENER, Interest::READABLE)?;
    let port = listener.local_addr()?.port();
    Ok((listener, port))
}

fn bind(port: u16) -> io::Result<TcpListener> {
    // Takes IPv4 connections as well.
    match bind_to((Ipv6Addr::UNSPECIFIED, port).into()) {
        Err(error) if error.kind() != ErrorKind::AddrInUse => {
            // The system may have IPv6 turned off.
            bind_to((Ipv4Addr::UNSPECIFIED, port).into())
        }
        result => result,
    }
}

fn bind_to(address: SocketAddr) -> io::Result<TcpListener> {
    let socket = Socket::new(Domain::for_address(address), Type::STREAM, None)?;
    if address.is_ipv6() {
        socket.set_only_v6(false)?;
    }
    // Lets a restart have the port back at once. On Windows it means something else: two
    // programs on the same port.
    #[cfg(unix)]
    socket.set_reuse_address(true)?;
    socket.bind(&address.into())?;
    socket.listen(16)?;
    socket.set_nonblocking(true)?;
    Ok(TcpListener::from_std(socket.into()))
}

struct Connection {
    stream: TcpStream,
    may_have_more: bool,
    /// Has arrived, but isn't a whole frame yet.
    arrived: Vec<u8>,
    /// Waits until the phone has read what is before it.
    unsent: Vec<u8>,
}

impl Connection {
    fn new(mut stream: TcpStream, id: SessionId, registry: &Registry) -> io::Result<Self> {
        stream.set_nodelay(true)?;
        // Notices a phone that has left the network. The hub's own limits are still there
        // when a system refuses one of these.
        let keepalive = TcpKeepalive::new()
            .with_time(Duration::from_secs(10))
            .with_interval(Duration::from_secs(5))
            .with_retries(3);
        let _ = SockRef::from(&stream).set_tcp_keepalive(&keepalive);
        registry.register(
            &mut stream,
            Token(id),
            Interest::READABLE | Interest::WRITABLE,
        )?;
        Ok(Self {
            stream,
            may_have_more: true,
            arrived: vec![],
            unsent: vec![],
        })
    }

    /// Reads one part of what has arrived. An error means that the connection is over.
    fn read(&mut self, mut handle: impl FnMut(Frame)) -> io::Result<()> {
        let mut part = [0; 16 * 1024];
        match self.stream.read(&mut part) {
            Ok(0) => return Err(ErrorKind::UnexpectedEof.into()),
            Ok(count) => self.arrived.extend_from_slice(&part[..count]),
            Err(error) if error.kind() == ErrorKind::WouldBlock => self.may_have_more = false,
            Err(error) if error.kind() == ErrorKind::Interrupted => {}
            Err(error) => return Err(error),
        }
        while let Some(frame) = Frame::take(&mut self.arrived, COMMAND_FRAME_BYTES)? {
            handle(frame);
        }
        Ok(())
    }

    fn send(&mut self, frame: &Frame) -> io::Result<()> {
        self.unsent.extend(frame.to_wire());
        self.flush()
    }

    /// Sends as much as the phone takes right now.
    fn flush(&mut self) -> io::Result<()> {
        while !self.unsent.is_empty() {
            match self.stream.write(&self.unsent) {
                Ok(0) => return Err(ErrorKind::WriteZero.into()),
                Ok(count) => {
                    self.unsent.drain(..count);
                }
                Err(error) if error.kind() == ErrorKind::WouldBlock => break,
                Err(error) if error.kind() == ErrorKind::Interrupted => {}
                Err(error) => return Err(error),
            }
        }
        if self.unsent.len() > MOST_UNSENT_BYTES {
            return Err(ErrorKind::TimedOut.into());
        }
        Ok(())
    }
}
