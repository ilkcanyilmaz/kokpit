import AppKit

/// Claude proje klasörünün ve izinli klasörlerin dışındaki bir dosyayı sayfaya yüklemek isteyince kullanıcıya sorar.
@MainActor
enum UploadPermission {
    enum Answer: Sendable {
        case once
        /// Dosyanın klasörü ayarlardaki yükleme klasörlerine de eklenir.
        case folder
        case refused
        /// Kimse yanıtlamadı ya da sorunun gösterilebileceği bir pencere yok.
        case unanswered
    }

    static let limit: Duration = .seconds(60)

    /// Klasörün tamamına izin önerilebilir mi? Ana klasör ve disk kökü gibi her şeyi kapsayan yerler önerilmez.
    nonisolated static func canRemember(_ folder: URL) -> Bool {
        let path = folder.standardizedFileURL
        return path.pathComponents.count > 3 && path.path != FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
    }

    static func ask(_ file: URL, site: String) async -> Answer {
        let end = ContinuousClock.now + limit
        // Açık bir soru varsa sırasını bekler. `runModal` kullanılmaz: terminaller dahil bütün uygulamayı bekletir.
        var window = host
        while window == nil || window?.attachedSheet != nil {
            guard window != nil, ContinuousClock.now < end else { return .unanswered }
            try? await Task.sleep(for: .milliseconds(200))
            window = host
        }
        guard let window else { return .unanswered }
        let alert = alert(for: file, site: site)
        let attention = NSApp.requestUserAttention(.criticalRequest)
        defer { NSApp.cancelUserAttentionRequest(attention) }
        let timer = Task {
            try await Task.sleep(until: end, clock: .continuous)
            window.endSheet(alert.window, returnCode: .abort)
        }
        defer { timer.cancel() }
        switch await alert.beginSheetModal(for: window) {
        case .alertFirstButtonReturn: return alert.suppressionButton?.state == .on ? .folder : .once
        case .alertSecondButtonReturn: return .refused
        default: return .unanswered
        }
    }

    static func alert(for file: URL, site: String) -> NSAlert {
        let alert = NSAlert(), folder = file.deletingLastPathComponent()
        alert.messageText = String(localized: "Claude “\(file.lastPathComponent)” dosyasını \(site) sitesine yüklesin mi?")
        alert.informativeText = String(localized: "Dosya proje klasörünün dışında:\n\((file.path as NSString).abbreviatingWithTildeInPath)")
        // Terminale yazarken basılan Enter soruyu onaylamasın.
        alert.addButton(withTitle: String(localized: "Yükle")).keyEquivalent = ""
        alert.addButton(withTitle: String(localized: "Vazgeç")).keyEquivalent = "\u{1b}"
        if canRemember(folder) {
            alert.showsSuppressionButton = true
            alert.suppressionButton?.title = String(localized: "“\(FileManager.default.displayName(atPath: folder.path))” klasöründeki dosyalar için bir daha sorma")
        }
        return alert
    }

    private static var host: NSWindow? { NSApp.mainWindow ?? NSApp.windows.first { $0.isVisible && $0.canBecomeMain } }
}
