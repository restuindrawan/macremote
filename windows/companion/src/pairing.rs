use std::{
    collections::VecDeque,
    time::{Duration, Instant},
};

use macremote_protocol::{FailureCode, HandshakeFailure};

use crate::{
    hub::{ApprovalId, SessionId},
    texts,
};

const ATTEMPTS_PER_WINDOW: usize = 5;
const WINDOW: Duration = Duration::from_secs(60);

/// Lets phones pair one at a time and not too often, and always asks the person at the
/// computer.
pub(crate) struct Pairing {
    attempts: VecDeque<Instant>,
    question: Option<Question>,
    questions_asked: ApprovalId,
    approval_time: Duration,
}

struct Question {
    id: ApprovalId,
    session: SessionId,
    ends: Instant,
}

impl Pairing {
    pub fn new(approval_time: Duration) -> Self {
        Self {
            attempts: VecDeque::new(),
            question: None,
            questions_asked: 0,
            approval_time,
        }
    }

    /// Whether a phone may start to pair now.
    pub fn admit(&mut self, is_allowed: bool, now: Instant) -> Result<(), HandshakeFailure> {
        if !is_allowed {
            return Err(HandshakeFailure::new(
                FailureCode::PairingDisabled,
                texts::PAIRING_OFF,
            ));
        }
        self.check_free()?;
        self.attempts
            .retain(|attempt| now.duration_since(*attempt) <= WINDOW);
        if self.attempts.len() >= ATTEMPTS_PER_WINDOW {
            return Err(HandshakeFailure::new(
                FailureCode::RateLimited,
                texts::PAIRING_TOO_OFTEN,
            ));
        }
        self.attempts.push_back(now);
        Ok(())
    }

    /// Starts waiting for the person. Fails when another phone was faster.
    pub fn ask(
        &mut self,
        session: SessionId,
        now: Instant,
    ) -> Result<ApprovalId, HandshakeFailure> {
        self.check_free()?;
        self.questions_asked += 1;
        self.question = Some(Question {
            id: self.questions_asked,
            session,
            ends: now + self.approval_time,
        });
        Ok(self.questions_asked)
    }

    /// Ends the question and tells whose it was. An answer to an older question changes nothing.
    pub fn answer(&mut self, id: ApprovalId) -> Option<SessionId> {
        self.question
            .take_if(|question| question.id == id)
            .map(|question| question.session)
    }

    /// Ends the question of a phone that went away.
    pub fn withdraw(&mut self, session: SessionId) -> Option<ApprovalId> {
        self.question
            .take_if(|question| question.session == session)
            .map(|question| question.id)
    }

    /// The question nobody answered in time.
    pub fn expired(&self, now: Instant) -> Option<ApprovalId> {
        self.question
            .as_ref()
            .filter(|question| question.ends <= now)
            .map(|question| question.id)
    }

    pub fn deadline(&self) -> Option<Instant> {
        self.question.as_ref().map(|question| question.ends)
    }

    fn check_free(&self) -> Result<(), HandshakeFailure> {
        match self.question {
            None => Ok(()),
            Some(_) => Err(HandshakeFailure::new(
                FailureCode::PairingBusy,
                texts::PAIRING_BUSY,
            )),
        }
    }
}
