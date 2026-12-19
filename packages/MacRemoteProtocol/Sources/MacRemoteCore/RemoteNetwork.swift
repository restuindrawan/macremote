import Foundation
import MacRemoteProtocol
import Network

/// Network.framework configuration shared by the phone and the Mac.
public enum RemoteNetwork {
    /// TCP parameters tuned for low-latency remote control.
    ///
    /// Frames are length-prefixed by `FrameConnection`. WebSocket was evaluated, but
    /// Network.framework's WebSocket client requires a URL endpoint and can't
    /// connect to a Bonjour service endpoint directly.
    public static func makeParameters() -> NWParameters {
        let tcp = NWProtocolTCP.Options()
        tcp.noDelay = true
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 10
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        tcp.connectionTimeout = 6

        let parameters = NWParameters(tls: nil, tcp: tcp)
        parameters.serviceClass = .responsiveData
        parameters.allowLocalEndpointReuse = true
        return parameters
    }

    public static var bonjourBrowseDescriptor: NWBrowser.Descriptor {
        .bonjourWithTXTRecord(type: RemoteProtocol.serviceType, domain: nil)
    }

    public static func txtRecord(macID: String) -> NWTXTRecord {
        NWTXTRecord([
            RemoteProtocol.TXTKey.macID: macID,
            RemoteProtocol.TXTKey.version: String(RemoteProtocol.version),
        ])
    }
}
