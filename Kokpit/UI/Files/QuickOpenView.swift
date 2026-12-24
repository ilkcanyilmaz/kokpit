import SwiftUI

/// ⌘P: dosyayı adından açar. `ad:42` satırına, yalnızca `:42` açık dosyanın satırına gider.
struct QuickOpenView: View {
    let store: WorkspaceStore
    let files: FilesHub
    let project: Project
    @State private var query = ""
    @State private var paths: [String]?
    @State private var matches: [FileFinder.Match] = []
    @State private var selected = 0
    @FocusState private var isFocused: Bool
    /// Açılırken odak dosyadaydıysa vazgeçince oraya döner.
    @State private var wasInFile = false

    private var model: FilesModel { files.model(for: project, store: store) }
    private var parsed: FileFinder.Query { FileFinder.Query(query) }
    private var isLineOnly: Bool { query.hasPrefix(":") }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.opacity(0.36).ignoresSafeArea().onTapGesture(perform: cancel).accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Glyph("search", 19).foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("Dosya adı…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused($isFocused)
                        .onSubmit { run() }
                        .onKeyPress(.downArrow) { move(1) }
                        .onKeyPress(.upArrow) { move(-1) }
                        .onKeyPress(.escape) { cancel(); return .handled }
                        .onKeyPress(.return, phases: .down) { press in
                            guard press.modifiers.contains(.option) else { return .ignored }
                            run(outside: true)
                            return .handled
                        }
                    if let line = parsed.line { Text("\(line). satıra gider").font(.caption).foregroundStyle(.secondary).fixedSize() }
                }
                .padding(.horizontal, 18)
                .frame(height: 50)
                Divider().padding(.horizontal, 12)
                if isLineOnly {
                    Text(model.active == nil ? "Açık dosya yok" : "\(model.active?.name ?? "") içinde satır numarası yaz").foregroundStyle(.secondary).padding(16).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    list
                }
                Divider().padding(.horizontal, 12)
                HStack(spacing: 16) {
                    Text("↵ aç")
                    Text("⌥↵ dış editörde aç")
                    Text("ad:42 satıra git")
                    Spacer()
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 18)
                .padding(.vertical, 9)
            }
            .frame(maxWidth: 640)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            .padding(.vertical, 30)
            .padding(.horizontal, 16)
        }
        .onAppear {
            query = store.quickOpenQuery ?? ""
            wasInFile = files.focused != nil
            NSApp.keyWindow?.makeFirstResponder(nil)
            DispatchQueue.main.async { isFocused = true }
        }
        .task {
            // Panel hiç açılmadıysa kök, seçili oturumun klasörüne burada geçer.
            model.setRoot(FilesHub.directory(of: project, store: store))
            paths = await FileFinder.files(in: model.root)
        }
        .task(id: "\(query)|\(paths?.count ?? -1)") { await rank() }
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(matches.enumerated()), id: \.element.id) { index, match in
                        Button { selected = index; run() } label: { row(match, isSelected: index == selected) }.buttonStyle(.plain)
                    }
                    if matches.isEmpty { Text(paths == nil ? "Dosyalar okunuyor…" : "Eşleşen dosya yok.").foregroundStyle(.secondary).padding(12) }
                }
                .padding(8)
            }
            .frame(maxHeight: 380)
            .onChange(of: selected) { _, index in if matches.indices.contains(index) { proxy.scrollTo(matches[index].id) } }
        }
    }

    private func row(_ match: FileFinder.Match, isSelected: Bool) -> some View {
        let name = (match.path as NSString).lastPathComponent, folder = (match.path as NSString).deletingLastPathComponent
        let offset = match.path.count - name.count
        var styled = AttributedString(name)
        for hit in match.hits where hit >= offset && hit - offset < name.count {
            let start = styled.index(styled.startIndex, offsetByCharacters: hit - offset)
            styled[start..<styled.index(afterCharacter: start)].foregroundColor = Surface.accent
        }
        return HStack(spacing: 8) {
            FileBadge(name: name)
            Text(styled).fontWeight(.medium).lineLimit(1).layoutPriority(1)
            Text(folder).font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
            Spacer(minLength: 8)
            if model.documents.contains(where: { $0.path == model.root + "/" + match.path }) { Text("açık").font(.caption).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 10)
        .frame(height: 32)
        .background(isSelected ? Surface.accent.opacity(0.16) : .clear, in: .rect(cornerRadius: 8))
        .contentShape(.rect)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func rank() async {
        guard let paths, !isLineOnly else { return }
        let text = parsed.text
        let root = model.root
        if text.isEmpty {
            // Sorgu boşken son açılanlar önce gelir.
            let recent = model.recentPaths.filter { $0.hasPrefix(root + "/") }.map { String($0.dropFirst(root.count + 1)) }
            matches = (recent + paths.filter { !recent.contains($0) }).prefix(40).map { FileFinder.Match(path: $0, score: 0, hits: []) }
        } else {
            let found = await Task.detached(priority: .userInitiated) { FileFinder.rank(text, in: paths) }.value
            guard !Task.isCancelled else { return }
            matches = found
        }
        selected = 0
    }

    private func move(_ delta: Int) -> KeyPress.Result {
        if !matches.isEmpty { selected = min(max(selected + delta, 0), matches.count - 1) }
        return .handled
    }

    private func cancel() {
        store.quickOpenQuery = nil
        returnFocus()
    }

    private func returnFocus() {
        if wasInFile, let active = model.active { active.focus() } else { store.returnFocus() }
    }

    private func run(outside: Bool = false) {
        if isLineOnly {
            store.quickOpenQuery = nil
            guard let line = parsed.line, let active = model.active else { return returnFocus() }
            active.go(to: line)
            active.focus()
            return
        }
        guard matches.indices.contains(selected) else { return }
        let path = model.root + "/" + matches[selected].path
        guard FileManager.default.fileExists(atPath: path) else { return }
        store.quickOpenQuery = nil
        if outside {
            FileLink(path: path, line: parsed.line).open(with: store.preferences.editor)
            returnFocus()
        } else {
            files.open(path, line: parsed.line, in: project, store: store)
        }
    }
}
