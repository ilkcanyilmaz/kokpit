import SwiftUI

/// Bir sekme: Mac'teki terminalin canlı görüntüsü, altında istem kutusu ve sık kullanılan tuşlar.
struct SessionView: View {
    let client: RemoteClient
    let sessionID: UUID
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var showsQuestion = false
    @State private var draft = ""
    @State private var confirmsClose = false
    @State private var accountChange: AccountChange?
    @State private var terminal = TerminalHandle()
    @State private var reader: ReaderRequest?
    @FocusState private var draftFocused: Bool
    @AppStorage("fitsMac") private var fitsMac = true
    /// Claude sekmelerinde açılan görünüm: `chat` (konuşma) ya da `terminal`.
    @AppStorage("claudeView") private var claudeView = "chat"
    @Environment(\.dismiss) private var dismiss

    private var session: RemoteSession? { client.snapshot.session(sessionID) }
    private var project: RemoteProject? { client.snapshot.projects.first { $0.sessions.contains { $0.id == sessionID } } }
    private var versions: [String] { client.snapshot.modelVersions ?? [] }
    private var showsChat: Bool { session?.isClaude == true && claudeView == "chat" }

    private var connected: Bool { client.phase == .connected }
    private var waiting: Bool { session?.status == .waiting && session?.isClaude == true && session?.isRunning == true }

    var body: some View {
        Group {
            if showsChat {
                ConversationView(client: client, sessionID: sessionID, isWorking: session?.status == .working) { showsQuestion = false; claudeView = "terminal" }
            } else {
                RemoteTerminal.make(client: client, sessionID: sessionID, fitsMac: fitsMac, handle: terminal)
                    .padding(.horizontal, 6)
            }
        }
        .background(Surface.terminal)
        .safeAreaInset(edge: .top, spacing: 0) {
            if !connected {
                Label("Bağlantı kesildi · Gönderim duraklatıldı", systemImage: "wifi.exclamationmark")
                    .font(.footnote).foregroundStyle(Surface.waiting)
                    .padding(8).frame(maxWidth: .infinity).background(Surface.panel)
            } else if let session, session.isClaude, height != .compact {
                HStack {
                    Text(session.title).font(.subheadline.weight(.semibold)).lineLimit(typeSize.isAccessibilitySize ? 2 : 1)
                    Spacer()
                    Text(session.statusLabel).font(.caption.weight(.medium)).foregroundStyle(session.statusColor)
                }
                .padding(.horizontal, 16).padding(.vertical, 8).background(Surface.panel)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if connected, let target = client.snapshot.account(session?.pendingAccountID) {
                HStack {
                    Label("Tur bitince \(target.name) hesabına geçecek", systemImage: "arrow.triangle.2.circlepath")
                        .foregroundStyle(Surface.accountColor(target.tint))
                    Spacer()
                    Button("Vazgeç") { client.send(.cancelAccountSwitch(session: sessionID)) }
                        .frame(minHeight: 44)
                }
                .font(.footnote).padding(.horizontal, 16).background(Surface.panel)
            }
        }
        .accountChangeAlert($accountChange, client: client)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 0) {
                if waiting && !(height == .compact && draftFocused) {
                    Button { draftFocused = false; showsQuestion = true } label: {
                        HStack {
                            Glyph("waiting", 20)
                            Text("Soruyu görüntüle").font(.subheadline.bold())
                            Spacer()
                            Image(systemName: "chevron.up")
                        }
                        .foregroundStyle(Surface.waiting)
                        .padding(.horizontal, 16).frame(minHeight: 44).contentShape(Rectangle())
                    }
                    .disabled(!connected)
                }
                if !showsChat && (height != .compact || !draftFocused) { keyRow }
                Composer(placeholder: session?.blocksPrompt == true ? String(localized: "Önce soruyu yanıtla") : session?.isClaude == true ? String(localized: "İstem yaz") : String(localized: "Komut yaz"), suggestion: session?.suggestion, text: $draft, focus: $draftFocused,
                         canSend: session?.blocksPrompt != true && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || session?.suggestion != nil) && session?.isRunning == true && client.phase == .connected,
                         isWorking: connected && showsChat && session?.status == .working,
                         onSend: {
                             // Kutu boşsa önerilen istem gönderilir.
                             let text = draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? session?.suggestion ?? "" : draft
                             // Bağlantı o anda koptuysa yazılan kaybolmaz.
                             if client.send(.prompt(session: sessionID, text: text)) { draft = "" }
                         },
                         onStop: { sendKey("\u{1B}") })
                    .autocorrectionDisabled(session?.isClaude != true)
                    .textInputAutocapitalization(session?.isClaude == true ? .sentences : .never)
            }
            .background(Surface.panel)
        }
        .sheet(isPresented: $showsQuestion) {
            if let session {
                NavigationStack {
                    ScrollView { waitingBanner(session).disabled(!connected || !waiting) }
                        .background(Surface.panel)
                        .navigationTitle(session.title).navigationBarTitleDisplayMode(.inline)
                        .toolbar { Button("Gizle") { showsQuestion = false } }
                }
                .presentationDetents(typeSize.isAccessibilitySize ? [.large] : [.fraction(0.65), .large])
                .presentationDragIndicator(.visible)
            }
        }
        .onChange(of: waiting, initial: true) {
            showsQuestion = waiting && connected && showsChat
            if showsQuestion { draftFocused = false }
        }
        .onChange(of: connected) {
            if !connected { showsQuestion = false }
        }
        .navigationTitle(session?.title ?? String(localized: "Sekme"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if draftFocused {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Klavyeyi gizle", systemImage: "keyboard.chevron.compact.down") { draftFocused = false }
                }
            }
            if session?.isClaude == true {
                ToolbarItem(placement: .principal) {
                    Picker("Görünüm", selection: $claudeView) {
                        Text("Konuşma").tag("chat")
                        Text("Terminal").tag("terminal")
                    }
                    .pickerStyle(.segmented)
                    .frame(maxWidth: draftFocused ? 165 : 205)
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let session, session.isClaude {
                        Picker("Model", selection: Binding { ModelName.selection(session.model, aliases: client.snapshot.models, versions: versions) ?? "" } set: { client.send(.setModel(session: sessionID, model: $0)) }) {
                            ForEach(ModelName.families(aliases: client.snapshot.models, versions: versions), id: \.alias) { family in
                                Section {
                                    if family.versions.isEmpty {
                                        Text(ModelName.label(family.alias)).tag(family.alias)
                                    } else {
                                        Text("\(ModelName.label(family.alias)) (en yeni)").tag(family.alias)
                                        ForEach(family.versions, id: \.self) { Text(ModelName.label($0)).tag($0) }
                                    }
                                }
                            }
                        }
                        .pickerStyle(.menu)
                        .disabled(!connected || !session.acceptsCommands)
                        Picker("Efor", selection: Binding { session.effort ?? "" } set: { client.send(.setEffort(session: sessionID, effort: $0)) }) {
                            ForEach(client.snapshot.efforts, id: \.self) { Text($0).tag($0) }
                        }
                        .pickerStyle(.menu)
                        .disabled(!connected || !session.acceptsCommands)
                        if client.canSwitchAccounts, let project {
                            Menu {
                                AccountButtons(client: client, project: project, change: $accountChange)
                            } label: {
                                Text("Projenin hesabı")
                                if let account = client.snapshot.account(project.accountID) { Text(account.name) }
                            }
                            .disabled(!connected)
                        }
                        Divider()
                    }
                    if !showsChat {
                        Button("Çıktıyı metin olarak aç", systemImage: "doc.plaintext") { openReader() }
                        Toggle("Mac'teki sekmeyi telefona sığdır", systemImage: "arrow.down.right.and.arrow.up.left", isOn: $fitsMac)
                    }
                    Button("Mac'te bu sekmeyi öne getir", systemImage: "macbook") { client.send(.selectSession(session: sessionID)) }
                        .disabled(!connected)
                    Button("Sekmeyi kapat…", systemImage: "xmark", role: .destructive) { confirmsClose = true }
                        .disabled(!connected)
                } label: {
                    Image(systemName: "ellipsis")
                }
                .accessibilityLabel("Sekme seçenekleri")
            }
        }
        .confirmationDialog("Sekme kapatılsın mı?", isPresented: $confirmsClose, titleVisibility: .visible) {
            Button("Kapat", role: .destructive) {
                if client.send(.closeSession(session: sessionID)) { dismiss() }
            }
            Button("Vazgeç", role: .cancel) {}
        } message: {
            Text("Mac'teki sekme kapanır ve içinde çalışan süreç sonlanır.")
        }
        .sheet(item: $reader) { ReaderView(title: session?.title ?? String(localized: "Çıktı"), load: $0.load) }
        .alert("Kokpit", isPresented: Binding { client.notice != nil } set: { if !$0 { client.notice = nil } }) {
            Button("Tamam") { client.notice = nil }
        } message: {
            Text(client.notice ?? "")
        }
        .onChange(of: session == nil) {
            // Sekme Mac'te kapandıysa bu ekranın gösterecek bir şeyi kalmaz.
            if session == nil, client.phase == .connected { dismiss() }
        }
    }

    /// Claude sekmesinde konuşmanın tamamı Mac'teki kayıttan gelir: tam ekran kipinde terminalde yalnızca görünen ekran
    /// vardır. Kabuk sekmesinde ve Mac yanıt vermezse terminaldeki metin gösterilir.
    private func openReader() {
        let client = client, sessionID = sessionID, terminal = terminal
        let isClaude = session?.isClaude == true
        reader = ReaderRequest {
            guard isClaude else { return ReaderContent(text: terminal.text) }
            guard let transcript = await client.transcript(of: sessionID) else {
                return ReaderContent(text: terminal.text, note: String(localized: "Konuşma Mac'ten alınamadı; yalnızca terminalde görünen metin gösteriliyor. Mac'teki Kokpit güncel mi?"))
            }
            return ReaderContent(text: transcript.text, note: transcript.truncated ? String(localized: "Konuşma uzun: yalnızca son kısmı gösteriliyor.") : nil)
        }
    }

    /// Bekleyen soru. Mac okuyabildiyse seçenekleriyle; okuyamadıysa genel düğmelerle.
    private func waitingBanner(_ session: RemoteSession) -> some View {
        let toTerminal: (() -> Void)? = showsChat ? { showsQuestion = false; claudeView = "terminal" } : nil
        return QuestionCard(prompt: session.prompt, message: session.waitingText) { option in
            // İmleç yazı satırındaysa rakam seçim değil yazı olurdu; terminalde yanıtlanır.
            if let custom = session.prompt?.customKey, session.prompt?.selected == custom {
                showsQuestion = false; claudeView = "terminal"
            } else {
                sendKey(option.key)
            }
        } onCustom: { key in
            if session.prompt?.selected != key { sendKey(key) }
            showsQuestion = false; claudeView = "terminal"
        } onAccept: { isPermission in
            if isPermission { client.send(.answer(session: sessionID, allow: true)) } else { sendKey("\r") }
        } onCancel: {
            sendKey("\u{1B}")
        }
        .onTerminal(toTerminal)
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
    }

    private func sendKey(_ bytes: String) {
        client.send(.input(session: sessionID, data: Data(bytes.utf8)))
    }

    private var keyRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                key("Esc", "\u{1B}", label: "Escape")
                key("⏎", "\r", label: "Return")
                key("Tab", "\t", label: "Tab")
                key("↑", "\u{1B}[A", label: String(localized: "Yukarı"), repeats: true)
                key("↓", "\u{1B}[B", label: String(localized: "Aşağı"), repeats: true)
                key("←", "\u{1B}[D", label: String(localized: "Sol"), repeats: true)
                key("→", "\u{1B}[C", label: String(localized: "Sağ"), repeats: true)
                key("PgUp", "\u{1B}[5~", label: String(localized: "Sayfa yukarı"), repeats: true)
                key("PgDn", "\u{1B}[6~", label: String(localized: "Sayfa aşağı"), repeats: true)
                key("⇧Tab", "\u{1B}[Z", label: String(localized: "Shift Tab: kipi değiştir"))
                key("^C", "\u{03}", label: String(localized: "Control C: durdur"))
                key("1", "1", label: "1")
                key("2", "2", label: "2")
                key("3", "3", label: "3")
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)
        }
    }

    /// `repeats`: basılı tutunca tuş yinelenir.
    private func key(_ title: String, _ bytes: String, label: String, repeats: Bool = false) -> some View {
        Button { sendKey(bytes) } label: {
            Text(title).font(.callout.monospaced().weight(.medium))
                .padding(.horizontal, 8).frame(minWidth: 44, minHeight: 44)
                .card().contentShape(Rectangle())
        }
        .buttonRepeatBehavior(repeats ? .enabled : .disabled)
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .disabled(!connected || session?.isRunning != true)
    }
}
