import Foundation

/// Bir harfin tuştan ekrana gelene kadar geçirdiği süreler. Yalnızca süreler tutulur; hangi tuşa basıldığı,
/// yazılan metin ya da terminalin çıktısı hiçbir yerde tutulmaz.
struct TypingSample: Equatable, Sendable {
    enum Step: String, Codable, Sendable {
        case handling, echo, drawing

        /// Beklemenin nerede olduğu.
        var label: String {
            switch self {
            case .handling: String(localized: "Kokpit tuşu geç işledi")
            case .echo: String(localized: "oturumdaki programın yanıtı geç geldi")
            case .drawing: String(localized: "ekran geç çizildi")
            }
        }
    }

    /// Tuşa basılmasından Kokpit'in tuşu işlemesine.
    var handling: TimeInterval
    /// Tuşun işlenmesinden programın (Claude ya da kabuk) ilk çıktısına.
    var echo: TimeInterval
    /// Çıktıdan ekranın çizilmesine.
    var drawing: TimeInterval
    /// Ekran tazeleme sinyali gelmediği için Kokpit çizimi kendisi başlattı.
    var redrawn = false

    var total: TimeInterval { handling + echo + drawing }

    var slowest: Step {
        if handling >= echo, handling >= drawing { return .handling }
        return echo >= drawing ? .echo : .drawing
    }
}

/// Bir terminalin yazma gecikmesini ölçer ve çizilmeyi bekleyen çıktısını izler. Çıktı bildirimi ayrıştırma iş
/// parçacığından, gerisi ana iş parçacığından gelir. Zamanlar `ProcessInfo.systemUptime` cinsindendir (`NSEvent.timestamp` gibi).
final class TypingProbe: @unchecked Sendable {
    /// Çıktı bu süre içinde çizilmezse ekran tazeleme sinyali beklenmeden çizilir.
    static let redrawDelay: TimeInterval = 0.033
    /// Bir kare hazırlanırken gelen çıktı o karede olmayabilir; bu kadar yakın çıktı çizilmiş sayılmaz.
    private static let frameMargin: TimeInterval = 0.004
    /// Bundan uzun süren bekleme ölçüm sayılmaz: yankısı olmayan bir istem (parola gibi) ya da uykudan uyanan Mac.
    private static let limit: TimeInterval = 10

    private struct Key {
        var pressed: TimeInterval
        var handled: TimeInterval
        var output: TimeInterval?
        var redrawn = false
    }

    private let lock = NSLock()
    private var active = false
    private var key: Key?
    private var lastOutput: TimeInterval = 0
    private var undrawn: TimeInterval?
    private var isChecking = false

    /// Gizli sekmelerin çıktısı çizilmez; izlenmez.
    var isActive: Bool {
        get { lock.withLock { active } }
        set {
            lock.withLock {
                guard active != newValue else { return }
                active = newValue
                key = nil
                undrawn = nil
            }
        }
    }

    /// Yazı tuşuna basıldı. Önceki harf hâlâ bekliyorsa ölçüm onunla sürer.
    func keyDown(pressed: TimeInterval, now: TimeInterval) {
        lock.withLock {
            if let key, now - key.pressed < Self.limit { return }
            // Yapay olaylarda (erişilebilirlik araçları, metin genişleticiler) basılma zamanı boş olabilir.
            let start = now - pressed < Self.limit ? min(pressed, now) : now
            key = active ? Key(pressed: start, handled: now) : nil
        }
    }

    /// Yazı olmayan tuş (Return, oklar…): yankı bekleyen ölçüm artık bir şey söylemez.
    func cancelKey() {
        lock.withLock { if key?.output == nil { key = nil } }
    }

    /// Çıktı terminale işlendi. Yanıt `true` ise `redrawDelay` sonra `needsRedraw` sorulmalıdır.
    func output(now: TimeInterval) -> Bool {
        lock.withLock {
            guard active else { return false }
            if key != nil, key?.output == nil { key?.output = now }
            lastOutput = now
            if undrawn == nil { undrawn = now }
            guard !isChecking else { return false }
            isChecking = true
            return true
        }
    }

    enum Check: Equatable { case done, later, redraw }

    /// Bekleyen çıktı çizildi mi.
    func check(now: TimeInterval) -> Check {
        lock.withLock {
            guard active, let undrawn else {
                isChecking = false
                return .done
            }
            // Zamanlayıcı bir parça erken çalışabilir.
            guard now - undrawn >= Self.redrawDelay * 0.9 else { return .later }
            isChecking = false
            self.undrawn = nil
            if key?.output != nil { key?.redrawn = true }
            return .redraw
        }
    }

    /// Terminalin yeni karesi hazırlandı. Yanıt, o karede çizilen bir harf varsa `true`.
    func framed(now: TimeInterval) -> Bool {
        lock.withLock {
            undrawn = undrawn != nil && now - lastOutput < Self.frameMargin ? lastOutput : nil
            return key?.output != nil
        }
    }

    /// Hazırlanan kare ekrana verildi.
    func presented(now: TimeInterval) -> TypingSample? {
        lock.withLock {
            guard let key, let output = key.output else { return nil }
            self.key = nil
            guard now - key.pressed < Self.limit else { return nil }
            return TypingSample(handling: max(0, key.handled - key.pressed), echo: max(0, output - key.handled),
                                drawing: max(0, now - output), redrawn: key.redrawn)
        }
    }
}

/// Son dakikanın yazma gecikmesi.
struct TypingSummary: Equatable, Sendable {
    /// Bu süreyi aşan harf geç çizilmiş sayılır.
    static let slow: TimeInterval = 0.1
    static let stalled: TimeInterval = 0.4

    var count: Int
    var median: TimeInterval
    var worst: TypingSample
    var slowCount: Int
    var stalledCount: Int

    init?(_ samples: [TypingSample]) {
        guard let worst = samples.max(by: { $0.total < $1.total }) else { return nil }
        let totals = samples.map(\.total).sorted()
        count = totals.count
        median = totals[totals.count / 2]
        self.worst = worst
        slowCount = totals.count { $0 >= Self.slow }
        stalledCount = totals.count { $0 >= Self.stalled }
    }
}

/// Geç çizilen harflerin kaydı: yalnızca süreler ve o anki durum. Dosya çalışma alanının yanında durur.
struct TypingRecord: Codable, Equatable, Sendable {
    /// Saklanan en çok kayıt; eskiler silinir.
    static let limit = 300

    var at: Date
    var session: UUID
    var handlingMs: Int
    var echoMs: Int
    var drawingMs: Int
    /// Tazeleme sinyali gelmedi, çizimi Kokpit başlattı.
    var redrawn: Bool
    /// macOS bellek basıncı: 1 normal, 2 uyarı, 4 kritik.
    var pressure: Int
    /// Kokpit'in öne gelmesinden ve sekmenin gösterilmesinden beri geçen saniye.
    var secondsSinceActivation: Int?
    var secondsSinceShown: Int?

    init(_ sample: TypingSample, at: Date, session: UUID, pressure: Int, sinceActivation: TimeInterval?, sinceShown: TimeInterval?) {
        self.at = at
        self.session = session
        handlingMs = Int((sample.handling * 1000).rounded())
        echoMs = Int((sample.echo * 1000).rounded())
        drawingMs = Int((sample.drawing * 1000).rounded())
        redrawn = sample.redrawn
        self.pressure = pressure
        secondsSinceActivation = sinceActivation.map { Int($0) }
        secondsSinceShown = sinceShown.map { Int($0) }
    }

    var totalMs: Int { handlingMs + echoMs + drawingMs }

    /// Sınırı aşınca önce zamanında çizilmiş (yalnızca sinyalsiz kalmış) eski kayıtlar atılır.
    static func trimmed(_ records: [TypingRecord]) -> [TypingRecord] {
        var excess = records.count - limit
        guard excess > 0 else { return records }
        let kept = records.filter {
            guard excess > 0, Double($0.totalMs) / 1000 < TypingSummary.slow else { return true }
            excess -= 1
            return false
        }
        return Array(kept.suffix(limit))
    }

    static func load(_ url: URL) -> [TypingRecord] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return PrivateFile.read(url).flatMap { try? decoder.decode([TypingRecord].self, from: $0) } ?? []
    }

    static func save(_ records: [TypingRecord], to url: URL) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(records) else { return }
        try? PrivateFile.write(data, to: url)
    }
}
