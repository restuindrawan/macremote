use std::io;

use macremote_protocol::{Secret, limits::KEY_BYTES};
use serde::{Deserialize, Serialize};
use uuid::Uuid;
use zeroize::Zeroizing;

/// Where the companion keeps what it must remember. The real one encrypts it, because it
/// holds the phones' credentials.
pub trait Storage: Send {
    /// What was saved last, or nothing on the very first start.
    fn load(&mut self) -> io::Result<Option<Vec<u8>>>;
    /// Replaces it completely or, on an error, not at all.
    fn save(&mut self, content: &[u8]) -> io::Result<()>;
}

/// A phone that may control this computer.
pub struct Phone {
    pub id: String,
    pub name: String,
    pub credential: Secret,
}

/// The computer's identity, its paired phones and whether new ones may pair.
pub struct Store {
    computer_id: String,
    allows_pairing: bool,
    phones: Vec<Phone>,
    storage: Box<dyn Storage>,
    problem: Option<String>,
}

#[derive(Serialize, Deserialize)]
struct Saved {
    computer_id: String,
    allows_pairing: bool,
    phones: Vec<SavedPhone>,
}

#[derive(Serialize, Deserialize)]
struct SavedPhone {
    id: String,
    name: String,
    credential: [u8; KEY_BYTES],
}

impl Store {
    /// Opens what was saved. On the first start, the computer gets a random identifier that
    /// it keeps from then on, because phones recognize it by that.
    pub fn open(mut storage: impl Storage + 'static) -> io::Result<Self> {
        let saved = storage.load()?.map(Zeroizing::new);
        let is_new = saved.is_none();
        let saved = match saved {
            Some(content) => serde_json::from_slice(&content)?,
            None => Saved {
                computer_id: Uuid::new_v4().to_string(),
                allows_pairing: true,
                phones: vec![],
            },
        };

        let mut store = Self {
            computer_id: saved.computer_id,
            allows_pairing: saved.allows_pairing,
            phones: saved
                .phones
                .into_iter()
                .map(|phone| Phone {
                    id: phone.id,
                    name: phone.name,
                    credential: Secret::new(phone.credential),
                })
                .collect(),
            storage: Box::new(storage),
            problem: None,
        };
        if is_new {
            store.save();
        }
        Ok(store)
    }

    pub fn computer_id(&self) -> &str {
        &self.computer_id
    }

    pub fn allows_pairing(&self) -> bool {
        self.allows_pairing
    }

    pub fn set_allows_pairing(&mut self, allowed: bool) {
        self.allows_pairing = allowed;
        self.save();
    }

    pub fn phones(&self) -> &[Phone] {
        &self.phones
    }

    pub fn phone(&self, id: &str) -> Option<&Phone> {
        self.phones.iter().find(|phone| phone.id == id)
    }

    /// Adds a phone. One that pairs again gets its new name and credential.
    pub fn add(&mut self, phone: Phone) {
        match self.phones.iter_mut().find(|known| known.id == phone.id) {
            Some(known) => *known = phone,
            None => self.phones.push(phone),
        }
        self.save();
    }

    pub fn remove(&mut self, id: &str) {
        self.phones.retain(|phone| phone.id != id);
        self.save();
    }

    /// Why the last change couldn't be saved. It works until the companion quits.
    pub fn problem(&self) -> Option<&str> {
        self.problem.as_deref()
    }

    fn save(&mut self) {
        let saved = Saved {
            computer_id: self.computer_id.clone(),
            allows_pairing: self.allows_pairing,
            phones: self
                .phones
                .iter()
                .map(|phone| SavedPhone {
                    id: phone.id.clone(),
                    name: phone.name.clone(),
                    credential: *phone.credential.as_bytes(),
                })
                .collect(),
        };
        let result = serde_json::to_vec(&saved)
            .map_err(io::Error::from)
            .and_then(|content| self.storage.save(&Zeroizing::new(content)));
        self.problem = result.err().map(|error| error.to_string());
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::pretend::MemoryStorage;

    fn phone(id: &str, name: &str, credential: u8) -> Phone {
        Phone {
            id: id.into(),
            name: name.into(),
            credential: Secret::new([credential; KEY_BYTES]),
        }
    }

    #[test]
    fn everything_is_there_after_a_restart() {
        let storage = MemoryStorage::default();
        let mut store = Store::open(storage.clone()).unwrap();
        assert!(store.allows_pairing(), "pairing is on at first");
        store.add(phone("a", "Anna’s iPhone", 1));
        store.add(phone("b", "Ben’s Pixel", 2));
        store.add(phone("a", "Anna’s new name", 3));
        store.remove("b");
        store.set_allows_pairing(false);

        let reopened = Store::open(storage).unwrap();
        assert_eq!(reopened.computer_id(), store.computer_id());
        assert!(!reopened.allows_pairing());
        assert_eq!(reopened.phones().len(), 1);
        let anna = reopened.phone("a").unwrap();
        assert_eq!(anna.name, "Anna’s new name");
        assert_eq!(anna.credential, Secret::new([3; KEY_BYTES]));
        assert!(reopened.phone("b").is_none());
    }

    #[test]
    fn unreadable_content_is_an_error_and_stays() {
        let mut storage = MemoryStorage::default();
        storage.save(b"not ours").unwrap();
        assert!(Store::open(storage.clone()).is_err());
        assert_eq!(storage.load().unwrap().unwrap(), b"not ours");
    }

    #[test]
    fn a_failed_save_is_reported_and_the_phone_still_works() {
        struct Full;
        impl Storage for Full {
            fn load(&mut self) -> io::Result<Option<Vec<u8>>> {
                Ok(None)
            }
            fn save(&mut self, _: &[u8]) -> io::Result<()> {
                Err(io::Error::other("disk full"))
            }
        }
        let mut store = Store::open(Full).unwrap();
        store.add(phone("a", "Anna’s iPhone", 1));
        assert_eq!(store.problem(), Some("disk full"));
        assert!(store.phone("a").is_some());
    }
}
