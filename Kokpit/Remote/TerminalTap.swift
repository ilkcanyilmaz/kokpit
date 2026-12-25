import Foundation

/// Terminal sekmelerinin ham çıktısını yakalar. Terminal kütüphanesi çıktıyı doğrudan vermediği için onun "kayıt"
/// özelliği kullanılır: her çıktı parçası bir klasöre `log-0`, `log-1`… diye yazılır; burası onları sırayla okuyup siler.
/// Yalnızca bir telefon bağlıyken çalışır; kütüphane her parçayı ekrana vermeden önce diske yazdığı için boşuna açık tutulmaz.
final class TerminalTap: @unchecked Sendable {
    private let base: String
    private let queue = DispatchQueue(label: "app.kokpit.tap")
    private var timer: (any DispatchSourceTimer)?
    private var next: [UUID: Int] = [:]
    private let deliver: @Sendable (UUID, Data) -> Void

    init(base: String, deliver: @escaping @Sendable (UUID, Data) -> Void) {
        self.base = base
        self.deliver = deliver
        try? FileManager.default.removeItem(atPath: base)
        try? FileManager.default.createDirectory(atPath: base, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }

    func directory(for sessionID: UUID) -> String { base + "/" + sessionID.uuidString }

    /// Sekmenin sayacını sıfırlar ve klasörünü boşaltır; süreç (yeniden) başlamadan önce çağrılır.
    func attach(_ sessionID: UUID) {
        let directory = directory(for: sessionID)
        queue.sync {
            try? FileManager.default.removeItem(atPath: directory)
            try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            next[sessionID] = 0
            startIfNeeded()
        }
    }

    func detach(_ sessionID: UUID) {
        let directory = directory(for: sessionID)
        queue.sync {
            next[sessionID] = nil
            try? FileManager.default.removeItem(atPath: directory)
        }
    }

    /// Bağlı sekme kalmadıysa klasörlere bakmayı bırakır.
    func pause() {
        queue.sync {
            guard next.isEmpty else { return }
            timer?.cancel()
            timer = nil
        }
    }

    func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
            next = [:]
            try? FileManager.default.removeItem(atPath: base)
        }
    }

    private func startIfNeeded() {
        guard timer == nil else { return }
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + .milliseconds(30), repeating: .milliseconds(30), leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in self?.drain() }
        timer.resume()
        self.timer = timer
    }

    /// Sıradaki dosyaları okur. Son dosya hâlâ yazılıyor olabilir; ardından gelen dosya varsa ya da biraz beklemişse okunur.
    private func drain() {
        let manager = FileManager.default
        for (sessionID, start) in next {
            let directory = directory(for: sessionID)
            var index = start
            var collected = Data()
            while collected.count < 1_000_000 {
                let path = directory + "/log-\(index)"
                let hasNext = manager.fileExists(atPath: directory + "/log-\(index + 1)")
                guard let attributes = try? manager.attributesOfItem(atPath: path) else {
                    // Parça yazılamadıysa (disk dolu) ardındaki beklenmeden okunur; yoksa telefon bu sekmede sonsuza dek donardı.
                    if hasNext {
                        index += 1
                        continue
                    }
                    break
                }
                let settled = hasNext
                    || ((attributes[.modificationDate] as? Date).map { abs(Date().timeIntervalSince($0)) > 0.02 } ?? true)
                guard settled, let data = manager.contents(atPath: path) else { break }
                collected.append(data)
                try? manager.removeItem(atPath: path)
                index += 1
            }
            next[sessionID] = index
            if !collected.isEmpty { deliver(sessionID, collected) }
        }
    }
}
