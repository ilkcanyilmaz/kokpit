import AppKit
import Carbon.HIToolbox
import SwiftUI

/// Ayarlar › Kısayollar: her komutun kısayolu. Değişiklikler kısayol dosyasına yazılır; dosya elle de düzenlenebilir.
struct ShortcutsSettingsView: View {
    let shortcuts: Shortcuts
    let hotkey: GlobalHotkey
    @State private var recording: ShortcutAction?
    @State private var monitor: Any?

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
        .onDisappear { stopRecording() }
    }

    private func row(_ action: ShortcutAction) -> some View {
        LabeledContent {
            HStack(spacing: 6) {
                Button { recording == action ? stopRecording() : startRecording(action) } label: {
                    Text(recording == action ? String(localized: "Tuşlara bas…") : shortcuts.label(for: action) ?? String(localized: "Yok"))
                        .monospaced(recording != action)
                        .frame(minWidth: 90)
                }
                .help(recording == action ? String(localized: "Kaydetmek için kısayola bas; Esc vazgeçer, ⌫ kısayolu kaldırır.") : String(localized: "Değiştirmek için tıkla"))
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

    private func startRecording(_ action: ShortcutAction) {
        stopRecording()
        recording = action
        shortcuts.isRecording = true
        // Olay başka yere gitmez: kaydedilen kısayol o an bir komutu çalıştırmamalı.
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            record(event, for: action)
            return nil
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        recording = nil
        shortcuts.isRecording = false
    }

    /// Basılan tuşu kısayol yapar.
    private func record(_ event: NSEvent, for action: ShortcutAction) {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags.isEmpty, event.keyCode == UInt16(kVK_Escape) {
            stopRecording()
            return
        }
        if flags.isEmpty, event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete) {
            shortcuts.set(nil, for: action)
            stopRecording()
            return
        }
        guard let combo = KeyCombo(event: event),
              action.takesModifiersOnly ? !combo.modifiers.isDisjoint(with: [.command, .control, .option]) : combo.isUsable else {
            // ⌘, ⌃ ya da ⌥ olmadan terminalde yazılan tuşlar kısayol yapılmaz.
            NSSound.beep()
            return
        }
        shortcuts.set(combo, for: action)
        stopRecording()
    }
}
