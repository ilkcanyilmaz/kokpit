import Foundation
import Testing
@testable import Kokpit

/// `xcrun simctl`in yerine geçer; testler Mac'teki gerçek simülatörlere dokunmaz.
private final class FakeSimulators: @unchecked Sendable {
    private let lock = NSLock()
    private var devices: [(id: String, name: String, isRunning: Bool)]
    private var calls: [String] = []
    /// Kapatılamayan simülatörler.
    var stuck: Set<String> = []
    private let developer = FileManager.default.temporaryDirectory.appending(path: "kokpit-cihaz-\(UUID().uuidString)/Xcode.app/Contents/Developer")

    init(_ names: [String], running: Set<String> = []) {
        devices = names.map { (Self.id($0), $0, running.contains($0)) }
        try? FileManager.default.createDirectory(at: developer, withIntermediateDirectories: true)
    }

    static func id(_ name: String) -> String { "kimlik-" + name.lowercased().replacingOccurrences(of: " ", with: "-") }

    func remove(_ name: String) { lock.withLock { devices.removeAll { $0.name == name } } }
    /// Listeleme dışındaki çağrılar.
    var actions: [String] { lock.withLock { calls } }

    func run(_ path: String, _ arguments: [String]) -> DeviceHub.Output {
        lock.withLock {
            func done(_ text: String = "", status: Int32 = 0) -> DeviceHub.Output { .init(status: status, data: Data(text.utf8), error: "") }
            if path.hasSuffix("xcode-select") { return done(developer.path(percentEncoded: false).replacing(/\/$/, with: "")) }
            guard arguments.first == "simctl", arguments.count > 1 else { return done(status: 1) }
            if arguments[1] == "list" {
                let list = devices.map { ["udid": $0.id, "name": $0.name, "state": $0.isRunning ? "Booted" : "Shutdown"] }
                let json = try? JSONSerialization.data(withJSONObject: ["devices": ["com.apple.CoreSimulator.SimRuntime.iOS-27-2": list]])
                return .init(status: 0, data: json ?? Data(), error: "")
            }
            calls.append(arguments.dropFirst().prefix(2).joined(separator: " "))
            guard let index = devices.firstIndex(where: { $0.id == arguments[2] }) else { return done(status: 1) }
            switch arguments[1] {
            case "boot": devices[index].isRunning = true
            case "shutdown":
                if stuck.contains(devices[index].name) { return .init(status: 1, data: Data(), error: "Unable to shutdown\n") }
                devices[index].isRunning = false
            case "bootstatus": break
            default: return done(status: 1)
            }
            return done()
        }
    }
}

@MainActor
@Suite("Projenin cihazı")
struct ProjectDeviceTests {
    private struct Side { var project: Project.ID; var session: Session.ID }

    private let file = FileManager.default.temporaryDirectory.appending(path: "kokpit-cihaz-\(UUID().uuidString)/workspace.json")

    private func make(_ names: [String], running: Set<String> = []) throws -> (hub: DeviceHub, store: WorkspaceStore, simulators: FakeSimulators, a: Side, b: Side) {
        let simulators = FakeSimulators(names, running: running), store = WorkspaceStore(fileURL: file)
        store.hookContext = HookContext(settingsPath: "/tmp/yok", eventFilePath: "/tmp/yok")
        func side(_ name: String) throws -> Side {
            let project = store.addProject(at: URL(filePath: "/tmp/kokpit-\(name)"))
            return Side(project: project, session: try #require(store.addSession(.claude, to: project)))
        }
        return (DeviceHub { path, arguments, _ in simulators.run(path, arguments) }, store, simulators, try side("bir"), try side("iki"))
    }

    private func call(_ hub: DeviceHub, _ store: WorkspaceStore, _ side: Side, _ tool: String, device: String? = nil) async -> (isDone: Bool, text: String) {
        var arguments = ["platform": "ios"]
        arguments["device"] = device
        switch await hub.runTool(tool, arguments: arguments, sessionID: side.session, in: side.project, store: store) {
        case .failure(let text): return (false, text)
        case .text(let text): return (true, text)
        case .image: return (true, "")
        }
    }

    private func project(_ store: WorkspaceStore, _ side: Side) throws -> Project { try #require(store.projects.first { $0.id == side.project }) }
    private func chosen(_ hub: DeviceHub, _ store: WorkspaceStore, _ side: Side) throws -> String? { hub.chosen(.ios, in: try project(store, side))?.name }

    @Test func herProjeKendiCihaziniHatirlar() async throws {
        let (hub, store, simulators, a, b) = try make(["Telefon A", "Telefon B"])
        #expect(await call(hub, store, a, "device_open", device: "Telefon A").isDone)
        #expect(try chosen(hub, store, b) == nil)
        // Kimliğiyle de açılır; terminalden açılan simülatörün adı değil kimliği bilinir.
        #expect(await call(hub, store, b, "device_open", device: FakeSimulators.id("Telefon B").uppercased()).isDone)
        #expect(try chosen(hub, store, a) == "Telefon A" && chosen(hub, store, b) == "Telefon B")
        #expect(try project(store, a).side?.tabs == [.device(.ios, FakeSimulators.id("Telefon A"))])
        #expect(simulators.actions.filter { $0.hasPrefix("boot ") }.count == 2)
        // Adsız çağrı projenin kendi cihazını açar.
        #expect(await call(hub, store, a, "device_open").text.hasPrefix("Telefon A"))

        let reopened = WorkspaceStore(fileURL: file)
        #expect(try chosen(hub, reopened, a) == "Telefon A" && chosen(hub, reopened, b) == "Telefon B")
    }

    /// Bir projenin simülatörü silinince paneli, başka bir projenin terminalden açtığı simülatörü gösteriyordu.
    @Test func silinenCihazinYerineBaskasininkiGelmez() async throws {
        let (hub, store, simulators, a, _) = try make(["Deneme", "Baskasinin", "Eski"], running: ["Baskasinin"])
        #expect(await call(hub, store, a, "device_open", device: "Deneme").isDone)
        simulators.remove("Deneme")
        await hub.refresh(.ios)
        #expect(try chosen(hub, store, a) == nil)
        // Claude da yanlış cihaza dokunmaz, hangisini açacağını seçmesi istenir.
        let before = simulators.actions
        #expect(await call(hub, store, a, "device_screenshot").isDone == false)
        #expect(await call(hub, store, a, "device_tap").isDone == false)
        let open = await call(hub, store, a, "device_open")
        #expect(!open.isDone && open.text.contains("Baskasinin (iOS 27.2, açık)") && open.text.contains("Eski (iOS 27.2)"), "\(open.text)")
        #expect(simulators.actions == before)
        let other = try #require(hub.devices[.ios]?.first { $0.name == "Eski" })
        store.chooseDevice(other, for: a.project)
        #expect(try chosen(hub, store, a) == "Eski")
    }

    @Test func secilmemisProjedeSorulur() async throws {
        let (hub, store, _, a, b) = try make(["Telefon A", "Telefon B"], running: ["Telefon A"])
        await hub.refresh(.ios)
        #expect(try chosen(hub, store, a) == nil)
        #expect(await call(hub, store, a, "device_open", device: "Telefon A").isDone)
        let open = await call(hub, store, b, "device_open")
        let owner = try project(store, a).name
        #expect(!open.isDone && open.text.contains("Telefon A (iOS 27.2, açık, \(owner) projesi kullanıyor)"), "\(open.text)")
    }

    @Test func tekCihazVarsaSorulmaz() async throws {
        let (hub, store, _, a, _) = try make(["Tek"])
        #expect(await call(hub, store, a, "device_open").isDone)
        #expect(try chosen(hub, store, a) == "Tek")
    }

    @Test func islemYalnizcaOProjedeVeClaudeCalisirkenGorunur() async throws {
        let (hub, store, _, a, b) = try make(["Telefon A", "Telefon B"])
        func shown(_ side: Side) throws -> String? { hub.activity(on: FakeSimulators.id("Telefon A"), in: try project(store, side), store: store)?.text }
        store.apply(HookEvent(sessionID: a.session, name: .userPromptSubmit))
        store.apply(HookEvent(sessionID: b.session, name: .userPromptSubmit))
        #expect(await call(hub, store, a, "device_open", device: "Telefon A").isDone)
        #expect(try shown(a)?.contains("Telefon A") == true && shown(b) == nil)
        store.apply(HookEvent(sessionID: a.session, name: .stop))
        #expect(try shown(a) == nil)
        store.apply(HookEvent(sessionID: a.session, name: .userPromptSubmit))
        #expect(try shown(a) != nil)
        let device = try #require(hub.devices[.ios]?.first { $0.name == "Telefon A" })
        await hub.stop(device)
        #expect(try shown(a) == nil)
    }

    @Test func durdurYalnizcaOProjedekiClaudeuDurdurur() async throws {
        let (hub, store, simulators, a, b) = try make(["Telefon A", "Telefon B"])
        hub.setAllowsClaude(false, in: a.project)
        let refused = await call(hub, store, a, "device_open", device: "Telefon A")
        #expect(!refused.isDone && refused.text.contains("durdurdu"))
        #expect(hub.uses.isEmpty && simulators.actions.isEmpty)
        #expect(await call(hub, store, b, "device_open", device: "Telefon B").isDone)
        hub.setAllowsClaude(true, in: a.project)
        #expect(await call(hub, store, a, "device_open", device: "Telefon A").isDone)
        #expect(DeviceHub.toolNames.isSubset(of: Set(MCPProtocol.tools.compactMap { $0["name"] as? String })))
    }

    // MARK: Birden çok cihaz

    private func tab(_ name: String) -> SideTab { .device(.ios, FakeSimulators.id(name)) }
    private func device(_ hub: DeviceHub, _ name: String) throws -> VirtualDevice { try #require(hub.devices[.ios]?.first { $0.name == name }) }
    private func side(_ store: WorkspaceStore, _ side: Side) throws -> SidePanelState { store.side(of: try project(store, side)) }

    @Test func herCihazKendiSekmesindeAcilir() async throws {
        let (hub, store, _, a, _) = try make(["Telefon", "Tablet", "Saat"])
        await hub.refresh(.ios)
        let phone = try device(hub, "Telefon"), tablet = try device(hub, "Tablet"), watch = try device(hub, "Saat")
        // Seçim soran sekme, seçilen cihazın sekmesi olur.
        store.openSideTab(.device(.ios), for: a.project)
        store.openSideTab(.changes, for: a.project)
        store.showDevice(phone, from: .device(.ios), in: a.project)
        #expect(try side(store, a) == SidePanelState(tabs: [tab("Telefon"), .changes], active: tab("Telefon")))
        // Açık cihazın sekmesi yerinde kalır, yenisi yanına gelir; kapalı cihazınkinin yerine geçilir.
        store.showDevice(tablet, from: tab("Telefon"), in: a.project)
        #expect(try side(store, a) == SidePanelState(tabs: [tab("Telefon"), tab("Tablet"), .changes], active: tab("Tablet")))
        store.showDevice(watch, from: tab("Tablet"), replacing: true, in: a.project)
        #expect(try side(store, a).tabs == [tab("Telefon"), tab("Saat"), .changes])
        // Sekmesi olan cihaz seçilince ona geçilir, ikinci sekme açılmaz.
        store.showDevice(phone, from: tab("Saat"), replacing: true, in: a.project)
        #expect(try side(store, a) == SidePanelState(tabs: [tab("Telefon"), tab("Saat"), .changes], active: tab("Telefon")))
        #expect(try store.deviceIDs(.ios, of: project(store, a)) == [phone.id, watch.id])

        let reopened = WorkspaceStore(fileURL: file)
        #expect(try side(reopened, a).tabs == [tab("Telefon"), tab("Saat"), .changes])
    }

    @Test func kisayolSonBakilanCihaziAcar() async throws {
        let (hub, store, _, a, _) = try make(["Telefon", "Tablet"])
        await hub.refresh(.ios)
        store.selectProject(a.project)
        store.toggleSideTab(.device(.ios))
        #expect(try side(store, a).active == .device(.ios))
        store.showDevice(try device(hub, "Telefon"), in: a.project)
        store.showDevice(try device(hub, "Tablet"), in: a.project)
        store.openSideTab(tab("Telefon"), for: a.project)
        // Görünen cihaz hangisi olursa olsun kısayol paneli küçültür, sonra aynı cihazı açar.
        store.toggleSideTab(.device(.ios))
        #expect(try side(store, a).isShrunk)
        store.toggleSideTab(.device(.ios))
        #expect(try side(store, a) == SidePanelState(tabs: [tab("Telefon"), tab("Tablet")], active: tab("Telefon")))
        store.openSideTab(.changes, for: a.project)
        store.toggleSideTab(.device(.ios))
        #expect(try side(store, a).active == tab("Telefon"))
        // Kapanan sekmenin cihazı projenin cihazıysa yerini kalan cihaz alır; son sekme kapanınca cihaz hatırlanır.
        store.closeSideTab(tab("Telefon"), for: a.project)
        #expect(try chosen(hub, store, a) == "Tablet")
        store.closeSideTab(tab("Tablet"), for: a.project)
        store.toggleSideTab(.device(.ios))
        #expect(try side(store, a).active == tab("Tablet"))
    }

    @Test func eskiTekCihazSekmesiCihazinSekmesiOlur() throws {
        let (_, store, _, a, _) = try make(["Telefon"])
        store.openSideTab(.device(.ios), for: a.project)
        store.chooseDevice(VirtualDevice(id: "X", platform: .ios, name: "X", system: "iOS 27"), for: a.project)
        store.openSideTab(.device(.android), for: a.project)
        let reopened = WorkspaceStore(fileURL: file)
        #expect(try side(reopened, a) == SidePanelState(tabs: [.device(.ios, "X"), .device(.android)], active: .device(.android)))
    }

    @Test func ayriPenceredenSecilenCihazDaPenceredeAcilir() async throws {
        let (hub, store, _, a, _) = try make(["Telefon", "Tablet"])
        await hub.refresh(.ios)
        store.showDevice(try device(hub, "Telefon"), in: a.project)
        store.detachSideTab(tab("Telefon"), for: a.project)
        store.showDevice(try device(hub, "Tablet"), from: tab("Telefon"), in: a.project)
        #expect(store.sideWindows.map(\.tab) == [tab("Telefon"), tab("Tablet")])
        // Kapalı cihazın penceresi yeni cihazın penceresi olur.
        store.closeSideTab(tab("Tablet"), for: a.project)
        store.showDevice(try device(hub, "Tablet"), from: tab("Telefon"), replacing: true, in: a.project)
        #expect(store.sideWindows.map(\.tab) == [tab("Tablet")])
        #expect(try side(store, a).tabs == [tab("Tablet")])
    }

    /// Kullanıcı başka bir cihazın sekmesine bakarken Claude'un dokunuşları o cihaza gitmemeli.
    @Test func claudeKendiCihazindaKalir() async throws {
        let (hub, store, _, a, _) = try make(["Telefon", "Tablet", "Baska"])
        store.apply(HookEvent(sessionID: a.session, name: .userPromptSubmit))
        #expect(await call(hub, store, a, "device_open", device: "Telefon").isDone)
        #expect(await call(hub, store, a, "device_open", device: "Tablet").isDone)
        #expect(try side(store, a).tabs == [tab("Telefon"), tab("Tablet")])
        store.openSideTab(tab("Telefon"), for: a.project)
        #expect(await call(hub, store, a, "device_open").text.hasPrefix("Tablet"))
        store.openSideTab(tab("Telefon"), for: a.project)
        // Dokunmadan önce not düşülür; hangi cihaza gittiği oradan görülür. Sahte simülatörün ekranı yoktur, araç başarısız olur.
        _ = await call(hub, store, a, "device_screenshot")
        #expect(try hub.activity(on: nil, in: project(store, a), store: store)?.deviceName == "Tablet")
        _ = await call(hub, store, a, "device_screenshot", device: "telefon")
        #expect(try hub.activity(on: nil, in: project(store, a), store: store)?.deviceName == "Telefon")
        // Projede açılmamış cihaza dokunulmaz.
        #expect(await call(hub, store, a, "device_screenshot", device: "Baska").text.contains("açık değil"))
        // Sekmesi kapatılan cihazın yerine sessizce öteki kullanılmaz.
        store.closeSideTab(tab("Tablet"), for: a.project)
        #expect(await call(hub, store, a, "device_screenshot").text.contains("artık bu projede açık değil"))
        hub.forget(a.session)
        #expect(hub.agentDevices.isEmpty)
    }

    @Test func kullanilanCihazKapatilmadanOnceSorulur() async throws {
        let (hub, store, simulators, a, b) = try make(["Telefon", "Tablet"], running: ["Telefon", "Tablet"])
        await hub.refresh(.ios)
        let phone = try device(hub, "Telefon"), tablet = try device(hub, "Tablet"), other = try project(store, b).name
        #expect(hub.stopWarning([phone], in: a.project, store: store) == nil)
        #expect(hub.stopWarning([phone, tablet], in: a.project, store: store) == "Telefon, Tablet")
        store.showDevice(phone, in: b.project)
        #expect(hub.stopWarning([phone], in: a.project, store: store)?.contains(other) == true)
        #expect(hub.stopWarning([phone], in: b.project, store: store) == nil)
        // Sekmesini kapatmış proje cihazı hatırlasa da kullanmıyordur.
        store.closeSideTab(tab("Telefon"), for: b.project)
        #expect(hub.stopWarning([phone], in: a.project, store: store) == nil)
        store.showDevice(phone, in: b.project)
        store.apply(HookEvent(sessionID: b.session, name: .userPromptSubmit))
        #expect(await call(hub, store, b, "device_open", device: "Telefon").isDone)
        #expect(hub.stopWarning([phone], in: b.project, store: store)?.contains("Claude") == true)

        await hub.stop(phone)
        #expect(try !device(hub, "Telefon").isRunning && device(hub, "Tablet").isRunning)
        #expect(hub.failure.isEmpty && hub.stopping.isEmpty)
        // Kapanmayan cihaz sessizce geçilmez.
        simulators.stuck = ["Tablet"]
        await hub.stop(tablet)
        #expect(hub.failure[tablet.id]?.contains("Unable to shutdown") == true)
        #expect(try device(hub, "Tablet").isRunning)
    }

    @Test func calistirOtekiCihazinTerminaliniKapatmaz() throws {
        let (_, store, _, a, _) = try make(["Telefon"])
        store.run("a", on: "bir", in: a.project)
        store.run("b", on: "iki", in: a.project)
        let first = try #require(store.runSessions[a.project]?["bir"]), second = try #require(store.runSessions[a.project]?["iki"])
        #expect(store.project(containing: first) != nil && store.project(containing: second) != nil)
        store.run("c", on: "iki", in: a.project)
        #expect(store.project(containing: first) != nil && store.project(containing: second) == nil)
    }
}
