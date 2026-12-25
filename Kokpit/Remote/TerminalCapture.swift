import Foundation

/// Terminal çıktısının yakalanmasını bağlı telefona göre açar ve kapatır. Yakalama, kütüphaneye her çıktı parçasını
/// ekrana vermeden önce diske yazdırır; telefon yokken hiçbir şey yazılmaz.
@MainActor
final class TerminalCapture {
    private let tap: TerminalTap
    private weak var server: RemoteServer?
    private let grace: Duration
    private var ending: Task<Void, Never>?
    private(set) var isOn = false

    /// - Parameter grace: son telefon koptuktan sonra yakalamanın süreceği süre; kısa kopmalarda telefon kaldığı yerden sürer.
    init(tap: TerminalTap, server: RemoteServer, grace: Duration = .seconds(30)) {
        self.tap = tap
        self.server = server
        self.grace = grace
    }

    func phonesChanged(_ count: Int) {
        ending?.cancel()
        ending = nil
        if count > 0 {
            start()
        } else if isOn {
            ending = Task { [weak self, grace] in
                try? await Task.sleep(for: grace)
                if !Task.isCancelled { self?.end() }
            }
        }
    }

    /// Yeni sekme kuruldu ya da yeniden başladı; süreci henüz çalışmıyor.
    func viewCreated(_ sessionID: UUID, _ view: KokpitTerminalView) {
        if isOn { attach(sessionID, view) }
        server?.reset(sessionID)
    }

    func forget(_ sessionID: UUID) { tap.detach(sessionID) }

    func stop() {
        ending?.cancel()
        ending = nil
        end()
        tap.stop()
    }

    private func start() {
        guard !isOn else { return }
        isOn = true
        for (sessionID, view) in TerminalPane.views {
            attach(sessionID, view)
            // O ana kadarki çıktı yakalanmadı; telefonun ekranı terminalin kendi ekranından kurulur.
            server?.seed(sessionID, with: TerminalReplay.seed(of: view))
        }
    }

    private func attach(_ sessionID: UUID, _ view: KokpitTerminalView) {
        tap.attach(sessionID)
        view.setHostLogging(directory: tap.directory(for: sessionID))
    }

    private func end() {
        guard isOn else { return }
        isOn = false
        for (sessionID, view) in TerminalPane.views {
            view.setHostLogging(directory: nil)
            tap.detach(sessionID)
        }
        tap.pause()
        server?.dropBuffers()
    }
}
