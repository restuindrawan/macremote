//! What the menu behind the icon next to the clock shows.

use crate::{
    hub::Overview,
    server::{Request, State},
    texts,
};

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Item {
    /// Grey, only to read.
    Text(String),
    Choice {
        label: String,
        is_checked: bool,
        action: Action,
    },
    Menu {
        label: String,
        items: Vec<Item>,
    },
    Separator,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub enum Action {
    Request(Request),
    /// Asks first.
    Remove {
        phone_id: String,
        name: String,
    },
    /// Explains what to do when a phone doesn't find this PC.
    Help,
}

/// What there is to show.
pub struct Shown<'a> {
    /// Nothing until the server has started.
    pub state: Option<&'a State>,
    pub overview: &'a Overview,
    pub computer_name: &'a str,
    /// With the port.
    pub address: Option<String>,
}

pub fn items(shown: &Shown) -> Vec<Item> {
    let overview = shown.overview;
    let mut items = vec![
        Item::Text(format!("{} {}", texts::APP_NAME, env!("CARGO_PKG_VERSION"))),
        Item::Text(status(shown.state, connected(overview))),
    ];
    if overview.problem.is_some() {
        items.push(Item::Text(texts::NOT_SAVED.into()));
    }

    let hint = if !overview.allows_pairing {
        texts::HOW_TO_ALLOW
    } else if overview.phones.is_empty() {
        texts::HOW_TO_PAIR
    } else {
        texts::HOW_TO_PAIR_ANOTHER
    };
    let address = match &shown.address {
        Some(address) => texts::address_line(address),
        None => texts::NO_ADDRESS.into(),
    };
    items.extend([
        Item::Separator,
        Item::Menu {
            label: texts::PHONES.into(),
            items: phones(overview),
        },
        Item::Text(hint.into()),
        Item::Choice {
            label: texts::ALLOW_PAIRING.into(),
            is_checked: overview.allows_pairing,
            action: Action::Request(Request::AllowPairing(!overview.allows_pairing)),
        },
        Item::Separator,
        Item::Menu {
            label: texts::THIS_PC.into(),
            items: vec![
                Item::Text(texts::name_line(shown.computer_name)),
                Item::Text(address),
                choice(texts::CANNOT_FIND, Action::Help),
            ],
        },
        Item::Separator,
        choice(texts::QUIT_APP, Action::Request(Request::Quit)),
    ]);
    items
}

/// What the icon says when the mouse rests on it.
pub fn tooltip(overview: &Overview) -> &'static str {
    match connected(overview) {
        0 => texts::TOOLTIP,
        _ => texts::TOOLTIP_CONNECTED,
    }
}

fn connected(overview: &Overview) -> usize {
    let phones = overview.phones.iter();
    phones.filter(|phone| phone.is_connected).count()
}

fn status(state: Option<&State>, connected: usize) -> String {
    match (state, connected) {
        (None, _) => texts::STARTING.into(),
        (Some(State::Unavailable(reason)), _) => texts::unavailable(reason),
        (Some(State::Ready { .. }), 0) => texts::READY.into(),
        (Some(State::Ready { .. }), 1) => texts::ONE_PHONE_CONNECTED.into(),
        (Some(State::Ready { .. }), count) => texts::phones_connected(count),
    }
}

fn phones(overview: &Overview) -> Vec<Item> {
    if overview.phones.is_empty() {
        return vec![Item::Text(texts::NO_PHONES.into())];
    }
    let phones = overview.phones.iter();
    phones
        .map(|phone| {
            let state = if phone.is_connected {
                texts::CONNECTED
            } else {
                texts::NOT_CONNECTED
            };
            let remove = Action::Remove {
                phone_id: phone.id.clone(),
                name: phone.name.clone(),
            };
            Item::Menu {
                label: phone.name.clone(),
                items: vec![
                    Item::Text(state.into()),
                    choice(texts::REMOVE_ELLIPSIS, remove),
                ],
            }
        })
        .collect()
}

fn choice(label: &str, action: Action) -> Item {
    Item::Choice {
        label: label.into(),
        is_checked: false,
        action,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::hub::PhoneOverview;

    fn overview(phones: &[(&str, bool)]) -> Overview {
        Overview {
            phones: phones
                .iter()
                .map(|&(name, is_connected)| PhoneOverview {
                    id: format!("id of {name}"),
                    name: name.into(),
                    is_connected,
                })
                .collect(),
            allows_pairing: true,
            problem: None,
        }
    }

    /// One line per item, indented in submenus.
    fn lines(state: Option<State>, overview: &Overview, address: Option<&str>) -> Vec<String> {
        fn add(items: &[Item], indent: &str, lines: &mut Vec<String>) {
            for item in items {
                match item {
                    Item::Text(text) => lines.push(format!("{indent}({text})")),
                    Item::Separator => lines.push(format!("{indent}-")),
                    Item::Choice {
                        label, is_checked, ..
                    } => {
                        let mark = if *is_checked { "✓ " } else { "" };
                        lines.push(format!("{indent}{mark}{label}"));
                    }
                    Item::Menu { label, items } => {
                        lines.push(format!("{indent}{label} >"));
                        add(items, &format!("{indent}  "), lines);
                    }
                }
            }
        }
        let mut lines = vec![];
        let items = items(&Shown {
            state: state.as_ref(),
            overview,
            computer_name: "DESKTOP-1",
            address: address.map(Into::into),
        });
        add(&items, "", &mut lines);
        lines
    }

    #[test]
    fn before_any_phone_has_paired() {
        let ready = Some(State::Ready { port: 47863 });
        assert_eq!(
            lines(ready, &overview(&[]), Some("192.168.1.20:47863")),
            [
                concat!("(MacRemote Companion ", env!("CARGO_PKG_VERSION"), ")"),
                "(Ready)",
                "-",
                "Phones >",
                "  (No Paired Phones)",
                "(To pair, open MacRemote on your phone and choose this PC.)",
                "✓ Allow New Pairings",
                "-",
                "This PC >",
                "  (Name: DESKTOP-1)",
                "  (Address: 192.168.1.20:47863)",
                "  Phone Can’t Find This PC…",
                "-",
                "Quit MacRemote",
            ]
        );
    }

    #[test]
    fn with_phones_and_everything_going_wrong() {
        let mut overview = overview(&[("Anna’s iPhone", true), ("Pixel", false)]);
        overview.allows_pairing = false;
        overview.problem = Some("disk full".into());
        let state = Some(State::Unavailable("No network.".into()));
        let lines = lines(state, &overview, None);
        assert_eq!(
            lines[1..12],
            [
                "(Unavailable: No network.)",
                "(Couldn’t save your phones. They may need to pair again after a restart.)",
                "-",
                "Phones >",
                "  Anna’s iPhone >",
                "    (Connected)",
                "    Remove…",
                "  Pixel >",
                "    (Not Connected)",
                "    Remove…",
                "(Turn on Allow New Pairings to pair a phone.)",
            ]
        );
        assert_eq!(lines[12], "Allow New Pairings");
        assert!(lines.contains(&"  (Address: Not available)".to_owned()));
    }

    #[test]
    fn the_status_counts_connected_phones() {
        let ready = State::Ready { port: 1 };
        assert_eq!(status(None, 0), "Starting…");
        assert_eq!(status(Some(&ready), 1), "1 phone connected");
        assert_eq!(status(Some(&ready), 2), "2 phones connected");
        assert_eq!(tooltip(&overview(&[("A", false)])), "MacRemote");
        assert_eq!(
            tooltip(&overview(&[("A", true)])),
            "MacRemote, phone connected"
        );
    }
}
