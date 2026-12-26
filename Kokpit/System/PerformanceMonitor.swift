import AppKit
import Observation
import SwiftTerm

/// Alt çubuktaki performans göstergesinin verisi: Kokpit'in ve oturumlarının belleği, macOS'un bellek basıncı ve
/// yazılan harflerin ne kadar geç çizildiği.
@MainActor
@Observable
final class PerformanceMonitor {
    enum Level: Int, Sendable { case normal, strained, critical }

    /// Göstergenin dayandığı son ölçüm.
    struct Status: Equatable, Sendable {
        var total: UInt64 = 0
        var app = ProcessUsage.Load()
        var sessions: [UUID: ProcessUsage.Load] = [:]
        var pressure = 1
        var largestOutside: ProcessUsage.Process?
        var typing: TypingSummary?
    }

    static let interval = Duration.seconds(5)

    private(set) var status: Status?
    private(set) var level = Level.normal
    /// Geç çizilen harflerin saklanan kaydı.
    private(set) var records: [TypingRecord] = []

    @ObservationIgnored private let store: WorkspaceStore
    @ObservationIgnored private let recordsURL: URL
    @ObservationIgnored private var samples: [(at: TimeInterval, sample: TypingSample)] = []
    @ObservationIgnored private var fresh: [TypingRecord] = []
    @ObservationIgnored private var candidate: (level: Level, count: Int) = (.normal, 0)
    @ObservationIgnored private var reading: ProcessUsage.Reading?
    @ObservationIgnored private var activatedAt: TimeInterval?
    @ObservationIgnored private var keyMonitor: Any?
    @ObservationIgnored private var observer: (any NSObjectProtocol)?
    @ObservationIgnored private var loop: Task<Void, Never>?

    init(store: WorkspaceStore, workspace: URL) {
        self.store = store
        recordsURL = workspace.deletingLastPathComponent().appending(path: "yazma-gecikmesi.json")
    }

    func start() {
        guard loop == nil else { return }
        records = TypingRecord.load(recordsURL)
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if let view = event.window?.firstResponder as? KokpitTerminalView {
                if KokpitTerminalView.isText(event.characters, event.modifierFlags) {
                    view.probe.keyDown(pressed: event.timestamp, now: ProcessInfo.processInfo.systemUptime)
                } else {
                    view.probe.cancelKey()
                }
            }
            return event
        }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.activatedAt = ProcessInfo.processInfo.systemUptime }
        }
        KokpitTerminalView.onTyped = { [weak self] view, sample in self?.typed(sample, in: view) }
        TerminalView.onFramePresented = {
            // İşlemciyle çizimde ana iş parçacığından gelir; Metal'in bildirimi kullanılmaz.
            if Thread.isMainThread { MainActor.assumeIsolated { KokpitTerminalView.framePresented() } }
        }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: Self.interval, tolerance: .seconds(1))
            }
        }
    }

    private func typed(_ sample: TypingSample, in view: KokpitTerminalView) {
        let now = ProcessInfo.processInfo.systemUptime
        samples.append((now, sample))
        guard sample.total >= TypingSummary.slow || sample.redrawn,
              let session = TerminalPane.views.first(where: { $0.value === view })?.key else { return }
        fresh.append(TypingRecord(sample, at: Date(), session: session, pressure: status?.pressure ?? 1,
                                  sinceActivation: activatedAt.map { now - $0 }, sinceShown: view.shownAt.map { now - $0 }))
    }

    func refresh() async {
        let roots = TerminalPane.views.mapValues { $0.process.shellPid }
        let previous = reading
        let (reading, pressure) = await Task.detached(priority: .utility) {
            let pressure = ProcessUsage.memoryPressure()
            // Kokpit dışındaki süreçlere ancak bellek daraldıysa bakılır.
            return (ProcessUsage.read(roots: roots, previous: previous, findsOutside: pressure > 1), pressure)
        }.value
        self.reading = reading
        let now = ProcessInfo.processInfo.systemUptime
        samples.removeAll { now - $0.at > 60 }
        let status = Status(total: reading.total, app: reading.app, sessions: reading.sessions, pressure: pressure,
                            largestOutside: reading.largestOutside, typing: TypingSummary(samples.map(\.sample)))
        apply(status)
        saveFresh()
    }

    func apply(_ status: Status) {
        if self.status != status { self.status = status }
        settle(Self.level(pressure: status.pressure, typing: status.typing))
    }

    private func saveFresh() {
        guard !fresh.isEmpty else { return }
        records = TypingRecord.trimmed(records + fresh)
        fresh = []
        let records = records, url = recordsURL
        Task.detached(priority: .utility) { TypingRecord.save(records, to: url) }
    }

    /// Renk titremesin: yeni düzey iki ölçüm üst üste görülünce geçerli olur.
    func settle(_ next: Level) {
        guard next != level else { candidate = (level, 0); return }
        candidate = candidate.level == next ? (next, candidate.count + 1) : (next, 1)
        if candidate.count >= 2 { level = next }
    }

    static func level(pressure: Int, typing: TypingSummary?) -> Level {
        if pressure >= 4 { return .critical }
        if let typing, typing.stalledCount >= 3 || (typing.count >= 3 && typing.median >= 0.25) { return .critical }
        if pressure >= 2 { return .strained }
        if let typing, typing.slowCount >= 2 { return .strained }
        return .normal
    }

    /// Durumu ve nedenini tek cümlede söyler. `title` oturumun adını verir.
    static func explanation(_ level: Level, _ status: Status, title: (UUID) -> String?) -> String {
        if status.pressure > 1, level != .normal {
            let head = status.pressure >= 4 ? String(localized: "Mac'in belleği doldu.") : String(localized: "Mac'in belleği daraldı.")
            let session = status.sessions.max { $0.value.bytes < $1.value.bytes }
            if let session, session.value.bytes > status.largestOutside?.bytes ?? 0 {
                return String(localized: "\(head) En çok yer tutan oturum: \(title(session.key) ?? String(localized: "adsız")), \(ProcessUsage.format(session.value.bytes)).")
            }
            guard let outside = status.largestOutside else { return head }
            return String(localized: "\(head) En çok yer tutan: \(outside.name), \(ProcessUsage.format(outside.bytes)) (Kokpit dışında).")
        }
        if level != .normal, let typing = status.typing, typing.slowCount > 0 {
            return String(localized: "Yazdığın harfler geç çiziliyor: \(typing.worst.slowest.label).")
        }
        return level == .normal ? String(localized: "Her şey yolunda.") : String(localized: "Durum düzeliyor.")
    }

    /// Oturum yeniden başlatılabilir mi: yalnızca boştaki Claude oturumu; konuşma kaldığı yerden sürer.
    func canRestart(_ session: Session) -> Bool {
        guard session.kind == .claude, store.hookContext != nil, store.canPrompt(session.id) else { return false }
        return switch store.status(of: session.id) {
        case .idle, .done: true
        case .working, .waiting: false
        }
    }
}
