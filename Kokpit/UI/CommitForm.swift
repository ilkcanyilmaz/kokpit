import SwiftUI

extension ChangedFile.Change {
    var tint: Color {
        switch self {
        case .added: Surface.done
        case .deleted, .conflicted: Surface.removed
        case .modified, .renamed: Surface.waiting
        }
    }
}

/// Dosya satırı: durum, ad, eklenen ve silinen satır sayısı.
struct ChangedFileLabel: View {
    let file: ChangedFile

    var body: some View {
        HStack(spacing: 8) {
            Text(file.change.title).foregroundStyle(file.change.tint).frame(width: 52, alignment: .leading)
            Text(file.name).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 4)
            HStack(spacing: 6) {
                if let added = file.added, added > 0 { Text("+\(added)").foregroundStyle(Surface.done) }
                if let removed = file.removed, removed > 0 { Text("−\(removed)").foregroundStyle(Surface.removed) }
            }
            .monospacedDigit()
            .fixedSize()
        }
        .font(.callout)
        .contentShape(.rect)
        .help(file.oldPath.map { "\($0) → \(file.path)" } ?? file.path)
    }
}

/// Git alanının sağındaki commit formu: commit edilmemiş dosyalar, ileti ve düğmeler.
struct CommitForm: View {
    let store: WorkspaceStore
    let model: HistoryModel
    let project: Project
    @Binding var message: String
    @Binding var excluded: Set<String>
    let isWorking: Bool
    @State private var confirmsPush = false

    private var chosen: [ChangedFile] { model.uncommitted.filter { !excluded.contains($0.path) } }
    private var text: String { message.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var canCommit: Bool { !chosen.isEmpty && !text.isEmpty && !model.isSwitching && model.conflict == nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(model.uncommitted) { file in
                        HStack(spacing: 8) {
                            Toggle("\(file.name) dosyasını commit'e kat", isOn: Binding { !excluded.contains(file.path) } set: { isOn in
                                if isOn { excluded.remove(file.path) } else { excluded.insert(file.path) }
                            })
                            .toggleStyle(.checkbox)
                            .labelsHidden()
                            Button { store.showChange(file.path, for: project.id) } label: { ChangedFileLabel(file: file) }
                                .buttonStyle(.plain)
                                .accessibilityHint("Farkını yan panelde gösterir")
                        }
                        .frame(height: 26)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.top, 10)
            }
            VStack(alignment: .leading, spacing: 8) {
                TextField("Commit iletisi", text: $message, prompt: Text("Ne değişti?"), axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(2...4)
                    .padding(9)
                    .background(Surface.terminal, in: .rect(cornerRadius: 8))
                    .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
                if model.conflict != nil {
                    Text("Önce çakışmaları çöz.").font(.caption).foregroundStyle(Surface.waiting)
                } else if isWorking {
                    Text("Claude çalışıyor; dosyalar hâlâ değişebilir.").font(.caption).foregroundStyle(Surface.waiting)
                }
                HStack(spacing: 8) {
                    Button { commit(andPush: false) } label: {
                        Text(chosen.count == model.uncommitted.count ? "Commit et" : "\(chosen.count) dosyayı commit et").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { confirmsPush = true } label: { Text("Commit et ve gönder").frame(maxWidth: .infinity) }
                        .disabled(model.headBranch == nil)
                }
                .controlSize(.large)
                .lineLimit(1)
                .disabled(!canCommit)
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
        .confirmationDialog("Commit edilip \(model.headBranch?.name ?? "") dalı uzak depoya gönderilsin mi?", isPresented: $confirmsPush) {
            Button("Commit et ve gönder") { commit(andPush: true) }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Daldaki gönderilmemiş bütün commit'ler gider ve uzak depoda herkese görünür.")
        }
        // Form açıkken dosya listesi güncel kalır.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(4))
                await model.refreshUncommitted()
            }
        }
    }

    private func commit(andPush: Bool) {
        let paths = chosen.map(\.path), text = text
        Task {
            guard await model.commit(paths, message: text, andPush: andPush) else { return }
            message = ""
            excluded = []
        }
    }
}

/// Geçmişte seçilen commit'in tek dosyası; Değişiklikler sekmesinde gösterilir.
struct CommitFilePane: View {
    let store: WorkspaceStore
    let project: Project
    let shown: WorkspaceStore.CommitFile
    @State private var page: DiffPage?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(shown.file.name).font(.title3.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    Text(subtitle).font(.caption).foregroundStyle(Surface.muted).lineLimit(1).truncationMode(.middle)
                }
                .help(shown.file.path)
                Spacer(minLength: 8)
                Button("Çalışma kopyasına dön") { store.showCommitFile(nil, for: project.id) }
                    .help("Commit edilmemiş değişiklikleri gösterir")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            Divider()
            DiffPageView(file: shown.file, page: page, isSplit: false, canSend: store.activeSession != nil) {
                await GitService.content(of: shown.file.path, tree: shown.detail.commit.id, in: shown.directory)
            } send: { text in
                store.requestInput(String(localized: "\(shown.detail.commit.shortID) commit'inde `\(shown.file.path)` dosyasındaki şu satır hakkında:\n\(text)\n"))
            }
        }
        .background(Surface.panel)
        .task(id: "\(shown.directory)|\(shown.detail.commit.id)|\(shown.file.path)") {
            let lines = await GitService.diff(of: shown.file.path, from: shown.detail.base, to: shown.detail.commit.id, in: shown.directory)
            let loaded = await ChangesModel.page(path: shown.file.path, lines: lines)
            if !Task.isCancelled { page = loaded }
        }
    }

    private var subtitle: String {
        String(localized: "commit \(shown.detail.commit.shortID) · \(shown.detail.commit.subject)")
    }
}
