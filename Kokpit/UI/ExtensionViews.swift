import AppKit
import SwiftUI

extension ExtensionTone {
    var color: Color {
        switch self {
        case .neutral: .secondary
        case .ok: Surface.done
        case .busy: Surface.working
        case .warning: Surface.waiting
        case .error: Surface.removed
        }
    }
}

/// Alt çubuktaki eklenti göstergeleri; tıklanınca eklentinin paneli açılır.
struct ExtensionStatusItems: View {
    let extensions: Extensions
    /// Dar pencerede yalnızca simge görünür.
    var compact = false

    var body: some View {
        ForEach(extensions.active.filter { $0.status != nil }) { runner in
            if let status = runner.status { item(runner, status) }
        }
    }

    private func item(_ runner: ExtensionRunner, _ status: ExtensionStatus) -> some View {
        Button { extensions.presentedPanel = runner.id } label: {
            HStack(spacing: 5) {
                Image(systemName: status.symbol ?? runner.manifest.symbol ?? "puzzlepiece.extension")
                    .foregroundStyle(status.tone.color)
                    .symbolEffect(.pulse, isActive: status.tone == .busy)
                if !compact, let text = status.text { Text(text) }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(status.help ?? runner.manifest.name)
        .accessibilityLabel(runner.manifest.name)
        .accessibilityValue(status.text ?? "")
        .popover(isPresented: Binding(get: { extensions.presentedPanel == runner.id },
                                      set: { if !$0, extensions.presentedPanel == runner.id { extensions.presentedPanel = nil } }),
                 arrowEdge: .top) {
            ExtensionPopover(runner: runner, extensions: extensions)
        }
    }
}

/// Alt çubuktan açılan panel.
private struct ExtensionPopover: View {
    let runner: ExtensionRunner
    let extensions: Extensions

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: runner.manifest.symbol ?? "puzzlepiece.extension").foregroundStyle(.secondary)
                Text(runner.manifest.name).font(.headline)
                Spacer()
                if let status = runner.status?.text {
                    Text(status).foregroundStyle(runner.status?.tone.color ?? .secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            if let panel = runner.panel, !panel.sections.isEmpty {
                Form {
                    ExtensionPanelSections(panel: panel, prefix: nil, perform: perform)
                }
                .formStyle(.grouped)
            } else {
                Text("Bu eklentinin gösterecek bir şeyi yok.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 80)
            }
        }
        .frame(width: 440)
        .frame(maxHeight: 560)
    }

    /// Onay ya da form isteyen eylemde panel önce kapanır; soru pencerenin üstünde açılır. Panel açıkken açılan pencere
    /// (klasör seçme gibi) paneli kapatıp soruyu da yarıda bırakırdı.
    private func perform(_ action: ExtensionAction, row: String?) {
        guard action.confirm != nil || action.form != nil else {
            extensions.perform(action, row: row, in: runner.id, origin: .main)
            return
        }
        extensions.presentedPanel = nil
        let id = runner.id
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(250))
            extensions.perform(action, row: row, in: id, origin: .main)
        }
    }
}

/// Panelin bölümleri; bir `Form` içinde kullanılır.
struct ExtensionPanelSections: View {
    let panel: ExtensionPanel
    /// Ayarlarda bölüm başlığının önüne eklentinin adı gelir.
    let prefix: String?
    let perform: (ExtensionAction, String?) -> Void

    var body: some View {
        ForEach(panel.sections.listed) { listed in
            let section = listed.item
            Section {
                ForEach(section.rows.listed) { row in
                    ExtensionRowView(row: row.item) { perform($0, row.item.id) }
                }
                if !section.actions.isEmpty {
                    HStack {
                        Spacer()
                        ForEach(section.actions.listed) { listed in
                            let action = listed.item
                            Button(role: action.destructive ? .destructive : nil) { perform(action, nil) } label: {
                                if let symbol = action.symbol { Label(action.title, systemImage: symbol) } else { Text(action.title) }
                            }
                        }
                    }
                }
            } header: {
                if let title = section.title {
                    Text(prefix.map { "\($0) › \(title)" } ?? title)
                }
            } footer: {
                if let footer = section.footer {
                    Text(footer).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }
}

private struct ExtensionRowView: View {
    let row: ExtensionPanel.Row
    let perform: (ExtensionAction) -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let symbol = row.symbol {
                Image(systemName: symbol)
                    .foregroundStyle(row.tone.color)
                    .frame(width: 18)
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .foregroundStyle(row.symbol == nil && row.tone != .neutral ? row.tone.color : .primary)
                    .lineLimit(2)
                if let subtitle = row.subtitle {
                    Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            .textSelection(.enabled)
            Spacer(minLength: 8)
            if let copy = row.copy {
                Button {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(copy, forType: .string)
                } label: { Image(systemName: "doc.on.doc") }
                .buttonStyle(.borderless)
                .help("Kopyala")
                .accessibilityLabel("Kopyala")
            }
            if let path = row.path {
                Button { Self.reveal(path) } label: { Image(systemName: "folder") }
                    .buttonStyle(.borderless)
                    .help("Finder'da göster")
                    .accessibilityLabel("Finder'da göster")
            }
            if row.actions.count > 2 {
                Menu {
                    ForEach(row.actions.listed) { listed in
                        Button(role: listed.item.destructive ? .destructive : nil) { perform(listed.item) } label: { label(listed.item) }
                    }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Eylemler")
            } else {
                ForEach(row.actions.listed) { listed in
                    Button(role: listed.item.destructive ? .destructive : nil) { perform(listed.item) } label: { label(listed.item) }
                        .controlSize(.small)
                }
            }
        }
    }

    @ViewBuilder private func label(_ action: ExtensionAction) -> some View {
        if let symbol = action.symbol { Label(action.title, systemImage: symbol) } else { Text(action.title) }
    }

    static func reveal(_ path: String) {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(filePath: expanded)
        if FileManager.default.fileExists(atPath: expanded) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            NSWorkspace.shared.open(url.deletingLastPathComponent())
        }
    }
}

extension View {
    /// Eklenti eylemlerinin onay ve form pencereleri; `origin` hangi pencerede açılacaklarını seçer.
    func extensionPrompts(_ extensions: Extensions, origin: Extensions.Pending.Origin) -> some View {
        modifier(ExtensionPrompts(extensions: extensions, origin: origin))
    }
}

private struct ExtensionPrompts: ViewModifier {
    let extensions: Extensions
    let origin: Extensions.Pending.Origin

    private func pending(withForm: Bool) -> Extensions.Pending? {
        guard let pending = extensions.pending, pending.origin == origin, (pending.action.form != nil) == withForm else { return nil }
        return pending
    }

    private func binding(withForm: Bool) -> Binding<Extensions.Pending?> {
        Binding(get: { pending(withForm: withForm) }, set: { next in
            if next == nil, let current = pending(withForm: withForm), extensions.pending?.id == current.id { extensions.pending = nil }
        })
    }

    func body(content: Content) -> some View {
        let confirming = pending(withForm: false)
        content
            .sheet(item: binding(withForm: true)) { pending in
                if let form = pending.action.form {
                    ExtensionFormSheet(pending: pending, form: form, extensions: extensions)
                }
            }
            .confirmationDialog(confirming?.action.confirm ?? "", isPresented: Binding(get: { confirming != nil }, set: { if !$0 { binding(withForm: false).wrappedValue = nil } }),
                                presenting: confirming) { pending in
                Button(pending.action.title, role: pending.action.destructive ? .destructive : nil) { extensions.complete(pending) }
                Button("Vazgeç", role: .cancel) { extensions.pending = nil }
            }
    }
}

private struct ExtensionFormSheet: View {
    let pending: Extensions.Pending
    let form: ExtensionForm
    let extensions: Extensions
    @State private var values: [String: String] = [:]
    @Environment(\.dismiss) private var dismiss

    private var isComplete: Bool {
        form.fields.allSatisfy { $0.optional || !(values[$0.id] ?? "").trimmingCharacters(in: .whitespaces).isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(form.title ?? pending.action.title).font(.headline)
            if let message = form.message ?? pending.action.confirm {
                Text(message).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Form {
                ForEach(form.fields) { field in
                    HStack {
                        TextField(field.label, text: Binding(get: { values[field.id] ?? "" }, set: { values[field.id] = $0 }),
                                  prompt: field.placeholder.map { Text($0) })
                        if field.kind == .folder {
                            Button("Seç…") { chooseFolder(for: field) }
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) {
                    extensions.pending = nil
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                Button(form.submit ?? pending.action.title, role: pending.action.destructive ? .destructive : nil) {
                    let trimmed = values.mapValues { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                    extensions.complete(pending, values: trimmed)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!isComplete)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            for field in form.fields where values[field.id] == nil { values[field.id] = field.value ?? "" }
        }
    }

    private func chooseFolder(for field: ExtensionField) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if let current = values[field.id], !current.isEmpty {
            panel.directoryURL = URL(filePath: (current as NSString).expandingTildeInPath)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        values[field.id] = url.path
    }
}

/// Ayarlar › Eklentiler.
struct ExtensionsSettingsView: View {
    let extensions: Extensions

    private var displayPath: String {
        let path = extensions.directory.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    Button("Klasörü aç") { extensions.openFolder() }
                } label: {
                    Text("Eklenti klasörü")
                    Text(verbatim: displayPath).textSelection(.enabled)
                }
                ForEach(extensions.problems, id: \.self) { problem in
                    Text(problem).foregroundStyle(Surface.waiting)
                }
            } footer: {
                Text("Her eklenti bu klasörde, içinde extension.json olan bir klasördür. Açtığın eklentinin programı senin kullanıcınla çalışır; yalnızca güvendiğin eklentileri aç. Açık eklentiler ayar dosyasında “extensions” › “enabled” altında durur.")
            }
            if extensions.installed.isEmpty {
                Section {
                    Text("Kurulu eklenti yok.").foregroundStyle(.secondary)
                }
            }
            ForEach(extensions.installed) { item in
                Section(item.name) {
                    ExtensionSettingsRows(item: item, extensions: extensions)
                }
                if let runner = extensions.runners[item.id], let panel = runner.panel {
                    ExtensionPanelSections(panel: panel, prefix: item.name) { action, row in
                        extensions.perform(action, row: row, in: item.id, origin: .settings)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { extensions.reload() }
        .extensionPrompts(extensions, origin: .settings)
    }
}

private struct ExtensionSettingsRows: View {
    let item: InstalledExtension
    let extensions: Extensions

    var body: some View {
        if let problem = item.problem {
            LabeledContent {
                Button("Finder'da göster") { NSWorkspace.shared.open(extensions.directory.appending(path: item.folder)) }
            } label: {
                Text(verbatim: item.folder)
                Text(problem.message).foregroundStyle(Surface.waiting)
            }
        }
        if let manifest = item.manifest {
            Toggle(isOn: Binding(get: { extensions.isEnabled(manifest.id) }, set: { extensions.setEnabled($0, for: manifest.id) })) {
                Text("Çalıştır")
                if let description = manifest.description { Text(description) }
            }
            if let runner = extensions.runners[manifest.id] {
                LabeledContent {
                    Button("Yeniden başlat") { runner.restart() }
                } label: {
                    Text("Durum")
                    Text(Self.describe(runner.state)).foregroundStyle(Self.isTrouble(runner.state) ? Surface.waiting : .secondary)
                }
                if !runner.log.isEmpty {
                    DisclosureGroup("Hata çıktısı") {
                        Text(runner.log.suffix(20).joined(separator: "\n"))
                            .font(.caption.monospaced())
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    static func describe(_ state: ExtensionRunner.State) -> String {
        switch state {
        case .stopped: String(localized: "Kapalı")
        case .running: String(localized: "Çalışıyor")
        case .exited(let reason, _): String(localized: "\(reason); yeniden başlatılacak")
        case .failed(let reason): reason
        }
    }

    static func isTrouble(_ state: ExtensionRunner.State) -> Bool {
        switch state {
        case .exited, .failed: true
        case .stopped, .running: false
        }
    }
}
