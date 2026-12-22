import Foundation
import Network
import Observation

/// Aynı Wi-Fi'de kendini duyuran Mac'ler (Mac'te kodsuz eşleştirme açıkken). Yalnızca eşleştirme ekranı açıkken
/// aranır; iOS ilk aramada yerel ağ izni sorar.
@MainActor
@Observable
final class LocalMacBrowser {
    private(set) var macs: [RemotePeer] = []
    @ObservationIgnored private var browser: NWBrowser?

    func start() {
        guard browser == nil else { return }
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_kokpit._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            MainActor.assumeIsolated { self?.update(results) }
        }
        browser.start(queue: .main)
        self.browser = browser
    }

    func stop() {
        browser?.cancel()
        browser = nil
        macs = []
    }

    private func update(_ results: Set<NWBrowser.Result>) {
        var seen = Set<String>()
        let found = results.compactMap { result -> RemotePeer? in
            guard case .service(let name, _, _, _) = result.endpoint, case .bonjour(let record) = result.metadata,
                  let host = record["h"], RemotePairing.isTailnetIPv4(host), seen.insert(host).inserted else { return nil }
            return RemotePeer(name: String(name.prefix(PairingRequest.deviceNameLimit)), dnsName: "", host: host)
        }
        .sorted { ($0.name, $0.host) < ($1.name, $1.host) }
        if found != macs { macs = found }
    }
}
