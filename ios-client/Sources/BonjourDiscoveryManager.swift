import Foundation
import Network

struct DiscoveredTV: Identifiable, Hashable {
    let id: String
    let name: String
    let endpoint: NWEndpoint
    let hostUuid: String?
    let receiverVersion: String?
    let requiresPin: Bool

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }

    static func == (lhs: DiscoveredTV, rhs: DiscoveredTV) -> Bool {
        lhs.id == rhs.id && lhs.hostUuid == rhs.hostUuid && lhs.requiresPin == rhs.requiresPin
    }
}

/// Discovers Android TV receivers advertising `_nvirpad._udp` via Bonjour / mDNS
/// and extracts stable Host UUID + Protocol v2 metadata from TXT records.
final class BonjourDiscoveryManager: ObservableObject {
    static let serviceType = "_nvirpad._udp"

    @Published private(set) var discoveredTVs: [DiscoveredTV] = []
    @Published private(set) var isBrowsing: Bool = false

    private let queue = DispatchQueue(label: "com.nvirya.gamepad.bonjour", qos: .userInitiated)
    private var browser: NWBrowser?

    func start() { startBrowsing() }

    func startBrowsing() {
        guard browser == nil else { return }

        let descriptor = NWBrowser.Descriptor.bonjourWithTXTRecord(type: Self.serviceType, domain: nil)
        let params = NWParameters()
        params.includePeerToPeer = true

        let nwBrowser = NWBrowser(for: descriptor, using: params)
        browser = nwBrowser

        nwBrowser.stateUpdateHandler = { [weak self] state in
            DispatchQueue.main.async {
                switch state {
                case .ready:
                    self?.isBrowsing = true
                case .failed, .cancelled:
                    self?.isBrowsing = false
                default:
                    break
                }
            }
        }

        nwBrowser.browseResultsChangedHandler = { [weak self] results, _ in
            var found: [DiscoveredTV] = []
            for result in results {
                if case let .service(name, type, domain, _) = result.endpoint {
                    var uuid: String? = nil
                    var ver: String? = nil
                    var pinRequired = false
                    if case let .bonjour(txt) = result.metadata {
                        let dict = txt.dictionary
                        uuid = dict["uuid"]
                        ver = dict["ver"]
                        pinRequired = dict["pin"] == "1"
                    }
                    let id = uuid ?? "\(name).\(type).\(domain)"
                    found.append(DiscoveredTV(
                        id: id,
                        name: name,
                        endpoint: result.endpoint,
                        hostUuid: uuid,
                        receiverVersion: ver,
                        requiresPin: pinRequired
                    ))
                }
            }
            found.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            DispatchQueue.main.async {
                self?.discoveredTVs = found
            }
        }

        nwBrowser.start(queue: queue)
    }

    func stopBrowsing() {
        browser?.cancel()
        browser = nil
        DispatchQueue.main.async {
            self.isBrowsing = false
        }
    }

    deinit {
        browser?.cancel()
    }
}
