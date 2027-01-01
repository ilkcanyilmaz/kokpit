import Foundation
import Testing
@testable import Kokpit

/// Sekme adı: hesap değişince kalır, kullanıcının verdiği ad her zaman öne geçer.
@MainActor
struct SessionNameTests {
    private let folder: URL
    private let store: WorkspaceStore

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "kokpit-ad-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = WorkspaceStore(fileURL: folder.appending(path: "workspace.json"))
        store.addProject(at: URL(filePath: "/tmp/ornek"))
    }

    private func title(_ id: Session.ID) -> String? {
        store.projects.flatMap(\.sessions).first { $0.id == id }.map(store.title(for:))
    }

    private func start(_ id: Session.ID, conversation: String, source: String) throws {
        store.apply(try #require(HookEvent.parse("\(id)\tSessionStart\t{\"session_id\":\"\(conversation)\",\"source\":\"\(source)\"}")))
    }

    private func write(_ id: String, _ lines: [String]) throws -> URL {
        let file = folder.appending(path: "\(id).jsonl")
        try (lines.joined(separator: "\n") + "\n").write(to: file, atomically: true, encoding: .utf8)
        return file
    }

    private func message(_ text: String, forkOf origin: String? = nil) -> String {
        let fork = origin.map { #","forkedFrom":{"sessionId":"\#($0)","messageUuid":"m"}"# } ?? ""
        return #"{"type":"user","uuid":"\#(UUID().uuidString)","message":{"role":"user","content":"\#(text)"}\#(fork)}"#
    }

    private func custom(_ title: String) -> String { #"{"type":"custom-title","customTitle":"\#(title)"}"# }
    private func summary(_ title: String) -> String { #"{"type":"ai-title","aiTitle":"\#(title)"}"# }

    /// Claude Code taşınan konuşmayı yeni bir dala kopyalar ve dala kısa bir iletiyi ad verir; sekme ilk konuşmanın adını korur.
    @Test func dalIlkKonusmaninAdiniTasir() throws {
        let first = UUID().uuidString.lowercased(), second = UUID().uuidString.lowercased(), third = UUID().uuidString.lowercased()
        _ = try write(first, [#"{"type":"mode"}"#, message("fatura ekranında tutar yanlış"), summary("Fatura ekranını düzelt")])
        let branch = try write(second, [#"{"type":"mode"}"#, message("evet", forkOf: first), custom("evet (Branch)"), message("son durumu kontrol et")])
        #expect(HistoryReader.displayTitle(of: branch) == "Fatura ekranını düzelt")
        // İkinci hesap değişikliği dalın dalını açar.
        let next = try write(third, [message("evet", forkOf: second), custom("Branched session (Branch 2)")])
        #expect(HistoryReader.displayTitle(of: next) == "Fatura ekranını düzelt")
        // Kullanıcı dalda /rename ile ad verdiyse o geçerlidir.
        #expect(HistoryReader.displayTitle(of: try write(third, [message("evet", forkOf: second), custom("Tutar hatası")])) == "Tutar hatası")
        // İlk konuşmanın kaydı yoksa dalın kendi adı kullanılır.
        let orphan = try write(UUID().uuidString.lowercased(), [message("evet", forkOf: UUID().uuidString), custom("kargo takibi (Branch)")])
        #expect(HistoryReader.displayTitle(of: orphan) == "kargo takibi")
    }

    /// Bozuk ya da kendine dönen kaynak bilgisi sonsuz döngüye ya da klasör dışındaki bir dosyaya götürmez.
    @Test func bozukDalKaynagiYokSayilir() throws {
        let a = UUID().uuidString.lowercased(), b = UUID().uuidString.lowercased()
        let file = try write(a, [message("evet", forkOf: b), custom("bir (Branch)")])
        _ = try write(b, [message("evet", forkOf: a), custom("iki (Branch)")])
        #expect(HistoryReader.displayTitle(of: file) == "iki")
        #expect(HistoryReader.displayTitle(of: try write(UUID().uuidString, [message("evet", forkOf: "../../gizli"), custom("üç (Branch)")])) == "üç")
    }

    /// Boş başlayan kayıtta kaynak, ilk ileti satırı yazılınca bulunur.
    @Test func dalSonradanYazilincaAdiDuzelir() throws {
        let first = UUID().uuidString.lowercased(), branch = folder.appending(path: "\(UUID().uuidString.lowercased()).jsonl")
        _ = try write(first, [message("bir iki üç"), summary("Kargo takibi")])
        try Data((custom("tamam (Branch)") + "\n").utf8).write(to: branch)
        #expect(HistoryReader.displayTitle(of: branch) == "tamam")
        let handle = try FileHandle(forWritingTo: branch)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((message("tamam", forkOf: first) + "\n").utf8))
        try handle.close()
        #expect(HistoryReader.displayTitle(of: branch) == "Kargo takibi")
    }

    @Test func hesapDegisinceSekmeAdiKalir() throws {
        let work = store.addAccount(name: "İş", configDir: folder.appending(path: ".claude-is").path(percentEncoded: false), tint: .teal)
        let personal = store.account(nil).id
        let id = try #require(store.addSession(.claude))
        store.setSummary("Fatura ekranını düzelt", for: id)
        let source = HistoryReader.directory(projectPath: "/tmp/ornek", configDir: nil, home: folder)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        try "{}\n".write(to: source.appending(path: "\(id.uuidString.lowercased()).jsonl"), atomically: true, encoding: .utf8)

        #expect(store.moveSession(id, to: work, home: folder))
        // Yeni hesapta konuşma önce kendi kimliğiyle açılır, onaydan sonra yeni kimlikli dalda sürer.
        try start(id, conversation: id.uuidString.lowercased(), source: "resume")
        let branch = UUID().uuidString.lowercased()
        try start(id, conversation: branch, source: "resume")
        #expect(store.activeSession?.conversationID == branch && title(id) == "Fatura ekranını düzelt")

        // Yazmaya başladıktan sonraki /clear ve /resume başka konuşmadır: otomatik ad bırakılır.
        store.apply(HookEvent(sessionID: id, name: .userPromptSubmit))
        store.apply(HookEvent(sessionID: id, name: .stop))
        try start(id, conversation: UUID().uuidString, source: "resume")
        #expect(store.activeSession?.summary == nil)

        // Geçişin hemen ardından /clear de adı taşımaz.
        store.setSummary("Kargo takibi", for: id)
        let current = try #require(store.activeSession?.conversationID)
        let target = HistoryReader.directory(projectPath: "/tmp/ornek", configDir: store.account(work).configDir, home: folder)
        try "{}\n".write(to: target.appending(path: "\(current).jsonl"), atomically: true, encoding: .utf8)
        #expect(store.moveSession(id, to: personal, home: folder))
        #expect(title(id) == "Kargo takibi")
        try start(id, conversation: UUID().uuidString, source: "clear")
        #expect(store.activeSession?.summary == nil)
    }

    @Test func baskaHesaplaDevamEdenYeniSekmeAdlariniAlir() throws {
        let work = store.addAccount(name: "İş", configDir: folder.appending(path: ".claude-is").path(percentEncoded: false), tint: .teal)
        let source = HistoryReader.directory(projectPath: "/tmp/ornek", configDir: nil, home: folder)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        for name in [nil, "Benim adım"] {
            let id = try #require(store.addSession(.claude, account: store.account(nil).id))
            store.setSummary("Fatura ekranını düzelt", for: id)
            if let name { store.rename(id, to: name) }
            let project = try #require(store.selectedProject?.id)
            store.arrangeSessions(of: project) { $0.setPinned(true, id: id) }
            try "{}\n".write(to: source.appending(path: "\(id.uuidString.lowercased()).jsonl"), atomically: true, encoding: .utf8)
            let new = try #require(store.continueSession(id, with: work, home: folder))
            #expect(new != id && title(new) == name ?? "Fatura ekranını düzelt")
            // Sabitlenen sekmenin yerine geçen sekme de sabitlidir.
            #expect(store.selectedProject?.sessions.first { $0.id == new }?.isPinned == true)
            try start(new, conversation: UUID().uuidString, source: "resume")
            #expect(title(new) == name ?? "Fatura ekranını düzelt")
        }
    }

    @Test func elleVerilenAdKaliciVeBosAdOtomatigeDoner() throws {
        let work = store.addAccount(name: "İş", configDir: folder.appending(path: ".claude-is").path(percentEncoded: false), tint: .teal)
        let id = try #require(store.addSession(.claude))
        store.setSummary("Otomatik başlık", for: id)
        store.rename(id, to: "  Ödeme \n işleri ")
        #expect(title(id) == "Ödeme işleri")

        // Claude'un yeni başlığı, /clear, hesapta yeni konuşma ve yeniden açılış adı değiştirmez.
        store.setSummary("Yeni başlık", for: id)
        store.setLiveTitle("Claude Code", for: id)
        try start(id, conversation: UUID().uuidString, source: "clear")
        #expect(title(id) == "Ödeme işleri")
        #expect(store.moveSession(id, to: work, fresh: true, home: folder))
        #expect(title(id) == "Ödeme işleri")
        let reopened = WorkspaceStore(fileURL: folder.appending(path: "workspace.json"))
        #expect(reopened.activeSession.map(reopened.title(for:)) == "Ödeme işleri")

        store.setSummary("Yeni başlık", for: id)
        store.rename(id, to: "  ")
        #expect(title(id) == "Yeni başlık")

        // Terminal sekmesinde de kabuğun başlığının önüne geçer; uzun ad kısaltılır.
        let shell = try #require(store.addSession(.shell))
        store.setLiveTitle("npm run dev", for: shell)
        store.rename(shell, to: "Sunucu")
        #expect(title(shell) == "Sunucu")
        store.rename(shell, to: "")
        #expect(title(shell) == "npm run dev")
        store.rename(shell, to: String(repeating: "a", count: 200))
        #expect(title(shell)?.count == 80)
    }
}
