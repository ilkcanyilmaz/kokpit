import AppKit
import Observation

/// Bir projenin Dosyalar paneli: açık dosyalar, ağaç, arama.
@MainActor
@Observable
final class FilesModel {
    let projectID: Project.ID
    private(set) var documents: [FileDocument] = []
    private(set) var activePath: String?
    var active: FileDocument? { documents.first { $0.path == activePath } }

    /// Ağacın gösterdiği klasör: seçili oturumun klasörü.
    private(set) var root = ""
    private(set) var rows: [FileNode] = []
    private(set) var expanded: Set<String> = []
    private(set) var status = FileStatus()
    /// `nil`: genişliğe göre karar verilir.
    var showsTree: Bool?
    var showsOutline = false

    /// Kaydedilmemiş değişikliği olan ve kapatılmak istenen dosya.
    var pendingClose: FileDocument?

    var isSearching = false
    var searchQuery = ""
    var searchOptions = ProjectSearch.Options()
    var searchFocus = 0

    /// Paneldeki AppKit görünümü; odağın panelde olup olmadığı bununla anlaşılır.
    @ObservationIgnored weak var anchor: NSView?
    @ObservationIgnored private let drafts: URL
    @ObservationIgnored private let persist: ([String], String?) -> Void
    @ObservationIgnored private var recent: [String] = []

    init(projectID: Project.ID, root: String, open: [String] = [], active: String? = nil, drafts: URL, persist: @escaping ([String], String?) -> Void = { _, _ in }) {
        self.projectID = projectID
        let root = Self.standard(root)
        self.root = root
        self.drafts = drafts
        self.persist = persist
        documents = open.map { FileDocument(path: $0, isOutside: !Self.contains($0, in: root), drafts: drafts) }
        activePath = active.flatMap { path in open.contains(path) ? path : nil } ?? open.first
    }

    /// Aynı klasör iki biçimde yazılabilir (`/private/tmp` ve `/tmp`); karşılaştırmalar tek biçimle yapılır.
    private static func standard(_ path: String) -> String {
        let path = URL(filePath: path).standardizedFileURL.path(percentEncoded: false)
        return path.count > 1 && path.hasSuffix("/") ? String(path.dropLast()) : path
    }

    /// Dosya köke sembolik bağlantının öteki ucundan verildiyse kökün altındaki yolu.
    private static func place(_ path: String, in root: String) -> String {
        let path = standard(path)
        guard !contains(path, in: root) else { return path }
        let real = resolve(path), realRoot = resolve(root)
        return contains(real, in: realRoot) ? root + real.dropFirst(realRoot.count) : path
    }

    /// Bağlantıları çözülmüş yol. Dosya silinmiş olabilir; o zaman var olan en yakın klasörü çözülür.
    private static func resolve(_ path: String) -> String {
        var existing = path, rest: [String] = []
        while existing != "/", !existing.isEmpty {
            if let real = realpath(existing, nil) {
                defer { free(real) }
                return ([String(cString: real)] + rest.reversed()).joined(separator: "/")
            }
            rest.append((existing as NSString).lastPathComponent)
            existing = (existing as NSString).deletingLastPathComponent
        }
        return path
    }

    private static func contains(_ path: String, in root: String) -> Bool { path.hasPrefix(root.hasSuffix("/") ? root : root + "/") }

    /// Klasöre göreli yol; dışındaysa kısaltılmış tam yol.
    func displayPath(_ path: String) -> String {
        Self.contains(path, in: root) ? String(path.dropFirst(root.count + (root.hasSuffix("/") ? 0 : 1))) : path.abbreviatingHome
    }

    /// Aynı adlı iki dosya açıksa klasörü de yazılır.
    func title(of document: FileDocument) -> String {
        guard documents.contains(where: { $0.path != document.path && $0.name == document.name }) else { return document.name }
        return document.name + " · " + ((document.path as NSString).deletingLastPathComponent as NSString).lastPathComponent
    }

    /// Son açılanlar, yeniden eskiye.
    var recentPaths: [String] { recent }

    // MARK: Sekmeler

    /// - roots: düzenlemenin sorulmadan açık olduğu klasörler (proje ve worktree'leri).
    @discardableResult
    func open(_ path: String, line: Int? = nil, end: Int? = nil, temporary: Bool = false, focuses: Bool = false, roots: [String] = []) -> FileDocument {
        let path = Self.place(path, in: root)
        let document: FileDocument
        if let open = documents.first(where: { $0.path == path }) {
            document = open
            if !temporary { document.isTemporary = false }
        } else {
            let isOutside = !([root] + roots.map(Self.standard)).contains { Self.contains(path, in: $0) }
            document = FileDocument(path: path, isOutside: isOutside, drafts: drafts)
            document.isTemporary = temporary
            if temporary, let index = documents.firstIndex(where: { $0.isTemporary && !$0.isDirty }) {
                documents[index] = document
            } else {
                let place = documents.firstIndex { $0.path == activePath }.map { $0 + 1 } ?? documents.count
                documents.insert(document, at: place)
            }
        }
        if document.phase == .loading || document.phase == .missing { Task { await document.load(); await document.loadBase() } }
        if let line { document.go(to: line, end: end) }
        if focuses { document.focus() }
        select(document)
        return document
    }

    func select(_ document: FileDocument) {
        activePath = document.path
        recent.removeAll { $0 == document.path }
        recent.insert(document.path, at: 0)
        if recent.count > 20 { recent.removeLast() }
        if document.phase == .loading { Task { await document.load(); await document.loadBase() } }
        for folder in FileTree.ancestors(of: document.path, in: root) where !expanded.contains(folder) { expanded.insert(folder) }
        save()
    }

    /// Kaydedilmemiş değişiklik varsa önce sorulur.
    func requestClose(_ document: FileDocument) {
        if document.isDirty { pendingClose = document } else { close(document) }
    }

    func close(_ document: FileDocument) {
        guard let index = documents.firstIndex(where: { $0.path == document.path }) else { return }
        documents.remove(at: index)
        if activePath == document.path {
            activePath = documents.isEmpty ? nil : documents[min(index, documents.count - 1)].path
            if let active { select(active) }
        }
        save()
    }

    func closeOthers(than document: FileDocument) {
        for other in documents where other.path != document.path && !other.isDirty { close(other) }
    }

    func step(_ delta: Int) {
        guard let index = documents.firstIndex(where: { $0.path == activePath }), documents.count > 1 else { return }
        select(documents[(index + delta + documents.count) % documents.count])
    }

    private func save() {
        persist(documents.filter { !$0.isTemporary }.map(\.path), activePath)
    }

    /// Geçici sekme düzenlenince ya da çift tıklanınca kalıcı olur.
    func keep(_ document: FileDocument) {
        document.isTemporary = false
        save()
    }

    func beginSearch() {
        isSearching = true
        showsTree = true
        // Seçili metin aranacak metin olur.
        if let editor = active?.editor, editor.isFocused, editor.selection.length > 0, editor.selection.length < 200, editor.selectedLines.count == 1 {
            searchQuery = editor.string.substring(with: editor.selection)
        }
        searchFocus += 1
    }

    func flushDrafts() { documents.forEach { $0.flushDraft() } }

    // MARK: Ağaç

    func setRoot(_ directory: String) {
        let directory = Self.standard(directory)
        guard directory != root else { return }
        root = directory
        expanded = []
        rows = []
        status = FileStatus()
        if let activePath { expanded = Set(FileTree.ancestors(of: activePath, in: directory)) }
    }

    func toggle(_ folder: String) {
        if expanded.contains(folder) { expanded.remove(folder) } else { expanded.insert(folder) }
        Task { await refreshTree() }
    }

    func collapseAll() {
        expanded = []
        Task { await refreshTree() }
    }

    func reveal(_ path: String) {
        expanded.formUnion(FileTree.ancestors(of: path, in: root))
        showsTree = true
        isSearching = false
        Task { await refreshTree() }
    }

    func refreshTree() async {
        let root = root, expanded = expanded
        let found = await Task.detached(priority: .userInitiated) { FileTree.rows(root: root, expanded: expanded) }.value
        guard root == self.root, expanded == self.expanded, found != rows else { return }
        rows = found
    }

    func refreshStatus() async {
        let root = root
        let found = await FileStatus.read(root)
        guard root == self.root else { return }
        if found != status { status = found }
        await active?.loadBase()
    }

    /// Panel görünürken çalışır: açık dosyaların ve ağacın diskteki değişikliklerini izler.
    func watch() async {
        var round = 0
        while !Task.isCancelled {
            await refreshTree()
            if round % 4 == 0 { await refreshStatus() }
            for document in documents where document.phase != .loading { await document.checkDisk() }
            round += 1
            try? await Task.sleep(for: .seconds(NSApp.isActive ? 1.2 : 4))
        }
    }
}

/// Projelerin Dosyalar panelleri ve menü komutlarının hedefi.
@MainActor
@Observable
final class FilesHub {
    private var models: [Project.ID: FilesModel] = [:]
    @ObservationIgnored var drafts = FileDraft.folder

    func model(for project: Project, store: WorkspaceStore) -> FilesModel {
        if let model = models[project.id] { return model }
        let id = project.id
        let model = FilesModel(projectID: id, root: Self.directory(of: project, store: store), open: project.openFiles ?? [], active: project.activeFile, drafts: drafts) { [weak store] open, active in
            store?.setOpenFiles(open, active: active, for: id)
        }
        models[id] = model
        return model
    }

    /// Hiçbir projede açık dosya yok.
    var isEmpty: Bool { models.values.allSatisfy { $0.documents.isEmpty } }

    func existing(for id: Project.ID) -> FilesModel? { models[id] }

    static func directory(of project: Project, store: WorkspaceStore) -> String {
        project.sessions.first { $0.id == project.selectedSessionID }.map { store.directory(of: $0, in: project) } ?? project.path
    }

    /// Dosyayı projenin panelinde açar ve paneli gösterir.
    func open(_ path: String, line: Int? = nil, end: Int? = nil, temporary: Bool = false, focuses: Bool = true, in project: Project, store: WorkspaceStore) {
        let model = model(for: project, store: store)
        model.open(path, line: line, end: end, temporary: temporary, focuses: focuses, roots: [project.path] + project.sessions.compactMap(\.worktreePath))
        store.openSideTab(.files, for: project.id)
    }

    /// Komutun geldiği pencere. Uygulama önde değilken anahtar pencere yoktur; tuşun ulaştığı pencereye bakılır.
    private var window: NSWindow? { NSApp.keyWindow ?? NSApp.currentEvent?.window }

    /// Klavye odağı bir Dosyalar panelindeyse o panel.
    var focused: FilesModel? {
        guard let window, let focus = window.firstResponder as? NSView else { return nil }
        return models.values.first { model in
            guard let anchor = model.anchor, anchor.window === window else { return false }
            return Self.isInside(focus, anchor)
        }
    }

    /// Panelin zemini odaktaki görünümün atası değildir; yerleri karşılaştırılır. Uzun dosyanın görünümü panelden çok
    /// büyük olduğu için yalnızca görünen parçasına bakılır.
    static func isInside(_ focus: NSView, _ anchor: NSView) -> Bool {
        // `visibleRect` görünümün kendi sınırlarına kırpılmaz.
        let visible = focus.visibleRect.intersection(focus.bounds)
        let frame = focus.convert(visible.isEmpty ? focus.bounds : visible, to: nil)
        return anchor.convert(anchor.bounds, to: nil).contains(NSPoint(x: frame.midX, y: frame.midY))
    }

    /// Menü komutlarının uygulanacağı panel: odaktaki, yoksa öndeki pencerede görünen.
    var current: FilesModel? {
        focused ?? window.flatMap { window in models.values.first { $0.anchor?.window === window } }
    }

    func flushDrafts() { models.values.forEach { $0.flushDrafts() } }
}

extension FilesHub {
    /// Claude'un `show_file` aracı. Dosyanın içeriği Claude'a dönmez; yalnızca kullanıcıya gösterilir.
    func showFile(_ arguments: [String: Any], directory: String, in project: Project, store: WorkspaceStore) -> ToolOutput {
        guard let path = arguments["path"] as? String, !path.isEmpty else { return .failure("path boş olamaz.") }
        guard let link = FileLink.resolve(path, directory: directory) else { return .failure("Dosya bulunamadı: \(path)") }
        let line = (arguments["line"] as? NSNumber)?.intValue ?? link.line
        // Kullanıcı terminalde yazıyor olabilir; odak alınmaz.
        open(link.path, line: line, end: (arguments["end_line"] as? NSNumber)?.intValue, focuses: false, in: project, store: store)
        return .text("Dosya kullanıcının Dosyalar panelinde açıldı" + (line.map { ", \($0). satırda." } ?? "."))
    }
}
