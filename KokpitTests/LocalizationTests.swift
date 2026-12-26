import Foundation
import Testing
@testable import Kokpit

/// Arayüzün kaynağı Türkçedir, İngilizcesi `Localizable.xcstrings` içindedir. Buradaki testler, çevirisi olmayan bir metin
/// eklenince kırılır: önce `./Scripts/sync-strings.py` ile katalog güncellenir, sonra İngilizcesi yazılır.
struct LocalizationTests {
    private static let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()

    // MARK: Katalog

    private struct Catalog: Decodable {
        struct Unit: Decodable { var state: String, value: String }
        struct Plural: Decodable { var stringUnit: Unit }
        struct Variations: Decodable { var plural: [String: Plural] }
        struct Substitution: Decodable { var argNum: Int?, formatSpecifier: String, variations: Variations }
        struct Text: Decodable { var stringUnit: Unit?, variations: Variations?, substitutions: [String: Substitution]? }
        struct Entry: Decodable { var extractionState: String?, shouldTranslate: Bool?, localizations: [String: Text]? }
        var sourceLanguage: String
        var strings: [String: Entry]

        static func load() throws -> Catalog {
            try JSONDecoder().decode(Self.self, from: Data(contentsOf: root.appending(path: "Kokpit/Localizable.xcstrings")))
        }
    }

    /// Biçim belirteçleri, sıra numarasıyla: "%2$@ · %1$lld" ile "%lld · %@" aynı argümanları ister.
    private static func arguments(_ text: String) -> Set<String> {
        var next = 0
        var found: Set<String> = []
        for match in text.matches(of: /%(?:(\d+)\$)?(%|@|l*[dfu]|\.\d+f)/) where match.2 != "%" {
            if match.1 == nil { next += 1 }
            found.insert("\(match.1.map(String.init) ?? "\(next)")\(match.2)")
        }
        return found
    }

    /// Çevirinin bütün biçimleri (çoğullar dahil) ve kullandığı argümanlar.
    private static func variants(_ text: Catalog.Text) -> [(unit: Catalog.Unit, arguments: Set<String>)] {
        if let plural = text.variations?.plural { return plural.values.map { ($0.stringUnit, arguments($0.stringUnit.value)) } }
        guard let unit = text.stringUnit else { return [] }
        let replaced = (text.substitutions ?? [:]).map { "\($0.value.argNum ?? 1)\($0.value.formatSpecifier)" }
        let parts = (text.substitutions ?? [:]).values.flatMap { $0.variations.plural.values.map(\.stringUnit) }
        return [(unit, arguments(unit.value).union(replaced))] + parts.map { ($0, arguments(unit.value).union(replaced)) }
    }

    @Test func herMetninTurkcesiVeIngilizcesiVar() throws {
        let catalog = try Catalog.load()
        #expect(catalog.sourceLanguage == "tr")
        #expect(catalog.strings.count > 1500)
        for (key, entry) in catalog.strings where entry.shouldTranslate != false {
            let turkish = try #require(entry.localizations?["tr"].map(Self.variants)?.first, "Türkçesi yok: \(key)")
            // Türkçe metin kodda yazandır; katalogda ayrıca değiştirilmez. Yalnızca adlandırılmış anahtarların değeri ayrıdır.
            if key.contains(/[ A-ZÇĞİÖŞÜçğıöşü%]/) {
                #expect(turkish.unit.value.replacing(/%\d+\$/, with: "%") == key)
            }
            let english = entry.localizations?["en"].map(Self.variants) ?? []
            #expect(!english.isEmpty, "İngilizcesi yok: \(key)")
            for variant in english {
                #expect(variant.unit.state == "translated" && !variant.unit.value.isEmpty, "İngilizcesi yok: \(key)")
                // Tekil biçim sayıyı yazmayabilir; fazladan ya da türü yanlış argüman ise uygulamayı çökertir.
                #expect(variant.arguments.isSubset(of: turkish.arguments), "Argümanlar uyuşmuyor: \(key)")
            }
            #expect(english.contains { $0.arguments == turkish.arguments }, "Argüman eksik: \(key)")
        }
    }

    // MARK: Kod

    /// Derleyicinin bir kaynak dosyada bulduğu çevrilebilir metinler.
    private struct Extracted: Decodable {
        struct Location: Decodable, Hashable { var startingLine: Int, startingColumn: Int }
        struct Item: Decodable { var key: String, location: Location? }
        var source: String?
        var tables: [String: [Item]]?
    }

    /// Bu derlemenin metin listeleri. Silinmiş kaynak dosyaların listeleri derleme klasöründe kalabilir; onlar atlanır.
    private static func extracted() throws -> [String: [Extracted.Item]] {
        let build = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Intermediates.noindex/Kokpit.build/Debug/Kokpit.build/Objects-normal")
        var result: [String: [Extracted.Item]] = [:]
        for case let file as URL in FileManager.default.enumerator(at: build, includingPropertiesForKeys: nil) ?? .init()
        where file.pathExtension == "stringsdata" {
            let list = try JSONDecoder().decode(Extracted.self, from: Data(contentsOf: file))
            guard let source = list.source, FileManager.default.fileExists(atPath: source) else { continue }
            result[URL(filePath: source).resolvingSymlinksInPath().path, default: []] += list.tables?["Localizable"] ?? []
        }
        return result
    }

    @Test func koddakiMetinlerKatalogda() throws {
        let catalog = try Catalog.load()
        let extracted = try Self.extracted()
        #expect(extracted.count > 50, "Derleyicinin metin listeleri bulunamadı")
        let missing = Set(extracted.values.joined().map(\.key)).subtracting(catalog.strings.keys)
        #expect(missing.isEmpty, "Katalogda olmayan metinler; ./Scripts/sync-strings.py çalıştır: \(missing.sorted())")
    }

    /// Bilerek Türkçe kalanlar: Claude'a dönen araç sonuçları, telefona giden iletiler, günlük ve tanı kayıtları.
    private static let turkishOnlyFiles: Set = ["BrowserTools.swift", "PageScript.swift", "DeviceTools.swift", "RemoteSocket.swift", "SuggestionReader.swift"]
    private static var turkishOnlyLine: Regex<AnyRegexOutput> { Regex(#/
        \.(debug|info|error)\(                              # günlük
        | \.(failure|failed|timedOut|text)\b | console\.append\( | takenOver | let\ message\ = | consoleScript  # araç sonuçları
        | \b(send|refuse)\( | \breason:                     # telefona gidenler
        | \bdefaultValue: | replacingOccurrences | case\ "ı" | hasSuffix | "proje: | "Varsayılan",\ "Default"   # metin değil
        | fatalError\( | debugDescription | case\ \.turkish:
        /#) }

    private static func words(in text: String) -> Set<String> {
        Set(text.lowercased().matches(of: /\p{L}{4,}/).map { String($0.output) })
    }

    private static func turkishWords() throws -> Set<String> {
        var turkish: Set<String> = [], english: Set<String> = []
        for text in try Catalog.load().strings.values.compactMap(\.localizations) {
            for unit in text["tr"].map(variants) ?? [] { turkish.formUnion(words(in: unit.unit.value)) }
            for unit in text["en"].map(variants) ?? [] { english.formUnion(words(in: unit.unit.value)) }
        }
        return turkish.subtracting(english)
    }

    /// `String` olarak yazılıp yerelleştirilmesi unutulan metin İngilizce arayüzde Türkçe görünür. Derleyici onu listeye
    /// koymadığı için burada bütün metinler taranır: Türkçe harf taşıyanlar ve Türkçe harf taşımasa da kataloğun yalnızca
    /// Türkçesinde geçen bir sözcüğü içerenler ("Kapat"). Tek küçük harfli sözcükler kod içi kimlik sayılır.
    @Test func yerellestirilmemisTurkceMetinYok() throws {
        let extracted = try Self.extracted()
        let vocabulary = try Self.turkishWords()
        func looksTurkish(_ text: String) -> Bool {
            if text.contains(/[çğıöşüÇĞİÖŞÜ]/) { return true }
            return text.contains(/[ A-Z]/) && !Self.words(in: text).isDisjoint(with: vocabulary)
        }
        #expect(looksTurkish("Kapat") && looksTurkish("main silinemez: ") && !looksTurkish("Close"))
        var checked = 0
        for folder in ["Kokpit", "Shared"] {
            let files = FileManager.default.enumerator(at: Self.root.appending(path: folder), includingPropertiesForKeys: nil)
            for case let file as URL in files ?? .init() where file.pathExtension == "swift" {
                guard !Self.turkishOnlyFiles.contains(file.lastPathComponent) else { continue }
                let source = try String(contentsOf: file, encoding: .utf8)
                let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
                let known = Set((extracted[file.resolvingSymlinksInPath().path] ?? []).compactMap(\.location))
                for literal in SwiftLiterals.scan(source) where looksTurkish(literal.text) {
                    checked += 1
                    guard !known.contains(.init(startingLine: literal.line, startingColumn: literal.column)), !lines[literal.line - 1].contains(Self.turkishOnlyLine) else { continue }
                    Issue.record("Yerelleştirilmemiş metin: \(file.lastPathComponent):\(literal.line) \(literal.text)")
                }
            }
        }
        #expect(checked > 1000)
    }

    @Test func metinTarayicisi() {
        let source = ##"""
        let a = "bir" // "yorum"
        /* "yorum /* iç */ hâlâ" */ let b = "iki \(x ? "üç" : f(")")) dört"
        let c = """
            beş
            """, d = #"altı "\#(y)" \n"#
        """##
        let found = SwiftLiterals.scan(source)
        #expect(found.map(\.line) == [1, 2, 2, 2, 3, 5])
        #expect(found.map(\.text) == ["bir", "iki  dört", "üç", ")", "\n    beş\n    ", #"altı "" \n"#])
        #expect(found[1].column == 40)
    }

    // MARK: Dil seçimi

    @Test func turkceOlmayanSistemIngilizceAcar() {
        #expect(Bundle.main.developmentLocalization == "en")
        #expect(Set(Bundle.main.localizations).isSuperset(of: ["tr", "en"]))
        func opened(_ languages: String...) -> String { AppLanguage.system.resolved(systemLanguages: languages) }
        #expect(opened("tr-TR", "en-US") == "tr")
        #expect(opened("en-GB") == "en")
        #expect(opened("de-DE") == "en")
        #expect(opened("ja-JP", "zh-Hans") == "en")
        #expect(opened() == "en")
        #expect(AppLanguage.turkish.resolved(systemLanguages: ["en"]) == "tr")
        #expect(AppLanguage.english.resolved(systemLanguages: ["tr"]) == "en")
    }

    @Test func dilSecimiSaklanir() throws {
        let name = "kokpit-dil-" + UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        func chosen() -> AppLanguage { AppLanguage.chosen(in: defaults.persistentDomain(forName: name)) }
        #expect(chosen() == .system)
        AppLanguage.english.save(to: defaults)
        #expect(chosen() == .english)
        AppLanguage.turkish.save(to: defaults)
        #expect(chosen() == .turkish)
        AppLanguage.system.save(to: defaults)
        #expect(chosen() == .system)
        // Sistem Ayarları › Dil ve Bölge › Uygulamalar'dan yapılan seçim bölgeyi de yazar.
        #expect(AppLanguage.chosen(in: ["AppleLanguages": ["tr-TR"]]) == .turkish)
        #expect(AppLanguage.chosen(in: ["AppleLanguages": ["en-TR", "tr-TR"]]) == .english)
    }

    @Test func tarihBicimiDiliIzler() {
        #expect(AppLanguage.locale(language: "tr", region: .unitedStates).identifier == "tr")
        let english = AppLanguage.locale(language: "en", region: Locale.Region("TR"))
        #expect(english.language.languageCode == .english)
        #expect(english.region?.identifier == "TR")
    }

    // MARK: Dilden bağımsız kalanlar

    @Test func ingilizceCogullar() {
        func files(_ count: Int) -> String { String("\("main") · \(count) dosya", in: .english) }
        #expect(files(1) == "main · 1 file")
        #expect(files(2) == "main · 2 files")
    }

    /// iPhone uygulaması yalnızca Türkçedir; Mac İngilizceyken de Türkçe metin alır.
    @Test func telefonaGidenMetinTurkceKalir() {
        #expect(String("Ayarlar", in: .english) == "Settings")
        #expect(String.forPhone("Ayarlar") == "Ayarlar")
        #expect(String.forPhone("\("main") · \(1200) dosya") == "main · 1.200 dosya")
    }

    /// Saklanan çıktı, arayüz başka dildeyken yazılmış olabilir.
    @MainActor @Test func oncekiOturumCizgisiIkiDildeTaninir() {
        #expect(TerminalPane.isScrollbackMarker("── output of the previous session (read-only) ──"))
        #expect(TerminalPane.isScrollbackMarker("── önceki oturumun çıktısı (salt okunur) ──"))
        #expect(!TerminalPane.isScrollbackMarker("ls -la"))
    }

    /// Adı değiştirilmemiş varsayılan hesap arayüzün dilini izler; kullanıcının verdiği ad değişmez.
    @MainActor @Test func varsayilanHesabinAdiDiliIzler() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "dil-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let name = String(localized: "Varsayılan")
        for (saved, shown) in [("Default", name), ("Varsayılan", name), ("İş", "İş")] {
            let file = folder.appending(path: UUID().uuidString + "/workspace.json")
            let store = WorkspaceStore(fileURL: file)
            store.updateAccount(store.account(nil).id, name: saved)
            #expect(WorkspaceStore(fileURL: file).account(nil).name == shown)
        }
    }
}

/// Swift kaynağındaki metin sabitleri. Yorumlar atlanır, `\( … )` içindeki kod metne katılmaz ama içindeki sabitler ayrıca bulunur.
private struct SwiftLiterals {
    /// `column`: derleyicininki gibi 1'den başlar ve UTF-8 bayt sayar.
    struct Literal { var line: Int, column: Int, text: String }

    static func scan(_ source: String) -> [Literal] {
        var scanner = SwiftLiterals(source: Array(source))
        scanner.code(nested: false)
        return scanner.found.sorted { ($0.line, $0.column) < ($1.line, $1.column) }
    }

    private let source: [Character]
    private var index = 0
    private var line = 1
    private var column = 1
    private var found: [Literal] = []

    private init(source: [Character]) { self.source = source }

    private func starts(with text: String) -> Bool { source[index...].starts(with: text) }

    private mutating func advance(_ count: Int = 1) {
        for _ in 0..<count where index < source.count {
            if source[index] == "\n" { (line, column) = (line + 1, 1) } else { column += source[index].utf8.count }
            index += 1
        }
    }

    /// `nested`: `\(` ile girilen kod; eşleşen `)` ile biter.
    private mutating func code(nested: Bool) {
        var depth = 0
        while index < source.count {
            let character = source[index]
            if starts(with: "//") {
                while index < source.count, source[index] != "\n" { advance() }
            } else if starts(with: "/*") {
                comment()
            } else if character == "\"" || character == "#" {
                let hashes = source[index...].prefix { $0 == "#" }.count
                if index + hashes < source.count, source[index + hashes] == "\"" { literal(hashes: hashes) } else { advance(max(hashes, 1)) }
            } else {
                if nested, character == "(" { depth += 1 }
                if nested, character == ")" {
                    if depth == 0 { return advance() }
                    depth -= 1
                }
                advance()
            }
        }
    }

    private mutating func comment() {
        var depth = 0
        repeat {
            if starts(with: "/*") { depth += 1; advance(2) } else if starts(with: "*/") { depth -= 1; advance(2) } else { advance() }
        } while depth > 0 && index < source.count
    }

    private mutating func literal(hashes: Int) {
        let start = (line: line, column: column)
        let pounds = String(repeating: "#", count: hashes)
        advance(hashes)
        let quote = starts(with: "\"\"\"") ? "\"\"\"" : "\""
        advance(quote.count)
        var text = ""
        while index < source.count, !starts(with: quote + pounds) {
            if starts(with: "\\" + pounds + "(") {
                advance(hashes + 2)
                code(nested: true)
            } else if starts(with: "\\" + pounds) {
                text += String(source[index..<min(index + hashes + 2, source.count)])
                advance(hashes + 2)
            } else {
                text.append(source[index])
                advance()
            }
        }
        advance(quote.count + hashes)
        found.append(Literal(line: start.line, column: start.column, text: text))
    }
}
