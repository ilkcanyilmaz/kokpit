import AppKit
import Observation

/// Dosyalar panelinde açık bir dosya: metni, kaydedilmemiş değişiklikleri ve diskle ilişkisi.
@MainActor
@Observable
final class FileDocument: Identifiable {
    enum Phase: Equatable {
        case loading, text, image, pdf, missing
        case binary(size: Int)
        case unreadable(String)
    }

    enum ReadOnly: Equatable {
        case outside, large, lossy
    }

    enum Disk: Equatable {
        case same
        /// Kaydedilmemiş değişiklik varken dosya diskte değişti; kullanıcı seçene kadar hiçbir şey yazılmaz.
        case changed(LoadedText)
        case deleted
    }

    enum MarkdownMode: String, CaseIterable {
        case preview, source, split
        var label: String {
            switch self {
            case .preview: String(localized: "Önizleme")
            case .source: String(localized: "Kaynak")
            case .split: String(localized: "Yan yana")
            }
        }
    }

    let path: String
    nonisolated var id: String { path }
    let language: CodeLanguage?
    var name: String { (path as NSString).lastPathComponent }
    var isMarkdown: Bool { language?.id == "markdown" }

    /// Tek tıkla açılan geçici sekme; bir sonraki tek tık onun yerini alır.
    var isTemporary = false
    private(set) var phase = Phase.loading
    private(set) var readOnly: ReadOnly?
    private(set) var disk = Disk.same
    private(set) var isDirty = false
    private(set) var format = TextFormat()
    private(set) var byteCount = 0
    /// Metin değiştikçe artar; önizleme ve anahat bunu izler.
    private(set) var revision = 0
    private(set) var position = (line: 1, column: 1)
    /// Seçili satırlar ve yüzen düğmenin yeri; seçim yoksa `nil`.
    private(set) var selection: (lines: ClosedRange<Int>, length: Int, anchor: CGPoint?)?
    private(set) var topLine = 0
    private(set) var hunks: [LineHunk] = []
    var markdownMode = MarkdownMode.preview
    var showsDiff = false
    /// Son kaydetme ya da okuma hatası.
    var failure: String?
    var find = FindState()

    @ObservationIgnored private(set) var editor: CodeEditor?
    @ObservationIgnored private var saved = ""
    @ObservationIgnored private var digest = ""
    @ObservationIgnored private var stamp: FileStamp?
    @ObservationIgnored private var misses = 0
    @ObservationIgnored private var isChecking = false
    @ObservationIgnored private var pendingLines: (line: Int, end: Int?)?
    @ObservationIgnored private var wantsFocus = false
    @ObservationIgnored private let isOutside: Bool
    @ObservationIgnored private let drafts: URL
    @ObservationIgnored private var draftTask: Task<Void, Never>?
    @ObservationIgnored private var hunkTask: Task<Void, Never>?
    /// Son commit'teki satırlar; dosya commit edilmemişse `nil`.
    @ObservationIgnored private var base: [String]?
    @ObservationIgnored var draftDelay = Duration.seconds(1)

    init(path: String, isOutside: Bool = false, drafts: URL) {
        self.path = path
        self.isOutside = isOutside
        self.drafts = drafts
        language = CodeLanguage.of(file: (path as NSString).lastPathComponent)
    }

    var text: String { editor?.text ?? "" }
    var isEditable: Bool { phase == .text && readOnly == nil }
    var isHighlighted: Bool { byteCount <= TextFile.plainLimit }

    // MARK: Okuma

    func load() async {
        let path = path
        let content = await Task.detached(priority: .userInitiated) { TextFile.load(path) }.value
        guard phase == .loading || phase == .missing || isUnreadable else { return }
        let draft = isOutside ? nil : FileDraft.load(path, in: drafts)
        switch content {
        case .text(let loaded): open(loaded, draft: draft)
        case .missing:
            // Dosya silinmiş ama yazılanlar duruyor: metin geri gelir, dosya istenirse yeniden oluşturulur.
            if let draft {
                format = draft.format
                makeEditor(draft.text)
                saved = ""
                isDirty = true
                disk = .deleted
            } else {
                phase = .missing
            }
        case .image: phase = .image; stamp = FileStamp(path: path); byteCount = stamp?.size ?? 0
        case .pdf: phase = .pdf; stamp = FileStamp(path: path); byteCount = stamp?.size ?? 0
        case .binary(let size): phase = .binary(size: size); byteCount = size; stamp = FileStamp(path: path)
        case .unreadable(let message): phase = .unreadable(message)
        }
    }

    private var isUnreadable: Bool { if case .unreadable = phase { true } else { false } }

    private func open(_ loaded: LoadedText, draft: FileDraft?) {
        adopt(loaded)
        readOnly = loaded.isTruncated ? .large : loaded.isLossy ? .lossy : isOutside ? .outside : nil
        makeEditor(loaded.text)
        guard let draft, readOnly == nil else { return }
        if draft.text == loaded.text {
            FileDraft.remove(path, in: drafts)
        } else {
            editor?.replaceAll(with: draft.text, undoable: false)
            isDirty = true
            if draft.digest != loaded.digest { disk = .changed(loaded) }
        }
    }

    private func adopt(_ loaded: LoadedText) {
        saved = loaded.text
        digest = loaded.digest
        stamp = loaded.stamp
        format = loaded.format
        byteCount = loaded.stamp.size
        disk = .same
        misses = 0
    }

    private func makeEditor(_ text: String) {
        let editor = CodeEditor(language: language, isHighlighted: isHighlighted)
        editor.load(text)
        editor.isEditable = readOnly == nil
        editor.onEdit = { [weak self] in self?.edited() }
        editor.onSelection = { [weak self] in self?.selectionChanged() }
        editor.onScroll = { [weak self] in self?.scrolled() }
        self.editor = editor
        phase = .text
        if let pendingLines { go(to: pendingLines.line, end: pendingLines.end) }
        if wantsFocus { focus() }
        pendingLines = nil
        wantsFocus = false
        refreshHunks()
    }

    /// Proje dışındaki dosyada düzenlemeyi açar.
    func allowEditing() {
        guard readOnly == .outside else { return }
        readOnly = nil
        editor?.isEditable = true
        focus()
    }

    // MARK: Düzenleme

    private func edited() {
        revision += 1
        let isDirty = editor.map { $0.length != (saved as NSString).length || $0.text != saved } ?? false
        if isDirty != self.isDirty { self.isDirty = isDirty }
        if isDirty { isTemporary = false }
        if !find.query.isEmpty, find.isOpen { search(keepsPlace: true) }
        scheduleDraft()
        refreshHunks()
    }

    private func selectionChanged() {
        guard let editor else { return }
        let position = editor.position
        if position != self.position { self.position = position }
        updateSelection()
    }

    private func updateSelection() {
        guard let editor, editor.selection.length > 0 else {
            if selection != nil { selection = nil }
            return
        }
        selection = (editor.selectedLines, editor.selection.length, editor.selectionAnchor)
    }

    private func scrolled() {
        guard let editor else { return }
        if selection != nil { updateSelection() }
        let top = editor.topLine
        if top != topLine { topLine = top }
    }

    func go(to line: Int, end: Int? = nil) {
        guard let editor else {
            pendingLines = (line, end)
            return
        }
        if isMarkdown, markdownMode == .preview { markdownMode = .source }
        showsDiff = false
        // Görünüm henüz yerleşmediyse kaydırma boşa gider; bir sonraki turda yapılır.
        DispatchQueue.main.async { editor.go(toLine: line, end: end) }
    }

    func focus() {
        guard let editor else {
            wantsFocus = true
            return
        }
        editor.focus()
    }

    // MARK: Kaydetme

    /// Başarılıysa `true`. Dosya diskte değiştiyse yazmaz, uyarıyı gösterir.
    @discardableResult
    func save() -> Bool {
        guard isEditable, let editor else { return false }
        if case .changed = disk { return false }
        // Diskle aynı metin yeniden yazılmaz; dosyanın tarihi değişmesin.
        guard isDirty || disk == .deleted else { return true }
        return write(editor.text, expected: disk == .deleted ? nil : digest)
    }

    private func write(_ text: String, expected: String?) -> Bool {
        do {
            let result = try TextFile.save(text, format: format, to: path, expected: expected)
            saved = text
            digest = result.digest
            stamp = result.stamp
            byteCount = result.stamp.size
            isDirty = false
            disk = .same
            showsDiff = false
            misses = 0
            failure = nil
            draftTask?.cancel()
            FileDraft.remove(path, in: drafts)
            Task { await loadBase() }
            return true
        } catch .changedOnDisk {
            noticeDisk(TextFile.load(path))
        } catch .missing {
            disk = .deleted
            failure = String(localized: "Dosya diskten silinmiş. Yeniden oluşturmak için şeritteki düğmeyi kullan.")
        } catch {
            failure = error.message
        }
        return false
    }

    /// Çakışmada kullanıcının seçimi: kendi metni yazılır. Disk uyarıdan sonra yine değiştiyse yeniden sorulur.
    @discardableResult
    func keepMine() -> Bool {
        guard case .changed(let theirs) = disk, let editor else { return false }
        return write(editor.text, expected: theirs.digest)
    }

    /// Diskteki hâli alınır; ⌘Z kullanıcının metnini geri getirir.
    func takeTheirs() {
        guard case .changed(let theirs) = disk, let editor else { return }
        adopt(theirs)
        editor.replaceAll(with: theirs.text, undoable: true)
        isDirty = editor.text != saved
        showsDiff = false
        scheduleDraft()
    }

    /// Sekme kaydetmeden kapatılırken.
    func discard() {
        draftTask?.cancel()
        FileDraft.remove(path, in: drafts)
        isDirty = false
    }

    private func scheduleDraft() {
        draftTask?.cancel()
        draftTask = Task { [weak self, draftDelay] in
            try? await Task.sleep(for: draftDelay)
            guard !Task.isCancelled else { return }
            self?.flushDraft()
        }
    }

    /// Kaydedilmemiş metni yedekler. Uygulama kapanırken de çağrılır.
    func flushDraft() {
        guard phase == .text, readOnly == nil, let editor else { return }
        if isDirty {
            try? FileDraft(path: path, text: editor.text, format: format, digest: digest).save(in: drafts)
        } else {
            FileDraft.remove(path, in: drafts)
        }
    }

    // MARK: Diskteki değişiklik

    /// Dosyanın imzası değiştiyse yeniden okur. Pano açıkken saniyede bir çağrılır.
    func checkDisk() async {
        guard phase != .loading, !isChecking else { return }
        let now = FileStamp(path: path)
        if now == stamp, now != nil { misses = 0; if disk == .deleted { disk = .same }; return }
        if now == nil {
            // Başka araçlar kaydederken dosyayı bir an için kaldırabilir; ikinci bakışta da yoksa silinmiştir.
            misses += 1
            if misses >= 2 {
                if phase == .text { if disk != .deleted { disk = .deleted } } else if phase != .missing { phase = .missing }
            }
            return
        }
        isChecking = true
        defer { isChecking = false }
        guard phase == .text else {
            if case .image = phase { stamp = now; revision += 1; return }
            if case .pdf = phase { stamp = now; revision += 1; return }
            stamp = now
            phase = .loading
            await load()
            return
        }
        let path = path
        let content = await Task.detached { TextFile.load(path) }.value
        noticeDisk(content)
    }

    private func noticeDisk(_ content: FileContent) {
        guard let editor, case .text(let loaded) = content else {
            // Metin dosyası ikiliye dönüştüyse ya da okunamıyorsa eldeki metin korunur.
            if case .missing = content { disk = .deleted }
            return
        }
        misses = 0
        if loaded.digest == digest {
            stamp = loaded.stamp
            if disk != .same { disk = .same }
        } else if !isDirty || loaded.text == editor.text {
            adopt(loaded)
            readOnly = loaded.isTruncated ? .large : loaded.isLossy ? .lossy : readOnly == .outside ? .outside : nil
            editor.isEditable = readOnly == nil
            // Kullanıcının yeri değişmesin diye yalnızca farklı satırlar değişir.
            editor.replaceAll(with: loaded.text, undoable: false)
            isDirty = false
            Task { await loadBase() }
        } else if disk != .changed(loaded) {
            disk = .changed(loaded)
        }
    }

    // MARK: Son commit'ten beri değişenler

    func loadBase() async {
        // Git çıktısı UTF-8 okunur; başka kodlamada Türkçe harfli her satır değişmiş görünürdü.
        guard phase == .text, isHighlighted, readOnly == nil, format.encoding == .utf8 || format.encoding == .utf8BOM else { return }
        let folder = (path as NSString).deletingLastPathComponent
        let output = await GitService.run(["show", "HEAD:./" + name], in: folder)
        // Metin tek tip satır sonuyla açılır; karışık dosyada olduğu gibi kalır.
        let shown = output.stdout.hasPrefix("\u{FEFF}") ? String(output.stdout.dropFirst()) : output.stdout
        let text = format.lineEnding == .mixed ? shown : shown.replacingOccurrences(of: "\r\n", with: "\n", options: .literal)
        let old = output.ok ? LineHunk.lines(text) : nil
        guard old != base else { return }
        base = old
        refreshHunks()
    }

    private func refreshHunks() {
        hunkTask?.cancel()
        guard let base, let editor else {
            hunks = []
            editor?.hunks = []
            return
        }
        hunkTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let text = editor.text
            let found = await Task.detached { LineHunk.between(base, LineHunk.lines(text)) }.value
            guard !Task.isCancelled, let self else { return }
            self.hunks = found
            editor.hunks = found
        }
    }

    func oldLines(of hunk: LineHunk) -> [String] {
        guard let base, hunk.old.upperBound <= base.count else { return [] }
        return Array(base[hunk.old])
    }

    func revert(_ hunk: LineHunk) { editor?.revert(hunk, to: oldLines(of: hunk)) }

    // MARK: Bul

    struct FindState: Equatable {
        var isOpen = false
        var showsReplace = false
        var query = ""
        var replacement = ""
        var options = ProjectSearch.Options()
        var count = 0
        /// Seçili eşleşme, 0'dan başlar.
        var current: Int?
        var isInvalid = false
        /// Arama alanı odağı yeniden istesin diye artar.
        var focusToken = 0
    }

    func openFind(replacing: Bool = false) {
        guard let editor else { return }
        if isMarkdown, markdownMode == .preview { markdownMode = .source }
        showsDiff = false
        let selected = editor.selection
        // Tek satırlık seçim aranacak metin olur.
        if selected.length > 0, selected.length < 200, editor.selectedLines.count == 1 { find.query = editor.string.substring(with: selected) }
        find.isOpen = true
        if replacing { find.showsReplace = true }
        find.focusToken += 1
        search()
    }

    func closeFind() {
        find.isOpen = false
        find.showsReplace = false
        editor?.show([], current: nil)
        editor?.focus()
    }

    /// - keepsPlace: metin düzenlenirken imleç bir eşleşmeye atlamaz.
    func search(keepsPlace: Bool = false) {
        guard let editor else { return }
        let found = TextSearch.ranges(of: find.query, in: editor.text, options: find.options)
        find.isInvalid = found == nil
        let matches = found ?? []
        find.count = matches.count
        let caret = editor.selection.location
        find.current = matches.isEmpty ? nil : matches.firstIndex { $0.location >= caret } ?? 0
        if keepsPlace {
            // Düzenleme sürerken çizim düzen tamamlanınca yenilenir.
            let current = find.current
            DispatchQueue.main.async { [weak self] in
                guard self?.find.isOpen == true, editor.matches.isEmpty else { return }
                editor.mark(matches, current: current)
            }
        } else {
            editor.show(matches, current: find.current)
        }
    }

    func findNext(_ step: Int = 1) {
        guard let editor, !find.query.isEmpty else { return openFind() }
        if editor.matches.isEmpty { search() }
        let matches = editor.matches
        guard !matches.isEmpty else { return }
        let next = ((find.current ?? 0) + step + matches.count) % matches.count
        find.current = next
        editor.show(matches, current: next)
    }

    func replaceCurrent() {
        guard let editor, isEditable, let current = find.current, editor.matches.indices.contains(current) else { return }
        let range = editor.matches[current]
        let text = TextSearch.replacement(for: range, in: editor.text, query: find.query, with: find.replacement, options: find.options)
        guard editor.edit(range, text) else { return }
        editor.textView.setSelectedRange(NSRange(location: range.location + (text as NSString).length, length: 0))
        search()
    }

    /// Hepsi tek geri alma adımıdır.
    func replaceEvery() {
        guard let editor, isEditable, !editor.matches.isEmpty else { return }
        let source = editor.text, string = source as NSString
        let matches = editor.matches
        let first = matches[0].location, last = NSMaxRange(matches[matches.count - 1])
        var result = "", position = first
        for range in matches {
            result += string.substring(with: NSRange(location: position, length: range.location - position))
            result += TextSearch.replacement(for: range, in: source, query: find.query, with: find.replacement, options: find.options)
            position = NSMaxRange(range)
        }
        if editor.edit(NSRange(location: first, length: last - first), result) { search() }
    }

    // MARK: Claude'a gönderme

    /// Seçimin yolu, satırları ve kodu.
    func prompt(for path: String) -> String? {
        guard let editor, let selection else { return nil }
        let code = editor.string.substring(with: editor.selection)
        let lines = selection.lines
        // Kodun içindeki çit metni erken kapatmasın.
        var fence = "```"
        while code.contains(fence) { fence += "`" }
        let first = String(lines.lowerBound), last = String(lines.upperBound)
        let place = first == last ? String(localized: "`\(path)` satır \(first):") : String(localized: "`\(path)` satır \(first)–\(last):")
        return "\(place)\n\(fence)\(language?.id ?? "")\n\(code)\(code.hasSuffix("\n") ? "" : "\n")\(fence)\n"
    }
}
