import AppKit
import Foundation
import Testing
@testable import Kokpit

@MainActor
@Suite("Yan panel")
struct SidePanelTests {
    private func makeStore() -> (store: WorkspaceStore, project: Project.ID) {
        let store = WorkspaceStore(fileURL: FileManager.default.temporaryDirectory.appending(path: "kokpit-yan-\(UUID().uuidString)/workspace.json"))
        return (store, store.addProject(at: URL(filePath: "/tmp/ornek")))
    }

    @Test func eskiPanelVeYanYanaSekmeTasinir() throws {
        let (store, id) = makeStore()
        let a = try #require(store.addSession(.shell)), b = try #require(store.addSession(.shell))
        store.selectSession(a, in: id)
        var state = store.state
        state.projects[0].side = nil
        state.projects[0].sidePanel = .changes
        state.projects[0].splitSessionID = b
        let file = FileManager.default.temporaryDirectory.appending(path: "kokpit-yan-\(UUID().uuidString)/workspace.json")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: file)
        let project = try #require(WorkspaceStore(fileURL: file).selectedProject)
        #expect(project.side == SidePanelState(tabs: [.session(b), .changes], active: .changes))
        #expect(project.sidePanel == nil && project.splitSessionID == nil)
    }

    @Test func bilinmeyenSekmeAtlanir() throws {
        let side = try JSONDecoder().decode(SidePanelState.self, from: Data(#"{"tabs":["changes","gelecek","ios","android:Pixel_10"],"active":"gelecek"}"#.utf8))
        #expect(side == SidePanelState(tabs: [.changes, .device(.ios), .device(.android, "Pixel_10")]))
        #expect(SideTab.device(.android, "Pixel_10").rawValue == "android:Pixel_10" && SideTab.device(.ios).rawValue == "ios")
        let session = SideTab.session(UUID())
        #expect(SideTab(rawValue: session.rawValue) == session)
    }

    @Test func ayarPanelinAcilisHaliniBelirler() throws {
        let (store, first) = makeStore()
        store.preferences.sidePanelStart = .shrunk
        store.preferences.firstSideTab = .browser
        let second = store.addProject(at: URL(filePath: "/tmp/ikinci"))
        let project = try #require(store.projects.first { $0.id == second })
        #expect(store.side(of: project) == SidePanelState(tabs: [.browser], active: .browser, isShrunk: true))
        store.preferences.sidePanelStart = .open
        store.selectProject(first)
        #expect(try store.side(of: #require(store.selectedProject)).isShrunk == false)
    }

    @Test func sekmePencereyeTasinirVeDoner() throws {
        let (store, id) = makeStore()
        store.openSideTab(.changes, for: id)
        store.toggleSideExpanded()
        #expect(try store.isSideExpanded(#require(store.selectedProject)))
        store.detachSideTab(.changes, for: id)
        let window = try #require(store.sideWindows.first)
        // Tek sekme pencereye gidince panel küçülür, genişletme biter.
        #expect(try store.side(of: #require(store.selectedProject)).isShrunk)
        #expect(try !store.isSideExpanded(#require(store.selectedProject)))
        #expect(try store.dockedTabs(of: #require(store.selectedProject)).isEmpty)
        store.dockSideWindow(window)
        #expect(store.sideWindows.isEmpty)
        #expect(try store.visibleSideTab(of: #require(store.selectedProject)) == .changes)
    }

    @Test func panelGenisligiSinirlariAsmaz() {
        #expect(SideLayout.open(total: 1200, share: 0.5) == 600)
        #expect(SideLayout.open(total: 1200, share: 0.95) == 1200 - SideLayout.minimumMain)
        #expect(SideLayout.open(total: 1200, share: 0.05) == SideLayout.minimumSide)
        #expect(SideLayout.open(total: 400, share: 0.9) == 200)
        #expect(SideLayout.sideWidth(total: 1200, share: 0.5, isShrunk: true, isExpanded: true) == SideLayout.railWidth)
        #expect(SideLayout.sideWidth(total: 1200, share: 0.5, isShrunk: false, isExpanded: true) == 1200)
    }

    @Test func calistirKomutuSaklanirVeSilinir() throws {
        let (store, id) = makeStore()
        store.setRunCommand("  make ios ", .ios, for: id)
        #expect(try store.runCommand(.ios, for: #require(store.selectedProject)) == "make ios")
        store.setRunCommand("", .ios, for: id)
        #expect(store.selectedProject?.runCommands == nil)
        store.showChange("a.txt", for: id)
        #expect(try store.visibleSideTab(of: #require(store.selectedProject)) == .changes)
        #expect(store.takeRequestedChange(for: id) == "a.txt")
        #expect(store.takeRequestedChange(for: id) == nil)
    }

    @Test func dalSayaclariOkunur() {
        #expect(BranchWatcher.count("↑", in: "↑2 ↓14") == 2)
        #expect(BranchWatcher.count("↓", in: "↑2 ↓14") == 14)
        #expect(BranchWatcher.count("↑", in: "") == 0)
    }

    @Test func gitAlanindanSeciliDosyalarCommitEdilir() async throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-commit-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let path = root.path(percentEncoded: false)
        for arguments in [["init", "-b", "main"], ["config", "user.name", "Deneme"], ["config", "user.email", "deneme@example.com"], ["config", "commit.gpgsign", "false"]] {
            #expect(await GitService.run(arguments, in: path).ok)
        }
        for name in ["a.txt", "b.txt"] { try "bir\n".write(to: root.appending(path: name), atomically: true, encoding: .utf8) }
        let model = HistoryModel()
        await model.load(directory: path)
        #expect(model.uncommitted.map(\.path) == ["a.txt", "b.txt"] && model.showsWorkingCopy)
        #expect(await model.commit(["a.txt"], message: "ilk"))
        #expect(model.commits.map(\.subject) == ["ilk"] && model.uncommitted.map(\.path) == ["b.txt"])
        // Liste gösterildikten sonra eklenen dosya sorulmadan commit'e girmez.
        try "iki\n".write(to: root.appending(path: "c.txt"), atomically: true, encoding: .utf8)
        #expect(await !model.commit(["b.txt"], message: "ikinci"))
        #expect(model.commits.count == 1 && model.uncommitted.count == 2)
        // Uzak depo yokken commit'ler "gönderilmemiş" diye işaretlenmez.
        #expect(model.unpushed.isEmpty)
        model.filter = "ilk"
        #expect(!model.showsWorkingCopy)
    }
}

@MainActor
@Suite("Cihazlar")
struct DeviceTests {
    @Test func simulatorlerYenidenEskiyeListelenir() {
        let json = """
        {"devices":{"com.apple.CoreSimulator.SimRuntime.iOS-9-3":[{"udid":"C","name":"iPhone 6","state":"Shutdown"}],
        "com.apple.CoreSimulator.SimRuntime.iOS-27-2":[{"udid":"A","name":"iPhone 18","state":"Booted"},{"udid":"B","name":"iPad","state":"Shutdown"}],
        "com.apple.CoreSimulator.SimRuntime.watchOS-13-0":[{"udid":"W","name":"Watch","state":"Shutdown"}]}}
        """
        let devices = DeviceParser.simulators(Data(json.utf8))
        #expect(devices.map(\.id) == ["A", "B", "C"])
        #expect(devices[0].isRunning && devices[0].system == "iOS 27.2" && !devices[1].isRunning)
        #expect(DeviceParser.simulators(Data("bozuk".utf8)).isEmpty)
    }

    @Test func androidCiktilariOkunur() {
        #expect(DeviceParser.avds("INFO    | Storing crashdata\nPixel_10_Pro\n\nTablet\n") == ["Pixel_10_Pro", "Tablet"])
        #expect(DeviceParser.emulatorSerials("List of devices attached\nemulator-5554\tdevice\nR58M\tdevice\nemulator-5556\toffline\n") == ["emulator-5554", "emulator-5556"])
        let device = DeviceParser.android(avd: "Pixel_10_Pro", config: DeviceParser.ini("target=android-37.1\nhw.lcd.width = 1280\nhw.lcd.height=2856\n"))
        #expect(device.name == "Pixel 10 Pro" && device.system == "Android API 37.1" && device.pixels == CGSize(width: 1280, height: 2856))
        // Klavye ayarı yazılmamış emülatörün klavyesi kapalıdır.
        #expect(!device.hasKeyboard && !DeviceParser.android(avd: "Bir", config: ["hw.keyboard": "no"]).hasKeyboard)
        #expect(DeviceParser.android(avd: "Bir", config: ["hw.keyboard": "yes"]).hasKeyboard)
    }

    @Test func emulatorKaydiYalnizcaYasayanSurectenOkunur() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kokpit-avd-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let text = "avd.id=Pixel\nport.serial=5556\ngrpc.port=8601\ngrpc.token=ornek\n"
        try text.write(to: folder.appending(path: "pid_999999.ini"), atomically: true, encoding: .utf8)
        let path = folder.path(percentEncoded: false)
        #expect(DeviceHub.endpoint(of: "Pixel", in: path) == nil)
        try text.write(to: folder.appending(path: "pid_\(ProcessInfo.processInfo.processIdentifier).ini"), atomically: true, encoding: .utf8)
        #expect(DeviceHub.endpoint(of: "Pixel", in: path) == .init(port: 8601, token: "ornek", serial: "emulator-5556"))
        #expect(DeviceHub.endpoint(of: "Tablet", in: path) == nil)
    }

    @Test func acilisDurumuOkunur() {
        let status = Wire.field(1, "36.5") + Wire.field(2, 9000)
        #expect(AndroidScreen.isBooted(Wire.frame(status + Wire.field(3, 1))))
        #expect(!AndroidScreen.isBooted(Wire.frame(status)))
        #expect(!AndroidScreen.isBooted(Data()))
    }

    @Test func iletiKodlanirVeOkunur() throws {
        #expect(Wire.field(3, 300) == Data([0x18, 0xAC, 0x02]))
        #expect(Wire.frame(Data([1, 2])) == Data([0, 0, 0, 0, 2, 1, 2]))
        let format = Wire.field(2, Wire.field(1, 1)) + Wire.field(3, 2) + Wire.field(4, 1)
        let frame = try #require(AndroidScreen.decode(Wire.field(1, format) + Wire.field(4, Data(repeating: 255, count: 8))))
        #expect(frame.image.width == 2 && frame.image.height == 1 && frame.rotation == 1)
        // Boyutu tutmayan ve yarım kalan kare çizilmez.
        #expect(AndroidScreen.decode(Wire.field(1, format) + Wire.field(4, Data(repeating: 255, count: 7))) == nil)
        #expect(AndroidScreen.decode(Data([0x0A, 0xFF])) == nil)
    }

    @Test func cihazAdlaVeSurumleAranir() {
        let phone = VirtualDevice(id: "1", platform: .ios, name: "iPhone 18 Pro", system: "iOS 27.2")
        #expect(phone.matches("pro") && phone.matches("  PRO 27 ") && phone.matches("ıphone"))
        #expect(!phone.matches("pro 26") && !phone.matches("ipad"))
        #expect(VirtualDevice(id: "2", platform: .android, name: "Küçük Tablet", system: "Android API 37").matches("kucuk api"))
    }

    /// Klavyesi kapalı emülatör kendisine gönderilen tuşları yok sayar. Gerçek adb yerine, gelen satırları yazan bir betik kullanılır.
    @Test func klavyesiKapaliEmulatoreTuslarAdbIleGider() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kokpit-tus-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.path(percentEncoded: false), log = folder.appending(path: "satirlar")
        func script(_ name: String, _ body: String) throws -> URL {
            let file = folder.appending(path: name)
            try ("#!/bin/sh\n" + body).write(to: file, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path(percentEncoded: false))
            return file
        }
        // Geri tuşundan sonra kapanır; adb yeniden başlatılınca da kabuk böyle kapanır.
        let adb = try script("adb", """
        echo "$*" >> '\(path)/satirlar'
        while IFS= read -r line; do echo "$line" >> '\(path)/satirlar'; case "$line" in *"keyevent 4 "*) exit;; esac; done
        """)
        let curl = try script("curl", "exec /bin/cat > /dev/null")
        func lines() -> [String] { ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init) }
        func until(_ count: Int) async { for _ in 0..<500 where lines().count < count { try? await Task.sleep(for: .milliseconds(20)) } }

        let screen = try AndroidScreen(endpoint: .init(port: 1, token: "ornek"), pixels: CGSize(width: 2, height: 1), directory: folder,
                                       keyShell: .init(adb: adb, serial: "emulator-5556"), tool: curl)
        defer { screen.stop() }
        screen.press(.home)
        await screen.type("it's $x")
        // `input text` bunu boşluk yazardı; panodan yapıştırılır.
        await screen.type("%s")
        screen.press(.back)
        await until(5)
        try await Task.sleep(for: .milliseconds(200))
        screen.press(.recents)
        await until(7)
        #expect(lines() == ["-s emulator-5556 shell", "input keyevent 3 </dev/null", #"input text 'it'\''s $x' </dev/null"#, "input keyevent 279 </dev/null",
                            "input keyevent 4 </dev/null", "-s emulator-5556 shell", "input keyevent 187 </dev/null"])
        #expect(Set(AndroidScreen.Key.allCases.map(\.code)).count == AndroidScreen.Key.allCases.count)
    }

    /// Gerçek emülatör yerine, çağrıları yazan ve hazır kareler veren küçük bir betik kullanılır.
    @Test func gorunmeyenEmulatorunYayiniDurur() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kokpit-yayin-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func frame(_ width: Int) -> Data {
            Wire.frame(Wire.field(1, Wire.field(3, width) + Wire.field(4, 1)) + Wire.field(4, Data(repeating: 255, count: width * 4)))
        }
        try frame(2).write(to: folder.appending(path: "yayin"))
        try frame(3).write(to: folder.appending(path: "tek"))
        let tool = folder.appending(path: "curl"), log = folder.appending(path: "cagrilar"), path = folder.path(percentEncoded: false)
        try """
        #!/bin/sh
        case "$*" in
        *streamScreenshot) echo yayin >> '\(path)/cagrilar'; /bin/cat '\(path)/yayin'; exec /bin/sleep 60;;
        *getScreenshot) echo tek >> '\(path)/cagrilar'; /bin/cat '\(path)/tek';;
        *) exec /bin/cat;;
        esac
        """.write(to: tool, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path(percentEncoded: false))
        func calls() -> [Substring] { ((try? String(contentsOf: log, encoding: .utf8)) ?? "").split(separator: "\n") }
        func until(_ isDone: () -> Bool) async -> Bool {
            for _ in 0..<500 where !isDone() { try? await Task.sleep(for: .milliseconds(20)) }
            return isDone()
        }

        let screen = try AndroidScreen(endpoint: .init(port: 1, token: "ornek"), pixels: CGSize(width: 2, height: 1), directory: folder, tool: tool, pauseDelay: .milliseconds(300))
        defer { screen.stop() }
        let viewer = NSObject()
        var drawn: [Int] = []
        // İlk kare gelene kadar gösteren olmasa da yayın sürer.
        #expect(await until { screen.image != nil })
        screen.addViewer(viewer) { drawn.append($0.width) }
        try await Task.sleep(for: .milliseconds(600))
        #expect(!screen.isPaused && drawn == [2])
        #expect(await screen.current()?.width == 2)

        // Sekmeler arasında hızlıca gidip gelmek yayını kesmez.
        screen.removeViewer(viewer)
        screen.addViewer(viewer) { drawn.append($0.width) }
        try await Task.sleep(for: .milliseconds(600))
        #expect(!screen.isPaused && calls() == ["yayin"])

        screen.removeViewer(viewer)
        #expect(await until { screen.isPaused })
        // Yayının bilerek durdurulması bağlantının kopması değildir.
        try await Task.sleep(for: .milliseconds(200))
        #expect(!screen.hasEnded)
        // Claude görünmeyen cihaza bakınca eski kareyi değil yenisini alır.
        #expect(await screen.current()?.width == 3)
        #expect(screen.isPaused && screen.size.width == 3 && calls() == ["yayin", "tek"])

        screen.addViewer(viewer) { drawn.append($0.width) }
        #expect(!screen.isPaused)
        #expect(await until { screen.size.width == 2 })
        #expect(calls() == ["yayin", "tek", "yayin"] && drawn.last == 2)
    }

    @Test func dokunusCihazinYonuneCevrilir() {
        let size = CGSize(width: 101, height: 201)
        func place(_ rotation: Int) -> [Int] {
            let point = AndroidScreen.devicePoint(CGPoint(x: 0.25, y: 0), rotation: rotation, pixels: size)
            return [point.x, point.y]
        }
        #expect(place(0) == [25, 0])
        #expect(place(1) == [100, 50])
        #expect(place(2) == [75, 200])
        #expect(place(3) == [0, 150])
        let outside = AndroidScreen.devicePoint(CGPoint(x: -1, y: 3), rotation: 0, pixels: size)
        #expect(outside.x == 0 && outside.y == 200)
    }

    @Test func claudeDokunusuDikDurusaCevrilir() {
        let point = CGPoint(x: 0.25, y: 0)
        #expect(DeviceHub.upright(point, clockwise: 0) == point)
        #expect(DeviceHub.upright(point, clockwise: 90) == CGPoint(x: 0, y: 0.75))
        #expect(DeviceHub.upright(point, clockwise: 180) == CGPoint(x: 0.75, y: 1))
        #expect(DeviceHub.upright(point, clockwise: 270) == CGPoint(x: 1, y: 0.25))
    }

    @Test func adbKesilinceAcikEmulatorAcikKalir() throws {
        let found = [DeviceParser.android(avd: "Bir", config: [:]), DeviceParser.android(avd: "Iki", config: [:])]
        let open = DeviceParser.running(found, serials: ["Bir": "emulator-5554"], before: [], isListed: true) { _ in false }
        #expect(open.map(\.isRunning) == [true, false])
        // Liste alınamadı: durum korunur.
        #expect(DeviceParser.running(found, serials: [:], before: open, isListed: false) { _ in false }.map(\.serial) == ["emulator-5554", nil])
        // Liste boş geldi ama Kokpit'in açtığı süreç yaşıyor.
        #expect(DeviceParser.running(found, serials: [:], before: open, isListed: true) { $0 == "Bir" }.first?.isRunning == true)
        // Süreç de yoksa gerçekten kapanmıştır.
        #expect(DeviceParser.running(found, serials: [:], before: open, isListed: true) { _ in false }.contains(where: \.isRunning) == false)
        // Kendi kaydından bilinen emülatörün kaydı silinince, adb'ye sorulmamış olsa da kapalıdır.
        let recorded = DeviceParser.running(found, serials: ["Bir": "emulator-5554"], recorded: ["Bir"], before: [], isListed: false) { _ in false }
        #expect(recorded.first?.isRunning == true)
        #expect(DeviceParser.running(found, serials: [:], before: recorded, isListed: false) { _ in false }.contains(where: \.isRunning) == false)
        // İki emülatör art arda açılınca ikincisine aynı kapı verilmez.
        let port = try #require(DeviceHub.freePort(except: []))
        #expect(DeviceHub.freePort(except: [port]) != port)
    }

    @Test func yarimEkranGoruntusuKullanilmaz() throws {
        let bitmap = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(bitmap.representation(using: .png, properties: [:]))
        #expect(DeviceImage.isComplete(png))
        #expect(!DeviceImage.isComplete(png.dropLast(6)))
        #expect(!DeviceImage.isComplete(Data()))
    }

    @Test func ekranAlanaSigar() {
        #expect(ScreenFit.rect(CGSize(width: 100, height: 200), in: CGRect(x: 0, y: 0, width: 400, height: 400)) == CGRect(x: 100, y: 0, width: 200, height: 400))
    }

    @Test func calistirmaKomutuProjedenBulunur() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "kokpit-calistir-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        func write(_ name: String, _ text: String) throws {
            let file = root.appending(path: name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: file, atomically: true, encoding: .utf8)
        }
        func find(_ platform: DevicePlatform, _ folder: String) -> String? { RunCommandFinder.find(platform, in: root.appending(path: folder).path(percentEncoded: false)) }

        try write("rn/package.json", #"{"scripts":{"ios":"react-native run-ios","android":"react-native run-android"}}"#)
        #expect(find(.ios, "rn") == "npm run ios -- --udid {cihaz}")
        #expect(find(.android, "rn") == "ANDROID_SERIAL={cihaz} npm run android")
        try write("rn/yarn.lock", "")
        #expect(find(.ios, "rn") == "yarn ios --udid {cihaz}")

        try write("expo/package.json", #"{"dependencies":{"expo":"1"}}"#)
        #expect(find(.ios, "expo") == "npx expo run:ios --device {cihaz}")

        try write("flutter/apps/mobil uygulama/pubspec.yaml", "dependencies:\n  flutter:\n    sdk: flutter\n")
        #expect(find(.android, "flutter") == "cd 'apps/mobil uygulama' && flutter run -d {cihaz}")

        try write("yerli/Uygulama.xcodeproj/project.pbxproj", "IPHONEOS_DEPLOYMENT_TARGET = 26.0;")
        #expect(find(.ios, "yerli")?.contains("lockf -k \"$OUT/kokpit.lock\" xcodebuild -project Uygulama.xcodeproj -scheme Uygulama") == true)
        #expect(find(.android, "yerli") == nil)
        try write("mac/Uygulama.xcodeproj/project.pbxproj", "MACOSX_DEPLOYMENT_TARGET = 26.0;")
        #expect(find(.ios, "mac") == nil)

        try write("kotlin/gradlew", "")
        try write("kotlin/app/build.gradle.kts", "android { defaultConfig { applicationId = \"com.ornek.app\" } }")
        #expect(find(.android, "kotlin")?.contains(":app:installDebug") == true)
        #expect(find(.android, "kotlin")?.contains("-p com.ornek.app") == true)

        #expect(RunCommandFinder.fill("a {cihaz} b {cihaz}", device: "X") == "a X b X")
        #expect(RunCommandFinder.quoted("it's") == #"'it'\''s'"#)
    }

    @Test func goruntuDonerVeKuculur() throws {
        let image = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 40, pixelsHigh: 80, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                                  isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let png = try #require(image.representation(using: .png, properties: [:]))
        let turned = try #require(NSBitmapImageRep(data: DeviceImage.rotated(png, clockwise: 90)))
        #expect(turned.pixelsWide == 80 && turned.pixelsHigh == 40)
        #expect(try #require(DeviceImage.fitted(png, longSide: 20)).size == CGSize(width: 10, height: 20))
        #expect(try #require(DeviceImage.fitted(png, longSide: 200)).data == png)
    }
}
