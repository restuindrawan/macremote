import Foundation
import MacRemoteCore

/// An iPhone allowed to control this Mac.
struct PairedDevice: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var credential: Data
    var pairedAt: Date
    var lastSeen: Date?
}

/// Paired iPhones and their credentials, stored in the Keychain.
@Observable
final class PairedDeviceStore {
    private static let account = "paired-devices"

    private(set) var devices: [PairedDevice] = []
    private(set) var lastError: String?

    /// Called after a device is revoked so active sessions can be closed.
    @ObservationIgnored var onRevoke: ((String) -> Void)?
    @ObservationIgnored private let keychain = KeychainStore(service: "dev.restubuilds.MacRemoteCompanion")

    init() {
        do {
            devices = try keychain.value([PairedDevice].self, for: Self.account) ?? []
        } catch {
            lastError = error.localizedDescription
        }
    }

    func device(id: String) -> PairedDevice? {
        devices.first { $0.id == id }
    }

    func add(id: String, name: String, credential: Data) {
        let device = PairedDevice(id: id, name: name, credential: credential, pairedAt: .now, lastSeen: nil)
        if let index = devices.firstIndex(where: { $0.id == id }) {
            devices[index] = device
        } else {
            devices.append(device)
        }
        persist()
    }

    func markSeen(id: String) {
        guard let index = devices.firstIndex(where: { $0.id == id }) else { return }
        devices[index].lastSeen = .now
        persist()
    }

    func revoke(id: String) {
        devices.removeAll { $0.id == id }
        persist()
        onRevoke?(id)
    }

    #if DEBUG
    /// Replaces the list in memory only, for layout snapshots. Never persisted.
    func showPreviewDevices(_ previewDevices: [PairedDevice]) {
        devices = previewDevices
    }
    #endif

    private func persist() {
        do {
            try keychain.setValue(devices, for: Self.account)
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
    }
}
