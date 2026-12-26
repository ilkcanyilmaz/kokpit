import Darwin
import Foundation

/// Süreçlerin bellek ve işlemci kullanımı; Etkinlik Monitörü'ndeki "Bellek" sütunuyla aynı sayı (fiziksel ayak izi).
enum ProcessUsage {
    struct Process: Equatable, Sendable {
        var name: String
        var bytes: UInt64
    }

    struct Load: Equatable, Sendable {
        var bytes: UInt64 = 0
        /// Bir çekirdeğin yüzdesi; ilk ölçümde 0.
        var cpu: Double = 0
    }

    struct Reading: Sendable {
        /// Oturumların kendi süreçleri ve başlattıkları.
        var sessions: [UUID: Load]
        /// Kokpit'in kendisi (oturumlar hariç).
        var app: Load
        /// Kokpit dışında en çok bellek tutan süreç; yalnızca istenirse ölçülür.
        var largestOutside: Process?
        var cpuTimes: [pid_t: TimeInterval]
        var at: TimeInterval

        var total: UInt64 { sessions.values.reduce(app.bytes) { $0 + $1.bytes } }
    }

    /// macOS'un bellek basıncı: 1 normal, 2 uyarı, 4 kritik.
    static func memoryPressure() -> Int {
        var level: Int32 = 1
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 ? Int(level) : 1
    }

    /// Süreç → ebeveyni.
    static func parents() -> [pid_t: pid_t] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [:] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 64)
        let filled = proc_listallpids(&pids, Int32(pids.count * MemoryLayout<pid_t>.size))
        var result: [pid_t: pid_t] = [:]
        for pid in pids.prefix(Int(max(filled, 0))) where pid > 0 {
            var info = proc_bsdshortinfo()
            let size = Int32(MemoryLayout<proc_bsdshortinfo>.size)
            if proc_pidinfo(pid, PROC_PIDT_SHORTBSDINFO, 0, &info, size) == size { result[pid] = pid_t(info.pbsi_ppid) }
        }
        return result
    }

    /// Kökün kendisi ve bütün altsoyu.
    static func tree(of root: pid_t, children: [pid_t: [pid_t]]) -> Set<pid_t> {
        var found: Set<pid_t> = [root]
        var pending = [root]
        while let pid = pending.popLast() {
            for child in children[pid] ?? [] where found.insert(child).inserted { pending.append(child) }
        }
        return found
    }

    /// Bellek ve işlemci süresi; başka kullanıcının süreçleri okunamaz.
    static func usage(of pid: pid_t) -> (bytes: UInt64, cpu: TimeInterval)? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard result == 0 else { return nil }
        return (info.ri_phys_footprint, TimeInterval(info.ri_user_time + info.ri_system_time) * tick)
    }

    /// Çekirdeğin zaman biriminin saniye karşılığı.
    private static let tick: TimeInterval = {
        var base = mach_timebase_info_data_t()
        mach_timebase_info(&base)
        return TimeInterval(base.numer) / TimeInterval(max(base.denom, 1)) / 1_000_000_000
    }()

    static func name(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return String(localized: "süreç \(String(pid))") }
        return String(decoding: buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    }

    static func read(app: pid_t = getpid(), roots: [UUID: pid_t], previous: Reading? = nil, findsOutside: Bool = false) -> Reading {
        let now = ProcessInfo.processInfo.systemUptime
        let parents = parents()
        let children = Dictionary(grouping: parents.keys) { parents[$0] ?? 0 }
        var times: [pid_t: TimeInterval] = [:]
        func load(_ pids: Set<pid_t>) -> Load {
            var load = Load()
            var spent: TimeInterval = 0
            for pid in pids {
                guard let usage = usage(of: pid) else { continue }
                load.bytes += usage.bytes
                times[pid] = usage.cpu
                if let before = previous?.cpuTimes[pid] { spent += max(0, usage.cpu - before) }
            }
            if let previous, now > previous.at { load.cpu = spent / (now - previous.at) * 100 }
            return load
        }
        var all = tree(of: app, children: children)
        var own = all
        var sessions: [UUID: Load] = [:]
        for (id, root) in roots where root > 0 && parents[root] != nil {
            let pids = tree(of: root, children: children)
            sessions[id] = load(pids)
            own.subtract(pids)
            all.formUnion(pids)
        }
        let rest = load(own)
        var largest: Process?
        if findsOutside {
            var best: (pid: pid_t, bytes: UInt64)?
            for pid in parents.keys where !all.contains(pid) {
                if let bytes = usage(of: pid)?.bytes, bytes > best?.bytes ?? 0 { best = (pid, bytes) }
            }
            largest = best.map { Process(name: name(of: $0.pid), bytes: $0.bytes) }
        }
        return Reading(sessions: sessions, app: rest, largestOutside: largest, cpuTimes: times, at: now)
    }

    /// "754 MB", "6,6 GB".
    static func format(_ bytes: UInt64) -> String {
        let megabytes = Double(bytes) / 1_048_576
        if megabytes < 1000 { return "\(Int(megabytes.rounded())) MB" }
        return (megabytes / 1024).formatted(.number.precision(.fractionLength(1)).locale(AppLanguage.locale)) + " GB"
    }
}
