import AppKit
import SwiftUI

/// Ayarlar › Kısayollar: her komutun kısayolu. Değişiklikler kısayol dosyasına yazılır; dosya elle de düzenlenebilir.
struct ShortcutsSettingsView: View {
    let shortcuts: Shortcuts
    let hotkey: GlobalHotkey
    @State private var recorder: ShortcutRecorder

    init(shortcuts: Shortcuts, hotkey: GlobalHotkey) {
        self.shortcuts = shortcuts
        self.hotkey = hotkey
        _recorder = State(initialValue: ShortcutRecorder(shortcuts: shortcuts))
    }

    private var displayPath: String {
        let path = shortcuts.fileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home + "/") ? "~" + path.dropFirst(home.count) : path
    }

    var body: some View {
        Form {
            Section {
                LabeledContent {
                    HStack {
                        Button("Dosyayı aç") { shortcuts.openFile() }
                        Button("Finder'da göster") { shortcuts.revealFile() }
                    }
                } label: {
                    Text("Kısayol dosyası")
                    Text(verbatim: displayPath).textSelection(.enabled)
                }
                ForEach(shortcuts.problems, id: \.self) { problem in
                    Text(problem).foregroundStyle(Surface.waiting)
                }
            } footer: {
                Text("Burada değiştirdiğin kısayollar bu dosyaya yazılır. Dosyayı elle de düzenleyebilirsin: “shortcuts” › “bindings” altında komut adının karşısına “cmd+shift+p” gibi bir kısayol, kaldırmak için null yaz. Kokpit öne gelince dosya yeniden okunur.")
            }
            ForEach(ShortcutAction.Group.allCases, id: \.self) { group in
                Section(group.title) {
                    ForEach(ShortcutAction.allCases.filter { $0.group == group }, id: \.self) { action in
                        row(action)
                    }
                }
            }
            Section {
                Button("Tümünü varsayılana döndür") { shortcuts.resetAll() }
                    .disabled(shortcuts.overrides.isEmpty)
            }
        }
        .formStyle(.grouped)
        .onAppear { shortcuts.reload() }
        .onDisappear { recorder.stop() }
    }

    private func row(_ action: ShortcutAction) -> some View {
        let isRecording = recorder.action == action
        return LabeledContent {
            HStack(spacing: 6) {
                Button { isRecording ? recorder.stop() : recorder.start(action, in: NSApp.keyWindow) } label: {
                    Text(isRecording ? String(localized: "Tuşlara bas…") : shortcuts.label(for: action) ?? String(localized: "Yok"))
                        .monospaced(!isRecording)
                        .frame(minWidth: 90)
                }
                .help(isRecording ? String(localized: "Kaydetmek için kısayola bas; Esc vazgeçer, ⌫ kısayolu kaldırır.") : String(localized: "Değiştirmek için tıkla"))
                Menu {
                    Button("Varsayılana dön") { shortcuts.reset(action) }
                        .disabled(!shortcuts.isCustomized(action))
                    Button("Kısayolu kaldır") { shortcuts.set(nil, for: action) }
                        .disabled(shortcuts.combo(for: action) == nil)
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Kısayol seçenekleri")
            }
        } label: {
            Text(action.title)
            if action.isSystemWide {
                Text("Başka bir uygulama öndeyken de çalışır: Kokpit öndeyse gizler, değilse öne getirir. Aynı kısayolu başka bir uygulama da kullanıyorsa orada kapat; macOS çakışmayı bildirmez.")
                if let failure = hotkey.failure {
                    Text(failure).foregroundStyle(Surface.waiting)
                }
            }
            let conflicts = shortcuts.conflicts(of: action)
            if !conflicts.isEmpty {
                Text("Aynı kısayol şunda da var: \(conflicts.map(\.title).joined(separator: ", "))")
                    .foregroundStyle(Surface.waiting)
            }
        }
    }
}
