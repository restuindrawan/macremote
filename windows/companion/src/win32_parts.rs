//! The parts of `win32` that need no Windows, so their tests run on any system.

use std::net::Ipv4Addr;

use crate::computer::Input;

/// The longest name for a service on the network, in bytes.
const SERVICE_NAME_BYTES: usize = 63;

/// Where a pixel is for `SendInput`, which divides the whole desktop into 65536 parts each
/// way. Aims at the middle of the pixel, so rounding never ends up at the one next to it.
pub fn absolute(pixel: i32, desktop_start: i32, desktop_size: i32) -> i32 {
    let size = i64::from(desktop_size.max(1));
    let offset = (i64::from(pixel) - i64::from(desktop_start)).clamp(0, size - 1);
    ((2 * offset + 1) * 65536 / (2 * size)) as i32
}

/// Lets go of everything that is still down after this input, the last one first.
pub fn releases(input: &[Input]) -> Vec<Input> {
    let mut down: Vec<Input> = vec![];
    for item in input {
        match released(item) {
            Some(release) => down.push(release),
            None => down.retain(|release| release != item),
        }
    }
    down.reverse();
    down
}

/// The counterpart of pressing something.
fn released(input: &Input) -> Option<Input> {
    match *input {
        Input::Key { key, down: true } => Some(Input::Key { key, down: false }),
        Input::Character { unit, down: true } => Some(Input::Character { unit, down: false }),
        Input::Button { button, down: true } => Some(Input::Button {
            button,
            down: false,
        }),
        _ => None,
    }
}

/// Whether a window belongs to an app, and not to Windows' own desktop, taskbar or Start.
/// `program` is the file name without `.exe`, `class` the kind of window.
pub fn is_app(program: &str, class: &str) -> bool {
    match program.to_ascii_lowercase().as_str() {
        // Shows the desktop and the taskbar as well as folders.
        "explorer" => matches!(
            class,
            "CabinetWClass" | "ExploreWClass" | "OperationStatusWindow"
        ),
        "startmenuexperiencehost"
        | "searchhost"
        | "searchapp"
        | "searchui"
        | "shellexperiencehost"
        | "shellhost"
        | "lockapp"
        | "logonui" => false,
        _ => true,
    }
}

/// A network connection of this PC.
pub struct Connection {
    /// Cable or Wi-Fi. A VPN is neither.
    pub is_local_network: bool,
    /// Virtual networks inside the PC have none.
    pub has_router: bool,
    /// Windows prefers the lowest.
    pub metric: u32,
    pub address: Ipv4Addr,
}

/// The address phones in the same home can use.
pub fn best_address(connections: &[Connection]) -> Option<Ipv4Addr> {
    let usable = connections.iter().filter(|connection| {
        connection.is_local_network && connection.has_router && !connection.address.is_link_local()
    });
    let best = usable.min_by_key(|connection| connection.metric)?;
    Some(best.address)
}

/// The PC's name as the first part of its service's name on the network.
pub fn service_label(name: &str) -> String {
    // A dot would start the next part.
    let mut label = name.replace(['.', '\\'], "-");
    label.truncate(label.floor_char_boundary(SERVICE_NAME_BYTES));
    label
}

#[cfg(test)]
mod tests {
    use macremote_protocol::MouseButton;

    use super::*;
    use crate::keys::{self, VirtualKey};

    /// How Windows turns it back into a pixel.
    fn pixel(absolute: i32, start: i32, size: i32) -> i32 {
        (i64::from(absolute) * i64::from(size) / 65536) as i32 + start
    }

    #[test]
    fn every_pixel_stays_the_same() {
        for (start, size) in [(0, 1920), (-1280, 5120), (0, 1), (-2160, 2161), (0, 15360)] {
            for expected in start..start + size {
                let there = absolute(expected, start, size);
                assert!((0..=65535).contains(&there));
                assert_eq!(pixel(there, start, size), expected);
            }
        }
        assert_eq!(pixel(absolute(-5, 0, 100), 0, 100), 0);
        assert_eq!(pixel(absolute(500, 0, 100), 0, 100), 99);
    }

    #[test]
    fn whatever_went_down_comes_up() {
        let press = keys::press(&[VirtualKey::Ctrl, VirtualKey::Shift, VirtualKey::T]);
        assert_eq!(releases(&press), []);
        for sent in 0..=press.len() {
            let mut all = press[..sent].to_vec();
            all.extend(releases(&press[..sent]));
            assert_eq!(releases(&all), [], "after {sent}");
        }
        // T first, then Shift, then Ctrl.
        assert_eq!(releases(&press[..3]), press[3..]);

        let down = Input::Button {
            button: MouseButton::Left,
            down: true,
        };
        assert_eq!(releases(&[down]).len(), 1);
        assert_eq!(releases(&keys::typing("a")[..1]).len(), 1);
    }

    #[test]
    fn the_desktop_and_the_taskbar_are_no_apps() {
        assert!(is_app("msedge", "Chrome_WidgetWin_1"));
        assert!(is_app("explorer", "CabinetWClass"));
        assert!(!is_app("explorer", "Progman"));
        assert!(!is_app("explorer", "WorkerW"));
        assert!(!is_app("Explorer", "Shell_TrayWnd"));
        assert!(!is_app("SearchHost", "Windows.UI.Core.CoreWindow"));
    }

    #[test]
    fn the_address_is_the_one_of_the_home_network() {
        let connection = |kind: &str, metric, address: [u8; 4]| Connection {
            is_local_network: kind != "vpn",
            has_router: kind != "virtual",
            metric,
            address: address.into(),
        };
        let connections = [
            connection("vpn", 1, [10, 8, 0, 2]),
            connection("virtual", 2, [172, 20, 0, 1]),
            connection("wifi", 50, [192, 168, 1, 21]),
            connection("cable", 25, [192, 168, 1, 20]),
            connection("cable", 5, [169, 254, 3, 4]),
        ];
        assert_eq!(best_address(&connections), Some([192, 168, 1, 20].into()));
        assert_eq!(best_address(&connections[..2]), None);
    }

    #[test]
    fn service_labels_are_short_enough() {
        assert_eq!(service_label("DESKTOP-1.home"), "DESKTOP-1-home");
        let long = service_label(&"ü".repeat(60));
        assert_eq!(long.len(), 62);
    }
}
