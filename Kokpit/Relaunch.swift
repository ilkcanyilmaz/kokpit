import AppKit
import Darwin

/// Kokpit'i kapatıp yeniden açar; VS Code'daki "Reload Window" karşılığı, yeni kurulan sürüme geçmek için de kullanılır.
/// Sekmeler yeniden açılır: Claude konuşmaları kaldığı yerden sürer, terminallerin süreçleri yeniden başlar.
@MainActor
enum Relaunch {
    /// Çıkış bir yeniden başlatma için mi istendi; çıkış uyarısı ve kapanış buna bakar.
    private(set) static var isRequested = false

    static func request() {
        isRequested = true
        NSApp.terminate(nil)
        // Buraya yalnızca çıkış iptal edilince gelinir; istek unutulur ki sonraki olağan çıkış uygulamayı yeniden açmasın.
        isRequested = false
    }

    /// Kapanırken çağrılır: istek varsa, bu süreç bitince uygulamayı yeniden açacak bağımsız bir yardımcı başlatılır.
    static func launchHelperIfRequested() {
        guard isRequested else { return }
        spawnDetached(arguments(pid: getpid(), appPath: Bundle.main.bundleURL.path(percentEncoded: false)))
    }

    /// Yardımcının bekleyip uygulamayı açtığı betik. En çok 30 saniye bekler; uygulama kapanmazsa sonsuza dek beklemez.
    nonisolated static let script =
        #"i=0; while kill -0 "$1" 2>/dev/null && [ "$i" -lt 300 ]; do sleep 0.1; i=$((i+1)); done; exec /usr/bin/open "$2""#

    /// Süreç kimliği ve uygulamanın yolu betiğe gömülmez, ayrı argüman olarak geçer; yol tırnaklanmak zorunda kalmaz.
    nonisolated static func arguments(pid: Int32, appPath: String) -> [String] {
        ["/bin/sh", "-c", script, "kokpit-yeniden-baslat", String(pid), appPath]
    }

    /// Yardımcı kendi oturumunda başlar ve uygulamanın açık dosyalarını devralmaz: uygulamanın süreç grubuna giden sinyaller
    /// ona ulaşmaz, terminallerin uçlarını da açık tutmaz.
    private static func spawnDetached(_ arguments: [String]) {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))
        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        for descriptor: Int32 in 0...2 {
            posix_spawn_file_actions_addopen(&actions, descriptor, "/dev/null", descriptor == 0 ? O_RDONLY : O_WRONLY, 0)
        }
        let argv = arguments.map { strdup($0) } + [nil]
        defer { argv.forEach { free($0) } }
        var pid: pid_t = 0
        posix_spawn(&pid, arguments[0], &actions, &attributes, argv, environ)
    }
}
