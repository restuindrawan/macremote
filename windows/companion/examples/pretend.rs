//! The companion on a computer that only tells what it would do. Phones connect to it like
//! to a real PC, so this works on any system:
//!
//! ```text
//! cargo run -p companion --example pretend -- --port 47863 --name "Pretend PC"
//! ```
//!
//! Every line it prints is one thing that happened:
//!
//! ```text
//! id 7f0c…                           how phones recognize it, new on every start
//! ready 47863                        the port, another one when this one is taken
//! phones: Anna’s iPhone (connected)  after every change, or "phones: none"
//! pair 482 913 Anna’s iPhone         asks whether this phone may pair
//! pair over                          the question is gone, answered or not
//! input +Alt +Left -Left -Alt        what a phone's command would have done
//! ```
//!
//! It reads answers from the standard input: `y` or `n` when a phone wants to pair,
//! `pairing on`, `pairing off`, `remove 1` for the first phone in the list, and `quit`. Without
//! input, it quits as well. `--approval-seconds` shortens the two minutes for an answer.
//!
//! Phones don't find it by themselves. On a Mac, this announces it:
//!
//! ```text
//! dns-sd -R "Pretend PC" _macremote._tcp . 47863 id=7f0c… v=1
//! ```

use std::{
    env,
    error::Error,
    io,
    sync::{Arc, Mutex, MutexGuard, PoisonError},
    thread,
    time::Duration,
};

use companion::{
    hub::{APPROVAL_TIME, Approval, ApprovalId, Hub, Overview},
    pretend::{MemoryStorage, PretendComputer},
    server::{Request, Requests, Server, State, Ui},
    store::Store,
};
use macremote_protocol::DEFAULT_PORT;

fn main() -> Result<(), Box<dyn Error>> {
    let mut port = DEFAULT_PORT;
    let mut name = "Pretend PC".to_owned();
    let mut approval_time = APPROVAL_TIME;
    let mut arguments = env::args().skip(1);
    while let Some(argument) = arguments.next() {
        let value = arguments.next().ok_or("every option needs a value")?;
        match argument.as_str() {
            "--port" => port = value.parse()?,
            "--name" => name = value,
            "--approval-seconds" => approval_time = Duration::from_secs(value.parse()?),
            _ => return Err(format!("unknown option {argument}").into()),
        }
    }

    let store = Store::open(MemoryStorage::default())?;
    let computer = PretendComputer::new(|did| println!("{did}"));
    let hub = Hub::new(&name, approval_time, store, computer);
    println!("id {}", hub.computer_id());

    let (server, requests) = Server::new(port)?;
    let console = Console::default();
    let shown = console.shown.clone();
    thread::spawn(move || read_answers(&requests, &shown));
    server.run(hub, console)?;
    Ok(())
}

#[derive(Default)]
struct Console {
    shown: Arc<Mutex<Shown>>,
}

/// What the answers are about.
#[derive(Default)]
struct Shown {
    question: Option<ApprovalId>,
    phone_ids: Vec<String>,
}

impl Ui for Console {
    fn show_state(&mut self, state: State) {
        match state {
            State::Ready { port } => println!("ready {port}"),
            State::Unavailable(reason) => println!("unavailable {reason}"),
        }
    }

    fn show_overview(&mut self, overview: Overview) {
        let phones: Vec<String> = overview
            .phones
            .iter()
            .map(|phone| {
                let state = if phone.is_connected {
                    " (connected)"
                } else {
                    ""
                };
                format!("{}{state}", phone.name)
            })
            .collect();
        lock(&self.shown).phone_ids = overview.phones.into_iter().map(|phone| phone.id).collect();
        match phones.as_slice() {
            [] => println!("phones: none"),
            _ => println!("phones: {}", phones.join(", ")),
        }
    }

    fn ask(&mut self, approval: Approval) {
        lock(&self.shown).question = Some(approval.id);
        println!("pair {} {}", approval.code, approval.phone_name);
    }

    fn dismiss(&mut self, _: ApprovalId) {
        lock(&self.shown).question = None;
        println!("pair over");
    }
}

fn read_answers(requests: &Requests, shown: &Mutex<Shown>) {
    for line in io::stdin().lines().map_while(Result::ok) {
        let words: Vec<&str> = line.split_whitespace().collect();
        let shown = lock(shown);
        let request = match words[..] {
            ["y" | "n"] => shown.question.map(|approval| Request::Decide {
                approval,
                approved: words == ["y"],
            }),
            ["pairing", state @ ("on" | "off")] => Some(Request::AllowPairing(state == "on")),
            ["remove", number] => number
                .parse::<usize>()
                .ok()
                .and_then(|number| shown.phone_ids.get(number.checked_sub(1)?))
                .map(|id| Request::Remove(id.clone())),
            ["quit"] => break,
            _ => None,
        };
        match request {
            Some(request) => requests.send(request),
            None => eprintln!("nothing to do for “{line}”"),
        }
    }
    requests.send(Request::Quit);
}

fn lock(shown: &Mutex<Shown>) -> MutexGuard<'_, Shown> {
    shown.lock().unwrap_or_else(PoisonError::into_inner)
}
