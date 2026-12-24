import AppKit
import Foundation
import Testing
@testable import Kokpit

/// Testlerin kullandığı geçici klasör.
private struct Folder {
    let url: URL

    init() throws {
        url = FileManager.default.temporaryDirectory.resolvingSymlinksInPath().appending(path: "kokpit-files-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    var path: String { url.path(percentEncoded: false) }
    func path(_ name: String) -> String { url.appending(path: name).path(percentEncoded: false) }

    @discardableResult
    func write(_ name: String, _ data: Data) throws -> String {
        let file = url.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file)
        return file.path(percentEncoded: false)
    }

    @discardableResult
    func write(_ name: String, _ text: String) throws -> String { try write(name, Data(text.utf8)) }
    func read(_ name: String) throws -> String { try String(contentsOf: url.appending(path: name), encoding: .utf8) }

    @discardableResult
    func git(_ arguments: String...) async -> Bool {
        await GitService.run(["-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "commit.gpgsign=false"] + arguments, in: path).ok
    }
}

@Suite("Dosya okuma ve kaydetme")
struct TextFileTests {
    private func load(_ path: String) throws -> LoadedText {
        guard case .text(let loaded) = TextFile.load(path) else { throw CocoaError(.fileReadUnknown) }
        return loaded
    }

    @Test func kodlamaVeSatirSonuKorunur() throws {
        let folder = try Folder()
        let text = "bir ş\r\niki ğ\r\n"
        let samples: [(Data, TextFormat.Encoding)] = [
            (Data(text.utf8), .utf8), (Data([0xEF, 0xBB, 0xBF]) + Data(text.utf8), .utf8BOM),
            (Data([0xFF, 0xFE]) + text.data(using: .utf16LittleEndian)!, .utf16LE), (Data([0xFE, 0xFF]) + text.data(using: .utf16BigEndian)!, .utf16BE),
            (text.data(using: .windowsCP1254)!, .windows1254),
        ]
        for (data, encoding) in samples {
            let path = try folder.write("a.txt", data)
            let loaded = try load(path)
            #expect(loaded.format.encoding == encoding)
            #expect(loaded.format.lineEnding == .crlf)
            #expect(LineHunk.lines(loaded.text) == ["bir ş", "iki ğ", ""])
            _ = try TextFile.save(loaded.text, format: loaded.format, to: path, expected: loaded.digest)
            // Değişmeyen dosya bayt bayt aynı kalır.
            #expect(try Data(contentsOf: URL(filePath: path)) == data)
        }
    }

    @Test func yapistirilanWindowsSatirSonuIkilenmez() {
        #expect(TextFile.encode("a\r\nb\n", TextFormat(encoding: .utf8, lineEnding: .crlf)) == Data("a\r\nb\r\n".utf8))
    }

    @Test func disaridaDegisenDosyaEzilmez() throws {
        let folder = try Folder()
        let path = try folder.write("a.txt", "bir\n")
        let loaded = try load(path)
        try folder.write("a.txt", "başkası\n")
        #expect(throws: TextFileError.changedOnDisk) { try TextFile.save("benim\n", format: loaded.format, to: path, expected: loaded.digest) }
        #expect(try folder.read("a.txt") == "başkası\n")
        try FileManager.default.removeItem(atPath: path)
        #expect(throws: TextFileError.missing) { try TextFile.save("benim\n", format: loaded.format, to: path, expected: loaded.digest) }
        #expect(!FileManager.default.fileExists(atPath: path))
        _ = try TextFile.save("benim\n", format: loaded.format, to: path, expected: nil)
        #expect(try folder.read("a.txt") == "benim\n")
    }

    @Test func izinlerVeSembolikBaglantiKorunur() throws {
        let folder = try Folder()
        let path = try folder.write("calis.sh", "echo 1\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path)
        let link = folder.path("kisayol.sh")
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: "calis.sh")
        let loaded = try load(link)
        _ = try TextFile.save("echo 2\n", format: loaded.format, to: link, expected: loaded.digest)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link) == "calis.sh")
        #expect(try folder.read("calis.sh") == "echo 2\n")
        #expect((try FileManager.default.attributesOfItem(atPath: path)[.posixPermissions] as? NSNumber)?.intValue == 0o755)
        // Geçici dosya geride kalmaz.
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["calis.sh", "kisayol.sh"])
    }

    @Test func kodlamayaSigmayanKarakterDosyayiBozmaz() throws {
        let folder = try Folder()
        let data = "ş\n".data(using: .windowsCP1254)!
        let path = try folder.write("a.txt", data)
        let loaded = try load(path)
        #expect(throws: TextFileError.notEncodable(.windows1254)) { try TextFile.save("漢\n", format: loaded.format, to: path, expected: loaded.digest) }
        #expect(try Data(contentsOf: URL(filePath: path)) == data)
    }

    @Test func buyukIkiliVeEksikDosya() throws {
        let folder = try Folder()
        let big = try folder.write("b.log", String(repeating: "satır ş\n", count: 100))
        guard case .text(let cut) = TextFile.load(big, limit: 101) else { Issue.record("metin bekleniyordu"); return }
        #expect(cut.isTruncated && cut.text.utf8.count <= 101 && !cut.text.contains("\u{FFFD}"))
        #expect(TextFile.load(try folder.write("x.bin", Data([0, 1, 2, 0, 255]))) == .binary(size: 5))
        #expect(TextFile.load(folder.path("yok.txt")) == .missing)
        guard case .text(let empty) = TextFile.load(try folder.write("bos.txt", "")) else { Issue.record("boş dosya metindir"); return }
        #expect(empty.text.isEmpty)
    }
}

@Suite("Kod yapısı")
struct CodeStructureTests {
    @Test func satirHaritasiRastgeleDuzenlemedeDogruKalir() {
        var generator = SystemRandomNumberGenerator()
        let text = NSMutableString(string: "a\nbb\r\nccc\rd\n")
        var map = LineMap(text)
        let pieces = ["", "\n", "\r\n", "\r", "x", "yy\nz", "\n\n"]
        for _ in 0..<3_000 {
            let start = Int.random(in: 0...text.length, using: &generator), length = Int.random(in: 0...min(4, text.length - start), using: &generator)
            let piece = pieces.randomElement(using: &generator)!
            text.replaceCharacters(in: NSRange(location: start, length: length), with: piece)
            let size = (piece as NSString).length
            map.edit(NSRange(location: start, length: size), delta: size - length, in: text)
            guard map == LineMap(text) else {
                Issue.record("harita ayrıştı: \(String(reflecting: text)) \(map.starts) \(LineMap(text).starts)")
                return
            }
        }
    }

    @Test func katlamaGirintiyeBakar() {
        let text = "func a() {\n    if b {\n        c\n\n    }\n}\nson" as NSString
        let map = LineMap(text)
        #expect(CodeFolding.isFoldable(0, in: map, text) && CodeFolding.isFoldable(1, in: map, text))
        #expect(!CodeFolding.isFoldable(2, in: map, text) && !CodeFolding.isFoldable(6, in: map, text))
        #expect(CodeFolding.region(from: 6, in: map, text) == nil)
        #expect(CodeFolding.region(from: 0, in: map, text)?.contains(3) == true)
        #expect(CodeFolding.region(from: 0, in: map, text)?.contains(6) == false)
    }

    @Test func degisenSatirlar() {
        let old = ["a", "b", "c", "d", "e"]
        #expect(LineHunk.between(old, old).isEmpty)
        let hunks = LineHunk.between(old, ["a", "B", "c", "x", "d"])
        #expect(hunks.map(\.kind) == [.modified, .added, .removed])
        #expect(hunks.first?.new == 1..<2 && hunks.last?.old == 4..<5)
        // Rastgele değişiklikte parçalar uygulanınca yeni metin çıkar.
        for _ in 0..<300 {
            let from = (0..<Int.random(in: 0...12)).map { _ in ["a", "b", "c", ""].randomElement()! }
            let to = (0..<Int.random(in: 0...12)).map { _ in ["a", "b", "c", ""].randomElement()! }
            var built = from
            for hunk in LineHunk.between(from, to).reversed() { built.replaceSubrange(hunk.old, with: to[hunk.new]) }
            #expect(built == to)
        }
    }

    @Test func bellektekiFarkSatirNumaralariniTutar() {
        let old = (1...20).map { "satır \($0)" }
        var new = old
        new[9] = "yeni"
        let page = DiffPage.between(old, new, path: "a.txt")
        #expect(page.sections.count == 1)
        let rows = page.sections.first?.rows ?? []
        #expect(rows.first { $0.kind == .removed }?.old == 10 && rows.first { $0.kind == .added }?.new == 10)
        #expect(rows.count == 8)
        #expect(DiffPage.between([], ["a"], path: "a").sections.first?.rows.first?.new == 1)
    }

    @Test func anahatTurVeIslevleriBulur() {
        let swift = CodeOutline.entries(of: "struct A {\n    // func yok()\n    func b() {}\n}\nenum C {}\n", language: "swift")
        #expect(swift.map(\.title).count == 3)
        #expect(swift.map(\.line) == [0, 2, 4])
        #expect(swift.map(\.level) == [0, 1, 0])
        #expect(CodeOutline.entries(of: "class A:\n    def b(self):\n        pass\n", language: "python").map(\.line) == [0, 1])
        #expect(CodeOutline.entries(of: "a", language: nil).isEmpty)
    }
}

@Suite("Dil tanıma ve satır satır renklendirme")
struct CodeGrammarTests {
    private func kinds(_ text: String, _ language: String) -> [(String, SyntaxHighlighter.Kind)] {
        SyntaxHighlighter.tokens(text, language: language).map { ($0.text, $0.kind) }
    }

    @Test func dilDosyaAdindanBulunur() {
        let names = ["a.swift": "swift", "a.kt": "kotlin", "A.TSX": "tsx", "Dockerfile": "dockerfile", "Makefile": "make", "a.md": "markdown", "a.py": "python", "a.yml": "yaml"]
        for (name, id) in names { #expect(CodeLanguage.of(file: name)?.id == id, "\(name)") }
        #expect(CodeLanguage.of(file: "a.bilinmeyen") == nil)
        #expect(CodeLanguage.all.count >= 40)
        #expect(Set(CodeLanguage.all.map(\.id)).count == CodeLanguage.all.count)
    }

    @Test func cokSatirliDurumTasinir() {
        for (text, language, kind) in [("/* a\nb */ x", "swift", SyntaxHighlighter.Kind.comment), ("\"\"\"\nlet a\n\"\"\"", "python", .string), ("`a\nb`", "js", .string), ("<!-- a\nb -->", "html", .comment)] {
            #expect(kinds(text, language).first?.1 == kind, "\(language)")
        }
        // Ham dizgi içindeki tırnak yorumu başlatmaz.
        #expect(!kinds("let a = \"// değil\"", "swift").contains { $0.1 == .comment })
    }

    /// Hiçbir dil hiçbir girdide metni bozmaz, takılmaz ve aralık taşırmaz.
    @Test func herDilHerMetniAynenKorur() {
        let samples = ["", "\"", "'", "`", "/*", "<!--", "<script>let a = '</script>", "```swift\nlet a\n", "\"\"\"", "#{", "${", "\\", "<<EOF\na\nEOF\n", "ş👩‍👩‍👧 \"é\" /* 漢 */", "r#\"a\"#", "@\"a\"\"b\"", "---\na: b\n---\n# x"]
        for language in CodeLanguage.all {
            for sample in samples + [samples.joined(separator: "\n")] {
                #expect(SyntaxHighlighter.tokens(sample, language: language.id).map(\.text).joined() == sample, "\(language.id)")
            }
        }
    }
}

@Suite("Proje dosyaları")
struct ProjectFilesTests {
    @Test func hizliAcmaSorgusuVeSirasi() {
        #expect(FileFinder.Query("a.swift:42").line == 42)
        #expect(FileFinder.Query("a.swift:42").text == "a.swift")
        #expect(FileFinder.Query(":7").line == 7)
        #expect(FileFinder.Query("a:b").line == nil)
        let paths = ["src/other/long_store_name.swift", "Model/Store.swift", "README.md", "src/IÇERİK.md"]
        #expect(FileFinder.rank("store", in: paths).first?.path == "Model/Store.swift")
        #expect(FileFinder.rank("mdst", in: paths).contains { $0.path == "Model/Store.swift" })
        #expect(FileFinder.rank("icerik", in: paths).first?.path == "src/IÇERİK.md")
        #expect(FileFinder.rank("zzz", in: paths).isEmpty)
    }

    @Test func agacGitKlasorunuGizler() throws {
        let folder = try Folder()
        try folder.write(".git/config", "")
        try folder.write(".env", "")
        try folder.write("src/a.txt", "")
        try folder.write("b.txt", "")
        #expect(FileTree.rows(root: folder.path, expanded: []).map(\.name) == ["src", ".env", "b.txt"])
        #expect(FileTree.rows(root: folder.path, expanded: [folder.path("src")]).map(\.name) == ["src", "a.txt", ".env", "b.txt"])
        #expect(FileTree.ancestors(of: folder.path("src/x/a.txt"), in: folder.path).count == 2)
    }

    @Test func gitDurumuVeArama() async throws {
        let folder = try Folder()
        try #require(await folder.git("init", "-q"))
        try folder.write(".gitignore", "cikti/\n")
        try folder.write("src/a b.txt", "bir\r\nARANAN şu\r\n")
        await folder.git("add", ".")
        await folder.git("commit", "-qm", "ilk")
        try folder.write("src/a b.txt", "bir\r\nARANAN bu\r\n")
        try folder.write("yeni ş.txt", "aranan\n")
        try folder.write("cikti/x.txt", "aranan\n")
        let status = await FileStatus.read(folder.path)
        #expect(status.marks[folder.path("src/a b.txt")] == .modified)
        #expect(status.marks[folder.path("yeni ş.txt")] == .added)
        #expect(status.changedFolders.contains(folder.path("src")))
        #expect(status.isIgnored(folder.path("cikti/x.txt")) && !status.isIgnored(folder.path("src/a b.txt")))

        // Sembolik bağlantıyla ya da alt klasöründen açılan depoda da yollar ağaçtakilerle aynıdır.
        let link = folder.path + "-kisa"
        try FileManager.default.createSymbolicLink(atPath: link, withDestinationPath: folder.path)
        defer { try? FileManager.default.removeItem(atPath: link) }
        #expect(await FileStatus.read(link).marks[link + "/src/a b.txt"] == .modified)
        #expect(await FileStatus.read(link + "/src").marks[link + "/src/a b.txt"] == .modified)

        let found = await ProjectSearch.run("aranan", options: .init(), in: folder.path)
        #expect(Set(found.files.map(\.path)) == ["src/a b.txt", "yeni ş.txt"])
        #expect(found.files.first { $0.path == "src/a b.txt" }?.hits.first?.line == 2)
        #expect(found.files.first { $0.path == "src/a b.txt" }?.hits.first?.text == "ARANAN bu")
        #expect(await ProjectSearch.run("aranan", options: .init(matchesCase: true), in: folder.path).files.map(\.path) == ["yeni ş.txt"])
        #expect(await ProjectSearch.run("(", options: .init(isRegex: true), in: folder.path).error != nil)
        // Tireyle başlayan sorgu git seçeneği sanılmaz.
        #expect(await ProjectSearch.run("--help", options: .init(), in: folder.path).error == nil)
        let files = await FileFinder.files(in: folder.path)
        #expect(Set(files) == [".gitignore", "src/a b.txt", "yeni ş.txt"])
    }

    @Test func depoOlmayanKlasordeDeAranir() async throws {
        let folder = try Folder()
        try folder.write("a.txt", "aranan\n")
        #expect(await FileFinder.files(in: folder.path) == ["a.txt"])
        #expect(await ProjectSearch.run("aranan", options: .init(), in: folder.path).files.map(\.path) == ["a.txt"])
    }

    @Test func metindeAramaVeDegistirme() {
        #expect(TextSearch.ranges(of: "A", in: "aAa", options: .init())?.count == 3)
        #expect(TextSearch.ranges(of: "A", in: "aAa", options: .init(matchesCase: true))?.count == 1)
        #expect(TextSearch.ranges(of: "(", in: "a", options: .init(isRegex: true)) == nil)
        let options = ProjectSearch.Options(isRegex: true)
        let range = TextSearch.ranges(of: "(\\w+)=(\\w+)", in: "ad=deger", options: options)?.first
        #expect(range.map { TextSearch.replacement(for: $0, in: "ad=deger", query: "(\\w+)=(\\w+)", with: "$2=$1", options: options) } == "deger=ad")
        // Düz aramada $1 olduğu gibi yazılır.
        #expect(TextSearch.replacement(for: NSRange(location: 0, length: 1), in: "a", query: "a", with: "$1", options: .init()) == "$1")
    }
}

@MainActor
@Suite("Kod editörü")
struct CodeEditorTests {
    private func editor(_ text: String, _ language: String = "swift") -> CodeEditor {
        let editor = CodeEditor(language: CodeLanguage.named(language), isHighlighted: true)
        editor.load(text)
        return editor
    }

    @Test func girintiYorumVeGeriAlma() {
        let editor = editor("func a() {\n    b\n}\n")
        editor.select(NSRange(location: 15, length: 0))
        editor.toggleComment()
        #expect(editor.text == "func a() {\n    // b\n}\n")
        editor.toggleComment()
        #expect(editor.text == "func a() {\n    b\n}\n")
        editor.select(NSRange(location: 10, length: 0))
        editor.insertNewline()
        #expect(editor.text.hasPrefix("func a() {\n    \n"))
        editor.textView.undoManager?.undo()
        #expect(editor.text.hasPrefix("func a() {\n"))
    }

    @Test func secimGirintilenir() {
        let editor = editor("a\nb\nc")
        editor.select(NSRange(location: 0, length: 3))
        editor.shift(right: true)
        #expect(editor.text == "    a\n    b\nc")
        editor.shift(right: false)
        #expect(editor.text == "a\nb\nc")
    }

    @Test func katlananSatirGizlenirVeGidinceAcilir() {
        let editor = editor("func a() {\n    b\n    c\n}\nd\n")
        editor.toggleFold(0)
        #expect(editor.isFolded(0) && editor.isHidden(1) && !editor.isHidden(4))
        // Katlamak metni değiştirmez.
        #expect(editor.text == "func a() {\n    b\n    c\n}\nd\n")
        editor.go(toLine: 2)
        #expect(!editor.isHidden(1))
        #expect(editor.position.line == 2)
        editor.foldAll()
        editor.unfoldAll()
        #expect(editor.folds.isEmpty)
    }

    @Test func diskYenilemesiImleciKorur() {
        let editor = editor("bir\niki\nüç\n")
        editor.select(NSRange(location: 8, length: 0))
        editor.replaceAll(with: "başa\nbir\niki\nüç\n", undoable: false)
        #expect(editor.position.line == 4)
        #expect(editor.text == "başa\nbir\niki\nüç\n")
    }

    @Test func eskiHaleDondurme() {
        let old = ["a", "b", "c"]
        for new in [["a", "X", "c"], ["a", "c"], ["a", "b", "y", "c"], ["b", "c"], ["a", "b"], ["a", "b", "c", "d"]] {
            let editor = editor(new.joined(separator: "\n") + "\n")
            for hunk in LineHunk.between(old, new).reversed() { editor.revert(hunk, to: Array(old[hunk.old])) }
            #expect(editor.text == old.joined(separator: "\n") + "\n", "\(new)")
        }
    }
}

@MainActor
@Suite("Açık dosya")
struct FileDocumentTests {
    private func open(_ path: String, _ folder: Folder, isOutside: Bool = false) async -> FileDocument {
        let document = FileDocument(path: path, isOutside: isOutside, drafts: folder.url.appending(path: "taslak"))
        document.draftDelay = .zero
        await document.load()
        return document
    }

    private func type(_ text: String, in document: FileDocument) { document.editor?.edit(NSRange(location: 0, length: 0), text) }

    @Test func duzenlemeKaydedilir() async throws {
        let folder = try Folder()
        let document = await open(try folder.write("a.txt", "bir\n"), folder)
        #expect(document.phase == .text && !document.isDirty)
        type("x", in: document)
        #expect(document.isDirty)
        #expect(try folder.read("a.txt") == "bir\n")
        #expect(document.save())
        #expect(!document.isDirty)
        #expect(try folder.read("a.txt") == "xbir\n")
    }

    @Test func temizDosyaDiskiIzler() async throws {
        let folder = try Folder()
        let document = await open(try folder.write("a.txt", "bir\n"), folder)
        try folder.write("a.txt", "bir\niki\n")
        await document.checkDisk()
        #expect(document.text == "bir\niki\n" && !document.isDirty && document.disk == .same)
    }

    @Test func cakismadaHicbirSeyKendiligindenYazilmaz() async throws {
        let folder = try Folder()
        let document = await open(try folder.write("a.txt", "bir\n"), folder)
        type("benim ", in: document)
        try folder.write("a.txt", "claude yazdı\n")
        // Henüz denetlenmeden ⌘S: disk yine de korunur.
        #expect(!document.save())
        guard case .changed(let theirs) = document.disk else { Issue.record("çakışma bekleniyordu"); return }
        #expect(theirs.text == "claude yazdı\n")
        #expect(document.text == "benim bir\n")
        #expect(!document.save())
        #expect(try folder.read("a.txt") == "claude yazdı\n")
        // Uyarı beklerken dosya bir kez daha değişti: görülmeyen hâl ezilmez.
        try folder.write("a.txt", "bir daha yazdı\n")
        #expect(!document.keepMine())
        #expect(try folder.read("a.txt") == "bir daha yazdı\n")
        #expect(document.keepMine())
        #expect(try folder.read("a.txt") == "benim bir\n")
        #expect(document.disk == .same && !document.isDirty)
    }

    @Test func disktekiHalAlinincaGeriAlinabilir() async throws {
        let folder = try Folder()
        let document = await open(try folder.write("a.txt", "bir\n"), folder)
        // Uygulamada her olay kendi geri alma adımıdır; testte olay olmadığı için adımlar elle ayrılır.
        let undo = try #require(document.editor?.textView.undoManager)
        undo.groupsByEvent = false
        undo.beginUndoGrouping()
        type("benim ", in: document)
        undo.endUndoGrouping()
        try folder.write("a.txt", "öteki\n")
        await document.checkDisk()
        undo.beginUndoGrouping()
        document.takeTheirs()
        undo.endUndoGrouping()
        #expect(document.text == "öteki\n" && !document.isDirty)
        undo.undo()
        #expect(document.text == "benim bir\n")
        #expect(document.isDirty)
        #expect(document.save())
        #expect(try folder.read("a.txt") == "benim bir\n")
    }

    @Test func silinenDosyaninMetniDurur() async throws {
        let folder = try Folder()
        let path = try folder.write("a.txt", "bir\n")
        let document = await open(path, folder)
        try FileManager.default.removeItem(atPath: path)
        await document.checkDisk()
        #expect(document.disk == .same)
        await document.checkDisk()
        #expect(document.disk == .deleted && document.text == "bir\n")
        #expect(document.save())
        #expect(try folder.read("a.txt") == "bir\n")
        #expect(document.disk == .same)
    }

    @Test func taslakYenidenAcilistaGelir() async throws {
        let folder = try Folder()
        let path = try folder.write("a.txt", "bir\n")
        // Uygulama kapanıp açılmış gibi: önceki belge bellekten çıkar.
        var document: FileDocument? = await open(path, folder)
        type("taslak ", in: try #require(document))
        document?.flushDraft()
        document = nil
        #expect(try folder.read("a.txt") == "bir\n")
        document = await open(path, folder)
        #expect(document?.text == "taslak bir\n" && document?.isDirty == true && document?.disk == .same)

        // Kapalıyken dosya değiştiyse çakışma gösterilir.
        document = nil
        try folder.write("a.txt", "değişti\n")
        document = await open(path, folder)
        #expect(document?.text == "taslak bir\n")
        guard case .changed = document?.disk else { Issue.record("çakışma bekleniyordu"); return }

        document?.discard()
        document = nil
        document = await open(path, folder)
        #expect(document?.text == "değişti\n" && document?.isDirty == false)
    }

    @Test func projeDisiDosyaSaltOkunurAcilir() async throws {
        let folder = try Folder()
        let document = await open(try folder.write("a.txt", "bir\n"), folder, isOutside: true)
        #expect(document.readOnly == .outside && document.editor?.isEditable == false && !document.save())
        document.allowEditing()
        type("x", in: document)
        #expect(document.save())
        #expect(try folder.read("a.txt") == "xbir\n")
    }

    @Test func tumunuDegistirTekAdimdaGeriAlinir() async throws {
        let folder = try Folder()
        let document = await open(try folder.write("a.txt", "a b a b a\n"), folder)
        document.openFind(replacing: true)
        document.find.query = "a"
        document.find.replacement = "ccc"
        document.search()
        #expect(document.find.count == 3)
        document.replaceEvery()
        #expect(document.text == "ccc b ccc b ccc\n")
        document.editor?.textView.undoManager?.undo()
        #expect(document.text == "a b a b a\n")
        document.find.query = "b"
        document.search()
        let first = document.find.current
        document.findNext()
        #expect(document.find.current != first)
        document.findNext()
        #expect(document.find.current == first)
    }

    @Test func secimIstemeYoluVeSatirlariylaYazilir() async throws {
        let folder = try Folder()
        let document = await open(try folder.write("a.swift", "bir\n```\nüç\n"), folder)
        #expect(document.prompt(for: "a.swift") == nil)
        document.editor?.select(NSRange(location: 0, length: 7))
        #expect(document.prompt(for: "src/a.swift") == "`src/a.swift` satır 1–2:\n````swift\nbir\n```\n````\n")
    }

    @Test func degisenSatirlarSonCommittenGelir() async throws {
        let folder = try Folder()
        try #require(await folder.git("init", "-q"))
        let path = try folder.write("a.txt", "bir\niki\n")
        await folder.git("add", ".")
        await folder.git("commit", "-qm", "ilk")
        try folder.write("a.txt", "bir\nİKİ\n")
        let document = await open(path, folder)
        await document.loadBase()
        for _ in 0..<100 where document.hunks.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        let hunk = try #require(document.hunks.first)
        #expect(document.oldLines(of: hunk) == ["iki"])
        document.revert(hunk)
        #expect(document.text == "bir\niki\n")
    }
}

@MainActor
@Suite("Dosyalar paneli")
struct FilesModelTests {
    private func model(_ folder: Folder, open: [String] = [], active: String? = nil, persist: @escaping ([String], String?) -> Void = { _, _ in }) -> FilesModel {
        FilesModel(projectID: UUID(), root: folder.path, open: open, active: active, drafts: folder.url.appending(path: "taslak"), persist: persist)
    }

    @Test func geciciSekmeYerineGecer() throws {
        let folder = try Folder()
        let paths = try ["a.txt", "b.txt", "c.txt"].map { try folder.write($0, "x\n") }
        var saved: [String] = []
        let model = model(folder) { open, _ in saved = open }
        model.open(paths[0], temporary: true)
        model.open(paths[1], temporary: true)
        #expect(model.documents.map(\.name) == ["b.txt"])
        #expect(saved.isEmpty)
        let kept = try #require(model.active)
        model.keep(kept)
        model.open(paths[2], temporary: true)
        #expect(model.documents.map(\.name) == ["b.txt", "c.txt"])
        #expect(saved == [paths[1]])
        model.close(kept)
        #expect(model.active?.name == "c.txt")
        // Aynı dosya ikinci kez açılmaz.
        model.open(folder.path + "/./c.txt")
        #expect(model.documents.count == 1 && model.active?.isTemporary == false)
    }

    @Test func kaydedilmemisSekmeSorulmadanKapanmaz() async throws {
        let folder = try Folder()
        let model = model(folder)
        let document = model.open(try folder.write("a.txt", "x\n"), temporary: true)
        for _ in 0..<100 where document.phase == .loading { try await Task.sleep(for: .milliseconds(20)) }
        document.editor?.edit(NSRange(location: 0, length: 0), "y")
        #expect(!document.isTemporary)
        model.requestClose(document)
        #expect(model.pendingClose === document && model.documents.count == 1)
    }

    @Test func projeDisiVeAyniAdliDosyalar() throws {
        let folder = try Folder(), other = try Folder()
        let model = model(folder)
        let inside = model.open(try folder.write("src/a.txt", "x"))
        let outside = model.open(try other.write("a.txt", "x"))
        #expect(model.title(of: inside) == "a.txt · src")
        #expect(model.displayPath(inside.path) == "src/a.txt")
        #expect(model.displayPath(outside.path) != "a.txt")
    }

    @Test func uzunDosyadakiOdakPaneldedir() {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 400), styleMask: .borderless, backing: .buffered, defer: true)
        let anchor = NSView(frame: NSRect(x: 400, y: 0, width: 400, height: 400))
        let scroll = NSScrollView(frame: anchor.frame), other = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 400))
        let long = NSView(frame: NSRect(x: 0, y: 0, width: 5_000, height: 90_000))
        scroll.documentView = long
        for view in [anchor, scroll, other] { window.contentView?.addSubview(view) }
        #expect(FilesHub.isInside(long, anchor))
        #expect(!FilesHub.isInside(other, anchor))
    }

    @Test func sembolikBaglantiyleAcilanProjeDosyasiIceridedir() throws {
        let folder = try Folder()
        try folder.write("asil/src/a.txt", "x")
        try FileManager.default.createSymbolicLink(atPath: folder.path("kisa"), withDestinationPath: "asil")
        let model = FilesModel(projectID: UUID(), root: folder.path("kisa") + "/", drafts: folder.url.appending(path: "taslak"))
        let document = model.open(folder.path("asil/src/a.txt"))
        #expect(model.displayPath(document.path) == "src/a.txt")
        model.open(folder.path("kisa/src/a.txt"))
        #expect(model.documents.count == 1)
        // Geçici klasörün iki yazılışı da aynı projedir.
        let temporary = FilesModel(projectID: UUID(), root: "/private/tmp/kokpit-yok", drafts: folder.url)
        #expect(temporary.displayPath(temporary.open("/tmp/kokpit-yok/a.txt").path) == "a.txt")
    }

    @Test func acikDosyalarCalismaAlaninaYazilir() throws {
        let folder = try Folder()
        let path = try folder.write("a.txt", "x")
        let file = folder.url.appending(path: "workspace/workspace.json")
        let store = WorkspaceStore(fileURL: file)
        let id = store.addProject(at: folder.url)
        let hub = FilesHub()
        hub.drafts = folder.url.appending(path: "taslak")
        hub.open(path, line: 1, in: try #require(store.projects.first), store: store)
        #expect(store.projects.first?.openFiles == [path])
        let reopened = WorkspaceStore(fileURL: file)
        #expect(reopened.projects.first?.id == id && reopened.projects.first?.openFiles == [path] && reopened.projects.first?.activeFile == path)
        let again = FilesHub()
        again.drafts = hub.drafts
        #expect(again.model(for: try #require(reopened.projects.first), store: reopened).active?.path == path)
    }

    @Test func claudeDosyayiGosterir() throws {
        let folder = try Folder()
        try folder.write("src/a.txt", "bir\niki\n")
        let store = WorkspaceStore(fileURL: folder.url.appending(path: "workspace/workspace.json"))
        _ = store.addProject(at: folder.url)
        let hub = FilesHub(), project = try #require(store.projects.first)
        hub.drafts = folder.url.appending(path: "taslak")
        let shown = hub.showFile(["path": "src/a.txt", "line": 2], directory: folder.path, in: project, store: store)
        // Dosyanın içeriği yanıtta yoktur.
        #expect(!String(describing: shown).contains("iki"))
        #expect(hub.existing(for: project.id)?.active?.name == "a.txt")
        for arguments in [[:], ["path": "yok.txt"]] as [[String: Any]] {
            guard case .failure = hub.showFile(arguments, directory: folder.path, in: project, store: store) else { Issue.record("hata bekleniyordu"); return }
        }
    }

    @Test func eskiAyarVeProjelerOkunur() throws {
        let old = try JSONDecoder().decode(Preferences.self, from: Data(#"{"editor":"system"}"#.utf8))
        #expect(old.opensFilesInPanel && !old.wrapsFileLines)
        var changed = old
        changed.opensFilesInPanel = false
        changed.wrapsFileLines = true
        let reread = try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(changed))
        #expect(!reread.opensFilesInPanel && reread.wrapsFileLines)
        #expect(SideTab(rawValue: "files") == .files && SideTab.choices.contains(.files))
    }
}

@Suite("Markdown önizleme")
struct MarkdownPageTests {
    @Test func basliklarSatirlariylaAnahatOlur() {
        let page = MarkdownPage("---\nad: x\n---\n# Bir\n\nmetin\n\n```\n# kod\n```\n\n## İki `kod`\nAlt\n===\n\nSon\n---\n")
        #expect(page.outline.map(\.title) == ["Bir", "İki kod", "Son"] || page.outline.map(\.title) == ["Bir", "İki kod", "Alt", "Son"])
        #expect(page.outline.first?.line == 3 && page.outline.last?.line == 15)
        #expect(page.items.first?.content == .frontMatter("ad: x"))
        #expect(page.section(at: 8)?.title == "Bir")
        #expect(page.entry(for: "bir")?.line == 3)
        #expect(MarkdownPage.slug("İlk çalıştırma!").hasSuffix("çalıştırma"))
    }

    @Test func gorsellerVeHtml() {
        let page = MarkdownPage("<p align=\"center\">\n<img src=\"a.png\" alt=\"Logo\">\n</p>\n\n[![CI](https://example.com/ci.svg)](https://example.com) metin `![x](y)` <br> son\n\n<!-- gizli\nyorum -->\n")
        let pictures = page.items.flatMap { item -> [MarkdownPage.Picture] in if case .pictures(let found) = item.content { found } else { [] } }
        #expect(pictures == [.init(alt: "Logo", source: "a.png"), .init(alt: "CI", source: "https://example.com/ci.svg", link: "https://example.com")])
        let text = page.items.compactMap { item -> String? in if case .block(.paragraph(let text)) = item.content { text } else { nil } }.joined()
        #expect(text.contains("`![x](y)`") && !text.contains("<") && !text.contains("gizli"))
    }

    @Test func sohbetAyristiricisiDegismez() {
        let text = "a\nb\n\n- x\n- y\n\n| a | b |\n|---|---|\n| 1 | 2 |\n\n> alıntı\n\n---\nson"
        #expect(Markdown.locate(text).map(\.block) == Markdown.parse(text))
        #expect(Markdown.locate(text).map(\.line) == [0, 3, 6, 10, 12, 13])
    }
}
