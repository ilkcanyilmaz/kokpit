import Foundation
import Testing
@testable import Kokpit

struct DiffSectionTests {
    @Test func bolumlerNumaralanirVeGizlenenSatirlarBulunur() throws {
        let sections = DiffSection.build(from: GitService.parseDiff("""
        diff --git a/a.ts b/a.ts
        --- a/a.ts
        +++ b/a.ts
        @@ -1,2 +1,3 @@
         bir
        +iki
         üç
        @@ -8,3 +9,3 @@ export function Kart({ rota }: Props) {
           return (
        -    <p className="kart">
        +    <p className="kart rota">
           )
        """))
        #expect(sections.map(\.title) == ["", "export function Kart({ rota }: Props)"])
        #expect(sections[0].hidden.isEmpty)
        #expect(sections[0].rows.map(\.old) == [1, nil, 2])
        #expect(sections[0].rows.map(\.new) == [1, 2, 3])
        // Eski dosyada 3–7, yeni dosyada 4–8 arası değişmedi.
        #expect(sections[1].hidden == 4..<9 && sections[1].hiddenOld == 3)
        #expect(sections[1].lineRange == 9...11)
        let added = try #require(sections[1].rows.first { $0.kind == .added })
        let range = try #require(added.highlight)
        #expect(String(Array(added.text)[range]) == " rota")
        // Silinen satırda karşılığı yok: yalnızca ekleme yapılmış.
        #expect(sections[1].rows.first { $0.kind == .removed }?.highlight == nil)
    }

    @Test func yalnizcaEklenenVeSilinenBolumlerDogruNumaralanir() {
        #expect(DiffSection.build(from: GitService.parseDiff("@@ -5,0 +6,2 @@\n+a\n+b"))[0].rows.map(\.new) == [6, 7])
        #expect(DiffSection.build(from: GitService.parseDiff("@@ -5,0 +6,2 @@\n+a\n+b"))[0].hidden == 1..<6)
        let deleted = DiffSection.build(from: GitService.parseDiff("@@ -1,2 +0,0 @@\n-a\n-b"))[0]
        #expect(deleted.rows.map(\.old) == [1, 2] && deleted.hidden.isEmpty && deleted.lineRange == 1...2)
        // Başlıksız (izlenmeyen) dosya tek bölümdür.
        let new = DiffSection.build(from: [DiffLine(id: 0, kind: .added, text: "a"), DiffLine(id: 1, kind: .added, text: "b")])
        #expect(new.count == 1 && new[0].rows.map(\.new) == [1, 2])
        #expect(DiffSection.build(from: [DiffLine(id: 0, kind: .header, text: "ikili")]).isEmpty)
    }

    @Test func baslikDegisenTanimiGosterir() {
        // Git'in başlığı bölümden önceki tanımdır; değişen işlev bölümün içinde başlıyor.
        let inside = DiffSection.build(from: GitService.parseDiff("@@ -9,3 +9,3 @@ const etiket = 1;\n \n function kart() {\n-  a()\n+  b()"))
        #expect(inside[0].title == "function kart()")
        let outside = DiffSection.build(from: GitService.parseDiff("@@ -9,3 +9,3 @@ function kart() {\n   x()\n-  a()\n+  b()\n function sonraki() {"))
        #expect(outside[0].title == "function kart()")
    }

    @Test func yanYanaSatirlarEslesir() {
        let rows = DiffSection.build(from: GitService.parseDiff("@@ -1,3 +1,4 @@\n a\n-b\n+c\n+d\n e"))[0].rows
        let pairs = DiffSection.pairs(rows)
        #expect(pairs.map { $0.left?.text } == ["a", "b", nil, "e"])
        #expect(pairs.map { $0.right?.text } == ["a", "c", "d", "e"])
        #expect(Set(pairs.map(\.id)).count == pairs.count)
    }

    @Test func benzemeyenSatirlardaVurguOlmaz() throws {
        #expect(DiffSection.changedParts("    alfa()", "    tamamen başka bir şey") == nil)
        #expect(DiffSection.changedParts("aynı", "aynı") == nil)
        let part = try #require(DiffSection.changedParts("  köşe: 8px;", "  köşe: 14px;"))
        #expect(String(Array("  köşe: 8px;")[part.old]) == "8" && String(Array("  köşe: 14px;")[part.new]) == "14")
    }

    @Test func durumKodlariSozcugeCevrilir() {
        let codes = ["M": "Değişti", "MM": "Değişti", "??": "Yeni", "A": "Yeni", "AM": "Yeni", "D": "Silindi", "R": "Taşındı", "RM": "Taşındı", "UU": "Conflict", "AA": "Conflict"]
        for (code, title) in codes { #expect(ChangedFile(path: "a", status: code).change.title == title, "\(code)") }
        #expect(GitService.parseNameStatus("R100\0eski.txt\0yeni.txt\0M\0b.txt\0")
            == [ChangedFile(path: "yeni.txt", status: "R", oldPath: "eski.txt"), ChangedFile(path: "b.txt", status: "M")])
    }
}

/// Gerçek git ile geçici depolarda dal kapsamı.
struct BranchScopeTests {
    private func git(_ arguments: String..., in path: String) async {
        let output = await GitService.run(arguments, in: path)
        #expect(output.ok, "git \(arguments.joined(separator: " ")): \(output.stderr)")
    }

    private func write(_ text: String, _ name: String, in path: String) throws {
        try text.write(toFile: path + "/" + name, atomically: true, encoding: .utf8)
    }

    private func makeRepository() async throws -> String {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-dal-\(UUID().uuidString)/depo")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let path = root.resolvingSymlinksInPath().path(percentEncoded: false)
        await git("init", "-b", "main", in: path)
        await git("config", "user.name", "Deneme", in: path)
        await git("config", "user.email", "deneme@example.invalid", in: path)
        await git("config", "commit.gpgsign", "false", in: path)
        try write("bir\niki\nüç\ndört\nbeş\n", "a.txt", in: path)
        try write("taşınacak dosya\nikinci satır\nüçüncü satır\n", "eski.txt", in: path)
        try await GitService.commitAll(message: "ilk", in: path)
        return path
    }

    @Test @MainActor func dalKapsamiCommitEdilenleriDeGosterir() async throws {
        let path = try await makeRepository()
        await git("switch", "-c", "ozellik", in: path)
        try write("bir\niki\nüç\ndört\nBEŞ\n", "a.txt", in: path)
        await git("mv", "eski.txt", "yeni.txt", in: path)
        try await GitService.commitAll(message: "dalda", in: path)
        // Ana dal ilerlese de oradaki değişiklik bu dalın farkına karışmaz.
        await git("switch", "main", in: path)
        try write("ana\n", "ana.txt", in: path)
        try await GitService.commitAll(message: "ana", in: path)
        await git("switch", "ozellik", in: path)
        try write("x\ny\n", "[id].txt", in: path)

        let model = ChangesModel()
        await model.refresh(directory: path)
        #expect(model.scope == .uncommitted)
        #expect(model.changeSet.files == [ChangedFile(path: "[id].txt", status: "??", added: 2, removed: 0)])
        #expect(model.base?.name == "main" && model.base?.isUnpushed == false)
        #expect(model.branchCount == 3)

        await model.refresh(directory: path, scope: .branch)
        #expect(model.scope == .branch)
        #expect(model.changeSet.files.map(\.path) == ["[id].txt", "a.txt", "yeni.txt"])
        #expect(model.changeSet.files.last?.oldPath == "eski.txt")
        // Commit düğmeleri kapsamdan bağımsız olarak commit edilmemişlere bakar.
        #expect(model.uncommitted.map(\.path) == ["[id].txt"])

        let base = try #require(model.base)
        let changed = await GitService.diff(of: model.changeSet.files[1], since: base.commit, in: path)
        #expect(changed.filter { $0.kind == .added }.map(\.text) == ["BEŞ"])
        // Yalnızca taşınan dosya baştan sona yeni görünmez.
        #expect(await GitService.diff(of: model.changeSet.files[2], since: base.commit, in: path).isEmpty)
    }

    @Test @MainActor func anaDaldaGonderilmeyenlerGosterilir() async throws {
        let path = try await makeRepository()
        #expect(await GitService.branchBase(in: path) == nil)
        // Karşılaştırma noktası yokken dal kapsamı istenirse commit edilmemişlere dönülür.
        let model = ChangesModel()
        await model.refresh(directory: path, scope: .branch)
        #expect(model.scope == .uncommitted)

        let remote = URL(filePath: path).deletingLastPathComponent().appending(path: "uzak.git").path(percentEncoded: false)
        await git("init", "--bare", "-b", "main", remote, in: path)
        await git("remote", "add", "origin", remote, in: path)
        await git("push", "-u", "origin", "main", in: path)
        try write("gönderilmedi\n", "c.txt", in: path)
        try await GitService.commitAll(message: "yerel", in: path)
        await model.refresh(directory: path, scope: .branch)
        #expect(model.base?.name == "origin/main" && model.base?.isUnpushed == true)
        #expect(model.changeSet.files.map(\.path) == ["c.txt"])

        // Yerel ana dal eskiyken uzaktakinden açılan dalda en yakın ayrılma noktası seçilir.
        await git("push", in: path)
        await git("switch", "-c", "yeni-dal", in: path)
        await git("branch", "-f", "main", "HEAD~1", in: path)
        await model.refresh(directory: path, scope: .branch)
        #expect(model.scope == .branch && model.changeSet.files.isEmpty)
    }

    /// Git alanından checkout yapılınca açık duran Değişiklikler paneli eski dalı göstermeyi sürdürüyordu.
    @Test @MainActor func gitAlanindakiIslemPaneliEskitir() async throws {
        let path = try await makeRepository()
        await git("branch", "ozellik", in: path)
        try write("değişti\n", "a.txt", in: path)
        try write("yeni\n", "b.txt", in: path)
        let model = ChangesModel(), history = HistoryModel()
        #expect(await !model.isStale())
        await model.refresh(directory: path)
        await history.load(directory: path)
        #expect(model.changeSet.branch == "main" && model.changeSet.files.map(\.path) == ["a.txt", "b.txt"])
        model.selectedPath = "b.txt"
        // Kendi okuması ve elle düzenleme paneli yeniletmez.
        #expect(await !model.isStale())
        try write("yeniden değişti\n", "a.txt", in: path)
        #expect(await !model.isStale())

        await history.switchBranch(to: try #require(history.refs.first { $0.name == "ozellik" }))
        #expect(await model.isStale())
        await model.refresh(directory: path)
        #expect(model.changeSet.branch == "ozellik" && model.selectedPath == "b.txt")
        #expect(await !model.isStale())

        // "Geri almayı geri al" yalnızca HEAD değişince düşer; stash onu düşürmez.
        let head = model.stamp?.head
        await history.saveStash(message: "", includeUntracked: true)
        #expect(await model.isStale())
        await model.refresh(directory: path)
        #expect(model.changeSet.files.isEmpty && model.stamp?.head == head)
        // Uygulanan stash listede durur; yalnızca dosyalar değişir.
        await history.applyStash(try #require(history.stashes.first), pop: false)
        #expect(await model.isStale())
        await model.refresh(directory: path)
        #expect(model.changeSet.files.map(\.path) == ["a.txt", "b.txt"])

        #expect(await history.commit(["a.txt", "b.txt"], message: "dalda"))
        #expect(await model.isStale())
        await model.refresh(directory: path)
        #expect(model.changeSet.files.isEmpty && model.branchCount == 2 && model.stamp?.head != head)
        await history.switchBranch(to: try #require(history.refs.first { $0.name == "main" }))
        await model.refresh(directory: path)
        await history.merge(try #require(history.refs.first { $0.name == "ozellik" }))
        #expect(await model.isStale())
        #expect(await model.isStale(), "yenilenene kadar eski sayılır")
    }

    @Test @MainActor func pushVeCakismaCozmekPaneliEskitir() async throws {
        let path = try await makeRepository()
        let remote = URL(filePath: path).deletingLastPathComponent().appending(path: "uzak.git").path(percentEncoded: false)
        await git("init", "--bare", "-b", "main", remote, in: path)
        await git("remote", "add", "origin", remote, in: path)
        await git("push", "-u", "origin", "main", in: path)
        await git("switch", "-c", "ozellik", in: path)
        try write("dal\n", "a.txt", in: path)
        try await GitService.commitAll(message: "dalda", in: path)
        await git("switch", "main", in: path)
        try write("ana\n", "a.txt", in: path)
        try await GitService.commitAll(message: "ana", in: path)

        let model = ChangesModel(), history = HistoryModel()
        await model.refresh(directory: path, scope: .branch)
        await history.load(directory: path)
        #expect(model.changeSet.files.map(\.path) == ["a.txt"])
        await history.center.push(try await GitService.pushPlan(for: "main", in: path), tags: nil, in: path)
        #expect(await model.isStale())
        await model.refresh(directory: path, scope: .branch)
        #expect(model.changeSet.files.isEmpty)

        await history.merge(try #require(history.refs.first { $0.name == "ozellik" }))
        #expect(await model.isStale())
        await model.refresh(directory: path)
        #expect(model.changeSet.files.map(\.change) == [.conflicted])
        await history.resolve("a.txt", taking: .theirs)
        #expect(await model.isStale())
        await model.refresh(directory: path)
        #expect(model.changeSet.files.map(\.change) == [.modified])
    }

    /// Alt depoda ve ayrı çalışma kopyasında da kendi deposuna bakar; depo olmayan klasör hiç eskimez.
    @Test @MainActor func damgaKlasorunKendiDeposundanOkunur() async throws {
        let path = try await makeRepository()
        let copy = URL(filePath: path).deletingLastPathComponent().appending(path: "kopya").path(percentEncoded: false)
        await git("worktree", "add", "-b", "kopya", copy, in: path)
        let main = await GitService.stamp(in: path), other = await GitService.stamp(in: copy)
        #expect(!main.head.isEmpty && !main.index.isEmpty && !other.index.isEmpty && main.head != other.head)
        await git("switch", "-c", "baska", in: copy)
        #expect(await GitService.stamp(in: path) == main)
        #expect(await GitService.stamp(in: copy).head != other.head)

        let empty = FileManager.default.temporaryDirectory.appending(path: "kokpit-bos-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: true)
        #expect(await GitService.stamp(in: empty.path(percentEncoded: false)) == RepoStamp())
        #expect(RepoStamp(status: "# branch.oid abc\n# branch.head main\n# branch.ab +1 -0\n1 .M N... a.txt\n", index: "x")
            == RepoStamp(status: "# branch.oid abc\n# branch.head main\n# branch.ab +1 -0\n", index: "x"))
    }

    @Test func yaziliDaldanBaskasinaCommitEdilmez() async throws {
        let path = try await makeRepository()
        try await GitService.requireBranch("main", in: path)
        await git("switch", "-c", "ozellik", in: path)
        await #expect(throws: GitFailure.self) { try await GitService.requireBranch("main", in: path) }
        await git("switch", "--detach", in: path)
        await #expect(throws: GitFailure.self) { try await GitService.requireBranch("ozellik", in: path) }
        try await GitService.requireBranch(nil, in: path)
    }

    @Test func gizlenenSatirlarVeDamgalarOkunur() async throws {
        let path = try await makeRepository()
        #expect(await GitService.content(of: "a.txt", tree: nil, in: path) == ["bir", "iki", "üç", "dört", "beş"])
        try write("değişti\n", "a.txt", in: path)
        #expect(await GitService.content(of: "a.txt", tree: "HEAD", in: path)?.count == 5)
        #expect(await GitService.content(of: "yok.txt", tree: nil, in: path) == nil)
        let file = ChangedFile(path: "a.txt", status: "M")
        let before = await GitService.stamps(of: [file], in: path)
        try write("yeniden değişti\n", "a.txt", in: path)
        #expect(await GitService.stamps(of: [file], in: path) != before)
        try Data([0, 1, 2]).write(to: URL(filePath: path + "/ikili.bin"))
        #expect(await GitService.countingUntracked([ChangedFile(path: "ikili.bin", status: "??")], in: path)[0].added == nil)
    }

    @Test @MainActor func incelendiIsaretiDosyaDegisinceDuser() {
        let marks = ReviewMarks()
        marks.set("a", stamp: "1")
        #expect(marks.contains("a", stamp: "1") && !marks.contains("a", stamp: "2") && !marks.contains("b", stamp: "1"))
        marks.set("a", stamp: nil)
        #expect(!marks.contains("a", stamp: "1"))
    }
}
