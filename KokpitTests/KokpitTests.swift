import AppKit
import Foundation
import Metal
import Testing
@testable import Kokpit

@MainActor
struct WorkspaceStoreTests {
    private func temporaryFile() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json")
    }

    @Test func projeVeSekmelerYenidenAcilistaGeriGelir() throws {
        let file = temporaryFile()
        let store = WorkspaceStore(fileURL: file)
        let projectID = store.addProject(at: URL(filePath: "/tmp/ornek/"))
        let first = try #require(store.addSession(.claude))
        let second = try #require(store.addSession(.shell))

        let reopened = WorkspaceStore(fileURL: file)
        #expect(reopened.projects.map(\.path) == ["/tmp/ornek"])
        #expect(reopened.projects.first?.name == "ornek")
        #expect(reopened.selectedProjectID == projectID)
        #expect(reopened.projects.first?.sessions.map(\.id) == [first, second])
        // Açılışta bütün sekmeler başlar.
        #expect(reopened.started == [first, second])
    }

    @Test func gizlenenProjeKaliciOlurVeSekmeyeGidinceAcilir() throws {
        let file = temporaryFile()
        let store = WorkspaceStore(fileURL: file)
        let projectID = store.addProject(at: URL(filePath: "/tmp/ornek"))
        let first = try #require(store.addSession(.shell))
        let second = try #require(store.addSession(.shell))

        store.setCollapsed(true, for: projectID)
        #expect(store.projects.first?.isCollapsed == true)
        // Gizlemek seçimi değiştirmez.
        #expect(store.projects.first?.selectedSessionID == second)
        #expect(WorkspaceStore(fileURL: file).projects.first?.isCollapsed == true)

        // Bir sekmesine gidilen ya da yeni sekme açılan proje kendiliğinden açılır.
        store.selectSession(first, in: projectID)
        #expect(store.projects.first?.isCollapsed == nil)
        store.setCollapsed(true, for: projectID)
        store.addSession(.shell)
        #expect(store.projects.first?.isCollapsed == nil)
        #expect(WorkspaceStore(fileURL: file).projects.first?.isCollapsed == nil)
    }

    @Test func klasorKuraliEnDerinKlasoruSecer() {
        let personal = Account(name: "Kişisel", configDir: "/h/.claude-personal", folders: ["/Users/x"])
        let work = Account(name: "İş", configDir: "/h/.claude-is", folders: ["/Users/x/Projects/is/"])
        let accounts = [personal, work]
        #expect(Account.matching(path: "/Users/x/Projects/is/uygulama", in: accounts)?.id == work.id)
        #expect(Account.matching(path: "/Users/x/Projects/is", in: accounts)?.id == work.id)
        // Klasör yalnızca tam yol parçası olarak eşleşir.
        #expect(Account.matching(path: "/Users/x/Projects/is2", in: accounts)?.id == personal.id)
        #expect(Account.matching(path: "/Users/x/Projects/diger", in: accounts)?.id == personal.id)
        #expect(Account.matching(path: "/opt/baska", in: accounts) == nil)
        #expect(Account.normalizedFolder("~/Projects/") == NSHomeDirectory() + "/Projects")
    }

    @Test func projeHesabiKlasorKuralindanGelirElleSecimOndeGelir() throws {
        let file = temporaryFile()
        let store = WorkspaceStore(fileURL: file)
        let work = store.addAccount(name: "İş", configDir: "/tmp/kokpit-test-is", tint: .teal)
        store.addFolder("/tmp/kokpit-kural/is/", to: work)
        let inside = store.addProject(at: URL(filePath: "/tmp/kokpit-kural/is/uygulama"))
        let session = try #require(store.addSession(.claude, to: inside))
        let outside = store.addProject(at: URL(filePath: "/tmp/kokpit-kural/diger"))
        func project(_ id: Project.ID) throws -> Project {
            let found = store.projects.first { $0.id == id }
            return try #require(found)
        }

        #expect(try store.account(for: project(inside)).id == work)
        #expect(try project(inside).sessions.first { $0.id == session }?.accountID == work)
        #expect(try store.account(for: project(outside)).isDefault)

        // Elle seçilen hesap kuralın önüne geçer.
        let defaultAccount = store.accounts.first { $0.isDefault }
        let fallback = try #require(defaultAccount).id
        store.setAccount(fallback, for: inside)
        #expect(try store.account(for: project(inside)).isDefault)

        // Bir klasör tek hesaba bağlıdır; kurallar kalıcıdır.
        let other = store.addAccount(name: "Diğer", configDir: "/tmp/kokpit-test-diger", tint: .blue)
        store.addFolder("/tmp/kokpit-kural/is", to: other)
        #expect(store.accounts.first { $0.id == work }?.folders == nil)
        let reopened = WorkspaceStore(fileURL: file)
        #expect(reopened.accounts.first { $0.id == other }?.folders == ["/tmp/kokpit-kural/is"])
        store.removeFolder("/tmp/kokpit-kural/is", from: other)
        #expect(store.accounts.first { $0.id == other }?.folders == nil)
    }

    @Test func yenidenBaslatmaKisayoluVeEkranKartiVarsayilandaKapali() throws {
        #expect(Preferences().relaunchShortcut == false)
        #expect(Preferences().metalRenderer == false)
        let old = try JSONDecoder().decode(Preferences.self, from: Data(#"{"fontSize":14}"#.utf8))
        #expect(old.relaunchShortcut == false)
        #expect(old.metalRenderer == false)
        var on = Preferences()
        on.relaunchShortcut = true
        on.metalRenderer = true
        let reread = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(on))
        #expect(reread.relaunchShortcut)
        #expect(reread.metalRenderer)
    }

    @MainActor @Test func calisiyorSimgesiCoreAnimationIleDoner() {
        let view = SpinnerView()
        view.configure(name: "circle.dotted", pointSize: 14, color: .systemBlue, spins: true)
        #expect(view.intrinsicContentSize.width > 0 && view.intrinsicContentSize.height > 0)
        // Dönüş katmandaki sonsuz bir animasyondur; SwiftUI her karede yeniden çizmez.
        #expect(view.isSpinning)
        view.configure(name: "circle.dotted", pointSize: 14, color: .systemBlue, spins: false)
        #expect(!view.isSpinning)
    }

    @MainActor @Test func ekranKartiTercihiPencereyeGirinceUygulanir() throws {
        let view = KokpitTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        view.wantsMetal = true
        // Pencere yokken açılmaz; pencereye girince açılır, kapatılınca işlemciyle çizime döner.
        #expect(!view.isUsingMetalRenderer)
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        guard MTLCreateSystemDefaultDevice() != nil else { return }
        #expect(view.isUsingMetalRenderer)
        view.wantsMetal = false
        #expect(!view.isUsingMetalRenderer)
        window.contentView = nil
    }

    @Test func eskiHesapKaydiKuralsizAcilir() throws {
        let json = #"{"id":"6F1C9B2E-1D2A-4E55-9B0B-6A3E2B1C0D9F","name":"İş","configDir":"/h/.claude-is","tint":"teal"}"#
        let account = try JSONDecoder().decode(Account.self, from: Data(json.utf8))
        #expect(account.folders == nil)
        #expect(Account.matching(path: "/h/proje", in: [account]) == nil)
    }

    @Test func gizliProjeninOrtakDurumu() {
        #expect(SessionStatus.summary(of: []) == .idle)
        #expect(SessionStatus.summary(of: [.idle, .done]) == .done)
        #expect(SessionStatus.summary(of: [.done, .working, .idle]) == .working)
        #expect(SessionStatus.summary(of: [.working, .waiting("izin"), .done]) == .waiting("izin"))
    }

    @Test func ayniKlasorIkinciKezEklenmez() {
        let store = WorkspaceStore(fileURL: temporaryFile())
        let first = store.addProject(at: URL(filePath: "/tmp/ornek"))
        let second = store.addProject(at: URL(filePath: "/tmp/ornek/"))
        #expect(first == second)
        #expect(store.projects.count == 1)
    }

    @Test func kapananSekmedenSonraKomsuSecilir() throws {
        let store = WorkspaceStore(fileURL: temporaryFile())
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let a = try #require(store.addSession(.shell))
        let b = try #require(store.addSession(.shell))
        let c = try #require(store.addSession(.shell))

        store.closeSession(c)
        #expect(store.activeSession?.id == b)
        store.closeSession(a)
        #expect(store.activeSession?.id == b)
        store.closeSession(b)
        #expect(store.activeSession == nil)
        #expect(store.started.isEmpty)
    }

    @Test func yenidenBaslatmaGorunumKimliginiDegistirir() throws {
        let store = WorkspaceStore(fileURL: temporaryFile())
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let id = try #require(store.addSession(.shell))
        let before = try #require(store.liveSessions.first?.id)

        store.markExited(id, .code(1))
        #expect(store.exits[id] == .code(1))
        store.restart(id)
        #expect(store.exits[id] == nil)
        #expect(store.liveSessions.first?.id != before)
    }

    @Test func projeKaldirilincaSekmeleriUnutulur() throws {
        let store = WorkspaceStore(fileURL: temporaryFile())
        let project = store.addProject(at: URL(filePath: "/tmp/ornek"))
        try #require(store.addSession(.claude) != nil)
        store.removeProject(project)
        #expect(store.projects.isEmpty)
        #expect(store.liveSessions.isEmpty)
        #expect(store.selectedProjectID == nil)
    }
}

@MainActor
struct AccountTests {
    private func store() -> WorkspaceStore {
        WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json"))
    }

    @Test func hesapsizEskiDosyaVarsayilanHesaplaAcilir() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let project = UUID(), session = UUID()
        let old = #"{"projects":[{"id":"\#(project)","name":"p","path":"/tmp/p","sessions":[{"id":"\#(session)","kind":"shell"}],"selectedSessionID":"\#(session)"}],"selectedProjectID":"\#(project)"}"#
        try Data(old.utf8).write(to: file)

        let store = WorkspaceStore(fileURL: file)
        #expect(store.projects.count == 1)
        #expect(store.accounts.count == 1)
        #expect(store.accounts.first?.isDefault == true)
        #expect(store.account(store.projects[0].sessions[0].accountID).isDefault)
    }

    @Test func sekmeProjeHesabiylaAcilirVeSonradanDegismez() throws {
        let store = store()
        let project = store.addProject(at: URL(filePath: "/tmp/ornek"))
        let work = store.addAccount(name: "İş", configDir: "/tmp/.claude-is", tint: .teal)
        let first = try #require(store.addSession(.claude))
        store.setAccount(work, for: project)
        let second = try #require(store.addSession(.claude))

        let sessions = store.projects[0].sessions
        let firstSession = try #require(sessions.first(where: { $0.id == first }))
        let secondSession = try #require(sessions.first(where: { $0.id == second }))
        #expect(store.account(firstSession.accountID).isDefault)
        #expect(store.account(secondSession.accountID).configDir == "/tmp/.claude-is")
    }

    @Test func baskaHesaplaTekSekmeAcilabilir() throws {
        let store = store()
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let work = store.addAccount(name: "İş", configDir: "/tmp/.claude-is", tint: .teal)
        let id = try #require(store.addSession(.claude, account: work))
        let session = try #require(store.projects[0].sessions.first(where: { $0.id == id }))
        #expect(session.accountID == work)
        #expect(store.account(for: store.projects[0]).isDefault)
    }

    @Test func ayniKlasorIkiHesapOlmaz() {
        let store = store()
        let a = store.addAccount(name: "İş", configDir: "/tmp/.claude-is", tint: .teal)
        let b = store.addAccount(name: "Başka ad", configDir: "/tmp/.claude-is", tint: .pink)
        #expect(a == b)
        #expect(store.accounts.count == 2)
    }

    @Test func acikSekmesiOlanVeVarsayilanHesapKaldirilmaz() throws {
        let store = store()
        let project = store.addProject(at: URL(filePath: "/tmp/ornek"))
        let work = store.addAccount(name: "İş", configDir: "/tmp/.claude-is", tint: .teal)
        store.setAccount(work, for: project)
        let session = try #require(store.addSession(.claude))

        #expect(store.removeAccount(work) == false)
        let fallback = try #require(store.accounts.first(where: { $0.isDefault }))
        #expect(store.removeAccount(fallback.id) == false)
        store.closeSession(session)
        #expect(store.removeAccount(work))
        #expect(store.account(for: store.projects[0]).isDefault)
    }
}

struct AccountProvisionerTests {
    private func temporaryHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: "kokpit-home-\(UUID().uuidString)")
        let main = home.appending(path: ".claude")
        try FileManager.default.createDirectory(at: main.appending(path: "skills"), withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: main.appending(path: "settings.json"))
        return home
    }

    @Test func addanKlasorAdiUretilir() {
        #expect(AccountProvisioner.slug("İş Hesabı 2") == "is-hesabi-2")
        #expect(AccountProvisioner.slug("  Çağrı / Şirket  ") == "cagri-sirket")
        #expect(AccountProvisioner.slug("../..") == "")
    }

    @Test func yeniKlasorPaylasilanAyarlaraBagKurar() throws {
        let home = try temporaryHome()
        defer { try? FileManager.default.removeItem(at: home) }
        try Data().write(to: home.appending(path: ".claude/.credentials.json"))
        #expect(AccountProvisioner.availableItems(home: home) == ["settings.json", "skills"])
        let path = try AccountProvisioner.createDirectory(named: "İş", home: home, shareSettings: true)
        #expect(try FileManager.default.contentsOfDirectory(atPath: path).sorted() == ["settings.json", "skills"])
        #expect(path == home.appending(path: ".claude-is").path(percentEncoded: false))
        let files = FileManager.default
        #expect(try files.destinationOfSymbolicLink(atPath: path + "/settings.json") == home.appending(path: ".claude/settings.json").path(percentEncoded: false))
        #expect(try files.destinationOfSymbolicLink(atPath: path + "/skills") == home.appending(path: ".claude/skills").path(percentEncoded: false))
        // Ana hesapta olmayan öğeye bağ kurulmaz.
        #expect(!files.fileExists(atPath: path + "/plugins"))
    }

    @Test func paylasimKapaliykenKlasorBosKalir() throws {
        let home = try temporaryHome()
        let path = try AccountProvisioner.createDirectory(named: "İş", home: home, shareSettings: false)
        defer { try? FileManager.default.removeItem(at: home) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: path).isEmpty)
        #expect(try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? Int == 0o700)
        try Data("local".utf8).write(to: URL(filePath: path).appending(path: "settings.json"))
        #expect(try Data(contentsOf: home.appending(path: ".claude/settings.json")) == Data("{}".utf8))
    }

    @Test func varOlanKlasorunUstuneYazilmaz() throws {
        let home = try temporaryHome()
        _ = try AccountProvisioner.createDirectory(named: "İş", home: home, shareSettings: false)
        #expect(throws: AccountProvisioner.Failure.alreadyExists(home.appending(path: ".claude-is").path(percentEncoded: false))) {
            try AccountProvisioner.createDirectory(named: "iş", home: home, shareSettings: true)
        }
        #expect(throws: AccountProvisioner.Failure.invalidName) {
            try AccountProvisioner.createDirectory(named: "…", home: home, shareSettings: true)
        }
    }

    @Test func kimlikHesabinKendiKaydindanOkunur() throws {
        let home = try temporaryHome()
        try Data(#"{"oauthAccount":{"emailAddress":"ornek@ornek.com","organizationName":"Örnek"}}"#.utf8).write(to: home.appending(path: ".claude.json"))
        let other = home.appending(path: ".claude-is")
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)

        #expect(AccountIdentity.read(configDir: nil, home: home) == AccountIdentity(email: "ornek@ornek.com", organization: "Örnek"))
        #expect(AccountIdentity.read(configDir: other.path(percentEncoded: false), home: home) == nil)
    }
}

struct ProcessEnvironmentTests {
    @Test func devralinanClaudeDegiskenleriTemizlenir() {
        let inherited = [
            "PATH": "/usr/bin",
            "CLAUDE_CODE_ENTRYPOINT": "desktop",
            "CLAUDECODE": "1",
            "ANTHROPIC_BASE_URL": "http://localhost",
            "CLAUDE_CONFIG_DIR": "/tmp/baska",
        ]
        // Varsayılan hesap: devralınan klasör de silinir ki CLI kendi varsayılanını kullansın.
        #expect(ProcessEnvironment.make(from: inherited, configDir: nil)["CLAUDE_CONFIG_DIR"] == nil)
        let env = ProcessEnvironment.make(from: inherited, configDir: "/tmp/hesap2")
        #expect(env["CLAUDE_CODE_ENTRYPOINT"] == nil)
        #expect(env["CLAUDECODE"] == nil)
        #expect(env["ANTHROPIC_BASE_URL"] == nil)
        #expect(env["CLAUDE_CONFIG_DIR"] == "/tmp/hesap2")
        #expect(env["PATH"] == "/usr/bin")
        #expect(env["TERM"] == "xterm-256color")
        #expect(env["LANG"] == "en_US.UTF-8")
    }

    @Test func varOlanDilAyariKorunur() {
        #expect(ProcessEnvironment.make(from: ["LANG": "tr_TR.UTF-8"], configDir: nil)["LANG"] == "tr_TR.UTF-8")
        // İstem önerisi yalnızca istenince açılır; devralınan değer taşınmaz.
        let key = ProcessEnvironment.promptSuggestionKey
        #expect(ProcessEnvironment.make(from: [key: "1"], configDir: nil)[key] == nil)
        #expect(ProcessEnvironment.make(from: [:], configDir: nil, promptSuggestions: true)[key] == "1")
        #expect((try? JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)))?.promptSuggestions == true)
        var quiet = Preferences()
        quiet.promptSuggestions = false
        #expect((try? JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(quiet)))?.promptSuggestions == false)
    }

    @Test @MainActor func dosyaYoluMenusuAcmaGostermeVeKopyalamaSunar() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "kokpit-menu-\(UUID().uuidString).png")
        try Data([0x89, 0x50, 0x4E, 0x47]).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let view = KokpitTerminalView(frame: .zero)
        let link = try #require(FileLink.resolve(file.path(percentEncoded: false), directory: "/"))
        let titles = view.menu(for: link).items.map(\.title)
        #expect(titles.contains("Finder’da göster"))
        #expect(titles.contains("Yolu kopyala"))
        #expect(!titles.contains { $0.hasPrefix("VS Code") })
        view.editor = .vscode
        #expect(view.menu(for: link).items.map(\.title).contains("VS Code ile aç"))
        #expect(!titles.contains("Dosyalar panelinde aç"))
        view.onPanelFileLink = { _ in }
        #expect(view.menu(for: link).items.first?.title == "Dosyalar panelinde aç")
    }

    @Test @MainActor func optionTusuVarsayilandaKarakterYazarOklardaMetaKalir() throws {
        #expect((try? JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)))?.optionKey == .characters)
        var meta = Preferences()
        meta.optionKey = .leftMeta
        #expect((try? JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(meta)))?.optionKey == .leftMeta)
        let view = KokpitTerminalView(frame: .zero)
        OptionKey.characters.apply(to: view)
        #expect(!view.optionAsMetaKey && view.optionAsMetaKeyForFunctionalKeys)
        OptionKey.rightMeta.apply(to: view)
        #expect(view.optionAsMetaKey && view.optionAsMetaSide == .right)
        OptionKey.meta.apply(to: view)
        #expect(view.optionAsMetaKey && view.optionAsMetaSide == .both)
    }

    @Test @MainActor func uzakSekmeYenidenAcilincaSonEkraniHemenGosterir() {
        let connection = RemoteMacConnection(pairing: .init(host: "100.64.0.9", port: 1, token: "t", name: "Mac"))
        let session = UUID()
        let first = NSObject(), second = NSObject()
        var shown: [(Data, Bool)] = []
        connection.subscribe(session, owner: first) { data, reset, _, _ in shown.append((data, reset)) }
        #expect(shown.isEmpty)
        connection.unsubscribe(session, owner: first, screen: Data("ekran".utf8))
        connection.subscribe(session, owner: second) { data, reset, _, _ in shown.append((data, reset)) }
        #expect(shown.count == 1 && shown.first?.0 == Data("ekran".utf8) && shown.first?.1 == true)
        // Bağlı değilken yükleniyor gösterilmez; bağlantı uyarısı zaten görünür.
        #expect(connection.loading.isEmpty)
    }

    @Test func isaretcininAltindakiSozcukAyraclaraKadarAlinir() {
        let cells = Array("bak: `FileLink.swift:42`, (src/lib) ve │x.md").map(String.init)
        let at = { (text: String) in cells.joined().range(of: text).map { cells.joined().distance(from: cells.joined().startIndex, to: $0.lowerBound) }! }
        #expect(KokpitTerminalView.word(in: cells, at: at("Link")) == "FileLink.swift:42")
        #expect(KokpitTerminalView.word(in: cells, at: at("lib")) == "src/lib")
        #expect(KokpitTerminalView.word(in: cells, at: at("x.md")) == "x.md")
        #expect(KokpitTerminalView.word(in: cells, at: at(" ve")) == nil)
    }

    @Test func goreliYolKlasorunIcindekiDosyadaSatiriylaVerilir() {
        #expect(FileLink(path: "/p/src/a.swift", line: 42).relativePath(to: "/p") == "src/a.swift:42")
        #expect(FileLink(path: "/p/src/a.swift").relativePath(to: "/p/") == "src/a.swift")
        #expect(FileLink(path: "/pp/a.swift").relativePath(to: "/p") == nil)
        #expect(FileLink(path: "/x/a.swift").relativePath(to: "") == nil)
    }

    @Test @MainActor func webAdresiMenusuTarayicidaAcmaVeKopyalamaSunar() throws {
        let view = KokpitTerminalView(frame: .zero)
        #expect(KokpitTerminalView.webURL(from: "https://example.com/a?b=1")?.host() == "example.com")
        #expect(KokpitTerminalView.webURL(from: "mailto:a@example.com") == nil)
        #expect(KokpitTerminalView.webURL(from: "ftp://example.com") == nil)
        #expect(view.menu(forLink: "ssh://example.com") == nil)
        let titles = try #require(view.menu(forLink: "https://example.com")).items.map(\.title)
        #expect(titles.contains("Bağlantıyı kopyala"))
        #expect(!titles.contains("Kokpit tarayıcısında aç"))
        view.onLocalLink = { _ in }
        #expect(try #require(view.menu(forLink: "https://example.com")).items.first?.title == "Kokpit tarayıcısında aç")
    }

    @Test func resimDestegiYalnizcaClaudeSekmesineSoylenir() {
        let key = ProcessEnvironment.terminalImagesKey
        #expect(ProcessEnvironment.make(from: [key: "1"], configDir: nil)[key] == nil)
        #expect(ProcessEnvironment.make(from: [:], configDir: nil, terminalImages: true)[key] == "1")
    }

    @Test func claudeSekmesiCikincaKabukKalir() {
        #expect(ProcessEnvironment.arguments(for: .shell, shell: "/bin/zsh") == ["-l", "-i"])
        #expect(ProcessEnvironment.arguments(for: .claude, shell: "/bin/zsh") == ["-l", "-i", "-c", "command claude; exec '/bin/zsh' -l -i"])
        #expect(ProcessEnvironment.arguments(for: .claude, shell: "/bin/zsh", settingsPath: "/tmp/a b/hooks.json")
            == ["-l", "-i", "-c", "command claude --settings '/tmp/a b/hooks.json'; exec '/bin/zsh' -l -i"])
    }

    @Test func hookDegiskenleriYalnizcaBaglamVerilinceEklenir() {
        let id = UUID()
        let hook = HookContext(settingsPath: "/tmp/hooks.json", eventFilePath: "/tmp/events.log")
        let with = ProcessEnvironment.make(from: ["KOKPIT_SESSION": "eski"], configDir: nil, sessionID: id, hook: hook)
        #expect(with["KOKPIT_SESSION"] == id.uuidString)
        #expect(with["KOKPIT_EVENT_FILE"] == "/tmp/events.log")
        let without = ProcessEnvironment.make(from: ["KOKPIT_SESSION": "eski", "KOKPIT_EVENT_FILE": "/x"], configDir: nil)
        #expect(without["KOKPIT_SESSION"] == nil)
        #expect(without["KOKPIT_EVENT_FILE"] == nil)
        #expect(ProcessEnvironment.shell(from: [:]) == "/bin/zsh")
        #expect(ProcessEnvironment.shell(from: ["SHELL": "/opt/homebrew/bin/fish"]) == "/opt/homebrew/bin/fish")
    }
}

struct HookEventTests {
    private let id = UUID()

    @Test func satirOlayaCevrilir() {
        #expect(HookEvent.parse("\(id)\tStop") == HookEvent(sessionID: id, name: .stop))
        let line = "\(id)\tNotification\t" + #"{"message":"Claude needs your permission to use Bash","notification_type":"permission_prompt"}"#
        #expect(HookEvent.parse(line) == HookEvent(sessionID: id, name: .notification, notificationType: "permission_prompt", message: "Claude needs your permission to use Bash"))
        #expect(HookEvent.parse("bozuk\tStop") == nil)
        #expect(HookEvent.parse("\(id)\tBilinmeyen") == nil)
        #expect(HookEvent.parse("") == nil)
    }

    @Test func durumOlaylarlaIlerler() {
        func event(_ name: HookEvent.Name, type: String? = nil, message: String? = nil) -> HookEvent {
            HookEvent(sessionID: id, name: name, notificationType: type, message: message)
        }
        var status = SessionStatus.idle
        status = status.applying(event(.userPromptSubmit)); #expect(status == .working)
        status = status.applying(event(.preToolUse)); #expect(status == .working)
        status = status.applying(event(.notification, type: "permission_prompt", message: "izin")); #expect(status == .waiting("izin"))
        status = status.applying(event(.postToolUse)); #expect(status == .working)
        status = status.applying(event(.stop)); #expect(status == .done)
        // Tur bittikten sonraki boşta bildirimi "bitti"yi ezmez.
        status = status.applying(event(.notification, type: "idle_prompt")); #expect(status == .done)
        status = status.applying(event(.notification, message: "Claude is waiting for your input")); #expect(status == .done)
        status = status.applying(event(.sessionEnd)); #expect(status == .idle)
    }

    @Test func hookAyarlariHerOlayIcinKomutIcerir() throws {
        let root = try #require(try JSONSerialization.jsonObject(with: HookBridge.settingsJSON()) as? [String: Any])
        let hooks = try #require(root["hooks"] as? [String: Any])
        #expect(Set(hooks.keys) == Set(HookEvent.Name.allCases.map(\.rawValue)))
        #expect(HookBridge.command(for: .stop).hasSuffix("exit 0"))
        #expect(HookBridge.command(for: .stop).contains("tr -d") == false)
        #expect(HookBridge.command(for: .notification).contains("tr -d"))
    }

    /// Hook'un yazdığı satır gerçek kabukla denenir: klasör gelir, alt ajanın klasörü gelmez.
    @Test func hookClaudeunOAnkiKlasorunuYazar() throws {
        let files = FileManager.default, folder = files.temporaryDirectory.resolvingSymlinksInPath().appending(path: "kokpit hook-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        let log = folder.appending(path: "events.log"), id = UUID()
        func run(_ name: HookEvent.Name, _ input: String) throws -> HookEvent? {
            try? files.removeItem(at: log)
            let process = Process(), pipe = Pipe()
            process.executableURL = URL(filePath: "/bin/sh")
            process.arguments = ["-c", HookBridge.command(for: name)]
            process.currentDirectoryURL = folder
            process.environment = ["PATH": "/usr/bin:/bin", "KOKPIT_SESSION": id.uuidString, "KOKPIT_EVENT_FILE": log.path(percentEncoded: false)]
            process.standardInput = pipe
            try process.run()
            pipe.fileHandleForWriting.write(Data(input.utf8))
            try pipe.fileHandleForWriting.close()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
            let text = try String(contentsOf: log, encoding: .utf8)
            #expect(text.filter { $0 == "\n" }.count == 1)
            return HookEvent.parse(text.dropLast())
        }
        for name in [HookEvent.Name.userPromptSubmit, .postToolUse, .stop] {
            let directory = try #require(try run(name, #"{"cwd":"/x","tool_response":"{\"agent_id\":\"a\"}"}"#)?.directory)
            #expect(URL(filePath: directory).resolvingSymlinksInPath().lastPathComponent == folder.lastPathComponent)
        }
        let agent = try #require(try run(.postToolUse, #"{"cwd":"/x","agent_id":"a1"}"#))
        #expect(agent.name == .postToolUse && agent.directory == nil)
        #expect(HookEvent.parse("\(id.uuidString)\tSessionStart\t{\"cwd\":\"/tmp/a\"}")?.directory == "/tmp/a")
        #expect(HookEvent.parse("\(id.uuidString)\tStop\tgoreli")?.directory == nil)
    }

    /// Claude oturum sırasında başka bir worktree'ye geçince Git bilgisi onu izler; sekmenin kendi klasörü değişmez.
    @MainActor @Test func gitBilgisiClaudeunGectigiWorktreeyiIzler() async throws {
        let root = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "kokpit-gecis-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let repo = root.appending(path: "repo"), tree = root.appending(path: "is"), other = root.appending(path: "baska")
        for folder in [repo.appending(path: "alt"), other] { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }
        func path(_ url: URL) -> String { url.path(percentEncoded: false) }
        for (arguments, folder) in [(["init", "-q"], repo), (["init", "-q"], other),
                                    (["-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-q", "--allow-empty", "-m", "ilk"], repo),
                                    (["worktree", "add", "-q", path(tree), "-b", "is"], repo)] {
            #expect(await GitService.run(arguments, in: path(folder)).ok)
        }
        #expect(GitService.isLinkedWorktree(path(tree)) && !GitService.isLinkedWorktree(path(repo)) && !GitService.isLinkedWorktree(path(root)))

        let store = WorkspaceStore(fileURL: root.appending(path: "workspace.json"))
        store.addProject(at: repo)
        let id = try #require(store.addSession(.claude))
        let treeRoot = try #require(GitService.workTreeRoot(of: path(tree)))
        func git() throws -> String { store.gitDirectory(of: try #require(store.activeSession), in: try #require(store.selectedProject)) }
        func work(_ name: HookEvent.Name, _ directory: String?) { store.apply(HookEvent(sessionID: id, name: name, directory: directory)) }
        let home = try git()

        work(.userPromptSubmit, path(repo.appending(path: "alt")))
        #expect(try git() == home)
        work(.postToolUse, path(tree))
        #expect(try git() == treeRoot)
        #expect(store.directory(of: try #require(store.activeSession), in: try #require(store.selectedProject)) == home)
        #expect(store.isClaudeWorking(in: path(tree)) && !store.isClaudeWorking(in: path(repo)))
        // Klasör bildirmeyen olay (alt ajan) yeri değiştirmez; başka bir repoya geçiş izlenmez.
        work(.postToolUse, nil)
        #expect(try git() == treeRoot)
        work(.postToolUse, path(other))
        #expect(try git() == home)
        work(.stop, path(tree))
        #expect(try git() == treeRoot)
        work(.sessionEnd, nil)
        #expect(try git() == home)
    }

    /// Bir worktree'de alınan tur görüntüsü ötekinde gösterilmez ve aralığı oradaki turla bitmez.
    @MainActor @Test func turKaydiCalismaKopyasinaBaglidir() {
        let log = TurnLog(), id = UUID()
        log.append("a1", for: id, root: "/a"); log.append("b1", for: id, root: "/b"); log.append("a2", for: id, root: "/a")
        #expect(log.range(of: 1, in: id)?.to == "a2")
        #expect(log.range(of: 2, in: id).map { $0.to == nil } == true)
        #expect(log.turns(of: id, in: "/yok-boyle-bir-klasor").isEmpty)
        log.truncate(id, from: 1)
        #expect(log.turns[id]?.map(\.tree) == ["b1"])
    }
}

@MainActor
struct SessionStatusStoreTests {
    private func makeStore() throws -> (WorkspaceStore, Session.ID, Session.ID) {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json"))
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let background = try #require(store.addSession(.claude))
        let front = try #require(store.addSession(.claude))
        return (store, background, front)
    }

    @Test func arkadakiOturumDikkatIsterOndekiIstemez() throws {
        let (store, background, front) = try makeStore()
        var attention: [Session.ID] = []
        store.onAttention = { _, session, _ in attention.append(session.id) }

        store.apply(HookEvent(sessionID: front, name: .stop))
        #expect(store.status(of: front) == .idle)
        store.apply(HookEvent(sessionID: background, name: .userPromptSubmit))
        store.apply(HookEvent(sessionID: background, name: .stop))
        #expect(store.status(of: background) == .done)
        #expect(attention == [background])
        #expect(store.statusEntries.map(\.id) == [background])
    }

    @Test func uygulamaArkadaykenOndekiSekmeDeBildirir() throws {
        let (store, _, front) = try makeStore()
        var attention = 0
        store.onAttention = { _, _, _ in attention += 1 }
        store.isAppActive = false
        store.apply(HookEvent(sessionID: front, name: .notification, notificationType: "permission_prompt", message: "izin"))
        #expect(attention == 1)
        #expect(store.waitingCount == 1)
        // Öne gelmek bekleyen izni çözmez; yalnızca "bitti" görülmüş sayılır.
        store.isAppActive = true
        #expect(store.status(of: front) == .waiting("izin"))
    }

    @Test func sekmeyeGidinceBittiDurumuKalkar() throws {
        let (store, background, _) = try makeStore()
        store.apply(HookEvent(sessionID: background, name: .stop))
        #expect(store.status(of: background) == .done)
        store.reveal(background)
        #expect(store.status(of: background) == .idle)
        #expect(store.activeSession?.id == background)
    }

    /// Kural sekmeye değil klasöre bağlıdır: aynı çalışma kopyasındaki başka bir proje ya da sekme de sayılır, worktree sayılmaz.
    @Test func claudeKuraliCalismaKopyasinaBaglidir() throws {
        let files = FileManager.default, root = files.temporaryDirectory.appending(path: "kokpit-claude-\(UUID().uuidString)")
        defer { try? files.removeItem(at: root) }
        let repo = root.appending(path: "ust/repo"), tree = root.appending(path: "repo-worktrees/is"), other = root.appending(path: "baska")
        for folder in [repo.appending(path: ".git"), repo.appending(path: "alt"), other.appending(path: ".git"), tree] {
            try files.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        try Data("gitdir: \(repo.path(percentEncoded: false))/.git/worktrees/is\n".utf8).write(to: tree.appending(path: ".git"))
        func path(_ url: URL) -> String { url.path(percentEncoded: false) }
        let store = WorkspaceStore(fileURL: root.appending(path: "workspace.json"))
        func work(_ id: Session.ID, _ name: HookEvent.Name) { store.apply(HookEvent(sessionID: id, name: name)) }

        let project = store.addProject(at: repo), claude = try #require(store.addSession(.claude))
        let inTree = try #require(store.addSession(.claude, worktreePath: path(tree), branch: "is"))
        let below = store.addProject(at: repo.appending(path: "alt"))
        #expect(!store.isClaudeWorking(in: path(repo)))
        work(claude, .userPromptSubmit)
        #expect(store.selectedProjectID == below && store.isClaudeWorking(in: path(repo)) && store.isClaudeWorking(in: path(repo.appending(path: "alt"))))
        #expect(!store.isClaudeWorking(in: path(tree)) && !store.isClaudeWorking(in: path(other)))
        work(claude, .stop); work(inTree, .userPromptSubmit)
        #expect(!store.isClaudeWorking(in: path(repo)) && store.isClaudeWorking(in: path(tree)))
        work(inTree, .stop)

        // Bildirim, çalışma kopyasını gösteren sekmeye götürür; tanınmayan klasör hiçbir projeye gitmez.
        #expect(store.gitPlace(for: path(tree))?.session?.id == inTree)
        store.showGit(in: path(tree))
        #expect(store.selectedProjectID == project && store.activeSession?.id == inTree && store.selectedProject?.showsHistory == true)
        #expect(store.gitPlace(for: path(other)) == nil)

        // Repo olmayan üst klasörde çalışan Claude altındaki repolara dokunabilir.
        let parent = store.addProject(at: root.appending(path: "ust")), above = try #require(store.addSession(.claude))
        work(above, .userPromptSubmit)
        #expect(store.isClaudeWorking(in: path(repo)) && !store.isClaudeWorking(in: path(tree)))
        store.removeProject(project); store.removeProject(below)
        #expect(store.gitPlace(for: path(repo))?.project.id == parent)
    }

    @Test func genelBakisAcikkenHicbirSekmeOndeSayilmaz() throws {
        let (store, _, front) = try makeStore()
        store.showsOverview = true
        store.apply(HookEvent(sessionID: front, name: .stop))
        #expect(store.status(of: front) == .done)
        store.reveal(front)
        #expect(store.showsOverview == false)
        #expect(store.status(of: front) == .idle)
    }

    @Test func kapananVeBilinmeyenOturumunDurumuTutulmaz() throws {
        let (store, background, _) = try makeStore()
        store.apply(HookEvent(sessionID: background, name: .userPromptSubmit))
        store.closeSession(background)
        #expect(store.statusEntries.isEmpty)
        store.apply(HookEvent(sessionID: UUID(), name: .stop))
        #expect(store.statusEntries.isEmpty)
    }
}

struct HistoryTests {
    private func temporaryHome() throws -> URL {
        let home = FileManager.default.temporaryDirectory.appending(path: "kokpit-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return URL(filePath: HistoryReader.resolved(home.path(percentEncoded: false)))
    }

    private func write(_ lines: [String], id: String, project: String, configDir: String?, home: URL, age: TimeInterval) throws {
        let directory = HistoryReader.directory(projectPath: project, configDir: configDir, home: home)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "\(id).jsonl")
        try Data(lines.joined(separator: "\n").utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: file.path(percentEncoded: false))
    }

    @Test func projeYoluKlasorAdinaCevrilir() {
        #expect(HistoryReader.encodedDirectoryName(for: "/Users/ornek/Studio Projects/.gizli_proje") == "-Users-ornek-Studio-Projects--gizli-proje")
        #expect(HistoryReader.encodedDirectoryName(for: "/tmp/çalışma") == "-tmp--al--ma")
    }

    @Test func konusmalarYenidenEskiyeVeIlkIletiyleListelenir() throws {
        let home = try temporaryHome()
        let project = home.appending(path: "proje").path(percentEncoded: false)
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        try write([
            #"{"type":"session-owner","sessionId":"a"}"#,
            #"{"type":"user","isMeta":true,"message":{"content":"meta"}}"#,
            #"{"type":"user","message":{"content":"<command-name>/clear</command-name>"}}"#,
            #"{"type":"user","message":{"content":"  Testleri düzelt\nikinci satır"}}"#,
        ], id: "eski", project: project, configDir: nil, home: home, age: 3600)
        try write([
            #"{"type":"user","isSidechain":true,"message":{"content":"alt görev"}}"#,
            #"{"type":"user","message":{"content":[{"type":"image"},{"type":"text","text":"Giriş hatasını bul"}]}}"#,
        ], id: "yeni", project: project, configDir: nil, home: home, age: 60)
        try write([#"{"type":"queue-operation"}"#], id: "bos", project: project, configDir: nil, home: home, age: 10)

        let found = HistoryReader.conversations(projectPath: project, configDir: nil, home: home)
        #expect(found.map(\.id) == ["yeni", "eski"])
        #expect(found.map(\.title) == ["Giriş hatasını bul", "Testleri düzelt"])
        #expect(HistoryReader.exists(id: "eski", projectPath: project, configDir: nil, home: home))
        #expect(HistoryReader.exists(id: "yok", projectPath: project, configDir: nil, home: home) == false)
        // Başka hesabın klasöründe bu konuşmalar yoktur.
        let other = home.appending(path: ".claude-is").path(percentEncoded: false)
        #expect(HistoryReader.conversations(projectPath: project, configDir: other, home: home).isEmpty)
    }

    @Test func esitlemeKopyalariKonusmaSayilmaz() throws {
        let home = try temporaryHome()
        let project = home.appending(path: "proje").path(percentEncoded: false)
        let id = "77f3aae8-4b27-4532-a6ff-d44b0f38e196"
        let line = [#"{"type":"user","message":{"content":"Özet ekranına komisyonu ekle"}}"#]
        try write(line, id: id, project: project, configDir: nil, home: home, age: 60)
        for copy in ["\(id).sync-conflict-20261223-090948-ABCDEF1", "\(id) (conflicted copy 2026-12-23)", "\(id) 2"] {
            try write(line, id: copy, project: project, configDir: nil, home: home, age: 30)
        }
        #expect(HistoryReader.conversations(projectPath: project, configDir: nil, home: home).map(\.id) == [id])
        #expect(HistoryReader.isRecord(URL(filePath: "/p/agent-a1b2c3d4e5f6.jsonl")))
        #expect(!HistoryReader.isRecord(URL(filePath: "/p/agent-a1b2c3d4e5f6.sync-conflict-20261223-090948-ABCDEF1.jsonl")))
        #expect(!HistoryReader.isRecord(URL(filePath: "/p/\(id).meta.json")))
        let root = home.appending(path: ".claude/projects")
        #expect(ConversationSearch.conversationFiles(in: root).map { URL(filePath: $0.path).lastPathComponent } == ["\(id).jsonl"])
    }

    @Test func oncekiOturumlarTumHesaplardanAcikOlanlarHaricListelenir() throws {
        let home = try temporaryHome()
        let project = home.appending(path: "proje").path(percentEncoded: false)
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        let personal = Account(name: "Kişisel")
        let work = Account(name: "İş", configDir: home.appending(path: ".claude-is").path(percentEncoded: false))
        let line = { (text: String) in #"{"type":"user","message":{"content":"\#(text)"}}"# }
        try write([line("Eski iş")], id: "eski", project: project, configDir: nil, home: home, age: 7200)
        try write([line("Açık sekme")], id: "acik", project: project, configDir: nil, home: home, age: 30)
        try write([line("Raporu güncelle")], id: "rapor", project: project, configDir: work.configDir, home: home, age: 600)
        try write([line("Bir şey daha")], id: "baska", project: project, configDir: nil, home: home, age: 3000)

        let found = HistoryReader.recent(projectPath: project, accounts: [personal, work], excluding: ["acik"], home: home)
        #expect(found.map(\.conversationID) == ["rapor", "baska", "eski"])
        #expect(found.map(\.account) == [work.id, personal.id, personal.id])
        #expect(HistoryReader.recent(projectPath: project, accounts: [personal, work], excluding: [], home: home, limit: 2)
            .map(\.conversationID) == ["acik", "rapor"])
    }

    @Test func paylasilanKonusmaKlasoruBirKezListelenir() throws {
        let home = try temporaryHome()
        let project = home.appending(path: "proje").path(percentEncoded: false)
        try FileManager.default.createDirectory(atPath: project, withIntermediateDirectories: true)
        let line = #"{"type":"user","message":{"content":"Ortak konuşma"}}"#
        let main = Account(name: "Ana")
        try write([line], id: "ortak", project: project, configDir: nil, home: home, age: 60)
        // İkinci hesabın konuşma klasörü ana hesabınkine bağlantı.
        let shared = Account(name: "Paylaşan", configDir: home.appending(path: ".claude-paylasan").path(percentEncoded: false))
        try FileManager.default.createDirectory(atPath: shared.configDir!, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: shared.configDir! + "/projects",
                                                   withDestinationPath: home.appending(path: ".claude/projects").path(percentEncoded: false))
        // Üçüncü hesapta aynı kimlikli ayrı bir kopya var: o ayrı bir konuşmadır.
        let copy = Account(name: "Kopya", configDir: home.appending(path: ".claude-kopya").path(percentEncoded: false))
        try write([line], id: "ortak", project: project, configDir: copy.configDir, home: home, age: 120)

        let accounts = [main, shared, copy]
        let plain = HistoryReader.recent(projectPath: project, accounts: accounts, excluding: [], home: home)
        #expect(plain.map(\.account) == [main.id, copy.id])
        let preferred = HistoryReader.recent(projectPath: project, accounts: accounts, excluding: [], preferred: shared.id, home: home)
        #expect(preferred.map(\.account) == [shared.id, copy.id])
    }

    @Test func aramadaPaylasilanKayitBirKezKalir() {
        let main = UUID(), shared = UUID(), other = UUID()
        let hit = { (file: String, directory: String) in
            SearchHit(conversationID: "k", directory: directory, title: "t", snippet: "", modified: .now, file: file)
        }
        let results: [(hit: SearchHit, account: Account.ID)] = [
            (hit("/k/ana/k.jsonl", "/p/bir"), main), (hit("/k/ana/k.jsonl", "/p/bir"), shared), (hit("/k/diger/k.jsonl", "/p/iki"), other),
        ]
        #expect(ConversationSearch.distinct(results) { _ in nil }.map(\.account) == [main, other])
        #expect(ConversationSearch.distinct(results) { _ in shared }.map(\.account) == [shared, other])
    }

    @Test func oncekiOturumMenuSatiriKisaltilirVeHesapAdiEklenir() {
        let now = Date(timeIntervalSince1970: 1_000_000)
        let item = RecentConversation(conversationID: "a", title: String(repeating: "x", count: 80), modified: now.addingTimeInterval(-7200),
                                      account: UUID(), accountName: "İş")
        let long = String(repeating: "x", count: 59) + "…"
        #expect(item.menuTitle(showsAccount: false, now: now) == "\(long) · 2 sa. önce")
        #expect(item.menuTitle(showsAccount: true, now: now) == "\(long) · 2 sa. önce · İş")
        var short = item
        short.title = "Kısa başlık"
        short.modified = now.addingTimeInterval(-86_400)
        // Sistem dili ne olursa olsun Türkçe.
        #expect(short.menuTitle(showsAccount: false, now: now) == "Kısa başlık · dün")
    }

    @Test func terminalBasligindakiDonenSimgeAtilir() {
        #expect(WorkspaceStore.stableTitle("⠂ Kokpit reposu kurulumu") == "Kokpit reposu kurulumu")
        #expect(WorkspaceStore.stableTitle("⠐ Kokpit reposu kurulumu") == "Kokpit reposu kurulumu")
        #expect(WorkspaceStore.stableTitle("✳ Claude Code") == "Claude Code")
        #expect(WorkspaceStore.stableTitle("zsh") == "zsh")
        #expect(WorkspaceStore.stableTitle("~/Projects/tak") == "~/Projects/tak")
        #expect(WorkspaceStore.stableTitle("✳") == "✳")
        // Yalnızca simge ve ardındaki boşluk atılır; başka işaretler başlığın parçasıdır.
        #expect(WorkspaceStore.stableTitle("✔ build") == "✔ build")
        #expect(WorkspaceStore.stableTitle("➜ proje") == "➜ proje")
        #expect(WorkspaceStore.stableTitle("*scratch*") == "*scratch*")
        #expect(WorkspaceStore.stableTitle("· ⠂ x") == "⠂ x")
    }

    @MainActor @Test func ayniCanliBaslikYenidenYazilmaz() throws {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json"))
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let claude = try #require(store.addSession(.claude))
        let shell = try #require(store.addSession(.shell))
        store.setLiveTitle("⠂ Görev", for: claude)
        #expect(store.liveTitles[claude] == "Görev")
        store.setLiveTitle("⠐ Görev", for: claude)
        #expect(store.liveTitles[claude] == "Görev")
        // Kabuk sekmesinin başlığı olduğu gibi kalır.
        store.setLiveTitle("* derleme", for: shell)
        #expect(store.liveTitles[shell] == "* derleme")
    }

    @Test func sekmeninNasilBaslayacagiDosyayaGoreSecilir() {
        let id = UUID()
        let own = id.uuidString.lowercased()
        #expect(ClaudeLaunch.decide(sessionID: id, conversationID: nil) { _ in false } == .fresh(id: own))
        #expect(ClaudeLaunch.decide(sessionID: id, conversationID: nil) { $0 == own } == .resume(id: own))
        #expect(ClaudeLaunch.decide(sessionID: id, conversationID: "abc") { $0 == "abc" } == .resume(id: "abc"))
        #expect(ClaudeLaunch.decide(sessionID: id, conversationID: "abc") { _ in false } == .plain)
    }

    @Test func birakilanDosyaYoluKabugaGoreKacirilir() {
        #expect(KokpitTerminalView.shellEscaped("/tmp/ekran.png") == "/tmp/ekran.png")
        #expect(KokpitTerminalView.shellEscaped("/tmp/Ekran Resmi 2026-12-22 (1).png") == #"/tmp/Ekran\ Resmi\ 2026-12-22\ \(1\).png"#)
        #expect(KokpitTerminalView.shellEscaped("/tmp/a'b&c$d.png") == #"/tmp/a\'b\&c\$d.png"#)
        #expect(KokpitTerminalView.shellEscaped("/tmp/çalışma/görsel.png") == "/tmp/çalışma/görsel.png")
        let urls = [URL(filePath: "/tmp/bir.png"), URL(filePath: "/tmp/iki dosya.jpg"), URL(string: "https://ornek.com/x.png")!]
        #expect(KokpitTerminalView.dropText(for: urls) == #"/tmp/bir.png /tmp/iki\ dosya.jpg "#)
        #expect(KokpitTerminalView.dropText(for: [URL(string: "https://ornek.com/x.png")!]) == nil)
        // Satır başı kaçırılamaz; yapıştırma kipi kapalı kabukta Enter sayılırdı. Böyle dosya atlanır.
        #expect(KokpitTerminalView.dropText(for: [URL(filePath: "/tmp/a\rrm.png"), URL(filePath: "/tmp/b.png")]) == "/tmp/b.png ")
        #expect(KokpitTerminalView.dropText(for: [URL(filePath: "/tmp/satir\nsonu.png")]) == nil)
    }

    @MainActor @Test func yalnizcaGorunenTerminalBirakilaniAlir() {
        let view = KokpitTerminalView(frame: .zero)
        #expect(view.registeredDraggedTypes.isEmpty)
        view.acceptsDrops = true
        #expect(view.registeredDraggedTypes.contains(.fileURL))
        #expect(view.registeredDraggedTypes.contains(.png))
        view.acceptsDrops = false
        #expect(view.registeredDraggedTypes.isEmpty)
    }

    @MainActor @Test func gosterilenTerminalPencereGorunmezBildirilseDeCizer() async throws {
        let view = KokpitTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        // Ekrana hiç getirilmeyen pencere macOS'e göre görünmezdir.
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        defer { window.contentView = nil }
        #expect(!window.occlusionState.contains(.visible))
        // Gizli sekmenin çıktısı bekler; sekme gösterilince pencere hâlâ görünmez bildirildiği halde çizilir.
        let frames = view.diagnostics.frames
        view.feed(text: "a")
        try await Task.sleep(for: .milliseconds(400))
        #expect(view.diagnostics.frames == frames)
        view.isShown = true
        #expect(view.acceptsDrops)
        let until = ContinuousClock.now + .seconds(5)
        while ContinuousClock.now < until, view.diagnostics.frames == frames { try await Task.sleep(for: .milliseconds(10)) }
        #expect(view.diagnostics.frames > frames)
        #expect(!window.occlusionState.contains(.visible))
        // Gizlenen sekme yeniden durur.
        view.isShown = false
        #expect(view.suspendsRenderingWhenNotVisible && !view.acceptsDrops)
    }

    /// Ayarlar penceresi sekme görselini 32 pt'ye gerer; daha küçüğü bulanık görünür.
    @MainActor @Test func ayarSekmesiSimgeleriGerilmedenCizilir() throws {
        for tab in SettingsTab.allCases where !tab.usesSystemSymbol {
            let image = try #require(NSImage(named: tab.image), "\(tab.image)")
            #expect(image.size == NSSize(width: 32, height: 32) && image.isTemplate, "\(tab.image)")
        }
        for tab in SettingsTab.allCases where tab.usesSystemSymbol {
            #expect(NSImage(systemSymbolName: tab.image, accessibilityDescription: nil) != nil, "\(tab.image)")
        }
    }

    @Test func yenidenBaslatmaUygulamaKapanincaAcar() throws {
        let args = Relaunch.arguments(pid: 4242, appPath: "/Applications/Kokpit Deneme.app")
        #expect(args.prefix(2) == ["/bin/sh", "-c"])
        #expect(args.suffix(2) == ["4242", "/Applications/Kokpit Deneme.app"])
        #expect(!args[2].contains("4242") && !args[2].contains("Kokpit Deneme"))

        // Betik izlediği süreç bitene kadar bekler, sonra açmayı dener; yol olmadığı için `open` hata verir.
        let sleeper = Process()
        sleeper.executableURL = URL(filePath: "/bin/sleep")
        sleeper.arguments = ["0.6"]
        try sleeper.run()
        let start = Date()
        let helper = Process()
        let call = Relaunch.arguments(pid: sleeper.processIdentifier, appPath: "/var/empty/kokpit-olmayan.app")
        helper.executableURL = URL(filePath: call[0])
        helper.arguments = Array(call.dropFirst())
        helper.standardError = FileHandle.nullDevice
        try helper.run()
        helper.waitUntilExit()
        sleeper.waitUntilExit()
        #expect(Date().timeIntervalSince(start) >= 0.5)
        #expect(helper.terminationStatus != 0)
    }

    @Test func baslatmaKomutuKonusmaKimliginiTasir() {
        #expect(ProcessEnvironment.arguments(for: .claude, shell: "/bin/zsh", launch: .fresh(id: "abc")).last == "command claude --session-id 'abc'; exec '/bin/zsh' -l -i")
        #expect(ProcessEnvironment.arguments(for: .claude, shell: "/bin/zsh", settingsPath: "/h.json", launch: .resume(id: "abc")).last
            == "command claude --settings '/h.json' --resume 'abc'; exec '/bin/zsh' -l -i")
        #expect(ProcessEnvironment.arguments(for: .shell, shell: "/bin/zsh", launch: .resume(id: "abc")) == ["-l", "-i"])
    }
}

struct PaletteTests {
    private let items = [
        PaletteItem(id: "1", group: .sessions, title: "Giriş hatası", subtitle: "ios-uygulama · çalışıyor", action: .overview),
        PaletteItem(id: "2", group: .history, title: "Ödeme testlerini yaz", subtitle: "web-sitesi", action: .overview),
        PaletteItem(id: "3", group: .commands, title: "Yeni Claude sekmesi", action: .newSession(.claude)),
    ]

    @Test func aramaAksanVeBuyukHarfeBakmaz() {
        #expect(PaletteItem.filter(items, query: "").count == 3)
        #expect(PaletteItem.filter(items, query: "GIRIS").map(\.id) == ["1"])
        #expect(PaletteItem.filter(items, query: "odeme web").map(\.id) == ["2"])
        #expect(PaletteItem.filter(items, query: "ios calisiyor").map(\.id) == ["1"])
        #expect(PaletteItem.filter(items, query: "yok").isEmpty)
    }
}

@MainActor
struct PaletteStoreTests {
    private func makeStore() -> WorkspaceStore {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json"))
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        return store
    }

    @Test func ayniKonusmaIkiSekmedeAcilmaz() throws {
        let store = makeStore()
        let first = try #require(store.addSession(.claude, conversationID: "abc"))
        try #require(store.addSession(.shell) != nil)
        let second = try #require(store.addSession(.claude, conversationID: "abc"))
        #expect(first == second)
        #expect(store.projects[0].sessions.count == 2)
        #expect(store.activeSession?.id == first)
        #expect(store.conversationID(of: store.projects[0].sessions[0]) == "abc")
        #expect(store.conversationID(of: store.projects[0].sessions[1]) == store.projects[0].sessions[1].id.uuidString.lowercased())
    }

    @Test func istemYalnizcaCalisanEtkinSekmeyeYazilir() throws {
        let store = makeStore()
        store.requestInput("merhaba")
        #expect(store.inputRequests.isEmpty)
        let id = try #require(store.addSession(.claude))
        store.requestInput("merhaba")
        #expect(store.inputRequests[id] == InputRequest(text: "merhaba"))
        store.consumeInput(for: id)
        #expect(store.inputRequests.isEmpty)
        store.markExited(id, .code(0))
        store.requestInput("merhaba")
        #expect(store.inputRequests.isEmpty)
    }

    @Test func istemlerKaydedilirVePaletKapaninncaOdakGeriVerilir() {
        let store = makeStore()
        store.addPrompt(title: "Test", text: "Testleri çalıştır")
        store.addPrompt(title: "", text: "boş ad eklenmez")
        #expect(store.prompts.map(\.title) == ["Test"])
        let token = store.focusToken
        store.isPaletteOpen = true
        #expect(store.focusToken == token)
        store.isPaletteOpen = false
        #expect(store.focusToken == token + 1)
        store.removePrompt(store.prompts[0].id)
        #expect(store.prompts.isEmpty)
    }
}

struct BrowserAddressTests {
    @Test func adresTamamlanir() {
        #expect(BrowserController.normalizedURL("localhost:3000")?.absoluteString == "http://localhost:3000")
        #expect(BrowserController.normalizedURL("127.0.0.1:8080/a")?.absoluteString == "http://127.0.0.1:8080/a")
        #expect(BrowserController.normalizedURL(" example.com ")?.absoluteString == "https://example.com")
        #expect(BrowserController.normalizedURL("https://example.com/x?y=1")?.absoluteString == "https://example.com/x?y=1")
    }

    @Test func httpDisindakiSemalarVeBosAdresAcilmaz() {
        #expect(BrowserController.normalizedURL("file:///etc/passwd") == nil)
        #expect(BrowserController.normalizedURL("javascript://alert(1)") == nil)
        #expect(BrowserController.normalizedURL("") == nil)
        #expect(BrowserController.normalizedURL("iki kelime") == nil)
    }
}

struct HTTPRequestTests {
    @Test func tamIstekAyrisir() {
        let raw = "POST /mcp HTTP/1.1\r\nHost: 127.0.0.1\r\nAuthorization: Bearer abc\r\nContent-Length: 2\r\n\r\n{}"
        let expected = HTTPRequest(method: "POST", path: "/mcp", headers: ["host": "127.0.0.1", "authorization": "Bearer abc", "content-length": "2"], body: Data("{}".utf8))
        #expect(HTTPRequest.parse(Data(raw.utf8)) == .request(expected))
    }

    @Test func eksikGovdeBeklenir() {
        #expect(HTTPRequest.parse(Data("POST /mcp HTTP/1.1\r\nContent-Length: 10\r\n\r\n{}".utf8)) == .incomplete)
        #expect(HTTPRequest.parse(Data("POST /mcp HTTP/1.1\r\nContent-Le".utf8)) == .incomplete)
    }

    @Test func bozukIstekReddedilir() {
        #expect(HTTPRequest.parse(Data("SELAM\r\n\r\n".utf8)) == .invalid)
        #expect(HTTPRequest.parse(Data("POST /mcp HTTP/1.1\r\nContent-Length: -4\r\n\r\n".utf8)) == .invalid)
    }
}

@MainActor
struct MCPProtocolTests {
    private func respond(_ message: [String: Any], output: ToolOutput = .text("tamam")) async -> [String: Any]? {
        await MCPProtocol.response(to: message) { _, _ in output }
    }

    @Test func baslangicVeAracListesi() async throws {
        let hello = try #require(await respond(["jsonrpc": "2.0", "id": 1, "method": "initialize", "params": ["protocolVersion": "2025-06-18"]]))
        let result = try #require(hello["result"] as? [String: Any])
        #expect(result["protocolVersion"] as? String == "2025-06-18")
        #expect((result["serverInfo"] as? [String: Any])?["name"] as? String == "kokpit-browser")

        let list = try #require(await respond(["jsonrpc": "2.0", "id": 2, "method": "tools/list"]))
        let tools = try #require((list["result"] as? [String: Any])?["tools"] as? [[String: Any]])
        #expect(tools.compactMap { $0["name"] as? String } == ["device_open", "device_screenshot", "device_tap", "device_swipe", "device_type", "device_press", "show_file",
                                                              "navigate", "read_page", "screenshot", "viewport", "click", "type_text", "console_messages",
                                                              "snapshot", "press_key", "scroll", "select_option", "upload_file", "wait_for", "inspect", "evaluate_js"])
    }

    @Test func bildirimeYanitVerilmez() async {
        #expect(await respond(["jsonrpc": "2.0", "method": "notifications/initialized"]) == nil)
    }

    @Test func aracSonucuVeHatasi() async throws {
        let ok = try #require(await respond(["jsonrpc": "2.0", "id": 3, "method": "tools/call", "params": ["name": "read_page"]]))
        let okResult = try #require(ok["result"] as? [String: Any])
        #expect(okResult["isError"] as? Bool == false)
        #expect((okResult["content"] as? [[String: Any]])?.first?["text"] as? String == "tamam")

        let failed = try #require(await respond(["jsonrpc": "2.0", "id": 4, "method": "tools/call", "params": ["name": "click"]], output: .failure("yok")))
        #expect((failed["result"] as? [String: Any])?["isError"] as? Bool == true)

        let image = try #require(await respond(["jsonrpc": "2.0", "id": 5, "method": "tools/call", "params": ["name": "screenshot"]], output: .image(Data([1, 2, 3]))))
        let part = try #require(((image["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first)
        #expect(part["type"] as? String == "image")
        #expect(part["data"] as? String == "AQID")
    }

    @Test func bilinmeyenYontemHataDoner() async throws {
        let response = try #require(await respond(["jsonrpc": "2.0", "id": 6, "method": "resources/list"]))
        #expect((response["error"] as? [String: Any])?["code"] as? Int == -32601)
    }
}

struct GitParsingTests {
    @Test func durumCiktisiAyrisir() {
        let files = GitService.parseStatus(" M a.swift\0?? yeni dosya.txt\0R  yeni.swift\0eski.swift\0A  b.swift\0")
        #expect(files == [
            ChangedFile(path: "a.swift", status: "M"),
            ChangedFile(path: "yeni dosya.txt", status: "??"),
            ChangedFile(path: "yeni.swift", status: "R", oldPath: "eski.swift"),
            ChangedFile(path: "b.swift", status: "A"),
        ])
    }

    @Test func satirSayilariAyrisir() {
        let counts = GitService.parseNumstat("3\t1\ta.swift\0-\t-\tresim.png\0")
        #expect(counts["a.swift"]?.0 == 3)
        #expect(counts["a.swift"]?.1 == 1)
        #expect(counts["resim.png"] != nil)
        #expect(counts["resim.png"]?.0 == nil)
    }

    @Test func farkSatirlariTurlereAyrilir() {
        let text = "diff --git a/a.swift b/a.swift\nindex 1..2 100644\n--- a/a.swift\n+++ b/a.swift\n@@ -1,2 +1,2 @@\n ortak\n-eski\n+yeni"
        let lines = GitService.parseDiff(text)
        #expect(lines.map(\.kind) == [.hunk, .context, .removed, .added])
        #expect(lines.map(\.text) == ["@@ -1,2 +1,2 @@", "ortak", "eski", "yeni"])
    }
}

/// Gerçek git ile geçici bir depoda çalışır.
struct GitRepositoryTests {
    private func makeRepository() async throws -> String {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-git-\(UUID().uuidString)/depo")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = URL(filePath: root.path(percentEncoded: false)).resolvingSymlinksInPath().path(percentEncoded: false)
        for arguments in [["init", "-b", "main"], ["config", "user.name", "Deneme"], ["config", "user.email", "deneme@ornek.com"], ["config", "commit.gpgsign", "false"]] {
            #expect(await GitService.run(arguments, in: path).ok)
        }
        try "bir\niki\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try await GitService.commitAll(message: "ilk", in: path)
        return path
    }

    @Test func degisikliklerOkunurVeCommitEdilir() async throws {
        let path = try await makeRepository()
        #expect(await GitService.changes(in: path) == ChangeSet(isRepository: true, branch: "main", files: []))

        try "bir\nüç\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try "yeni\n".write(toFile: path + "/b.txt", atomically: true, encoding: .utf8)
        let changes = await GitService.changes(in: path)
        #expect(changes.files == [ChangedFile(path: "a.txt", status: "M", added: 1, removed: 1), ChangedFile(path: "b.txt", status: "??")])
        #expect(await GitService.diff(of: changes.files[0], in: path).map(\.kind) == [.hunk, .context, .removed, .added])
        #expect(await GitService.diff(of: changes.files[1], in: path).first == DiffLine(id: 0, kind: .added, text: "yeni"))

        try await GitService.commitAll(message: "ikinci", in: path)
        #expect(await GitService.changes(in: path).files.isEmpty)
    }

    @Test func depoOlmayanKlasorBosDoner() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "kokpit-git-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        #expect(await GitService.changes(in: directory.path(percentEncoded: false)).isRepository == false)
    }

    @Test func worktreeAcilirBirlestirilirVeKaldirilir() async throws {
        let path = try await makeRepository()
        let worktree = try await GitService.addWorktree(named: "Ödeme Akışı", repository: path)
        #expect(worktree.branch == "claude/odeme-akisi")
        #expect(worktree.path.hasSuffix("/depo-worktrees/odeme-akisi"))
        #expect(await GitService.changes(in: worktree.path).branch == "claude/odeme-akisi")

        try "worktree\n".write(toFile: worktree.path + "/c.txt", atomically: true, encoding: .utf8)
        // Commit edilmemiş değişiklik varken worktree kaldırılmaz; dosya yerinde kalır.
        await #expect(throws: GitFailure.self) { try await GitService.removeWorktree(at: worktree.path, repository: path) }
        #expect(FileManager.default.fileExists(atPath: worktree.path + "/c.txt"))

        try await GitService.commitAll(message: "worktree işi", in: worktree.path)
        #expect(!FileManager.default.fileExists(atPath: path + "/c.txt"))
        try await GitService.merge(branch: worktree.branch, into: path)
        #expect(FileManager.default.fileExists(atPath: path + "/c.txt"))

        try await GitService.removeWorktree(at: worktree.path, repository: path)
        #expect(!FileManager.default.fileExists(atPath: worktree.path))
        // Dal silinmez.
        #expect(await GitService.run(["rev-parse", "--verify", "claude/odeme-akisi"], in: path).ok)
    }

    @Test func cakisanBirlestirmeGeriAlinir() async throws {
        let path = try await makeRepository()
        let worktree = try await GitService.addWorktree(named: "cakisma", repository: path)
        try "worktree\n".write(toFile: worktree.path + "/a.txt", atomically: true, encoding: .utf8)
        try await GitService.commitAll(message: "worktree", in: worktree.path)
        try "ana\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try await GitService.commitAll(message: "ana", in: path)

        await #expect(throws: GitFailure.self) { try await GitService.merge(branch: worktree.branch, into: path) }
        #expect(try String(contentsOfFile: path + "/a.txt", encoding: .utf8) == "ana\n")
        #expect(await GitService.changes(in: path).files.isEmpty)
    }
}

struct UsageTests {
    private func line(id: String, time: String, input: Int, output: Int, cacheWrite: Int = 0, cacheRead: Int = 0) -> String {
        #"{"type":"assistant","timestamp":"\#(time)","message":{"id":"\#(id)","usage":{"input_tokens":\#(input),"output_tokens":\#(output),"cache_creation_input_tokens":\#(cacheWrite),"cache_read_input_tokens":\#(cacheRead)}}}"#
    }

    @Test func yinelenenIletiBirKezSayilirVeEskiSatirlarAtlanir() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "kokpit-usage-\(UUID().uuidString)")
        let project = home.appending(path: ".claude/projects/-tmp-ornek")
        try FileManager.default.createDirectory(at: project, withIntermediateDirectories: true)
        let lines = [
            #"{"type":"user","timestamp":"2026-12-10T10:00:00.000Z","message":{"content":"usage kelimesi geçen ileti"}}"#,
            line(id: "m1", time: "2026-12-10T10:00:01.000Z", input: 10, output: 5, cacheWrite: 100, cacheRead: 1000),
            line(id: "m1", time: "2026-12-10T10:00:02.000Z", input: 10, output: 5, cacheWrite: 100, cacheRead: 1000),
            line(id: "m2", time: "2026-12-11T09:00:00.000Z", input: 1, output: 2),
            "bozuk satır \"usage\"",
        ]
        let file = project.appending(path: "a.jsonl")
        try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)

        #expect(UsageReader.usage(of: file) == TokenUsage(input: 11, output: 7, cacheWrite: 100, cacheRead: 1000))
        #expect(UsageReader.usage(of: file).processed == 118)
        let since = try #require(ISO8601DateFormatter().date(from: "2026-12-11T00:00:00Z"))
        #expect(UsageReader.usage(of: file, since: since) == TokenUsage(input: 1, output: 2))
        #expect(UsageReader.usage(configDir: nil, home: home, since: .distantPast) == TokenUsage(input: 11, output: 7, cacheWrite: 100, cacheRead: 1000))
        #expect(UsageReader.usage(configDir: home.appending(path: "yok").path(percentEncoded: false), home: home, since: .distantPast) == TokenUsage())
    }
}

@MainActor
struct PanelStoreTests {
    private func makeStore() -> (WorkspaceStore, URL) {
        let file = FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json")
        return (WorkspaceStore(fileURL: file), file)
    }

    @Test func yanPanelAcilirKuculurVeHatirlanir() throws {
        let (store, file) = makeStore()
        let projectID = store.addProject(at: URL(filePath: "/tmp/ornek"))
        // Yeni projede panel açıktır ve seçim ekranını gösterir.
        #expect(try store.side(of: #require(store.selectedProject)) == SidePanelState())
        store.toggleSideTab(.browser)
        store.toggleSideTab(.changes)
        store.setBrowserURL("http://localhost:3000/", for: projectID)

        let reopened = WorkspaceStore(fileURL: file)
        #expect(try reopened.side(of: #require(reopened.selectedProject)) == SidePanelState(tabs: [.browser, .changes], active: .changes))
        #expect(reopened.selectedProject?.browserURL == "http://localhost:3000/")
        // Görünen sekmenin kısayolu paneli küçültür, yeniden basınca aynı sekme açılır.
        reopened.toggleSideTab(.changes)
        #expect(reopened.selectedProject?.side?.isShrunk == true)
        reopened.toggleSideTab(.changes)
        #expect(try reopened.visibleSideTab(of: #require(reopened.selectedProject)) == .changes)
        reopened.closeSideTab(.changes, for: projectID)
        #expect(try reopened.visibleSideTab(of: #require(reopened.selectedProject)) == .browser)
    }

    @Test func sekmeYanaAlinirGeriVerilirVeKapanir() throws {
        let (store, _) = makeStore()
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let a = try #require(store.addSession(.shell)), b = try #require(store.addSession(.shell))
        let projectID = try #require(store.selectedProject?.id)
        store.selectSession(a, in: projectID)
        store.moveToSide(b)
        #expect(store.sideSession?.id == b)
        #expect(store.activeSession?.id == a)
        #expect(try store.mainSessions(of: #require(store.selectedProject)).map(\.id) == [a])
        store.returnToMain(b)
        #expect(store.sideSession == nil)
        #expect(try store.mainSessions(of: #require(store.selectedProject)).count == 2)
        store.moveToSide(b)
        store.closeSession(b)
        #expect(store.sideSession == nil)
        #expect(store.selectedProject?.side?.tabs.isEmpty == true)
    }

    @Test func calisanVeWorktreeliSekmeOnaysizKapanmaz() throws {
        let (store, _) = makeStore()
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let idle = try #require(store.addSession(.claude))
        let busy = try #require(store.addSession(.claude))
        let parallel = try #require(store.addSession(.claude, worktreePath: "/tmp/ornek-worktrees/deneme", branch: "claude/deneme"))
        store.apply(HookEvent(sessionID: busy, name: .userPromptSubmit))

        store.requestClose(busy)
        #expect(store.sessionPendingClose == busy)
        #expect(store.projects.first?.sessions.count == 3)
        store.requestClose(parallel)
        #expect(store.sessionPendingClose == parallel)
        #expect(store.closeWarning(for: parallel)?.contains("/tmp/ornek-worktrees/deneme") == true)

        store.requestClose(idle)
        #expect(store.projects.first?.sessions.map(\.id) == [busy, parallel])
        store.closeSession(parallel)
        #expect(store.sessionPendingClose == nil)
    }

    @Test func worktreeSekmesiKendiKlasorundeCalisir() throws {
        let (store, file) = makeStore()
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let plain = try #require(store.addSession(.claude))
        let parallel = try #require(store.addSession(.claude, worktreePath: "/tmp/ornek-worktrees/deneme", branch: "claude/deneme"))

        let reopened = WorkspaceStore(fileURL: file)
        let project = try #require(reopened.projects.first)
        let sessions = project.sessions
        #expect(reopened.directory(of: try #require(sessions.first(where: { $0.id == plain })), in: project) == "/tmp/ornek")
        #expect(reopened.directory(of: try #require(sessions.first(where: { $0.id == parallel })), in: project) == "/tmp/ornek-worktrees/deneme")
        #expect(reopened.project(containing: parallel)?.id == project.id)
    }

    @Test func tercihlerSinirlanirVeEskiDosyaVarsayilanlaAcilir() throws {
        let (store, file) = makeStore()
        store.preferences.fontSize = 99
        #expect(store.preferences.fontSize == 28)
        store.preferences.notifyWhenDone = false
        #expect(WorkspaceStore(fileURL: file).preferences == Preferences(fontSize: 28, notifyWhenWaiting: true, notifyWhenDone: false))

        let old = FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json")
        try FileManager.default.createDirectory(at: old.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"projects":[{"id":"7E1F0B0A-3C0B-4B8E-9B0D-1F1E2D3C4B5A","name":"ornek","path":"/tmp/ornek","sessions":[]}]}"#.utf8).write(to: old)
        let restored = WorkspaceStore(fileURL: old)
        #expect(restored.projects.first?.name == "ornek")
        #expect(restored.preferences == Preferences())
    }
}

struct McpArgumentTests {
    @Test func mcpAyariClaudeKomutunaEklenir() {
        let arguments = ProcessEnvironment.arguments(for: .claude, shell: "/bin/zsh", settingsPath: "/tmp/h.json", launch: .plain, mcpConfigPath: "/tmp/kokpit 1/mcp.json")
        #expect(arguments.last?.contains("command claude --settings '/tmp/h.json' --mcp-config '/tmp/kokpit 1/mcp.json';") == true)
        #expect(ProcessEnvironment.arguments(for: .shell, shell: "/bin/zsh", mcpConfigPath: "/tmp/mcp.json") == ["-l", "-i"])
    }
}

struct LimitTests {
    private let root: [String: Any] = [
        "oauthAccount": ["accountUuid": "a1"],
        "cachedUsageUtilization": [
            "fetchedAtMs": 1_796_928_090_473.0,
            "accountUuid": "a1",
            "utilization": [
                "five_hour": ["utilization": 74.6, "resets_at": "2026-12-10T23:10:00.237446+00:00"],
                "seven_day": ["utilization": 100, "resets_at": "2026-12-15T16:00:00.237475+00:00"],
                "seven_day_opus": NSNull(),
            ] as [String: Any],
        ] as [String: Any],
    ]

    @Test func olcumOkunurVeSifirlananPencereGecersizSayilir() throws {
        let snapshot = try #require(LimitSnapshot.parse(root))
        #expect(snapshot.fiveHour?.percent == 75)
        #expect(snapshot.sevenDay?.percent == 100)
        let reset = try #require(snapshot.fiveHour?.resetsAt)
        #expect(reset == ISO8601DateFormatter().date(from: "2026-12-10T23:10:00Z"))
        #expect(snapshot.fiveHour?.isCurrent(at: reset.addingTimeInterval(-60)) == true)
        #expect(snapshot.fiveHour?.isCurrent(at: reset.addingTimeInterval(60)) == false)
        #expect(snapshot.sevenDay?.isCurrent(at: reset.addingTimeInterval(60)) == true)
    }

    @Test func baskaHesabinOlcumuVeEksikKayitGosterilmez() {
        var other = root
        other["oauthAccount"] = ["accountUuid": "b2"]
        #expect(LimitSnapshot.parse(other) == nil)
        #expect(LimitSnapshot.parse(["oauthAccount": ["accountUuid": "a1"]]) == nil)
    }

    @Test func bicimler() {
        #expect(UsageFormat.duration(2 * 3600 + 10 * 60) == "2 sa 10 dk")
        #expect(UsageFormat.duration(48 * 60 + 30) == "48 dk")
        #expect(UsageFormat.duration(2 * 86400 + 3 * 3600) == "2 gün 3 sa")
        #expect(UsageFormat.duration(-5) == "1 dk")
        #expect(UsageFormat.model("claude-haiku-5-5") == "Haiku 5.5")
        #expect(UsageFormat.model("claude-opus-4-1-20250805") == "Opus 4.1")
        #expect(UsageFormat.model("claude-fable-5-2[1m]") == "Fable 5.2")
        #expect(UsageFormat.model("baska-model") == "baska-model")
        #expect(UsageFormat.plan(tier: "default_claude_max_5x") == "Max 5x")
        #expect(UsageFormat.plan(tier: "bilinmeyen") == nil)
    }

    @Test func oturumOzetiModeliToplamiVeBaglamiVerir() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "kokpit-stats-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "a.jsonl")
        let lines = [
            #"{"type":"assistant","timestamp":"2026-12-10T10:00:01.000Z","message":{"id":"m1","model":"claude-haiku-5-5","usage":{"input_tokens":10,"output_tokens":5,"cache_creation_input_tokens":100,"cache_read_input_tokens":1000}}}"#,
            #"{"type":"assistant","timestamp":"2026-12-10T10:00:09.000Z","message":{"id":"m2","model":"claude-haiku-5-5","usage":{"input_tokens":3,"output_tokens":7,"cache_creation_input_tokens":20,"cache_read_input_tokens":1110}}}"#,
            #"{"type":"assistant","timestamp":"2026-12-10T10:00:10.000Z","message":{"id":"m3","model":"<synthetic>","usage":{"input_tokens":0,"output_tokens":0}}}"#,
        ]
        try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        let stats = try #require(UsageReader.sessionStats(of: file))
        #expect(stats.model == "claude-haiku-5-5")
        #expect(stats.total == TokenUsage(input: 13, output: 12, cacheWrite: 120, cacheRead: 2110))
        #expect(UsageReader.sessionStats(of: directory.appending(path: "yok.jsonl")) == nil)
    }
}

@MainActor
struct LocalLimitTests {
    @Test func eskiTercihArtikKullanilmaz() throws {
        let old = try JSONDecoder().decode(Preferences.self, from: Data(#"{"fetchLiveLimits":true,"fontSize":15}"#.utf8))
        #expect(old.fontSize == 15)
        let saved = try JSONEncoder().encode(old)
        #expect(!String(decoding: saved, as: UTF8.self).contains("fetchLiveLimits"))
    }

    @Test func yerelOlcumTekrarlanmazVeGirisDegisinceAyrilir() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let archive = LimitArchive(file: home.appending(path: "history.json"))
        let account = Account(name: "Test")
        let monitor = UsageMonitor(archive: archive, home: home)
        let time = Int(Date().timeIntervalSince1970) - 60
        func write(_ login: String, _ owner: String, _ percent: Int, _ seconds: Int = 0) throws {
            let record = #"{"oauthAccount":{"accountUuid":"\#(login)"},"cachedUsageUtilization":{"accountUuid":"\#(owner)","fetchedAtMs":\#((time + seconds) * 1000),"utilization":{"five_hour":{"utilization":\#(percent)}}}}"#
            try Data(record.utf8).write(to: home.appending(path: ".claude.json"))
        }
        try write("first", "first", 62)
        await monitor.refreshAccounts([account])
        await monitor.refreshAccounts([account])
        #expect(monitor.limits[account.id]?.fiveHour?.percent == 62)
        #expect(monitor.history.count == 1)
        #expect(monitor.history.first?.date == Date(timeIntervalSince1970: Double(time)))
        try write("first", "first", 69, 30)
        await monitor.refreshAccounts([account])
        #expect(monitor.history.count == 2)
        try write("second", "first", 69)
        await monitor.refreshAccounts([account])
        #expect(monitor.limits.isEmpty && monitor.history.isEmpty)
        try write("second", "second", 8)
        let restarted = UsageMonitor(archive: archive, home: home)
        await restarted.refreshAccounts([account])
        #expect(restarted.history.map(\.fiveHour) == [8])
        #expect(restarted.limits[account.id]?.fiveHour?.percent == 8)
    }

    @Test func olcumYoksaEskiArsivKullanilmaz() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let account = Account(name: "Deneme")
        let json = #"{"oauthAccount":{"accountUuid":"a","emailAddress":"test@example.com"}}"#
        try Data(json.utf8).write(to: home.appending(path: ".claude.json"))
        let legacy = #"["\#(account.id)",{"owner":"test@example.com","snapshot":{"fetchedAt":1234,"fiveHour":{"percent":40}}}]"#
        try Data(legacy.utf8).write(to: home.appending(path: "limits.json"))
        let monitor = UsageMonitor(archive: LimitArchive(file: home.appending(path: "local-limit-history.json")), home: home)
        await monitor.refreshAccounts([account])
        #expect(monitor.limits.isEmpty)
        #expect(monitor.history.isEmpty)
        #expect(monitor.today[account.id] != nil)
    }

    @Test func canliSorguYalnizcaOlcumEksikkenOnerilir() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let account = Account(name: "Deneme")
        let monitor = UsageMonitor(archive: LimitArchive(file: home.appending(path: "history.json")), home: home)
        func offered(isOn: Bool = false) async -> Bool {
            await monitor.refreshAccounts([account])
            return monitor.offersLiveCheck(for: [account], isOn: isOn)
        }
        // Giriş yoksa önce giriş gerekir.
        #expect(await !offered())
        func write(_ measured: String) throws {
            let json = #"{"oauthAccount":{"accountUuid":"a","emailAddress":"test@example.com"}\#(measured)}"#
            try Data(json.utf8).write(to: home.appending(path: ".claude.json"))
        }
        try write("")
        #expect(await offered())
        #expect(await !offered(isOn: true))
        #expect(!monitor.offersLiveCheck(for: [], isOn: false))

        func measurement(age: Int, resetsIn seconds: Int) -> String {
            let now = Int(Date().timeIntervalSince1970)
            let reset = Date(timeIntervalSince1970: Double(now + seconds)).ISO8601Format()
            return #","cachedUsageUtilization":{"accountUuid":"a","fetchedAtMs":\#((now - age) * 1000),"utilization":{"five_hour":{"utilization":40,"resets_at":"\#(reset)"}}}"#
        }
        try write(measurement(age: 60, resetsIn: 3600))
        #expect(await !offered())
        // Pencere sıfırlandıktan sonra eski ölçüm bir şey söylemez.
        try write(measurement(age: 7200, resetsIn: -3600))
        #expect(await offered())
    }

    @Test func kimliksizVeyaGecersizOlcumKullanilmaz() {
        let cached: [String: Any] = ["fetchedAtMs": 1000, "accountUuid": "a", "utilization": ["five_hour": ["utilization": 40]]]
        #expect(LimitSnapshot.parse(["cachedUsageUtilization": cached]) == nil)
        #expect(LimitSnapshot.make(utilization: ["five_hour": ["utilization": 1e100]], fetchedAt: Date()) == nil)
    }
}

struct LimitListTests {
    @Test func butunLimitlerSiraylaListelenir() throws {
        let body = Data(#"{"five_hour":{"utilization":46,"resets_at":null},"seven_day":null,"seven_day_opus":{"utilization":12.4,"resets_at":"2026-12-15T15:59:59+00:00"},"seven_day_sonnet":null,"tangelo":{"utilization":5}}"#.utf8)
        let values = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let snapshot = try #require(LimitSnapshot.make(utilization: values, fetchedAt: Date()))
        #expect(snapshot.all.map(\.label) == ["5 saatlik", "haftalık", "haftalık Opus"])
        #expect(snapshot.all.map { $0.window?.percent } == [46, nil, 12])
        // Yalnızca tanınmayan bir limit varsa gösterilecek bir şey yoktur.
        #expect(LimitSnapshot.make(utilization: ["tangelo": ["utilization": 5]], fetchedAt: Date()) == nil)
    }

    @Test func modeleOzelLimitLimitsListesindenOkunur() throws {
        let body = Data(#"""
        {"five_hour":{"utilization":39,"resets_at":"2026-12-18T11:50:00+00:00"},"seven_day":{"utilization":75,"resets_at":"2026-12-21T20:00:00+00:00"},
         "seven_day_opus":null,"limits":[
          {"kind":"session","group":"session","percent":39,"resets_at":"2026-12-18T11:50:00+00:00","scope":null},
          {"kind":"weekly_all","group":"weekly","percent":75,"resets_at":"2026-12-21T20:00:00+00:00","scope":null},
          {"kind":"weekly_scoped","group":"weekly","percent":86,"resets_at":"2026-12-21T20:00:00+00:00","scope":{"model":{"id":null,"display_name":"Fable"},"surface":null}}]}
        """#.utf8)
        let values = try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
        let now = try #require(LimitSnapshot.date("2026-12-18T07:30:00+00:00"))
        let snapshot = try #require(LimitSnapshot.make(utilization: values, fetchedAt: now))
        #expect(snapshot.all.map(\.label) == ["5 saatlik", "haftalık", "haftalık Fable"])
        #expect(snapshot.all.map { $0.window?.percent } == [39, 75, 86])
        // En dolu limit modele özel olandır.
        #expect(snapshot.peak(at: now)?.label == "haftalık Fable" && snapshot.peak(at: now)?.percent == 86)
        // Fable limit hatası bu pencereye bağlanır: ölçüm limiti boş gösterince hata eskimiş sayılır.
        let hit = LimitHit(date: now.addingTimeInterval(-60), kind: .model("Fable"))
        #expect(snapshot.window(for: hit.kind)?.percent == 86)
        var freed = snapshot
        freed.scoped[0].window.percent = 10
        #expect(hit.isCurrent(snapshot: snapshot, now: now) == false)
        #expect(hit.isCurrent(snapshot: freed, now: now) == false)
        var full = snapshot
        full.scoped[0].window.percent = 100
        #expect(hit.isCurrent(snapshot: full, now: now))
    }

    @Test func sifirlanmaSaatiOlmayanPencereBirPencereBoyuGecerlidir() throws {
        let fetched = try #require(LimitSnapshot.date("2026-12-17T18:33:00+00:00"))
        let values: [String: Any] = ["five_hour": ["utilization": 0, "resets_at": NSNull()],
                                     "seven_day": ["utilization": 65, "resets_at": "2026-12-21T20:00:00+00:00"]]
        let snapshot = try #require(LimitSnapshot.make(utilization: values, fetchedAt: fetched))
        let five = try #require(snapshot.fiveHour)
        #expect(five.resetsAt == nil)
        #expect(five.isCurrent(at: fetched.addingTimeInterval(3600)))
        // 13 saat sonra "%0" artık bir şey söylemez; eski ölçüm güncelmiş gibi gösterilmez.
        #expect(!five.isCurrent(at: fetched.addingTimeInterval(13 * 3600)))
        #expect(snapshot.peak(at: fetched.addingTimeInterval(13 * 3600))?.label == "haftalık")
    }
}

@MainActor
struct ModelEffortTests {
    private func makeStore() -> WorkspaceStore {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json"))
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        return store
    }

    @Test func modelVeEforKomutOlarakGonderilirVeHatirlanir() throws {
        let store = makeStore()
        let id = try #require(store.addSession(.claude))
        // Claude açıldığını bildirmeden (örneğin klasör güven sorusunda) komut gönderilmez.
        store.setModel("sonnet", for: id)
        #expect(store.inputRequests.isEmpty)
        #expect(store.choices[id] == nil)
        store.apply(HookEvent(sessionID: id, name: .sessionStart))
        store.setModel("sonnet", for: id)
        #expect(store.inputRequests[id] == InputRequest(text: "/model sonnet", submit: true, keepsDraft: true))
        #expect(store.choices[id] == SessionChoice(model: "sonnet", effort: nil))
        store.consumeInput(for: id)
        store.setEffort("xhigh", for: id)
        #expect(store.inputRequests[id] == InputRequest(text: "/effort xhigh", submit: true, keepsDraft: true))
        // Yarım yazılmış istem komuta karışmasın diye önce Claude Code'un taslağı saklama kısayolu (Ctrl+S) gider.
        #expect(InputRequest.stashKey == "\u{13}")
        #expect(store.choices[id] == SessionChoice(model: "sonnet", effort: "xhigh"))
        // Tur bitince seçim bırakılır; gerçek değer konuşma kaydından okunur.
        store.apply(HookEvent(sessionID: id, name: .stop))
        #expect(store.choices[id] == nil)
    }

    @Test func modelSurumuSecilirVeMenudeIsaretlenir() throws {
        let store = makeStore()
        let id = try #require(store.addSession(.claude))
        store.apply(HookEvent(sessionID: id, name: .sessionStart))
        store.setModel("claude-opus-5-5", for: id)
        #expect(store.inputRequests[id] == InputRequest(text: "/model claude-opus-5-5", submit: true, keepsDraft: true))
        #expect(store.choices[id]?.model == "claude-opus-5-5")
        store.consumeInput(for: id)
        store.setModel("claude-opus-9-9", for: id)
        #expect(store.inputRequests.isEmpty)

        // Her sürüm tam olarak bir ailenin altında durur.
        let families = ModelName.families(aliases: ClaudeOption.models, versions: ClaudeOption.versions)
        #expect(families.flatMap(\.versions) == ClaudeOption.versions)
        func selection(_ model: String?) -> String? { ModelName.selection(model, aliases: ClaudeOption.models, versions: ClaudeOption.versions) }
        #expect(selection("claude-opus-5-6[1m]") == "claude-opus-5-6")
        #expect(selection("claude-haiku-4-5-20251001") == "claude-haiku-4-5")
        #expect(selection("opus[1m]") == "opus")
        // Listede olmayan sürüm başka bir satırı işaretlemez.
        #expect(selection("claude-opus-4-1") == nil && selection(nil) == nil)
        // Sürüm bildirmeyen eski Mac'te aile işaretlenir.
        #expect(ModelName.selection("claude-opus-5-6", aliases: ["opus"], versions: []) == "opus")
    }

    @Test func bilinmeyenDegerCalisanOturumVeTerminalSekmesiReddedilir() throws {
        let store = makeStore()
        let shell = try #require(store.addSession(.shell))
        store.setModel("opus", for: shell)
        #expect(store.inputRequests.isEmpty)

        let id = try #require(store.addSession(.claude))
        store.apply(HookEvent(sessionID: id, name: .sessionStart))
        #expect(store.canSendCommand(to: id))
        store.setModel("opus; rm -rf", for: id)
        store.setEffort("sonsuz", for: id)
        #expect(store.inputRequests.isEmpty)

        store.apply(HookEvent(sessionID: id, name: .userPromptSubmit))
        #expect(store.canSendCommand(to: id) == false)
        store.setEffort("low", for: id)
        #expect(store.inputRequests.isEmpty)
        #expect(store.choices[id] == nil)
        // Claude kapanıp sekme kabuğa düşünce de gönderilmez.
        store.apply(HookEvent(sessionID: id, name: .stop))
        #expect(store.canSendCommand(to: id))
        store.apply(HookEvent(sessionID: id, name: .sessionEnd))
        #expect(store.canSendCommand(to: id) == false)
    }

    @Test func eforKayittanVeEtiketler() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "kokpit-stats-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "a.jsonl")
        try #"{"type":"assistant","effort":"medium","timestamp":"2026-12-10T10:00:01.000Z","message":{"id":"m1","model":"claude-opus-5-5","usage":{"input_tokens":1,"output_tokens":1}}}"#
            .write(to: file, atomically: true, encoding: .utf8)
        let stats = try #require(UsageReader.sessionStats(of: file))
        #expect(stats.effort == "medium")
        #expect(ClaudeOption.effortLabel("xhigh") == "çok yüksek")
        #expect(ClaudeOption.modelLabel("opus") == "Opus")
        #expect(ClaudeOption.modelLabel("claude-opus-5-5") == "Opus 5.5")

        let home = FileManager.default.temporaryDirectory.appending(path: "kokpit-home-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home.appending(path: ".claude"), withIntermediateDirectories: true)
        try Data(#"{"model":"opus","effortLevel":"high"}"#.utf8).write(to: home.appending(path: ".claude/settings.json"))
        #expect(UsageMonitor.readDefaults(configDir: nil, home: home) == SessionChoice(model: "opus", effort: "high"))
        #expect(UsageMonitor.readDefaults(configDir: "/yok", home: home) == SessionChoice())
    }
}

@MainActor
struct ResumeTests {
    @Test func sekmeClaudeunAcikKonusmasiniIzler() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json")
        let store = WorkspaceStore(fileURL: file)
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let id = try #require(store.addSession(.claude))
        store.setSummary("Giriş ekranı hatası", for: id)
        #expect(store.title(for: try #require(store.activeSession)) == "Giriş ekranı hatası")

        // Aynı konuşmayla açılış bir şey değiştirmez.
        let line = "\(id)\tSessionStart\t{\"session_id\":\"\(id.uuidString.lowercased())\",\"source\":\"startup\"}"
        store.apply(try #require(HookEvent.parse(line)))
        #expect(store.activeSession?.conversationID == nil)
        #expect(store.activeSession?.summary == "Giriş ekranı hatası")

        // /clear sonrasında Claude yeni bir konuşma kimliği bildirir; sekme ona geçer ve eski başlık bırakılır.
        let cleared = "\(id)\tSessionStart\t{\"session_id\":\"0F3B2C1D-AAAA-4BBB-8CCC-123456789ABC\",\"source\":\"clear\"}"
        store.apply(try #require(HookEvent.parse(cleared)))
        #expect(store.activeSession?.conversationID == "0f3b2c1d-aaaa-4bbb-8ccc-123456789abc")
        #expect(store.activeSession?.summary == nil)

        let reopened = WorkspaceStore(fileURL: file)
        #expect(reopened.activeSession?.conversationID == "0f3b2c1d-aaaa-4bbb-8ccc-123456789abc")
        #expect(ClaudeLaunch.decide(sessionID: id, conversationID: reopened.activeSession?.conversationID) { _ in true } == .resume(id: "0f3b2c1d-aaaa-4bbb-8ccc-123456789abc"))
    }

    @Test func kimlikUuidDegilseYokSayilir() throws {
        let id = UUID()
        let event = try #require(HookEvent.parse("\(id)\tSessionStart\t{\"session_id\":\"x; rm -rf ~\"}"))
        #expect(event.claudeSessionID == nil)
        #expect(HookBridge.command(for: .sessionStart).contains("tr -d"))
    }

    @Test func baslikOnceYenidenAdlandirmaSonraClaudeunOzeti() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "kokpit-title-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func write(_ name: String, _ lines: [String]) throws -> URL {
            let file = directory.appending(path: name)
            try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
            return file
        }
        let user = #"{"type":"user","message":{"role":"user","content":"Giriş ekranındaki hatayı düzelt, içinde \"type\":\"ai-title\" geçen ileti"}}"#
        let first = #"{"type":"ai-title","aiTitle":"İlk başlık","sessionId":"s"}"#
        let second = #"{"type":"ai-title","aiTitle":"Giriş ekranı hatası","sessionId":"s"}"#
        let custom = #"{"type":"custom-title","customTitle":"Benim adım","sessionId":"s"}"#

        #expect(HistoryReader.sessionTitle(of: try write("a.jsonl", [user, first, second])) == "Giriş ekranı hatası")
        #expect(HistoryReader.sessionTitle(of: try write("b.jsonl", [user, custom, second])) == "Benim adım")
        let plain = try write("c.jsonl", [user])
        #expect(HistoryReader.sessionTitle(of: plain) == nil)
        #expect(HistoryReader.displayTitle(of: plain)?.hasPrefix("Giriş ekranındaki hatayı düzelt") == true)
        #expect(HistoryReader.displayTitle(of: directory.appending(path: "yok.jsonl")) == nil)
    }

    /// Başka hesaba taşınan konuşmaya Claude Code " (Branch N)" ekler ya da "Branched session" adını verir.
    @Test func dallanmaAdiSekmeAdiOlmaz() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: "kokpit-branch-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        func write(_ name: String, _ lines: [String]) throws -> URL {
            let file = directory.appending(path: name)
            try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
            return file
        }
        #expect(HistoryReader.cleanTitle("oyundaki lig yapısı (Branch)") == "oyundaki lig yapısı")
        #expect(HistoryReader.cleanTitle("oyundaki lig yapısı (Branch 2) (Branch 6)") == "oyundaki lig yapısı")
        #expect(HistoryReader.cleanTitle("Branched session (Branch 7)") == nil)
        #expect(HistoryReader.cleanTitle("Branched session") == nil)
        #expect(HistoryReader.cleanTitle("Branch ayarları") == "Branch ayarları")

        let compact = #"{"type":"user","isCompactSummary":true,"message":{"role":"user","content":"This session is being continued from a previous conversation"}}"#
        let reply = #"{"type":"user","message":{"role":"user","content":"devam et"}}"#
        let real = #"{"type":"user","message":{"role":"user","content":"1. madde ne kadar token harcar sence"}}"#
        let branch = #"{"type":"custom-title","customTitle":"Branched session (Branch 6)","sessionId":"s"}"#
        let ai = #"{"type":"ai-title","aiTitle":"Token maliyeti","sessionId":"s"}"#
        // Genel ad başlık sayılmaz: Claude'un özeti varsa o, yoksa özetten ve kısa yanıtlardan sonraki ilk gerçek ileti.
        #expect(HistoryReader.displayTitle(of: try write("a.jsonl", [compact, reply, real, branch, ai])) == "Token maliyeti")
        #expect(HistoryReader.displayTitle(of: try write("b.jsonl", [compact, reply, real, branch])) == "1. madde ne kadar token harcar sence")
        #expect(HistoryReader.displayTitle(of: try write("c.jsonl", [compact, reply, branch])) == "devam et")
        // Özet kullanıcının asıl isteğini tırnak içinde aktarıyorsa sekme adı odur.
        let quoted = #"{"type":"user","isCompactSummary":true,"message":{"role":"user","content":"This session is being continued.\n\nSummary:\n1. Primary Request and Intent:\n   - Q1: \"şu an her ana dil için 50 tane bot var mı\". The answer came from the prod DB."}}"#
        #expect(HistoryReader.displayTitle(of: try write("d.jsonl", [quoted, reply, real, branch])) == "şu an her ana dil için 50 tane bot var mı")
        #expect(HistoryReader.requestTitle(inSummary: "Primary Request and Intent:\n   Kullanıcı bir şey istedi.") == nil)

        // Kayıtta kalmış eski ad da gösterilmez.
        let store = WorkspaceStore(fileURL: directory.appending(path: "workspace.json"))
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let id = try #require(store.addSession(.claude))
        store.setSummary("oyundaki lig yapısı (Branch 2)", for: id)
        #expect(store.title(for: try #require(store.activeSession)) == "oyundaki lig yapısı")
        store.setSummary("Branched session (Branch)", for: id)
        #expect(store.title(for: try #require(store.activeSession)) != "Branched session (Branch)")
    }
}

@MainActor
struct LoginTabTests {
    @Test func girisSekmesiHesaplaAcilirProjeYoksaAcilmaz() throws {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json"))
        let account = store.addAccount(name: "İş", configDir: "/tmp/.claude-is", tint: .teal)
        #expect(store.startLogin(for: account) == nil)
        #expect(store.startLogin(for: UUID()) == nil)

        store.addProject(at: URL(filePath: "/tmp/ornek"))
        store.showsOverview = true
        let id = try #require(store.startLogin(for: account))
        #expect(store.activeSession?.id == id)
        #expect(store.activeSession?.accountID == account)
        #expect(store.activeSession?.kind == .claude)
        #expect(store.showsOverview == false)
        #expect(store.started.contains(id))
    }
}

struct LimitArchiveTests {
    @Test func bozukGecmisBosOkunur() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        try Data("bozuk".utf8).write(to: file)
        #expect(LimitArchive(file: file).loadHistory().isEmpty)
    }
}

@MainActor
struct NineFeaturesTests {
    private func makeStore() -> WorkspaceStore {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json"))
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        return store
    }

    @Test func ciktiKirpilirSaklanirVeSilinir() throws {
        #expect(Scrollback.trim("a  \nb\r\n\n   \n") == "a\nb")
        #expect(Scrollback.trim("1\n2\n3\n4", maxLines: 2) == "3\n4")
        #expect(Scrollback.trim("\n\n") == "")

        let directory = FileManager.default.temporaryDirectory.appending(path: "kokpit-scroll-\(UUID().uuidString)")
        let id = UUID()
        #expect(Scrollback.load(id, in: directory) == nil)
        Scrollback.save("$ ls\nbir iki\n\n", for: id, in: directory)
        #expect(Scrollback.load(id, in: directory) == "$ ls\nbir iki")
        let permissions = try FileManager.default.attributesOfItem(atPath: Scrollback.file(for: id, in: directory).path(percentEncoded: false))[.posixPermissions] as? Int
        #expect(permissions == 0o600)
        // Boş çıktı dosyayı kaldırır.
        Scrollback.save("  \n", for: id, in: directory)
        #expect(Scrollback.load(id, in: directory) == nil)
        Scrollback.save("x", for: id, in: directory)
        Scrollback.remove(id, in: directory)
        #expect(Scrollback.load(id, in: directory) == nil)
    }

    @Test func yerelAdresDahiliTarayiciyaGider() {
        #expect(KokpitTerminalView.localURL(from: "http://localhost:3000/a")?.port == 3000)
        #expect(KokpitTerminalView.localURL(from: "http://127.0.0.1:8080") != nil)
        #expect(KokpitTerminalView.localURL(from: "https://uygulama.localhost") != nil)
        #expect(KokpitTerminalView.localURL(from: "https://example.com") == nil)
        #expect(KokpitTerminalView.localURL(from: "http://localhost.kotu.com") == nil)
        #expect(KokpitTerminalView.localURL(from: "file:///etc/passwd") == nil)
        #expect(KokpitTerminalView.localURL(from: "src/a.swift:12") == nil)
    }

    @Test func gecisOnerisiEsigiVeEnBosHesabiSecer() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let later = now.addingTimeInterval(3600)
        func snapshot(_ five: Int, _ week: Int, resets: Date? = later) -> LimitSnapshot {
            LimitSnapshot(fetchedAt: now, fiveHour: LimitWindow(percent: five, resetsAt: resets), sevenDay: LimitWindow(percent: week, resetsAt: later))
        }
        let a = Account(name: "A"), b = Account(name: "B", configDir: "/b"), c = Account(name: "C", configDir: "/c"), d = Account(name: "D", configDir: "/d")
        let accounts = [a, b, c, d]
        let limits = [a.id: snapshot(92, 40), b.id: snapshot(30, 60), c.id: snapshot(10, 20)]
        let all = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, AccountIdentity(email: "\($0.name)@ornek.com")) })

        let suggestion = SwitchAdvice.suggestion(active: a.id, accounts: accounts, limits: limits, identities: all, threshold: 90, now: now)
        // Hedefler en boştan doluya sıralanır.
        #expect(suggestion == SwitchAdvice.Suggestion(reason: .near(percent: 92, label: "5 saatlik", resetsAt: later),
                                                      targets: [.init(id: c.id, percent: 20), .init(id: b.id, percent: 60)]))
        // Eşiğin altında öneri yok.
        #expect(SwitchAdvice.suggestion(active: b.id, accounts: accounts, limits: limits, identities: all, threshold: 90, now: now) == nil)
        // Girişi olmayan ya da ölçümü olmayan hesap önerilmez.
        #expect(SwitchAdvice.suggestion(active: a.id, accounts: accounts, limits: limits, identities: all.filter { $0.key != c.id }, threshold: 90, now: now)?.targets.map(\.id) == [b.id])
        #expect(SwitchAdvice.suggestion(active: a.id, accounts: [a, d], limits: limits, identities: all, threshold: 90, now: now) == nil)
        // Diğerleri de doluysa öneri yok.
        #expect(SwitchAdvice.suggestion(active: a.id, accounts: [a, b], limits: [a.id: snapshot(95, 10), b.id: snapshot(10, 97)], identities: all, threshold: 90, now: now) == nil)
        // Sıfırlanmış pencere dolu sayılmaz.
        #expect(SwitchAdvice.suggestion(active: a.id, accounts: [a, b], limits: [a.id: snapshot(95, 10, resets: now.addingTimeInterval(-60)), b.id: snapshot(1, 1)], identities: all, threshold: 90, now: now) == nil)
        #expect(snapshot(20, 70).peak(at: now)?.label == "haftalık")
    }

    @Test func onerilereKatilmayanVeAyniGirisiPaylasanHesapOnerilmez() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let later = now.addingTimeInterval(3600)
        func snapshot(_ five: Int) -> LimitSnapshot { LimitSnapshot(fetchedAt: now, fiveHour: LimitWindow(percent: five, resetsAt: later)) }
        let a = Account(name: "A")
        var b = Account(name: "B", configDir: "/b")
        let c = Account(name: "C", configDir: "/c")
        let limits = [a.id: snapshot(95), b.id: snapshot(5), c.id: snapshot(40)]
        var identities = [a.id: AccountIdentity(email: "a@ornek.com", organization: "X"), b.id: AccountIdentity(email: "b@ornek.com"), c.id: AccountIdentity(email: "c@ornek.com")]
        #expect(SwitchAdvice.suggestion(active: a.id, accounts: [a, b, c], limits: limits, identities: identities, threshold: 90, now: now)?.targets.first?.id == b.id)

        // Önerilere katılmayan hesap hedef olmaz.
        b.offersSwitch = false
        #expect(!b.joinsSwitching)
        #expect(SwitchAdvice.suggestion(active: a.id, accounts: [a, b, c], limits: limits, identities: identities, threshold: 90, now: now)?.targets.map(\.id) == [c.id])
        // Katılmayan hesabın kendi sekmesinde de öneri çıkmaz.
        var closed = a
        closed.offersSwitch = false
        #expect(SwitchAdvice.suggestion(active: a.id, accounts: [closed, c], limits: limits, identities: identities, threshold: 90, now: now) == nil)
        // Aynı girişi paylaşan klasör aynı limiti harcar.
        identities[c.id] = AccountIdentity(email: "a@ornek.com", organization: "X")
        #expect(SwitchAdvice.suggestion(active: a.id, accounts: [a, c], limits: limits, identities: identities, threshold: 90, now: now) == nil)
        // Aynı adres, başka kuruluş: ayrı limit.
        identities[c.id] = AccountIdentity(email: "a@ornek.com", organization: "Y")
        #expect(SwitchAdvice.suggestion(active: a.id, accounts: [a, c], limits: limits, identities: identities, threshold: 90, now: now)?.targets.map(\.id) == [c.id])
    }

    @Test func limitHatasiKayittanOkunur() throws {
        func line(_ text: String, error: String = "rate_limit", time: String = "2026-12-13T10:00:00.123Z") -> String {
            #"{"parentUuid":"x","isSidechain":false,"type":"assistant","timestamp":"\#(time)","message":{"content":[{"type":"text","text":"\#(text)"}]},"error":"\#(error)","isApiErrorMessage":true}"#
        }
        let hit = try #require(LimitHit.parse(line: line("You've hit your 5-hour limit · resets 3:10pm (Europe/Istanbul)")))
        #expect(hit.kind == .fiveHour && hit.resets == "3:10pm")
        #expect(hit.date == Date(timeIntervalSince1970: 1_797_156_000))
        #expect(LimitHit.describe("You've hit your weekly limit · resets Dec 16 at 9pm (Europe/Istanbul) · out of usage credits").kind == .weekly)
        #expect(LimitHit.describe("You've hit your weekly limit · resets Dec 16 at 9pm (Europe/Istanbul)").resets == "Dec 16 at 9pm")
        #expect(LimitHit.describe("You've hit your session limit · resets 1am (Europe/Istanbul)").kind == .fiveHour)
        #expect(LimitHit.describe("You've hit your Fable limit · resets 9pm (Europe/Istanbul)").kind == .model("Fable"))
        #expect(LimitHit.describe("bilinmeyen").kind == .other && LimitHit.describe("bilinmeyen").resets == nil)
        // Başka API hataları limit değildir.
        #expect(LimitHit.parse(line: line("Login expired · Please run /login", error: "authentication_failed")) == nil)
        #expect(LimitHit.parse(line: #"{"type":"user","message":{"content":"\"error\":\"rate_limit\" \"isApiErrorMessage\":true"}}"#) == nil)

        let folder = FileManager.default.temporaryDirectory.appending(path: "kokpit-limit-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "k.jsonl")
        let user = #"{"type":"user","isSidechain":false,"message":{"content":"selam"}}"#
        let note = #"{"type":"system","subtype":"turn_duration"}"#
        let side = #"{"type":"assistant","isSidechain":true,"message":{"content":[]}}"#
        let limit = line("You've hit your 5-hour limit · resets 3pm (Europe/Istanbul)")
        // Son söz limit hatasıysa (ardından yalnızca notlar ve yan görev satırları gelse de) bulunur.
        try [user, limit, note, side].joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        #expect(LimitHit.last(in: file)?.kind == .fiveHour)
        // Kullanıcı yeniden yazdıysa hata eskimiştir.
        try [user, limit, user].joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        #expect(LimitHit.last(in: file) == nil)
        // Yalnızca dosyanın sonu okunur; baştaki yarım satır atlanır.
        try ([String(repeating: "x", count: 5000)] + [user, limit]).joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        #expect(LimitHit.last(in: file, tail: 600)?.kind == .fiveHour)
        #expect(LimitHit.last(in: folder.appending(path: "yok.jsonl")) == nil)
    }

    @Test func limitHatasiOlcumuBeklemedenOneriCikarirVeEskiyinceDuser() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let later = now.addingTimeInterval(1800)
        let a = Account(name: "A"), b = Account(name: "B", configDir: "/b")
        let identities = [a.id: AccountIdentity(email: "a@ornek.com"), b.id: AccountIdentity(email: "b@ornek.com")]
        let hit = LimitHit(date: now.addingTimeInterval(-120), kind: .fiveHour, resets: "3:10pm")
        // Ölçüm eski ve düşük olsa da Claude'un hatası geçerlidir.
        let stale = LimitSnapshot(fetchedAt: now.addingTimeInterval(-600), fiveHour: LimitWindow(percent: 70, resetsAt: later))
        let free = LimitSnapshot(fetchedAt: now, fiveHour: LimitWindow(percent: 5, resetsAt: later))
        let advice = SwitchAdvice.suggestion(active: a.id, accounts: [a, b], limits: [a.id: stale, b.id: free], identities: identities, threshold: 90, hit: hit, now: now)
        #expect(advice == .init(reason: .hit(label: "5 saatlik", resetsAt: later, resetsText: "3:10pm"), targets: [.init(id: b.id, percent: 5)]))
        // Geçilecek hesap yoksa şerit yine çıkar, hedefsiz.
        #expect(SwitchAdvice.suggestion(active: a.id, accounts: [a], limits: [:], identities: identities, threshold: 90, hit: hit, now: now)?.targets.isEmpty == true)
        // Hatadan sonra alınan ölçüm limiti boş gösteriyorsa ya da pencere süresi geçtiyse hata eskimiştir.
        #expect(!hit.isCurrent(snapshot: LimitSnapshot(fetchedAt: now, fiveHour: LimitWindow(percent: 3, resetsAt: later)), now: now))
        #expect(hit.isCurrent(snapshot: LimitSnapshot(fetchedAt: now, fiveHour: LimitWindow(percent: 100, resetsAt: later)), now: now))
        #expect(hit.isCurrent(snapshot: nil, now: now) && !hit.isCurrent(snapshot: nil, now: now.addingTimeInterval(6 * 3600)))
        #expect(LimitHit(date: now, kind: .weekly).isCurrent(snapshot: nil, now: now.addingTimeInterval(6 * 3600)))
        // Modele özel limitte genel ölçüm bir şey söylemez.
        #expect(LimitHit(date: now.addingTimeInterval(-60), kind: .model("Fable")).isCurrent(snapshot: free, now: now))

        #expect(SwitchBanner.message(account: "A", reason: .hit(label: "5 saatlik", resetsAt: later, resetsText: "3:10pm"), hasTargets: true, now: now)
                == "A hesabının 5 saatlik limiti doldu · 30 dk sonra sıfırlanır.")
        #expect(SwitchBanner.message(account: "A", reason: .hit(label: "haftalık", resetsAt: nil, resetsText: "Dec 16 at 9pm"), hasTargets: false, now: now)
                == "A hesabının haftalık limiti doldu · sıfırlanma: Dec 16 at 9pm. Geçilebilecek başka hesap yok.")
        #expect(SwitchBanner.message(account: "A", reason: .near(percent: 92, label: "5 saatlik", resetsAt: later), hasTargets: true, now: now)
                == "A hesabının 5 saatlik limiti %92 dolu · 30 dk sonra sıfırlanır.")
    }

    @Test func konusmaTasimaHedeftekiVeriyiKaybetmez() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kokpit-tasima-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appending(path: "kaynak.jsonl"), target = folder.appending(path: "hedef/k.jsonl")
        func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }

        #expect(try ConversationTransfer.copy(from: source, to: target) == .sourceMissing)
        try "bir\niki\n".write(to: source, atomically: true, encoding: .utf8)
        #expect(try ConversationTransfer.copy(from: source, to: target) == .copied)
        #expect(try ConversationTransfer.copy(from: source, to: target) == .kept)
        // Kaynak ilerledi: hedef onun eski kopyası, güncellenir.
        try "bir\niki\nüç\n".write(to: source, atomically: true, encoding: .utf8)
        #expect(try ConversationTransfer.copy(from: source, to: target) == .updated)
        #expect(try text(target) == "bir\niki\nüç\n")
        // Hedef kaynaktan ileride: dokunulmaz.
        try "bir\niki\nüç\ndört\n".write(to: target, atomically: true, encoding: .utf8)
        #expect(try ConversationTransfer.copy(from: source, to: target) == .kept)
        #expect(try text(target) == "bir\niki\nüç\ndört\n")
        // İkisi ayrı ilerledi: hedefin yedeği alınır, sonra kaynak yazılır.
        try "bir\niki\nbaşka\n".write(to: target, atomically: true, encoding: .utf8)
        guard case .backedUp(let backup) = try ConversationTransfer.copy(from: source, to: target, now: Date(timeIntervalSince1970: 1_800_000_000)) else {
            Issue.record("yedek alınmadı")
            return
        }
        #expect(try text(backup) == "bir\niki\nbaşka\n" && text(target) == "bir\niki\nüç\n")
        #expect(backup.lastPathComponent.hasPrefix("k.jsonl.kokpit-yedek-") && backup.pathExtension != "jsonl")
        #expect(try text(source) == "bir\niki\nüç\n")
        // Geride geçici dosya kalmaz.
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path(percentEncoded: false)).sorted() == [backup.lastPathComponent, "k.jsonl"].sorted())
    }

    @Test func konusmaDigerHesabaKopyalanirVeUzerineYazilmaz() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "kokpit-home-\(UUID().uuidString)")
        let other = home.appending(path: ".claude-is").path(percentEncoded: false)
        let store = makeStore()
        let work = store.addAccount(name: "İş", configDir: other, tint: .teal)
        let id = try #require(store.addSession(.claude))
        let session = try #require(store.activeSession)
        let name = "\(store.conversationID(of: session)).jsonl"
        let source = HistoryReader.directory(projectPath: "/tmp/ornek", configDir: nil, home: home)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try "kaynak".write(to: source.appending(path: name), atomically: true, encoding: .utf8)

        // Aynı hesaba ya da bilinmeyen hesaba geçilmez; terminal sekmesi taşınmaz.
        #expect(store.continueSession(id, with: store.account(session.accountID).id, home: home) == nil)
        #expect(store.continueSession(id, with: UUID(), home: home) == nil)
        let shell = try #require(store.addSession(.shell))
        #expect(store.continueSession(shell, with: work, home: home) == nil)

        let new = try #require(store.continueSession(id, with: work, home: home))
        let target = HistoryReader.directory(projectPath: "/tmp/ornek", configDir: other, home: home).appending(path: name)
        #expect(try String(contentsOf: target, encoding: .utf8) == "kaynak")
        #expect(store.activeSession?.id == new)
        #expect(store.activeSession?.accountID == work)
        #expect(store.activeSession?.conversationID == store.conversationID(of: session))
        // Eski sekme kapanır, yenisi onun yerine geçer; kaynak dosyaya dokunulmaz.
        #expect(store.selectedProject?.sessions.map(\.id) == [new, shell])
        #expect(try String(contentsOf: source.appending(path: name), encoding: .utf8) == "kaynak")

        // Konuşma o hesapla zaten açıksa dosyalara dokunulmaz, açık sekmeye gidilir; eski hesaptaki sekme yine kapanır.
        let again = try #require(store.addSession(.claude, account: session.accountID, conversationID: store.conversationID(of: session)))
        #expect(again != new)
        try "hedefte ilerlemiş".write(to: target, atomically: true, encoding: .utf8)
        #expect(store.continueSession(again, with: work, home: home) == new)
        #expect(try String(contentsOf: target, encoding: .utf8) == "hedefte ilerlemiş")
        #expect(store.selectedProject?.sessions.map(\.id) == [new, shell])
        #expect(store.activeSession?.id == new)
    }

    @Test func calisanSekmeTasinmazLimitteDuranTasinirVeTaslakYazilir() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "kokpit-home-\(UUID().uuidString)")
        let store = makeStore()
        store.draftDelay = .zero
        let work = store.addAccount(name: "İş", configDir: home.appending(path: ".claude-is").path(percentEncoded: false), tint: .teal)
        let id = try #require(store.addSession(.claude))
        let personal = store.account(nil).id
        let projectID = try #require(store.selectedProject?.id)

        // Tur sürerken taşınmaz; neden kullanıcıya söylenir.
        store.apply(HookEvent(sessionID: id, name: .userPromptSubmit))
        #expect(!store.canContinueElsewhere(id))
        #expect(store.continueSession(id, with: work, home: home) == nil)
        #expect(store.errorMessage?.contains("Tur bitince") == true)
        store.errorMessage = nil

        // Limit hatasıyla duran sekmede tur bitmiştir: taşınır, proje hesabı da değişir.
        let new = try #require(store.continueSession(id, with: work, limitReached: true, moveProject: true, draft: " Kaldığın yerden devam et. ", home: home))
        #expect(store.selectedProject?.accountID == work && store.activeSession?.id == new)
        #expect(store.errorMessage == nil)
        // Taslak Claude açılınca yazılır; Return gönderilmez.
        #expect(store.inputRequests[new] == nil)
        store.apply(HookEvent(sessionID: new, name: .sessionStart))
        try await Task.sleep(for: .milliseconds(80))
        #expect(store.inputRequests[new] == InputRequest(text: "Kaldığın yerden devam et."))
        // İkinci açılışta yeniden yazılmaz.
        store.consumeInput(for: new)
        store.apply(HookEvent(sessionID: new, name: .sessionStart))
        try await Task.sleep(for: .milliseconds(80))
        #expect(store.inputRequests[new] == nil)

        // Proje başka bir hesapla sekme açıyorsa o seçime dokunulmaz.
        store.setAccount(personal, for: projectID)
        let third = store.addAccount(name: "Üç", configDir: home.appending(path: ".claude-uc").path(percentEncoded: false), tint: .pink)
        #expect(store.continueSession(new, with: third, moveProject: true, home: home) != nil)
        #expect(store.selectedProject?.accountID == personal)
    }

    @Test func hesapDegisinceBostakiSekmeYerindeYenidenBaslarCalisanTurBitinceGecer() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "kokpit-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let store = makeStore()
        store.switchDelay = .zero
        store.switchHome = home
        let work = store.addAccount(name: "İş", configDir: home.appending(path: ".claude-is").path(percentEncoded: false), tint: .teal)
        let personal = store.account(nil)
        let idle = try #require(store.addSession(.claude))
        let busy = try #require(store.addSession(.claude))
        let shell = try #require(store.addSession(.shell))
        let project = try #require(store.selectedProject)
        #expect(store.sessionsToMove(in: project.id, to: work).map(\.id) == [idle, busy])
        #expect(store.sessionsToMove(in: project.id, to: personal.id).isEmpty)

        // Çalışan sekmenin konuşma kaydı: son satır o an yazılıyor (satır sonu yok).
        let name = "\(store.conversationID(of: try #require(project.sessions.first { $0.id == busy }))).jsonl"
        let source = HistoryReader.directory(projectPath: project.path, configDir: personal.configDir, home: home).appending(path: name)
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{\"a\":1}\n{\"b\":2}\n{\"yar".utf8).write(to: source)
        let target = HistoryReader.directory(projectPath: project.path, configDir: store.account(work).configDir, home: home).appending(path: name)

        store.apply(HookEvent(sessionID: busy, name: .userPromptSubmit))
        let generation = { id in store.liveSessions.first { $0.session.id == id }?.generation }
        let before = (generation(idle), generation(busy))
        store.moveProject(project.id, to: work, home: home)

        // Boştaki sekme yerinde ve hemen geçer; çalışan sıraya alınır, terminale dokunulmaz.
        let sessions = try #require(store.selectedProject).sessions
        #expect(sessions.map(\.id) == [idle, busy, shell])
        #expect(store.selectedProject?.accountID == work)
        #expect(sessions[0].accountID == work && generation(idle) == before.0.map { $0 + 1 })
        #expect(sessions[1].accountID != work && generation(busy) == before.1)
        #expect(store.pendingSwitches == [busy: work])
        #expect(!FileManager.default.fileExists(atPath: target.path(percentEncoded: false)))
        #expect(store.errorMessage == nil)

        // Tur bitince kendiliğinden geçer; kaynak kayıt yerinde durur.
        store.apply(HookEvent(sessionID: busy, name: .stop))
        #expect(store.pendingSwitches.isEmpty)
        #expect(store.selectedProject?.sessions[1].accountID == work && generation(busy) == before.1.map { $0 + 1 })
        #expect(store.status(of: busy) == .idle)
        #expect(FileManager.default.fileExists(atPath: source.path(percentEncoded: false)))
        // Tur bitmişti: kayıt olduğu gibi kopyalanır.
        #expect(try Data(contentsOf: target) == Data(contentsOf: source))

        // Vazgeçilen geçiş tur bitince yapılmaz; "Şimdi geç" turu keser, yarım satırı kopyalamaz ve taslağı bırakır.
        store.apply(HookEvent(sessionID: busy, name: .userPromptSubmit))
        #expect(!store.moveSession(busy, to: personal.id, home: home))
        store.cancelPendingSwitch(busy)
        store.apply(HookEvent(sessionID: busy, name: .stop))
        #expect(store.selectedProject?.sessions[1].accountID == work)

        try FileManager.default.removeItem(at: source)
        try Data("{\"a\":1}\n{\"b\":2}\n{\"c\":3}\n{\"yar".utf8).write(to: target)
        store.apply(HookEvent(sessionID: busy, name: .userPromptSubmit))
        #expect(store.moveSession(busy, to: personal.id, interrupt: true, draft: " Devam et. ", home: home))
        #expect(store.selectedProject?.sessions[1].accountID == personal.id && store.status(of: busy) == .idle)
        #expect(try Data(contentsOf: source) == Data("{\"a\":1}\n{\"b\":2}\n{\"c\":3}\n".utf8))

        // Aynı hesaba geçiş ve terminal sekmesi: hiçbir şey olmaz.
        #expect(!store.moveSession(busy, to: personal.id, home: home))
        #expect(!store.moveSession(shell, to: work, home: home))
        #expect(store.pendingSwitches.isEmpty)
    }

    @Test func hesapDegisinceYeniKonusmaSecilirseKayitTasinmazYeniKimlikleBaslar() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "kokpit-home-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let store = makeStore()
        store.switchDelay = .zero
        store.switchHome = home
        let work = store.addAccount(name: "İş", configDir: home.appending(path: ".claude-is").path(percentEncoded: false), tint: .teal)
        let personal = store.account(nil)
        let idle = try #require(store.addSession(.claude))
        let busy = try #require(store.addSession(.claude))
        let project = try #require(store.selectedProject)
        let workDir = HistoryReader.directory(projectPath: project.path, configDir: store.account(work).configDir, home: home)

        // Eski hesapta konuşma kaydı var.
        let oldID = store.conversationID(of: try #require(project.sessions.first { $0.id == idle }))
        let source = HistoryReader.directory(projectPath: project.path, configDir: personal.configDir, home: home).appending(path: "\(oldID).jsonl")
        try FileManager.default.createDirectory(at: source.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("{\"a\":1}\n".utf8).write(to: source)

        store.apply(HookEvent(sessionID: busy, name: .userPromptSubmit))
        let generation = { id in store.liveSessions.first { $0.session.id == id }?.generation }
        let before = (generation(idle), generation(busy))
        store.moveProject(project.id, to: work, fresh: true, home: home)

        // Boştaki sekme hemen geçer: kayıt kopyalanmaz, yeni kimlik alır ve yeni konuşma olarak başlar.
        let moved = try #require(store.selectedProject?.sessions.first { $0.id == idle })
        let newID = try #require(moved.conversationID)
        #expect(moved.accountID == work && newID != oldID && generation(idle) == before.0.map { $0 + 1 })
        #expect(!FileManager.default.fileExists(atPath: workDir.path(percentEncoded: false)))
        #expect(FileManager.default.fileExists(atPath: source.path(percentEncoded: false)))
        #expect(store.newConversations.contains(idle))
        #expect(ClaudeLaunch.decide(sessionID: idle, conversationID: newID, isNew: true) { _ in false } == .fresh(id: newID))
        // Konuşma bir kez yazıldıysa sonraki açılışlar onu sürdürür.
        #expect(ClaudeLaunch.decide(sessionID: idle, conversationID: newID, isNew: true) { $0 == newID } == .resume(id: newID))

        // Çalışan sekme sıraya alınır ve tur bitince yine yeni konuşmayla geçer.
        #expect(store.pendingSwitches == [busy: work] && store.freshSwitches == [busy])
        store.apply(HookEvent(sessionID: busy, name: .stop))
        let busyMoved = try #require(store.selectedProject?.sessions.first { $0.id == busy })
        #expect(busyMoved.accountID == work && busyMoved.conversationID != nil && generation(busy) == before.1.map { $0 + 1 })
        #expect(store.pendingSwitches.isEmpty && store.freshSwitches.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: workDir.path(percentEncoded: false)))

        // Vazgeçilen yeni konuşmalı geçiş iz bırakmaz.
        store.apply(HookEvent(sessionID: busy, name: .userPromptSubmit))
        #expect(!store.moveSession(busy, to: personal.id, fresh: true, home: home))
        #expect(store.freshSwitches == [busy])
        store.cancelPendingSwitch(busy)
        #expect(store.freshSwitches.isEmpty && store.pendingSwitches.isEmpty)
    }

    @Test func sifirlanmaAniOlcumdenYaDaClaudeunYazdigiSaattenBulunur() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let hitDate = try #require(ISO8601DateFormatter().date(from: "2026-12-14T10:30:00Z"))
        func at(_ text: String) throws -> Date { try #require(ISO8601DateFormatter().date(from: text)) }

        // Claude'un yazdığı saat: hatadan sonraki ilk o an; saat dilimi yazıldıysa ona göre.
        #expect(LimitHit(date: hitDate, kind: .fiveHour, resets: "3:10pm").resetDate(calendar: calendar) == (try at("2026-12-14T15:10:00Z")))
        #expect(LimitHit(date: hitDate, kind: .fiveHour, resets: "9am").resetDate(calendar: calendar) == (try at("2026-12-15T09:00:00Z")))
        #expect(LimitHit(date: hitDate, kind: .fiveHour, resets: "12am").resetDate(calendar: calendar) == (try at("2026-12-15T00:00:00Z")))
        #expect(LimitHit(date: hitDate, kind: .fiveHour, resets: "3:10pm", zone: "Europe/Istanbul").resetDate(calendar: calendar) == (try at("2026-12-14T12:10:00Z")))
        #expect(LimitHit(date: hitDate, kind: .weekly, resets: "Dec 18, 9am").resetDate(calendar: calendar) == (try at("2026-12-18T09:00:00Z")))
        #expect(LimitHit(date: hitDate, kind: .weekly, resets: "yakında").resetDate(calendar: calendar) == nil)

        // Kayıttaki satırdan saat dilimi de okunur.
        let line = #"{"type":"assistant","timestamp":"2026-12-14T10:30:00.000Z","error":"rate_limit","isApiErrorMessage":true,"message":{"content":[{"type":"text","text":"You've hit your 5-hour limit · resets 3:10pm (Europe/Istanbul)"}]}}"#
        let parsed = try #require(LimitHit.parse(line: line))
        #expect(parsed.zone == "Europe/Istanbul" && parsed.resets == "3:10pm")

        // Ölçüm varsa o geçerlidir; hatadan sonraki ölçüm limiti boş gösteriyorsa limit açılmıştır.
        let hit = LimitHit(date: hitDate, kind: .fiveHour, resets: "3:10pm")
        let full = LimitSnapshot(fetchedAt: hitDate.addingTimeInterval(-60), fiveHour: LimitWindow(percent: 100, resetsAt: try at("2026-12-14T13:00:00Z")))
        #expect(hit.resumeDate(snapshot: full, calendar: calendar) == (try at("2026-12-14T13:00:00Z")))
        let free = LimitSnapshot(fetchedAt: hitDate.addingTimeInterval(7200), fiveHour: LimitWindow(percent: 3, resetsAt: try at("2026-12-14T18:00:00Z")))
        #expect(hit.resumeDate(snapshot: free, calendar: calendar) == hitDate.addingTimeInterval(7200))
        #expect(hit.resumeDate(snapshot: nil, calendar: calendar) == (try at("2026-12-14T15:10:00Z")))
        // Hiçbir bilgi yoksa: 5 saatlikte hatadan 5 saat sonra, haftalıkta bilinmez.
        #expect(LimitHit(date: hitDate, kind: .fiveHour).resumeDate(snapshot: nil, calendar: calendar) == hitDate.addingTimeInterval(5 * 3600))
        #expect(LimitHit(date: hitDate, kind: .weekly).resumeDate(snapshot: nil, calendar: calendar) == nil)
    }

    @Test func devamIstemiYalnizcaIsaretliSekmeyeVeAyniHatayaBirKezGonderilir() throws {
        let store = makeStore()
        let id = try #require(store.addSession(.claude))
        let now = Date()
        let hit = now.addingTimeInterval(-3600)

        // İşaretlenmemiş sekmeye gönderilmez.
        #expect(!store.resumesAfterLimit(id))
        #expect(!store.sendResume(id, hit: hit, text: "Devam.", now: now))
        store.setResumeAfterLimit(true, for: id)
        #expect(store.sendResume(id, hit: hit, text: "Devam.", now: now))
        #expect(store.inputRequests[id] == InputRequest(text: "Devam.", submit: true))
        store.consumeInput(for: id)

        // Aynı hataya ikinci kez, yeni hataya da yarım saat dolmadan gönderilmez.
        #expect(!store.sendResume(id, hit: hit, text: "Devam.", now: now.addingTimeInterval(7200)))
        #expect(!store.sendResume(id, hit: now.addingTimeInterval(60), text: "Devam.", now: now.addingTimeInterval(600)))
        #expect(store.sendResume(id, hit: now.addingTimeInterval(60), text: "Devam.", now: now.addingTimeInterval(1801)))
        store.consumeInput(for: id)

        // Süreç çıkmışsa gönderilmez; ayar bütün sekmeleri kapsar.
        store.setResumeAfterLimit(false, for: id)
        store.preferences.resumeAfterLimit = true
        #expect(store.resumesAfterLimit(id))
        store.markExited(id, .code(0))
        #expect(!store.sendResume(id, hit: now.addingTimeInterval(9000), text: "Devam.", now: now.addingTimeInterval(9000)))

        #expect(SwitchBanner.resumeNote(due: nil, now: now).contains("bilinmiyor"))
        #expect(SwitchBanner.resumeNote(due: now.addingTimeInterval(-5), now: now).contains("birazdan"))
        #expect(SwitchBanner.resumeNote(due: now.addingTimeInterval(600), now: now).contains("kendiliğinden devam edecek"))
    }

    @Test func harcamaDokumuProjeyeKonusmayaVeHesabaGoreToplar() throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "kokpit-spend-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        func usageLine(_ id: String, _ time: String, _ output: Int, cwd: String = "/tmp/ornek") -> String {
            #"{"type":"assistant","cwd":"\#(cwd)","timestamp":"\#(time)","message":{"id":"\#(id)","usage":{"input_tokens":0,"output_tokens":\#(output)}}}"#
        }
        func write(_ lines: [String], _ path: String) throws {
            let file = home.appending(path: ".claude/projects/\(path)")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        }
        let today = try #require(ISO8601DateFormatter().date(from: "2026-12-14T00:00:00Z"))
        let week = try #require(ISO8601DateFormatter().date(from: "2026-12-08T00:00:00Z"))
        try write([usageLine("a1", "2026-12-14T09:00:00.000Z", 100), usageLine("a2", "2026-12-10T09:00:00.000Z", 40)], "-tmp-ornek/k1.jsonl")
        // Alt ajanın harcaması konuşmasına eklenir.
        try write([usageLine("s1", "2026-12-14T09:05:00.000Z", 25)], "-tmp-ornek/k1/subagents/agent-1.jsonl")
        try write([usageLine("b1", "2026-12-09T09:00:00.000Z", 7)], "-tmp-ornek--claude-worktrees-deneme/k2.jsonl")
        try write([usageLine("c1", "2026-12-14T10:00:00.000Z", 3, cwd: "/Users/biri/Diger Proje")], "-Users-biri-Diger-Proje/k3.jsonl")
        try write([usageLine("d1", "2026-12-01T10:00:00.000Z", 999)], "-tmp-ornek/eski.jsonl")

        let spends = UsageReader.spend(configDir: nil, home: home, since: [today, week])
        #expect(spends.count == 3)
        let first = try #require(spends.first { $0.conversationID == "k1" })
        #expect(first.periods.map(\.processed) == [125, 165] && first.file?.lastPathComponent == "k1.jsonl")
        // Hesap toplamı da alt ajanları sayar.
        #expect(UsageReader.usage(configDir: nil, home: home, since: [today, week]).map(\.processed) == [128, 175])
        #expect(UsageReader.workingDirectory(of: home.appending(path: ".claude/projects/-Users-biri-Diger-Proje/k3.jsonl")) == "/Users/biri/Diger Proje")

        let (one, two) = (UUID(), UUID())
        let items = spends.map {
            SpendReport.Item(account: one, directory: $0.directory, conversationID: $0.conversationID, title: $0.conversationID,
                             today: $0.periods[0].processed, week: $0.periods[1].processed)
        } + [SpendReport.Item(account: two, directory: "-tmp-ornek", conversationID: "k9", title: nil, today: 0, week: 60)]
        let folders = [SpendReport.Folder(name: "ornek", directories: ["-tmp-ornek"])]
        let report = SpendReport.build(items: items, folders: folders, names: ["-Users-biri-Diger-Proje": "Diger Proje"])

        // Çalışma kopyası projesine yazılır; proje olmayan klasör kendi adıyla ayrı durur.
        #expect(report.sorted(.week).map(\.name) == ["ornek", "Diger Proje"])
        #expect(report.total(.today) == 128 && report.total(.week) == 235)
        let project = try #require(report.groups.first { $0.isProject })
        #expect(project.tokens(.week) == 232 && project.tokens(.today) == 125)
        #expect(project.byAccount(.week, order: [two, one]).map(\.tokens) == [60, 172])
        #expect(project.byAccount(.today, order: [two, one]).map(\.tokens) == [125])
        #expect(project.top(.week, limit: 2).map(\.conversationID) == ["k1", "k9"])
        #expect(project.top(.today, limit: 8).map(\.conversationID) == ["k1"])
        #expect(report.groups.first { !$0.isProject }?.items.count == 1)
    }

    @Test func yenidenBaslatmaUyarisiSayilariVeBekleyenleriSoyler() {
        let one = SwitchBanner.restartWarning(target: "Tiger", count: 1, busy: 0)
        #expect(one.contains("1 Claude sekmesi") && one.contains("Tiger hesabında yeniden başlatılır") && !one.contains("tur bitince"))
        #expect(SwitchBanner.restartWarning(target: "Tiger", count: 1, busy: 1).contains("geçiş tur bitince yapılır"))
        let many = SwitchBanner.restartWarning(target: "Tiger", count: 3, busy: 2)
        #expect(many.contains("3 Claude sekmesi") && many.contains("2 sekmede Claude çalışıyor"))
        #expect(many.contains("alt ajanlar durur"))
        #expect(many.contains("Konuşmayı taşı") && many.contains("Yeni konuşma başlat") && many.contains("onay ister"))
    }

    @Test func eskiDosyalarYeniTercihleriVarsayilanlaAlir() throws {
        let old = Data(#"{"fontSize":14,"switchThreshold":80}"#.utf8)
        let preferences = try JSONDecoder().decode(Preferences.self, from: old)
        #expect(preferences.suggestSwitch && preferences.switchMovesProject && preferences.switchThreshold == 80)
        #expect(preferences.switchRestartsSessions && preferences.confirmSwitchRestart && !preferences.resumeAfterLimit)
        #expect(!preferences.switchStartsFresh)
        let account = try JSONDecoder().decode(Account.self, from: Data(#"{"id":"\#(UUID().uuidString)","name":"A","tint":"teal"}"#.utf8))
        #expect(account.joinsSwitching && account.offersSwitch == nil)
        let store = makeStore()
        let id = store.account(nil).id
        store.updateAccount(id, joinsSwitching: false)
        #expect(!store.account(id).joinsSwitching)
        store.updateAccount(id, joinsSwitching: true)
        #expect(store.account(id).offersSwitch == nil)
    }


    @Test func bekleyenOturumaYanitYalnizcaBeklerkenGider() throws {
        let store = makeStore()
        let id = try #require(store.addSession(.claude))
        store.answer(id, allow: true)
        #expect(store.inputRequests.isEmpty)
        store.apply(HookEvent(sessionID: id, name: .notification, notificationType: "permission_prompt", message: "Claude needs your permission to use Bash"))
        store.answer(id, allow: true)
        #expect(store.inputRequests[id] == InputRequest(text: "1", raw: true))
        store.consumeInput(for: id)
        // Çift tıklamanın ikincisi gönderilmez; yeni bir soru gelince yanıt yine gider.
        store.answer(id, allow: true)
        #expect(store.inputRequests.isEmpty)
        store.apply(HookEvent(sessionID: id, name: .notification, notificationType: "permission_prompt", message: "Claude needs your permission to use Edit"))
        store.answer(id, allow: false)
        #expect(store.inputRequests[id] == InputRequest(text: "\u{1B}", raw: true))
    }

    @Test func acilisKomutuSaklanirVeBosalincaSilinir() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json")
        let store = WorkspaceStore(fileURL: file)
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let id = try #require(store.addSession(.shell))
        store.setStartupCommand("  npm run dev \n", for: id)
        #expect(WorkspaceStore(fileURL: file).startupCommand(of: id) == "npm run dev")
        #expect(store.shellSessionIDs == [id])
        store.setStartupCommand("   ", for: id)
        #expect(WorkspaceStore(fileURL: file).activeSession?.startupCommand == nil)
    }

    @Test func gunlukDegerlerVeTercihVarsayilanlari() throws {
        #expect(UsageReader.daily(fromCumulative: [5, 12, 12, 40]) == [5, 7, 0, 28])
        #expect(UsageReader.daily(fromCumulative: []) == [])

        // Eski dosyada olmayan alanlar varsayılanını alır.
        let old = try JSONDecoder().decode(Preferences.self, from: Data(#"{"fontSize":15}"#.utf8))
        #expect(old.fontSize == 15)
        #expect(old.appearance == .dark)
        #expect(!old.keepScrollback)
        #expect(!Preferences().keepScrollback)
        let optedIn = try JSONDecoder().decode(Preferences.self, from: Data(#"{"keepScrollback":true}"#.utf8))
        #expect(optedIn.keepScrollback)
        #expect(old.switchThreshold == 90)
        #expect(old.showsMenuBarIcon)

        let store = makeStore()
        store.preferences.switchThreshold = 5
        #expect(store.preferences.switchThreshold == 50)

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let account = UUID()
        let samples = [LimitSample(date: now.addingTimeInterval(-8 * 86_400), account: account, fiveHour: 1, sevenDay: 2),
                       LimitSample(date: now.addingTimeInterval(-3600), account: account, fiveHour: 40, sevenDay: nil)]
        #expect(LimitSample.pruned(samples, now: now) == [samples[1]])

        let archive = LimitArchive(file: FileManager.default.temporaryDirectory.appending(path: "kokpit-limits-\(UUID().uuidString)/limits.json"))
        #expect(archive.loadHistory().isEmpty)
        archive.saveHistory(samples)
        #expect(archive.loadHistory() == samples)
    }
}

struct SelectiveCommitTests {
    @Test func yalnizcaSecilenDosyalarCommitEdilir() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-git-\(UUID().uuidString)/depo")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = URL(filePath: root.path(percentEncoded: false)).resolvingSymlinksInPath().path(percentEncoded: false)
        for arguments in [["init", "-b", "main"], ["config", "user.name", "Deneme"], ["config", "user.email", "deneme@ornek.com"], ["config", "commit.gpgsign", "false"]] {
            #expect(await GitService.run(arguments, in: path).ok)
        }
        try "bir\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try "bir\n".write(toFile: path + "/b.txt", atomically: true, encoding: .utf8)
        try await GitService.commitAll(message: "ilk", in: path)

        try "iki\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try "iki\n".write(toFile: path + "/b.txt", atomically: true, encoding: .utf8)
        try "yeni\n".write(toFile: path + "/yeni dosya.txt", atomically: true, encoding: .utf8)
        try await GitService.commit(message: "seçili", files: ["a.txt", "yeni dosya.txt"], in: path)

        let left = await GitService.changes(in: path).files
        #expect(left.map(\.path) == ["b.txt"])
        await #expect(throws: GitFailure.self) { try await GitService.commit(message: "boş", files: [], in: path) }
    }
}

struct FileLinkTests {
    private let files: Set<String> = ["/proje/src/a.swift", "/proje/README.md", "/Users/x/notlar.txt", "/proje/garip:ad.txt"]
    private func resolve(_ link: String) -> FileLink? {
        FileLink.resolve(link, directory: "/proje", home: "/Users/x") { files.contains($0) }
    }

    @Test func yolVeSatirAyrisir() {
        #expect(resolve("src/a.swift:42") == FileLink(path: "/proje/src/a.swift", line: 42))
        #expect(resolve("./src/a.swift:42:7") == FileLink(path: "/proje/src/a.swift", line: 42))
        #expect(resolve("/proje/README.md") == FileLink(path: "/proje/README.md", line: nil))
        #expect(resolve("~/notlar.txt:3") == FileLink(path: "/Users/x/notlar.txt", line: 3))
        #expect(resolve("file:///proje/src/a.swift") == FileLink(path: "/proje/src/a.swift", line: nil))
        #expect(resolve("src/../README.md:1") == FileLink(path: "/proje/README.md", line: 1))
        #expect(resolve("src/a.swift:") == FileLink(path: "/proje/src/a.swift", line: nil))
        #expect(resolve("src/a.swift:0") == FileLink(path: "/proje/src/a.swift", line: nil))
    }

    @Test func sondakiNoktalamaYoldanAyrilir() {
        #expect(resolve("/proje/README.md.") == FileLink(path: "/proje/README.md", line: nil))
        #expect(resolve("(src/a.swift:42),") == nil)
        #expect(resolve("src/a.swift:42),") == FileLink(path: "/proje/src/a.swift", line: 42))
        #expect(resolve("~/notlar.txt\"") == FileLink(path: "/Users/x/notlar.txt", line: nil))
    }

    @Test @MainActor func klasorVeUygulamaPaketiMenusuAcar() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-klasor-\(UUID().uuidString)")
        let app = root.appending(path: "Deneme.app")
        try FileManager.default.createDirectory(at: app.appending(path: "Contents"), withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let base = root.path(percentEncoded: false)
        let appPath = app.path(percentEncoded: false)
        #expect(FileLink.folder(appPath + ".", directory: "/") == (appPath.hasSuffix("/") ? String(appPath.dropLast()) : appPath))
        #expect(FileLink.resolve(app.path(percentEncoded: false), directory: "/") == nil)
        let view = KokpitTerminalView(frame: .zero)
        view.directory = base
        let titles = try #require(view.menu(forLink: "Deneme.app")).items.map(\.title)
        #expect(titles.contains("Finder’da göster") && titles.contains("Göreli yolu kopyala"))
        #expect(try #require(view.menu(forLink: ".")).items.first?.title == "Finder’da aç")
    }

    @Test func yalinDosyaAdiSatiriylaAyrisir() {
        #expect(FileLink.bareName("FileLink.swift:42")! == ("FileLink.swift", 42))
        #expect(FileLink.bareName("README.md.")! == ("README.md", nil))
        #expect(FileLink.bareName("package.json:3:7),")! == ("package.json", 3))
        #expect(FileLink.bareName("Kokpit.app")! == ("Kokpit.app", nil))
        #expect(FileLink.bareName("main") == nil)
        #expect(FileLink.bareName("v1.2") == nil)
        #expect(FileLink.bareName("src/a.swift") == nil)
        #expect(FileLink.bareName("https://a.com") == nil)
    }

    @Test func projedeAdlaAranirBagimlilikKlasorleriAtlanir() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-ara-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        for path in ["a/b/Hedef.swift", "c/Hedef.swift", "node_modules/x/Hedef.swift", ".gizli/Hedef.swift", "d/Baska.swift"] {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data().write(to: url)
        }
        var base = root.standardizedFileURL.path(percentEncoded: false)
        if base.hasSuffix("/") { base.removeLast() }
        #expect(FileLink.find(named: "Hedef.swift", in: base) == [base + "/c/Hedef.swift", base + "/a/b/Hedef.swift"])
        #expect(FileLink.find(named: "Yok.swift", in: base).isEmpty)
    }

    @Test func olmayanDosyaVeAdresAcilmaz() {
        #expect(resolve("src/yok.swift:3") == nil)
        #expect(resolve("https://example.com/a.swift") == nil)
        #expect(resolve("") == nil)
        #expect(resolve("src") == nil)
    }

    @Test func editorAdresiSatiriTasir() {
        let link = FileLink(path: "/proje/yeni dosya.swift", line: 12)
        #expect(link.editorURL(scheme: "vscode")?.absoluteString == "vscode://file/proje/yeni%20dosya.swift:12")
        #expect(FileLink(path: "/a.txt", line: nil).editorURL(scheme: "zed")?.absoluteString == "zed://file/a.txt")
    }
}

@MainActor
struct TaskLaunchTests {
    @Test func istemKomutSatirinaTekArgumanOlarakGider() {
        let fresh = ProcessEnvironment.arguments(for: .claude, shell: "/bin/zsh", launch: .fresh(id: "abc"), prompt: "it's a test\n-ikinci satır")
        #expect(fresh.last == "command claude --session-id 'abc' 'it'\\''s a test\n-ikinci satır'; exec '/bin/zsh' -l -i")
        let dashed = ProcessEnvironment.arguments(for: .claude, shell: "/bin/zsh", prompt: "--help")
        #expect(dashed.last?.contains("' --help'") == true)
        #expect(ProcessEnvironment.arguments(for: .shell, shell: "/bin/zsh", prompt: "x") == ["-l", "-i"])
    }

    @Test func baslangicIstemiBirKezVerilir() throws {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json"))
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let id = try #require(store.addSession(.claude, initialPrompt: "  testleri düzelt \n"))
        #expect(store.initialPrompts[id] == "testleri düzelt")
        // Terminal sekmesine ve boş isteme istem verilmez.
        let shell = try #require(store.addSession(.shell, initialPrompt: "ls"))
        #expect(store.initialPrompts[shell] == nil)
        let empty = try #require(store.addSession(.claude, initialPrompt: "   "))
        #expect(store.initialPrompts[empty] == nil)
        // Claude açılınca silinir: sekme yeniden başlarsa ikinci kez gönderilmez.
        store.apply(HookEvent(sessionID: id, name: .sessionStart))
        #expect(store.initialPrompts[id] == nil)

        let other = try #require(store.addSession(.claude, initialPrompt: "bir şey"))
        store.restart(other)
        #expect(store.initialPrompts[other] == nil)
    }

    @Test func gorevAdiIstemdenUretilir() {
        #expect(TaskName.derive(name: " ödeme ", prompt: "başka") == "ödeme")
        #expect(TaskName.derive(name: "", prompt: "Giriş ekranındaki hatayı düzelt, sonra test yaz") == "Giriş ekranındaki hatayı düzelt")
        #expect(TaskName.derive(name: "", prompt: "  ") == "")
    }

    @Test func konusmaKendiKlasorundeSurer() throws {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json"))
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let account = store.accounts[0].id
        let resumed = try #require(store.resumeConversation("11111111-2222-3333-4444-555555555555", at: "/tmp/baska", account: account))
        #expect(store.selectedProject?.path == "/tmp/baska")
        #expect(store.activeSession?.id == resumed)
        #expect(store.activeSession?.conversationID == "11111111-2222-3333-4444-555555555555")
        #expect(store.projects.count == 2)
        // Aynı klasör ikinci kez proje olarak eklenmez, açık konuşma yeniden açılmaz.
        #expect(store.resumeConversation("11111111-2222-3333-4444-555555555555", at: "/tmp/baska", account: account) == resumed)
        #expect(store.projects.count == 2)
    }
}

@MainActor
struct TurnTests {
    private func makeRepository() async throws -> String {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-git-\(UUID().uuidString)/depo")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = URL(filePath: root.path(percentEncoded: false)).resolvingSymlinksInPath().path(percentEncoded: false)
        for arguments in [["init", "-b", "main"], ["config", "user.name", "Deneme"], ["config", "user.email", "deneme@ornek.com"], ["config", "commit.gpgsign", "false"]] {
            #expect(await GitService.run(arguments, in: path).ok)
        }
        try "bir\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try "sil\n".write(toFile: path + "/silinecek.txt", atomically: true, encoding: .utf8)
        try "*.log\n".write(toFile: path + "/.gitignore", atomically: true, encoding: .utf8)
        try await GitService.commitAll(message: "ilk", in: path)
        return path
    }

    private func read(_ path: String) -> String? { try? String(contentsOfFile: path, encoding: .utf8) }

    @Test func anlikGoruntuCalismaKopyasinaDokunmaz() async throws {
        let path = try await makeRepository()
        try "elle\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try "yeni\n".write(toFile: path + "/izlenmeyen.txt", atomically: true, encoding: .utf8)
        let before = await GitService.run(["status", "--porcelain=v1"], in: path).stdout
        let tree = try #require(await GitService.snapshot(in: path))
        #expect(tree.count == 40)
        // Durum, dizin ve dosyalar aynı kalır; izlenmeyen dosya dizine eklenmez.
        #expect(await GitService.run(["status", "--porcelain=v1"], in: path).stdout == before)
        #expect(before.contains("?? izlenmeyen.txt"))
        // Aynı durum aynı ağacı verir.
        #expect(await GitService.snapshot(in: path) == tree)
        // Git deposu olmayan klasörde anlık görüntü yoktur.
        #expect(await GitService.snapshot(in: FileManager.default.temporaryDirectory.path(percentEncoded: false)) == nil)
    }

    @Test func turFarkiVeGeriAlma() async throws {
        let path = try await makeRepository()
        try "elle\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try "kalsin\n".write(toFile: path + "/onceki.txt", atomically: true, encoding: .utf8)
        let before = try #require(await GitService.snapshot(in: path))

        // "Tur": bir dosya değişir, biri eklenir, biri silinir; yok sayılan dosya hesaba girmez.
        try "claude\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try FileManager.default.createDirectory(atPath: path + "/alt", withIntermediateDirectories: true)
        try "yeni\n".write(toFile: path + "/alt/yeni dosya.txt", atomically: true, encoding: .utf8)
        try FileManager.default.removeItem(atPath: path + "/silinecek.txt")
        try "gürültü\n".write(toFile: path + "/x.log", atomically: true, encoding: .utf8)
        let after = try #require(await GitService.snapshot(in: path))

        let files = await GitService.changes(from: before, to: after, in: path)
        #expect(Set(files.map { "\($0.status) \($0.path)" }) == ["M a.txt", "A alt/yeni dosya.txt", "D silinecek.txt"])
        #expect(files.first { $0.path == "a.txt" }?.added == 1)
        let diff = await GitService.diff(of: "a.txt", from: before, to: after, in: path)
        #expect(diff.contains { $0.kind == .removed && $0.text == "elle" })
        #expect(diff.contains { $0.kind == .added && $0.text == "claude" })

        try await GitService.restore(to: before, from: after, in: path)
        #expect(read(path + "/a.txt") == "elle\n")
        #expect(read(path + "/silinecek.txt") == "sil\n")
        #expect(read(path + "/alt/yeni dosya.txt") == nil)
        // Turdan önce de var olan izlenmeyen dosya ve yok sayılan dosya yerinde kalır; commit'ler değişmez.
        #expect(read(path + "/onceki.txt") == "kalsin\n")
        #expect(read(path + "/x.log") == "gürültü\n")
        #expect(await GitService.snapshot(in: path) == before)
        #expect(await GitService.run(["rev-list", "--count", "HEAD"], in: path).stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "1")

        // Geri almayı geri al: turdan sonraki duruma dönülür.
        try await GitService.restore(to: after, from: before, in: path)
        #expect(read(path + "/a.txt") == "claude\n")
        #expect(read(path + "/alt/yeni dosya.txt") == "yeni\n")
        #expect(read(path + "/silinecek.txt") == nil)
    }

    @Test func turKaydiAraligiVeKirpma() async throws {
        let log = TurnLog()
        let id = UUID()
        #expect(log.range(of: 1, in: id) == nil)
        log.append("aaa", for: id)
        log.append("bbb", for: id)
        log.append("ccc", for: id)
        #expect(log.turns[id]?.map(\.id) == [1, 2, 3])
        let middle = try #require(log.range(of: 2, in: id))
        #expect(middle.from == "bbb" && middle.to == "ccc")
        let last = try #require(log.range(of: 3, in: id))
        #expect(last.from == "ccc" && last.to == nil)
        log.truncate(id, from: 2)
        #expect(log.turns[id]?.map(\.id) == [1])
        // Numara geri sarmaz: yeni tur eskisinin kimliğini almaz.
        log.append("ddd", for: id)
        #expect(log.turns[id]?.map(\.id) == [1, 4])
        for index in 0..<40 { log.append("t\(index)", for: id) }
        #expect(log.turns[id]?.count == TurnLog.limit)
        log.forget(id)
        #expect(log.turns[id] == nil)

        let path = try await makeRepository()
        await log.record(sessionID: id, directory: path)
        #expect(log.turns[id]?.count == 1)
        await log.record(sessionID: id, directory: FileManager.default.temporaryDirectory.path(percentEncoded: false))
        #expect(log.turns[id]?.count == 1)
    }

    @Test func panelModeliTurKapsaminiGosterir() async throws {
        let path = try await makeRepository()
        try "commit edilmemiş\n".write(toFile: path + "/eski.txt", atomically: true, encoding: .utf8)
        let before = try #require(await GitService.snapshot(in: path))
        try "tur\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        let model = ChangesModel()
        await model.refresh(directory: path)
        #expect(Set(model.changeSet.files.map(\.path)) == ["a.txt", "eski.txt"])
        // Tur kapsamında yalnızca o istemden sonra değişen görünür.
        await model.refresh(directory: path, scope: .turn(id: 1, from: before, to: nil))
        #expect(model.changeSet.files.map(\.path) == ["a.txt"])
        #expect(model.page?.sections.flatMap(\.rows).contains { $0.kind == .added && $0.text == "tur" } == true)
        #expect(GitService.parseNameStatus("M\0a b.txt\0A\0c.txt\0") == [ChangedFile(path: "a b.txt", status: "M"), ChangedFile(path: "c.txt", status: "A")])
    }
}

struct PullRequestTests {
    @Test func denetimlerSayilir() throws {
        let json = #"""
        {"number":12,"state":"OPEN","url":"https://github.com/o/r/pull/12","statusCheckRollup":[
          {"__typename":"CheckRun","status":"COMPLETED","conclusion":"SUCCESS"},
          {"__typename":"CheckRun","status":"COMPLETED","conclusion":"SKIPPED"},
          {"__typename":"CheckRun","status":"IN_PROGRESS","conclusion":""},
          {"__typename":"CheckRun","status":"COMPLETED","conclusion":"FAILURE"},
          {"__typename":"StatusContext","state":"SUCCESS"},
          {"__typename":"StatusContext","state":"PENDING"},
          {"__typename":"StatusContext","state":"ERROR"}]}
        """#
        let status = try #require(GitHubService.parse(json))
        #expect(status == PullRequestStatus(number: 12, url: "https://github.com/o/r/pull/12", state: "OPEN", passed: 3, failed: 2, pending: 2))
        #expect(status.checksLabel == "2 denetim başarısız")
        #expect(GitHubService.parse(#"{"number":3,"url":"u","state":"OPEN","statusCheckRollup":[]}"#)?.checksLabel == "denetim yok")
        #expect(GitHubService.parse("no pull requests found") == nil)
    }
}

struct ConversationSearchTests {
    @Test func butunProjelerdeAranir() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: "kokpit-ara-\(UUID().uuidString)")
        let projects = home.appending(path: ".claude/projects")
        func write(_ folder: String, _ id: String, cwd: String, _ text: String) throws {
            let directory = projects.appending(path: folder)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let lines = [
                #"{"type":"user","cwd":"\#(cwd)","message":{"role":"user","content":"\#(text)"}}"#,
                #"{"type":"ai-title","aiTitle":"Başlık \#(id)"}"#,
            ]
            try lines.joined(separator: "\n").write(to: directory.appending(path: "\(id).jsonl"), atomically: true, encoding: .utf8)
        }
        try write("-a", "bir", cwd: "/tmp/a", "Ödeme akışındaki ZamanAşımı hatasını bul")
        try write("-b", "iki", cwd: "/tmp/b", "başka bir konu")
        try write("-b", "uc", cwd: "/tmp/b", "burada da zamanaşımı (a.b) geçiyor\\nikinci satır")
        // Yardımcı ajan kayıtları aranmaz.
        try FileManager.default.createDirectory(at: projects.appending(path: "-a/bir/subagents"), withIntermediateDirectories: true)
        try "zamanaşımı".write(to: projects.appending(path: "-a/bir/subagents/x.jsonl"), atomically: true, encoding: .utf8)

        let hits = await ConversationSearch.search("ZamanAşımı", configDir: nil, home: home)
        // Büyük/küçük harf ayrılmaz: iki konuşma da bulunur, üçüncüsü ve yardımcı ajan kaydı bulunmaz.
        #expect(Set(hits.map(\.conversationID)) == ["bir", "uc"])
        let first = try #require(hits.first { $0.conversationID == "bir" })
        #expect(first.directory == "/tmp/a")
        #expect(first.title == "Başlık bir")
        #expect(first.snippet.contains("ZamanAşımı hatasını"))

        // Özel karakterler düz metin olarak aranır.
        let dotted = await ConversationSearch.search("(a.b)", configDir: nil, home: home)
        #expect(dotted.map(\.conversationID) == ["uc"])
        #expect(dotted.first?.snippet.contains("geçiyor ikinci satır") == true)

        #expect(await ConversationSearch.search("ab", configDir: nil, home: home).isEmpty)
        #expect(await ConversationSearch.search("hiç geçmeyen", configDir: nil, home: home).isEmpty)
        #expect(await ConversationSearch.search("konu", configDir: "/yok/boyle/klasor", home: home).isEmpty)
    }

    @Test func kacislarVeTemizleme() {
        #expect(ConversationSearch.escaped("a.b(c)") == #"a\.b\(c\)"#)
        // Öbekler boyutça dengelenir; boş öbek dönmez.
        let files = [("a", 100), ("b", 60), ("c", 50), ("d", 5)].map { (path: $0.0, size: $0.1) }
        #expect(ConversationSearch.chunks(of: files, count: 2) == [["a", "d"], ["b", "c"]])
        #expect(ConversationSearch.chunks(of: files, count: 8).count == 4)
        #expect(ConversationSearch.chunks(of: [], count: 8).isEmpty)
        #expect(ConversationSearch.clean(#"bir\n  iki \"üç\""#) == #"bir iki "üç""#)
    }
}

struct BrowserSendTests {
    @Test func secilenOgeIstemeDonusur() {
        let element = PickedElement(selector: "main > button.primary", html: "<button class=\"primary\">Kaydet</button>", text: "Kaydet")
        let prompt = element.prompt(address: "http://localhost:3000/")
        #expect(prompt.contains("Seçici: main > button.primary"))
        #expect(prompt.contains("Görünen metin: Kaydet"))
        #expect(prompt.contains("<button class=\"primary\">Kaydet</button>"))
        #expect(!PickedElement(selector: "div", html: "<div></div>", text: "").prompt(address: "x").contains("Görünen metin"))
    }
}

@MainActor
@Suite("Tarayıcı sekmeleri")
struct BrowserTabsTests {
    private let account = Account(name: "Deneme")

    @Test func herZamanEnAzBirSekmeVardir() {
        let tabs = BrowserTabs(account: account)
        #expect(tabs.tabs.count == 1)
        let only = tabs.selectedID
        tabs.close(only)
        #expect(tabs.tabs.count == 1)
        #expect(tabs.selectedID != only)
        #expect(tabs.selected.displayTitle == "Yeni sekme")
    }

    @Test func yeniSekmeSeciliSekmeninYanindaAcilirVeSecilir() {
        let tabs = BrowserTabs(account: account)
        let first = tabs.selectedID
        let second = tabs.newTab().id
        tabs.select(first)
        let third = tabs.newTab().id
        #expect(tabs.tabs.map(\.id) == [first, third, second])
        #expect(tabs.selectedID == third)
    }

    @Test func seciliSekmeKapaninicaKomsusuSecilir() {
        let tabs = BrowserTabs(account: account)
        let first = tabs.selectedID
        let second = tabs.newTab().id
        let third = tabs.newTab().id
        tabs.close(third)
        #expect(tabs.selectedID == second)
        tabs.close(first)
        #expect(tabs.selectedID == second)
        #expect(tabs.tabs.map(\.id) == [second])
    }

    @Test func sekmeSayisiSinirlidir() {
        let tabs = BrowserTabs(account: account)
        for _ in 0..<20 { tabs.newTab() }
        #expect(tabs.tabs.count == BrowserTabs.limit)
    }

    @Test func kontrolAlinincaButunSekmelerVeYenileriKapanir() async {
        let tabs = BrowserTabs(account: account)
        tabs.newTab()
        tabs.allowsClaude = false
        let later = tabs.newTab()
        #expect(tabs.tabs.allSatisfy { !$0.allowsClaude })
        #expect(!later.allowsClaude)
        let count = tabs.tabs.count
        let output = await tabs.runTool("navigate", arguments: ["url": "http://localhost:1", "new_tab": true])
        if case .failure = output {} else { Issue.record("Kontrol kullanıcıdayken araç çalıştı") }
        #expect(tabs.tabs.count == count)
    }

    @Test func kayitliAdreslerSekmeOlarakGeriGelir() {
        let tabs = BrowserTabs(account: account, urls: ["http://localhost:3000/", "http://localhost:4000/"], selected: "http://localhost:4000/")
        #expect(tabs.tabs.count == 2)
        #expect(tabs.selectedID == tabs.tabs[1].id)
    }

    @Test func acikSekmelerProjeyleSaklanir() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = WorkspaceStore(fileURL: file)
        let projectID = store.addProject(at: URL(filePath: "/tmp/ornek"))
        store.setBrowserTabs(["http://localhost:3000/", "http://localhost:4000/"], selected: "http://localhost:4000/", for: projectID)
        let reopened = WorkspaceStore(fileURL: file)
        #expect(reopened.selectedProject?.browserTabURLs == ["http://localhost:3000/", "http://localhost:4000/"])
        #expect(reopened.selectedProject?.browserURL == "http://localhost:4000/")
        reopened.setBrowserTabs([], selected: nil, for: projectID)
        #expect(reopened.selectedProject?.browserTabURLs == nil)
    }
}

@Suite("Git geçmişi")
struct GitHistoryTests {
    private func commit(_ id: String, _ parents: String...) -> GitCommit { GitCommit(id: id, parents: parents) }

    @Test func duzGecmisTekSeritteKalir() {
        let rows = GitGraph.layout([commit("c", "b"), commit("b", "a"), commit("a")])
        #expect(rows.map(\.column) == [0, 0, 0])
        #expect(rows[0] == GraphRow(column: 0, incoming: [], passing: [], outgoing: [0]))
        #expect(rows[1] == GraphRow(column: 0, incoming: [0], passing: [], outgoing: [0]))
        #expect(rows[2] == GraphRow(column: 0, incoming: [0], passing: [], outgoing: []))
    }

    @Test func birlestirmeIkinciSeritAcarVeOrtakAtadaKapanir() {
        // m, a ve b'yi birleştirir; ikisi de kök r'den çıkar.
        let rows = GitGraph.layout([commit("m", "a", "b"), commit("a", "r"), commit("b", "r"), commit("r")])
        #expect(rows[0] == GraphRow(column: 0, incoming: [], passing: [], outgoing: [0, 1]))
        #expect(rows[1] == GraphRow(column: 0, incoming: [0], passing: [1], outgoing: [0]))
        #expect(rows[2] == GraphRow(column: 1, incoming: [1], passing: [0], outgoing: [0]))
        #expect(rows[3] == GraphRow(column: 0, incoming: [0], passing: [], outgoing: []))
        #expect(rows.map(\.laneCount).max() == 2)
    }

    @Test func ikiAyriUcAyriSeritlerdeBaslar() {
        let rows = GitGraph.layout([commit("x", "r"), commit("y", "r"), commit("r")])
        #expect(rows.map(\.column) == [0, 1, 0])
        #expect(rows[1].outgoing == [0])
        #expect(rows[2].incoming == [0])
    }

    @Test func logCiktisiAyristirilir() {
        let text = "aaa\u{1f}bbb ccc\u{1f}Ada\u{1f}1700000000\u{1f}HEAD -> main, origin/main, tag: v1, origin/HEAD\u{1f}Birleştir: iki dal\u{1e}\nbbb\u{1f}\u{1f}Ada\u{1f}1690000000\u{1f}\u{1f}ilk\u{1e}\n"
        let commits = GitService.parseLog(text)
        #expect(commits.count == 2)
        #expect(commits[0].parents == ["bbb", "ccc"])
        #expect(commits[0].isMerge)
        #expect(commits[0].refs == ["main", "origin/main", "v1"])
        #expect(commits[0].subject == "Birleştir: iki dal")
        #expect(commits[0].date == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(commits[1].parents.isEmpty)
        #expect(commits[1].refs.isEmpty)
    }

    @Test func dallarVeEtiketlerAyristirilir() {
        let text = "refs/heads/main\u{1f}*\u{1f}[ahead 2, behind 4]\nrefs/heads/feature/x\u{1f} \u{1f}\nrefs/remotes/origin/HEAD\u{1f} \u{1f}\nrefs/remotes/origin/main\u{1f} \u{1f}\nrefs/tags/v1\u{1f} \u{1f}\n"
        let refs = GitService.parseRefs(text)
        #expect(refs.map(\.name) == ["main", "feature/x", "origin/main", "v1"])
        #expect(refs.map(\.kind) == [.local, .local, .remote, .tag])
        #expect(refs[0].isHead && refs[0].track == "↑2 ↓4")
        #expect(!refs[1].isHead && refs[1].track.isEmpty)
    }

    private func makeRepository() async throws -> String {
        let path = FileManager.default.temporaryDirectory.appending(path: "kokpit-gecmis-\(UUID().uuidString)").path(percentEncoded: false)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        for arguments in [["init", "-b", "main"], ["config", "user.name", "Deneme"], ["config", "user.email", "deneme@ornek.com"], ["config", "commit.gpgsign", "false"]] {
            let output = await GitService.run(arguments, in: path)
            try #require(output.ok)
        }
        return path
    }

    @Test func gercekDepodaGecmisDallarVeAyrintiOkunur() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        func step(_ arguments: String...) async throws { try #require(await GitService.run(arguments, in: path).ok) }
        try "bir\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try await step("add", "-A"); try await step("commit", "-m", "ilk")
        try await step("checkout", "-b", "ozellik")
        try "iki\n".write(toFile: path + "/b.txt", atomically: true, encoding: .utf8)
        try await step("add", "-A"); try await step("commit", "-m", "ozellik ekle")
        try await step("checkout", "main")
        try "bir\nuc\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try await step("add", "-A"); try await step("commit", "-m", "ana degisiklik")
        try await step("merge", "--no-ff", "-m", "birlestir", "ozellik")
        try await step("tag", "v1")

        let refs = await GitService.refs(in: path)
        #expect(refs.map(\.name) == ["main", "ozellik", "v1"])
        #expect(refs.first { $0.isHead }?.name == "main")

        let head = try #require(await GitService.history(revision: "HEAD", limit: 50, in: path))
        #expect(head.count == 4)
        #expect(head[0].subject == "birlestir" && head[0].isMerge)
        #expect(Set(head[0].refs) == ["main", "v1"])
        #expect(GitGraph.layout(head).map(\.laneCount).max() == 2)

        let branch = try #require(await GitService.history(revision: "refs/heads/ozellik", limit: 50, in: path))
        #expect(branch.map(\.subject) == ["ozellik ekle", "ilk"])
        let limited = try #require(await GitService.history(revision: nil, limit: 2, in: path))
        #expect(limited.count == 2)

        // Birleştirme, ilk ebeveyne göre: özellik dalının getirdiği dosya.
        let merge = await GitService.detail(of: head[0], in: path)
        #expect(merge.message == "birlestir")
        #expect(merge.files.map(\.path) == ["b.txt"])
        // Kök commit boş ağaca göre.
        let root = await GitService.detail(of: try #require(head.last), in: path)
        #expect(root.base == GitService.emptyTree)
        #expect(root.files.map(\.path) == ["a.txt"])
        #expect(root.files.first?.added == 1)
        let diff = await GitService.diff(of: "a.txt", from: root.base, to: root.commit.id, in: path)
        #expect(diff.contains { $0.kind == .added && $0.text == "bir" })
    }

    @Test func depoOlmayanKlasordeGecmisYoktur() async {
        let path = FileManager.default.temporaryDirectory.path(percentEncoded: false)
        #expect(await GitService.history(revision: "HEAD", limit: 5, in: path) == nil)
        #expect(await GitService.refs(in: path).isEmpty)
    }

    @MainActor
    @Test func gecmisPaneliProjeyleHatirlanir() {
        let file = FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let store = WorkspaceStore(fileURL: file)
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        store.toggleHistory()
        #expect(WorkspaceStore(fileURL: file).selectedProject?.showsHistory == true)
        store.toggleHistory()
        #expect(WorkspaceStore(fileURL: file).selectedProject?.showsHistory == nil)
    }
}

@Suite("Dal değiştirme")
struct BranchSwitchTests {
    private func step(_ path: String, _ arguments: String...) async throws { try #require(await GitService.run(arguments, in: path).ok) }

    private func makeRepository() async throws -> String {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-dal-\(UUID().uuidString)/depo")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = root.path(percentEncoded: false)
        try await step(path, "init", "-b", "main")
        for (key, value) in [("user.name", "Deneme"), ("user.email", "deneme@ornek.com"), ("commit.gpgsign", "false")] { try await step(path, "config", key, value) }
        try "bir\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try await step(path, "add", "-A"); try await step(path, "commit", "-m", "ilk")
        try await step(path, "checkout", "-b", "ozellik")
        try "ozellik\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try await step(path, "add", "-A"); try await step(path, "commit", "-m", "ozellik")
        try await step(path, "checkout", "main")
        return path
    }

    private func head(_ path: String) async -> String {
        await GitService.run(["rev-parse", "--abbrev-ref", "HEAD"], in: path).stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @Test func yerelDalaGecilir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let refs = await GitService.refs(in: path)
        try await GitService.switchBranch(to: try #require(refs.first { $0.name == "ozellik" }), existing: refs, in: path)
        #expect(await head(path) == "ozellik")
        #expect(await GitService.refs(in: path).first { $0.isHead }?.name == "ozellik")
    }

    @Test func ezilecekDegisiklikVarsaGecilmezVeDosyaKorunur() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try "kaydedilmemis\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        let refs = await GitService.refs(in: path)
        let target = try #require(refs.first { $0.name == "ozellik" })
        await #expect(throws: GitFailure.self) { try await GitService.switchBranch(to: target, existing: refs, in: path) }
        #expect(await head(path) == "main")
        #expect(try String(contentsOfFile: path + "/a.txt", encoding: .utf8) == "kaydedilmemis\n")
    }

    @Test func uzakDalYerelDalOlarakAlinir() async throws {
        let origin = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: origin) }
        let clone = FileManager.default.temporaryDirectory.appending(path: "kokpit-dal-\(UUID().uuidString)").path(percentEncoded: false)
        defer { try? FileManager.default.removeItem(atPath: clone) }
        try #require(await GitService.run(["clone", "-q", origin, clone], in: origin).ok)
        var refs = await GitService.refs(in: clone)
        #expect(!refs.contains { $0.kind == .local && $0.name == "ozellik" })
        let remote = try #require(refs.first { $0.name == "origin/ozellik" })
        try await GitService.switchBranch(to: remote, existing: refs, in: clone)
        #expect(await head(clone) == "ozellik")
        // Yerel dal artık var: uzak dal yeniden seçilince yeni dal açılmaz, var olana geçilir.
        try await step(clone, "switch", "main")
        refs = await GitService.refs(in: clone)
        try await GitService.switchBranch(to: remote, existing: refs, in: clone)
        #expect(await head(clone) == "ozellik")
    }

    @Test func etiketeGecilmez() async throws {
        let tag = GitRef(full: "refs/tags/v1", name: "v1", kind: .tag)
        await #expect(throws: GitFailure.self) { try await GitService.switchBranch(to: tag, existing: [tag], in: "/tmp") }
        #expect(GitService.localName(ofRemote: "origin/feature/x") == "feature/x")
    }
}

@Suite("Fetch, pull, push")
struct RemoteGitTests {
    private func step(_ path: String, _ arguments: String...) async throws { try #require(await GitService.run(arguments, in: path).ok) }

    private func configure(_ path: String) async throws {
        for (key, value) in [("user.name", "Deneme"), ("user.email", "deneme@ornek.com"), ("commit.gpgsign", "false")] { try await step(path, "config", key, value) }
    }

    private func commit(_ path: String, file: String, text: String, message: String) async throws {
        try text.write(toFile: path + "/" + file, atomically: true, encoding: .utf8)
        try await step(path, "add", "-A"); try await step(path, "commit", "-m", message)
    }

    private func subjects(_ path: String, _ revision: String = "HEAD") async -> [String] {
        (await GitService.history(revision: revision, limit: 20, in: path) ?? []).map(\.subject)
    }

    /// Çıplak bir uzak depo ve ondan alınmış iki çalışma kopyası.
    private func makeRemote() async throws -> (root: String, origin: String, mine: String, theirs: String) {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-uzak-\(UUID().uuidString)").path(percentEncoded: false)
        try FileManager.default.createDirectory(atPath: root, withIntermediateDirectories: true)
        let origin = root + "/origin.git", mine = root + "/benim", theirs = root + "/onlarin"
        try await step(root, "init", "-q", "--bare", "-b", "main", origin)
        try await step(root, "clone", "-q", origin, mine)
        try await configure(mine)
        try await step(mine, "checkout", "-q", "-b", "main")
        try await commit(mine, file: "a.txt", text: "bir\n", message: "ilk")
        try await step(mine, "push", "-q", "-u", "origin", "main")
        try await step(root, "clone", "-q", origin, theirs)
        try await configure(theirs)
        return (root, origin, mine, theirs)
    }

    @discardableResult
    private func pull(_ strategy: GitService.PullStrategy, in path: String) async throws(GitFailure) -> PullOutcome {
        guard let source = await GitService.upstream(of: "main", in: path) else { throw GitFailure(message: "upstream yok") }
        try await GitService.fetch(source, in: path)
        return try await GitService.integrate(source, into: "main", strategy: strategy, in: path)
    }

    @discardableResult
    private func push(in path: String) async throws(GitFailure) -> PushResult {
        let branch = await GitService.text(["symbolic-ref", "--short", "HEAD"], in: path)
        return try await GitService.push(try await GitService.pushPlan(for: branch, in: path), tags: nil, in: path)
    }

    @Test func fetchYenilikleriIndirirAmaDalaDokunmaz() async throws {
        let repo = try await makeRemote()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        try await commit(repo.theirs, file: "b.txt", text: "iki\n", message: "onlarin isi")
        try await step(repo.theirs, "push", "-q")
        try await GitService.fetch(in: repo.mine)
        #expect(await subjects(repo.mine) == ["ilk"])
        #expect(await subjects(repo.mine, "refs/remotes/origin/main") == ["onlarin isi", "ilk"])
        #expect(await GitService.refs(in: repo.mine).first { $0.isHead }?.track == "↓1")
    }

    @Test func pullDaliGuncellerVeGuncelseSoyler() async throws {
        let repo = try await makeRemote()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        try await commit(repo.theirs, file: "b.txt", text: "iki\n", message: "onlarin isi")
        try await step(repo.theirs, "push", "-q")
        try await pull(.configured, in: repo.mine)
        #expect(await subjects(repo.mine) == ["onlarin isi", "ilk"])
        guard case .upToDate = try await pull(.merge, in: repo.mine) else { Issue.record("Güncel branch yeniden güncellendi"); return }
    }

    @Test func rebaseIlePullYerelCommitiUsteTasir() async throws {
        let repo = try await makeRemote()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        try await commit(repo.theirs, file: "b.txt", text: "iki\n", message: "onlarin isi")
        try await step(repo.theirs, "push", "-q")
        try await commit(repo.mine, file: "c.txt", text: "uc\n", message: "benim isim")
        try await pull(.rebase, in: repo.mine)
        #expect(await subjects(repo.mine) == ["benim isim", "onlarin isi", "ilk"])
    }

    @Test func cakisanPullHataVerir() async throws {
        let repo = try await makeRemote()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        try await commit(repo.theirs, file: "a.txt", text: "onlarin\n", message: "onlarin isi")
        try await step(repo.theirs, "push", "-q")
        try await commit(repo.mine, file: "a.txt", text: "benim\n", message: "benim isim")
        do {
            try await pull(.merge, in: repo.mine)
            Issue.record("Çakışan pull başarılı sayıldı")
        } catch {
            #expect(error.message == GitService.conflictKept)
        }
    }

    @Test func pushCommitiGonderirVeZorlamaz() async throws {
        let repo = try await makeRemote()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        try await commit(repo.mine, file: "c.txt", text: "uc\n", message: "benim isim")
        try await push(in: repo.mine)
        #expect(await subjects(repo.origin, "refs/heads/main") == ["benim isim", "ilk"])
        #expect(try await push(in: repo.mine).branch == .upToDate)

        // Uzak dal ilerideyse push reddedilir ve uzak depo değişmez.
        try await step(repo.theirs, "pull", "-q")
        try await commit(repo.theirs, file: "b.txt", text: "iki\n", message: "onlarin isi")
        try await step(repo.theirs, "push", "-q")
        try await commit(repo.mine, file: "d.txt", text: "dort\n", message: "gecikmis")
        #expect(try await push(in: repo.mine).branch == .rejected)
        #expect(await subjects(repo.origin, "refs/heads/main") == ["onlarin isi", "benim isim", "ilk"])
    }

    @Test func yeniDalUzaktaAcilirVeIzlenir() async throws {
        let repo = try await makeRemote()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        try await step(repo.mine, "checkout", "-q", "-b", "ozellik")
        try await commit(repo.mine, file: "o.txt", text: "o\n", message: "ozellik")
        try await push(in: repo.mine)
        #expect(await subjects(repo.origin, "refs/heads/ozellik") == ["ozellik", "ilk"])
        #expect(await GitService.run(["rev-parse", "--abbrev-ref", "@{u}"], in: repo.mine).stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "origin/ozellik")
    }

    @Test func uzakDepoYoksaPushAciklamaylaReddedilir() async throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "kokpit-uzak-\(UUID().uuidString)").path(percentEncoded: false)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await step(path, "init", "-q", "-b", "main")
        try await configure(path)
        try await commit(path, file: "a.txt", text: "bir\n", message: "ilk")
        do {
            try await push(in: path)
            Issue.record("Uzak deposu olmayan depoda push başarılı sayıldı")
        } catch {
            #expect(error.message == "Bu reponun remote'u yok.")
        }
    }

    @Test func sureDolunaIslemSonlanir() async {
        let output = await GitService.runRemote(["fetch", "--upload-pack=sleep 30", "ext::sleep 30", "main"], in: "/tmp", timeout: .milliseconds(300))
        #expect(!output.ok)
    }
}

@Suite("Dal ağacı")
struct RefTreeTests {
    private func local(_ name: String) -> GitRef { GitRef(full: "refs/heads/\(name)", name: name, kind: .local) }

    @Test func dallarKlasorlereAyrilirOnceDallarSonraKlasorler() {
        let tree = RefTree.build(["master", "chore/bump-1.3.10", "dev", "chore/bump-1.3.9", "feature/ui/kart", "feature/api"].map(local), prefix: "local")
        #expect(tree.map(\.name) == ["dev", "master", "chore", "feature"])
        #expect(tree[0].ref?.name == "dev" && tree[0].children.isEmpty)
        // Sayılar sayı olarak sıralanır: 1.3.9, 1.3.10'dan önce gelir.
        #expect(tree[2].ref == nil && tree[2].children.map(\.name) == ["bump-1.3.9", "bump-1.3.10"])
        #expect(tree[2].children[0].ref?.full == "refs/heads/chore/bump-1.3.9")
        #expect(tree[3].children.map(\.name) == ["api", "ui"])
        #expect(tree[3].children[1].children.map(\.name) == ["kart"])
        #expect(tree[3].children[1].id == "local/feature/ui")
    }

    @Test func uzakDallardaIlkKlasorUzakDepodur() {
        let refs = ["origin/master", "origin/fix/x", "upstream/main"].map { GitRef(full: "refs/remotes/\($0)", name: $0, kind: .remote) }
        let tree = RefTree.build(refs, prefix: "remote")
        #expect(tree.map(\.name) == ["origin", "upstream"])
        #expect(tree[0].children.map(\.name) == ["master", "fix"])
        #expect(tree[0].children[1].children.first?.ref?.name == "origin/fix/x")
    }

    @Test func dalinUstKlasorleriBulunur() {
        #expect(RefTree.ancestors(of: "feature/ui/kart", prefix: "local") == ["local/feature", "local/feature/ui"])
        #expect(RefTree.ancestors(of: "main", prefix: "local").isEmpty)
    }
}

@Suite("Dal arama ve klasör durumu")
struct RefTreeStateTests {
    private let refs = [
        GitRef(full: "refs/heads/main", name: "main", kind: .local),
        GitRef(full: "refs/heads/feature/ui/kart", name: "feature/ui/kart", kind: .local, isHead: true),
        GitRef(full: "refs/heads/fix/giris", name: "fix/giris", kind: .local),
        GitRef(full: "refs/remotes/origin/main", name: "origin/main", kind: .remote),
        GitRef(full: "refs/remotes/upstream/dev", name: "upstream/dev", kind: .remote),
        GitRef(full: "refs/tags/v1.0", name: "v1.0", kind: .tag),
    ]

    @Test func aramaAdinHerYerindeVeBuyukKucukAyrimsizEslesir() {
        #expect(RefTree.filter(refs, query: "KART").map(\.name) == ["feature/ui/kart"])
        #expect(RefTree.filter(refs, query: "main").map(\.name) == ["main", "origin/main"])
        #expect(RefTree.filter(refs, query: "origin ma").map(\.name) == ["origin/main"])
        #expect(RefTree.filter(refs, query: "  ") == refs)
        #expect(RefTree.filter(refs, query: "yok").isEmpty)
    }

    @Test func varsayilandaGeçerliDalinKlasorleriVeUzakDepolarAciktir() {
        #expect(RefTree.defaultExpanded(refs) == ["local", "remote", "remote/origin", "remote/upstream", "local/feature", "local/feature/ui"])
    }

    @Test func acikKlasorlerDepoBasinaSaklanir() throws {
        let name = "kokpit-test-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(RefTree.loadExpanded(for: "/depo/a", defaults: defaults) == nil)
        RefTree.saveExpanded(["local", "local/fix"], for: "/depo/a", defaults: defaults)
        #expect(RefTree.loadExpanded(for: "/depo/a", defaults: defaults) == ["local", "local/fix"])
        #expect(RefTree.loadExpanded(for: "/depo/b", defaults: defaults) == nil)
        // Hepsi kapatılmışsa bu da hatırlanır; varsayılana dönülmez.
        RefTree.saveExpanded([], for: "/depo/a", defaults: defaults)
        #expect(RefTree.loadExpanded(for: "/depo/a", defaults: defaults) == [])
    }
}

@Suite("Cherry-pick ve commit silme")
struct HistoryEditTests {
    private func step(_ path: String, _ arguments: String...) async throws { try #require(await GitService.run(arguments, in: path).ok) }

    private func commit(_ path: String, file: String, text: String, message: String) async throws {
        try text.write(toFile: path + "/" + file, atomically: true, encoding: .utf8)
        try await step(path, "add", "-A"); try await step(path, "commit", "-q", "-m", message)
    }

    private func log(_ path: String, _ revision: String = "HEAD") async -> [GitCommit] {
        await GitService.history(revision: revision, limit: 30, in: path) ?? []
    }

    private func exists(_ path: String, _ file: String) -> Bool { FileManager.default.fileExists(atPath: path + "/" + file) }

    /// main: ilk → a → b → c (her biri ayrı dosya).
    private func makeRepository() async throws -> String {
        let path = FileManager.default.temporaryDirectory.appending(path: "kokpit-duzen-\(UUID().uuidString)").path(percentEncoded: false)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try await step(path, "init", "-q", "-b", "main")
        for (key, value) in [("user.name", "Deneme"), ("user.email", "deneme@ornek.com"), ("commit.gpgsign", "false")] { try await step(path, "config", key, value) }
        try await commit(path, file: "ilk.txt", text: "ilk\n", message: "ilk")
        for name in ["a", "b", "c"] { try await commit(path, file: "\(name).txt", text: "\(name)\n", message: name) }
        return path
    }

    @Test func ortadakiCommitSilinirSonrakilerKalir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let before = await log(path)
        let target = try #require(before.first { $0.subject == "b" })
        let old = try await GitService.dropCommit(target, in: path)
        #expect(old == before[0].id)
        #expect(await log(path).map(\.subject) == ["c", "a", "ilk"])
        #expect(!exists(path, "b.txt") && exists(path, "c.txt") && exists(path, "a.txt"))
        // Eski duruma dönülebilir.
        try await step(path, "reset", "-q", "--hard", old)
        #expect(await log(path).map(\.subject) == ["c", "b", "a", "ilk"])
    }

    @Test func sonCommitSilinir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await GitService.dropCommit(try #require(await log(path).first), in: path)
        #expect(await log(path).map(\.subject) == ["b", "a", "ilk"])
        #expect(!exists(path, "c.txt"))
    }

    @Test func sonrakiCommitDayaniyorsaSilinmezVeDepoTemizKalir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await commit(path, file: "c.txt", text: "c\nek\n", message: "c'yi degistir")
        let before = await log(path)
        let target = try #require(before.first { $0.subject == "c" })
        await #expect(throws: GitFailure.self) { try await GitService.dropCommit(target, in: path) }
        #expect(await log(path) == before)
        #expect(await GitService.run(["status", "--porcelain"], in: path).stdout.isEmpty)
        #expect(!FileManager.default.fileExists(atPath: path + "/.git/rebase-merge"))
    }

    @Test func engellerNedeniyleSilmeReddedilir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let commits = await log(path)
        #expect(await GitService.dropBlocker(of: try #require(commits.last), in: path) == "Reponun ilk commit'i silinemez.")
        #expect(await GitService.dropBlocker(of: commits[1], in: path) == nil)

        // Kaydedilmemiş değişiklik.
        try "kirli\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        #expect(await GitService.dropBlocker(of: commits[1], in: path)?.contains("Commit edilmemiş") == true)
        try await step(path, "checkout", "-q", "--", "a.txt")

        // Başka dalın commit'i.
        try await step(path, "checkout", "-q", "-b", "yan", commits[2].id)
        try await commit(path, file: "yan.txt", text: "yan\n", message: "yan")
        let side = try #require(await log(path).first)
        try await step(path, "checkout", "-q", "main")
        #expect(await GitService.dropBlocker(of: side, in: path)?.contains("branch'te değil") == true)

        // Birleştirme commit'i ve ondan önceki commit.
        try await step(path, "merge", "-q", "--no-ff", "-m", "birlestir", "yan")
        let merged = await log(path)
        #expect(await GitService.dropBlocker(of: merged[0], in: path) == "Merge commit'i silinemez.")
        #expect(await GitService.dropBlocker(of: try #require(merged.first { $0.subject == "b" }), in: path)?.contains("merge commit'i var") == true)
        await #expect(throws: GitFailure.self) { try await GitService.dropCommit(merged[0], in: path) }
        #expect(await log(path) == merged)
    }

    @Test func gonderilmisCommitSilinmez() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let origin = path + "-origin.git"
        defer { try? FileManager.default.removeItem(atPath: origin) }
        try await step(path, "init", "-q", "--bare", origin)
        try await step(path, "remote", "add", "origin", origin)
        try await step(path, "push", "-q", "-u", "origin", "main")
        try await commit(path, file: "d.txt", text: "d\n", message: "gonderilmemis")
        let commits = await log(path)
        #expect(await GitService.dropBlocker(of: commits[1], in: path)?.contains("remote'a push edilmiş") == true)
        #expect(await GitService.dropBlocker(of: commits[0], in: path) == nil)
    }

    @Test func cherryPickBaskaDalinCommitiniUygular() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await step(path, "checkout", "-q", "-b", "yan")
        try await commit(path, file: "yan.txt", text: "yan\n", message: "yan isi")
        let side = try #require(await log(path).first)
        try await step(path, "checkout", "-q", "main")
        // Ana dal ilerlemiş olsun; yoksa aynı ebeveynle aynı içerik aynı hash'i üretir.
        try await commit(path, file: "d.txt", text: "d\n", message: "d")
        try await GitService.cherryPick(side, in: path)
        let after = await log(path)
        #expect(after.map(\.subject) == ["yan isi", "d", "c", "b", "a", "ilk"])
        #expect(after[0].id != side.id && exists(path, "yan.txt"))
        // Artık bu dalda olan commit yeniden uygulanmaz.
        await #expect(throws: GitFailure.self) { try await GitService.cherryPick(after[1], in: path) }
    }

    @Test func cakisanCherryPickGeriAlinir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await step(path, "checkout", "-q", "-b", "yan")
        try await commit(path, file: "a.txt", text: "yan\n", message: "yan a")
        let side = try #require(await log(path).first)
        try await step(path, "checkout", "-q", "main")
        try await commit(path, file: "a.txt", text: "ana\n", message: "ana a")
        let before = await log(path)
        do {
            try await GitService.cherryPick(side, in: path)
            Issue.record("Çakışan cherry-pick başarılı sayıldı")
        } catch {
            #expect(error.message.contains("hiçbir şey değişmedi"))
        }
        #expect(await log(path) == before)
        #expect(await GitService.run(["status", "--porcelain"], in: path).stdout.isEmpty)
        #expect(try String(contentsOfFile: path + "/a.txt", encoding: .utf8) == "ana\n")
    }
}

@Suite("Revert ve dal silme")
struct RevertAndBranchDeleteTests {
    private func step(_ path: String, _ arguments: String...) async throws { try #require(await GitService.run(arguments, in: path).ok) }

    private func commit(_ path: String, file: String, text: String, message: String) async throws {
        try text.write(toFile: path + "/" + file, atomically: true, encoding: .utf8)
        try await step(path, "add", "-A"); try await step(path, "commit", "-q", "-m", message)
    }

    private func log(_ path: String, _ revision: String = "HEAD") async -> [GitCommit] {
        await GitService.history(revision: revision, limit: 30, in: path) ?? []
    }

    private func makeRepository() async throws -> String {
        let path = FileManager.default.temporaryDirectory.appending(path: "kokpit-revert-\(UUID().uuidString)").path(percentEncoded: false)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try await step(path, "init", "-q", "-b", "main")
        for (key, value) in [("user.name", "Deneme"), ("user.email", "deneme@ornek.com"), ("commit.gpgsign", "false")] { try await step(path, "config", key, value) }
        try await commit(path, file: "ilk.txt", text: "ilk\n", message: "ilk")
        try await commit(path, file: "a.txt", text: "a\n", message: "a")
        try await commit(path, file: "b.txt", text: "b\n", message: "b")
        return path
    }

    @Test func revertYeniCommitleDegisikligiTersineCevirir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let before = await log(path)
        try await GitService.revert(try #require(before.first { $0.subject == "a" }), in: path)
        let after = await log(path)
        #expect(after.count == before.count + 1)
        #expect(after[0].subject == "Revert \"a\"")
        // Geçmiş yeniden yazılmadı: eski commit'ler aynı hash'lerle duruyor.
        #expect(after.dropFirst().map(\.id) == before.map(\.id))
        #expect(!FileManager.default.fileExists(atPath: path + "/a.txt"))
        #expect(FileManager.default.fileExists(atPath: path + "/b.txt"))
    }

    @Test func cakisanRevertGeriAlinir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await commit(path, file: "a.txt", text: "a\nek\n", message: "a'yi degistir")
        let before = await log(path)
        let target = try #require(before.first { $0.subject == "a" })
        do {
            try await GitService.revert(target, in: path)
            Issue.record("Çakışan revert başarılı sayıldı")
        } catch {
            #expect(error.message.contains("hiçbir şey değişmedi"))
        }
        #expect(await log(path).map(\.id) == before.map(\.id))
        #expect(await GitService.run(["status", "--porcelain"], in: path).stdout.isEmpty)
    }

    @Test func baskaDalinVeBirlestirmeninRevertiReddedilir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await step(path, "checkout", "-q", "-b", "yan")
        try await commit(path, file: "yan.txt", text: "yan\n", message: "yan")
        let side = try #require(await log(path).first)
        try await step(path, "checkout", "-q", "main")
        await #expect(throws: GitFailure.self) { try await GitService.revert(side, in: path) }
        try await step(path, "merge", "-q", "--no-ff", "-m", "birlestir", "yan")
        let merge = try #require(await log(path).first)
        await #expect(throws: GitFailure.self) { try await GitService.revert(merge, in: path) }
        #expect(await log(path).first?.id == merge.id)
    }

    @Test func birlesmisDalKayipsizSilinir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await step(path, "branch", "eski")
        let ref = try #require(await GitService.refs(in: path).first { $0.name == "eski" })
        #expect(await GitService.uniqueCommitCount(of: ref, in: path) == 0)
        try await GitService.deleteBranch(ref, in: path)
        #expect(await GitService.refs(in: path).map(\.name) == ["main"])
    }

    @Test func birlesmemisDalinCommitleriSayilirVeDalGeriGetirilebilir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await step(path, "checkout", "-q", "-b", "deneme/yarim")
        try await commit(path, file: "x.txt", text: "x\n", message: "x")
        try await commit(path, file: "y.txt", text: "y\n", message: "y")
        try await step(path, "checkout", "-q", "main")
        let ref = try #require(await GitService.refs(in: path).first { $0.name == "deneme/yarim" })
        #expect(await GitService.uniqueCommitCount(of: ref, in: path) == 2)
        let tip = try await GitService.deleteBranch(ref, in: path)
        #expect(await GitService.refs(in: path).map(\.name) == ["main"])
        try await step(path, "branch", "deneme/yarim", tip)
        #expect(await log(path, "refs/heads/deneme/yarim").map(\.subject).prefix(2) == ["y", "x"])
    }

    @Test func uzerindeOlunanDalVeYerelOlmayanlarSilinmez() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let head = try #require(await GitService.refs(in: path).first { $0.isHead })
        do {
            try await GitService.deleteBranch(head, in: path)
            Issue.record("Üzerinde olunan dal silindi")
        } catch {
            #expect(error.message.contains("Üzerinde olduğun branch"))
        }
        let remote = GitRef(full: "refs/remotes/origin/main", name: "origin/main", kind: .remote)
        await #expect(throws: GitFailure.self) { try await GitService.deleteBranch(remote, in: path) }
        let tag = GitRef(full: "refs/tags/v1", name: "v1", kind: .tag)
        await #expect(throws: GitFailure.self) { try await GitService.deleteBranch(tag, in: path) }
        #expect(await GitService.refs(in: path).map(\.name) == ["main"])
    }
}

@Suite("Uzak dal silme")
struct RemoteBranchDeleteTests {
    private func step(_ path: String, _ arguments: String...) async throws { try #require(await GitService.run(arguments, in: path).ok) }

    private func commit(_ path: String, file: String, message: String) async throws {
        try "\(message)\n".write(toFile: path + "/" + file, atomically: true, encoding: .utf8)
        try await step(path, "add", "-A"); try await step(path, "commit", "-q", "-m", message)
    }

    private func branches(_ path: String) async -> [String] {
        await GitService.run(["for-each-ref", "--format=%(refname:short)", "refs/heads"], in: path).stdout.split(separator: "\n").map(String.init)
    }

    /// Çıplak uzak depo (main, ozellik, yarim) ve ondan alınmış çalışma kopyası.
    private func makeRemote() async throws -> (root: String, origin: String, clone: String) {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-uzaksil-\(UUID().uuidString)").path(percentEncoded: false)
        let seed = root + "/tohum", origin = root + "/origin.git", clone = root + "/kopya"
        try FileManager.default.createDirectory(atPath: seed, withIntermediateDirectories: true)
        try await step(seed, "init", "-q", "-b", "main")
        for (key, value) in [("user.name", "Deneme"), ("user.email", "deneme@ornek.com"), ("commit.gpgsign", "false")] { try await step(seed, "config", key, value) }
        try await commit(seed, file: "a.txt", message: "ilk")
        try await step(seed, "branch", "ozellik")
        try await step(seed, "checkout", "-q", "-b", "yarim")
        try await commit(seed, file: "y.txt", message: "yarim is")
        try await step(seed, "checkout", "-q", "main")
        try await step(root, "clone", "-q", "--bare", seed, origin)
        try await step(root, "clone", "-q", origin, clone)
        return (root, origin, clone)
    }

    private func remoteRef(_ name: String, in path: String) async throws -> GitRef {
        try #require(await GitService.refs(in: path).first { $0.kind == .remote && $0.name == name })
    }

    @Test func uzakDalSilinirVeGeriGetirilebilir() async throws {
        let repo = try await makeRemote()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        let ref = try await remoteRef("origin/yarim", in: repo.clone)
        #expect(await GitService.remoteDeletionBlocker(of: ref, in: repo.clone) == nil)
        #expect(await GitService.uniqueCommitCount(of: ref, in: repo.clone) == 1)
        guard case .deleted(let tip) = try await GitService.deleteRemoteBranch(ref, in: repo.clone) else {
            Issue.record("Dal silinmedi")
            return
        }
        #expect(await branches(repo.origin) == ["main", "ozellik"])
        #expect(!(await GitService.refs(in: repo.clone)).contains { $0.name == "origin/yarim" })
        try await step(repo.clone, "push", "-q", "origin", "\(tip):refs/heads/yarim")
        #expect(await branches(repo.origin) == ["main", "ozellik", "yarim"])
    }

    @Test func varsayilanDalVeMainSilinmez() async throws {
        let repo = try await makeRemote()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        let main = try await remoteRef("origin/main", in: repo.clone)
        #expect(await GitService.remoteDeletionBlocker(of: main, in: repo.clone)?.contains("varsayılan branch'i") == true)
        await #expect(throws: GitFailure.self) { _ = try await GitService.deleteRemoteBranch(main, in: repo.clone) }
        // Varsayılan dal bilgisi yoksa da main korunur.
        try await step(repo.clone, "remote", "set-head", "origin", "--delete")
        #expect(await GitService.remoteDeletionBlocker(of: main, in: repo.clone) == "main branch'i buradan silinmez.")
        #expect(await branches(repo.origin).contains("main"))
        let local = GitRef(full: "refs/heads/main", name: "main", kind: .local)
        #expect(await GitService.remoteDeletionBlocker(of: local, in: repo.clone) == "Bu bir remote branch değil.")
    }

    @Test func uzaktaZatenSilinmisDalListedenKaldirilir() async throws {
        let repo = try await makeRemote()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        let ref = try await remoteRef("origin/ozellik", in: repo.clone)
        try await step(repo.origin, "branch", "-D", "ozellik")
        #expect(try await GitService.deleteRemoteBranch(ref, in: repo.clone) == .alreadyGone)
        #expect(!(await GitService.refs(in: repo.clone)).contains { $0.name == "origin/ozellik" })
    }

    @Test func uzakDepoAdiEnUzunEslesmeyleAyrilir() {
        #expect(GitService.splitRemote("origin/feature/x", remotes: ["origin"])?.branch == "feature/x")
        let nested = GitService.splitRemote("ekip/ana/fix", remotes: ["ekip", "ekip/ana"])
        #expect(nested?.remote == "ekip/ana" && nested?.branch == "fix")
        #expect(GitService.splitRemote("baska/x", remotes: ["origin"]) == nil)
    }

    @MainActor @Test func onayMetniUzakVeYerelIcinAyridir() {
        let remote = GitRef(full: "refs/remotes/origin/x", name: "origin/x", kind: .remote)
        #expect(HistoryPane.deletionMessage(.init(ref: remote, unique: 2)).contains("herkesi etkiler"))
        #expect(HistoryPane.deletionMessage(.init(ref: remote, unique: 2)).contains("2 commit"))
        let local = GitRef(full: "refs/heads/x", name: "x", kind: .local)
        #expect(HistoryPane.deletionMessage(.init(ref: local, unique: 0)).contains("hiçbir commit kaybolmaz"))
    }
}

@Suite("Çakışma çözme")
struct ConflictResolutionTests {
    private func step(_ path: String, _ arguments: String...) async throws { try #require(await GitService.run(arguments, in: path).ok) }

    private func commit(_ path: String, file: String, text: String, message: String) async throws {
        try text.write(toFile: path + "/" + file, atomically: true, encoding: .utf8)
        try await step(path, "add", "-A"); try await step(path, "commit", "-q", "-m", message)
    }

    private func subjects(_ path: String) async -> [String] {
        (await GitService.history(revision: "HEAD", limit: 30, in: path) ?? []).map(\.subject)
    }

    private func read(_ path: String, _ file: String) -> String? { try? String(contentsOfFile: path + "/" + file, encoding: .utf8) }

    /// main: ilk → "ana a" (a.txt = ana); yan: ilk → "yan a" (a.txt = yan) → "yan b" (b.txt). main üzerinde döner.
    private func makeRepository() async throws -> (path: String, side: [GitCommit]) {
        let path = FileManager.default.temporaryDirectory.appending(path: "kokpit-cakisma-\(UUID().uuidString)").path(percentEncoded: false)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try await step(path, "init", "-q", "-b", "main")
        for (key, value) in [("user.name", "Deneme"), ("user.email", "deneme@ornek.com"), ("commit.gpgsign", "false")] { try await step(path, "config", key, value) }
        try await commit(path, file: "a.txt", text: "ilk\n", message: "ilk")
        try await step(path, "checkout", "-q", "-b", "yan")
        try await commit(path, file: "a.txt", text: "yan\n", message: "yan a")
        try await commit(path, file: "b.txt", text: "b\n", message: "yan b")
        let side = await GitService.history(revision: "HEAD", limit: 5, in: path) ?? []
        try await step(path, "checkout", "-q", "main")
        try await commit(path, file: "a.txt", text: "ana\n", message: "ana a")
        return (path, side)
    }

    @Test func temizDepodaYarimIslemYok() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.path) }
        #expect(await GitService.conflictState(in: repo.path) == nil)
    }

    @Test func cherryPickCakismasiGelenHalleCozulurVeTamamlanir() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.path) }
        let target = try #require(repo.side.first { $0.subject == "yan a" })
        do {
            try await GitService.cherryPick(target, keepConflict: true, in: repo.path)
            Issue.record("Çakışma çıkmadı")
        } catch {
            #expect(error.message == GitService.conflictKept)
        }
        #expect(await GitService.conflictState(in: repo.path) == ConflictState(operation: .cherryPick, files: ["a.txt"]))
        #expect(GitService.firstConflictLine(of: "a.txt", in: repo.path) == 1)
        // Çözülmeden devam edilemez.
        await #expect(throws: GitFailure.self) { try await GitService.continueOperation(.cherryPick, in: repo.path) }
        try await GitService.resolve("a.txt", taking: .theirs, in: repo.path)
        #expect(await GitService.conflictState(in: repo.path) == ConflictState(operation: .cherryPick, files: []))
        try await GitService.continueOperation(.cherryPick, in: repo.path)
        #expect(await GitService.conflictState(in: repo.path) == nil)
        #expect(await subjects(repo.path) == ["yan a", "ana a", "ilk"])
        #expect(read(repo.path, "a.txt") == "yan\n")
    }

    @Test func elleDuzenlenenDosyaIsaretlerKalkincaKabulEdilir() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.path) }
        _ = await GitService.run(["merge", "--no-edit", "yan"], in: repo.path)
        #expect(await GitService.conflictState(in: repo.path) == ConflictState(operation: .merge, files: ["a.txt"]))
        do {
            try await GitService.markResolved("a.txt", in: repo.path)
            Issue.record("İşaretli dosya çözüldü sayıldı")
        } catch {
            #expect(error.message.contains("conflict işaretleri"))
        }
        try "ana ve yan\n".write(toFile: repo.path + "/a.txt", atomically: true, encoding: .utf8)
        try await GitService.markResolved("a.txt", in: repo.path)
        try await GitService.continueOperation(.merge, in: repo.path)
        #expect(await GitService.conflictState(in: repo.path) == nil)
        let log = await GitService.history(revision: "HEAD", limit: 5, in: repo.path) ?? []
        #expect(log.first?.isMerge == true)
        #expect(read(repo.path, "a.txt") == "ana ve yan\n" && read(repo.path, "b.txt") == "b\n")
    }

    @Test func vazgecinceDepoOncekiHalineDoner() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.path) }
        let before = await subjects(repo.path)
        _ = await GitService.run(["merge", "--no-edit", "yan"], in: repo.path)
        try await GitService.abortOperation(.merge, in: repo.path)
        #expect(await GitService.conflictState(in: repo.path) == nil)
        #expect(await subjects(repo.path) == before)
        #expect(read(repo.path, "a.txt") == "ana\n")
        #expect(await GitService.run(["status", "--porcelain"], in: repo.path).stdout.isEmpty)
    }

    @Test func rebaseCakismasiBuDaldakiHalleCozulurVeSurer() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.path) }
        try await step(repo.path, "checkout", "-q", "yan")
        _ = await GitService.run(["rebase", "main"], in: repo.path)
        #expect(await GitService.conflictState(in: repo.path) == ConflictState(operation: .rebase, files: ["a.txt"]))
        // Rebase'de "ours" üzerine taşınan dalın (main) halidir.
        try await GitService.resolve("a.txt", taking: .theirs, in: repo.path)
        try await GitService.continueOperation(.rebase, in: repo.path)
        #expect(await GitService.conflictState(in: repo.path) == nil)
        #expect(await subjects(repo.path) == ["yan b", "yan a", "ana a", "ilk"])
        #expect(read(repo.path, "a.txt") == "yan\n")
    }

    @Test func revertCakismasiYerindeBirakilirVeVazgecilebilir() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.path) }
        try await commit(repo.path, file: "a.txt", text: "ana\nek\n", message: "ek")
        let log = await GitService.history(revision: "HEAD", limit: 5, in: repo.path) ?? []
        let target = try #require(log.first { $0.subject == "ana a" })
        await #expect(throws: GitFailure.self) { try await GitService.revert(target, keepConflict: true, in: repo.path) }
        #expect(await GitService.conflictState(in: repo.path)?.operation == .revert)
        try await GitService.abortOperation(.revert, in: repo.path)
        #expect(await GitService.conflictState(in: repo.path) == nil)
        #expect(await subjects(repo.path) == log.map(\.subject))
    }

    @Test func birTaraftaSilinenDosyaOTarafAlininceSilinir() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.path) }
        try await step(repo.path, "rm", "-q", "a.txt"); try await step(repo.path, "commit", "-q", "-m", "a'yi sil")
        _ = await GitService.run(["merge", "--no-edit", "yan"], in: repo.path)
        #expect(await GitService.conflictState(in: repo.path)?.files == ["a.txt"])
        try await GitService.resolve("a.txt", taking: .ours, in: repo.path)
        #expect(await GitService.conflictState(in: repo.path)?.files == [])
        #expect(read(repo.path, "a.txt") == nil)
    }

    @Test func claudeIstemiDosyalariVeKarariKullanicidaBirakmayiIcerir() {
        let prompt = GitService.conflictPrompt(ConflictState(operation: .rebase, files: ["a.txt", "Kaynak/b.swift"]), directory: "/tmp/depo")
        #expect(prompt.contains("- a.txt") && prompt.contains("- Kaynak/b.swift") && prompt.contains("/tmp/depo"))
        #expect(prompt.contains("rebase") && prompt.contains("kararını bana bırak"))
    }
}

@Suite("Birleştirme editörü")
struct ConflictDocumentTests {
    private let sample = "bas\n<<<<<<< HEAD\nana 1\nana 2\n=======\nyan 1\n>>>>>>> ozellik\norta\n<<<<<<< HEAD\n=======\neklenen\n>>>>>>> ozellik\nson\n"

    @Test func bloklarVeEtiketlerAyristirilir() throws {
        let document = try #require(ConflictDocument.parse(sample))
        #expect(document.hunks.count == 2)
        #expect(document.hunks[0] == .init(ours: ["ana 1", "ana 2"], theirs: ["yan 1"], oursLabel: "HEAD", theirsLabel: "ozellik"))
        #expect(document.hunks[1].ours.isEmpty && document.hunks[1].theirs == ["eklenen"])
        #expect(document.segments.first == .text(["bas"]))
    }

    @Test func seciliSatirlarSirasiylaKalir() throws {
        let document = try #require(ConflictDocument.parse(sample))
        // İlk blokta bu taraftan 2. satır ve gelen satır; ikinci blokta hiçbiri.
        let text = document.resolved([.init(ours: [1], theirs: [0], decided: true), .init(decided: true)])
        #expect(text == "bas\nana 2\nyan 1\norta\nson\n")
        let both = document.resolved([.init(ours: [0, 1], theirs: [0], decided: true), .init(theirs: [0], decided: true)])
        #expect(both == "bas\nana 1\nana 2\nyan 1\norta\neklenen\nson\n")
    }

    @Test func kararVerilmemisBlokVarsaSonucUretilmez() throws {
        let document = try #require(ConflictDocument.parse(sample))
        #expect(document.resolved([.init(ours: [0], decided: true), .init()]) == nil)
        #expect(document.resolved([.init(decided: true)]) == nil)
    }

    @Test func ortakAtaBolumuAtlanirVeSatirSonlariKorunur() throws {
        let diff3 = "<<<<<<< HEAD\r\nana\r\n||||||| abc123\r\nilk\r\n=======\r\nyan\r\n>>>>>>> yan\r\nson"
        let document = try #require(ConflictDocument.parse(diff3))
        #expect(document.hunks[0].ours == ["ana\r"] && document.hunks[0].theirs == ["yan\r"])
        #expect(document.resolved([.init(theirs: [0], decided: true)]) == "yan\r\nson")
    }

    @Test func duzenlenenSatirYeniMetniyleYazilir() throws {
        let document = try #require(ConflictDocument.parse(sample))
        var first = ConflictDocument.Choice(ours: [0, 1], theirs: [0], decided: true)
        first.oursEdits[1] = "ana 2 (duzenlendi)"
        first.theirsEdits[0] = "yan bir"
        #expect(document.resolved([first, .init(decided: true)]) == "bas\nana 1\nana 2 (duzenlendi)\nyan bir\norta\nson\n")
        // Seçili olmayan satırın düzenlemesi sonuca girmez.
        first.ours = [0]
        #expect(document.resolved([first, .init(decided: true)]) == "bas\nana 1\nyan bir\norta\nson\n")
    }

    @Test func serbestYazilanSonucSecimlerinYerineGecer() throws {
        let document = try #require(ConflictDocument.parse(sample))
        var first = ConflictDocument.Choice(ours: [0], decided: true)
        first.custom = "harman 1\nharman 2"
        #expect(document.resolved([first, .init(decided: true)]) == "bas\nharman 1\nharman 2\norta\nson\n")
        first.custom = ""
        #expect(document.resolved([first, .init(decided: true)]) == "bas\norta\nson\n")
    }

    @Test func duzenlemeSatirSonunuKorur() throws {
        let document = try #require(ConflictDocument.parse("<<<<<<< HEAD\r\nana\r\n=======\r\nyan\r\n>>>>>>> yan\r\nson\r\n"))
        #expect(document.hunks[0].usesCRLF && ConflictDocument.Hunk.bare("ana\r") == "ana")
        var choice = ConflictDocument.Choice(ours: [0], decided: true)
        choice.oursEdits[0] = "ana yeni"
        #expect(document.resolved([choice]) == "ana yeni\r\nson\r\n")
        choice.custom = "bir\niki"
        #expect(document.resolved([choice]) == "bir\r\niki\r\nson\r\n")
    }

    @Test func cakismasizVeBozukMetinReddedilir() {
        #expect(ConflictDocument.parse("duz\nmetin\n") == nil)
        #expect(ConflictDocument.parse("<<<<<<< HEAD\nana\n=======\nyan\n") == nil)
        #expect(ConflictDocument.parse("<<<<<<< HEAD\nana\n") == nil)
    }

    @Test @MainActor func gercekCakismaEditorSonucuylaCozulur() async throws {
        let path = FileManager.default.temporaryDirectory.appending(path: "kokpit-editor-\(UUID().uuidString)").path(percentEncoded: false)
        defer { try? FileManager.default.removeItem(atPath: path) }
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        func step(_ arguments: String...) async throws { try #require(await GitService.run(arguments, in: path).ok) }
        func commit(_ text: String, _ message: String) async throws {
            try text.write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
            try await step("add", "-A"); try await step("commit", "-q", "-m", message)
        }
        try await step("init", "-q", "-b", "main")
        for (key, value) in [("user.name", "Deneme"), ("user.email", "deneme@ornek.com"), ("commit.gpgsign", "false")] { try await step("config", key, value) }
        try await commit("bas\nilk\nson\n", "ilk")
        try await step("checkout", "-q", "-b", "yan")
        try await commit("bas\nyan\nson\n", "yan")
        try await step("checkout", "-q", "main")
        try await commit("bas\nana\nson\n", "ana")
        _ = await GitService.run(["merge", "--no-edit", "yan"], in: path)

        let document = try #require(ConflictDocument.parse(try String(contentsOfFile: path + "/a.txt", encoding: .utf8)))
        #expect(document.hunks.count == 1 && document.hunks[0].ours == ["ana"] && document.hunks[0].theirs == ["yan"])
        let text = try #require(document.resolved([.init(ours: [0], theirs: [0], decided: true)]))
        let model = HistoryModel()
        await model.load(directory: path)
        #expect(model.conflict?.files == ["a.txt"])
        await model.saveMerge("a.txt", text: text)
        #expect(model.conflict == ConflictState(operation: .merge, files: []))
        #expect(try String(contentsOfFile: path + "/a.txt", encoding: .utf8) == "bas\nana\nyan\nson\n")
        await model.continueConflict()
        #expect(model.conflict == nil)
    }
}

@Suite("Stash, etiket ve çalışma kopyaları")
struct StashTagWorktreeTests {
    private func step(_ path: String, _ arguments: String...) async throws { try #require(await GitService.run(arguments, in: path).ok) }

    private func commit(_ path: String, file: String, text: String, message: String) async throws {
        try text.write(toFile: path + "/" + file, atomically: true, encoding: .utf8)
        try await step(path, "add", "-A"); try await step(path, "commit", "-q", "-m", message)
    }

    private func read(_ path: String, _ file: String) -> String? { try? String(contentsOfFile: path + "/" + file, encoding: .utf8) }

    /// `<kök>/depo` altında main: ilk → iki; ayrıca `yan` dalı.
    private func makeRepository() async throws -> (root: String, path: String) {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-stw-\(UUID().uuidString)").path(percentEncoded: false)
        let path = root + "/depo"
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try await step(path, "init", "-q", "-b", "main")
        for (key, value) in [("user.name", "Deneme"), ("user.email", "deneme@ornek.com"), ("commit.gpgsign", "false")] { try await step(path, "config", key, value) }
        try await commit(path, file: "a.txt", text: "ilk\n", message: "ilk")
        try await step(path, "branch", "yan")
        try await commit(path, file: "a.txt", text: "iki\n", message: "iki")
        return (root, path)
    }

    // MARK: Stash

    @Test func stashKaydedilirUygulanirVeListedenKalkar() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        await #expect(throws: GitFailure.self) { try await GitService.stashSave(message: "", includeUntracked: false, in: repo.path) }
        try "degisti\n".write(toFile: repo.path + "/a.txt", atomically: true, encoding: .utf8)
        try "yeni\n".write(toFile: repo.path + "/yeni.txt", atomically: true, encoding: .utf8)
        // İzlenmeyen dosya ilk seçenekle alınmaz.
        try await GitService.stashSave(message: "yarim is", includeUntracked: false, in: repo.path)
        #expect(read(repo.path, "a.txt") == "iki\n" && read(repo.path, "yeni.txt") == "yeni\n")
        let stashes = await GitService.stashes(in: repo.path)
        #expect(stashes.count == 1 && stashes[0].index == 0 && stashes[0].title == "yarim is" && stashes[0].message == "On main: yarim is")
        #expect(try await GitService.stashApply(stashes[0], pop: true, in: repo.path) == false)
        #expect(read(repo.path, "a.txt") == "degisti\n")
        #expect(await GitService.stashes(in: repo.path).isEmpty)
    }

    @Test func izlenmeyenDosyalarIstenirseStasheGirerVeApplyListedeBirakir() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        try "yeni\n".write(toFile: repo.path + "/yeni.txt", atomically: true, encoding: .utf8)
        try await GitService.stashSave(message: "", includeUntracked: true, in: repo.path)
        #expect(read(repo.path, "yeni.txt") == nil)
        let stash = try #require(await GitService.stashes(in: repo.path).first)
        #expect(stash.title.hasPrefix("WIP on main"))
        #expect(try await GitService.stashApply(stash, pop: false, in: repo.path) == false)
        #expect(read(repo.path, "yeni.txt") == "yeni\n")
        #expect(await GitService.stashes(in: repo.path).count == 1)
    }

    @Test func cakisanStashListedeKalirCozulurYaDaVazgecilir() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        try "stash\n".write(toFile: repo.path + "/a.txt", atomically: true, encoding: .utf8)
        try await GitService.stashSave(message: "cakisacak", includeUntracked: false, in: repo.path)
        try await commit(repo.path, file: "a.txt", text: "uc\n", message: "uc")
        let stash = try #require(await GitService.stashes(in: repo.path).first)
        #expect(try await GitService.stashApply(stash, pop: true, in: repo.path) == true)
        #expect(await GitService.conflictState(in: repo.path) == ConflictState(operation: .stash, files: ["a.txt"]))
        #expect(await GitService.stashes(in: repo.path).count == 1)
        // Yarım iş varken ikinci kez uygulanmaz.
        await #expect(throws: GitFailure.self) { _ = try await GitService.stashApply(stash, pop: true, in: repo.path) }
        try await GitService.abortOperation(.stash, in: repo.path)
        #expect(await GitService.conflictState(in: repo.path) == nil)
        #expect(read(repo.path, "a.txt") == "uc\n")
        #expect(await GitService.run(["status", "--porcelain"], in: repo.path).stdout.isEmpty)
        // Yeniden uygula ve gelen hali al.
        #expect(try await GitService.stashApply(stash, pop: false, in: repo.path) == true)
        try await GitService.resolve("a.txt", taking: .theirs, in: repo.path)
        #expect(await GitService.conflictState(in: repo.path) == nil)
        #expect(read(repo.path, "a.txt") == "stash\n")
    }

    @Test func stashSilinirVeSirasiKaymisStasheDokunulmaz() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        try "bir\n".write(toFile: repo.path + "/a.txt", atomically: true, encoding: .utf8)
        try await GitService.stashSave(message: "bir", includeUntracked: false, in: repo.path)
        let old = try #require(await GitService.stashes(in: repo.path).first)
        try "iki2\n".write(toFile: repo.path + "/a.txt", atomically: true, encoding: .utf8)
        try await GitService.stashSave(message: "iki", includeUntracked: false, in: repo.path)
        // `old` artık stash@{1}; eski sıra numarasıyla silinmez.
        await #expect(throws: GitFailure.self) { try await GitService.stashDrop(old, in: repo.path) }
        let fresh = await GitService.stashes(in: repo.path)
        #expect(fresh.map(\.title) == ["iki", "bir"])
        let dropped = try await GitService.stashDrop(fresh[1], in: repo.path)
        #expect(dropped == old.id)
        #expect(await GitService.stashes(in: repo.path).map(\.title) == ["iki"])
    }

    // MARK: Etiket

    @Test func etiketOlusturulurVeSilinir() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        let log = await GitService.history(revision: "HEAD", limit: 5, in: repo.path) ?? []
        try await GitService.createTag("v1.0", in: repo.path)
        try await GitService.createTag("v0.9", at: log[1].id, message: "ilk surum", in: repo.path)
        #expect(await GitService.run(["rev-parse", "v1.0^{commit}"], in: repo.path).stdout.trimmingCharacters(in: .whitespacesAndNewlines) == log[0].id)
        #expect(await GitService.run(["rev-parse", "v0.9^{commit}"], in: repo.path).stdout.trimmingCharacters(in: .whitespacesAndNewlines) == log[1].id)
        // İletili etiket açıklamalıdır.
        #expect(await GitService.run(["cat-file", "-t", "v0.9"], in: repo.path).stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "tag")
        #expect(await GitService.run(["cat-file", "-t", "v1.0"], in: repo.path).stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "commit")
        let tags = await GitService.refs(in: repo.path).filter { $0.kind == .tag }
        #expect(Set(tags.map(\.name)) == ["v0.9", "v1.0"])
        try await GitService.deleteTag(try #require(tags.first { $0.name == "v1.0" }), in: repo.path)
        #expect(await GitService.refs(in: repo.path).filter { $0.kind == .tag }.map(\.name) == ["v0.9"])
    }

    @Test func gecersizVeVarOlanEtiketAdiReddedilir() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        try await GitService.createTag("v1", in: repo.path)
        for name in ["", "  ", "a b", "-x", "a..b", "v1"] {
            await #expect(throws: GitFailure.self) { try await GitService.createTag(name, in: repo.path) }
        }
        let branch = GitRef(full: "refs/heads/main", name: "main", kind: .local)
        await #expect(throws: GitFailure.self) { try await GitService.deleteTag(branch, in: repo.path) }
        await #expect(throws: GitFailure.self) { try await GitService.pushTag(branch, in: repo.path) }
    }

    @Test func etiketUzakDepoyaGonderilir() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        try await GitService.createTag("v2", in: repo.path)
        let tag = try #require(await GitService.refs(in: repo.path).first { $0.kind == .tag })
        // Uzak depo yokken gönderilemez.
        await #expect(throws: GitFailure.self) { try await GitService.pushTag(tag, in: repo.path) }
        let origin = repo.root + "/origin.git"
        try await step(repo.root, "init", "-q", "--bare", origin)
        try await step(repo.path, "remote", "add", "origin", origin)
        #expect(try await GitService.pushTag(tag, in: repo.path) == "origin")
        #expect(await GitService.run(["tag", "--list"], in: origin).stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "v2")
        // Dallar gönderilmedi.
        #expect(await GitService.run(["for-each-ref", "refs/heads"], in: origin).stdout.isEmpty)
    }

    // MARK: Çalışma kopyaları

    @Test func calismaKopyalariAnaKlasorVeBuradaOlanlaListelenir() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        let only = await GitService.worktrees(in: repo.path)
        #expect(only.count == 1 && only[0].isMain && only[0].isCurrent && only[0].branch == "main")
        let yan = try #require(await GitService.refs(in: repo.path).first { $0.name == "yan" })
        let added = try await GitService.addWorktree(for: yan, existing: await GitService.refs(in: repo.path), in: repo.path)
        #expect(added.branch == "yan" && added.path.hasSuffix("/depo-worktrees/yan"))
        #expect(read(added.path, "a.txt") == "ilk\n")

        let fromMain = await GitService.worktrees(in: repo.path)
        #expect(fromMain.map(\.branch) == ["main", "yan"])
        #expect(fromMain.map(\.isMain) == [true, false] && fromMain.map(\.isCurrent) == [true, false])
        // Aynı liste öbür kopyadan bakınca "burada" işareti yer değiştirir.
        let fromLinked = await GitService.worktrees(in: added.path)
        #expect(fromLinked.map(\.isMain) == [true, false] && fromLinked.map(\.isCurrent) == [false, true])
        #expect(fromLinked[1].name == "yan")

        // Aynı dal ikinci kez açılmaz.
        await #expect(throws: GitFailure.self) { _ = try await GitService.addWorktree(for: yan, existing: [], in: repo.path) }
        try await GitService.removeWorktree(at: added.path, repository: repo.path)
        #expect(await GitService.worktrees(in: repo.path).count == 1)
        #expect(await GitService.refs(in: repo.path).contains { $0.name == "yan" })
    }

    @Test @MainActor func baskaKopyadaAcikDalaGecilmezVeModelBunuSoyler() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        let model = HistoryModel()
        await model.load(directory: repo.path)
        let yan = try #require(model.refs.first { $0.name == "yan" })
        let added = try #require(await model.addWorktree(for: yan))
        #expect(model.worktrees.count == 2 && model.currentWorktree?.isMain == true)
        #expect(model.otherWorktree(holding: "yan")?.path.hasSuffix("/depo-worktrees/yan") == true)
        #expect(model.otherWorktree(holding: "main") == nil)
        await model.switchBranch(to: yan)
        #expect(model.center.toasts.last?.report.message.contains("worktree'sinde açık") == true)
        #expect(model.center.toasts.last?.report.action(.openWorktree) != nil)
        #expect(model.refs.first { $0.isHead }?.name == "main")
        // İçinde olunan ve ana kopya kaldırılmaz.
        await model.removeWorktree(try #require(model.currentWorktree))
        #expect(model.worktrees.count == 2)
        await model.removeWorktree(try #require(model.worktrees.first { $0.path == added.path }))
        #expect(model.worktrees.count == 1)
    }

    @Test func uzakDalIcinIzleyenYerelDallaKopyaAcilir() async throws {
        let repo = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: repo.root) }
        let origin = repo.root + "/origin.git"
        try await step(repo.root, "clone", "-q", "--bare", repo.path, origin)
        let clone = repo.root + "/kopya"
        try await step(repo.root, "clone", "-q", origin, clone)
        let refs = await GitService.refs(in: clone)
        let remote = try #require(refs.first { $0.name == "origin/yan" })
        let added = try await GitService.addWorktree(for: remote, existing: refs, in: clone)
        #expect(added.branch == "yan")
        #expect(await GitService.run(["rev-parse", "--abbrev-ref", "yan@{upstream}"], in: clone).stdout.trimmingCharacters(in: .whitespacesAndNewlines) == "origin/yan")
        let tag = GitRef(full: "refs/tags/v1", name: "v1", kind: .tag)
        await #expect(throws: GitFailure.self) { _ = try await GitService.addWorktree(for: tag, existing: refs, in: clone) }
    }

    @Test func ciktilarAyristirilir() {
        let trees = GitService.parseWorktrees("worktree /a/depo\nHEAD 111\nbranch refs/heads/main\n\nworktree /a/depo-worktrees/x\nHEAD 222\ndetached\nlocked neden\n\nworktree /a/yok\nHEAD 333\nbranch refs/heads/feature/y\nprunable gitdir file points to non-existent location\n", current: "/a/depo-worktrees/x")
        #expect(trees.map(\.name) == ["depo", "x", "yok"])
        #expect(trees.map(\.branch) == ["main", nil, "feature/y"])
        #expect(trees[1].isCurrent && trees[1].isLocked && !trees[1].isMain && trees[2].isPrunable && trees[0].isMain)
        let stashes = GitService.parseStashes("stash@{0}\u{1F}abc\u{1F}1700000000\u{1F}On main: deneme: iki nokta\nstash@{1}\u{1F}def\u{1F}1690000000\u{1F}WIP on yan: 123 ileti\nbozuk\n")
        #expect(stashes.map(\.index) == [0, 1] && stashes.map(\.id) == ["abc", "def"])
        #expect(stashes[0].title == "deneme: iki nokta" && stashes[1].title == "WIP on yan: 123 ileti" && stashes[1].reference == "stash@{1}")
    }
}

@Suite("Merge ve rebase")
struct MergeRebaseTests {
    private func step(_ path: String, _ arguments: String...) async throws { try #require(await GitService.run(arguments, in: path).ok) }

    private func commit(_ path: String, file: String, text: String, message: String) async throws {
        try text.write(toFile: path + "/" + file, atomically: true, encoding: .utf8)
        try await step(path, "add", "-A"); try await step(path, "commit", "-q", "-m", message)
    }

    private func log(_ path: String) async -> [GitCommit] { await GitService.history(revision: "HEAD", limit: 30, in: path) ?? [] }
    private func head(_ path: String) async -> String { await GitService.run(["rev-parse", "HEAD"], in: path).stdout.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func ref(_ name: String, _ path: String) async throws -> GitRef { try #require(await GitService.refs(in: path).first { $0.name == name }) }
    private func read(_ path: String, _ file: String) -> String? { try? String(contentsOfFile: path + "/" + file, encoding: .utf8) }

    /// main: ilk; yan: ilk → "yan b" (b.txt). main üzerinde döner.
    private func makeRepository() async throws -> String {
        let path = FileManager.default.temporaryDirectory.appending(path: "kokpit-mr-\(UUID().uuidString)").path(percentEncoded: false)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try await step(path, "init", "-q", "-b", "main")
        for (key, value) in [("user.name", "Deneme"), ("user.email", "deneme@ornek.com"), ("commit.gpgsign", "false")] { try await step(path, "config", key, value) }
        try await commit(path, file: "a.txt", text: "ilk\n", message: "ilk")
        try await step(path, "checkout", "-q", "-b", "yan")
        try await commit(path, file: "b.txt", text: "b\n", message: "yan b")
        try await step(path, "checkout", "-q", "main")
        return path
    }

    @Test func geridekiDalIleriSarilirVeGeriAlinabilir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        let before = await head(path)
        #expect(try await GitService.merge(try await ref("yan", path), in: path) == .fastForward(before: before))
        #expect(await log(path).map(\.subject) == ["yan b", "ilk"])
        #expect(try await GitService.merge(try await ref("yan", path), in: path) == .upToDate)
        try await step(path, "reset", "-q", "--hard", before)
        #expect(await log(path).map(\.subject) == ["ilk"])
    }

    @Test func ayrisanDallarBirlestirmeCommitiyleBirlesir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await commit(path, file: "c.txt", text: "c\n", message: "ana c")
        let before = await head(path)
        #expect(try await GitService.merge(try await ref("yan", path), in: path) == .merged(before: before))
        let commits = await log(path)
        #expect(commits[0].isMerge && read(path, "b.txt") == "b\n" && read(path, "c.txt") == "c\n")
    }

    @Test func cakisanMergeYaridaKalirCozulurVeTamamlanir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await commit(path, file: "b.txt", text: "ana\n", message: "ana b")
        let yan = try await ref("yan", path)
        do {
            _ = try await GitService.merge(yan, in: path)
            Issue.record("Çakışma çıkmadı")
        } catch {
            #expect(error.message == GitService.conflictKept)
        }
        #expect(await GitService.conflictState(in: path) == ConflictState(operation: .merge, files: ["b.txt"]))
        // Yarım iş varken ikinci birleştirme ve rebase başlamaz.
        await #expect(throws: GitFailure.self) { _ = try await GitService.merge(try await ref("yan", path), in: path) }
        #expect(await GitService.rebaseBlocker(onto: try await ref("yan", path), in: path)?.contains("yarım kalan") == true)
        try await GitService.resolve("b.txt", taking: .ours, in: path)
        try await GitService.continueOperation(.merge, in: path)
        #expect(await GitService.conflictState(in: path) == nil)
        #expect(await log(path).first?.isMerge == true && read(path, "b.txt") == "ana\n")
    }

    @Test func kirliDosyaylaCakisanMergeYarimBirakilmaz() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try "kaydedilmemis\n".write(toFile: path + "/b.txt", atomically: true, encoding: .utf8)
        try await step(path, "add", "b.txt")
        await #expect(throws: GitFailure.self) { _ = try await GitService.merge(try await ref("yan", path), in: path) }
        #expect(await GitService.conflictState(in: path) == nil)
        #expect(read(path, "b.txt") == "kaydedilmemis\n")
        #expect(await log(path).map(\.subject) == ["ilk"])
    }

    @Test func rebaseCommitleriDaliUcunaTasirVeGeriAlinabilir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await commit(path, file: "c.txt", text: "c\n", message: "ana c")
        try await step(path, "checkout", "-q", "yan")
        let before = await head(path)
        let main = try await ref("main", path)
        #expect(await GitService.rebaseBlocker(onto: main, in: path) == nil)
        #expect(try await GitService.rebase(onto: main, in: path) == .rebased(before: before))
        let commits = await log(path)
        #expect(commits.map(\.subject) == ["yan b", "ana c", "ilk"] && !commits.contains { $0.isMerge })
        #expect(try await GitService.rebase(onto: main, in: path) == .upToDate)
        try await step(path, "reset", "-q", "--hard", before)
        #expect(await log(path).map(\.subject) == ["yan b", "ilk"])
    }

    @Test func cakisanRebaseYaridaKalirVeVazgecilebilir() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await commit(path, file: "b.txt", text: "ana\n", message: "ana b")
        try await step(path, "checkout", "-q", "yan")
        let before = await head(path)
        let main = try await ref("main", path)
        do {
            _ = try await GitService.rebase(onto: main, in: path)
            Issue.record("Çakışma çıkmadı")
        } catch {
            #expect(error.message == GitService.conflictKept)
        }
        #expect(await GitService.conflictState(in: path) == ConflictState(operation: .rebase, files: ["b.txt"]))
        try await GitService.abortOperation(.rebase, in: path)
        #expect(await head(path) == before && read(path, "b.txt") == "b\n")
    }

    @Test func rebaseEngelleri() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await commit(path, file: "c.txt", text: "c\n", message: "ana c")
        try await step(path, "checkout", "-q", "yan")
        let main = try await ref("main", path)

        // Kaydedilmemiş değişiklik.
        try "kirli\n".write(toFile: path + "/b.txt", atomically: true, encoding: .utf8)
        #expect(await GitService.rebaseBlocker(onto: main, in: path)?.contains("Commit edilmemiş") == true)
        await #expect(throws: GitFailure.self) { _ = try await GitService.rebase(onto: main, in: path) }
        try await step(path, "checkout", "-q", "--", "b.txt")

        // Gönderilmiş commit.
        let origin = path + "-origin.git"
        defer { try? FileManager.default.removeItem(atPath: origin) }
        try await step(path, "init", "-q", "--bare", origin)
        try await step(path, "remote", "add", "origin", origin)
        try await step(path, "push", "-q", "-u", "origin", "yan")
        let before = await head(path)
        #expect(await GitService.rebaseBlocker(onto: main, in: path)?.contains("remote'a push edilmiş") == true)
        await #expect(throws: GitFailure.self) { _ = try await GitService.rebase(onto: main, in: path) }
        #expect(await head(path) == before)
        // Gönderilmemiş yeni commit tek başına engel değildir ama gönderilmişle birlikte taşınamaz.
        try await commit(path, file: "d.txt", text: "d\n", message: "yan d")
        #expect(await GitService.rebaseBlocker(onto: main, in: path)?.contains("2 commit'in 1 tanesi") == true)

        // Detached HEAD.
        try await step(path, "checkout", "-q", "--detach")
        #expect(await GitService.rebaseBlocker(onto: main, in: path)?.contains("detached") == true)
    }

    @Test @MainActor func modelSonucuVeGeriAlmaKomutunuYazar() async throws {
        let path = try await makeRepository()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await commit(path, file: "c.txt", text: "c\n", message: "ana c")
        let before = await head(path)
        let model = HistoryModel()
        await model.load(directory: path)
        await model.merge(try #require(model.refs.first { $0.name == "yan" }))
        #expect(model.center.toasts.last?.report.title == "yan, main branch'ine merge edildi")
        #expect(model.center.toasts.last?.report.message.contains("git reset --keep \(before.prefix(8))") == true)
        #expect(model.commits.first?.isMerge == true)
        await model.merge(try #require(model.refs.first { $0.name == "yan" }))
        #expect(model.center.toasts.last?.report.title == "Merge edilecek bir şey yok")
    }
}

@Suite("Tasarım paneli")
struct DesignLibraryTests {
    private func makeProject(_ files: [String: String]) throws -> String {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-tasarim-\(UUID().uuidString)").path(percentEncoded: false)
        for (path, text) in files {
            let full = root + "/" + path
            try FileManager.default.createDirectory(atPath: (full as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
            try text.write(toFile: full, atomically: true, encoding: .utf8)
        }
        return root
    }

    private func board(_ title: String) -> String { "<!doctype html><html><head><title>\(title)</title></head><body><x-dc><div>x</div></x-dc></body></html>" }

    @Test func klasorBilinenAdlardaVeAltKlasorlerdeBulunur() throws {
        let known = try makeProject(["design/A.dc.html": board("A"), "node_modules/paket/B.dc.html": board("B")])
        defer { try? FileManager.default.removeItem(atPath: known) }
        #expect(DesignLibrary.find(in: known) == known + "/design")

        let nested = try makeProject(["uygulama/cizimler/A.dc.html": board("A"), ".gizli/B.dc.html": board("B")])
        defer { try? FileManager.default.removeItem(atPath: nested) }
        #expect(DesignLibrary.find(in: nested) == nested + "/uygulama/cizimler")

        let none = try makeProject(["src/index.html": "<html></html>", "node_modules/x/B.dc.html": board("B")])
        defer { try? FileManager.default.removeItem(atPath: none) }
        #expect(DesignLibrary.find(in: none) == nil)
    }

    @Test func canvasDosyasiBasligiSirayiVeBoyutlariVerir() throws {
        let canvas = #"{"title":"Deneme tasarımı","boards":{"B.dc.html":{"w":390,"h":844,"title":"Telefon"}},"order":["B.dc.html","Yok.dc.html","A.dc.html"]}"#
        let root = try makeProject(["design/A.dc.html": board("Ana &amp; pencere"), "design/B.dc.html": board("b"), "design/C.dc.html": "<html></html>", "design/canvas.json": canvas])
        defer { try? FileManager.default.removeItem(atPath: root) }
        let project = try #require(DesignLibrary.load(folder: root + "/design"))
        #expect(project.title == "Deneme tasarımı")
        // Sıra canvas.json'dan; orada olmayan dosyalar sona eklenir, dosyası olmayan kayıt atlanır.
        #expect(project.boards.map(\.file) == ["B.dc.html", "A.dc.html", "C.dc.html"])
        #expect(project.boards.map(\.title) == ["Telefon", "Ana & pencere", "C"])
        #expect(project.boards[0].width == 390 && project.boards[0].height == 844 && project.boards[1].width == 1440)
        #expect(DesignLibrary.load(folder: root) == nil)
    }

    @Test func canvasDosyasiYokkenDosyalarAdaGoreSiralanir() throws {
        let root = try makeProject(["B.dc.html": board("İkinci"), "A.dc.html": board("Birinci")])
        defer { try? FileManager.default.removeItem(atPath: root) }
        let project = try #require(DesignLibrary.load(folder: root))
        #expect(project.boards.map(\.title) == ["Birinci", "İkinci"])
    }

    @Test func metinDogruOgedeDegisir() {
        let html = "<div><button>Kaydet</button><span>Kaydet</span><p>A &amp; B</p></div>"
        #expect(DesignLibrary.replaceText(in: html, .init(text: "Kaydet", index: 1, count: 2), with: "Sakla <şimdi>")
            == "<div><button>Kaydet</button><span>Sakla &lt;şimdi&gt;</span><p>A &amp; B</p></div>")
        #expect(DesignLibrary.replaceText(in: html, .init(text: "A & B", index: 0, count: 1), with: "C")?.contains("<p>C</p>") == true)
    }

    @Test func sayilarTutmazsaMetinDegistirilmez() {
        let html = "<div><button>Kaydet</button><span>Kaydet</span></div>"
        // Sayfada bir tane görünüyor ama dosyada iki tane var: hangisi olduğu kesin değil.
        #expect(DesignLibrary.replaceText(in: html, .init(text: "Kaydet", index: 0, count: 1), with: "x") == nil)
        #expect(DesignLibrary.replaceText(in: html, .init(text: "Yok", index: 0, count: 1), with: "x") == nil)
        #expect(DesignLibrary.replaceText(in: html, .init(text: "Kaydet", index: 5, count: 2), with: "x") == nil)
        #expect(DesignLibrary.replaceText(in: html, .init(text: "Kaydet", index: 0, count: 0), with: "x") == nil)
    }

    @Test func istemDosyayiCerceveyiVeSeciliOgeyiIcerir() {
        let board = DesignBoard(file: "Main.dc.html", path: "/p/design/Main.dc.html", title: "Ana pencere", width: 1440, height: 900, modified: .distantPast)
        let whole = DesignLibrary.prompt(board: board, selection: nil, request: "  kenar çubuğunu daralt ")
        #expect(whole.contains("/p/design/Main.dc.html") && whole.contains("\"Ana pencere\"") && whole.contains(": kenar çubuğunu daralt\n"))
        #expect(!whole.contains("şu öğeyle ilgili"))
        let picked = DesignLibrary.prompt(board: board, selection: .init(tag: "button", text: "İzin ver", html: "<button style=\"x\">İzin ver</button>"), request: "yeşil yap")
        #expect(picked.contains("<button>, metni: \"İzin ver\"") && picked.contains("<button style=\"x\">İzin ver</button>"))
    }

    @Test func altiCerceveliTasarimKlasoruOkunur() throws {
        // Yerel design/ taslakları yayımlanmaz. Aynı tuval yapısını geçici dosyalarda kur.
        let names = ["Main", "Browser", "Overview", "Accounts", "Changes", "Palette"]
        let order = names.map { $0 + ".dc.html" }
        var files = Dictionary(uniqueKeysWithValues: order.map { ("design/" + $0, board($0)) })
        let boards = Dictionary(uniqueKeysWithValues: order.map { file in
            (file, ["w": 1440, "h": 900, "title": file == "Main.dc.html" ? "Ana pencere" : file] as [String: Any])
        })
        let canvas = try JSONSerialization.data(withJSONObject: ["v": 3, "boards": boards, "order": order])
        files["design/canvas.json"] = String(decoding: canvas, as: UTF8.self)
        let root = try makeProject(files)
        defer { try? FileManager.default.removeItem(atPath: root) }
        let project = try #require(DesignLibrary.load(folder: root + "/design"))
        #expect(project.boards.map(\.file) == order)
        #expect(project.boards.count == 6 && project.boards.first?.title == "Ana pencere")
        #expect(project.boards.allSatisfy { $0.width == 1440 && $0.height == 900 })
    }
}

@Suite("Araç çubuğundaki dal göstergesi")
struct BranchIndicatorTests {
    private func git(_ arguments: [String], in directory: String) async throws {
        let output = await GitService.run(["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false"] + arguments, in: directory)
        try #require(output.ok, "git \(arguments.joined(separator: " ")): \(output.stderr)")
    }

    private func makeFolder() throws -> String {
        let path = FileManager.default.temporaryDirectory.appending(path: "kokpit-dal-\(UUID().uuidString)").path(percentEncoded: false)
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        return path
    }

    @Test func dalAdiOkunur() async throws {
        let path = try makeFolder()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await git(["init", "-b", "main"], in: path)
        // Henüz commit yokken de dal adı bilinir.
        #expect(await GitService.headLabel(in: path) == HeadLabel(name: "main", isDetached: false))
        try "a".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try await git(["add", "."], in: path)
        try await git(["commit", "-m", "ilk"], in: path)
        try await git(["switch", "-c", "fix/bl-531-register-vm-teardown"], in: path)
        #expect(await GitService.headLabel(in: path) == HeadLabel(name: "fix/bl-531-register-vm-teardown", isDetached: false))
    }

    @Test func dalYoksaKisaCommitKimligiGosterilir() async throws {
        let path = try makeFolder()
        defer { try? FileManager.default.removeItem(atPath: path) }
        try await git(["init", "-b", "main"], in: path)
        try "a".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try await git(["add", "."], in: path)
        try await git(["commit", "-m", "ilk"], in: path)
        try await git(["switch", "--detach"], in: path)
        let label = try #require(await GitService.headLabel(in: path))
        let full = await GitService.run(["rev-parse", "HEAD"], in: path).stdout
        #expect(label.isDetached && label.name.count >= 7 && full.hasPrefix(label.name))
    }

    @Test func gitDeposuDegilseGostergeYok() async throws {
        let path = try makeFolder()
        defer { try? FileManager.default.removeItem(atPath: path) }
        #expect(await GitService.headLabel(in: path) == nil)
    }
}

@Suite("Çok depolu proje")
struct MultiRepoTests {
    private func makeRoot() throws -> String {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-cok-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return URL(filePath: root.path(percentEncoded: false)).resolvingSymlinksInPath().path(percentEncoded: false)
    }

    private func step(_ path: String, _ arguments: String...) async throws {
        let output = await GitService.run(arguments, in: path)
        try #require(output.ok, "git \(arguments.joined(separator: " ")): \(output.stderr)")
    }

    /// `main` üzerinde tek commit'li depo; `branches` içindeki dallar da açılır.
    private func makeRepository(_ path: String, branches: [String] = []) async throws {
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        try await step(path, "init", "-q", "-b", "main")
        for (key, value) in [("user.name", "Deneme"), ("user.email", "deneme@ornek.com"), ("commit.gpgsign", "false")] { try await step(path, "config", key, value) }
        try "bir\n".write(toFile: path + "/a.txt", atomically: true, encoding: .utf8)
        try await step(path, "add", "-A"); try await step(path, "commit", "-q", "-m", "ilk")
        for branch in branches { try await step(path, "branch", branch) }
    }

    @Test func altKlasorlerdekiDepolarBulunurCalismaKopyalariVeBagimliliklarAtlanir() throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        let manager = FileManager.default
        for path in ["grup/api/.git", "grup/ios/.git", "tek/.git", "grup/api/ic/.git", "node_modules/paket/.git", ".gizli/depo/.git", "a/b/c/d/.git", "wt/kopya"] {
            try manager.createDirectory(atPath: root + "/" + path, withIntermediateDirectories: true)
        }
        // `git worktree` ile açılan klasörde `.git` bir dosyadır.
        try "gitdir: /baska/yer\n".write(toFile: root + "/wt/kopya/.git", atomically: true, encoding: .utf8)
        let found = RepoFinder.find(under: root)
        #expect(found.map(\.relative) == ["grup/api", "grup/ios", "tek"])
        #expect(found.first?.name == "api")
        #expect(found.first?.path == root + "/grup/api")
        // Kökün kendisi depoysa alt depo aranmaz.
        try manager.createDirectory(atPath: root + "/.git", withIntermediateDirectories: true)
        #expect(RepoFinder.find(under: root).isEmpty)
    }

    @Test func dallarAdlarinaGoreBirlesirVeHangiDepodaOlduguTutulur() {
        let main = GitRef(full: "refs/heads/main", name: "main", kind: .local)
        let test = GitRef(full: "refs/heads/test", name: "test", kind: .local, isHead: true)
        let merged = MultiRepo.mergeRefs([[main, test], [GitRef(full: "refs/heads/main", name: "main", kind: .local, isHead: true)], [main, test]])
        #expect(merged.map(\.name) == ["main", "test"])
        #expect(merged[0].repos == [0, 1, 2])
        #expect(merged[0].heads == [1])
        #expect(merged[1].repos == [0, 2])
        #expect(merged[1].heads == [0, 2])
        let repos = ["api", "ios", "android"].map { GitRepo(path: "/p/\($0)", relative: $0) }
        // Bütün depolarda olan dalın yanına depo adı yazılmaz.
        #expect(MultiRepo.repoLabel(of: merged[0], repos: repos) == "")
        #expect(MultiRepo.repoLabel(of: merged[1], repos: repos) == "api, android")
    }

    @Test func gecmislerTariheGoreBirlesirHerDeponunSirasiKorunur() {
        func commit(_ id: String, _ parent: String?, _ time: Double) -> GitCommit {
            GitCommit(id: id, parents: parent.map { [$0] } ?? [], date: Date(timeIntervalSince1970: time), subject: id)
        }
        // İkinci depoda saat kayması: çocuk (b2) ebeveyninden (b1) eski tarihli. Sıra yine de korunmalı.
        let first = [commit("a3", "a2", 300), commit("a2", "a1", 200), commit("a1", nil, 100)]
        let second = [commit("b2", "b1", 150), commit("b1", nil, 250)]
        let merged = MultiRepo.mergeLogs([first, second])
        #expect(merged.map(\.commit.id) == ["a3", "a2", "b2", "b1", "a1"])
        #expect(merged.map(\.repo) == [0, 0, 1, 1, 0])
        // Aynı hash iki depoda olsa da kimlikler ayrışır ve grafik depo içinde bağlanır.
        let same = MultiRepo.mergeLogs([[commit("x", nil, 10)], [commit("x", nil, 5)]])
        #expect(Set(same.map(\.id)).count == 2)
        let rows = MultiRepo.graph(merged)
        #expect(rows.count == 5)
        #expect(rows[0].column != rows[2].column)
        // Geçmişi sınırda kesilen deponun en eski commit'inden eskiler atılır: o aralıkta liste eksik olurdu.
        let cut = MultiRepo.mergeLogs([first, [commit("b9", nil, 250), commit("b8", nil, 50)]], truncated: [0])
        #expect(cut.map(\.commit.id) == ["a3", "b9", "a2", "a1"])
    }

    @Test func dalaGecisOzetiNeOldugunuDepoDepoSoyler() {
        #expect(MultiRepo.switchSummary(branch: "test", done: ["api", "ios"], already: ["android"], failed: [])
            == "2 repoda test branch'ine geçildi. 1 repo zaten bu branch'teydi.")
        #expect(MultiRepo.switchSummary(branch: "test", done: [], already: [], failed: [("api", "kaydedilmemiş değişiklik")])
            == "1 repoda checkout yapılamadı, hiçbir şey değişmedi: api (kaydedilmemiş değişiklik)")
    }

    @MainActor
    @Test func gercekDepolardaBirlesikGecmisOkunurVeDalaYalnizcaOnuTasiyanDepolardaGecilir() async throws {
        let root = try makeRoot()
        defer { try? FileManager.default.removeItem(atPath: root) }
        try await makeRepository(root + "/grup/api", branches: ["test"])
        try await makeRepository(root + "/grup/ios", branches: ["test"])
        try await makeRepository(root + "/tek")
        // `ios` deposunda kaydedilmemiş değişiklik, `test` dalındaki sürümle çakışacak şekilde.
        try await step(root + "/grup/ios", "checkout", "-q", "test")
        try "test dalı\n".write(toFile: root + "/grup/ios/a.txt", atomically: true, encoding: .utf8)
        try await step(root + "/grup/ios", "commit", "-q", "-am", "test dalında")
        try await step(root + "/grup/ios", "checkout", "-q", "main")
        try "kaydedilmedi\n".write(toFile: root + "/grup/ios/a.txt", atomically: true, encoding: .utf8)

        let repos = RepoFinder.find(under: root)
        #expect(repos.map(\.relative) == ["grup/api", "grup/ios", "tek"])
        let model = MultiRepoModel()
        await model.load(repos: repos)
        #expect(model.commits.count == 3)
        #expect(Set(model.commits.map(\.repo)) == [0, 1, 2])
        let test = try #require(model.refs.first { $0.full == "refs/heads/test" })
        #expect(test.repos == [0, 1])
        #expect(model.refs.first { $0.full == "refs/heads/main" }?.heads == [0, 1, 2])

        // Dal kapsamı: yalnızca o dalı taşıyan depolar listelenir.
        model.scope = .ref("refs/heads/test")
        await model.reload()
        #expect(Set(model.commits.map(\.repo)) == [0, 1])
        #expect(model.commits.count == 3)

        await model.select(model.commits.first { $0.repo == 1 }?.id)
        #expect(model.detail?.files.map(\.path) == ["a.txt"])

        await model.switchEverywhere(to: test)
        // `api` geçti; `ios` kaydedilmemiş değişiklik yüzünden reddedildi ve olduğu gibi kaldı; `tek` depoda dal yok, dokunulmadı.
        #expect(await GitService.headLabel(in: root + "/grup/api")?.name == "test")
        #expect(await GitService.headLabel(in: root + "/grup/ios")?.name == "main")
        #expect(try String(contentsOfFile: root + "/grup/ios/a.txt", encoding: .utf8) == "kaydedilmedi\n")
        #expect(await GitService.headLabel(in: root + "/tek")?.name == "main")
        #expect(model.center.toasts.last?.repositoryName == nil, "sonuç tek bir repoya ait değil")
        let notice = try #require(model.center.toasts.last?.report.message)
        #expect(notice.hasPrefix("1 repoda test branch'ine geçildi. 1 repoda checkout yapılamadı, hiçbir şey değişmedi: ios ("))
        #expect(model.refs.first { $0.full == "refs/heads/test" }?.heads == [0])

        // Kök depo değilken tarama alt depoları verir; depo olan klasörde vermez.
        let scan = RepoScan()
        await scan.scan(root)
        #expect(scan.isRepository == false)
        #expect(scan.repos.count == 3)
        await scan.scan(root + "/tek")
        #expect(scan.isRepository == true)
        #expect(scan.repos.isEmpty)
    }
}

@Suite("Uzaktan erişim")
struct RemoteAccessTests {
    @Test func iletilerVeEslestirmeBaglantisiGidipGelir() throws {
        let session = UUID()
        let messages: [ClientMessage] = [
            .hello(token: "anahtar", device: "iPhone", version: 1), .subscribe(session: session), .input(session: session, data: Data([27, 91, 65])),
            .prompt(session: session, text: "merhaba\ndünya"), .answer(session: session, allow: false), .setModel(session: session, model: "opus"),
            .newSession(project: session, kind: "claude"), .closeSession(session: session), .transcript(session: session),
            .follow(session: session, on: true),
        ]
        for message in messages {
            let data = try #require(RemoteCoding.encode(message))
            #expect(RemoteCoding.decode(ClientMessage.self, from: data) == message)
        }
        var snapshot = RemoteSnapshot(macName: "Mac", models: ["opus"], efforts: ["high"])
        snapshot.accounts = [RemoteAccount(id: UUID(), name: "Örnek", tint: "purple", limits: [RemoteLimit(label: "5 saatlik", percent: 31, resetsAt: Date(timeIntervalSince1970: 1_800_000_000))])]
        snapshot.projects = [RemoteProject(id: UUID(), name: "demo", path: "/p", sessions: [RemoteSession(id: session, kind: "claude", title: "Başlık", status: .waiting, waitingText: "İzin?")])]
        for message in [ServerMessage.snapshot(snapshot), .output(session: session, data: Data("çıktı".utf8), reset: true, cols: 120, rows: 40), .denied(reason: "x"),
                        .transcript(session: session, text: "❯ merhaba", truncated: true), .transcript(session: session, text: nil, truncated: false),
                        .chat(session: session, items: [ChatItem(role: .user, text: "merhaba"), ChatItem(role: .tool, text: "Bash: ls")], reset: true, truncated: false, available: true)] {
            let data = try #require(RemoteCoding.encode(message))
            #expect(RemoteCoding.decode(ServerMessage.self, from: data) == message)
        }
        #expect(snapshot.session(session)?.title == "Başlık")

        let pairing = RemotePairing(host: "100.70.1.2", port: 47615, token: "abcdefghijklmnopqrstuvwxyz-_0123")
        #expect(RemotePairing(link: pairing.link) == pairing)
        #expect(RemotePairing(link: "  \(pairing.link)\n") == pairing)
        #expect(RemotePairing(link: "https://ornek.com/pair?h=a&p=1&t=abcdefghijklmnopqrstuvwxyz") == nil)
        // Kısa anahtar ve eksik alan kabul edilmez.
        #expect(RemotePairing(link: "kokpit://pair?h=100.70.1.2&p=47615&t=kisa") == nil)
        #expect(RemotePairing(link: "kokpit://pair?h=100.70.1.2&t=abcdefghijklmnopqrstuvwxyz") == nil)
    }

    @Test func anahtarRastgeleUretilirDosyadaSaklanirVeTamEslesmeIster() throws {
        let first = RemoteToken.generate(), second = RemoteToken.generate()
        #expect(first != second)
        #expect(first.count >= 40)
        #expect(!first.contains("+") && !first.contains("/") && !first.contains("="))
        #expect(RemoteToken.matches(first, first))
        #expect(!RemoteToken.matches(first, second))
        #expect(!RemoteToken.matches(String(first.dropLast()), first))
        #expect(!RemoteToken.matches("", first))

        let workspace = FileManager.default.temporaryDirectory.appending(path: "kokpit-uzak-\(UUID().uuidString)/workspace.json")
        let url = RemoteToken.fileURL(workspace: workspace)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(RemoteToken.load(from: url) == nil)
        #expect(RemoteToken.save(first, to: url))
        #expect(RemoteToken.load(from: url) == first)
        // Dosyayı yalnızca sahibi okuyabilir.
        let permissions = try #require(try FileManager.default.attributesOfItem(atPath: url.path(percentEncoded: false))[.posixPermissions] as? Int)
        #expect(permissions == 0o600)
    }

    @Test func yalnizcaTailscaleAraligindakiAdresTaninir() {
        #expect(RemoteNetwork.isTailscale("100.96.0.42"))
        #expect(RemoteNetwork.isTailscale("100.64.0.1"))
        #expect(RemoteNetwork.isTailscale("100.127.255.254"))
        #expect(!RemoteNetwork.isTailscale("100.63.0.1"))
        #expect(!RemoteNetwork.isTailscale("100.128.0.1"))
        #expect(!RemoteNetwork.isTailscale("192.168.1.17"))
        #expect(!RemoteNetwork.isTailscale("127.0.0.1"))
        #expect(!RemoteNetwork.isTailscale("fd7a:115c:a1e0::1"))
    }

    @Test func sonCiktiSinirdaTutulurVeSatirBasindanBaslar() {
        var buffer = ReplayBuffer(limit: 20)
        buffer.append(Data("bir\niki\n".utf8))
        #expect(String(decoding: buffer.data, as: UTF8.self) == "bir\niki\n")
        buffer.append(Data("uc\ndort\nbes\nalti\n".utf8))
        // Sınırı aşınca baştan atılır; kalan parça bir satır başından başlar.
        #expect(buffer.data.count <= 20)
        #expect(String(decoding: buffer.data, as: UTF8.self) == "uc\ndort\nbes\nalti\n")
        #expect(RemoteQR.image(for: "kokpit://pair?h=1") != nil)
    }

    @Test func ciktiDosyalariSirasiylaOkunurVeSilinir() async throws {
        let base = FileManager.default.temporaryDirectory.appending(path: "kokpit-tap-\(UUID().uuidString)").path(percentEncoded: false)
        let (stream, continuation) = AsyncStream.makeStream(of: (UUID, Data).self)
        let tap = TerminalTap(base: base) { id, data in continuation.yield((id, data)) }
        defer { tap.stop() }
        let session = UUID()
        tap.attach(session)
        let directory = tap.directory(for: session)
        // Terminal kütüphanesinin yazdığı gibi: her çıktı parçası ayrı dosya.
        for (index, text) in ["mer", "ha", "ba"].enumerated() { try Data(text.utf8).write(to: URL(filePath: directory + "/log-\(index)")) }
        var collected = Data()
        for await (id, data) in stream {
            #expect(id == session)
            collected.append(data)
            if collected.count >= 7 { break }
        }
        #expect(String(decoding: collected, as: UTF8.self) == "merhaba")
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory).isEmpty)
        // Sekme yeniden başlayınca sayaç sıfırlanır.
        tap.attach(session)
        try Data("yeni".utf8).write(to: URL(filePath: directory + "/log-0"))
        for await (_, data) in stream {
            #expect(String(decoding: data, as: UTF8.self) == "yeni")
            break
        }
    }

    @MainActor
    private final class Inbox {
        var messages: [ServerMessage] = []
        var isClosed = false

        func wait(_ seconds: Double = 4, for match: (ServerMessage) -> Bool) async -> ServerMessage? {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if let index = messages.firstIndex(where: match) { return messages.remove(at: index) }
                try? await Task.sleep(for: .milliseconds(25))
            }
            return nil
        }
    }

    @MainActor
    private func connect(port: UInt16, token: String) -> (RemoteSocket, Inbox) {
        let socket = RemoteSocket(host: "127.0.0.1", port: port, token: token)
        let inbox = Inbox()
        socket.onMessage = { data in
            if let message = RemoteCoding.decode(ServerMessage.self, from: data) { inbox.messages.append(message) }
        }
        socket.onClose = { _ in inbox.isClosed = true }
        socket.start()
        return (socket, inbox)
    }

    @MainActor
    @Test func sunucuAnahtarsiziReddederEslesenTelefonaDurumuVeCiktiyiGonderir() async throws {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-test-\(UUID().uuidString)/workspace.json"))
        let projectID = store.addProject(at: URL(filePath: "/tmp/ornek"))
        let sessionID = try #require(store.addSession(.shell))
        let token = RemoteToken.generate()
        let server = RemoteServer(store: store, usage: UsageMonitor(), token: token)
        let port = try freeLoopbackPort()
        try server.listen(host: "127.0.0.1", port: port)
        server.observe()
        defer { server.stop() }
        try await Task.sleep(for: .milliseconds(300))

        // Yanlış TLS anahtarıyla uygulama protokolüne bile ulaşılamaz.
        let (wrong, blocked) = connect(port: port, token: RemoteToken.generate())
        defer { wrong.close() }
        for _ in 0..<60 where !blocked.isClosed { try await Task.sleep(for: .milliseconds(50)) }
        #expect(blocked.isClosed && blocked.messages.isEmpty)
        #expect(server.clientCount == 0)

        // Doğru TLS anahtarıyla dahi karşılama öncesinde komut gönderilemez.
        let (intruder, intruderInbox) = connect(port: port, token: token)
        try await Task.sleep(for: .milliseconds(300))
        intruder.send(try #require(RemoteCoding.encode(ClientMessage.newSession(project: projectID, kind: "shell"))))
        intruder.send(try #require(RemoteCoding.encode(ClientMessage.hello(token: RemoteToken.generate(), device: "yabancı", version: RemoteProtocol.version))))
        let denied = await intruderInbox.wait { if case .denied = $0 { true } else { false } }
        #expect(denied != nil)
        intruder.send(try #require(RemoteCoding.encode(ClientMessage.hello(token: token, device: "retry", version: RemoteProtocol.version))))
        try await Task.sleep(for: .milliseconds(100))
        // Reddedilen bağlantıda yeniden denenirse de yalnızca ret gelir; durum ya da çıktı gelmez.
        #expect(intruderInbox.messages.allSatisfy { if case .denied = $0 { true } else { false } })
        #expect(store.projects.first?.sessions.count == 1)
        #expect(server.clientCount == 0)

        // Doğru anahtar: karşılama ve durum gelir.
        let (phone, inbox) = connect(port: port, token: token)
        try await Task.sleep(for: .milliseconds(300))
        phone.send(try #require(RemoteCoding.encode(ClientMessage.hello(token: token, device: "iPhone", version: RemoteProtocol.version))))
        #expect(await inbox.wait { if case .welcome = $0 { true } else { false } } != nil)
        let first = await inbox.wait { if case .snapshot = $0 { true } else { false } }
        guard case .snapshot(let snapshot) = first else {
            Issue.record("Durum gelmedi")
            return
        }
        #expect(snapshot.projects.map(\.name) == ["ornek"])
        #expect(snapshot.projects.first?.sessions.map(\.id) == [sessionID])
        #expect(snapshot.projects.first?.sessions.first?.kind == "shell")
        #expect(snapshot.models == ClaudeOption.models)
        #expect(snapshot.modelVersions == ClaudeOption.versions)
        #expect(server.clientCount == 1)

        // Telefondan açılan sekme depoya eklenir ve yeni durum yayınlanır.
        phone.send(try #require(RemoteCoding.encode(ClientMessage.newSession(project: projectID, kind: "shell"))))
        let updated = await inbox.wait { if case .snapshot(let next) = $0 { next.projects.first?.sessions.count == 2 } else { false } }
        #expect(updated != nil)
        #expect(store.projects.first?.sessions.count == 2)

        // İzlenen sekmenin saklanan çıktısı önce, yenisi sonra gelir; izlenmeyen sekmenin çıktısı gelmez.
        server.output(sessionID, Data("eski ".utf8))
        phone.send(try #require(RemoteCoding.encode(ClientMessage.subscribe(session: sessionID))))
        let replay = await inbox.wait { if case .output = $0 { true } else { false } }
        #expect(replay == .output(session: sessionID, data: Data("eski ".utf8), reset: true, cols: 0, rows: 0))
        server.output(UUID(), Data("başka".utf8))
        server.output(sessionID, Data("yeni".utf8))
        let live = await inbox.wait { if case .output = $0 { true } else { false } }
        #expect(live == .output(session: sessionID, data: Data("yeni".utf8), reset: false, cols: 0, rows: 0))

        // Sekme telefondan kapatılır.
        phone.send(try #require(RemoteCoding.encode(ClientMessage.closeSession(session: sessionID))))
        let closed = await inbox.wait { if case .snapshot(let next) = $0 { next.session(sessionID) == nil } else { false } }
        #expect(closed != nil)
        let remaining = try #require(store.projects.first?.sessions.map(\.id))
        #expect(remaining.count == 1 && !remaining.contains(sessionID))
        server.stop()
        #expect(server.clientCount == 0)
        #expect(!server.isListening(on: "127.0.0.1"))
        phone.send(try #require(RemoteCoding.encode(ClientMessage.newSession(project: projectID, kind: "shell"))))
        try await Task.sleep(for: .milliseconds(100))
        #expect(store.projects.first?.sessions.map(\.id) == remaining)
        phone.close()
        intruder.close()
    }

    @Test func eskiDurumDosyasindaUzaktanErisimKapaliGelir() throws {
        let preferences = try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8))
        #expect(preferences.remoteAccess == false)
    }

    @Test func sigdirmaIstegiGidipGelirVeAsiriDegerlerReddedilir() throws {
        let id = UUID()
        let message = ClientMessage.fit(session: id, cols: 54, rows: 40)
        let decoded = RemoteCoding.encode(message).flatMap { RemoteCoding.decode(ClientMessage.self, from: $0) }
        guard case .fit(let session, let cols, let rows) = decoded else {
            Issue.record("fit iletisi çözülemedi")
            return
        }
        #expect(session == id && cols == 54 && rows == 40)
        #expect(TerminalFit(cols: 54, rows: 40) != nil)
        #expect(TerminalFit(cols: 0, rows: 0) == nil)
        #expect(TerminalFit(cols: 5, rows: 40) == nil)
        #expect(TerminalFit(cols: 9000, rows: 40) == nil)
    }

    @MainActor @Test func sigdirmaDepodaTutulurVeKaldirilir() {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("kokpit-fit-\(UUID().uuidString).json"))
        let id = UUID()
        store.setRemoteFit(TerminalFit(cols: 54, rows: 40), for: id)
        #expect(store.remoteFits[id]?.cols == 54)
        store.setRemoteFit(nil, for: id)
        #expect(store.remoteFits[id] == nil)
    }

    @MainActor @Test func macBoyutuSecilinceTelefonBoyutuUygulanmaz() {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("kokpit-fit-\(UUID().uuidString).json"))
        let id = UUID()
        // İzlenmeyen sekmede tercih tutulmaz.
        store.setRemoteFitIgnored(true, for: id)
        #expect(store.remoteFitsIgnored.isEmpty)
        store.setRemoteFit(TerminalFit(cols: 54, rows: 40), for: id)
        #expect(store.appliedRemoteFit(for: id)?.cols == 54)
        store.setRemoteFitIgnored(true, for: id)
        #expect(store.appliedRemoteFit(for: id) == nil)
        // Telefon boyut değiştirince (klavye açılır) tercih sürer.
        store.setRemoteFit(TerminalFit(cols: 54, rows: 22), for: id)
        #expect(store.appliedRemoteFit(for: id) == nil)
        store.setRemoteFitIgnored(false, for: id)
        #expect(store.appliedRemoteFit(for: id)?.rows == 22)
        // Telefon çıkınca tercih biter; yeniden izlenince terminal yine telefona sığar.
        store.setRemoteFitIgnored(true, for: id)
        store.setRemoteFit(nil, for: id)
        store.setRemoteFit(TerminalFit(cols: 54, rows: 40), for: id)
        #expect(store.appliedRemoteFit(for: id)?.cols == 54)
    }
}

@Suite("Konuşma metni")
struct TranscriptTextTests {
    private func write(_ lines: [String]) throws -> URL {
        let file = FileManager.default.temporaryDirectory.appending(path: "kokpit-konusma-\(UUID().uuidString).jsonl")
        try Data(lines.joined(separator: "\n").appending("\n").utf8).write(to: file)
        return file
    }

    @Test func istemleriYanitlariVeAracOzetiniSiraylaVerir() throws {
        let file = try write([
            #"{"type":"custom-title","customTitle":"Başlık"}"#,
            #"{"type":"user","message":{"role":"user","content":"ilk istem"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"thinking","thinking":"gizli"},{"type":"text","text":"Bakıyorum."},{"type":"tool_use","name":"Bash","input":{"command":"ls -la\nikinci satır"}}]}}"#,
            #"{"type":"user","message":{"content":[{"type":"tool_result","content":"araç çıktısı"}]}}"#,
            #"{"type":"user","isMeta":true,"message":{"content":"meta"}}"#,
            #"{"type":"user","message":{"content":"<system-reminder>etiket</system-reminder>"}}"#,
            #"{"type":"assistant","isSidechain":true,"message":{"content":[{"type":"text","text":"yardımcı ajan"}]}}"#,
            "bozuk satır",
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"Bitti."}]}}"#,
        ])
        defer { try? FileManager.default.removeItem(at: file) }
        let result = try #require(TranscriptText.render(file: file))
        #expect(result.text == "❯ ilk istem\n\nBakıyorum.\n⏺ Bash: ls -la\n\nBitti.")
        #expect(result.truncated == false)
    }

    @Test func sinirAsilincaSonKisimKalir() throws {
        let file = try write((1...50).map { #"{"type":"assistant","message":{"content":[{"type":"text","text":"yanıt \#($0) \#(String(repeating: "x", count: 40))"}]}}"# })
        defer { try? FileManager.default.removeItem(at: file) }
        let result = try #require(TranscriptText.render(file: file, limit: 200))
        #expect(result.truncated)
        #expect(result.text.contains("yanıt 50 "))
        #expect(!result.text.contains("yanıt 1 "))
        #expect(result.text.components(separatedBy: "\n\n").count < 10)
    }

    @Test func sonKisimParcalaraAyrilirVeEklenenSatirlarOkunur() throws {
        let file = try write([
            #"{"type":"user","isCompactSummary":true,"message":{"content":"eski özet"}}"#,
            #"{"type":"user","message":{"role":"user","content":"ilk istem"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"Bakıyorum."},{"type":"tool_use","name":"Bash","input":{"command":"ls"}}]}}"#,
        ])
        defer { try? FileManager.default.removeItem(at: file) }
        let tail = try #require(TranscriptText.tail(file: file))
        #expect(tail.items == [ChatItem(role: .summary, text: "eski özet"), ChatItem(role: .user, text: "ilk istem"),
                               ChatItem(role: .assistant, text: "Bakıyorum."), ChatItem(role: .tool, text: "Bash: ls", detail: "ls")])
        #expect(tail.truncated == false)
        #expect(tail.offset == (try Data(contentsOf: file)).count)
        // Eklenen bir şey yokken boş döner, yeri değişmez.
        #expect(TranscriptText.appended(file: file, from: tail.offset) == TranscriptText.Tail(items: [], offset: tail.offset))

        // Bir tam satır ve yazımı süren yarım satır eklenir: yalnızca tam satır okunur.
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        let full = #"{"type":"assistant","message":{"content":[{"type":"text","text":"Bitti."}]}}"# + "\n"
        try handle.write(contentsOf: Data((full + #"{"type":"assistant","message":{"content":[{"type":"te"#).utf8))
        let more = try #require(TranscriptText.appended(file: file, from: tail.offset))
        #expect(more.items == [ChatItem(role: .assistant, text: "Bitti.")])
        #expect(more.offset == tail.offset + full.utf8.count)
        // Yarım satır tamamlanınca o da gelir.
        try handle.write(contentsOf: Data(#"xt","text":"Son."}]}}"#.appending("\n").utf8))
        try handle.close()
        #expect(TranscriptText.appended(file: file, from: more.offset)?.items == [ChatItem(role: .assistant, text: "Son.")])
        // Dosya küçüldüyse (yeni kayıt) baştan okunması istenir.
        #expect(TranscriptText.appended(file: file, from: 1_000_000) == nil)
    }

    @Test func sonKisimSinirlanirVeYarimSonSatirAtlanir() throws {
        let file = try write((1...50).map { #"{"type":"assistant","message":{"content":[{"type":"text","text":"yanıt \#($0) \#(String(repeating: "x", count: 40))"}]}}"# })
        defer { try? FileManager.default.removeItem(at: file) }
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(#"{"type":"assistant","mess"#.utf8))
        try handle.close()
        let tail = try #require(TranscriptText.tail(file: file, limit: 200))
        #expect(tail.truncated)
        #expect(tail.items.last?.text.hasPrefix("yanıt 50 ") == true)
        #expect(tail.items.count < 10)
        #expect(tail.items.first?.text.hasPrefix("yanıt 1 ") == false)
    }

    @Test func dosyaYoksaSonucYok() {
        #expect(TranscriptText.tail(file: URL(filePath: "/yok/boyle/dosya.jsonl")) == nil)
        #expect(TranscriptText.appended(file: URL(filePath: "/yok/boyle/dosya.jsonl"), from: 0) == nil)
        #expect(TranscriptText.render(file: URL(filePath: "/yok/boyle/dosya.jsonl")) == nil)
        #expect(TranscriptText.toolLine(name: "Read", input: [:]) == "⏺ Read")
    }
}

@Suite("Çıktı tamponu")
struct ReplayBufferTests {
    @Test func atilanKisimdakiKiplerBasaEklenir() {
        var buffer = ReplayBuffer(limit: 64)
        buffer.append(Data("\u{1B}[?1049h\u{1B}[?1000;1006h\u{1B}[?25l\u{1B}[?2004h\u{1B}[?2004l ilk kare\n".utf8))
        #expect(buffer.modes.isEmpty)
        #expect(buffer.replay == buffer.data)
        for index in 0..<20 { buffer.append(Data("\u{1B}[H kare \(index) çizimi\n".utf8)) }
        #expect(buffer.data.count <= 64)
        #expect(buffer.modes == [1049: true, 1000: true, 1006: true, 25: false, 2004: false])
        let replay = String(decoding: buffer.replay, as: UTF8.self)
        #expect(replay.hasPrefix("\u{1B}[?1049h\u{1B}[?25l\u{1B}[?1000h\u{1B}[?1006h\u{1B}[?2004l"))
        #expect(replay.hasSuffix("kare 19 çizimi\n"))
    }

    @Test func kapananKipVeSifirlamaIzlenir() {
        var modes: [Int: Bool] = [:]
        ReplayBuffer.track(Data("\u{1B}[?1049h\u{1B}[?1000h metin \u{1B}[31m \u{1B}[?1049l".utf8), into: &modes)
        #expect(modes == [1049: false, 1000: true])
        ReplayBuffer.track(Data("\u{1B}c".utf8), into: &modes)
        #expect(modes.isEmpty)
        // Yarım kalan dizi ve soru işaretsiz diziler kip sayılmaz.
        ReplayBuffer.track(Data("\u{1B}[4h\u{1B}[?1006".utf8), into: &modes)
        #expect(modes.isEmpty)
    }

    @Test func alternatifEkranAnlikIzlenir() {
        var buffer = ReplayBuffer(limit: 64)
        #expect(!buffer.isAlternateScreen)
        buffer.append(Data("$ vim\n\u{1B}[?1049h".utf8))
        #expect(buffer.isAlternateScreen)
        // Tampon kırpılsa da şimdiki durum kalır.
        for index in 0..<20 { buffer.append(Data("\u{1B}[H kare \(index)\n".utf8)) }
        #expect(buffer.isAlternateScreen)
        buffer.append(Data("\u{1B}[?1049l$ ".utf8))
        #expect(!buffer.isAlternateScreen)
        buffer.append(Data("\u{1B}[?47h".utf8))
        #expect(buffer.isAlternateScreen)
        buffer.append(Data("\u{1B}c".utf8))
        #expect(!buffer.isAlternateScreen)
    }
}

@Suite("Bekleyen soru")
struct PromptReaderTests {
    @Test func numaraliSeceneklerVeSoruMetniOkunur() throws {
        let screen = """
        ⏺ Bash(rm -rf build)

        ────────────────────────────────────────
         Bash command

           rm -rf build
           Derleme klasörünü siler

         Do you want to proceed?
         ❯ 1. Yes
           2. Yes, and don't ask again for rm commands
           3. No, and tell Claude what to do differently (esc)
        """
        let prompt = try #require(PromptReader.read(screen: screen))
        #expect(prompt.options.map(\.key) == ["1", "2", "3"])
        #expect(prompt.options.first?.label == "Yes")
        #expect(prompt.options.last?.label == "No, and tell Claude what to do differently (esc)")
        #expect(prompt.text.hasPrefix("Bash command"))
        #expect(prompt.text.hasSuffix("Do you want to proceed?"))
        #expect(!prompt.text.contains("⏺"))
    }

    @Test func cerceveliSoruVeYanittakiListeAyirtEdilir() throws {
        let screen = """
        Önce şunları yapacağım:
        1. Dosyayı oku
        2. Testi yaz

        ╭──────────────────────────────╮
        │ Hangi yaklaşım?              │
        │                              │
        │   1. Hızlı                   │
        │ ❯ 2. Güvenli                 │
        ╰──────────────────────────────╯
        """
        let prompt = try #require(PromptReader.read(screen: screen))
        #expect(prompt.options == [.init(key: "1", label: "Hızlı"), .init(key: "2", label: "Güvenli")])
        #expect(prompt.text == "Hangi yaklaşım?")
    }

    @Test func secenekYoksaEkraninSonuVerilir() throws {
        let screen = "eski satır\n\nMCP server needs authentication\nOpen this URL in your browser:\nhttps://example.com/auth\n\nPress Enter to continue · Esc to cancel\n\n"
        let prompt = try #require(PromptReader.read(screen: screen, maxLines: 4))
        #expect(prompt.options.isEmpty)
        #expect(prompt.text == "Open this URL in your browser:\nhttps://example.com/auth\n\nPress Enter to continue · Esc to cancel")
        #expect(PromptReader.read(screen: "\n  \n") == nil)
        // Tek maddelik ya da 1'den başlamayan liste seçenek sayılmaz.
        #expect(PromptReader.read(screen: "Soru?\n 2. İki\n 3. Üç")?.options.isEmpty == true)
        #expect(PromptReader.option(in: "12345. değil") == nil)
    }
}

@Suite("Sekme görünümü")
struct SessionViewModeTests {
    @MainActor @Test func varsayilanAyardanSecimSekmedenGelir() throws {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appendingPathComponent("kokpit-view-\(UUID().uuidString).json"))
        store.addProject(at: URL(filePath: "/tmp/ornek"))
        let claude = try #require(store.addSession(.claude)), shell = try #require(store.addSession(.shell))
        func session(_ id: UUID) -> Session { store.projects[0].sessions.first { $0.id == id }! }
        // Varsayılan terminaldir; ayar değişince görünümü seçilmemiş Claude sekmesi onu izler.
        #expect(store.view(of: session(claude)) == .terminal)
        store.preferences.claudeView = .chat
        #expect(store.view(of: session(claude)) == .chat)
        #expect(store.view(of: session(shell)) == .terminal)
        // Sekmede yapılan seçim ayardan bağımsız kalır.
        store.setView(.terminal, for: claude)
        #expect(session(claude).view == .terminal)
        store.preferences.claudeView = .chat
        #expect(store.view(of: session(claude)) == .terminal)
        // Terminal sekmesine konuşma görünümü verilemez.
        store.setView(.chat, for: shell)
        #expect(session(shell).view == nil)
    }

    @Test func secimSaklanirEskiDosyalarAcilir() throws {
        var session = Session(kind: .claude)
        session.view = .chat
        #expect(try JSONDecoder().decode(Session.self, from: JSONEncoder().encode(session)).view == .chat)
        let old = try JSONDecoder().decode(Session.self, from: Data(#"{"id":"11111111-1111-1111-1111-111111111111","kind":"claude"}"#.utf8))
        #expect(old.view == nil)
        #expect(try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)).claudeView == .terminal)
        var preferences = Preferences()
        preferences.claudeView = .chat
        #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(preferences)).claudeView == .chat)
    }
}

@Suite("Konuşma biçimi")
struct MarkdownTests {
    @Test func bloklarAyrilir() {
        let text = """
        ## Başlık

        İlk paragraf **kalın**.
        İkinci satır.

        - bir
          devamı
        - iki
          - iç

        1. adım
        2) adım

        | Ad | Değer |
        |:---|---:|
        | a \\| b | 1 |
        | eksik |

        > alıntı
        > sürer

        ---
        ```swift
        let x = 1
        # başlık değil
        ```
        son
        """
        #expect(Markdown.parse(text) == [
            .heading(level: 2, text: "Başlık"),
            .paragraph("İlk paragraf **kalın**.\nİkinci satır."),
            .list([.init(level: 0, marker: "•", text: "bir\ndevamı"), .init(level: 0, marker: "•", text: "iki"), .init(level: 1, marker: "•", text: "iç"),
                   .init(level: 0, marker: "1.", text: "adım"), .init(level: 0, marker: "2.", text: "adım")]),
            .table(header: ["Ad", "Değer"], rows: [["a | b", "1"], ["eksik", ""]]),
            .quote("alıntı\nsürer"),
            .rule,
            .code(language: "swift", text: "let x = 1\n# başlık değil"),
            .paragraph("son"),
        ])
    }

    @Test func cizgiliTabloVeDuzMetin() {
        #expect(Markdown.parse("┌──┬──┐\n│a │b │\n└──┴──┘") == [.code(language: nil, text: "┌──┬──┐\n│a │b │\n└──┴──┘")])
        // Ayırıcı satırı olmayan dik çizgili metin tablo değildir.
        #expect(Markdown.parse("a | b\nc | d") == [.paragraph("a | b\nc | d")])
        #expect(Markdown.parse("- [ ] yap\n- [x] bitti") == [.list([.init(level: 0, marker: "☐", text: "yap"), .init(level: 0, marker: "☑", text: "bitti")])])
        #expect(String(Markdown.inline("**kalın** `kod`").characters) == "kalın kod")
    }

    @MainActor @Test func aracCiktisiCagrisinaEklenir() throws {
        let call = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"t1","name":"Bash","input":{"command":"ls -la\nikinci","description":"Listele"}}]}}"#
        let result = #"{"type":"user","message":{"content":[{"type":"tool_result","tool_use_id":"t1","is_error":true,"content":[{"type":"text","text":"hata çıktı"}]}]}}"#
        let items = TranscriptText.items(from: Data(call.utf8)) + TranscriptText.items(from: Data(result.utf8))
        #expect(items == [ChatItem(role: .tool, text: "Bash: ls -la", id: "t1", detail: "ls -la\nikinci"),
                          ChatItem(role: .result, text: "hata çıktı", id: "t1", isError: true)])
        // Çıktı düz metin dökümünde yer almaz.
        #expect(TranscriptText.block(from: Data(result.utf8)) == nil)
        let feed = ChatFeed()
        feed.apply(items, reset: true, truncated: false, available: true)
        #expect(feed.entries.count == 1)
        #expect(feed.entries[0].result == "hata çıktı")
        #expect(feed.entries[0].isError)
        #expect(feed.entries[0].detail == "ls -la\nikinci")
        // Uzun çıktının başı ve sonu kalır.
        let long = TranscriptText.resultText(String(repeating: "a", count: 2000) + "SON", limit: 300)
        #expect(long.hasPrefix("aaa") && long.hasSuffix("SON") && long.count < 400)
        #expect(TranscriptText.toolDetail(input: ["file_path": "/a", "limit": 5]) == "file_path: /a\nlimit: 5")
    }
}

@Suite("Kod renklendirme")
struct SyntaxHighlighterTests {
    private typealias Token = SyntaxHighlighter.Token

    @Test func swiftKoduParcalanir() {
        let tokens = SyntaxHighlighter.tokens("let ad = \"a // b\" // not\nreturn Foo(x: 42, y_1)", language: "swift")
        #expect(tokens == [Token(kind: .keyword, text: "let"), Token(kind: .plain, text: " ad = "), Token(kind: .string, text: "\"a // b\""),
                           Token(kind: .plain, text: " "), Token(kind: .comment, text: "// not"), Token(kind: .plain, text: "\n"),
                           Token(kind: .keyword, text: "return"), Token(kind: .plain, text: " "), Token(kind: .type, text: "Foo"),
                           Token(kind: .plain, text: "(x: "), Token(kind: .number, text: "42"), Token(kind: .plain, text: ", y_1)")])
        // Parçalar birleşince metin aynen geri gelir.
        let code = "/* çok\nsatır */ func f() { \"kaçış \\\" içi\" }"
        #expect(SyntaxHighlighter.tokens(code, language: "swift").map(\.text).joined() == code)
    }

    @Test func kabukJsonSqlVeFark() {
        let shell = SyntaxHighlighter.tokens("echo $HOME ${X} # son\nls a#b", language: "bash")
        #expect(shell.contains(Token(kind: .variable, text: "$HOME")) && shell.contains(Token(kind: .variable, text: "${X}")))
        #expect(shell.contains(Token(kind: .comment, text: "# son")))
        #expect(!shell.contains { $0.kind == .comment && $0.text.hasPrefix("#b") })
        let json = SyntaxHighlighter.tokens(#"{"ad": "değer", "n": true}"#, language: "json")
        #expect(json.contains(Token(kind: .type, text: "\"ad\"")) && json.contains(Token(kind: .string, text: "\"değer\"")) && json.contains(Token(kind: .keyword, text: "true")))
        #expect(SyntaxHighlighter.tokens("SELECT a FROM t -- not", language: "sql").filter { $0.kind == .keyword }.map(\.text) == ["SELECT", "FROM"])
        #expect(SyntaxHighlighter.tokens("@@ -1 +1 @@\n-eski\n+yeni\n aynı", language: "diff").map(\.kind) == [.meta, .removed, .added, .plain])
        // Dil yoksa ya da tanınmıyorsa metin olduğu gibi kalır.
        #expect(SyntaxHighlighter.tokens("let x", language: nil) == [Token(kind: .plain, text: "let x")])
        #expect(SyntaxHighlighter.tokens("let x", language: "bilinmeyen") == [Token(kind: .plain, text: "let x")])
    }
}

@Suite("Önerilen istem")
struct SuggestionReaderTests {
    private typealias Cell = SuggestionReader.Cell

    private func row(_ text: String, muted: Range<Int>? = nil) -> [Cell] {
        text.enumerated().map { Cell(text: String($0.element), isMuted: muted?.contains($0.offset) == true) }
    }

    @Test func solukYaziOneriOlarakOkunur() {
        let rule = String(repeating: "─", count: 40)
        let screen = [row("⏺ Bitti."), row(""), row(rule), row("❯ testleri çalıştır", muted: 2..<40), row("  ve commit et", muted: 0..<40), row(rule), row("  ? for shortcuts", muted: 0..<40)]
        #expect(SuggestionReader.read(rows: screen) == "testleri çalıştır ve commit et")
        // Kullanıcı yazmaya başladıysa (soluk olmayan yazı) öneri yoktur.
        #expect(SuggestionReader.read(rows: [row(rule), row("❯ kendi yazdığım"), row(rule)]) == nil)
        // Boş giriş ve örnek ipucu öneri sayılmaz.
        #expect(SuggestionReader.read(rows: [row(rule), row("❯ "), row(rule)]) == nil)
        #expect(SuggestionReader.read(rows: [row(rule), row("❯ Try \"fix lint errors\"", muted: 2..<40), row(rule)]) == nil)
    }

    @Test func okumaTurleriVeSaklama() {
        let rule = String(repeating: "─", count: 40)
        #expect(SuggestionReader.reading(rows: [row(rule), row("❯ devam et", muted: 2..<20), row(rule)]) == .suggestion("devam et"))
        #expect(SuggestionReader.reading(rows: [row(rule), row("❯ yazdım"), row(rule)]) == .typed)
        #expect(SuggestionReader.reading(rows: [row(rule), row("❯ "), row(rule)]) == .empty)
        #expect(SuggestionReader.reading(rows: [row("Do you want to proceed?"), row("❯ 1. Yes"), row("  2. No")]) == .absent)
        // Boş giriş satırı ya da yazılan yazı saklanan öneriyi siler.
        #expect(SuggestionReader.next(cached: "devam et", reading: .empty, isWaiting: false) == nil)
        #expect(SuggestionReader.next(cached: "devam et", reading: .typed, isWaiting: false) == nil)
        #expect(SuggestionReader.next(cached: "eski", reading: .suggestion("yeni"), isWaiting: false) == "yeni")
        // Soru ekrandayken öneri gösterilmez; başka bir ekran geçiciyse korunur.
        #expect(SuggestionReader.next(cached: "devam et", reading: .absent, isWaiting: true) == nil)
        #expect(SuggestionReader.next(cached: "devam et", reading: .absent, isWaiting: false) == "devam et")
    }

    @Test func kutuluGirisImlecVeSecimMenusu() {
        var line = row("│ ❯ devam et                    │", muted: 4..<12)
        line[4] = Cell(text: "d", isCursor: true)
        #expect(SuggestionReader.read(rows: [row("╭──────────────────────────────╮"), line, row("╰──────────────────────────────╯")]) == "devam et")
        // Üstünde çizgi olmayan "❯" bir seçim menüsüdür.
        #expect(SuggestionReader.read(rows: [row("Do you want to proceed?"), row("❯ 1. Yes", muted: 2..<8), row("  2. No")]) == nil)
        #expect(SuggestionReader.read(rows: []) == nil)
        // Üstünde çizgi yoksa altındaki çizgi de yeter; çizginin içine yazı gömülmüş olabilir.
        #expect(SuggestionReader.read(rows: [row("⏺ Bitti."), row("❯ devam et", muted: 2..<20), row("──────────────── auto ────────────────")]) == "devam et")
    }
}

@MainActor
struct LiveUsageTests {
    @Test func izinOlmadanProjeSecilmez() {
        let path = FileManager.default.temporaryDirectory.path
        let root = ["projects": [path: ["hasTrustDialogAccepted": false]]]
        #expect(LiveLimits.trustedDirectory(root, paths: [path]) == nil)
        #expect(LiveLimits.trustedDirectory(["projects": [path: ["hasTrustDialogAccepted": true]]], paths: []) == nil)
    }

    @Test func geciciOlcumHatasiHicGosterilmez() {
        #expect(LiveLimits.notice(.unavailable, after: nil) == nil)
        #expect(LiveLimits.notice(.unavailable, after: .unavailable) == nil)
        // Kullanıcının çözebileceği sorun ancak üst üste iki kez görülürse gösterilir.
        for failure in [LiveLimits.Failure.missingCLI, .login, .project] {
            #expect(LiveLimits.notice(failure, after: nil) == nil)
            #expect(LiveLimits.notice(failure, after: .unavailable) == nil)
            #expect(LiveLimits.notice(failure, after: failure) == failure)
            #expect(failure.message != nil)
        }
        #expect(LiveLimits.notice(nil, after: .login) == nil)
    }

    /// Claude Code yakın zamanlı ölçümü yeniden kullanınca kaydı yazmaz; Kokpit bunu hata saymamalı.
    @Test func yenidenKullanilanOlcumHataSayilmaz() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let bin = home.appending(path: ".local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let cli = bin.appending(path: "claude")
        try "#!/bin/sh\necho x >> \"$HOME/calls\"\n".write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        func refresh(age: TimeInterval) async throws -> LiveLimits.Failure? {
            let fetched = Int((Date().timeIntervalSince1970 - age) * 1000)
            let record = #"{"oauthAccount":{"accountUuid":"a"},"projects":{"\#(home.path)":{"hasTrustDialogAccepted":true}},"cachedUsageUtilization":{"accountUuid":"a","fetchedAtMs":\#(fetched),"utilization":{"five_hour":{"utilization":37}}}}"#
            try Data(record.utf8).write(to: home.appending(path: ".claude.json"))
            return await LiveLimits.refresh(configDir: nil, home: home, paths: [home.path])
        }
        let calls = home.appending(path: "calls").path
        #expect(try await refresh(age: 5) == nil)
        #expect(!FileManager.default.fileExists(atPath: calls))
        #expect(try await refresh(age: 120) == nil)
        #expect(FileManager.default.fileExists(atPath: calls))
        #expect(try await refresh(age: 3600) == .unavailable)
    }

    @Test func yalnizAcikkenSorgularVeYerelOlcumuOkur() async throws {
        let home = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        let bin = home.appending(path: ".local/bin")
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        let store = WorkspaceStore(fileURL: home.appending(path: "workspace.json"))
        store.addProject(at: home)
        let path = try #require(store.projects.first?.path)
        let account = try #require(store.accounts.first)
        let record = #"{"oauthAccount":{"accountUuid":"a"},"projects":{"\#(path)":{"hasTrustDialogAccepted":true}}}"#
        try Data(record.utf8).write(to: home.appending(path: ".claude.json"))
        let cli = bin.appending(path: "claude")
        let script = """
        #!/bin/sh
        [ "$1" = "--safe-mode" ] && [ "$2" = "/usage" ] && [ -t 0 ] || exit 1
        echo '{"oauthAccount":{"accountUuid":"a"},"cachedUsageUtilization":{"accountUuid":"a","fetchedAtMs":\(Int(Date().timeIntervalSince1970) * 1000),"utilization":{"five_hour":{"utilization":37}}}}' > "$HOME/.claude.json"
        """
        try script.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        let monitor = UsageMonitor(archive: LimitArchive(file: home.appending(path: "history.json")), home: home)
        for enabled in [false, true] {
            let task = Task { await monitor.monitor(store: store, live: enabled) }
            let until = ContinuousClock.now + .seconds(4)
            while ContinuousClock.now < until {
                if enabled ? monitor.limits[account.id] != nil : monitor.today[account.id] != nil { break }
                try await Task.sleep(for: .milliseconds(50))
            }
            task.cancel()
            await task.value
            #expect(monitor.liveFailures.isEmpty)
            #expect(monitor.limits[account.id]?.fiveHour?.percent == (enabled ? 37 : nil))
        }

        // Kendi görevinde çalışan döngü: yenile düğmesi 5 dakikalık aralığı beklemeden yeniden sorgular.
        monitor.start(store: store, live: true)
        defer { monitor.stop() }
        func wait(for percent: Int) async throws {
            let until = ContinuousClock.now + .seconds(6)
            while ContinuousClock.now < until, monitor.limits[account.id]?.fiveHour?.percent != percent {
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        try await wait(for: 37)
        #expect(monitor.limits[account.id]?.fiveHour?.percent == 37)
        let later = """
        #!/bin/sh
        [ "$1" = "--safe-mode" ] && [ "$2" = "/usage" ] && [ -t 0 ] || exit 1
        echo '{"oauthAccount":{"accountUuid":"a"},"projects":{"\(path)":{"hasTrustDialogAccepted":true}},"cachedUsageUtilization":{"accountUuid":"a","fetchedAtMs":'$(date +%s)000',"utilization":{"five_hour":{"utilization":58}}}}' > "$HOME/.claude.json"
        """
        try later.write(to: cli, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: cli.path)
        while monitor.isPolling { try await Task.sleep(for: .milliseconds(50)) }
        // Sahte CLI kaydı güven bilgisi olmadan yazar; gerçek kayıtta güven bilgisi kalır.
        try Data(#"{"oauthAccount":{"accountUuid":"a"},"projects":{"\#(path)":{"hasTrustDialogAccepted":true}},"cachedUsageUtilization":{"accountUuid":"a","fetchedAtMs":1000,"utilization":{"five_hour":{"utilization":37}}}}"#.utf8)
            .write(to: home.appending(path: ".claude.json"))
        monitor.refreshNow()
        try await wait(for: 58)
        #expect(monitor.limits[account.id]?.fiveHour?.percent == 58)
        #expect(monitor.liveFailures.isEmpty)
    }
}
