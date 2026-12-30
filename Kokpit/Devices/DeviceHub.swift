import AppKit
import Darwin

/// Bir projedeki Claude'un bir cihazdaki son işlemi.
struct DeviceUse: Equatable, Sendable {
    var text: String
    var sessionID: Session.ID
    var deviceID: VirtualDevice.ID
    var deviceName: String
    /// Sonraki işlemin numarası daha büyüktür.
    var order: Int
}

/// iOS simülatörleri ve Android emülatörleri: listeler, başlatır, kapatır ve ekranlarına bağlanır. Cihazlar Mac'indir, bütün
/// projelerde aynı listedir; hangilerinin sekmede açık olduğu ve Claude'un izni projeye aittir.
@MainActor
@Observable
final class DeviceHub {
    /// Platform bu Mac'te kullanılamıyorsa nedeni.
    enum Missing: Equatable { case xcode, androidStudio, noDevices }

    private(set) var devices: [DevicePlatform: [VirtualDevice]] = [:]
    private(set) var missing: [DevicePlatform: Missing] = [:]
    private(set) var isChecked: Set<DevicePlatform> = []
    private(set) var starting: Set<VirtualDevice.ID> = []
    /// Kapanan cihazlar. Emülatör kapanırken durumunu kaydeder; yirmi saniyeyi bulabilir.
    private(set) var stopping: Set<VirtualDevice.ID> = []
    var failure: [VirtualDevice.ID: String] = [:]
    private(set) var rotations: [VirtualDevice.ID: Int] = [:]
    private(set) var darkDevices: Set<VirtualDevice.ID> = []
    private(set) var simulators: [VirtualDevice.ID: KPSimulator] = [:]
    private(set) var screens: [VirtualDevice.ID: AndroidScreen] = [:]

    private(set) var uses: [Project.ID: [VirtualDevice.ID: DeviceUse]] = [:]
    /// Kullanıcının, Claude'un cihaz kullanmasını durdurduğu projeler.
    private(set) var stoppedProjects: Set<Project.ID> = []

    /// Kokpit'in başlattığı cihazlar; uygulama kapanırken bunlar da kapatılır.
    @ObservationIgnored private var owned: Set<VirtualDevice.ID> = []
    @ObservationIgnored private var emulators: [VirtualDevice.ID: Process] = [:]
    /// Açılan emülatörlere verilen gRPC kapıları. Emülatör kapısını birkaç saniye sonra açar; o arada başkasına verilmesin.
    @ObservationIgnored private var ports: [VirtualDevice.ID: Int] = [:]
    /// Yenilemelerin sırası: geç biten eski bir yenileme yenisinin sonucunu ezmesin.
    @ObservationIgnored private var refreshes: [DevicePlatform: (last: Int, applied: Int)] = [:]
    @ObservationIgnored private var refreshed: [DevicePlatform: ContinuousClock.Instant] = [:]
    /// Her Claude sekmesinin en son açtığı cihaz. Kullanıcı başka bir cihazın sekmesine geçince Claude'unki değişmez.
    @ObservationIgnored var agentDevices: [Session.ID: [DevicePlatform: VirtualDevice.ID]] = [:]
    @ObservationIgnored private var developerDirectory: String?
    @ObservationIgnored private let home = NSHomeDirectory()
    /// Süreçleri çalıştırır; testler gerçek simülatörlere dokunmasın diye değiştirilebilir.
    @ObservationIgnored private let runner: Runner

    init(runner: @escaping Runner = DeviceHub.launch) { self.runner = runner }

    func device(_ id: VirtualDevice.ID, _ platform: DevicePlatform) -> VirtualDevice? { devices[platform]?.first { $0.id == id } }

    /// Projenin son seçilen cihazı. Seçilmediyse ya da seçilen silindiyse `nil`: açık olan başka bir cihaz kendiliğinden alınmaz,
    /// çünkü başka bir projenin olabilir. Mac'te tek cihaz varsa seçim gerekmez.
    func chosen(_ platform: DevicePlatform, in project: Project) -> VirtualDevice? {
        let all = devices[platform] ?? []
        guard let id = project.deviceIDs?[platform.rawValue] else { return all.count == 1 ? all.first : nil }
        return all.first { $0.id == id }
    }

    // MARK: Claude'un kullanımı

    func allowsClaude(in projectID: Project.ID) -> Bool { !stoppedProjects.contains(projectID) }

    func setAllowsClaude(_ allows: Bool, in projectID: Project.ID) {
        if allows { stoppedProjects.remove(projectID) } else { stoppedProjects.insert(projectID) }
    }

    func note(_ text: String, on device: VirtualDevice, by sessionID: Session.ID, in projectID: Project.ID) {
        let order = (uses[projectID]?.values.map(\.order).max() ?? 0) + 1
        uses[projectID, default: [:]][device.id] = DeviceUse(text: text, sessionID: sessionID, deviceID: device.id, deviceName: device.name, order: order)
    }

    func forget(_ sessionID: Session.ID) { agentDevices[sessionID] = nil }

    /// Projenin panelinde gösterilecek işlem: o cihazdaki, yoksa projenin başka bir cihazındaki en yenisi.
    func activity(on deviceID: VirtualDevice.ID?, in project: Project, store: WorkspaceStore) -> DeviceUse? {
        let active = (uses[project.id] ?? [:]).values.filter { isActive($0, in: project, store: store) }
        return active.first { $0.deviceID == deviceID } ?? active.max { $0.order < $1.order }
    }

    /// İşlem yalnızca o Claude çalışırken gösterilir. Hook'lar kurulamadıysa turun bittiği bilinmez, satır kalır.
    private func isActive(_ use: DeviceUse, in project: Project, store: WorkspaceStore) -> Bool {
        guard project.sessions.contains(where: { $0.id == use.sessionID }) else { return false }
        if store.hookContext == nil { return true }
        switch store.status(of: use.sessionID) {
        case .working, .waiting: return true
        case .idle, .done: return false
        }
    }

    /// Cihazlar kapatılmadan önce sorulacaksa nedeni. Tek cihaz, başka kimse kullanmıyorsa sorulmadan kapanır.
    func stopWarning(_ devices: [VirtualDevice], in projectID: Project.ID, store: WorkspaceStore) -> String? {
        let lines = devices.compactMap { device -> String? in
            let busy = store.projects.first { project in uses[project.id]?[device.id].map { isActive($0, in: project, store: store) } == true }
            if let busy { return String(localized: "\(device.name): \(busy.name) projesindeki Claude şu an kullanıyor.") }
            // Sekmesini kapatmış proje cihazı hâlâ hatırlar ama kullanmıyordur.
            let other = store.projects.first { $0.id != projectID && store.side(of: $0).tabs.contains(.device(device.platform, device.id)) }
            return other.map { String(localized: "\(device.name): \($0.name) projesinde de açık.") }
        }
        if !lines.isEmpty { return lines.joined(separator: "\n") }
        return devices.count > 1 ? devices.map(\.name).joined(separator: ", ") : nil
    }

    // MARK: Listeleme

    /// - id: panelde görünen cihaz.
    /// - quiet: adb'ye hiç sorulmaz; yalnızca sekmelerin işaretleri için yenilenirken.
    func refresh(_ platform: DevicePlatform, showing id: VirtualDevice.ID? = nil, quiet: Bool = false) async {
        refreshed[platform] = .now
        let number = (refreshes[platform]?.last ?? 0) + 1
        refreshes[platform] = (number, refreshes[platform]?.applied ?? 0)
        let (found, reason): ([VirtualDevice], Missing?)
        switch platform {
        case .ios:
            guard let result = await listSimulators() else {
                isChecked.insert(platform)
                return
            }
            (found, reason) = result
        case .android: (found, reason) = await listEmulators(showing: id, quiet: quiet)
        }
        guard let state = refreshes[platform], number > state.applied else { return }
        refreshes[platform] = (state.last, number)
        if devices[platform] != found { devices[platform] = found }
        if missing[platform] != reason { missing[platform] = reason }
        isChecked.insert(platform)
        let running = Set((devices[platform] ?? []).filter(\.isRunning).map(\.id))
        for device in devices[platform] ?? [] where !running.contains(device.id) { forgetScreen(of: device.id) }
    }

    /// Şeritteki cihaz sekmelerinin işaretleri için: panel o platformu zaten yeniliyorsa bir şey yapmaz.
    func refreshIfStale(_ platform: DevicePlatform) async {
        if let last = refreshed[platform], ContinuousClock.now - last < .seconds(8) { return }
        await refresh(platform, quiet: true)
    }

    /// `nil`: liste alınamadı, eskisi kalır.
    private func listSimulators() async -> ([VirtualDevice], Missing?)? {
        if developerDirectory == nil {
            let path = await run("/usr/bin/xcode-select", ["-p"]).text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Yalnızca komut satırı araçları kuruluysa simülatör yoktur.
            developerDirectory = path.hasSuffix(".app/Contents/Developer") && FileManager.default.fileExists(atPath: path) ? path : nil
        }
        guard developerDirectory != nil else { return ([], .xcode) }
        let output = await simctl(["list", "devices", "available", "-j"])
        guard output.status == 0 else { return nil }
        let found = DeviceParser.simulators(output.data)
        return (found, found.isEmpty ? .noDevices : nil)
    }

    private func listEmulators(showing id: VirtualDevice.ID?, quiet: Bool) async -> ([VirtualDevice], Missing?) {
        guard let sdk else { return ([], .androidStudio) }
        let names = DeviceParser.avds(await run(sdk + "/emulator/emulator", ["-list-avds"]).text)
        var found = names.map { DeviceParser.android(avd: $0, config: config(of: $0)) }
        if !found.isEmpty {
            // Emülatörün kendi kaydı yeter; adb yalnızca kaydı burada olmayanları bulur.
            var serials = Self.records(in: records).reduce(into: [VirtualDevice.ID: String]()) { result, record in
                if let id = record["avd.id"], let port = record["port.serial"] { result[id] = "emulator-" + port }
            }
            let known = Set(serials.values), recorded = Set(serials.keys)
            // Sekme açıkken bu yenileme üç saniyede bir çalışır. Görünen cihazın kaydı varsa adb hiç çağrılmaz; yoksa Unity gibi
            // başka sürüm adb kullanan programlarla sunucuyu sırayla kapatıp açarlar.
            let isKnown = id.map { serials[$0] != nil } ?? false
            let list = quiet || isKnown ? Output(status: -1, data: Data(), error: "") : await adb(["devices"])
            for serial in DeviceParser.emulatorSerials(list.text) where !known.contains(serial) {
                let name = await adb(["-s", serial, "emu", "avd", "name"]).text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) }
                if let name { serials[name] = serial }
            }
            found = DeviceParser.running(found, serials: serials, recorded: recorded, before: devices[.android] ?? [], isListed: list.status == 0) {
                emulators[$0]?.isRunning == true
            }
        }
        return (found, found.isEmpty ? .noDevices : nil)
    }

    /// Android SDK'sının klasörü; emülatör ve adb kurulu değilse `nil`.
    var sdk: String? {
        let environment = ProcessInfo.processInfo.environment
        return [environment["ANDROID_HOME"], environment["ANDROID_SDK_ROOT"], home + "/Library/Android/sdk"].compactMap(\.self).first { path in
            ["/emulator/emulator", "/platform-tools/adb"].allSatisfy { FileManager.default.isExecutableFile(atPath: path + $0) }
        }
    }

    private func config(of avd: String) -> [String: String] {
        let root = ProcessInfo.processInfo.environment["ANDROID_AVD_HOME"] ?? home + "/.android/avd"
        let pointer = DeviceParser.ini((try? String(contentsOfFile: "\(root)/\(avd).ini", encoding: .utf8)) ?? "")
        let folder = pointer["path"] ?? "\(root)/\(avd).avd"
        return pointer.merging(DeviceParser.ini((try? String(contentsOfFile: folder + "/config.ini", encoding: .utf8)) ?? "")) { $1 }
    }

    // MARK: Açma ve kapatma

    func start(_ device: VirtualDevice) async {
        guard !starting.contains(device.id), !stopping.contains(device.id) else { return }
        failure[device.id] = nil
        starting.insert(device.id)
        defer { starting.remove(device.id) }
        switch device.platform {
        case .ios:
            let output = await simctl(["boot", device.id])
            if output.status == 0 {
                owned.insert(device.id)
            } else if !output.error.contains("current state: Booted") {
                failure[device.id] = String(localized: "Simülatör açılamadı: \(output.error.trimmingCharacters(in: .whitespacesAndNewlines))")
            }
            await refresh(.ios)
            if failure[device.id] == nil { _ = await simctl(["bootstatus", device.id]) }
        case .android: await startEmulator(device)
        }
    }

    private func startEmulator(_ device: VirtualDevice) async {
        guard let sdk else { return }
        guard let port = Self.freePort(except: Set(ports.values)) else {
            failure[device.id] = String(localized: "Emülatör başlatılamadı: boş bağlantı kapısı yok.")
            return
        }
        ports[device.id] = port
        let process = Process()
        process.executableURL = URL(filePath: sdk + "/emulator/emulator")
        // `-gpu host` olmadan görüntü işlemciyle çizilir ve kareler çok yavaş gelir.
        process.arguments = ["@" + device.id, "-no-window", "-gpu", "host", "-no-boot-anim", "-grpc", "\(port)", "-grpc-use-token"]
        process.environment = Self.environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do { try process.run() } catch {
            failure[device.id] = String(localized: "Emülatör başlatılamadı: \(error.localizedDescription)")
            ports[device.id] = nil
            return
        }
        emulators[device.id] = process
        owned.insert(device.id)
        let deadline = ContinuousClock.now + .seconds(180)
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: .seconds(1))
            // Açılırken Kokpit'ten kapatıldı.
            guard emulators[device.id] === process else { return }
            guard process.isRunning else {
                failure[device.id] = String(localized: "Emülatör açılmadan kapandı. Aynı cihaz Android Studio'da açıksa önce orada kapat.")
                emulators[device.id] = nil
                ports[device.id] = nil
                owned.remove(device.id)
                return
            }
            await refresh(.android, showing: device.id)
            guard let serial = devices[.android]?.first(where: { $0.id == device.id })?.serial else { continue }
            if let screen = screen(of: device) {
                if await screen.isBooted() { return }
            } else if await adb(["-s", serial, "shell", "getprop", "sys.boot_completed"]).text.contains("1") {
                return
            }
        }
        failure[device.id] = String(localized: "Emülatör üç dakikada açılmadı.")
    }

    func stop(_ device: VirtualDevice) async {
        guard stopping.insert(device.id).inserted else { return }
        defer { stopping.remove(device.id) }
        failure[device.id] = nil
        let isOwn = emulators[device.id]?.isRunning == true
        let isAsked = isOwn ? await screens[device.id]?.powerOff() == true : false
        forgetScreen(of: device.id)
        for project in uses.keys { uses[project]?[device.id] = nil }
        var problem = ""
        switch device.platform {
        case .ios:
            let output = await simctl(["shutdown", device.id])
            if output.status != 0 { problem = output.error.trimmingCharacters(in: .whitespacesAndNewlines) }
        case .android:
            // Kokpit'in açtığı süreç doğrudan kapatılır; başkasının açtığına adb ile söylenir.
            if let process = emulators.removeValue(forKey: device.id), process.isRunning {
                for _ in 0..<90 where isAsked && process.isRunning { try? await Task.sleep(for: .milliseconds(500)) }
                if process.isRunning { process.terminate() }
            } else if let serial = device.serial {
                _ = await adb(["-s", serial, "emu", "kill"])
            }
            // Kapanırken durumunu kaydeder; bu birkaç saniye sürer.
            for _ in 0..<20 where devices[.android]?.first(where: { $0.id == device.id })?.isRunning == true {
                try? await Task.sleep(for: .seconds(1))
                await refresh(.android, showing: device.id)
            }
        }
        await refresh(device.platform, showing: device.id)
        if self.device(device.id, device.platform)?.isRunning == true {
            failure[device.id] = problem.isEmpty ? String(localized: "\(device.name) kapanmadı. Açıldığı programdan kapatmayı dene.")
                : String(localized: "\(device.name) kapatılamadı: \(problem)")
        } else {
            owned.remove(device.id)
            ports[device.id] = nil
        }
    }

    private func forgetScreen(of id: VirtualDevice.ID) {
        if simulators[id] != nil { simulators[id] = nil }
        if let screen = screens.removeValue(forKey: id) { screen.stop() }
        if rotations[id] != nil { rotations[id] = nil }
    }

    /// Uygulama kapanırken: yalnızca Kokpit'in açtığı cihazlar kapatılır.
    func shutdown() {
        for (id, process) in emulators where process.isRunning {
            if screens[id]?.shutDown() != true { process.terminate() }
        }
        for screen in screens.values { screen.stop() }
        for id in owned where devices[.ios]?.contains(where: { $0.id == id }) == true {
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/xcrun")
            process.arguments = ["simctl", "shutdown", id]
            process.environment = Self.environment
            try? process.run()
        }
    }

    // MARK: Ekran

    func simulator(of device: VirtualDevice) throws -> KPSimulator {
        if let simulator = simulators[device.id] { return simulator }
        guard let id = UUID(uuidString: device.id), let developerDirectory else { throw CocoaError(.fileNoSuchFile) }
        let simulator = try KPSimulator(udid: id, developerDir: developerDirectory)
        simulators[device.id] = simulator
        return simulator
    }

    /// Emülatörün ekranı; emülatör Kokpit dışında, erişim anahtarı olmadan açıldıysa `nil`.
    @discardableResult
    func screen(of device: VirtualDevice) -> AndroidScreen? {
        let last = screens[device.id]
        if let last, !last.hasEnded, !last.isPaused { return last }
        guard !stopping.contains(device.id) else { return nil }
        guard let endpoint = Self.endpoint(of: device.id, in: records) else { return nil }
        // Yayını durmuş ekran, emülatörün bu arada kapanıp yeniden açıldığını kendisi fark etmez.
        if let last, !last.hasEnded, last.endpoint == endpoint { return last }
        last?.stop()
        let keyShell = device.hasKeyboard ? nil : sdk.flatMap { sdk in
            endpoint.serial.map { AndroidScreen.KeyShell(adb: URL(filePath: sdk + "/platform-tools/adb"), serial: $0) }
        }
        let screen = try? AndroidScreen(endpoint: endpoint, pixels: device.pixels, directory: RuntimeDirectory.make(beside: WorkspaceStore.defaultFileURL),
                                        keyShell: keyShell)
        screens[device.id] = screen
        return screen
    }

    /// Çalışan emülatörlerin kendi kayıtlarını yazdığı klasör.
    private var records: String { home + "/Library/Caches/TemporaryItems/avd/running" }

    /// Çalışan emülatörlerin kayıtları. Süreci ölmüş olanlar atlanır.
    static func records(in folder: String) -> [[String: String]] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).compactMap { name in
            guard name.hasPrefix("pid_"), name.hasSuffix(".ini"), let pid = Int32(name.dropFirst(4).dropLast(4)), kill(pid, 0) == 0,
                  let text = try? String(contentsOfFile: folder + "/" + name, encoding: .utf8) else { return nil }
            return DeviceParser.ini(text)
        }
    }

    /// Emülatörün kaydındaki gRPC kapısı ve anahtarı.
    static func endpoint(of avd: String, in folder: String) -> AndroidScreen.Endpoint? {
        for values in records(in: folder) {
            guard values["avd.id"] == avd || values["avd.name"] == avd, let port = values["grpc.port"].flatMap(Int.init),
                  let token = values["grpc.token"], !token.isEmpty, token.allSatisfy({ $0.isASCII && !$0.isWhitespace }) else { continue }
            return .init(port: port, token: token, serial: values["port.serial"].map { "emulator-" + $0 })
        }
        return nil
    }

    /// - except: açılmakta olan emülatörlere ayrılmış kapılar.
    static func freePort(except reserved: Set<Int>) -> Int? {
        for port in 8600..<8700 where !reserved.contains(port) {
            let socket = Darwin.socket(AF_INET, SOCK_STREAM, 0)
            guard socket >= 0 else { return nil }
            defer { close(socket) }
            var address = sockaddr_in()
            address.sin_family = sa_family_t(AF_INET)
            address.sin_port = in_port_t(port).bigEndian
            address.sin_addr.s_addr = inet_addr("127.0.0.1")
            let isFree = withUnsafePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.bind(socket, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0 }
            }
            if isFree { return port }
        }
        return nil
    }

    // MARK: Denetimler

    func goHome(_ device: VirtualDevice) {
        if device.platform == .ios { simulators[device.id]?.press(.home) } else { screens[device.id]?.press(.home) }
    }

    func toggleKeyboard(_ device: VirtualDevice) { simulators[device.id]?.toggleKeyboard() }

    /// Cihazı saat yönünde çeyrek tur çevirir.
    func rotate(_ device: VirtualDevice) async {
        let degrees = (rotations[device.id, default: 0] + 90) % 360
        if device.platform == .ios {
            simulators[device.id]?.rotate(to: degrees)
            rotations[device.id] = degrees
        } else if let serial = device.serial {
            // Otomatik döndürme kapalıysa uygulamalar yan dönmez.
            _ = await adb(["-s", serial, "shell", "settings", "put", "system", "accelerometer_rotation", "1"])
            _ = await adb(["-s", serial, "emu", "rotate"])
        }
    }

    func readAppearance(_ device: VirtualDevice) async {
        let text = device.platform == .ios ? await simctl(["ui", device.id, "appearance"]).text
            : await adb(["-s", device.serial ?? "", "shell", "cmd", "uimode", "night"]).text
        setDark(device, text.contains("dark") || text.contains("yes"))
    }

    func toggleAppearance(_ device: VirtualDevice) async {
        let dark = !darkDevices.contains(device.id)
        if device.platform == .ios {
            _ = await simctl(["ui", device.id, "appearance", dark ? "dark" : "light"])
        } else {
            _ = await adb(["-s", device.serial ?? "", "shell", "cmd", "uimode", "night", dark ? "yes" : "no"])
        }
        setDark(device, dark)
    }

    private func setDark(_ device: VirtualDevice, _ dark: Bool) {
        if dark { darkDevices.insert(device.id) } else { darkDevices.remove(device.id) }
    }

    /// Ekranın o anki PNG görüntüsü, kullanıcının gördüğü yönde.
    /// - prefersLive: Android'de emülatörün kendi karesini kullanır; dokunulan yer bu kareye göre hesaplanır ve adb'ye bağlı değildir.
    func screenshot(of device: VirtualDevice, prefersLive: Bool = false) async -> Data? {
        if device.platform == .android {
            func live() async -> Data? {
                await screen(of: device)?.current().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
            }
            if prefersLive, let live = await live() { return live }
            let output = await adb(["-s", device.serial ?? "", "exec-out", "screencap", "-p"])
            return DeviceImage.isComplete(output.data) ? output.data : await live()
        }
        let file = RuntimeDirectory.make(beside: WorkspaceStore.defaultFileURL).appending(path: "simulator-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        guard await simctl(["io", device.id, "screenshot", file.path(percentEncoded: false)]).status == 0, let data = try? Data(contentsOf: file) else { return nil }
        return DeviceImage.rotated(data, clockwise: rotations[device.id, default: 0])
    }

    // MARK: Süreçler

    struct Output: Sendable {
        var status: Int32
        var data: Data
        var error: String
        var text: String { String(decoding: data, as: UTF8.self) }
    }

    /// Uygulamanın ortamı, API anahtarı çıkarılmış olarak.
    static var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["ANTHROPIC_API_KEY"] = nil
        return environment
    }

    func simctl(_ arguments: [String], input: Data? = nil) async -> Output { await run("/usr/bin/xcrun", ["simctl"] + arguments, input: input) }

    func adb(_ arguments: [String]) async -> Output {
        guard let sdk else { return Output(status: -1, data: Data(), error: "") }
        return await run(sdk + "/platform-tools/adb", arguments)
    }

    typealias Runner = @Sendable (_ path: String, _ arguments: [String], _ input: Data?) async -> Output

    private func run(_ path: String, _ arguments: [String], input: Data? = nil) async -> Output { await runner(path, arguments, input) }

    private nonisolated static func launch(_ path: String, _ arguments: [String], input: Data?) async -> Output {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(filePath: path)
                process.arguments = arguments
                var environment = ProcessInfo.processInfo.environment
                environment["ANTHROPIC_API_KEY"] = nil
                // Uygulama Dock'tan açılınca dil ayarı gelmez; `simctl pbcopy` o zaman ğ, ş gibi harfleri bozar.
                environment["LC_ALL"] = "en_US.UTF-8"
                process.environment = environment
                // Hata çıktısı dosyaya yazılır: adb'nin arka plan sunucusu boruyu açık tutup okumayı bekletebilirdi.
                let folder = FileManager.default.temporaryDirectory
                let out = folder.appending(path: "kokpit-\(UUID().uuidString).out"), err = folder.appending(path: "kokpit-\(UUID().uuidString).err")
                defer { for file in [out, err] { try? FileManager.default.removeItem(at: file) } }
                for file in [out, err] {
                    FileManager.default.createFile(atPath: file.path(percentEncoded: false), contents: nil, attributes: [.posixPermissions: 0o600])
                }
                process.standardOutput = try? FileHandle(forWritingTo: out)
                process.standardError = try? FileHandle(forWritingTo: err)
                let source = Pipe()
                process.standardInput = input == nil ? FileHandle.nullDevice : source
                let done = DispatchSemaphore(value: 0)
                process.terminationHandler = { _ in done.signal() }
                do { try process.run() } catch {
                    return continuation.resume(returning: Output(status: -1, data: Data(), error: error.localizedDescription))
                }
                if let input {
                    try? source.fileHandleForWriting.write(contentsOf: input)
                    try? source.fileHandleForWriting.close()
                }
                done.wait()
                continuation.resume(returning: Output(status: process.terminationStatus, data: (try? Data(contentsOf: out)) ?? Data(),
                                                      error: (try? String(contentsOf: err, encoding: .utf8)) ?? ""))
            }
        }
    }
}

/// Ekran görüntüsünü döndürür ve küçültür.
enum DeviceImage {
    /// adb aktarımın ortasında kapanırsa PNG yarım kalır; açılır ama altı siyahtır. Tam dosya IEND parçasıyla biter.
    static func isComplete(_ png: Data) -> Bool {
        png.starts(with: [0x89, 0x50, 0x4E, 0x47]) && png.suffix(8).starts(with: Data("IEND".utf8))
    }

    static func rotated(_ png: Data, clockwise degrees: Int) -> Data {
        guard degrees % 360 != 0, let image = NSBitmapImageRep(data: png)?.cgImage else { return png }
        return draw(image, degrees: degrees, scale: 1) ?? png
    }

    /// Uzun kenarı `longSide` pikseli aşmayan PNG ve boyutu.
    static func fitted(_ png: Data, longSide: CGFloat) -> (data: Data, size: CGSize)? {
        guard let image = NSBitmapImageRep(data: png)?.cgImage else { return nil }
        let scale = min(1, longSide / CGFloat(max(image.width, image.height)))
        let size = CGSize(width: (CGFloat(image.width) * scale).rounded(), height: (CGFloat(image.height) * scale).rounded())
        guard scale < 1 else { return (png, size) }
        return draw(image, degrees: 0, scale: scale).map { ($0, size) }
    }

    private static func draw(_ image: CGImage, degrees: Int, scale: CGFloat) -> Data? {
        let width = (CGFloat(image.width) * scale).rounded(), height = (CGFloat(image.height) * scale).rounded()
        let isSideways = degrees % 180 != 0
        let size = isSideways ? CGSize(width: height, height: width) : CGSize(width: width, height: height)
        guard let context = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.translateBy(x: size.width / 2, y: size.height / 2)
        context.rotate(by: -CGFloat(degrees) * .pi / 180)
        context.draw(image, in: CGRect(x: -width / 2, y: -height / 2, width: width, height: height))
        return context.makeImage().flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }
}
