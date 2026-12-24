import Foundation
import Network
import TabExtendKit

/// Lists computers running TabExtend, from their Bonjour announcement
/// (`_tabextend._tcp`, see crates/host/src/mdns.rs).
@MainActor
final class Discovery {
    private let onChange: ([FoundComputer]) -> Void
    private let onDenied: () -> Void
    private var browser: NWBrowser?
    private var found: [String: FoundComputer] = [:]
    private var resolving: [String: NWConnection] = [:]

    init(onChange: @escaping ([FoundComputer]) -> Void, onDenied: @escaping () -> Void) {
        self.onChange = onChange
        self.onDenied = onDenied
    }

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_tabextend._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.update(results) }
        }
        browser.stateUpdateHandler = { [weak self] state in
            // -65570: the user has not allowed local network access.
            guard case .waiting(.dns(-65570)) = state else { return }
            MainActor.assumeIsolated { self?.onDenied() }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
        resolving.values.forEach { $0.cancel() }
        resolving = [:]
        found = [:]
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var present: Set<String> = []
        for result in results {
            guard case let .service(name, _, _, _) = result.endpoint, case let .bonjour(record) = result.metadata
            else { continue }
            present.insert(name)
            resolve(result.endpoint, name: name, txt: record.dictionary)
        }
        for name in found.keys where !present.contains(name) { found[name] = nil }
        publish()
    }

    /// Find the address and port. A UDP "connection" resolves the service and
    /// sends nothing, so the computer sees no stray TCP connection.
    private func resolve(_ endpoint: NWEndpoint, name: String, txt: [String: String]) {
        resolving[name]?.cancel()
        let parameters = NWParameters.udp
        if let ip = parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ip.version = .v4  // the computer listens on IPv4
        }
        let connection = NWConnection(to: endpoint, using: parameters)
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            guard state == .ready, case let .hostPort(host, port) = connection?.currentPath?.remoteEndpoint else {
                return
            }
            MainActor.assumeIsolated {
                connection?.cancel()
                let address = "\(host)".split(separator: "%")[0]
                self?.found[name] = FoundComputer(
                    serviceName: name, txt: txt, address: String(address), port: port.rawValue)
                self?.publish()
            }
        }
        resolving[name] = connection
        connection.start(queue: .main)
    }

    private func publish() {
        onChange(found.values.sorted { $0.name < $1.name })
    }
}
