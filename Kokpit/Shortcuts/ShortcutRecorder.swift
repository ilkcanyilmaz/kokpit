import AppKit
import Carbon.HIToolbox

/// Ayarlar'da basılan tuşları yeni kısayol olarak kaydeder. Yalnızca kaydın başladığı pencerenin tuşlarını alır: kayıt
/// yarıda bırakılıp başka pencereye geçilince biter ve tuşlar oraya gider.
@MainActor
@Observable
final class ShortcutRecorder {
    private(set) var action: ShortcutAction?
    @ObservationIgnored private let shortcuts: Shortcuts
    @ObservationIgnored private weak var window: NSWindow?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var observer: (any NSObjectProtocol)?

    init(shortcuts: Shortcuts) {
        self.shortcuts = shortcuts
    }

    func start(_ action: ShortcutAction, in window: NSWindow?) {
        stop()
        guard let window else { return }
        self.action = action
        self.window = window
        shortcuts.isRecording = true
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return handle(event)
        }
        observer = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: window, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.stop() }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        if let observer { NotificationCenter.default.removeObserver(observer) }
        monitor = nil
        observer = nil
        window = nil
        action = nil
        shortcuts.isRecording = false
    }

    /// Kaydın penceresindeki tuş başka yere gitmez: kaydedilen kısayol o an bir komutu çalıştırmamalı. Başka pencerenin
    /// tuşu olduğu gibi geçer ve kaydı bitirir.
    func handle(_ event: NSEvent) -> NSEvent? {
        guard let action, let window, event.window === window else {
            stop()
            return event
        }
        record(event, for: action)
        return nil
    }

    /// Basılan tuşu kısayol yapar.
    private func record(_ event: NSEvent, for action: ShortcutAction) {
        let flags = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if flags.isEmpty, event.keyCode == UInt16(kVK_Escape) {
            stop()
            return
        }
        if flags.isEmpty, event.keyCode == UInt16(kVK_Delete) || event.keyCode == UInt16(kVK_ForwardDelete) {
            shortcuts.set(nil, for: action)
            stop()
            return
        }
        guard let combo = KeyCombo(event: event), combo.canBeRecorded(for: action) else {
            NSSound.beep()
            return
        }
        shortcuts.set(combo, for: action)
        stop()
    }
}
