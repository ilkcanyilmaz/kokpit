import AppKit
import Foundation
import SwiftTerm
import SwiftUI
import Testing
@testable import Kokpit

/// Yavaşlık ölçümü, performans göstergesi ve terminali yavaşlatabilecek işler.
@Suite(.serialized)
struct PerformanceTests {
    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kokpit-performans-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @MainActor private func eventually(_ limit: Duration = .seconds(5), _ condition: () -> Bool) async throws -> Bool {
        let start = ContinuousClock.now
        while !condition() {
            if ContinuousClock.now - start > limit { return false }
            try await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    // MARK: Telefon kaydı

    @MainActor @Test func terminalCiktisiYalnizTelefonBagliykenDiskeYazilir() async throws {
        let folder = try temporaryFolder()
        let base = folder.appending(path: "tap").path(percentEncoded: false)
        let server = RemoteServer(store: WorkspaceStore(fileURL: folder.appending(path: "workspace.json")), usage: UsageMonitor(), token: "deneme")
        let tap = TerminalTap(base: base) { [weak server] id, data in
            DispatchQueue.main.async { MainActor.assumeIsolated { server?.output(id, data) } }
        }
        let capture = TerminalCapture(tap: tap, server: server, grace: .milliseconds(50))
        let id = UUID(), view = KokpitTerminalView(frame: NSRect(x: 0, y: 0, width: 600, height: 300))
        TerminalPane.views[id] = view
        defer {
            capture.stop()
            TerminalPane.views[id] = nil
            view.terminate()
            server.stop()
        }
        capture.viewCreated(id, view)
        view.startProcess(executable: "/bin/cat", args: [], environment: ["TERM=xterm-256color"])
        let screen = { String(decoding: view.getBufferAsData(), as: UTF8.self) }
        let replay = { String(decoding: server.replay(of: id), as: UTF8.self) }

        view.send(txt: "telefonsuz\n")
        #expect(try await eventually { screen().contains("telefonsuz") })
        #expect(!capture.isOn)
        #expect(!FileManager.default.fileExists(atPath: tap.directory(for: id)))

        // Telefon bağlanınca önceki ekran da gider, sonrası canlı sürer.
        capture.phonesChanged(1)
        #expect(capture.isOn && replay().contains("telefonsuz"))
        view.send(txt: "telefonlu\n")
        #expect(try await eventually { replay().contains("telefonlu") })

        // Kısa kopmada yakalama sürer; telefon dönmezse durur.
        capture.phonesChanged(0)
        capture.phonesChanged(1)
        try await Task.sleep(for: .milliseconds(150))
        #expect(capture.isOn)
        capture.phonesChanged(0)
        #expect(try await eventually { !capture.isOn })
        #expect(!FileManager.default.fileExists(atPath: tap.directory(for: id)) && replay().isEmpty)
        view.send(txt: "yine telefonsuz\n")
        #expect(try await eventually { screen().contains("yine telefonsuz") })
        #expect(!FileManager.default.fileExists(atPath: tap.directory(for: id)))
    }

    @MainActor @Test func telefonEkraniTerminalinEkranindanKurulur() throws {
        for alternate in [false, true] {
            let frame = NSRect(x: 0, y: 0, width: 500, height: 200)
            let source = KokpitTerminalView(frame: frame), copy = KokpitTerminalView(frame: frame)
            source.feed(text: (1...60).map { "satır \($0)\r\n" }.joined())
            if alternate { source.feed(text: "\u{1B}[?1049h\u{1B}[2J") }
            source.feed(text: "\u{1B}[3;5H\u{1B}[1;31mkırmızı\u{1B}[0m çay\u{1B}[?2004h\u{1B}[2;4H")
            copy.feed(byteArray: ArraySlice([UInt8](TerminalReplay.seed(of: source))))
            let expected = try #require(source.terminalContentSnapshot(region: .viewport))
            let found = try #require(copy.terminalContentSnapshot(region: .viewport))
            #expect(found.rows.map(\.text) == expected.rows.map(\.text))
            #expect(found.bufferKind == expected.bufferKind && found.inputState.bracketedPasteMode)
            #expect(found.cursorRow - found.liveTopRow == expected.cursorRow - expected.liveTopRow && found.cursorColumn == expected.cursorColumn)
            let red = { (snapshot: TerminalContentSnapshot) in snapshot.rows.flatMap(\.cells).first { $0.text == "k" }?.attribute }
            #expect(red(found) == red(expected))
        }
    }

    // MARK: Konuşma başlıkları

    @Test func degismeyenKonusmaYenidenTaranmaz() throws {
        let file = try temporaryFolder().appending(path: "a.jsonl")
        let user = #"{"type":"user","message":{"content":"Giriş ekranını düzelt lütfen"}}"# + "\n"
        try Data(String(repeating: user, count: 5000).utf8).write(to: file)
        let cache = TitleCache()
        #expect(cache.title(of: file) == "Giriş ekranını düzelt lütfen")
        let first = cache.scannedBytes
        #expect(first > 0)
        #expect(cache.title(of: file) == "Giriş ekranını düzelt lütfen")
        #expect(cache.scannedBytes == first)

        // Eklenen satırlarda yalnızca yeni kısım okunur; yarım yazılmış satır tamamlanınca görülür.
        func append(_ text: String) throws {
            let handle = try FileHandle(forWritingTo: file)
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(text.utf8))
            try handle.close()
        }
        try append(#"{"type":"ai-title","aiTi"#)
        #expect(cache.title(of: file) == "Giriş ekranını düzelt lütfen")
        try append(#"tle":"Giriş ekranı"}"# + "\n")
        #expect(cache.title(of: file) == "Giriş ekranı")
        try append(#"{"type":"custom-title","customTitle":"Benim adım"}"# + "\n" + user)
        #expect(cache.title(of: file) == "Benim adım")
        try append(#"{"type":"ai-title","aiTitle":"Daha yeni özet"}"# + "\n")
        #expect(cache.title(of: file) == "Benim adım")
        #expect(cache.scannedBytes - first < 2000)

        // Dosya yerine yenisi konduysa baştan okunur.
        try Data((#"{"type":"ai-title","aiTitle":"Başka konuşma"}"# + "\n").utf8).write(to: file, options: .atomic)
        #expect(cache.title(of: file) == "Başka konuşma")
    }

    // MARK: Çizim ve gecikme

    /// Görünmez bildirilen pencerede ekran tazeleme sinyali gelmez; yazılan harf yine de çizilmelidir.
    @MainActor @Test func tazelemeSinyaliGelmeseDeHarfCizilir() async throws {
        let view = KokpitTerminalView(frame: NSRect(x: 0, y: 0, width: 400, height: 300))
        let window = NSWindow(contentRect: view.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        let oldTyped = KokpitTerminalView.onTyped, oldPresented = TerminalView.onFramePresented
        defer {
            KokpitTerminalView.onTyped = oldTyped
            TerminalView.onFramePresented = oldPresented
            window.contentView = nil
        }
        var samples: [TypingSample] = []
        KokpitTerminalView.onTyped = { if $0 === view { samples.append($1) } }
        TerminalView.onFramePresented = { if Thread.isMainThread { MainActor.assumeIsolated { KokpitTerminalView.framePresented() } } }
        view.isShown = true
        view.watchOutput()
        #expect(!window.occlusionState.contains(.visible))
        try await Task.sleep(for: .milliseconds(300))
        for (index, letter) in ["a", "b", "c", "d"].enumerated() {
            let now = ProcessInfo.processInfo.systemUptime
            view.probe.keyDown(pressed: now, now: now)
            view.feed(text: letter)
            view.outputApplied()
            #expect(try await eventually(.seconds(2)) { samples.count == index + 1 }, "\(letter) çizilmedi")
        }
        #expect(samples.contains { $0.redrawn })
    }

    @Test func gecikmeAdimlaraAyrilir() throws {
        let probe = TypingProbe()
        probe.isActive = true
        probe.keyDown(pressed: 10, now: 10.02)
        // Önceki harf beklerken basılan tuş ölçümü bozmaz.
        probe.keyDown(pressed: 10.03, now: 10.03)
        #expect(probe.presented(now: 10.04) == nil)
        #expect(probe.output(now: 10.05))
        #expect(!probe.output(now: 10.06))
        #expect(probe.check(now: 10.06) == .later)
        #expect(probe.check(now: 10.09) == .redraw)
        #expect(probe.framed(now: 10.2))
        let sample = try #require(probe.presented(now: 10.25))
        #expect(abs(sample.handling - 0.02) < 1e-6 && abs(sample.echo - 0.03) < 1e-6 && abs(sample.drawing - 0.2) < 1e-6)
        #expect(sample.redrawn && sample.slowest == .drawing)
        #expect(probe.presented(now: 10.3) == nil)

        // Zamanında çizilen kare için yeniden çizim istenmez.
        #expect(probe.output(now: 11))
        #expect(!probe.framed(now: 11.01))
        #expect(probe.check(now: 11.04) == .done)

        // Yankısı olmayan istemde (parola) yazılan harf Return'ün çıktısıyla ölçülmez.
        probe.keyDown(pressed: 20, now: 20)
        probe.cancelKey()
        _ = probe.output(now: 23)
        #expect(!probe.framed(now: 23.01))

        // Gizli sekme izlenmez.
        probe.isActive = false
        #expect(!probe.output(now: 30))
    }

    @MainActor @Test func yalnizYaziTuslariOlculur() {
        #expect(KokpitTerminalView.isText("a", []) && KokpitTerminalView.isText("Ş", .shift) && KokpitTerminalView.isText(" ", []))
        for key in ["\r", "\u{1B}", "\u{7F}", "\u{F700}", "\t", ""] { #expect(!KokpitTerminalView.isText(key, [])) }
        #expect(!KokpitTerminalView.isText("c", .control) && !KokpitTerminalView.isText("v", .command) && !KokpitTerminalView.isText(nil, []))
    }

    @Test func kayitYalnizSureleriTutar() throws {
        let url = try temporaryFolder().appending(path: "yazma-gecikmesi.json")
        let record = TypingRecord(TypingSample(handling: 0.01, echo: 0.2, drawing: 0.03), at: Date(timeIntervalSince1970: 1_000), session: UUID(),
                                  pressure: 2, sinceActivation: 3.7, sinceShown: nil)
        TypingRecord.save([record], to: url)
        #expect(TypingRecord.load(url) == [record] && record.totalMs == 240)
        let object = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [[String: Any]])
        // Yeni bir alan eklenirse yazılan metni taşımadığı burada yeniden düşünülsün.
        #expect(Set(object[0].keys) == ["at", "session", "handlingMs", "echoMs", "drawingMs", "redrawn", "pressure", "secondsSinceActivation"])
    }

    @Test func kayitTasincaOnceOnemsizlerAtilir() {
        let record = { (milliseconds: Double) in
            TypingRecord(TypingSample(handling: 0, echo: milliseconds / 1000, drawing: 0), at: Date(), session: UUID(), pressure: 1, sinceActivation: nil, sinceShown: nil)
        }
        let slow = record(180), fast = (0..<TypingRecord.limit).map { _ in record(35) }
        let trimmed = TypingRecord.trimmed([slow] + fast)
        #expect(trimmed.count == TypingRecord.limit && trimmed.first == slow)
        #expect(TypingRecord.trimmed((0..<400).map { _ in slow }).count == TypingRecord.limit)
    }

    // MARK: Gösterge

    private func summary(_ milliseconds: [Double]) -> TypingSummary? {
        TypingSummary(milliseconds.map { TypingSample(handling: 0, echo: $0 / 1000, drawing: 0) })
    }

    @MainActor @Test func renkEtkiyeBakar() {
        #expect(PerformanceMonitor.level(pressure: 1, typing: nil) == .normal)
        #expect(PerformanceMonitor.level(pressure: 1, typing: summary([20, 30, 140])) == .normal)
        #expect(PerformanceMonitor.level(pressure: 1, typing: summary([20, 130, 140])) == .strained)
        #expect(PerformanceMonitor.level(pressure: 1, typing: summary([300, 260, 280])) == .critical)
        #expect(PerformanceMonitor.level(pressure: 2, typing: nil) == .strained)
        #expect(PerformanceMonitor.level(pressure: 4, typing: nil) == .critical)
    }

    @MainActor @Test func renkTekOlcumleDegismezVeNedeniSoylenir() throws {
        let folder = try temporaryFolder()
        let monitor = PerformanceMonitor(store: WorkspaceStore(fileURL: folder.appending(path: "workspace.json")), workspace: folder.appending(path: "workspace.json"))
        monitor.settle(.strained)
        #expect(monitor.level == .normal)
        monitor.settle(.normal)
        monitor.settle(.strained)
        #expect(monitor.level == .normal)
        monitor.settle(.strained)
        #expect(monitor.level == .strained)

        let gigabyte: UInt64 = 1 << 30, id = UUID()
        var status = PerformanceMonitor.Status(sessions: [id: .init(bytes: gigabyte)], pressure: 2, largestOutside: .init(name: "java", bytes: 14 * gigabyte))
        #expect(PerformanceMonitor.explanation(.strained, status) { _ in nil } == "Mac'in belleği daraldı. En çok yer tutan: java, 14,0 GB (Kokpit dışında).")
        status.sessions[id]?.bytes = 20 * gigabyte
        #expect(PerformanceMonitor.explanation(.critical, status) { _ in "Rapor" } == "Mac'in belleği daraldı. En çok yer tutan oturum: Rapor, 20,0 GB.")
        status.pressure = 1
        status.typing = summary([200, 220])
        #expect(PerformanceMonitor.explanation(.strained, status) { _ in nil }.contains("programın yanıtı geç geldi"))
        #expect(PerformanceMonitor.explanation(.normal, status) { _ in nil } == "Her şey yolunda.")
    }

    /// Pencere tek satırlık alt çubuktan açılır; onun sınırını devralıp uyarı cümlesini kesmemelidir.
    @MainActor @Test func uyariCumlesiAltCubugunTekSatirinaSigdirilmaz() throws {
        let folder = try temporaryFolder()
        let store = WorkspaceStore(fileURL: folder.appending(path: "workspace.json"))
        let monitor = PerformanceMonitor(store: store, workspace: folder.appending(path: "workspace.json"))
        let status = PerformanceMonitor.Status(pressure: 2, largestOutside: .init(name: "com.apple.Virtualization.VirtualMachine", bytes: 14 << 30))
        monitor.apply(status)
        monitor.apply(status)
        #expect(monitor.level == .strained)
        let details = PerformanceDetails(monitor: monitor, store: store) {}
        let free = NSHostingView(rootView: details).fittingSize.height
        let inBar = NSHostingView(rootView: details.lineLimit(1)).fittingSize.height
        #expect(free > 0 && inBar == free)
    }

    @Test func surecBellegiAltSurecleriyleToplanir() throws {
        #expect(ProcessUsage.tree(of: 2, children: [1: [2, 3], 2: [4], 4: [5]]) == [2, 4, 5])
        #expect(ProcessUsage.format(754 << 20) == "754 MB" && ProcessUsage.format(6_758 << 20) == "6,6 GB")
        let process = Process()
        process.executableURL = URL(filePath: "/bin/sh")
        process.arguments = ["-c", "sleep 30 & wait"]
        try process.run()
        defer { process.terminate() }
        let id = UUID()
        var reading = ProcessUsage.read(roots: [id: process.processIdentifier])
        for _ in 0..<100 where reading.sessions[id]?.bytes ?? 0 == 0 { reading = ProcessUsage.read(roots: [id: process.processIdentifier]) }
        let session = try #require(reading.sessions[id])
        #expect(session.bytes > 0 && reading.app.bytes > session.bytes && reading.total == reading.app.bytes + session.bytes)
        // Meşgul geçen süre işlemci yüzdesine yansır.
        let end = Date().addingTimeInterval(0.3)
        while Date() < end {}
        let next = ProcessUsage.read(roots: [id: process.processIdentifier], previous: reading, findsOutside: true)
        #expect(next.app.cpu > 20 && next.app.cpu < 2000)
        #expect(next.largestOutside != nil)
        #expect([1, 2, 4].contains(ProcessUsage.memoryPressure()))
    }

    @MainActor @Test func calisanOturumYenidenBaslatilamaz() throws {
        let folder = try temporaryFolder()
        let store = WorkspaceStore(fileURL: folder.appending(path: "workspace.json"))
        let monitor = PerformanceMonitor(store: store, workspace: folder.appending(path: "workspace.json"))
        store.addProject(at: folder)
        store.hookContext = HookContext(settingsPath: "/dev/null", eventFilePath: "/dev/null")
        let shell = try #require(store.addSession(.shell)), claude = try #require(store.addSession(.claude))
        let session = { (id: UUID) in try #require(store.project(containing: id)?.sessions.first { $0.id == id }) }
        func send(_ name: String) throws { store.apply(try #require(HookEvent.parse("\(claude)\t\(name)\t{}"))) }
        // Açılışını bitirmemiş oturum da beklenir.
        #expect(try !monitor.canRestart(session(claude)))
        try send("SessionStart")
        #expect(try monitor.canRestart(session(claude)))
        #expect(try !monitor.canRestart(session(shell)))
        try send("UserPromptSubmit")
        #expect(try !monitor.canRestart(session(claude)))
        try send("Stop")
        #expect(try monitor.canRestart(session(claude)))
    }
}
