import Foundation

/// Bu Mac'teki Syncthing'in, verilen klasörleri içeren paylaşımlarının eşitleme durumu. Syncthing'in yerel arayüzü
/// (yalnızca bu Mac'ten erişilen adres) kendi ayar dosyasındaki anahtarla sorulur; anahtar saklanmaz ve gösterilmez.
enum SyncthingStatus {
    struct Report: Equatable, Sendable {
        /// Klasörleri içeren Syncthing paylaşımlarının adları.
        var folders: [String]
        /// Bu Mac'in henüz almadığı öğeler.
        var incoming: Int
        /// Bağlı karşı cihazların henüz almadığı öğeler.
        var outgoing: Int
        /// Paylaşımların şu an bağlı olmayan (ya da durumu bilinmeyen) karşı cihazlarının adları. Onlarda neyin eksik olduğu
        /// bilinemez.
        var disconnected: [String]
        /// Paylaşımlarda çakışma ya da çekme hatası var mı.
        var errors: Int

        /// Bütün cihazlar bağlı ve hiçbirinde eksik yok.
        var isUpToDate: Bool { incoming == 0 && outgoing == 0 && errors == 0 && disconnected.isEmpty }
        /// Bütün cihazlar bağlı ve eşitleme sürüyor; beklenirse biter.
        var isSyncing: Bool { (incoming > 0 || outgoing > 0) && errors == 0 && disconnected.isEmpty }

        var summary: String {
            if errors > 0 { return String(localized: "Syncthing: \(errors) dosya eşitlenemedi") }
            var parts: [String] = []
            if incoming > 0 { parts.append(String(localized: "\(incoming) öğe gelecek")) }
            if outgoing > 0 { parts.append(String(localized: "\(outgoing) öğe gidecek")) }
            let state = parts.isEmpty ? String(localized: "güncel") : parts.joined(separator: ", ")
            return disconnected.isEmpty ? "Syncthing: \(state)" : String(localized: "Syncthing: \(state) · bağlı değil: \(disconnected.joined(separator: ", "))")
        }
    }

    struct Folder: Equatable, Sendable {
        var id: String
        var label: String
        var path: String
        var devices: [String]
    }

    struct Config: Equatable, Sendable {
        var address: String
        var tls: Bool
        var apiKey: String
        var folders: [Folder]
        /// Cihazların Syncthing'deki adları.
        var names: [String: String] = [:]
    }

    static var configURL: URL {
        URL.homeDirectory.appending(path: "Library/Application Support/Syncthing/config.xml")
    }

    static func parse(_ data: Data, home: String = URL.homeDirectory.path(percentEncoded: false)) -> Config? {
        guard let document = try? XMLDocument(data: data),
              let gui = try? document.nodes(forXPath: "/configuration/gui").first as? XMLElement,
              let address = gui.elements(forName: "address").first?.stringValue,
              let key = gui.elements(forName: "apikey").first?.stringValue, !key.isEmpty else { return nil }
        let folders = ((try? document.nodes(forXPath: "/configuration/folder")) ?? []).compactMap { node -> Folder? in
            guard let element = node as? XMLElement, let id = element.attribute(forName: "id")?.stringValue,
                  var path = element.attribute(forName: "path")?.stringValue else { return nil }
            if path.hasPrefix("~") { path = home + path.dropFirst() }
            let devices = element.elements(forName: "device").compactMap { $0.attribute(forName: "id")?.stringValue }
            return Folder(id: id, label: element.attribute(forName: "label")?.stringValue ?? id, path: path, devices: devices)
        }
        var names: [String: String] = [:]
        for case let device as XMLElement in (try? document.nodes(forXPath: "/configuration/device")) ?? [] {
            if let id = device.attribute(forName: "id")?.stringValue, let name = device.attribute(forName: "name")?.stringValue, !name.isEmpty { names[id] = name }
        }
        return Config(address: address, tls: gui.attribute(forName: "tls")?.stringValue == "true", apiKey: key, folders: folders, names: names)
    }

    /// Yolu içeren paylaşımlar. Sembolik bağlar çözülerek karşılaştırılır.
    static func folders(containing paths: [String], in config: Config) -> [Folder] {
        func resolved(_ path: String) -> String {
            URL(filePath: path).resolvingSymlinksInPath().standardizedFileURL.path(percentEncoded: false).trimmingSuffix("/")
        }
        let targets = paths.map(resolved)
        return config.folders.filter { folder in
            let root = resolved(folder.path)
            return targets.contains { $0 == root || $0.hasPrefix(root + "/") }
        }
    }

    /// Syncthing çalışmıyorsa ya da yollar hiçbir paylaşımda değilse `nil`.
    static func check(paths: [String]) async -> Report? {
        guard let data = try? Data(contentsOf: configURL), let config = parse(data) else { return nil }
        let folders = folders(containing: paths, in: config)
        guard !folders.isEmpty, let base = URL(string: (config.tls ? "https://" : "http://") + config.address),
              ["127.0.0.1", "localhost", "[::1]"].contains(base.host() ?? "") else { return nil }
        let session = URLSession(configuration: .ephemeral, delegate: LocalTrust(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        return await report(on: folders, names: config.names) { path in
            guard let url = URL(string: base.absoluteString.trimmingSuffix("/") + "/" + path) else { return nil }
            var request = URLRequest(url: url, timeoutInterval: 3)
            request.setValue(config.apiKey, forHTTPHeaderField: "X-API-Key")
            guard let (data, response) = try? await session.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
            return data
        }
    }

    /// Paylaşımların durumu; `fetch` Syncthing'in REST yanıtını verir. Karşı cihazlardaki eksik her cihaz için ayrı sorulur:
    /// cihaz verilmezse Syncthing bu Mac'inkini söyler. Paylaşımlar başka hiçbir cihazla paylaşılmıyorsa ya da bu Mac'in
    /// durumu okunamadıysa `nil`.
    static func report(on folders: [Folder], names: [String: String], isolation: isolated (any Actor)? = #isolation,
                       fetch: (String) async -> Data?) async -> Report? {
        func get(_ path: String) async -> [String: Any]? {
            guard let data = await fetch(path) else { return nil }
            return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        }
        guard let me = await get("rest/system/status")?["myID"] as? String,
              folders.contains(where: { $0.devices.contains { $0 != me } }) else { return nil }
        let connections = (await get("rest/system/connections")?["connections"] as? [String: Any]) ?? [:]
        var report = Report(folders: folders.map(\.label), incoming: 0, outgoing: 0, disconnected: [], errors: 0)
        var disconnected: Set<String> = []
        for folder in folders {
            let id = folder.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? folder.id
            guard let state = await get("rest/db/status?folder=\(id)") else { return nil }
            report.incoming += state["needTotalItems"] as? Int ?? 0
            report.errors += state["pullErrors"] as? Int ?? 0
            for device in folder.devices where device != me {
                let peer = device.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? device
                // `remoteState`: karşı cihaz paylaşımı duraklatmış ya da kabul etmemiş olabilir; o zaman da eksiği bilinmez.
                guard (connections[device] as? [String: Any])?["connected"] as? Bool == true,
                      let completion = await get("rest/db/completion?folder=\(id)&device=\(peer)"),
                      completion["remoteState"] as? String ?? "valid" == "valid" else {
                    disconnected.insert(names[device] ?? String(device.prefix(7)))
                    continue
                }
                report.outgoing += (completion["needItems"] as? Int ?? 0) + (completion["needDeletes"] as? Int ?? 0)
            }
        }
        report.disconnected = disconnected.sorted()
        return report
    }

    /// Syncthing'in yerel arayüzü kendinden imzalı sertifika kullanabilir; yalnızca bu Mac'teki adres için kabul edilir.
    private final class LocalTrust: NSObject, URLSessionDelegate {
        func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async
            -> (URLSession.AuthChallengeDisposition, URLCredential?) {
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
                  ["127.0.0.1", "localhost", "::1"].contains(challenge.protectionSpace.host),
                  let trust = challenge.protectionSpace.serverTrust else { return (.performDefaultHandling, nil) }
            return (.useCredential, URLCredential(trust: trust))
        }
    }
}

private extension String {
    func trimmingSuffix(_ suffix: String) -> String {
        count > 1 && hasSuffix(suffix) ? String(dropLast(suffix.count)) : self
    }
}
