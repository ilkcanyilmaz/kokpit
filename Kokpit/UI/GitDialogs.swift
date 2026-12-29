import SwiftUI

/// Nereden istenirse istensin pencerede açılan git pencereleri: push ve engellenen checkout.
struct GitWindows: ViewModifier {
    @Bindable var center: GitCenter

    func body(content: Content) -> some View {
        content
            .sheet(item: $center.pushRequest) { PushSheet(center: center, request: $0) }
            .sheet(item: $center.blockedCheckout) { BlockedCheckoutSheet(center: center, blocked: $0) }
    }
}

/// Git pencerelerinin ortak düzeni: başlık, içerik, altta düğmeler.
private struct GitDialog<Content: View, Buttons: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let buttons: Buttons

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).fixedSize(horizontal: false, vertical: true)
            content
            HStack(spacing: 8) {
                Spacer()
                buttons
            }
            .padding(.top, 4)
        }
        .padding(20)
        .frame(width: 440)
    }
}

/// Yeni dalın adını sorar. Ad kuralları yazarken denetlenir.
struct NewBranchSheet: View {
    let start: GitStart
    let existing: [GitRef]
    /// Claude çalışırken dal açılabilir ama geçilemez.
    let canCheckout: Bool
    let create: (String, Bool) -> Void
    @State private var name = ""
    @State private var checksOut = true
    @Environment(\.dismiss) private var dismiss

    private var problem: String? { name.isEmpty ? nil : GitService.branchNameProblem(name, existing: existing) }

    private var note: String {
        if !canCheckout { return String(localized: "Şu an checkout yapılamıyor (Claude çalışıyor ya da yarım kalan bir işlem var). Branch açılır; sonra geçersin.") }
        return start.isBranch ? String(localized: "İlk push'ta remote'ta aynı adla açılır; \(start.label) branch'ine push edilmez.") : String(localized: "İlk push'ta remote'ta aynı adla açılır.")
    }

    var body: some View {
        GitDialog(title: String(localized: "New Branch from '\(start.label)'")) {
            BranchNameField(title: String(localized: "Branch adı"), name: $name, problem: problem, submit: submit)
            Toggle("Oluşturunca checkout yap", isOn: Binding { checksOut && canCheckout } set: { checksOut = $0 }).disabled(!canCheckout)
            Text(note).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button("Vazgeç", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Create", action: submit).keyboardShortcut(.defaultAction).disabled(name.isEmpty || problem != nil)
        }
    }

    private func submit() {
        guard !name.isEmpty, problem == nil else { return }
        dismiss()
        create(name, checksOut && canCheckout)
    }
}

struct RenameBranchSheet: View {
    let ref: GitRef
    let existing: [GitRef]
    let rename: (String) -> Void
    @State private var name: String
    @Environment(\.dismiss) private var dismiss

    init(ref: GitRef, existing: [GitRef], rename: @escaping (String) -> Void) {
        self.ref = ref
        self.existing = existing
        self.rename = rename
        _name = State(initialValue: ref.name)
    }

    private var problem: String? {
        name.isEmpty || name == ref.name ? nil : GitService.branchNameProblem(name, existing: existing.filter { $0.full != ref.full })
    }

    var body: some View {
        GitDialog(title: String(localized: "Rename '\(ref.name)'")) {
            BranchNameField(title: String(localized: "Yeni ad"), name: $name, problem: problem, submit: submit)
            Text("Yalnızca bu Mac'teki ad değişir; remote'taki branch eski adıyla kalır.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } buttons: {
            Button("Vazgeç", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
            Button("Rename", action: submit).keyboardShortcut(.defaultAction).disabled(name.isEmpty || name == ref.name || problem != nil)
        }
    }

    private func submit() {
        guard !name.isEmpty, name != ref.name, problem == nil else { return }
        dismiss()
        rename(name)
    }
}

private struct BranchNameField: View {
    let title: String
    @Binding var name: String
    let problem: String?
    let submit: () -> Void
    @FocusState private var isFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            TextField(title, text: $name)
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .font(.body.monospaced())
                .focused($isFocused)
                .onSubmit(submit)
            // Yer hep ayrılır; uyarı çıkınca pencere zıplamasın.
            Text(problem ?? " ").font(.caption).foregroundStyle(Surface.removed).lineLimit(2)
        }
        .onAppear { isFocused = true }
    }
}

/// Commit edilmemiş dosyalar checkout'u engelleyince dosyaları listeler ve stash'leyip geçmeyi önerir.
struct BlockedCheckoutSheet: View {
    let center: GitCenter
    let blocked: BlockedCheckout
    @Environment(\.dismiss) private var dismiss

    private var files: [String] { blocked.files + blocked.untracked }

    var body: some View {
        GitDialog(title: String(localized: "Commit edilmemiş \(files.count) dosya checkout'u engelliyor")) {
            Text(blocked.untracked.isEmpty
                ? "\(blocked.target.name) branch'inde bu dosyalar farklı. Stash'leyip geçersen değişikliklerin orada yeniden uygulanır. Conflict çıkarsa stash silinmez."
                : "Git'in izlemediği dosyalar \(blocked.target.name) branch'inde de var ve ezilecekti. Onları commit et, taşı ya da sil; sonra yeniden dene.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(files, id: \.self) { Text($0).lineLimit(1).truncationMode(.head).help($0) }
                }
                .font(.callout.monospaced())
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
            }
            .frame(height: min(CGFloat(files.count) * 21 + 20, 150))
            .background(Surface.terminal, in: .rect(cornerRadius: 7))
        } buttons: {
            if blocked.untracked.isEmpty {
                Button("Vazgeç", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Stash'le ve geç") {
                    let center = center, blocked = blocked
                    dismiss()
                    Task { await center.stashAndCheckout(blocked.target, in: blocked.directory) }
                }
                .keyboardShortcut(.defaultAction)
            } else {
                Button("Tamam") { dismiss() }.keyboardShortcut(.defaultAction)
            }
        }
    }
}

/// Bir dal, tag ya da uzak dal ile çalışma kopyası arasındaki fark: solda dosyalar, sağda seçilen dosya.
struct WorkingTreeDiffSheet: View {
    let ref: GitRef
    let directory: String
    let canSend: Bool
    let send: (String) -> Void
    @State private var files: [ChangedFile]?
    @State private var selected: ChangedFile?
    @State private var page: DiffPage?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(ref.name) ↔ working tree").font(.headline).lineLimit(1).truncationMode(.middle)
                    Text("+ işaretli satırlar working tree'de, − işaretliler \(ref.name) üzerinde.").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                if let files, !files.isEmpty {
                    Text("\(files.count) dosya").foregroundStyle(.secondary)
                    LineCounts(files)
                }
                Button("Kapat") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(12)
            Divider()
            if let files {
                if files.isEmpty {
                    ContentUnavailableView("Fark yok", systemImage: "equal.circle", description: Text("Dosyaların \(ref.name) ile aynı.")).frame(maxHeight: .infinity)
                } else {
                    HStack(spacing: 0) {
                        ScrollView { ChangedFileTree(files: files, selected: selected?.path) { selected = $0 }.padding(.vertical, 6) }.frame(width: 290)
                        Divider()
                        if let selected {
                            DiffPageView(file: selected, page: page, isSplit: false, canSend: canSend) {
                                await GitService.content(of: selected.path, tree: nil, in: directory)
                            } send: { text in
                                dismiss()
                                send(String(localized: "`\(selected.path)` dosyasının \(ref.name) ile farkındaki şu satır hakkında:\n\(text)\n"))
                            }
                        }
                    }
                }
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .frame(width: 1040, height: 640)
        .background(Surface.panel)
        .task {
            let uncommitted = await GitService.countingUntracked(GitService.changes(in: directory).files, in: directory)
            let loaded = await GitService.changes(since: ref.full, uncommitted: uncommitted, in: directory)
            files = loaded
            selected = FileTreeNode.rows(FileTreeNode.build(loaded), closed: []).lazy.compactMap(\.node.file).first
        }
        .task(id: selected?.path) {
            guard let selected else { return }
            let loaded = await ChangesModel.page(path: selected.path, lines: GitService.diff(of: selected, since: ref.full, in: directory))
            if !Task.isCancelled { page = loaded }
        }
    }
}
