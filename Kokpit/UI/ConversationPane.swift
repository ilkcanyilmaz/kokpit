import SwiftUI

/// Claude sekmesinin konuşması, yerel metin olarak: kayıt dosyasından okunur ve yazıldıkça güncellenir. Terminal altta
/// çalışmayı sürdürür; istem ve tuşlar ona gönderilir.
struct ConversationPane: View {
    let store: WorkspaceStore
    let session: Session
    let isFocused: Bool
    @State private var feed = ChatFeed()
    @State private var prompt: RemotePrompt?
    /// Claude Code'un giriş satırında önerdiği istem; depo ekrandan okuyup saklar.
    private var suggestion: String? { store.suggestions[session.id] }
    @State private var draft = ""
    @FocusState private var draftFocused: Bool

    private var status: SessionStatus { store.status(of: session.id) }
    private var isAsked: Bool { if case .waiting = status { prompt?.options.isEmpty == false } else { false } }
    private var isWorking: Bool { if case .working = status { true } else { false } }

    var body: some View {
        Group {
            Group {
                if feed.state == .ready, !feed.entries.isEmpty {
                    list
                } else if feed.state == .loading {
                    ProgressView()
                } else {
                    ContentUnavailableView {
                        Label { Text("Yeni konuşma") } icon: { Glyph("chat", 36).foregroundStyle(Surface.accent) }
                    } description: {
                        Text("İlk istemi aşağıdan gönder. Giriş ya da onay ekranı varsa terminalde görünür.")
                    } actions: {
                        Button("Terminale geç") { store.setView(.terminal, for: session.id) }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        // İstem kutusu içeriğin üzerinde yüzer; konuşma camın altından kayar.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if case .waiting(let message) = status { waiting(message) }
                Composer(placeholder: isAsked ? String(localized: "Önce yukarıdaki soruyu yanıtla") : String(localized: "Claude’a bir istem yaz…"), suggestion: isAsked ? nil : suggestion, text: $draft, focus: $draftFocused,
                         canSend: (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || suggestion != nil) && store.canPrompt(session.id) && !isAsked,
                         isWorking: isWorking, onSend: send, onStop: { store.sendKey("\u{1B}", to: session.id) })
            }
            .frame(maxWidth: 860)
            .frame(maxWidth: .infinity)
        }
        .background(Surface.terminal)
        .task(id: store.transcriptFile(for: session.id)) { await follow() }
        // Panellerden gönderilen metin bu görünümde taslağa eklenir.
        .onChange(of: store.insertions[session.id], initial: true) {
            guard let text = store.takeInsertion(for: session.id) else { return }
            draft += (draft.isEmpty || draft.hasSuffix("\n") ? "" : "\n") + text
            draftFocused = true
        }
        .onAppear { if isFocused { draftFocused = true } }
        .onChange(of: isFocused) { if isFocused { draftFocused = true } }
    }

    /// Kaydı saniyede bir yoklar: ilk seferde son kısmı, sonra yalnızca eklenen satırları okur. Okuma ana iş parçacığının dışındadır.
    private func follow() async {
        guard let file = store.transcriptFile(for: session.id) else { return }
        var offset: Int?
        while !Task.isCancelled {
            let from = offset
            let tail = await Task.detached { from.map { TranscriptText.appended(file: file, from: $0) } ?? TranscriptText.tail(file: file) }.value
            guard !Task.isCancelled else { return }
            if let tail {
                if from == nil || !tail.items.isEmpty { feed.apply(tail.items, reset: from == nil, truncated: tail.truncated, available: true) }
                offset = tail.offset
            } else {
                // Kayıt yok ya da küçüldü: bir sonraki turda baştan okunur.
                if from != nil || feed.state != .missing { feed.apply([], reset: true, truncated: false, available: false) }
                offset = nil
            }
            let current = PromptReader.current(for: session.id, in: store)
            if current != prompt { prompt = current }
            try? await Task.sleep(for: .seconds(1))
        }
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if feed.truncated {
                    Text("Konuşma uzun: yalnızca son kısmı gösteriliyor.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
                ForEach(feed.entries) { row($0) }
                if isWorking {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Claude çalışıyor…").foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .frame(maxWidth: 820, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity)
        }
        .defaultScrollAnchor(.bottom)
    }

    @ViewBuilder
    private func row(_ entry: ChatFeed.Entry) -> some View {
        switch entry.role {
        case .user:
            Text(entry.raw)
                .textSelection(.enabled)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Surface.accent.opacity(0.13), in: .rect(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 80)
                .accessibilityLabel("Sen: \(entry.raw)")
        case .tool:
            ToolRow(entry: entry)
        case .assistant:
            MarkdownView(blocks: entry.blocks)
        case .summary:
            DisclosureGroup("Önceki konuşmanın özeti") { MarkdownView(blocks: entry.blocks) }
                .foregroundStyle(.secondary)
        case .result:
            EmptyView()
        }
    }

    private func waiting(_ message: String?) -> some View {
        QuestionCard(prompt: prompt, message: message) { option in
            guard let prompt else { return }
            Task { if await !store.choose(option.key, of: prompt, in: session.id) { store.setView(.terminal, for: session.id) } }
        } onCustom: { key in
            // Yazı satırı Claude Code'un kendi ekranındadır; seçilip oraya geçilir.
            if prompt?.selected != key { store.sendKey(key, to: session.id) }
            store.setView(.terminal, for: session.id)
        } onAccept: { isPermission in
            if isPermission { store.answer(session.id, allow: true) } else { store.sendKey("\r", to: session.id) }
        } onCancel: {
            store.sendKey("\u{1B}", to: session.id)
        } onTerminal: {
            store.setView(.terminal, for: session.id)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    private func send() {
        // Kutu boşsa önerilen istem gönderilir.
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? suggestion ?? "" : draft
        guard !text.isEmpty, store.isRunning(session.id) else { return }
        // Claude soru soruyorsa istem gitmez; yazılan kutuda kalır, yukarıdaki soru yanıtlanır.
        if store.sendPrompt(text, to: session.id) { draft = "" } else { NSSound.beep() }
    }
}
