use std::{
    cell::RefCell,
    ffi::c_void,
    io,
    net::Ipv4Addr,
    panic::{self, AssertUnwindSafe},
    sync::{OnceLock, mpsc},
    thread,
    time::Duration,
};

use windows::{
    Win32::{
        Foundation::{HWND, LPARAM, LRESULT, WPARAM},
        System::{
            Com::{COINIT_MULTITHREADED, CoInitializeEx},
            LibraryLoader::GetModuleHandleW,
        },
        UI::{
            Shell::NIN_SELECT,
            WindowsAndMessaging::{
                CreateWindowExW, DefWindowProcW, DestroyWindow, DispatchMessageW, EndMenu,
                GetMessageW, MSG, PostMessageW, PostQuitMessage, RegisterClassW,
                RegisterWindowMessageW, SetTimer, TranslateMessage, WINDOW_EX_STYLE, WINDOW_STYLE,
                WM_APP, WM_CONTEXTMENU, WM_TIMER, WNDCLASSW,
            },
        },
    },
    core::w,
};

use macremote_protocol::DEFAULT_PORT;

use super::{
    address,
    computer::ThisPc,
    dialog::{Dialog, OpenDialog},
    discovery::Announcement,
    tray::{self, Tray},
};
use crate::{
    hub::{APPROVAL_TIME, Approval, ApprovalId, Hub, Overview},
    menu::{self, Action, Shown},
    server::{Request, Requests, Server, State, Ui},
    store::Store,
    texts,
};

/// Something is in [`App::events`].
const EVENT: u32 = WM_APP + 1;
/// Something happened to the icon.
const ICON: u32 = WM_APP + 2;
/// The person chose the icon with the keyboard. Windows' headers have it as `NINF_KEY`.
const NIN_KEYSELECT: u32 = NIN_SELECT | 1;

/// How often the app looks whether the PC is in another network.
const NETWORK_CHECK_TIME: Duration = Duration::from_secs(5);
const FAREWELL_TIME: Duration = Duration::from_millis(500);

/// Shows the icon and lets phones connect until the person quits.
pub fn run(store: Store, name: &str, host: &str, is_first_start: bool) -> io::Result<()> {
    let window = create_window()?;
    let (server, requests) = Server::new(DEFAULT_PORT)?;
    let (sender, events) = mpsc::channel();
    let events_to_app = Events {
        sender,
        window: window.0 as isize,
    };

    // Until the server tells what is really stored.
    let overview = Overview {
        phones: vec![],
        allows_pairing: true,
        problem: None,
    };
    let app = App {
        requests,
        events,
        computer_name: name.to_owned(),
        host: host.to_owned(),
        computer_id: None,
        tray: Tray::new(window, ICON, menu::tooltip(&overview)),
        state: None,
        overview,
        address: address::current(),
        announcement: None,
        pairing: None,
        removing: None,
        help: None,
        must_welcome: is_first_start,
        is_serving: true,
    };
    APP.set(Some(app));

    let name = name.to_owned();
    let server = thread::Builder::new()
        .name("server".into())
        .spawn(move || serve(server, store, &name, events_to_app));
    let result = server.map(|server| {
        // SAFETY: The window belongs to this thread.
        unsafe { SetTimer(Some(window), 1, NETWORK_CHECK_TIME.as_millis() as u32, None) };
        handle_messages();
        // Has told that it's over, so this doesn't take long.
        let _ = server.join();
    });

    // Removes the icon, closes all dialogs and withdraws the announcement.
    drop(APP.take());
    // SAFETY: The window belongs to this thread.
    let _ = unsafe { DestroyWindow(window) };
    result
}

/// Runs on the server's thread.
fn serve(server: Server, store: Store, name: &str, events: Events) {
    // A failure here must not leave the icon behind as if phones could still connect.
    let result = panic::catch_unwind(AssertUnwindSafe(|| {
        // Only the volume needs it. SAFETY: This thread uses COM in no other way.
        let _ = unsafe { CoInitializeEx(None, COINIT_MULTITHREADED) };
        let hub = Hub::new(name, APPROVAL_TIME, store, ThisPc::new());
        events.send(Event::ComputerId(hub.computer_id().to_owned()));
        server.run(hub, events.clone())
    }));
    events.send(Event::Stopped(match result {
        Ok(Ok(())) => None,
        Ok(Err(error)) => Some(error.to_string()),
        Err(_) => Some("MacRemote stopped unexpectedly".into()),
    }));
}

enum Event {
    ComputerId(String),
    State(State),
    Overview(Overview),
    Ask(Approval),
    Dismiss(ApprovalId),
    /// The server has quit, or failed for this reason.
    Stopped(Option<String>),
}

/// Passes on what the server's thread wants to show.
#[derive(Clone)]
struct Events {
    sender: mpsc::Sender<Event>,
    /// The handle as a number, because handles stay on their thread.
    window: isize,
}

impl Events {
    fn send(&self, event: Event) {
        if self.sender.send(event).is_ok() {
            let window = HWND(self.window as *mut c_void);
            // SAFETY: Only wakes the window up. If it's gone, nothing happens.
            let _ = unsafe { PostMessageW(Some(window), EVENT, WPARAM(0), LPARAM(0)) };
        }
    }
}

impl Ui for Events {
    fn show_state(&mut self, state: State) {
        self.send(Event::State(state));
    }

    fn show_overview(&mut self, overview: Overview) {
        self.send(Event::Overview(overview));
    }

    fn ask(&mut self, approval: Approval) {
        self.send(Event::Ask(approval));
    }

    fn dismiss(&mut self, approval: ApprovalId) {
        self.send(Event::Dismiss(approval));
    }
}

thread_local! {
    /// Windows calls [`receive`] with nothing but numbers, so the app has to be here.
    static APP: RefCell<Option<App>> = const { RefCell::new(None) };
}

struct App {
    requests: Requests,
    events: mpsc::Receiver<Event>,
    computer_name: String,
    /// The PC's name on the network.
    host: String,
    computer_id: Option<String>,
    tray: Tray,
    state: Option<State>,
    overview: Overview,
    address: Option<Ipv4Addr>,
    announcement: Option<Announcement>,
    pairing: Option<(ApprovalId, OpenDialog)>,
    removing: Option<OpenDialog>,
    help: Option<OpenDialog>,
    /// Until the person has learned where the icon is.
    must_welcome: bool,
    is_serving: bool,
}

impl App {
    fn handle_events(&mut self) {
        while let Ok(event) = self.events.try_recv() {
            self.handle(event);
        }
    }

    fn handle(&mut self, event: Event) {
        match event {
            Event::ComputerId(id) => self.computer_id = Some(id),
            Event::State(state) => {
                self.state = Some(state);
                self.withdraw();
                self.announce();
                if self.port().is_some() && self.must_welcome {
                    self.must_welcome = false;
                    let details = texts::ready_details(&self.computer_name);
                    self.tray.notify(texts::READY_TITLE, &details);
                }
            }
            Event::Overview(overview) => {
                self.tray.set_tooltip(menu::tooltip(&overview));
                self.overview = overview;
            }
            Event::Ask(approval) => self.ask(approval),
            Event::Dismiss(id) => {
                self.pairing.take_if(|(open, _)| *open == id);
            }
            // SAFETY: Ends the loop in `handle_messages`.
            Event::Stopped(None) => unsafe { PostQuitMessage(0) },
            Event::Stopped(Some(reason)) => {
                self.is_serving = false;
                self.pairing = None;
                for phone in &mut self.overview.phones {
                    phone.is_connected = false;
                }
                self.tray.set_tooltip(menu::tooltip(&self.overview));
                self.state = Some(State::Unavailable(reason));
                self.withdraw();
            }
        }
    }

    fn ask(&mut self, approval: Approval) {
        // An open menu would keep the question in the background.
        // SAFETY: Closes this thread's menu, if there is one.
        let _ = unsafe { EndMenu() };
        let id = approval.id;
        let requests = self.requests.clone();
        let dialog = Dialog {
            heading: texts::pair_question(&approval.phone_name),
            text: texts::pair_details(&approval.code),
            action: Some(texts::PAIR),
            close: texts::DO_NOT_PAIR,
        };
        let open = dialog.open(move |approved| {
            requests.send(Request::Decide {
                approval: id,
                approved,
            });
        });
        self.pairing = Some((id, open));
    }

    fn menu(&self) -> Vec<menu::Item> {
        let address = self.address.zip(self.port());
        menu::items(&Shown {
            state: self.state.as_ref(),
            overview: &self.overview,
            computer_name: &self.computer_name,
            address: address.map(|(address, port)| format!("{address}:{port}")),
        })
    }

    fn act(&mut self, action: Action) {
        match action {
            // SAFETY: Ends the loop in `handle_messages`.
            Action::Request(Request::Quit) if !self.is_serving => unsafe { PostQuitMessage(0) },
            Action::Request(request) => self.requests.send(request),
            Action::Remove { phone_id, name } => {
                let requests = self.requests.clone();
                let dialog = Dialog {
                    heading: texts::remove_question(&name),
                    text: texts::REMOVE_DETAILS.into(),
                    action: Some(texts::REMOVE),
                    close: texts::CANCEL,
                };
                self.removing = Some(dialog.open(move |confirmed| {
                    if confirmed {
                        requests.send(Request::Remove(phone_id));
                    }
                }));
            }
            Action::Help => {
                let address = self.address.map(|address| address.to_string());
                let dialog = Dialog {
                    text: texts::finding_help(address.as_deref().zip(self.port())),
                    close: texts::OK,
                    ..Dialog::default()
                };
                self.help = Some(dialog.open(|_| {}));
            }
        }
    }

    /// Follows the PC into another network.
    fn check_network(&mut self) {
        let address = address::current();
        if address != self.address {
            self.address = address;
            self.withdraw();
        }
        if self
            .announcement
            .as_ref()
            .is_some_and(Announcement::has_failed)
        {
            self.announcement = None;
        }
        self.announce();
    }

    /// Lets phones find this PC, if they can connect and don't know yet.
    fn announce(&mut self) {
        if let (None, Some(port), Some(id)) = (&self.announcement, self.port(), &self.computer_id) {
            self.announcement = Announcement::start(&self.computer_name, &self.host, id, port);
        }
    }

    fn withdraw(&mut self) {
        if let Some(announcement) = self.announcement.take() {
            announcement.withdraw(FAREWELL_TIME);
        }
    }

    fn port(&self) -> Option<u16> {
        match self.state {
            Some(State::Ready { port }) => Some(port),
            _ => None,
        }
    }
}

impl Drop for App {
    fn drop(&mut self) {
        self.withdraw();
    }
}

/// Nobody sees this window. It receives what happens to the icon, and what the server tells.
fn create_window() -> io::Result<HWND> {
    // SAFETY: `receive` handles every message, and the class has a constant name.
    unsafe {
        let module = GetModuleHandleW(None)?.into();
        let class = WNDCLASSW {
            lpfnWndProc: Some(receive),
            hInstance: module,
            lpszClassName: w!("MacRemoteCompanion"),
            ..Default::default()
        };
        if RegisterClassW(&class) == 0 {
            return Err(io::Error::last_os_error());
        }
        // A window that only takes messages wouldn't learn about a new taskbar.
        let window = CreateWindowExW(
            WINDOW_EX_STYLE(0),
            class.lpszClassName,
            w!("MacRemote Companion"),
            WINDOW_STYLE(0),
            0,
            0,
            0,
            0,
            None,
            None,
            Some(module),
            None,
        )?;
        Ok(window)
    }
}

fn handle_messages() {
    let mut message = MSG::default();
    // SAFETY: `message` receives the next one. The result is 0 for the end and -1 for errors.
    unsafe {
        while GetMessageW(&mut message, None, 0, 0).0 > 0 {
            let _ = TranslateMessage(&message);
            DispatchMessageW(&message);
        }
    }
}

unsafe extern "system" fn receive(
    window: HWND,
    message: u32,
    wparam: WPARAM,
    lparam: LPARAM,
) -> LRESULT {
    match message {
        EVENT => with_app(App::handle_events),
        WM_TIMER => with_app(App::check_network),
        ICON => {
            // The lower half is what happened. `wparam` has the place.
            let event = lparam.0 as u32 & 0xFFFF;
            if [NIN_SELECT, NIN_KEYSELECT, WM_CONTEXTMENU].contains(&event) {
                let x = wparam.0 as u16 as i16;
                let y = (wparam.0 >> 16) as u16 as i16;
                open_menu(window, x.into(), y.into());
            }
        }
        // Explorer has started again, and its new taskbar has no icons.
        _ if message == taskbar_created() => with_app(|app| app.tray.add()),
        // SAFETY: Passes on what Windows has sent.
        _ => return unsafe { DefWindowProcW(window, message, wparam, lparam) },
    }
    LRESULT(0)
}

/// Messages arrive here while the menu is open, so nothing may hold the app then.
fn open_menu(window: HWND, x: i32, y: i32) {
    let mut items = vec![];
    with_app(|app| items = app.menu());
    if let Some(action) = tray::choose(window, &items, x, y) {
        with_app(|app| app.act(action));
    }
}

/// Does nothing before the app has started and after it has ended.
fn with_app(act: impl FnOnce(&mut App)) {
    APP.with(|app| {
        if let Ok(mut app) = app.try_borrow_mut()
            && let Some(app) = app.as_mut()
        {
            act(app);
        }
    });
}

fn taskbar_created() -> u32 {
    static MESSAGE: OnceLock<u32> = OnceLock::new();
    // SAFETY: Takes a constant name, which Windows documents for this.
    *MESSAGE.get_or_init(|| unsafe { RegisterWindowMessageW(w!("TaskbarCreated")) })
}
