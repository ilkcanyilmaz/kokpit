import AppKit

/// Kurulu eklentiler. Her eklenti `~/.config/kokpit/extensions/<klasör>/extension.json` ile tanımlanır; kurulu olması
/// yetmez, Ayarlar › Eklentiler'den açılınca ya da ayar dosyasının `extensions.enabled` listesine yazılınca çalışır:
///
///     { "extensions": { "enabled": ["ornek"] } }
///
/// Kokpit öne geldikçe klasör ve ayar dosyası yeniden okunur.
@MainActor
@Observable
final class Extensions {
    static let shared = Extensions(directory: defaultDirectory, configURL: Shortcuts.defaultFileURL)

    /// Ayar dosyasının yanında: `~/.config/kokpit/extensions`.
    nonisolated static var defaultDirectory: URL {
        Shortcuts.defaultFileURL.deletingLastPathComponent().appending(path: "extensions", directoryHint: .isDirectory)
    }

    /// Onay ya da form bekleyen eylem.
    struct Pending: Identifiable {
        enum Origin { case main, settings }

        let id = UUID()
        let extensionID: String
        let action: ExtensionAction
        let row: String?
        let origin: Origin
    }

    let directory: URL
    let configURL: URL
    private(set) var installed: [InstalledExtension] = []
    /// Ayar dosyasında açık olan eklentiler; kurulu olmayanlar da olabilir.
    private(set) var enabled: Set<String> = []
    private(set) var runners: [String: ExtensionRunner] = [:]
    /// Ayar dosyası okunurken ya da yazılırken görülen sorunlar.
    private(set) var problems: [String] = []
    var pending: Pending?
    /// Alt çubukta paneli açık olan eklenti.
    var presentedPanel: String?

    @ObservationIgnored var onNotify: ((ExtensionManifest, String, String) -> Void)?
    @ObservationIgnored private var configIsBroken = false
    @ObservationIgnored private var isActive = false
    /// Kapatılmış ama programı henüz çıkmamış eklentiler. Yeniden açılırsa aynı çalıştırıcı kullanılır: yeni program, eskisi
    /// çıkınca başlar; ikisi aynı anda çalışmaz.
    @ObservationIgnored private var stopping: [String: ExtensionRunner] = [:]
    @ObservationIgnored private let makeRunner: (ExtensionManifest) -> ExtensionRunner

    init(directory: URL, configURL: URL, makeRunner: @escaping (ExtensionManifest) -> ExtensionRunner = { ExtensionRunner(manifest: $0) }) {
        self.directory = directory
        self.configURL = configURL
        self.makeRunner = makeRunner
    }

    /// Çalışan eklentiler, klasör sırasıyla.
    var active: [ExtensionRunner] {
        installed.compactMap { $0.manifest.flatMap { runners[$0.id] } }
    }

    func isEnabled(_ id: String) -> Bool { enabled.contains(id) }

    // MARK: Yaşam döngüsü

    /// Uygulama açılınca: açık eklentiler başlar.
    func activate() {
        isActive = true
        reload()
    }

    /// Uygulama kapanırken: eklentilere durumlarını kaydetmeleri için kısa bir süre tanınır.
    func stopAll() {
        isActive = false
        ExtensionRunner.stopAndWait(Array(runners.values) + Array(stopping.values))
        runners = [:]
        stopping = [:]
    }

    /// Klasörü ve ayar dosyasını yeniden okur, açık eklentileri başlatır, kapatılanları durdurur.
    func reload() {
        let found = InstalledExtension.discover(in: directory)
        if found != installed { installed = found }
        readConfig()
        apply()
    }

    private func apply() {
        var manifests: [String: ExtensionManifest] = [:]
        for manifest in installed.compactMap(\.manifest) { manifests[manifest.id] = manifest }
        for (id, runner) in runners where !isActive || manifests[id] == nil || !enabled.contains(id) {
            runner.stop()
            runners[id] = nil
            stopping[id] = runner
        }
        stopping = stopping.filter { $0.value.isStopping }
        guard isActive else { return }
        for id in enabled.sorted() {
            guard let manifest = manifests[id] else { continue }
            if let runner = runners[id] {
                runner.update(manifest)
                // Başlatılamamış eklenti, dosyası düzeltilmiş olabilir diye yeniden denenir.
                if case .failed = runner.state { runner.start() }
            } else {
                let runner = stopping.removeValue(forKey: id) ?? makeRunner(manifest)
                runner.update(manifest)
                runner.onNotify = { [weak self, weak runner] title, body in
                    guard let runner else { return }
                    self?.onNotify?(runner.manifest, title, body)
                }
                runners[id] = runner
                runner.start()
            }
        }
    }

    // MARK: Eylemler

    /// Onay ya da form isteyen eylem önce kullanıcıya sorulur.
    func perform(_ action: ExtensionAction, row: String? = nil, in extensionID: String, origin: Pending.Origin) {
        if action.confirm != nil || action.form != nil {
            pending = Pending(extensionID: extensionID, action: action, row: row, origin: origin)
        } else {
            runners[extensionID]?.perform(action, row: row)
        }
    }

    /// Onaylanan ya da formu doldurulan eylemi gönderir.
    func complete(_ pending: Pending, values: [String: String]? = nil) {
        if self.pending?.id == pending.id { self.pending = nil }
        runners[pending.extensionID]?.perform(pending.action, row: pending.row, values: values)
    }

    // MARK: Ayar dosyası

    func setEnabled(_ isOn: Bool, for id: String) {
        // Elle yapılan değişiklikler kaybolmasın: önce dosya yeniden okunur.
        readConfig()
        guard !configIsBroken else { return }
        var next = enabled
        if isOn { next.insert(id) } else { next.remove(id) }
        guard next != enabled else { return }
        do {
            try write(next)
            enabled = next
            apply()
        } catch {
            problems = [String(localized: "Ayar dosyası yazılamadı: \(error.localizedDescription)")]
        }
    }

    private func readConfig() {
        let (ids, problem, broken) = Self.parse(try? Data(contentsOf: configURL))
        configIsBroken = broken
        let found = problem.map { [$0] } ?? []
        if problems != found { problems = found }
        if enabled != ids { enabled = ids }
    }

    /// Dosyadaki açık eklentiler, varsa sorun ve dosyanın bozuk olup olmadığı.
    nonisolated static func parse(_ data: Data?) -> (enabled: Set<String>, problem: String?, broken: Bool) {
        guard let data, !data.isEmpty else { return ([], nil, false) }
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ([], String(localized: "Ayar dosyası okunamadı: geçerli bir JSON değil. Düzeltilene kadar eklentiler çalışmaz."), true)
        }
        guard let section = root["extensions"] as? [String: Any], let list = section["enabled"] else { return ([], nil, false) }
        guard let ids = list as? [String] else {
            return ([], String(localized: "Ayar dosyasında “extensions” › “enabled” eklenti kimliklerinin listesi olmalı"), false)
        }
        return (Set(ids), nil, false)
    }

    /// Dosyanın öteki alanlarına dokunulmaz.
    private func write(_ ids: Set<String>) throws {
        var root: [String: Any] = [:]
        if let data = try? Data(contentsOf: configURL), !data.isEmpty {
            root = (try JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        }
        var section = root["extensions"] as? [String: Any] ?? [:]
        section["enabled"] = ids.sorted()
        root["extensions"] = section
        let data = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        try Shortcuts.save(data, to: configURL)
    }

    /// Eklenti klasörünü Finder'da açar; yoksa oluşturur.
    func openFolder() {
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        NSWorkspace.shared.open(directory)
    }
}
