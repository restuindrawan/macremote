use std::{
    collections::{BTreeMap, VecDeque},
    mem,
    time::{Duration, Instant},
};

use macremote_protocol::{ComputerStatus, Frame, sanitized_name};

use crate::{
    computer::Computer,
    controls::Controls,
    pairing::Pairing,
    session::{Answer, Session},
    store::Store,
    texts,
};

/// How long the person has to answer the question about a new phone.
pub const APPROVAL_TIME: Duration = Duration::from_secs(120);

/// How often to look for changes made at the computer itself, for the phones' status.
const LOOK_INTERVAL: Duration = Duration::from_secs(1);

/// One connection. Never used again for another one.
pub type SessionId = usize;
/// One question about a new phone. Never used again for another one.
pub type ApprovalId = u64;

/// All phones that are connected and what they may do.
///
/// Does no input or output: [`Hub::next_effect`] tells what to do after every call.
pub struct Hub<C> {
    sessions: BTreeMap<SessionId, Session>,
    shared: Shared<C>,
}

/// What the hub needs from the outside.
pub enum Effect {
    Send(SessionId, Frame),
    /// The hub has already forgotten this connection.
    Close(SessionId),
    /// Ask the person, then call [`Hub::decide`].
    Ask(Approval),
    /// The question is over, answered or not.
    Dismiss(ApprovalId),
}

/// A phone that wants to pair. The person allows it if the phone shows the same code.
pub struct Approval {
    pub id: ApprovalId,
    pub phone_name: String,
    /// For people, such as `482 913`.
    pub code: String,
}

/// What the person sees about the phones.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Overview {
    /// In the order they were paired.
    pub phones: Vec<PhoneOverview>,
    pub allows_pairing: bool,
    /// Why the last change will be gone after a restart, if it couldn't be saved.
    pub problem: Option<String>,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct PhoneOverview {
    pub id: String,
    pub name: String,
    pub is_connected: bool,
}

/// What the sessions use together.
pub(crate) struct Shared<C> {
    pub name: String,
    pub store: Store,
    pub controls: Controls<C>,
    pub pairing: Pairing,
    pub effects: VecDeque<Effect>,
    /// Whether the person sees something old.
    pub has_changed: bool,
    /// When to compare the computer's status with what the phones know.
    look_at: Option<Instant>,
}

impl<C: Computer> Hub<C> {
    /// `name` is what phones call this computer.
    pub fn new(name: &str, approval_time: Duration, store: Store, computer: C) -> Self {
        Self {
            sessions: BTreeMap::new(),
            shared: Shared {
                name: sanitized_name(name, texts::COMPUTER_FALLBACK_NAME),
                store,
                controls: Controls::new(computer),
                pairing: Pairing::new(approval_time),
                effects: VecDeque::new(),
                has_changed: true,
                look_at: None,
            },
        }
    }

    pub fn name(&self) -> &str {
        &self.shared.name
    }

    pub fn computer_id(&self) -> &str {
        self.shared.store.computer_id()
    }

    pub fn next_effect(&mut self) -> Option<Effect> {
        self.shared.effects.pop_front()
    }

    /// The overview, if it changed since the last call.
    pub fn next_overview(&mut self) -> Option<Overview> {
        if !mem::take(&mut self.shared.has_changed) {
            return None;
        }
        let store = &self.shared.store;
        Some(Overview {
            phones: store
                .phones()
                .iter()
                .map(|phone| PhoneOverview {
                    id: phone.id.clone(),
                    name: phone.name.clone(),
                    is_connected: self.sessions.values().any(|session| {
                        session.is_connected() && session.phone_id() == Some(&phone.id)
                    }),
                })
                .collect(),
            allows_pairing: store.allows_pairing(),
            problem: store.problem().map(str::to_owned),
        })
    }

    /// Someone connected.
    pub fn opened(&mut self, id: SessionId, now: Instant) {
        self.sessions.insert(id, Session::new(id, now));
    }

    pub fn received(&mut self, id: SessionId, frame: &Frame, now: Instant) {
        if let Some(session) = self.sessions.get_mut(&id)
            && session.receive(frame, &mut self.shared, now).is_break()
        {
            self.close(id);
        }
    }

    /// The other side closed the connection, or it broke.
    pub fn lost(&mut self, id: SessionId) {
        let Some(session) = self.sessions.remove(&id) else {
            return;
        };
        self.shared.withdraw_question(id);
        if session.is_connected() {
            self.shared.controls.release_buttons();
            self.shared.has_changed = true;
        }
    }

    /// The person's answer to [`Effect::Ask`].
    pub fn decide(&mut self, approval: ApprovalId, approved: bool, now: Instant) {
        let answer = if approved {
            Answer::Pair
        } else {
            Answer::Decline
        };
        self.answer(approval, answer, now);
    }

    pub fn allow_pairing(&mut self, allowed: bool) {
        self.shared.store.set_allows_pairing(allowed);
        self.shared.has_changed = true;
    }

    /// Forgets a phone and disconnects it. It has to pair again.
    pub fn remove(&mut self, phone_id: &str) {
        self.shared.store.remove(phone_id);
        self.shared.has_changed = true;
        self.close_all(|session| session.phone_id() == Some(phone_id));
    }

    /// Disconnects everyone, before the companion quits.
    pub fn quit(&mut self) {
        self.close_all(|_| true);
    }

    /// When [`Hub::tick`] has something to do.
    pub fn deadline(&self) -> Option<Instant> {
        self.sessions
            .values()
            .filter_map(Session::deadline)
            .chain(self.shared.pairing.deadline())
            .chain(self.shared.look_at)
            .min()
    }

    /// Does what is due by now.
    pub fn tick(&mut self, now: Instant) {
        if let Some(approval) = self.shared.pairing.expired(now) {
            self.answer(approval, Answer::None, now);
        }
        for id in self.sessions.keys().copied().collect::<Vec<_>>() {
            if let Some(session) = self.sessions.get_mut(&id)
                && session.tick(&mut self.shared, now).is_break()
            {
                self.close(id);
            }
        }
        if self.shared.look_at.is_some_and(|at| at <= now) {
            self.look(now);
        }
    }

    /// Tells the phones what changed on the computer.
    fn look(&mut self, now: Instant) {
        self.shared.look_at = None;
        if !self.sessions.values().any(Session::is_connected) {
            return;
        }
        self.shared.look_by(now + LOOK_INTERVAL);
        let status = self.shared.status();
        for session in self.sessions.values_mut() {
            session.update(&status, &mut self.shared);
        }
    }

    fn answer(&mut self, approval: ApprovalId, answer: Answer, now: Instant) {
        let Some(id) = self.shared.pairing.answer(approval) else {
            return;
        };
        self.shared.effects.push_back(Effect::Dismiss(approval));
        if let Some(session) = self.sessions.get_mut(&id) {
            session.answered(answer, &mut self.shared, now);
        }
    }

    fn close(&mut self, id: SessionId) {
        self.lost(id);
        self.shared.effects.push_back(Effect::Close(id));
    }

    fn close_all(&mut self, which: impl Fn(&Session) -> bool) {
        let ids: Vec<SessionId> = self
            .sessions
            .iter()
            .filter(|(_, session)| which(session))
            .map(|(&id, _)| id)
            .collect();
        for id in ids {
            self.close(id);
        }
    }
}

impl<C> Shared<C> {
    /// Closes the question about a phone that can't pair any more.
    pub fn withdraw_question(&mut self, id: SessionId) {
        if let Some(approval) = self.pairing.withdraw(id) {
            self.effects.push_back(Effect::Dismiss(approval));
        }
    }

    /// Looks at the computer's status no later than this.
    pub fn look_by(&mut self, at: Instant) {
        self.look_at = Some(self.look_at.map_or(at, |earlier| earlier.min(at)));
    }
}

impl<C: Computer> Shared<C> {
    pub fn status(&self) -> ComputerStatus {
        self.controls.status(&self.name)
    }
}
