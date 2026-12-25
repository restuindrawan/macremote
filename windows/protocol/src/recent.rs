use std::collections::{HashMap, VecDeque};

use crate::Response;

/// The answers to the last commands, so a repeated command gets its first answer and
/// doesn't run twice.
pub struct RecentResponses {
    order: VecDeque<String>,
    responses: HashMap<String, Response>,
    capacity: usize,
}

impl RecentResponses {
    pub fn new(capacity: usize) -> Self {
        Self {
            order: VecDeque::new(),
            responses: HashMap::new(),
            capacity,
        }
    }

    pub fn get(&self, id: &str) -> Option<&Response> {
        self.responses.get(id)
    }

    /// Keeps the first answer for an identifier and forgets the oldest one when full.
    pub fn record(&mut self, response: Response) {
        if self.responses.contains_key(&response.id) {
            return;
        }
        self.order.push_back(response.id.clone());
        self.responses.insert(response.id.clone(), response);
        if self.order.len() > self.capacity
            && let Some(oldest) = self.order.pop_front()
        {
            self.responses.remove(&oldest);
        }
    }
}

impl Default for RecentResponses {
    fn default() -> Self {
        Self::new(128)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{ErrorCode, ErrorInfo};

    #[test]
    fn first_answer_wins_and_the_oldest_goes_first() {
        let mut recent = RecentResponses::new(2);
        recent.record(Response::success("a"));
        recent.record(Response::failure(
            "a",
            ErrorInfo::new(ErrorCode::Failed, "later"),
        ));
        assert_eq!(recent.get("a"), Some(&Response::success("a")));

        recent.record(Response::success("b"));
        recent.record(Response::success("c"));
        assert_eq!(recent.get("a"), None);
        assert!(recent.get("b").is_some() && recent.get("c").is_some());
    }
}
