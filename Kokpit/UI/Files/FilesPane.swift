import PDFKit
import SwiftUI

/// Yan paneldeki Dosyalar sekmesi: ağaç, dosya sekmeleri, editör, Markdown önizlemesi ve anahat.
struct FilesPane: View {
    @Bindable var store: WorkspaceStore
    @Bindable var model: FilesModel
    let project: Project
    let directory: String
    @State private var width: CGFloat = 480

    /// Bu genişlikten sonra ağaç yanda sabit durur; darda düğmeyle editörün üstüne açılır.
    static let wideTree: CGFloat = 560
    static let wideOutline: CGFloat = 900

    private var isWide: Bool { width >= Self.wideTree }
    private var showsTree: Bool { model.showsTree ?? (isWide || model.active == nil) }

    var body: some View {
        VStack(spacing: 0) {
            FileTabs(model: model, showsTree: showsTree) { model.showsTree = !showsTree }
            Divider()
            HStack(spacing: 0) {
                if showsTree, isWide {
                    sidebar.frame(width: model.isSearching ? 300 : 230)
                    Divider()
                }
                ZStack(alignment: .leading) {
                    page.frame(maxWidth: .infinity, maxHeight: .infinity)
                    if showsTree, !isWide {
                        Color.black.opacity(0.35).contentShape(.rect).onTapGesture { if model.active != nil { model.showsTree = false } }.accessibilityHidden(true)
                        HStack(spacing: 0) {
                            sidebar
                            Divider()
                        }
                        .frame(width: model.active == nil ? width : min(280, width - 60))
                        .background(Surface.panel)
                    }
                }
            }
            if let document = model.active { FileStatusBar(document: document, wraps: store.preferences.wrapsFileLines) }
        }
        .background(Surface.panel)
        .background(FilesAnchor(model: model))
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onChange(of: directory, initial: true) { model.setRoot(directory) }
        .task(id: directory) {
            if let active = model.active { model.select(active) }
            await model.watch()
        }
        .alert("\(model.pendingClose?.name ?? "") kaydedilsin mi?", isPresented: Binding { model.pendingClose != nil } set: { if !$0 { model.pendingClose = nil } }, presenting: model.pendingClose) { document in
            Button("Kaydet") { if document.save() { model.close(document) } }
            Button("Kaydetme", role: .destructive) { document.discard(); model.close(document) }
            Button("Vazgeç", role: .cancel) {}
        } message: { _ in
            Text("Kaydetmezsen bu sekmedeki değişikliklerin silinir.")
        }
    }

    @ViewBuilder private var sidebar: some View {
        if model.isSearching {
            ProjectSearchView(model: model) { path, line in
                model.open(model.root + "/" + path, line: line, temporary: true, roots: [project.path])
            }
        } else {
            FileTreeView(store: store, model: model, project: project) { if !isWide { model.showsTree = false } }
        }
    }

    @ViewBuilder private var page: some View {
        if let document = model.active {
            FileDocumentView(store: store, model: model, document: document, project: project, width: width - (showsTree && isWide ? 231 : 0))
                .id(document.path)
        } else {
            empty
        }
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Glyph("files", 30).foregroundStyle(Surface.accent)
            Text("Dosya seç").font(.title3.weight(.semibold))
            Text("Ağaçtan seç, adını yazarak aç ya da terminaldeki bir dosya yoluna ⌘ ile tıkla.")
                .foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 320)
            HStack(spacing: 8) {
                Button(Shortcuts.shared.spaced(String(localized: "Hızlı aç"), .openFile)) { store.quickOpenQuery = "" }.buttonStyle(.borderedProminent)
                Button(Shortcuts.shared.spaced(String(localized: "Projede ara"), .searchProject)) { model.beginSearch() }
            }
            .controlSize(.large)
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Surface.terminal)
    }
}

/// Panelin pencere içindeki yeri; menü komutları odağın burada olup olmadığına bakar.
private struct FilesAnchor: NSViewRepresentable {
    let model: FilesModel

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ view: NSView, context: Context) {
        if model.anchor !== view { model.anchor = view }
    }
}

// MARK: Sekmeler

/// Dosya türünü gösteren kısa ad.
struct FileBadge: View {
    let name: String

    var body: some View {
        let language = CodeLanguage.of(file: name)
        Group {
            if let language {
                Text(language.badge).font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(Self.color(language.id))
            } else if ["png", "jpg", "jpeg", "gif", "webp", "heic", "ico", "icns", "tiff", "bmp"].contains((name as NSString).pathExtension.lowercased()) {
                Image(systemName: "photo").font(.system(size: 10)).foregroundStyle(Surface.done)
            } else {
                Image(systemName: "doc").font(.system(size: 10)).foregroundStyle(.secondary)
            }
        }
        .frame(width: 20)
        .accessibilityHidden(true)
    }

    private static func color(_ id: String) -> Color {
        switch id {
        case "ts", "tsx", "python", "go", "c", "cpp", "dart", "proto": Surface.working
        case "js", "jsx", "json", "html", "xml", "swift", "rust", "java": Surface.waiting
        case "css", "scss", "kotlin", "php", "cs", "elixir": Surface.accountColor("purple")
        case "ruby", "scala", "graphql", "terraform": Surface.accountColor("pink")
        case "markdown", "vue", "bash", "svelte", "make", "dockerfile", "sql": Surface.accent
        default: Surface.muted
        }
    }
}

private struct FileTabs: View {
    let model: FilesModel
    let showsTree: Bool
    let toggleTree: () -> Void
    @State private var hovered: String?

    var body: some View {
        HStack(spacing: 0) {
            Button(action: toggleTree) {
                Glyph("folder", 15)
                    .frame(width: 28, height: 26)
                    .background(showsTree ? Surface.raised : .clear, in: .rect(cornerRadius: 6))
                    .foregroundStyle(showsTree ? Surface.accent : Color.secondary)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 4)
            .help(showsTree ? "Dosya ağacını gizle" : "Dosya ağacını göster")
            .accessibilityLabel("Dosya ağacı")
            Divider()
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 0) {
                        ForEach(model.documents) { document in tab(document).id(document.path) }
                    }
                }
                .onChange(of: model.activePath, initial: true) { _, path in if let path { proxy.scrollTo(path) } }
            }
        }
        .frame(height: 35)
    }

    private func tab(_ document: FileDocument) -> some View {
        let isActive = document.path == model.activePath, title = model.title(of: document)
        return HStack(spacing: 5) {
            Button { model.select(document) } label: {
                HStack(spacing: 4) {
                    FileBadge(name: document.name)
                    Text(title).italic(document.isTemporary).lineLimit(1)
                        .strikethrough(document.disk == .deleted || document.phase == .missing)
                    if document.readOnly != nil { Image(systemName: "lock.fill").font(.system(size: 8)).foregroundStyle(.secondary).accessibilityLabel("salt okunur") }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture(count: 2).onEnded { model.keep(document) })
            .accessibilityAddTraits(isActive ? .isSelected : [])
            Button { model.requestClose(document) } label: {
                Group {
                    if document.isDirty, hovered != document.path {
                        Circle().fill(Surface.waiting).frame(width: 7, height: 7)
                    } else {
                        Glyph("close", 9).opacity(isActive || hovered == document.path ? 1 : 0)
                    }
                }
                .frame(width: 16, height: 18)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel("\(title) dosyasını kapat")
            .accessibilityValue(document.isDirty ? "kaydedilmedi" : "")
        }
        .font(.callout)
        .foregroundStyle(isActive ? .primary : .secondary)
        .padding(.leading, 7)
        .padding(.trailing, 6)
        .frame(height: 35)
        .background(isActive ? Surface.terminal : Color.primary.opacity(hovered == document.path ? 0.05 : 0))
        .overlay(alignment: .top) { if isActive { Rectangle().fill(Surface.accent).frame(height: 2) } }
        .overlay(alignment: .trailing) { Rectangle().fill(Surface.line).frame(width: 1) }
        .onHover { hovered = $0 ? document.path : (hovered == document.path ? nil : hovered) }
        .help(document.path.abbreviatingHome)
        .contextMenu {
            Button("Kapat") { model.requestClose(document) }
            Button("Ötekileri kapat") { model.closeOthers(than: document) }.disabled(model.documents.count < 2)
            Divider()
            Button("Ağaçta göster") { model.reveal(document.path) }
            FilePathMenu(path: document.path, display: model.displayPath(document.path))
        }
    }
}

/// Dosyanın dışarıda açılması ve yolunun kopyalanması; sekme, ağaç ve ⋯ menüsünde ortak.
struct FilePathMenu: View {
    let path: String
    let display: String

    var body: some View {
        Button("Finder'da göster") { NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: path)]) }
        Button("Dosya yolunu kopyala") {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(display, forType: .string)
        }
    }
}

// MARK: Ağaç

private struct FileTreeView: View {
    let store: WorkspaceStore
    let model: FilesModel
    let project: Project
    let onOpen: () -> Void
    @State private var hovered: String?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                Text((model.root as NSString).lastPathComponent).font(.caption.weight(.semibold)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).help(model.root.abbreviatingHome)
                Spacer(minLength: 4)
                Button { model.beginSearch() } label: { Glyph("search", 13).frame(width: 24, height: 24).contentShape(.rect) }
                    .help(Shortcuts.shared.titled(String(localized: "Projede ara"), .searchProject)).accessibilityLabel("Projede ara")
                Button { model.collapseAll() } label: { Image(systemName: "arrow.down.right.and.arrow.up.left").font(.system(size: 10)).frame(width: 24, height: 24).contentShape(.rect) }
                    .help("Klasörleri kapat").accessibilityLabel("Klasörleri kapat")
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: 34)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(model.rows) { row($0) }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 10)
                }
                .onChange(of: model.activePath) { _, path in if let path, model.rows.contains(where: { $0.path == path }) { proxy.scrollTo(path) } }
            }
        }
        .task(id: model.root) { await model.refreshTree() }
        .onChange(of: model.expanded) { Task { await model.refreshTree() } }
    }

    private func row(_ node: FileNode) -> some View {
        let isActive = node.path == model.activePath
        let isIgnored = model.status.isIgnored(node.path)
        let mark = model.status.marks[node.path]
        return Button { open(node) } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).rotationEffect(.degrees(model.expanded.contains(node.path) ? 90 : 0))
                    .foregroundStyle(.secondary).opacity(node.isDirectory ? 1 : 0).frame(width: 10)
                if node.isDirectory { Glyph("folder", 14).foregroundStyle(isIgnored ? Surface.muted : Surface.accent).frame(width: 20) } else { FileBadge(name: node.name) }
                Text(node.name).lineLimit(1).truncationMode(.middle).italic(isIgnored).foregroundStyle(isIgnored ? AnyShapeStyle(.secondary) : color(mark))
                Spacer(minLength: 4)
                if let mark {
                    Text(mark == .added ? "A" : "M").font(.system(size: 9, weight: .bold, design: .monospaced)).foregroundStyle(color(mark)).accessibilityLabel(mark == .added ? "yeni" : "değişti")
                } else if node.isDirectory, model.status.changedFolders.contains(node.path) {
                    Circle().fill(Surface.working).frame(width: 5, height: 5).accessibilityLabel("içinde değişen dosya var")
                }
            }
            .font(.callout)
            .padding(.leading, CGFloat(node.depth) * 13 + 4)
            .padding(.trailing, 8)
            .frame(height: 26)
            .background(isActive ? Color.primary.opacity(0.1) : Color.primary.opacity(hovered == node.path ? 0.05 : 0), in: .rect(cornerRadius: 6))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .simultaneousGesture(TapGesture(count: 2).onEnded { if !node.isDirectory { open(node, keeps: true) } })
        .onHover { hovered = $0 ? node.path : (hovered == node.path ? nil : hovered) }
        .help(model.displayPath(node.path))
        .accessibilityValue(node.isDirectory ? (model.expanded.contains(node.path) ? "açık" : "kapalı") : "")
        .contextMenu {
            if !node.isDirectory {
                Button("Aç") { open(node, keeps: true) }
                Button("Dış editörde aç") { FileLink(path: node.path, line: nil).open(with: store.preferences.editor) }
            }
            Button("Claude'a yolunu yaz") { store.requestInput("`\(model.displayPath(node.path))` ") }.disabled(store.activeSession == nil)
            Divider()
            FilePathMenu(path: node.path, display: model.displayPath(node.path))
        }
    }

    private func color(_ mark: FileStatus.Mark?) -> AnyShapeStyle {
        switch mark {
        case .added: AnyShapeStyle(Surface.done)
        case .modified, .deleted: AnyShapeStyle(Surface.working)
        case nil: AnyShapeStyle(.primary)
        }
    }

    private func open(_ node: FileNode, keeps: Bool = false) {
        if node.isDirectory { return model.toggle(node.path) }
        let document = model.open(node.path, temporary: !keeps, focuses: keeps, roots: [project.path])
        if keeps { model.keep(document) }
        onOpen()
    }
}

// MARK: Projede ara

private struct ProjectSearchView: View {
    @Bindable var model: FilesModel
    let open: (String, Int) -> Void
    @State private var result = ProjectSearch.Result()
    @State private var isRunning = false
    @State private var closed: Set<String> = []
    @FocusState private var isFocused: Bool

    private struct Row: Identifiable {
        var path: String
        var hit: ProjectSearch.Hit
        var id: String { "\(path):\(hit.line)" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Projede ara").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Spacer()
                PanelCloseButton(title: String(localized: "Aramayı kapat")) { model.isSearching = false }
            }
            .padding(.leading, 12)
            .padding(.trailing, 6)
            .frame(height: 34)
            HStack(spacing: 4) {
                TextField("Aranacak metin", text: $model.searchQuery).textFieldStyle(.plain).focused($isFocused)
                    .onKeyPress(.escape) { model.isSearching = false; return .handled }
                SearchToggle(text: "Aa", title: String(localized: "Büyük/küçük harf ayır"), isOn: $model.searchOptions.matchesCase)
                SearchToggle(text: ".*", title: String(localized: "Düzenli ifade"), isOn: $model.searchOptions.isRegex)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(Surface.terminal, in: .rect(cornerRadius: 7))
            .overlay { RoundedRectangle(cornerRadius: 7).strokeBorder(isFocused ? Surface.accent : Surface.line) }
            .padding(.horizontal, 8)
            Text(summary).font(.caption).foregroundStyle(result.error == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(Surface.removed)).padding(.horizontal, 12).padding(.vertical, 8)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(result.files) { file in
                        header(file)
                        if !closed.contains(file.path) {
                            // Satır numarası dosyalar arasında yinelenir; kimliğe dosya da girer.
                            ForEach(file.hits.map { Row(path: file.path, hit: $0) }) { row in
                                let hit = row.hit
                                Button { open(file.path, hit.line) } label: { line(hit) }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding(.bottom, 10)
            }
        }
        .onChange(of: model.searchFocus, initial: true) { DispatchQueue.main.async { isFocused = true } }
        .task(id: "\(model.searchQuery)|\(model.searchOptions)|\(model.root)") {
            guard !model.searchQuery.isEmpty else { result = .init(); return }
            try? await Task.sleep(for: .milliseconds(200))
            guard !Task.isCancelled else { return }
            isRunning = true
            let found = await ProjectSearch.run(model.searchQuery, options: model.searchOptions, in: model.root)
            guard !Task.isCancelled else { return }
            isRunning = false
            result = found
            closed = []
        }
    }

    private var summary: String {
        if let error = result.error { return error }
        if model.searchQuery.isEmpty { return String(localized: "Yok sayılan dosyalarda aranmaz.") }
        if result.files.isEmpty { return isRunning ? String(localized: "Aranıyor…") : String(localized: "Sonuç yok.") }
        return result.isCut
            ? String(localized: "\(result.files.count) dosyada ilk \(result.count) sonuç")
            : String(localized: "\(result.files.count) dosyada \(result.count) sonuç")
    }

    private func header(_ file: ProjectSearch.FileHits) -> some View {
        Button { if closed.contains(file.path) { closed.remove(file.path) } else { closed.insert(file.path) } } label: {
            HStack(spacing: 4) {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).rotationEffect(.degrees(closed.contains(file.path) ? 0 : 90)).foregroundStyle(.secondary).frame(width: 10)
                FileBadge(name: file.path)
                Text((file.path as NSString).lastPathComponent).fontWeight(.medium).lineLimit(1).layoutPriority(1)
                Text((file.path as NSString).deletingLastPathComponent).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 4)
                Text("\(file.hits.count)").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            }
            .font(.callout)
            .padding(.horizontal, 10)
            .frame(height: 26)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func line(_ hit: ProjectSearch.Hit) -> some View {
        let text = hit.text.trimmingCharacters(in: .whitespaces)
        var styled = AttributedString(text)
        for range in TextSearch.ranges(of: model.searchQuery, in: text, options: model.searchOptions) ?? [] {
            if let found = Range(range, in: text), let part = Range(found, in: styled) { styled[part].backgroundColor = Surface.waiting.opacity(0.35) }
        }
        return HStack(spacing: 8) {
            Text("\(hit.line)").foregroundStyle(.secondary).monospacedDigit().frame(width: 38, alignment: .trailing)
            Text(styled).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.trailing, 8)
        .frame(height: 22)
        .contentShape(.rect)
        .help(text)
    }
}

struct SearchToggle: View {
    let text: String
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Button { isOn.toggle() } label: {
            Text(text).font(.system(size: 11, weight: .medium, design: .monospaced)).frame(width: 24, height: 22)
                .background(isOn ? Surface.accent.opacity(0.18) : .clear, in: .rect(cornerRadius: 5))
                .foregroundStyle(isOn ? Surface.accent : .secondary)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: Durum çubuğu

private struct FileStatusBar: View {
    let document: FileDocument
    let wraps: Bool

    var body: some View {
        HStack(spacing: 12) {
            switch document.phase {
            case .text:
                if document.readOnly != nil { Text("Salt okunur") }
                Text("Satır \(document.position.line), sütun \(document.position.column)").monospacedDigit()
                if document.isDirty {
                    HStack(spacing: 5) {
                        Circle().fill(Surface.waiting).frame(width: 6, height: 6)
                        Text(verbatim: Shortcuts.shared.label(for: .save).map { String(localized: "Kaydedilmedi") + " · " + $0 } ?? String(localized: "Kaydedilmedi"))
                    }
                    .foregroundStyle(Surface.waiting)
                }
                if let failure = document.failure { Text(failure).foregroundStyle(Surface.removed).lineLimit(1).help(failure) }
            case .image, .pdf, .binary: Text(ByteCountFormatter.string(fromByteCount: Int64(document.byteCount), countStyle: .file))
            default: EmptyView()
            }
            Spacer(minLength: 0)
            if document.phase == .text {
                Text((document.language ?? .plain).label)
                Text(document.format.encoding.label)
                Text(document.format.lineEnding.label)
            }
        }
        .lineLimit(1)
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .frame(height: 27)
        .background(Surface.panel)
        .overlay(alignment: .top) { Divider() }
    }
}

// MARK: Görsel ve PDF

struct ImageFileView: View {
    let path: String
    let revision: Int
    @State private var image: NSImage?
    @State private var isActual = false
    @State private var didFail = false

    var body: some View {
        Group {
            if let image {
                GeometryReader { area in
                    let pixels = image.representations.map { CGSize(width: $0.pixelsWide, height: $0.pixelsHigh) }.max { $0.width < $1.width } ?? image.size
                    // Küçük görsel büyütülmez; büyük görsel sığdırılır.
                    let fit = min(1, (area.size.width - 40) / max(pixels.width, 1), (area.size.height - 40) / max(pixels.height, 1))
                    let scale = isActual ? 1 : max(fit, 0.01)
                    ScrollView([.horizontal, .vertical]) {
                        Image(nsImage: image).resizable().interpolation(.high).frame(width: pixels.width * scale, height: pixels.height * scale)
                            .padding(20)
                            .frame(minWidth: area.size.width, minHeight: area.size.height)
                    }
                    .overlay(alignment: .topTrailing) {
                        HStack(spacing: 8) {
                            Text("\(Int(pixels.width)) × \(Int(pixels.height)) · %\(Int((scale * 100).rounded()))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            if fit < 1 { Button(isActual ? "Sığdır" : "Gerçek boyut") { isActual.toggle() }.controlSize(.small) }
                        }
                        .padding(8)
                        .background(Surface.raised.opacity(0.9), in: .rect(cornerRadius: 8))
                        .padding(10)
                    }
                }
            } else if didFail {
                ContentUnavailableView("Görsel açılamadı", systemImage: "photo.badge.exclamationmark")
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: "\(path)|\(revision)") {
            let path = path
            let data = await Task.detached { try? Data(contentsOf: URL(filePath: path)) }.value
            image = data.flatMap(NSImage.init(data:))
            didFail = image == nil
        }
    }
}

struct PDFFileView: NSViewRepresentable {
    let path: String
    let revision: Int

    final class Coordinator { var shown = "" }
    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        return view
    }

    func updateNSView(_ view: PDFView, context: Context) {
        let key = "\(path)|\(revision)"
        guard context.coordinator.shown != key else { return }
        context.coordinator.shown = key
        view.document = PDFDocument(url: URL(filePath: path))
    }
}
