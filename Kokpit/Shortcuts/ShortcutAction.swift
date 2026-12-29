import Foundation

/// Kısayolu değiştirilebilen komutlar. `rawValue` dosyadaki adıdır; değişmemeli.
enum ShortcutAction: String, CaseIterable, Sendable {
    case commandPalette, newClaudeTab, newTerminalTab, newTask, openFile, addProject, help, relaunch, showHideKokpit
    case toggleBrowser, toggleChanges, toggleFiles, toggleIOSSimulator, toggleAndroidEmulator, toggleDesign
    case toggleSideSession, toggleSidePanel, expandSidePanel, detachSideTab, toggleGit
    case find, findNext, findPrevious, findAndReplace, searchProject, goToLine, toggleComment, save
    case increaseFontSize, decreaseFontSize, switchAccountByNumber

    enum Group: CaseIterable {
        case general, tabs, side, editing, view

        var title: String {
            switch self {
            case .general: String(localized: "Genel")
            case .tabs: String(localized: "Sekmeler")
            case .side: String(localized: "Yan panel")
            case .editing: String(localized: "Arama ve düzenleme")
            case .view: String(localized: "Görünüm ve hesaplar")
            }
        }
    }

    var group: Group {
        switch self {
        case .commandPalette, .addProject, .help, .relaunch, .showHideKokpit: .general
        case .newClaudeTab, .newTerminalTab, .newTask, .openFile: .tabs
        case .toggleBrowser, .toggleChanges, .toggleFiles, .toggleIOSSimulator, .toggleAndroidEmulator, .toggleDesign,
             .toggleSideSession, .toggleSidePanel, .expandSidePanel, .detachSideTab, .toggleGit: .side
        case .find, .findNext, .findPrevious, .findAndReplace, .searchProject, .goToLine, .toggleComment, .save: .editing
        case .increaseFontSize, .decreaseFontSize, .switchAccountByNumber: .view
        }
    }

    var title: String {
        switch self {
        case .commandPalette: String(localized: "Komut paleti")
        case .newClaudeTab: String(localized: "Yeni Claude sekmesi")
        case .newTerminalTab: String(localized: "Yeni terminal sekmesi")
        case .newTask: String(localized: "Yeni görev (ayrı worktree)")
        case .openFile: String(localized: "Dosyayı adından aç (ad:42 satırına gider)")
        case .addProject: String(localized: "Proje ekle")
        case .help: String(localized: "Kokpit Yardımı")
        case .relaunch: String(localized: "Kokpit'i yeniden başlat")
        case .showHideKokpit: String(localized: "Kokpit'i göster ya da gizle")
        case .toggleBrowser: String(localized: "Tarayıcı sekmesini aç ya da paneli küçült")
        case .toggleChanges: String(localized: "Değişiklikler sekmesini aç ya da paneli küçült")
        case .toggleFiles: String(localized: "Dosyalar sekmesini aç ya da paneli küçült")
        case .toggleIOSSimulator: String(localized: "iOS simülatörünü aç ya da paneli küçült")
        case .toggleAndroidEmulator: String(localized: "Android emülatörünü aç ya da paneli küçült")
        case .toggleDesign: String(localized: "Tasarım sekmesini aç ya da paneli küçült")
        case .toggleSideSession: String(localized: "Sekmeyi yan panele al ya da geri ver")
        case .toggleSidePanel: String(localized: "Yan paneli küçült ya da aç")
        case .expandSidePanel: String(localized: "Yan paneli genişlet ya da oturumu göster")
        case .detachSideTab: String(localized: "Yan sekmeyi yeni pencereye taşı")
        case .toggleGit: String(localized: "Git alanını aç ya da kapat")
        case .find: String(localized: "Odaktaki terminalde ya da dosyada bul")
        case .findNext: String(localized: "Sonrakini bul")
        case .findPrevious: String(localized: "Öncekini bul")
        case .findAndReplace: String(localized: "Açık dosyada bul ve değiştir")
        case .searchProject: String(localized: "Projede ara")
        case .goToLine: String(localized: "Açık dosyada satıra git")
        case .toggleComment: String(localized: "Satırları yorum yap ya da yorumdan çıkar")
        case .save: String(localized: "Açık dosyayı kaydet")
        case .increaseFontSize: String(localized: "Yazıyı büyüt")
        case .decreaseFontSize: String(localized: "Yazıyı küçült")
        case .switchAccountByNumber: String(localized: "Yeni sekmelerin hesabını değiştir")
        }
    }

    /// Kokpit'in kendi kısayolu. `nil`: başlangıçta kısayolu yok.
    var defaultCombo: KeyCombo? {
        switch self {
        case .commandPalette: KeyCombo("k")
        case .newClaudeTab: KeyCombo("t")
        case .newTerminalTab: KeyCombo("t", [.command, .option])
        case .newTask: KeyCombo("t", [.command, .shift])
        case .openFile: KeyCombo("p")
        case .addProject: KeyCombo("o")
        case .help: KeyCombo("?")
        // ⇧⌘P başka bir alışkanlıkla çakışabilir; kullanıcı açar.
        case .relaunch: nil
        // Sistem geneli kısayol başka bir uygulamanınkiyle çakışabilir; kullanıcı seçer.
        case .showHideKokpit: nil
        case .toggleBrowser: KeyCombo("b")
        case .toggleChanges: KeyCombo("d")
        case .toggleFiles: KeyCombo("e")
        case .toggleIOSSimulator: KeyCombo("i", [.command, .shift])
        case .toggleAndroidEmulator: KeyCombo("a", [.command, .shift])
        case .toggleDesign: KeyCombo("e", [.command, .shift])
        case .toggleSideSession: KeyCombo("\\")
        case .toggleSidePanel: KeyCombo("b", [.command, .option])
        case .expandSidePanel: KeyCombo("return", [.command, .shift])
        case .detachSideTab: KeyCombo("o", [.command, .option])
        case .toggleGit: KeyCombo("y")
        case .find: KeyCombo("f")
        case .findNext: KeyCombo("g")
        case .findPrevious: KeyCombo("g", [.command, .shift])
        case .findAndReplace: KeyCombo("f", [.command, .option])
        case .searchProject: KeyCombo("f", [.command, .shift])
        case .goToLine: KeyCombo("l")
        case .toggleComment: KeyCombo("/")
        case .save: KeyCombo("s")
        case .increaseFontSize: KeyCombo("+")
        case .decreaseFontSize: KeyCombo("-")
        case .switchAccountByNumber: KeyCombo("")
        }
    }

    /// Başka bir uygulama öndeyken de çalışır.
    var isSystemWide: Bool { self == .showHideKokpit }

    /// Tuşu komut belirler (⌘1…⌘9 gibi); kısayol yalnızca değiştiricilerden oluşur.
    var takesModifiersOnly: Bool { self == .switchAccountByNumber }
}
