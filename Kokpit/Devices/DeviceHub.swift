import AppKit
import Darwin

/// iOS simülatörleri ve Android emülatörleri: listeler, başlatır, kapatır ve ekranlarına bağlanır. Projeler arasında ortaktır.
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
    private var chosenIDs: [DevicePlatform: VirtualDevice.ID] = [:]
    private(set) var simulators: [VirtualDevice.ID: KPSimulator] = [:]
    private(set) var screens: [VirtualDevice.ID: AndroidScreen] = [:]

    /// Claude'un son cihaz işlemi ve cihazları kullanıp kullanamayacağı.
    var agentActivity: [DevicePlatform: String] = [:]
    var allowsClaude = true

    /// Kokpit'in başlattığı cihazlar; uygulama kapanırken bunlar da kapatılır.
    @ObservationIgnored private var owned: Set<VirtualDevice.ID> = []
    @ObservationIgnored private var emulators: [VirtualDevice.ID: Process] = [:]
    @ObservationIgnored private var developerDirectory: String?
    @ObservationIgnored let defaults: UserDefaults
    @ObservationIgnored private let home = NSHomeDirectory()

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        for platform in DevicePlatform.allCases { chosenIDs[platform] = defaults.string(forKey: "device.\(platform.rawValue)") }
    }

    /// Seçili cihaz; seçilmediyse açık olan, o da yoksa listedeki ilk iPhone ya da Android cihazı.
    func chosen(_ platform: DevicePlatform) -> VirtualDevice? {
        let all = devices[platform] ?? []
        return all.first { $0.id == chosenIDs[platform] } ?? all.first(where: \.isRunning) ?? all.first
    }

    func choose(_ device: VirtualDevice) {
        chosenIDs[device.platform] = device.id
        defaults.set(device.id, forKey: "device.\(device.platform.rawValue)")
    }

    // MARK: Listeleme

    func refresh(_ platform: DevicePlatform) async {
        switch platform {
        case .ios: await refreshSimulators()
        case .android: await refreshEmulators()
        }
        isChecked.insert(platform)
        let running = Set((devices[platform] ?? []).filter(\.isRunning).map(\.id))
        for device in devices[platform] ?? [] where !running.contains(device.id) { forgetScreen(of: device.id) }
    }

    private func set(_ found: [VirtualDevice], _ reason: Missing?, _ platform: DevicePlatform) {
        if devices[platform] != found { devices[platform] = found }
        if missing[platform] != reason { missing[platform] = reason }
    }

    private func refreshSimulators() async {
        if developerDirectory == nil {
            let path = await run("/usr/bin/xcode-select", ["-p"]).text.trimmingCharacters(in: .whitespacesAndNewlines)
            // Yalnızca komut satırı araçları kuruluysa simülatör yoktur.
            developerDirectory = path.hasSuffix(".app/Contents/Developer") && FileManager.default.fileExists(atPath: path) ? path : nil
        }
        guard developerDirectory != nil else { return set([], .xcode, .ios) }
        let output = await simctl(["list", "devices", "available", "-j"])
        guard output.status == 0 else { return }
        let found = DeviceParser.simulators(output.data)
        set(found, found.isEmpty ? .noDevices : nil, .ios)
    }

    private func refreshEmulators() async {
        guard let sdk else { return set([], .androidStudio, .android) }
        let names = DeviceParser.avds(await run(sdk + "/emulator/emulator", ["-list-avds"]).text)
        var found = names.map { DeviceParser.android(avd: $0, config: config(of: $0)) }
        if !found.isEmpty {
            // Emülatörün kendi kaydı yeter; adb yalnızca kaydı burada olmayanları bulur.
            var serials = Self.records(in: records).reduce(into: [VirtualDevice.ID: String]()) { result, record in
                if let id = record["avd.id"], let port = record["port.serial"] { result[id] = "emulator-" + port }
            }
            let known = Set(serials.values)
            // Sekme açıkken bu yenileme üç saniyede bir çalışır. Seçili cihazın kaydı varsa adb hiç çağrılmaz; yoksa Unity gibi
            // başka sürüm adb kullanan programlarla sunucuyu sırayla kapatıp açarlar.
            let isKnown = chosen(.android).map { serials[$0.id] != nil } ?? false
            let list = isKnown ? Output(status: -1, data: Data(), error: "") : await adb(["devices"])
            for serial in DeviceParser.emulatorSerials(list.text) where !known.contains(serial) {
                let name = await adb(["-s", serial, "emu", "avd", "name"]).text.split(whereSeparator: \.isNewline).first.map { $0.trimmingCharacters(in: .whitespaces) }
                if let name { serials[name] = serial }
            }
            found = DeviceParser.running(found, serials: serials, before: devices[.android] ?? [], isListed: list.status == 0) {
                emulators[$0]?.isRunning == true
            }
        }
        set(found, found.isEmpty ? .noDevices : nil, .android)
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
        choose(device)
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
        guard let sdk, let port = Self.freePort() else { return }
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
            return
        }
        emulators[device.id] = process
        owned.insert(device.id)
        let deadline = ContinuousClock.now + .seconds(180)
        while ContinuousClock.now < deadline {
            try? await Task.sleep(for: .seconds(1))
            guard process.isRunning else {
                failure[device.id] = String(localized: "Emülatör açılmadan kapandı. Aynı cihaz Android Studio'da açıksa önce orada kapat.")
                emulators[device.id] = nil
                owned.remove(device.id)
                return
            }
            await refresh(.android)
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
        let isAsked = emulators[device.id]?.isRunning == true && screens[device.id]?.shutDown() == true
        forgetScreen(of: device.id)
        owned.remove(device.id)
        agentActivity[device.platform] = nil
        switch device.platform {
        case .ios: _ = await simctl(["shutdown", device.id])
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
                await refresh(.android)
            }
        }
        await refresh(device.platform)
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
        if let screen = screens[device.id], !screen.hasEnded { return screen }
        guard !stopping.contains(device.id) else { return nil }
        guard let endpoint = Self.endpoint(of: device.id, in: records) else { return nil }
        let screen = try? AndroidScreen(endpoint: endpoint, pixels: device.pixels, directory: RuntimeDirectory.make(beside: WorkspaceStore.defaultFileURL))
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
            return .init(port: port, token: token)
        }
        return nil
    }

    private static func freePort() -> Int? {
        for port in 8600..<8700 {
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
        if device.platform == .ios { simulators[device.id]?.press(.home) } else { screens[device.id]?.press("GoHome") }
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
    /// - prefersLive: Android'de paneldeki kareyi kullanır; dokunulan yer bu kareye göre hesaplanır ve adb'ye bağlı değildir.
    func screenshot(of device: VirtualDevice, prefersLive: Bool = false) async -> Data? {
        if device.platform == .android {
            let live = screens[device.id]?.image.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
            if prefersLive, let live { return live }
            let output = await adb(["-s", device.serial ?? "", "exec-out", "screencap", "-p"])
            return DeviceImage.isComplete(output.data) ? output.data : live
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
    private static var environment: [String: String] {
        var environment = ProcessInfo.processInfo.environment
        environment["ANTHROPIC_API_KEY"] = nil
        return environment
    }

    func simctl(_ arguments: [String], input: Data? = nil) async -> Output { await run("/usr/bin/xcrun", ["simctl"] + arguments, input: input) }

    func adb(_ arguments: [String]) async -> Output {
        guard let sdk else { return Output(status: -1, data: Data(), error: "") }
        return await run(sdk + "/platform-tools/adb", arguments)
    }

    private nonisolated func run(_ path: String, _ arguments: [String], input: Data? = nil) async -> Output {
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
