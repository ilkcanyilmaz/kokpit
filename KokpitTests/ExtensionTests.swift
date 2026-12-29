import Foundation
import Testing
@testable import Kokpit

/// Eklentiler: tanım dosyası, protokol iletileri, ayar dosyası ve gerçek bir eklenti programıyla konuşma.
@MainActor
struct ExtensionTests {
    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "kokpit-ext-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func write(_ text: String, to url: URL, executable: Bool = false) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        if executable { try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path) }
    }

    /// Koşul sağlanana kadar bekler; süre dolarsa `false`.
    private func eventually(_ seconds: Double = 5, _ condition: () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(20))
        }
        return condition()
    }

    /// Kokpit'in selamını hata çıktısına yazan, her eylemi dosyaya kaydedip durumunu güncelleyen eklenti.
    private static let echoScript = """
        #!/bin/sh
        read hello
        echo "$hello" >&2
        echo '{"type":"status","text":"hazır","tone":"ok","symbol":"checkmark.circle"}'
        echo '{"type":"panel","sections":[{"title":"Klasörler","rows":[{"id":"a","title":"A","actions":[{"id":"scan","title":"Tara"}]}]}]}'
        echo '{"type":"commands","commands":[{"id":"scan","title":"Tara"}]}'
        echo 'bu satır JSON değil'
        while read line; do
          echo "$line" >> "$KOKPIT_EXTENSION_DIR/actions"
          echo '{"type":"status","text":"aldım","tone":"busy"}'
        done
        """

    // MARK: Protokol

    @Test func iletilerCozulur() throws {
        let status = ExtensionMessage.decode(Data(#"{"type":"status","text":"Eşit","symbol":"checkmark","tone":"ok","help":"ipucu"}"#.utf8))
        #expect(status == .status(ExtensionStatus(text: "Eşit", symbol: "checkmark", tone: .ok, help: "ipucu")))
        // Bilinmeyen renk anlamı nötr sayılır; boş metin göstergeyi gizler.
        #expect(ExtensionMessage.decode(Data(#"{"type":"status","text":"","tone":"mor"}"#.utf8)) == .status(ExtensionStatus()))

        let panel = ExtensionMessage.decode(Data("""
            {"type":"panel","sections":[{"title":"Cihazlar","footer":"not","rows":[{"title":"Mac","subtitle":"bağlı","tone":"ok","copy":"KIMLIK",
            "actions":[{"id":"remove","title":"Kaldır","destructive":true,"confirm":"Emin misin?"}]}],
            "actions":[{"id":"add","title":"Ekle…","form":{"title":"Cihaz ekle","fields":[{"id":"id","label":"Kimlik"},
            {"id":"path","label":"Klasör","kind":"folder","optional":true},{"id":"x","label":"X","kind":"renk"}]}}]}]}
            """.utf8))
        guard case .panel(let decoded) = panel else {
            Issue.record("panel çözülmedi")
            return
        }
        let section = try #require(decoded.sections.first)
        #expect(section.id == "Cihazlar")
        #expect(section.footer == "not")
        let row = try #require(section.rows.first)
        #expect(row.id == "Mac")
        #expect(row.copy == "KIMLIK")
        #expect(row.actions == [ExtensionAction(id: "remove", title: "Kaldır", destructive: true, confirm: "Emin misin?")])
        let form = try #require(section.actions.first?.form)
        #expect(form.fields.map(\.kind) == [.text, .folder, .text])
        #expect(form.fields.map(\.optional) == [false, true, false])

        #expect(ExtensionMessage.decode(Data(#"{"type":"commands","commands":[{"id":"scan"}]}"#.utf8)) == .commands([ExtensionAction(id: "scan", title: "scan")]))
        #expect(ExtensionMessage.decode(Data(#"{"type":"notify","title":"Çakışma","body":"a.txt"}"#.utf8)) == .notify(title: "Çakışma", body: "a.txt"))
        #expect(ExtensionMessage.decode(Data(#"{"type":"notify","body":"başlıksız"}"#.utf8)) == nil)
        #expect(ExtensionMessage.decode(Data(#"{"type":"gelecek","x":1}"#.utf8)) == .unknown("gelecek"))
        #expect(ExtensionMessage.decode(Data("[1,2]".utf8)) == nil)
        #expect(ExtensionMessage.decode(Data("düz metin".utf8)) == nil)
    }

    @Test func kokpitIletileriTekSatirJSON() throws {
        let hello = ExtensionRequest.hello(version: "1.2", language: "tr").line
        #expect(hello.last == 0x0A)
        let object = try #require(JSONSerialization.jsonObject(with: hello) as? [String: Any])
        #expect(object["type"] as? String == "hello")
        #expect(object["protocol"] as? Int == ExtensionProtocol.version)
        #expect(object["language"] as? String == "tr")

        let action = ExtensionRequest.action(id: "add", row: "r1", values: ["path": "/tmp/a b"]).line
        #expect(String(decoding: action, as: UTF8.self) == #"{"action":"add","row":"r1","type":"action","values":{"path":"/tmp/a b"}}"# + "\n")
        #expect(String(decoding: ExtensionRequest.action(id: "scan", row: nil, values: nil).line, as: UTF8.self) == #"{"action":"scan","type":"action"}"# + "\n")
    }

    @Test func satirlarParcaParcaGelir() {
        var buffer = LineBuffer(limit: 8)
        #expect(buffer.append(Data("ab".utf8)).isEmpty)
        #expect(buffer.append(Data("c\r\nde\n\n".utf8)) == [Data("abc".utf8), Data("de".utf8)])
        // Sınırı aşan satır, satır sonu gelene kadar atılır; sonraki satır etkilenmez.
        #expect(buffer.append(Data("0123456789".utf8)).isEmpty)
        #expect(buffer.append(Data("uzun\nkısa".utf8)).isEmpty)
        #expect(buffer.append(Data("\n".utf8)) == [Data("kısa".utf8)])
    }

    // MARK: Tanım dosyası

    @Test func tanimDosyasiOkunur() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        try write(#"{"name":"Örnek","description":"açıklama","symbol":"star","run":["./bin/ornek","--kokpit"]}"#, to: root.appending(path: "ornek/extension.json"))
        try write(#"{"id":"ornek","run":["/bin/cat"]}"#, to: root.appending(path: "ikinci/extension.json"))
        try write(#"{"id":"kötü id","run":["x"]}"#, to: root.appending(path: "kotu/extension.json"))
        try write(#"{"name":"programsız"}"#, to: root.appending(path: "programsiz/extension.json"))
        try write("{", to: root.appending(path: "bozuk/extension.json"))
        try FileManager.default.createDirectory(at: root.appending(path: "bos"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appending(path: ".gizli"), withIntermediateDirectories: true)
        try write("", to: root.appending(path: "dosya.txt"))

        let found = InstalledExtension.discover(in: root)
        #expect(found.map(\.folder) == ["bos", "bozuk", "ikinci", "kotu", "ornek", "programsiz"])
        #expect(found.map(\.problem) == [.missing, .unreadable, nil, .badID("kötü id"), .duplicate("ornek"), .noProgram])
        let manifest = try #require(found[2].manifest)
        #expect(manifest.id == "ornek")
        #expect(manifest.name == "ornek")
        #expect(found[4].manifest == nil)

        let named = try ExtensionManifest.load(from: root.appending(path: "ornek")).get()
        #expect(named.id == "ornek")
        #expect(named.name == "Örnek")
        #expect(named.symbol == "star")
        #expect(named.run == ["./bin/ornek", "--kokpit"])
    }

    @Test func programYoluCozulur() {
        let directory = URL(filePath: "/x/eklenti")
        let home = URL(filePath: "/Users/biri")
        func resolved(_ program: String) -> String? {
            ExtensionManifest(id: "e", name: "e", run: [program], directory: directory)
                .executable(searchPath: ["/yok", "/opt/homebrew/bin"], home: home) { $0 == "/opt/homebrew/bin/aracim" }?.path
        }
        #expect(resolved("/usr/local/bin/arac") == "/usr/local/bin/arac")
        #expect(resolved("~/bin/arac") == "/Users/biri/bin/arac")
        #expect(resolved("./bin/arac") == "/x/eklenti/bin/arac")
        #expect(resolved("bin/../arac") == "/x/eklenti/arac")
        #expect(resolved("aracim") == "/opt/homebrew/bin/aracim")
        #expect(resolved("bilinmeyen") == nil)

        let path = ExtensionManifest.searchPath(from: ["PATH": "/a:/usr/bin::/a"])
        #expect(path == ["/a", "/usr/bin", "/opt/homebrew/bin", "/usr/local/bin", "/bin"])
        let environment = ExtensionRunner.processEnvironment(for: ExtensionManifest(id: "e", name: "e", run: ["x"], directory: directory),
                                                             base: ["CLAUDE_CONFIG_DIR": "/c", "KOKPIT_SESSION": "s", "HOME": "/h"])
        #expect(environment["CLAUDE_CONFIG_DIR"] == nil)
        #expect(environment["KOKPIT_SESSION"] == nil)
        #expect(environment["HOME"] == "/h")
        #expect(environment["KOKPIT_EXTENSION_ID"] == "e")
        #expect(environment["KOKPIT_EXTENSION_DIR"] == "/x/eklenti")
    }

    // MARK: Ayar dosyası

    @Test func acikEklentilerAyarDosyasinda() throws {
        #expect(Extensions.parse(nil).enabled.isEmpty)
        #expect(Extensions.parse(Data(#"{"extensions":{"enabled":["a","b"]}}"#.utf8)).enabled == ["a", "b"])
        #expect(Extensions.parse(Data(#"{"extensions":{"enabled":"a"}}"#.utf8)).problem != nil)
        #expect(Extensions.parse(Data("{".utf8)).broken)

        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let config = root.appending(path: "kokpit.json")
        try write(#"{"shortcuts":{"bindings":{"relaunch":"cmd+shift+p"}}}"#, to: config)
        let extensions = Extensions(directory: root.appending(path: "extensions"), configURL: config)
        extensions.reload()
        extensions.setEnabled(true, for: "ornek")
        extensions.setEnabled(true, for: "baska")
        extensions.setEnabled(false, for: "baska")
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: config)) as? [String: Any])
        #expect((object["extensions"] as? [String: Any])?["enabled"] as? [String] == ["ornek"])
        // Kısayollar yerinde kalır.
        #expect(((object["shortcuts"] as? [String: Any])?["bindings"] as? [String: Any])?["relaunch"] as? String == "cmd+shift+p")
        // Uygulama başlamadan (testte) program çalıştırılmaz.
        #expect(extensions.runners.isEmpty)

        // Bozuk dosyaya yazılmaz.
        try write("{ bozuk", to: config)
        extensions.setEnabled(true, for: "baska")
        #expect(try String(contentsOf: config, encoding: .utf8) == "{ bozuk")
        #expect(!extensions.problems.isEmpty)
    }

    // MARK: Program

    @Test func eklentiyleKonusulur() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "extensions/yanki")
        try write(Self.echoScript, to: folder.appending(path: "yanki.sh"), executable: true)
        try write(#"{"name":"Yankı","run":["./yanki.sh"]}"#, to: folder.appending(path: "extension.json"))
        let config = root.appending(path: "kokpit.json")
        try write(#"{"extensions":{"enabled":["yanki"]}}"#, to: config)

        let extensions = Extensions(directory: root.appending(path: "extensions"), configURL: config) {
            ExtensionRunner(manifest: $0, environment: ProcessInfo.processInfo.environment, appVersion: "9.9", language: "tr")
        }
        extensions.activate()
        defer { extensions.stopAll() }
        let runner = try #require(extensions.runners["yanki"])
        #expect(await eventually { runner.status?.text == "hazır" && !runner.commands.isEmpty && runner.panel != nil })
        #expect(runner.isRunning)
        #expect(extensions.active.map(\.id) == ["yanki"])
        #expect(runner.status?.tone == .ok)
        #expect(runner.panel?.sections.first?.rows.first?.actions.first?.id == "scan")
        #expect(runner.commands.map(\.id) == ["scan"])
        // Selam hata çıktısına yazıldı.
        #expect(await eventually { runner.log.contains { $0.contains(#""type":"hello""#) && $0.contains(#""version":"9.9""#) } })

        // Onaysız eylem doğrudan gider; onaylı eylem önce bekler.
        extensions.perform(ExtensionAction(id: "scan", title: "Tara"), row: "a", in: "yanki", origin: .main)
        let remove = ExtensionAction(id: "remove", title: "Kaldır", confirm: "Emin misin?")
        extensions.perform(remove, row: "b", in: "yanki", origin: .settings)
        let pending = try #require(extensions.pending)
        #expect(pending.origin == .settings)
        extensions.complete(pending, values: ["neden": "deneme"])
        #expect(extensions.pending == nil)
        #expect(await eventually { runner.status?.text == "aldım" })
        let actions = folder.appending(path: "actions")
        #expect(await eventually { ((try? String(contentsOf: actions, encoding: .utf8)) ?? "").split(separator: "\n").count == 2 })
        let lines = try String(contentsOf: actions, encoding: .utf8).split(separator: "\n").map(String.init)
        #expect(lines == [#"{"action":"scan","row":"a","type":"action"}"#, #"{"action":"remove","row":"b","type":"action","values":{"neden":"deneme"}}"#])

        // Kapatılınca girdisi kapanır, program kendisi çıkar.
        extensions.setEnabled(false, for: "yanki")
        #expect(extensions.runners.isEmpty)
        #expect(runner.status == nil)
        #expect(runner.state == .stopped)
    }

    @Test func kapananEklentiYenidenBaslar() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "dusen")
        // Her açılışta sayacı artırır, durum gönderir ve hemen çıkar.
        try write("""
            #!/bin/sh
            echo x >> "$KOKPIT_EXTENSION_DIR/starts"
            echo '{"type":"status","text":"bir an"}'
            echo 'hata: bir şey olmadı' >&2
            exit 3
            """, to: folder.appending(path: "dusen.sh"), executable: true)
        let runner = ExtensionRunner(manifest: ExtensionManifest(id: "dusen", name: "Düşen", run: ["./dusen.sh"], directory: folder))
        runner.start()
        defer { runner.stop(grace: .zero) }
        #expect(await eventually {
            if case .exited(let reason, _) = runner.state { reason.contains("3") } else { false }
        })
        #expect(runner.status == nil)
        #expect(await eventually { runner.log.contains("hata: bir şey olmadı") })
        // İlk bekleme bir saniye.
        let starts = folder.appending(path: "starts")
        #expect(await eventually(4) { ((try? String(contentsOf: starts, encoding: .utf8)) ?? "").count >= 4 })

        let missing = ExtensionRunner(manifest: ExtensionManifest(id: "yok", name: "Yok", run: ["./yok.sh"], directory: folder))
        missing.start()
        guard case .failed = missing.state else {
            Issue.record("olmayan program başlatılmış görünüyor: \(missing.state)")
            return
        }
    }

    // MARK: Kapanış ve kimlikler

    /// Kimliği boş ya da yinelenen öğeler de çizilir: her birine ayrı kimlik verilir, eklentiye dönen kimlik değişmez.
    @Test func kimliksizBolumlerDeListelenir() throws {
        let message = ExtensionMessage.decode(Data(##"{"type":"panel","sections":[{"rows":[{"id":"a","title":"A"},{"id":"a","title":"B"}]},{"rows":[{"id":"a","title":"C"}]},{"id":"#1","rows":[]}]}"##.utf8))
        guard case .panel(let panel) = message else {
            Issue.record("panel çözülmedi")
            return
        }
        let sections = panel.sections.listed
        #expect(sections.count == 3 && Set(sections.map(\.id)).count == 3)
        let rows = try #require(sections.first).item.rows.listed
        #expect(Set(rows.map(\.id)).count == 2)
        #expect(rows.map(\.item.id) == ["a", "a"] && rows.map(\.item.title) == ["A", "B"])
    }

    /// Girdisi kapanınca `kaydedildi` yazıp çıkan eklenti; açılırken ve çıkarken `olaylar`a satır ekler.
    private func savingExtension(in folder: URL, delay: String = "0", ignoresTerm: Bool = false) throws {
        try write("""
            #!/bin/sh
            cd "$KOKPIT_EXTENSION_DIR"
            \(ignoresTerm ? "trap '' TERM" : ":")
            echo basladi >> olaylar
            echo $$ > pid
            echo '{"type":"status","text":"hazır"}'
            while read line; do :; done
            \(ignoresTerm ? "while :; do sleep 0.1; done" : "sleep \(delay)")
            echo bitti >> olaylar
            """, to: folder.appending(path: "kaydeden.sh"), executable: true)
        try write(#"{"run":["./kaydeden.sh"]}"#, to: folder.appending(path: "extension.json"))
    }

    private func events(_ folder: URL) -> [String] {
        ((try? String(contentsOf: folder.appending(path: "olaylar"), encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
    }

    /// Kapatılıp hemen açılan eklentinin eski programı çıkmadan yenisi başlamaz.
    @Test func kapatilipAcilanEklentiTekKopyaCalisir() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "extensions/kaydeden")
        try savingExtension(in: folder, delay: "0.6")
        let extensions = Extensions(directory: root.appending(path: "extensions"), configURL: root.appending(path: "kokpit.json"))
        extensions.activate()
        defer { extensions.stopAll() }
        extensions.setEnabled(true, for: "kaydeden")
        #expect(await eventually { extensions.runners["kaydeden"]?.status?.text == "hazır" })
        extensions.setEnabled(false, for: "kaydeden")
        #expect(extensions.runners.isEmpty)
        extensions.setEnabled(true, for: "kaydeden")
        #expect(extensions.runners["kaydeden"] != nil)
        #expect(await eventually { events(folder).count == 3 })
        #expect(events(folder) == ["basladi", "bitti", "basladi"])
        #expect(await eventually { extensions.runners["kaydeden"]?.status?.text == "hazır" })
    }

    /// Kokpit'ten çıkarken eklenti girdisinin kapandığını görür ve kaydeder; hemen çıkıyorsa beklenmez.
    @Test func cikistaEklentiyeSureTaninir() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "extensions/kaydeden")
        try savingExtension(in: folder, delay: "0.3")
        try write(#"{"extensions":{"enabled":["kaydeden"]}}"#, to: root.appending(path: "kokpit.json"))
        let extensions = Extensions(directory: root.appending(path: "extensions"), configURL: root.appending(path: "kokpit.json"))
        extensions.activate()
        #expect(await eventually { extensions.runners["kaydeden"]?.status?.text == "hazır" })
        let start = ContinuousClock.now
        extensions.stopAll()
        #expect(events(folder) == ["basladi", "bitti"])
        #expect(ContinuousClock.now - start < .seconds(1.8))

        // SIGTERM'i yok sayan program Kokpit'ten sonra çalışmayı sürdürmez.
        let stubborn = root.appending(path: "inatci")
        try savingExtension(in: stubborn, ignoresTerm: true)
        let runner = ExtensionRunner(manifest: ExtensionManifest(id: "inatci", name: "İnatçı", run: ["./kaydeden.sh"], directory: stubborn))
        runner.start()
        #expect(await eventually { runner.status?.text == "hazır" })
        let text = try String(contentsOf: stubborn.appending(path: "pid"), encoding: .utf8)
        let pid = try #require(pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        ExtensionRunner.stopAndWait([runner], grace: .milliseconds(150), termination: .milliseconds(150))
        #expect(await eventually { kill(pid, 0) != 0 })
    }

    /// Terminal sekmesi gibi sonradan başlatılan bir program eklentinin girdisini açık tutmaz: kapatılan eklenti bunu görür.
    @Test func baskaProgramEklentininGirdisiniTutmaz() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appending(path: "kaydeden")
        try savingExtension(in: folder)
        let runner = ExtensionRunner(manifest: ExtensionManifest(id: "kaydeden", name: "Kaydeden", run: ["./kaydeden.sh"], directory: folder))
        runner.start()
        #expect(await eventually { runner.status?.text == "hazır" })
        // `Process`'in tersine, açık uçları `forkpty` gibi devralır.
        var other: pid_t = 0
        var arguments: [UnsafeMutablePointer<CChar>?] = [strdup("sleep"), strdup("20"), nil]
        defer { arguments.forEach { free($0) } }
        #expect(posix_spawn(&other, "/bin/sleep", nil, nil, &arguments, environ) == 0)
        defer {
            kill(other, SIGKILL)
            waitpid(other, nil, 0)
        }
        runner.stop()
        #expect(await eventually(1.5) { events(folder) == ["basladi", "bitti"] })
    }
}
