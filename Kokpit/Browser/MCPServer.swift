import Foundation
import Network
import OSLog

struct HTTPRequest: Equatable, Sendable {
    var method: String
    var path: String
    var headers: [String: String]
    var body: Data

    enum Parsed: Equatable, Sendable {
        case incomplete
        case invalid
        case request(HTTPRequest)
    }

    static func parse(_ data: Data) -> Parsed {
        guard let headerEnd = data.firstRange(of: Data("\r\n\r\n".utf8)) else { return data.count > 65_536 ? .invalid : .incomplete }
        guard let head = String(data: data[data.startIndex..<headerEnd.lowerBound], encoding: .utf8) else { return .invalid }
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count == 3 else { return .invalid }
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { return .invalid }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? -1
        guard length >= 0, length <= 4 << 20 else { return .invalid }
        let bodyStart = headerEnd.upperBound
        guard data.endIndex - bodyStart >= length else { return .incomplete }
        return .request(HTTPRequest(method: String(requestLine[0]), path: String(requestLine[1]), headers: headers, body: Data(data[bodyStart..<(bodyStart + length)])))
    }
}

/// MCP'nin JSON-RPC katmanı; ağdan bağımsız olduğu için ayrı sınanır.
@MainActor
enum MCPProtocol {
    static let serverName = "kokpit-browser"

    static var tools: [[String: Any]] {
        func tool(_ name: String, _ description: String, _ properties: [String: Any] = [:], required: [String] = []) -> [String: Any] {
            ["name": name, "description": description, "inputSchema": ["type": "object", "properties": properties, "required": required]]
        }
        func text(_ description: String) -> [String: Any] { ["type": "string", "description": description] }
        func flag(_ description: String) -> [String: Any] { ["type": "boolean", "description": description] }
        func number(_ description: String) -> [String: Any] { ["type": "number", "description": description] }
        // Hedef: ref > selector > role/name(/text). Şema birini seçmeyi zorlamaz; eksikse araç hata verir.
        let target: [String: Any] = [
            "ref": text("Element reference from snapshot or an earlier result. Rejected if the element has changed since"),
            "selector": text("CSS selector; the first match is used"),
            "role": text("ARIA role such as button, link, option, textbox, combobox"),
            "name": text("Accessible name (label) of the element; the match must be unique"),
            "exact": flag("Require name/text to match completely instead of as a substring"),
        ]
        let anyTarget = target.merging(["text": text("Visible text of the element; the match must be unique")]) { $1 }
        let timeout = number("Seconds to wait, 0.5-60 (default 15)")
        let platform: [String: Any] = ["type": "string", "enum": ["ios", "android"], "description": "ios: iOS Simulator, android: Android Emulator"]
        let device = text("Name or identifier of the device to use when this project has several open; omit for the one you opened last")
        let x = number("X in pixels of the latest device_screenshot of that device, from the left"), y = number("Y in pixels of the latest device_screenshot of that device, from the top")
        return [
            tool("device_open", "Open an iOS Simulator or Android Emulator in the Kokpit side panel, starting it if needed, and return its identifier for build tools. Use the device_* tools to see and use an app you built. A project can have several devices open, each in its own tab: open each one by name, then pass device to the other tools to choose between them. If you booted a simulator with a terminal command, call this with its UDID so that the user sees it in the panel of this project.",
                 ["platform": platform, "device": text("Device name such as \"iPhone 18 Pro\", or its identifier; omit for the one you opened last or the one selected in this project")], required: ["platform"]),
            tool("device_screenshot", "Take a PNG screenshot of the open simulator or emulator. Coordinates of the other device tools refer to this image.",
                 ["platform": platform, "device": device], required: ["platform"]),
            tool("device_tap", "Tap a point on the device screen.",
                 ["platform": platform, "device": device, "x": x, "y": y, "seconds": number("Hold time for a long press, up to 5 (default: a short tap)")], required: ["platform", "x", "y"]),
            tool("device_swipe", "Drag a finger from one point to another, for example to scroll.",
                 ["platform": platform, "device": device, "x": x, "y": y, "to_x": x, "to_y": y, "seconds": number("Duration, 0.1-5 (default 0.3)")],
                 required: ["platform", "x", "y", "to_x", "to_y"]),
            tool("device_type", "Type text into the focused field of the device. Tap the field first.",
                 ["platform": platform, "device": device, "text": ["type": "string"]], required: ["platform", "text"]),
            tool("device_press", "Press a device button: home, enter, rotate (a quarter turn), dark_mode (toggle appearance); on Android also back and recents.",
                 ["platform": platform, "device": device, "key": ["type": "string"]], required: ["platform", "key"]),
            tool("show_file", "Show a file to the user in the Kokpit Files panel next to this terminal, optionally scrolled to a line with a range selected. Use it when the user asks to see a file or when a specific place in the code is worth looking at. It does not return the content.",
                 ["path": text("File path, absolute or relative to the working directory"), "line": ["type": "integer", "description": "First line, from 1"],
                  "end_line": ["type": "integer", "description": "Last line of the range to select"]], required: ["path"]),
            tool("navigate", "Open an http(s) URL in the Kokpit in-app browser pane next to this terminal and wait for it to load. The other tools act on the selected browser tab.",
                 ["url": ["type": "string"], "new_tab": flag("Open the URL in a new browser tab instead of replacing the current page"),
                  "wait_until": ["type": "string", "enum": ["load", "idle"], "description": "idle also waits until no resource finished loading and the page did not change for 1 second"],
                  "wait_for": text("Also wait until this text is visible; use it for single-page apps"), "timeout": timeout], required: ["url"]),
            tool("read_page", "Return the URL, title and visible text of the page currently open in the in-app browser."),
            tool("screenshot", "Take a PNG screenshot of the browser viewport. One image pixel is one CSS pixel, the unit of all positions reported by the browser tools."),
            tool("viewport", "Read or set the viewport size of the in-app browser in CSS pixels. Pages use a 1440 x 900 desktop viewport by default, scaled to fit the pane, whatever the width of the pane. Without arguments, report the current size.",
                 ["width": number("320-2560"), "height": number("240-2000"),
                  "preset": ["type": "string", "enum": ["desktop", "panel"], "description": "desktop: the default; panel: the size of the pane itself, for testing narrow layouts"]]),
            tool("click", "Click an element in the in-app browser, given by ref, CSS selector, visible text, or role and name. If text or role/name match several elements nothing is clicked and the candidates are listed with refs. The click is a real mouse press and release. Returns the role, label and position of the clicked element and what changed on the page afterwards; \"yok\" means the page did not react.", anyTarget),
            tool("type_text", "Replace the value of an input, textarea or editable element given by ref, CSS selector, or role and name, with real key presses, then leave the field so that the page saves it; optionally submit its form. Returns the value the field shows afterwards.",
                 target.merging(["text": text("Text to type"), "submit": flag("Submit the form, or press Enter if there is none"),
                                 "blur": flag("Leave the field afterwards. Default: yes, unless a suggestion list is open"),
                                 "mode": ["type": "string", "enum": ["type", "set"], "description": "set: assign the value directly instead of typing, only if typing does not work"]]) { $1 }, required: ["text"]),
            tool("console_messages", "Return console errors, warnings and failed resources captured from the page in the in-app browser."),
            tool("snapshot", "List the interactive elements, headings and dialogs of the page with role, label, value, state and a ref usable in the other tools, including unlabeled clickable elements with the text of their row. Prefer this over guessing CSS selectors. Lists that render on scroll only contain the rows built so far.",
                 ["filter": text("Only elements whose label, value or row contains this text"), "limit": ["type": "integer", "description": "Maximum number of elements (default 300)"],
                  "include_offscreen": flag("Also list elements outside the viewport (default true)")]),
            tool("press_key", "Press a real key in the focused element, or in the given element after focusing it. Meta+a, Meta+c, Meta+x and Meta+v select, copy, cut and paste with the system clipboard. Returns the state after the page handled the key.",
                 target.merging(["key": text("Enter, Escape, Tab, ArrowDown, Backspace, Space, a single character, or a combination such as Shift+Tab or Meta+a")]) { $1 }, required: ["key"]),
            tool("scroll", "Scroll the page, or the nearest scrollable area around an element, in a direction. With an element and no direction, bring the element to the middle of the view. Returns which area moved, its new position and what changed on the page.",
                 anyTarget.merging(["direction": ["type": "string", "enum": ["up", "down", "left", "right"]], "amount": ["type": "integer", "description": "Pixels (default 80% of the visible area)"],
                                    "wheel": flag("Send a real mouse wheel event over the element instead, for pages that only react to the wheel")]) { $1 }),
            tool("select_option", "Choose an option of a native select, or open a custom dropdown and click its option. The option must match uniquely; otherwise the visible options are listed.",
                 target.merging(["option": text("Label of the option")]) { $1 }, required: ["option"]),
            tool("upload_file", "Click a file input or an upload button and answer its file chooser with a file. Files in the project folder or in folders allowed in Kokpit settings are uploaded right away; for other folders (Desktop, Downloads) Kokpit asks the user and waits up to a minute. Hidden files are refused.",
                 anyTarget.merging(["path": text("Absolute path of the file")]) { $1 }, required: ["path"]),
            tool("wait_for", "Wait until a text or CSS selector is visible, or no longer visible.",
                 ["text": text("Visible text"), "selector": text("CSS selector"), "gone": flag("Wait until it disappears"), "timeout": timeout]),
            tool("inspect", "Read-only diagnosis that needs no permission on any site. Without a target: visibility, focus, viewport, scrollable areas and frames of the page. With a target: position, size, scroll position, computed style, what is on top of it, and optionally its HTML. Cookies, storage and secret values are never returned.",
                 anyTarget.merging(["html": flag("Include the HTML of the element, up to 6000 characters")]) { $1 }),
            tool("evaluate_js", "Run JavaScript in the page as the body of an async function and return its result; use return. Works on local development servers; other sites need the user's permission in Kokpit settings.",
                 ["script": text("Function body, e.g. return document.title")], required: ["script"]),
        ]
    }

    /// Yanıt gerektirmeyen iletide (bildirim) `nil` döner.
    static func response(to message: [String: Any], call: @MainActor (String, [String: Any]) async -> ToolOutput) async -> [String: Any]? {
        guard let method = message["method"] as? String else { return error(id: message["id"], code: -32600, "Invalid Request") }
        guard let id = message["id"] else { return nil }
        let params = message["params"] as? [String: Any] ?? [:]
        switch method {
        case "initialize":
            return result(id, [
                "protocolVersion": params["protocolVersion"] as? String ?? "2025-03-26",
                "capabilities": ["tools": [String: Any]()],
                "serverInfo": ["name": serverName, "version": "0.1.0"],
            ])
        case "ping":
            return result(id, [:])
        case "tools/list":
            return result(id, ["tools": tools])
        case "tools/call":
            guard let name = params["name"] as? String else { return error(id: id, code: -32602, "Missing tool name") }
            switch await call(name, params["arguments"] as? [String: Any] ?? [:]) {
            case .text(let text):
                return result(id, ["content": [["type": "text", "text": text]], "isError": false])
            case .image(let data, let note):
                let text = note.map { [["type": "text", "text": $0]] } ?? []
                return result(id, ["content": [["type": "image", "data": data.base64EncodedString(), "mimeType": "image/png"]] + text, "isError": false])
            case .failure(let text):
                return result(id, ["content": [["type": "text", "text": text]], "isError": true])
            }
        default:
            return error(id: id, code: -32601, "Method not found")
        }
    }

    private static func result(_ id: Any, _ value: [String: Any]) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "result": value]
    }

    private static func error(id: Any?, code: Int, _ text: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id ?? NSNull(), "error": ["code": code, "message": text]]
    }
}

/// Claude'un dahili tarayıcıyı kullanabilmesi için yerel MCP sunucusu.
/// Yalnızca bu makineden (127.0.0.1) ve oturuma ve hesaba bağlı anahtarla erişilir.
///
/// Kapı ve anahtarlar açılışlar arasında korunur: Claude'un arka plana aldığı konuşma Kokpit kapanınca da sürer ve
/// yeniden bağlanırken ilk aldığı adresi ve anahtarı kullanır. Sekme kapanınca anahtarı silinir.
@MainActor
final class MCPServer {
    private let listener: NWListener
    private let directory: URL
    private let call: @MainActor (Session.ID, Account.ID, String, [String: Any]) async -> ToolOutput
    private let port: UInt16
    private struct Grant: Codable {
        let account: Account.ID
        var token: String
    }
    private struct Saved: Codable {
        var port: UInt16
        var grants: [Session.ID: Grant]
    }
    private var configs: [Session.ID: Grant] = [:]
    private let log = Logger(subsystem: "app.kokpit", category: "mcp")

    struct NoPort: Error {}

    /// `sessions`: önceki açılıştan kalan anahtarı geçerli sayılacak sekmeler. Ötekilerin anahtarı ve dosyası silinir.
    init(directory: URL, restoring sessions: Set<Session.ID> = [], call: @escaping @MainActor (Session.ID, Account.ID, String, [String: Any]) async -> ToolOutput) throws {
        self.directory = directory
        self.call = call
        // Kapı önceden seçilir: dinleyici hazır olmadan açılan ilk sekme de adresi bilsin.
        let saved = PrivateFile.read(Self.stateURL(directory)).flatMap { try? JSONDecoder().decode(Saved.self, from: $0) }
        let kept = saved.flatMap { Self.isFree($0.port) ? $0.port : nil }
        guard let port = kept ?? Self.freePort(), let endpointPort = NWEndpoint.Port(rawValue: port) else { throw NoPort() }
        self.port = port
        let parameters = NWParameters.tcp
        parameters.allowLocalEndpointReuse = true
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: endpointPort)
        listener = try NWListener(using: parameters)
        let log = log
        listener.stateUpdateHandler = { state in
            if case .failed(let error) = state { log.error("MCP dinleyicisi durdu: \(error.localizedDescription, privacy: .public)") }
        }
        listener.newConnectionHandler = { [weak self] connection in
            MainActor.assumeIsolated {
                connection.start(queue: .main)
                self?.receive(connection, buffer: Data())
            }
        }
        listener.start(queue: .main)

        for (id, grant) in saved?.grants ?? [:] where sessions.contains(id) {
            // Kapıyı başka bir program almışsa anahtarlar ona gönderilmiş olabilir; eskileri geçersiz olur.
            configs[id] = kept == nil ? Grant(account: grant.account, token: RemoteToken.generate()) : grant
        }
        removeOrphans()
        do {
            try save()
            for (id, grant) in configs { try write(grant, for: id) }
        } catch {
            log.error("MCP ayarı yazılamadı: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Oturuma özel `--mcp-config` dosyasını yazar; yazılamazsa `nil`.
    func writeConfig(for sessionID: Session.ID, account: Account.ID) -> String? {
        let file = configURL(sessionID)
        if let grant = configs[sessionID], grant.account == account, FileManager.default.fileExists(atPath: file.path) {
            return file.path(percentEncoded: false)
        }
        // Hesap değiştiyse eski hesabın anahtarı geçersiz olur.
        let grant = configs[sessionID].flatMap { $0.account == account ? $0 : nil } ?? Grant(account: account, token: RemoteToken.generate())
        configs[sessionID] = grant
        do {
            try save()
            try write(grant, for: sessionID)
            return file.path(percentEncoded: false)
        } catch {
            log.error("MCP ayarı yazılamadı: \(error.localizedDescription, privacy: .public)")
            revoke(sessionID)
            return nil
        }
    }

    /// Dosyalar ve anahtarlar kalır: arka plandaki konuşmalar sonraki açılışta yeniden bağlanır.
    func stop() {
        listener.cancel()
    }

    func revoke(_ sessionID: Session.ID) {
        guard configs.removeValue(forKey: sessionID) != nil else { return }
        try? FileManager.default.removeItem(at: configURL(sessionID))
        do {
            try save()
        } catch {
            // Eski kayıt silinen anahtarı sonraki açılışta geri getirmesin.
            try? FileManager.default.removeItem(at: Self.stateURL(directory))
            log.error("MCP anahtarları yazılamadı: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static func stateURL(_ directory: URL) -> URL { directory.appending(path: "browser-server.json") }

    private func configURL(_ sessionID: Session.ID) -> URL { directory.appending(path: "mcp-\(sessionID.uuidString).json") }

    private func save() throws {
        try PrivateFile.write(JSONEncoder().encode(Saved(port: port, grants: configs)), to: Self.stateURL(directory), privateDirectory: true)
    }

    private func write(_ grant: Grant, for sessionID: Session.ID) throws {
        let config: [String: Any] = ["mcpServers": [MCPProtocol.serverName: [
            "type": "http",
            "url": "http://127.0.0.1:\(port)/mcp",
            "headers": ["Authorization": "Bearer \(grant.token)", "X-Kokpit-Session": sessionID.uuidString],
        ]]]
        try PrivateFile.write(JSONSerialization.data(withJSONObject: config), to: configURL(sessionID), privateDirectory: true)
    }

    private func removeOrphans() {
        let known = Set(configs.keys.map { configURL($0).lastPathComponent })
        for name in (try? FileManager.default.contentsOfDirectory(atPath: directory.path(percentEncoded: false))) ?? []
        where name.hasPrefix("mcp-") && name.hasSuffix(".json") && !known.contains(name) {
            try? FileManager.default.removeItem(at: directory.appending(path: name))
        }
    }

    /// Sistemin giden bağlantılara dağıttığı aralığın (49152 ve üstü) altından seçilir: kapı, Kokpit kapalıyken rastgele
    /// bir bağlantıya gitmesin. Telefon erişiminin kapıları da bu aralığın dışındadır.
    private static func freePort() -> UInt16? {
        for _ in 0..<50 {
            let port = UInt16.random(in: 41_000..<47_000)
            if isFree(port) { return port }
        }
        return nil
    }

    static func isFree(_ port: UInt16) -> Bool {
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = port.bigEndian
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        func attempt(_ body: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Bool {
            let descriptor = socket(AF_INET, SOCK_STREAM, 0)
            guard descriptor >= 0 else { return false }
            defer { close(descriptor) }
            return withUnsafePointer(to: &address) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { body(descriptor, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
            }
        }
        // Bütün adresleri dinleyen bir program varken de bağlanma başarılı olur; önce yanıt veren var mı bakılır.
        guard !attempt({ connect($0, $1, $2) }) else { return false }
        return attempt { descriptor, address, length in
            // Az önce kapanan Kokpit'in bağlantıları kapıyı bir süre dolu gösterir.
            var reuse: Int32 = 1
            setsockopt(descriptor, SOL_SOCKET, SO_REUSEADDR, &reuse, socklen_t(MemoryLayout<Int32>.size))
            return bind(descriptor, address, length)
        }
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { [weak self] data, _, isComplete, error in
            MainActor.assumeIsolated {
                guard let self else { return connection.cancel() }
                var buffer = buffer
                if let data { buffer.append(data) }
                switch HTTPRequest.parse(buffer) {
                case .incomplete:
                    if isComplete || error != nil { connection.cancel() } else { self.receive(connection, buffer: buffer) }
                case .invalid:
                    self.send(connection, status: "400 Bad Request", body: Data())
                case .request(let request):
                    Task { @MainActor in
                        let (status, body) = await self.handle(request)
                        self.send(connection, status: status, body: body)
                    }
                }
            }
        }
    }

    func handle(_ request: HTTPRequest) async -> (String, Data) {
        // Tarayıcıdan gelen istekler Origin taşır; yerel araçlar taşımaz.
        guard request.headers["origin"] == nil else { return ("403 Forbidden", Data()) }
        guard let sessionID = request.headers["x-kokpit-session"].flatMap(UUID.init(uuidString:)),
              let grant = configs[sessionID], let authorization = request.headers["authorization"],
              RemoteToken.matches(authorization, "Bearer " + grant.token) else { return ("401 Unauthorized", Data()) }
        guard request.path == "/mcp" else { return ("404 Not Found", Data()) }
        guard request.method == "POST" else { return ("405 Method Not Allowed", Data()) }
        guard let message = try? JSONSerialization.jsonObject(with: request.body) as? [String: Any] else { return ("400 Bad Request", Data()) }
        let call = call
        guard let response = await MCPProtocol.response(to: message, call: { await call(sessionID, grant.account, $0, $1) }) else { return ("202 Accepted", Data()) }
        return ("200 OK", (try? JSONSerialization.data(withJSONObject: response)) ?? Data())
    }

    private func send(_ connection: NWConnection, status: String, body: Data) {
        var data = Data("HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        data.append(body)
        connection.send(content: data, completion: .contentProcessed { _ in connection.cancel() })
    }
}
