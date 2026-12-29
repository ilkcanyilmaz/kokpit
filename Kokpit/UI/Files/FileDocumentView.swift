import SwiftUI

/// Açık dosyanın kendisi: yol, uyarılar, bul çubuğu, editör ya da önizleme ve anahat.
struct FileDocumentView: View {
    @Bindable var store: WorkspaceStore
    let model: FilesModel
    @Bindable var document: FileDocument
    let project: Project
    let width: CGFloat
    @State private var markdown = MarkdownPage()
    @State private var outline: [CodeOutline.Entry] = []
    @State private var previewPosition: Int?
    @State private var showsOutlinePopover = false
    @State private var hunk: ShownHunk?
    @State private var notice: String?

    private struct ShownHunk: Identifiable {
        var hunk: LineHunk
        var point: CGPoint
        var id: Int { hunk.id }
    }

    private var isOutlineColumn: Bool { width >= FilesPane.wideOutline - 231 && model.showsOutline && hasOutline }
    private var hasOutline: Bool { document.phase == .text && (document.isMarkdown || CodeOutline.supports(document.language?.id)) }
    private var canSplit: Bool { width >= 620 }
    private var mode: FileDocument.MarkdownMode {
        guard document.isMarkdown else { return .source }
        return document.markdownMode == .split && !canSplit ? .preview : document.markdownMode
    }

    var body: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                bar
                Divider()
                banner
                if document.find.isOpen { FileFindBar(document: document) }
                content.frame(maxWidth: .infinity, maxHeight: .infinity).background(Surface.terminal)
            }
            if isOutlineColumn {
                Divider()
                VStack(alignment: .leading, spacing: 0) {
                    Text("Anahat").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 12).frame(height: 34)
                    outlineList
                }
                .frame(width: 210)
            }
        }
        .task(id: "\(document.phase == .text)|\(document.revision)") { await analyze() }
    }

    /// Yazarken her harfte değil, kısa bir durakta yenilenir.
    private func analyze() async {
        guard document.phase == .text, document.isHighlighted else { return }
        if document.revision > 0 { try? await Task.sleep(for: .milliseconds(250)) }
        guard !Task.isCancelled else { return }
        let text = document.text, language = document.language?.id
        if document.isMarkdown {
            let page = await Task.detached(priority: .userInitiated) { MarkdownPage(text) }.value
            guard !Task.isCancelled else { return }
            markdown = page
            outline = page.outline
        } else {
            let entries = await Task.detached(priority: .userInitiated) { CodeOutline.entries(of: text, language: language) }.value
            guard !Task.isCancelled else { return }
            outline = entries
        }
    }

    // MARK: Üst çubuk

    private var bar: some View {
        HStack(spacing: 4) {
            crumbs
            Spacer(minLength: 6)
            if document.isMarkdown, document.phase == .text {
                Picker("Görünüm", selection: Binding { mode } set: { setMode($0) }) {
                    ForEach(FileDocument.MarkdownMode.allCases.filter { $0 != .split || canSplit }, id: \.self) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                // Seçenek sayısı değişince denetim eski genişliğinde kalıyor; yeniden kurulur.
                .id(canSplit)
            }
            if hasOutline {
                Button {
                    if width >= FilesPane.wideOutline - 231 { model.showsOutline.toggle() } else { showsOutlinePopover.toggle() }
                } label: { Glyph("outline", 14).frame(width: 26, height: 26).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .foregroundStyle(isOutlineColumn || showsOutlinePopover ? Surface.accent : .secondary)
                    .help("Anahat")
                    .accessibilityLabel("Anahat")
                    .popover(isPresented: $showsOutlinePopover, arrowEdge: .bottom) { outlineList.frame(width: 260, height: min(CGFloat(outline.count) * 26 + 20, 420)) }
            }
            menu
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 35)
        .background(Surface.terminal)
    }

    private var crumbs: some View {
        let parts = model.displayPath(document.path).split(separator: "/").map(String.init)
        return HStack(spacing: 5) {
            if parts.count > 1 {
                Text(parts.dropLast().joined(separator: " › ")).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                Text("›").foregroundStyle(.secondary)
            }
            Text(parts.last ?? document.name).lineLimit(1).truncationMode(.middle).layoutPriority(1)
        }
        .font(.callout)
        .help(document.path.abbreviatingHome)
        .accessibilityElement(children: .combine)
    }

    private var menu: some View {
        Menu {
            if document.phase == .text {
                Button("Kaydet") { document.save() }.disabled(!document.isEditable || !document.isDirty)
                Button("Bul ve değiştir…") { document.openFind(replacing: document.isEditable) }
                Button("Satıra git…") { store.quickOpenQuery = ":" }
                Divider()
                Toggle("Uzun satırları kaydır", isOn: $store.preferences.wrapsFileLines)
                Button("Tümünü katla") { document.editor?.foldAll() }
                Button("Tümünü aç") { document.editor?.unfoldAll() }
                Divider()
            }
            if model.status.marks[document.path] != nil {
                Button("Değişikliklerde göster") { store.showChange(model.displayPath(document.path), for: project.id) }
            }
            Button("Ağaçta göster") { model.reveal(document.path) }
            Button("Claude'a dosya yolunu yaz") { store.requestInput("`\(model.displayPath(document.path))` ") }.disabled(store.activeSession == nil)
            Divider()
            Button("Dış editörde aç") { FileLink(path: document.path, line: document.position.line).open(with: store.preferences.editor) }
            FilePathMenu(path: document.path, display: model.displayPath(document.path))
        } label: {
            Image(systemName: "ellipsis").frame(width: 26, height: 26).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .foregroundStyle(.secondary)
        .help("Dosya seçenekleri")
        .accessibilityLabel("Dosya seçenekleri")
    }

    private func setMode(_ mode: FileDocument.MarkdownMode) {
        // Önizlemeden kaynağa geçince aynı yer görünür.
        let line = self.mode == .preview ? previewPosition.flatMap { id in markdown.items.first { $0.id == id }?.line } : document.topLine
        document.markdownMode = mode
        guard let line else { return }
        if mode == .preview {
            previewPosition = markdown.item(at: line)?.id
        } else {
            DispatchQueue.main.async { document.editor?.scroll(toLine: line) }
        }
    }

    // MARK: Uyarılar

    @ViewBuilder private var banner: some View {
        switch document.disk {
        case .changed where !document.showsDiff:
            FileBanner(symbol: "exclamationmark.circle", tint: Surface.waiting, title: String(localized: "Bu dosya diskte değişti"),
                       text: String(localized: "Kaydedilmemiş değişikliklerin burada duruyor; sen seçene kadar hiçbir şey yazılmaz.")) {
                Button("Farkı gör") { document.showsDiff = true }.buttonStyle(.borderedProminent)
                Button("Diskteki hâli al") { document.takeTheirs() }.help("⌘Z ile geri alabilirsin")
                Button("Benimkini kaydet") { document.keepMine() }
            }
        case .deleted:
            FileBanner(symbol: "exclamationmark.circle", tint: Surface.removed, title: String(localized: "Dosya silindi"), text: String(localized: "\(model.displayPath(document.path)) artık diskte yok. Metin bu sekmede duruyor.")) {
                if document.isEditable { Button("Yeniden oluştur") { document.save() }.buttonStyle(.borderedProminent) }
                Button("Sekmeyi kapat") { model.requestClose(document) }
            }
        default:
            switch document.readOnly {
            case .outside:
                FileBanner(symbol: "lock", tint: Surface.muted, title: String(localized: "Proje dışındaki dosya"), text: String(localized: "\(document.path.abbreviatingHome) salt okunur açıldı.")) {
                    Button("Düzenlemeyi aç") { document.allowEditing() }
                }
            case .large:
                FileBanner(symbol: "lock", tint: Surface.muted, title: String(localized: "Büyük dosya: ilk \(TextFile.readLimit / 1_000_000) MB gösteriliyor"),
                           text: String(localized: "\(ByteCountFormatter.string(fromByteCount: Int64(document.byteCount), countStyle: .file)). Renklendirme kapalı ve dosya salt okunur.")) { external }
            case .lossy:
                FileBanner(symbol: "lock", tint: Surface.muted, title: String(localized: "Dosya salt okunur açıldı"), text: String(localized: "Kodlaması tam çözülemedi; kaydedilirse bazı karakterler bozulurdu.")) { external }
            case nil: EmptyView()
            }
        }
        if let notice {
            FileBanner(symbol: "info.circle", tint: Surface.muted, title: notice, text: "") { Button("Tamam") { self.notice = nil } }
        }
    }

    @ViewBuilder private var external: some View {
        Button("Dış editörde aç") { FileLink(path: document.path, line: nil).open(with: store.preferences.editor) }
        Button("Finder'da göster") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: document.path)]) }
    }

    // MARK: İçerik

    @ViewBuilder private var content: some View {
        switch document.phase {
        case .loading: ProgressView().controlSize(.small)
        case .text:
            if document.showsDiff, case .changed(let theirs) = document.disk {
                conflict(theirs)
            } else {
                HStack(spacing: 0) {
                    if mode != .preview { code }
                    if mode == .split { Divider() }
                    if mode != .source { preview }
                }
            }
        case .image: ImageFileView(path: document.path, revision: document.revision)
        case .pdf: PDFFileView(path: document.path, revision: document.revision)
        case .binary(let size):
            message("doc", String(localized: "Bu dosya metin değil"), "\(document.name) · \(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))") {
                Button("Dış uygulamada aç") { NSWorkspace.shared.open(URL(filePath: document.path)) }.buttonStyle(.borderedProminent)
                Button("Finder'da göster") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: document.path)]) }
            }
        case .missing:
            message("questionmark.folder", String(localized: "Dosya bulunamadı"), model.displayPath(document.path)) { Button("Sekmeyi kapat") { model.close(document) } }
        case .unreadable(let reason):
            message("lock", String(localized: "Dosya okunamadı"), reason) { Button("Yeniden dene") { Task { await document.load() } } }
        }
    }

    private func message(_ symbol: String, _ title: String, _ text: String, @ViewBuilder actions: () -> some View) -> some View {
        ContentUnavailableView { Label(title, systemImage: symbol) } description: { Text(text).lineLimit(3).truncationMode(.middle) } actions: { HStack { actions() } }
    }

    @ViewBuilder private var code: some View {
        if let editor = document.editor {
            CodeEditorHost(editor: editor, style: .init(fontSize: store.preferences.fontSize, wraps: store.preferences.wrapsFileLines))
                .overlay(alignment: .topLeading) {
                    if let anchor = document.selection?.anchor, store.activeSession != nil { sendButton.offset(x: anchor.x, y: anchor.y + 5) }
                }
                .popover(item: $hunk, attachmentAnchor: .rect(.rect(CGRect(origin: hunk?.point ?? .zero, size: CGSize(width: 1, height: 1)))), arrowEdge: .bottom) { hunkCard($0.hunk) }
                .clipped()
                .onAppear {
                    editor.onFind = { action in
                        switch action {
                        case .next: document.findNext()
                        case .previous: document.findNext(-1)
                        default: document.openFind()
                        }
                    }
                    editor.onHunk = { hunk, view, rect in
                        let point = editor.view.convert(NSPoint(x: rect.maxX, y: rect.midY), from: view)
                        self.hunk = ShownHunk(hunk: hunk, point: CGPoint(x: point.x, y: point.y))
                    }
                }
        }
    }

    private var sendButton: some View {
        Button {
            guard let text = document.prompt(for: model.displayPath(document.path)) else { return }
            if !store.requestInput(text) { notice = String(localized: "Etkin oturum kapalı; seçim gönderilemedi.") }
        } label: {
            HStack(spacing: 6) {
                Glyph("send", 12)
                Text("Claude'a gönder")
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 10)
            .frame(height: 26)
            .background(Surface.raised, in: .rect(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(Surface.accent.opacity(0.5)) }
            .shadow(color: .black.opacity(0.25), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Surface.accent)
        .help("Dosya yolunu, satırları ve kodu istem satırına yazar; göndermeyi sen yaparsın")
    }

    private func hunkCard(_ hunk: LineHunk) -> some View {
        let old = document.oldLines(of: hunk)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(old.isEmpty ? "Bu satırlar yeni" : "Son commit'te böyleydi").font(.callout.weight(.medium))
                Spacer(minLength: 16)
                if document.isEditable {
                    Button(old.isEmpty ? "Satırları kaldır" : "Eski hâline döndür") {
                        document.revert(hunk)
                        self.hunk = nil
                    }
                    .controlSize(.small)
                }
            }
            .padding(10)
            if !old.isEmpty {
                Divider()
                ScrollView([.horizontal, .vertical]) {
                    Text(SyntaxHighlighter.highlight(old.joined(separator: "\n"), language: document.language?.id))
                        .font(.system(size: store.preferences.fontSize - 1, design: .monospaced)).textSelection(.enabled).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(CGFloat(old.count) * 17 + 24, 260))
                .background(Surface.removed.opacity(0.1))
            }
        }
        .frame(width: 420)
    }

    private func conflict(_ theirs: LoadedText) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 14) {
                Text("− Diskteki hâl").foregroundStyle(Surface.removed)
                Text("+ Seninki").foregroundStyle(Surface.done)
                Spacer()
            }
            .font(.caption.weight(.medium))
            .padding(.horizontal, 14)
            .frame(height: 28)
            DiffPageView(file: ChangedFile(path: document.path, status: "M"), page: .between(LineHunk.lines(theirs.text), LineHunk.lines(document.text), path: document.path),
                         isSplit: false, canSend: false) { LineHunk.lines(document.text) } send: { _ in }
            Divider()
            HStack {
                Button("Dosyaya dön") { document.showsDiff = false }
                Spacer()
                Button("Diskteki hâli al") { document.takeTheirs() }
                Button("Benimkini kaydet") { document.keepMine() }.buttonStyle(.borderedProminent)
            }
            .padding(10)
            .background(Surface.panel)
        }
    }

    // MARK: Önizleme ve anahat

    private var preview: some View {
        MarkdownPreview(page: markdown, folder: (document.path as NSString).deletingLastPathComponent, fontSize: store.preferences.fontSize, position: $previewPosition) { path, _ in
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) else {
                let shown = model.displayPath(URL(filePath: path).standardizedFileURL.path(percentEncoded: false))
                notice = String(localized: "Bağlantının gösterdiği dosya yok: \(shown)")
                return
            }
            if isDirectory.boolValue { return model.reveal(path + "/.") }
            model.open(path, temporary: true, roots: [project.path])
        }
        .onChange(of: document.topLine) { _, line in
            // Yan yana görünümde önizleme kaynağı izler.
            if mode == .split, let id = markdown.item(at: line)?.id, id != previewPosition { previewPosition = id }
        }
    }

    /// Ekranda bulunulan bölümün satırı.
    private var currentLine: Int? {
        let line = mode == .preview ? previewPosition.flatMap { id in markdown.items.first { $0.id == id }?.line } ?? 0 : document.position.line - 1
        return outline.last { $0.line <= line }?.line
    }

    private var outlineList: some View {
        let current = currentLine
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if outline.isEmpty { Text(document.isMarkdown ? "Başlık yok" : "Anahat çıkarılamadı").font(.callout).foregroundStyle(.secondary).padding(10) }
                    ForEach(outline) { entry in
                        Button { go(to: entry) } label: {
                            Text(entry.title).lineLimit(1).truncationMode(.tail)
                                .font(.callout)
                                .fontWeight(entry.level == 0 || entry.line == current ? .medium : .regular)
                                .foregroundStyle(entry.line == current ? AnyShapeStyle(Surface.accent) : entry.kind == .function || entry.level > 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
                                .padding(.leading, CGFloat(entry.level) * 12 + 10)
                                .padding(.trailing, 8)
                                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                                .background(entry.line == current ? Surface.raised : .clear, in: .rect(cornerRadius: 6))
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .help(entry.title)
                        .id(entry.line)
                        .accessibilityAddTraits(entry.line == current ? .isSelected : [])
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 6)
            }
            .onChange(of: current, initial: true) { _, line in if let line { proxy.scrollTo(line) } }
        }
    }

    private func go(to entry: CodeOutline.Entry) {
        showsOutlinePopover = false
        if mode != .source { previewPosition = markdown.item(at: entry.line)?.id }
        if mode != .preview { document.editor?.go(toLine: entry.line + 1) }
    }
}

private struct FileBanner<Actions: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let text: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint).padding(.top, 1)
            VStack(alignment: .leading, spacing: 7) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).fontWeight(.medium)
                    if !text.isEmpty { Text(text).font(.callout).foregroundStyle(.secondary) }
                }
                .accessibilityElement(children: .combine)
                HStack(spacing: 6) { actions }
            }
            Spacer(minLength: 0)
        }
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(tint.opacity(0.13))
        .overlay(alignment: .bottom) { Divider() }
    }
}

private struct FileFindBar: View {
    @Bindable var document: FileDocument
    @FocusState private var focus: Field?
    private enum Field { case query, replacement }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 4) {
                HStack(spacing: 6) {
                    TextField("Bul", text: $document.find.query).textFieldStyle(.plain).focused($focus, equals: .query)
                        .onSubmit { document.findNext(); focus = .query }
                        .onKeyPress(.escape) { document.closeFind(); return .handled }
                    Text(document.find.isInvalid ? "geçersiz ifade" : document.find.query.isEmpty ? "" : document.find.count == 0 ? "yok" : "\((document.find.current ?? 0) + 1) / \(document.find.count)")
                        .font(.caption).monospacedDigit().foregroundStyle(document.find.isInvalid ? Surface.removed : .secondary)
                }
                .modifier(FindField(isFocused: focus == .query))
                SearchToggle(text: "Aa", title: String(localized: "Büyük/küçük harf ayır"), isOn: $document.find.options.matchesCase)
                SearchToggle(text: ".*", title: String(localized: "Düzenli ifade"), isOn: $document.find.options.isRegex)
                button("chevron.up", Shortcuts.shared.titled(String(localized: "Öncekini bul"), .findPrevious)) { document.findNext(-1) }
                button("chevron.down", Shortcuts.shared.titled(String(localized: "Sonrakini bul"), .findNext)) { document.findNext() }
                button("xmark", String(localized: "Aramayı kapat (Esc)")) { document.closeFind() }
            }
            if document.find.showsReplace, document.isEditable {
                HStack(spacing: 6) {
                    TextField("Yerine yaz", text: $document.find.replacement).textFieldStyle(.plain).focused($focus, equals: .replacement)
                        .onSubmit { document.replaceCurrent(); focus = .replacement }
                        .onKeyPress(.escape) { document.closeFind(); return .handled }
                        .modifier(FindField(isFocused: focus == .replacement))
                    Button("Değiştir") { document.replaceCurrent() }
                    Button("Tümünü") { document.replaceEvery() }.help("Hepsini değiştirir; ⌘Z tek seferde geri alır")
                }
                .disabled(document.find.count == 0 && document.find.query.isEmpty)
            }
        }
        .padding(8)
        .background(Surface.panel)
        .overlay(alignment: .bottom) { Divider() }
        .onChange(of: document.find.focusToken, initial: true) { DispatchQueue.main.async { focus = .query } }
        .onChange(of: document.find.query) { document.search() }
        .onChange(of: document.find.options) { document.search() }
    }

    private func button(_ symbol: String, _ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.system(size: 11)).frame(width: 24, height: 24).contentShape(.rect) }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(title)
            .accessibilityLabel(title)
    }
}

private struct FindField: ViewModifier {
    let isFocused: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 9)
            .frame(height: 28)
            .background(Surface.terminal, in: .rect(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(isFocused ? Surface.accent : Surface.line) }
    }
}
