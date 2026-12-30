import AppKit

/// Çalışan bir Android emülatörünün canlı ekranı ve girdileri.
///
/// Emülatörün gRPC arayüzü kullanılır. HTTP/2 bağlantısını `curl` kurar: biri ekran karelerini okur, biri dokunuş ve
/// tuşları gönderir. Erişim anahtarı yalnızca bu kullanıcının okuyabildiği bir dosyadan verilir, komut satırında görünmez.
@MainActor
@Observable
final class AndroidScreen {
    struct Endpoint: Equatable, Sendable {
        var port: Int
        var token: String
        /// adb'nin bu emülatöre verdiği ad.
        var serial: String?
    }

    /// Klavyesi kapalı (`hw.keyboard=no`) emülatörde Android'in tuş aygıtı yoktur; emülatöre gönderilen tuşlar sessizce kaybolur.
    /// Bu durumda tuşlar adb'nin açık tutulan kabuğundan gider; her tuşta yeni süreç açılmaz ve sıraları karışmaz.
    struct KeyShell: Sendable {
        var adb: URL
        var serial: String
    }

    /// Emülatörün tanıdığı tuş adları.
    enum Key: String, CaseIterable {
        case home = "GoHome", back = "GoBack", recents = "AppSwitch", enter = "Enter", tab = "Tab", backspace = "Backspace", delete = "Delete"
        case left = "ArrowLeft", right = "ArrowRight", up = "ArrowUp", down = "ArrowDown", paste = "Paste"

        /// Android'deki karşılığı (`KeyEvent.KEYCODE_…`).
        var code: Int {
            switch self {
            case .home: 3
            case .back: 4
            case .recents: 187
            case .enter: 66
            case .tab: 61
            case .backspace: 67
            case .delete: 112
            case .left: 21
            case .right: 22
            case .up: 19
            case .down: 20
            case .paste: 279
            }
        }
    }

    /// Son karenin boyutu; ilk kare gelene kadar sıfır.
    private(set) var size = CGSize.zero
    /// Emülatörün bildirdiği yön: 0 dik, 1 yatay, 2 ters, 3 ters yatay.
    private(set) var rotation = 0
    /// Bağlantı koptu.
    private(set) var hasEnded = false
    @ObservationIgnored private(set) var image: CGImage?
    @ObservationIgnored let endpoint: Endpoint
    @ObservationIgnored private let pixels: CGSize
    @ObservationIgnored private let header: URL
    @ObservationIgnored private var output: Process?
    @ObservationIgnored private var input: Process?
    @ObservationIgnored private var inputPipe: FileHandle?
    @ObservationIgnored private let keyShell: KeyShell?
    @ObservationIgnored private var keys: Process?
    @ObservationIgnored private var keyPipe: FileHandle?
    @ObservationIgnored private var viewers: [ObjectIdentifier: (CGImage) -> Void] = [:]
    /// Yayınların sırası: durdurulan yayının geç biten okuması yenisini bitmiş saymasın.
    @ObservationIgnored private var stream = 0
    @ObservationIgnored private var pausing: Task<Void, Never>?
    /// İstenen karenin uzun kenarı.
    private static let longSide = 1400
    /// Ekranı gösteren kalmayınca yayının sürdüğü süre; sekmeler arasında gidip gelirken durup başlamasın.
    @ObservationIgnored private let pauseDelay: Duration
    @ObservationIgnored private let tool: URL
    private static let format = Wire.field(1, 1) + Wire.field(3, longSide) + Wire.field(4, longSide)
    /// Ekran hiçbir yerde görünmediği için kareler alınmıyor. Dokunuş ve tuşlar yine gider.
    var isPaused: Bool { output == nil && !hasEnded }

    /// - keyShell: emülatörün klavyesi kapalıysa tuşların gideceği kabuk.
    /// - tool, pauseDelay: testler emülatör olmadan sınayabilsin diye değiştirilebilir.
    init(endpoint: Endpoint, pixels: CGSize, directory: URL, keyShell: KeyShell? = nil, tool: URL = URL(filePath: "/usr/bin/curl"), pauseDelay: Duration = .seconds(3)) throws {
        self.endpoint = endpoint
        self.pixels = pixels
        self.keyShell = keyShell
        self.tool = tool
        self.pauseDelay = pauseDelay
        header = directory.appending(path: "emulator-\(endpoint.port).header")
        let text = "authorization: Bearer \(endpoint.token)\ncontent-type: application/grpc\nte: trailers\n"
        guard FileManager.default.createFile(atPath: header.path(percentEncoded: false), contents: Data(text.utf8), attributes: [.posixPermissions: 0o600]) else {
            throw CocoaError(.fileWriteUnknown)
        }
        startOutput()
        startInput()
    }

    private func curl(_ rpc: String, _ arguments: [String]) -> Process {
        let process = Process()
        process.executableURL = tool
        process.arguments = ["-q", "-sS", "-N", "--noproxy", "*", "--http2-prior-knowledge", "-H", "@" + header.path(percentEncoded: false), "-X", "POST"] + arguments
            + ["http://127.0.0.1:\(endpoint.port)/android.emulation.control.EmulatorController/\(rpc)"]
        process.environment = [:]
        process.standardError = FileHandle.nullDevice
        return process
    }

    private func startOutput() {
        stream += 1
        let number = stream
        let process = curl("streamScreenshot", ["--data-binary", "@-"])
        let source = Pipe(), frames = Pipe()
        process.standardInput = source
        process.standardOutput = frames
        guard (try? process.run()) != nil else { hasEnded = true; return }
        output = process
        _ = fcntl(source.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? source.fileHandleForWriting.write(contentsOf: Wire.frame(Self.format))
        try? source.fileHandleForWriting.close()
        let latest = LatestFrame()
        let handle = frames.fileHandleForReading
        let thread = Thread { [weak self] in
            while let head = Self.read(5, from: handle) {
                let length = head.dropFirst().reduce(0) { $0 << 8 | Int($1) }
                guard length < 64 << 20, let message = Self.read(length, from: handle) else { break }
                guard let frame = Self.decode(message), latest.replace(with: frame) else { continue }
                // Arayüz yetişemezse aradaki kareler atlanır; hep en yenisi çizilir.
                DispatchQueue.main.async { if let self, self.stream == number, let frame = latest.take() { self.show(frame) } }
            }
            DispatchQueue.main.async { if let self, self.stream == number { self.hasEnded = true } }
        }
        thread.qualityOfService = .userInteractive
        thread.start()
    }

    private func startInput() {
        let process = curl("streamInputEvent", ["-T", "-", "-o", "/dev/null"])
        let source = Pipe()
        process.standardInput = source
        process.standardOutput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        input = process
        inputPipe = source.fileHandleForWriting
        // Emülatör kapanınca kopan boru uygulamayı sonlandırmasın.
        _ = fcntl(source.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    func stop() {
        pausing?.cancel()
        output?.terminate()
        input?.terminate()
        try? inputPipe?.close()
        keys?.terminate()
        try? keyPipe?.close()
        inputPipe = nil
        hasEnded = true
        try? FileManager.default.removeItem(at: header)
    }

    // MARK: Kareler

    struct Frame: @unchecked Sendable {
        var image: CGImage
        var rotation: Int
    }

    private final class LatestFrame: @unchecked Sendable {
        private let lock = NSLock()
        private var frame: Frame?

        /// Bekleyen kare yoktuysa `true`: çizim yeniden istenmelidir.
        func replace(with new: Frame) -> Bool {
            lock.withLock {
                defer { frame = new }
                return frame == nil
            }
        }

        func take() -> Frame? {
            lock.withLock {
                defer { frame = nil }
                return frame
            }
        }
    }

    private nonisolated static func read(_ count: Int, from handle: FileHandle) -> Data? {
        var data = Data()
        while data.count < count {
            guard let part = try? handle.read(upToCount: count - data.count), !part.isEmpty else { return nil }
            data.append(part)
        }
        return data
    }

    /// `Image` iletisi: 1 biçim (2 yön, 3 genişlik, 4 yükseklik), 4 RGBA pikseller.
    nonisolated static func decode(_ message: Data) -> Frame? {
        let fields = Wire.fields(message)
        guard case .bytes(let format)? = fields[1], case .bytes(let pixels)? = fields[4] else { return nil }
        let info = Wire.fields(format)
        guard case .number(let width)? = info[3], case .number(let height)? = info[4], width > 0, height > 0, width < 10_000, height < 10_000,
              pixels.count == Int(width * height * 4), let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        var rotation = 0
        if case .bytes(let value)? = info[2], case .number(let number)? = Wire.fields(value)[1] { rotation = Int(number & 3) }
        guard let image = CGImage(width: Int(width), height: Int(height), bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: Int(width) * 4,
                                  space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider,
                                  decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return Frame(image: image, rotation: rotation)
    }

    private func show(_ frame: Frame) {
        image = frame.image
        let new = CGSize(width: frame.image.width, height: frame.image.height)
        if size != new { size = new }
        if rotation != frame.rotation { rotation = frame.rotation }
        viewers.values.forEach { $0(frame.image) }
        pauseIfUnseen()
    }

    /// Ekranı gösteren bir görünüm. Yayın durduysa yeniden başlar.
    func addViewer(_ owner: AnyObject, _ draw: @escaping (CGImage) -> Void) {
        viewers[ObjectIdentifier(owner)] = draw
        if let image { draw(image) }
        pausing?.cancel()
        pausing = nil
        if isPaused { startOutput() }
    }

    func removeViewer(_ owner: AnyObject) {
        viewers[ObjectIdentifier(owner)] = nil
        pauseIfUnseen()
    }

    /// Ekranı gösteren yoksa yayını durdurur: emülatör her değişiklikte birkaç megabaytlık kare gönderir. İlk kare gelmeden
    /// durmaz; görünüm ancak ondan sonra kurulur.
    private func pauseIfUnseen() {
        guard viewers.isEmpty, image != nil, output != nil, !hasEnded, pausing == nil else { return }
        pausing = Task { [weak self, pauseDelay] in
            try? await Task.sleep(for: pauseDelay)
            guard !Task.isCancelled, let self else { return }
            self.pausing = nil
            guard self.viewers.isEmpty, !self.hasEnded else { return }
            self.stream += 1
            self.output?.terminate()
            self.output = nil
        }
    }

    /// Ekranın şu anki görüntüsü. Yayın durduysa emülatörden tek kare istenir; o da gelmezse eskisi verilmez, `nil` döner.
    func current() async -> CGImage? {
        if !isPaused, let image { return image }
        guard let frame = await call("getScreenshot", Self.format).flatMap(Self.decode(response:)) else { return nil }
        // Bu arada yayın başladıysa kareler oradan gelir.
        if isPaused || image == nil { show(frame) }
        return frame.image
    }

    /// Tek kare yanıtı: gRPC çerçevesi içinde `Image`.
    nonisolated static func decode(response: Data) -> Frame? { response.count > 5 ? decode(Data(response.dropFirst(5))) : nil }

    // MARK: Girdi

    /// Görüntüdeki yer (0…1, sol üstten) → cihazın dik duruştaki pikselleri.
    nonisolated static func devicePoint(_ point: CGPoint, rotation: Int, pixels: CGSize) -> (x: Int, y: Int) {
        let (x, y) = switch rotation {
        case 1: (1 - point.y, point.x)
        case 2: (1 - point.x, 1 - point.y)
        case 3: (point.y, 1 - point.x)
        default: (point.x, point.y)
        }
        return (Int((min(max(x, 0), 1) * (pixels.width - 1)).rounded()), Int((min(max(y, 0), 1) * (pixels.height - 1)).rounded()))
    }

    func touch(_ point: CGPoint, isDown: Bool) {
        let place = Self.devicePoint(point, rotation: rotation, pixels: pixels)
        let touch = Wire.field(1, place.x) + Wire.field(2, place.y) + Wire.field(4, isDown ? 1024 : 0) + Wire.field(7, 1)
        send(Wire.field(2, Wire.field(1, touch)))
    }

    /// Tuşa basıp bırakır.
    func press(_ key: Key) {
        if keyShell != nil { return runInShell("input keyevent \(key.code)") }
        send(Wire.field(1, Wire.field(2, 2) + Wire.field(4, key.rawValue)))
    }

    /// Emülatör klavyesi yalnızca ASCII yazar; öteki harfler panodan yapıştırılır.
    func type(_ text: String) async {
        // Android'in `input text` komutu "%s" yazısını boşluğa çevirir.
        if text.allSatisfy({ $0.isASCII && !$0.isNewline }), keyShell == nil || !text.contains("%s") {
            if keyShell != nil { return runInShell("input text '" + text.replacingOccurrences(of: "'", with: "'\\''") + "'") }
            send(Wire.field(1, Wire.field(5, text)))
            return
        }
        if await call("setClipboard", Wire.field(1, text)) != nil { press(.paste) }
    }

    private func runInShell(_ command: String) {
        let line = Data((command + " </dev/null\n").utf8)
        if let keyPipe, keys?.isRunning == true, (try? keyPipe.write(contentsOf: line)) != nil { return }
        // İlk tuş ya da adb'yi Android Studio, Unity yeniden başlattığı için kabuk kapandı.
        startKeys()
        try? keyPipe?.write(contentsOf: line)
    }

    private func startKeys() {
        guard let keyShell else { return }
        try? keyPipe?.close()
        keyPipe = nil
        let process = Process(), source = Pipe()
        process.executableURL = keyShell.adb
        process.arguments = ["-s", keyShell.serial, "shell"]
        process.environment = DeviceHub.environment
        process.standardInput = source
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return }
        keys = process
        keyPipe = source.fileHandleForWriting
        _ = fcntl(source.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
    }

    /// Android açılışını bitirdi mi. adb'ye sorulmaz; onu Android Studio ya da Unity yeniden başlatmış olabilir.
    func isBooted() async -> Bool {
        await call("getStatus", Data()).map(Self.isBooted) ?? false
    }

    /// `EmulatorStatus` yanıtındaki `booted` alanı.
    nonisolated static func isBooted(_ response: Data) -> Bool {
        guard response.count > 5, case .number(1) = Wire.fields(Data(response.dropFirst(5)))[3] else { return false }
        return true
    }

    /// Emülatörü düzgün kapatır. Sinyal gönderilirse emülatör çöker ve her seferinde çökme raporu bırakır.
    func powerOff() async -> Bool { await call("setVmState", Wire.field(1, 5)) != nil }

    /// `powerOff`un uygulama kapanırken kullanılanı: yanıtı bekler; en çok iki saniye sürer.
    func shutDown() -> Bool {
        let process = curl("setVmState", ["--max-time", "2", "--data-binary", "@-", "-o", "/dev/null"])
        let source = Pipe()
        process.standardInput = source
        process.standardOutput = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return false }
        _ = fcntl(source.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        try? source.fileHandleForWriting.write(contentsOf: Wire.frame(Wire.field(1, 5)))
        try? source.fileHandleForWriting.close()
        process.waitUntilExit()
        return process.terminationStatus == 0
    }

    /// Tek istek, tek yanıt. Yanıt gRPC çerçevesiyle döner; istek başarısızsa `nil`.
    private func call(_ rpc: String, _ message: Data) async -> Data? {
        let process = curl(rpc, ["--max-time", "5", "--data-binary", "@-"])
        return await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let source = Pipe(), result = Pipe()
                process.standardInput = source
                process.standardOutput = result
                guard (try? process.run()) != nil else { return continuation.resume(returning: nil) }
                _ = fcntl(source.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
                try? source.fileHandleForWriting.write(contentsOf: Wire.frame(message))
                try? source.fileHandleForWriting.close()
                let data = (try? result.fileHandleForReading.readToEnd()) ?? Data()
                process.waitUntilExit()
                continuation.resume(returning: process.terminationStatus == 0 ? data : nil)
            }
        }
    }

    private func send(_ event: Data) {
        try? inputPipe?.write(contentsOf: Wire.frame(event))
    }
}
