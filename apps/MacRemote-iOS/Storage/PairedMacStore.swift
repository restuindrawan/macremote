import Foundation
import MacRemoteCore

/// A Mac this iPhone has paired with. Stored in the Keychain because it holds the credential.
struct PairedMac: Codable, Identifiable, Equatable, Hashable {
    /// The Mac's stable identifier, advertised in its Bonjour TXT record.
    var id: String
    var name: String
    var credential: Data
    var pairedAt: Date
    /// Set when the Mac was added by address instead of Bonjour.
    var manualHost: String?
    var manualPort: UInt16?
    /// Last Bonjour service name, so the app can reconnect before discovery reports the Mac again.
    var serviceName: String?
}

@Observable
final class PairedMacStore {
    private static let account = "paired-macs"
    private static let selectedKey = "selectedMacID"

    private(set) var macs: [PairedMac] = []
    private(set) var loadError: String?

    var selectedMacID: String? {
        didSet { UserDefaults.standard.set(selectedMacID, forKey: Self.selectedKey) }
    }

    @ObservationIgnored private let keychain = KeychainStore(service: "dev.restubuilds.MacRemote")

    init() {
        selectedMacID = UserDefaults.standard.string(forKey: Self.selectedKey)
        do {
            macs = try keychain.value([PairedMac].self, for: Self.account) ?? []
        } catch {
            loadError = error.localizedDescription
        }
        if let selectedMacID, mac(id: selectedMacID) == nil {
            self.selectedMacID = macs.first?.id
        }
    }

    var selectedMac: PairedMac? {
        selectedMacID.flatMap(mac(id:))
    }

    func mac(id: String) -> PairedMac? {
        macs.first { $0.id == id }
    }

    func save(_ mac: PairedMac) {
        if let index = macs.firstIndex(where: { $0.id == mac.id }) {
            macs[index] = mac
        } else {
            macs.append(mac)
        }
        persist()
    }

    func forget(id: String) {
        macs.removeAll { $0.id == id }
        if selectedMacID == id {
            selectedMacID = macs.first?.id
        }
        persist()
    }

    private func persist() {
        do {
            try keychain.setValue(macs, for: Self.account)
        } catch {
            loadError = error.localizedDescription
        }
    }
}

enum DeviceIdentity {
    /// Random identifier for this iPhone, created once and kept in the Keychain.
    static func loadOrCreateID() -> String {
        let keychain = KeychainStore(service: "dev.restubuilds.MacRemote")
        if let data = try? keychain.data(for: "device-id"), let id = String(data: data, encoding: .utf8) {
            return id
        }
        let id = UUID().uuidString
        try? keychain.set(Data(id.utf8), for: "device-id")
        return id
    }
}
