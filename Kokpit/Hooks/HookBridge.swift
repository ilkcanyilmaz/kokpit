import Foundation
import OSLog

/// Claude sekmesine verilen hook bağlamı: ayar dosyası ve olayların yazılacağı dosya.
struct HookContext: Equatable, Sendable {
    var settingsPath: String
    var eventFilePath: String
}

/// Claude Code oturumlarının durumunu hook'lar üzerinden dinler.
/// Kullanıcının `settings.json` dosyasına dokunmaz: hook'lar yalnızca bu uygulamanın açtığı
/// oturumlara `--settings` ile verilir ve yerel bir dosyaya tek satır yazar.
@MainActor
final class HookBridge {
    let context: HookContext
    var onEvent: ((HookEvent) -> Void)?

    private let handle: FileHandle
    private let source: any DispatchSourceFileSystemObject
    private var pending = Data()
    private let log = Logger(subsystem: "app.kokpit", category: "hooks")

    init(directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let settings = directory.appending(path: "hooks.json")
        let events = directory.appending(path: "events.log")
        try Self.settingsJSON().write(to: settings, options: .atomic)
        try Data().write(to: events)
        context = HookContext(settingsPath: settings.path(percentEncoded: false), eventFilePath: events.path(percentEncoded: false))
        handle = try FileHandle(forReadingFrom: events)
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: handle.fileDescriptor, eventMask: [.extend, .write], queue: .main)
        source.setEventHandler { [weak self] in
            MainActor.assumeIsolated { self?.drain() }
        }
        source.resume()
    }

    deinit {
        source.cancel()
    }

    /// Her olay için tek `printf` çağrısı: ekleme kipinde tek yazma olduğundan satırlar birbirine karışmaz.
    /// Komut her durumda 0 ile çıkar; hook hiçbir zaman Claude'u engellemez.
    nonisolated static func command(for name: HookEvent.Name) -> String {
        if name.carriesDirectory {
            // Hook, Claude'un o anki klasöründe çalışır. Alt ajanın olayı `agent_id` taşır; onun klasörü sekmeninki değildir.
            return #"[ -z "$KOKPIT_EVENT_FILE" ] || { case "$(cat)" in *'"agent_id":"'*) d=;; *) d="$PWD";; esac; printf '%s\t\#(name.rawValue)\t%s\n' "$KOKPIT_SESSION" "$d" >> "$KOKPIT_EVENT_FILE"; }; exit 0"#
        }
        let write = name.carriesPayload
            ? #"printf '%s\t\#(name.rawValue)\t%s\n' "$KOKPIT_SESSION" "$(tr -d '\n')" >> "$KOKPIT_EVENT_FILE""#
            : #"printf '%s\t\#(name.rawValue)\n' "$KOKPIT_SESSION" >> "$KOKPIT_EVENT_FILE""#
        return #"[ -z "$KOKPIT_EVENT_FILE" ] || \#(write); exit 0"#
    }

    nonisolated static func settingsJSON() throws -> Data {
        var hooks: [String: Any] = [:]
        for name in HookEvent.Name.allCases {
            var entry: [String: Any] = ["hooks": [["type": "command", "command": command(for: name)]]]
            if name == .preToolUse || name == .postToolUse { entry["matcher"] = "*" }
            hooks[name.rawValue] = [entry]
        }
        return try JSONSerialization.data(withJSONObject: ["hooks": hooks], options: [.prettyPrinted, .sortedKeys])
    }

    private func drain() {
        guard let data = try? handle.readToEnd(), !data.isEmpty else { return }
        pending.append(data)
        while let newline = pending.firstIndex(of: 0x0A) {
            let line = String(decoding: pending[pending.startIndex..<newline], as: UTF8.self)
            pending.removeSubrange(pending.startIndex...newline)
            if let event = HookEvent.parse(line) {
                onEvent?(event)
            } else {
                log.debug("Tanınmayan hook satırı atlandı")
            }
        }
    }
}
