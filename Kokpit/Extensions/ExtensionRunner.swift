import Foundation
import Synchronization

/// Tek bir eklentinin programı: başlatır, iletilerini okur, kapanırsa artan aralıklarla yeniden başlatır.
@MainActor
@Observable
final class ExtensionRunner: Identifiable {
    enum State: Equatable {
        case stopped
        case running(since: Date)
        /// Program kapandı; `retry` zamanında yeniden başlatılır.
        case exited(String, retry: Date)
        /// Başlatılamadı (program yok, çalıştırılamıyor). Eklenti dosyası düzelince yeniden denenir.
        case failed(String)
    }

    private(set) var manifest: ExtensionManifest
    private(set) var state: State = .stopped
    private(set) var status: ExtensionStatus?
    private(set) var panel: ExtensionPanel?
    private(set) var commands: [ExtensionAction] = []
    /// Hata çıktısının son satırları; eklenti neden çalışmadığını burada anlatır.
    private(set) var log: [String] = []

    nonisolated var id: String { identifier }
    private nonisolated let identifier: String
    var isRunning: Bool { if case .running = state { true } else { false } }
    /// Durduruldu ama programı henüz çıkmadı.
    var isStopping: Bool { !wantsRun && process != nil }

    @ObservationIgnored var onNotify: ((String, String) -> Void)?
    @ObservationIgnored private var process: Process?
    @ObservationIgnored private var input: FileHandle?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var wantsRun = false
    @ObservationIgnored private var restartsNow = false
    @ObservationIgnored private var failures = 0
    @ObservationIgnored private var startedAt = Date.distantPast
    @ObservationIgnored private var retryTask: Task<Void, Never>?
    @ObservationIgnored private var notices: [Date] = []
    @ObservationIgnored private let environment: [String: String]
    @ObservationIgnored private let appVersion: String
    @ObservationIgnored private let language: String

    /// Art arda kapanan programın yeniden başlatılmadan önce beklediği süreler.
    static let retryDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(5), .seconds(10), .seconds(30), .seconds(60)]
    static let logLimit = 50

    init(manifest: ExtensionManifest, environment: [String: String] = ProcessInfo.processInfo.environment,
         appVersion: String = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
         language: String = Bundle.main.preferredLocalizations.first ?? "en") {
        self.manifest = manifest
        identifier = manifest.id
        self.environment = environment
        self.appVersion = appVersion
        self.language = language
    }

    // MARK: Yaşam döngüsü

    func start() {
        wantsRun = true
        guard process == nil else {
            // Kapatılmakta olan program çıkınca hemen yeniden başlar.
            if input == nil { restartsNow = true }
            return
        }
        retryTask?.cancel()
        retryTask = nil
        failures = 0
        launch()
    }

    /// Önce girdisi kapanır: eklenti bunu görüp kendisi çıkar. Çıkmazsa önce SIGTERM, sonra SIGKILL gönderilir.
    func stop(grace: Duration = .seconds(2)) {
        guard let process = close() else { return }
        Task {
            try? await Task.sleep(for: grace)
            guard process.isRunning else { return }
            process.terminate()
            try? await Task.sleep(for: .seconds(3))
            if process.isRunning { kill(process.processIdentifier, SIGKILL) }
        }
    }

    /// Kokpit kapanırken: `stop` ile aynı sıra, ama uygulama birazdan biteceği için beklenerek yapılır. Bütün eklentilerin
    /// girdisi aynı anda kapanır; hepsi hemen çıkarsa bekleme olmaz.
    static func stopAndWait(_ runners: [ExtensionRunner], grace: Duration = .seconds(2), termination: Duration = .seconds(1)) {
        let processes = runners.compactMap { $0.close() }
        func wait(_ duration: Duration) {
            let deadline = ContinuousClock.now + duration
            while processes.contains(where: \.isRunning), .now < deadline { usleep(10_000) }
        }
        wait(grace)
        for process in processes where process.isRunning { process.terminate() }
        wait(termination)
        for process in processes where process.isRunning { kill(process.processIdentifier, SIGKILL) }
    }

    /// Programın girdisini kapatır ve durumu temizler; çalışan program varsa onu döner.
    private func close() -> Process? {
        wantsRun = false
        restartsNow = false
        retryTask?.cancel()
        retryTask = nil
        clear()
        state = .stopped
        try? input?.close()
        input = nil
        return process
    }

    func restart() {
        wantsRun = true
        failures = 0
        retryTask?.cancel()
        retryTask = nil
        if let process {
            restartsNow = true
            try? input?.close()
            input = nil
            process.terminate()
        } else {
            launch()
        }
    }

    /// Tanım değiştiyse (program, argümanlar, ad) yenisini alır; program değiştiyse çalışan yeniden başlar.
    func update(_ manifest: ExtensionManifest) {
        guard manifest != self.manifest else { return }
        let relaunch = manifest.run != self.manifest.run || manifest.directory != self.manifest.directory
        self.manifest = manifest
        if relaunch && wantsRun { restart() }
    }

    private func launch() {
        guard let executable = manifest.executable(searchPath: ExtensionManifest.searchPath(from: environment)) else {
            state = .failed(String(localized: "Program bulunamadı: \(manifest.run.first ?? "")"))
            return
        }
        let process = Process()
        process.executableURL = executable
        process.arguments = Array(manifest.run.dropFirst())
        process.currentDirectoryURL = manifest.directory
        process.environment = Self.processEnvironment(for: manifest, base: environment)
        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr
        // Uçlar Kokpit'in başlattığı öteki programlara geçmesin: terminal sekmesindeki kabuk yazma ucunun kopyasını tutarsa
        // eklenti, girdisi kapanınca dosya sonunu görmez.
        for pipe in [stdin, stdout, stderr] {
            for handle in [pipe.fileHandleForReading, pipe.fileHandleForWriting] { _ = fcntl(handle.fileDescriptor, F_SETFD, FD_CLOEXEC) }
        }
        // Eklenti girdisini kapatmışken yazılırsa Kokpit SIGPIPE ile kapanmasın; yazma hata döner.
        _ = fcntl(stdin.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)

        generation += 1
        let generation = generation
        let messages = LineReader()
        stdout.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let lines = messages.append(chunk)
            guard !lines.isEmpty else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.receive(lines, generation: generation) } }
        }
        let errors = LineReader(limit: 64 << 10)
        stderr.fileHandleForReading.readabilityHandler = { handle in
            let chunk = handle.availableData
            guard !chunk.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            let lines = errors.append(chunk)
            guard !lines.isEmpty else { return }
            DispatchQueue.main.async { MainActor.assumeIsolated { self.record(lines, generation: generation) } }
        }
        process.terminationHandler = { process in
            let code = process.terminationStatus
            let signaled = process.terminationReason == .uncaughtSignal
            DispatchQueue.main.async { MainActor.assumeIsolated { self.exited(code: code, signaled: signaled, generation: generation) } }
        }
        do {
            try process.run()
        } catch {
            stdout.fileHandleForReading.readabilityHandler = nil
            stderr.fileHandleForReading.readabilityHandler = nil
            state = .failed(String(localized: "Başlatılamadı: \(error.localizedDescription)"))
            return
        }
        self.process = process
        input = stdin.fileHandleForWriting
        startedAt = Date()
        state = .running(since: startedAt)
        send(.hello(version: appVersion, language: language))
    }

    private func exited(code: Int32, signaled: Bool, generation: Int) {
        guard generation == self.generation, process != nil else { return }
        process = nil
        try? input?.close()
        input = nil
        clear()
        if restartsNow {
            restartsNow = false
            launch()
            return
        }
        guard wantsRun else {
            state = .stopped
            return
        }
        // Bir süre sorunsuz çalıştıysa yeniden başlatma beklemesi baştan sayılır.
        if Date().timeIntervalSince(startedAt) > 60 { failures = 0 }
        let delay = Self.retryDelays[min(failures, Self.retryDelays.count - 1)]
        failures += 1
        let reason = signaled ? String(localized: "\(code) sinyaliyle kapandı") : String(localized: "\(code) çıkış koduyla kapandı")
        state = .exited(reason, retry: Date().addingTimeInterval(Double(delay.components.seconds)))
        retryTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, wantsRun, process == nil else { return }
            launch()
        }
    }

    private func clear() {
        status = nil
        panel = nil
        commands = []
    }

    // MARK: İletiler

    /// Kullanıcının seçtiği eylemi eklentiye iletir.
    func perform(_ action: ExtensionAction, row: String? = nil, values: [String: String]? = nil) {
        send(.action(id: action.id, row: row, values: values))
    }

    private func send(_ request: ExtensionRequest) {
        try? input?.write(contentsOf: request.line)
    }

    private func receive(_ lines: [Data], generation: Int) {
        guard generation == self.generation, process != nil else { return }
        for line in lines {
            switch ExtensionMessage.decode(line) {
            case .status(let next): if status != next { status = next }
            case .panel(let next): if panel != next { panel = next }
            case .commands(let next): if commands != next { commands = next }
            case .notify(let title, let body): notify(title: title, body: body)
            case .unknown, nil: continue
            }
        }
    }

    /// Hatalı eklenti bildirim yağdırmasın: dakikada en çok beş.
    private func notify(title: String, body: String) {
        let now = Date()
        notices = notices.filter { now.timeIntervalSince($0) < 60 }
        guard notices.count < 5 else { return }
        notices.append(now)
        onNotify?(title, body)
    }

    private func record(_ lines: [Data], generation: Int) {
        guard generation == self.generation else { return }
        log.append(contentsOf: lines.map { String(decoding: $0.prefix(500), as: UTF8.self) })
        if log.count > Self.logLimit { log.removeFirst(log.count - Self.logLimit) }
    }

    /// Kokpit'in kendi oturum değişkenleri eklentiye geçmez; eklenti kimliğini ve klasörünü bilir.
    nonisolated static func processEnvironment(for manifest: ExtensionManifest, base: [String: String]) -> [String: String] {
        var environment = base.filter { key, _ in !(key.hasPrefix("CLAUDE") || key.hasPrefix("KOKPIT_")) }
        environment["KOKPIT_EXTENSION_ID"] = manifest.id
        environment["KOKPIT_EXTENSION_DIR"] = manifest.directory.path
        environment["KOKPIT_EXTENSION_PROTOCOL"] = String(ExtensionProtocol.version)
        environment["PATH"] = ExtensionManifest.searchPath(from: base).joined(separator: ":")
        if environment["LANG"] == nil { environment["LANG"] = "en_US.UTF-8" }
        return environment
    }
}

/// Okuma iş parçacığında satır bölücü.
private final class LineReader: Sendable {
    private let buffer: Mutex<LineBuffer>

    init(limit: Int = ExtensionProtocol.maxLine) {
        buffer = Mutex(LineBuffer(limit: limit))
    }

    func append(_ chunk: Data) -> [Data] {
        buffer.withLock { $0.append(chunk) }
    }
}
