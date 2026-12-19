#if DEBUG
import AppKit
import SwiftUI

/// Debug aid: launch with `-RenderMenuSnapshot /path/menu.png` to write the menu
/// window's layout to a PNG and quit. Materials and glass don't render offscreen,
/// so a flat dark background stands in for the system window.
enum MenuSnapshot {
    static func renderIfRequested(companion: Companion) {
        guard let path = UserDefaults.standard.string(forKey: "RenderMenuSnapshot") else { return }
        if UserDefaults.standard.bool(forKey: "SnapshotSampleDevices") {
            companion.devices.showPreviewDevices([
                PairedDevice(id: "preview-1", name: "Restu’s iPhone", credential: Data(), pairedAt: .now.addingTimeInterval(-86_400 * 3), lastSeen: .now.addingTimeInterval(-600)),
                PairedDevice(id: "preview-2", name: "Living Room iPad", credential: Data(), pairedAt: .now.addingTimeInterval(-86_400 * 9), lastSeen: nil),
            ])
        }
        let root = MenuBarContentView()
            .environment(companion)
            .background(Color(white: 0.16))
        let hosting = NSHostingView(rootView: root)
        hosting.appearance = NSAppearance(named: .darkAqua)

        let window = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 320, height: 600), styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = hosting
        window.orderFrontRegardless()

        Task { @MainActor in
            // Let the companion start and SwiftUI lay out before capturing.
            try? await Task.sleep(for: .seconds(2.5))
            let size = hosting.fittingSize
            window.setContentSize(size)
            hosting.layoutSubtreeIfNeeded()
            try? await Task.sleep(for: .milliseconds(300))
            if let rep = hosting.bitmapImageRepForCachingDisplay(in: hosting.bounds) {
                hosting.cacheDisplay(in: hosting.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
            }
            NSApp.terminate(nil)
        }
    }
}
#endif
