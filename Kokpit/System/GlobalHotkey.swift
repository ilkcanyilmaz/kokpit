import AppKit
import Carbon.HIToolbox

/// Sistem genelinde kısayolu kaydeder. Carbon'un `RegisterEventHotKey`'i kullanılır: tuşları izlemeden yalnızca bu
/// kısayol bildirilir, bu yüzden Erişilebilirlik ya da Giriş İzleme izni gerekmez.
@MainActor
@Observable
final class GlobalHotkey {
    /// Kısayol kaydedilemedi. Başka bir uygulamanın aynı kısayolu kullanması buraya düşmez: macOS iki uygulamanın aynı
    /// kısayolu kaydetmesine izin verir ve bunu bildirmez.
    private(set) var failure: String?
    @ObservationIgnored var onPress: (() -> Void)?
    @ObservationIgnored private var ref: EventHotKeyRef?
    @ObservationIgnored private var handler: EventHandlerRef?
    @ObservationIgnored private var current: KeyCombo?
    @ObservationIgnored private var registeredCode: UInt32?
    @ObservationIgnored private var layoutObserver: (any NSObjectProtocol)?

    /// "KkPt": bu uygulamanın kısayol kimliği.
    nonisolated static let signature: OSType = 0x4B6B_5074

    /// `nil`: kısayol kapalı.
    func apply(_ combo: KeyCombo?) {
        let code = combo?.carbonKeyCode
        guard combo != current || code != registeredCode || (combo != nil && ref == nil) else { return }
        unregister()
        current = combo
        registeredCode = code
        failure = nil
        guard let combo else { return }
        observeLayout()
        guard let code else {
            failure = String(localized: "\(combo.label) sistem geneli kısayol olarak kullanılamıyor; başka bir tuş seç.")
            return
        }
        installHandler()
        var ref: EventHotKeyRef?
        let status = RegisterEventHotKey(code, combo.carbonModifiers, EventHotKeyID(signature: Self.signature, id: 1),
                                         GetApplicationEventTarget(), 0, &ref)
        guard status == noErr, let ref else {
            failure = String(localized: "\(combo.label) kısayolu kaydedilemedi (\(status)).")
            return
        }
        self.ref = ref
    }

    /// Klavye düzeni değişince aynı karakter başka tuşa geçebilir; kısayol o tuşa yeniden kaydedilir.
    private func observeLayout() {
        guard layoutObserver == nil else { return }
        let name = Notification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String)
        layoutObserver = DistributedNotificationCenter.default().addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.apply(self.current)
            }
        }
    }

    private func unregister() {
        if let ref { UnregisterEventHotKey(ref) }
        ref = nil
    }

    private func installHandler() {
        guard handler == nil else { return }
        var type = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let owner = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, owner in
            guard let event, let owner else { return OSStatus(eventNotHandledErr) }
            var id = EventHotKeyID()
            let status = GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                                           nil, MemoryLayout<EventHotKeyID>.size, nil, &id)
            guard status == noErr, id.signature == GlobalHotkey.signature else { return OSStatus(eventNotHandledErr) }
            // Carbon olayları ana iş parçacığında gelir.
            MainActor.assumeIsolated { Unmanaged<GlobalHotkey>.fromOpaque(owner).takeUnretainedValue().onPress?() }
            return noErr
        }, 1, &type, owner, &handler)
    }
}

/// Kısayola basılınca: Kokpit öndeyse ve penceresi görünüyorsa gizlenir, değilse öne gelir. Gizlemek `NSApp.hide`
/// ile yapılır (⌘H gibi); pencereler ve sekmeler olduğu gibi kalır.
@MainActor
enum WindowVisibility {
    enum Action: Equatable { case hide, show }

    /// Ana pencere kapatılmışsa yeniden açar; ana pencere açılınca kurulur.
    static var openMainWindow: (() -> Void)?

    static func action(isActive: Bool, isHidden: Bool, hasVisibleWindow: Bool) -> Action {
        isActive && !isHidden && hasVisibleWindow ? .hide : .show
    }

    static func toggle() {
        let mains = NSApp.windows.filter { $0.identifier?.rawValue.hasPrefix("main") == true }
        let visible = mains.filter { $0.isVisible && !$0.isMiniaturized }
        switch action(isActive: NSApp.isActive, isHidden: NSApp.isHidden, hasVisibleWindow: !visible.isEmpty) {
        case .hide:
            NSApp.hide(nil)
        case .show:
            // Gizli uygulamanın pencereleri görünmez sayılır; önce açılır, sonra hangisinin öne geleceğine bakılır.
            if NSApp.isHidden { NSApp.unhide(nil) }
            let shown = mains.first { $0.isVisible && !$0.isMiniaturized }
            if let window = shown ?? mains.first(where: \.isMiniaturized) {
                if window.isMiniaturized { window.deminiaturize(nil) }
                window.makeKeyAndOrderFront(nil)
            } else {
                openMainWindow?()
            }
            NSApp.activate()
        }
    }
}
