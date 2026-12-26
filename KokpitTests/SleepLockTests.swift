import Foundation
import Testing
@testable import Kokpit

/// Gerçek `pmset`, `sudo` ve `osascript` yerine durumu bir dosyada tutan sahte betikler: testler Mac'in uyku ayarına dokunmaz.
@MainActor
struct SleepLockTests {
    let folder: URL
    let tools: SleepLock.Tools

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "sleeplock-\(UUID().uuidString)")
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let state = folder.appending(path: "state").path
        func script(_ name: String, _ body: String) throws -> String {
            let url = folder.appending(path: name)
            try ("#!/bin/zsh\n" + body).write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
            return url.path
        }
        try "0".write(toFile: state, atomically: true, encoding: .utf8)
        let pmset = try script("pmset", """
        if [[ "$1" == "-g" ]]; then print "System-wide power settings:\\n SleepDisabled\\t\\t$(cat \(state))\\nCurrently in use:\\n standby 1"
        elif [[ "$1 $2" == "-a disablesleep" ]]; then print -n "$3" > \(state)
        else exit 2; fi
        """)
        // Parolasız izin yoksa sudo -n hata verir; dosya bunu belirler.
        let sudo = try script("sudo", """
        [[ -f \(folder.path)/nosudo ]] && { print "a password is required" >&2; exit 1 }
        [[ "$1" == "-n" ]] && shift
        exec "$@"
        """)
        // Parola penceresi: "cancel" dosyası varsa kullanıcı vazgeçmiş gibi davranır, yoksa komutu çalıştırır.
        let osascript = try script("osascript", """
        print -r -- "$2" > \(folder.path)/prompted
        [[ -f \(folder.path)/cancel ]] && { print "execution error: User canceled. (-128)" >&2; exit 1 }
        command=${${2#do shell script \\"}%%\\"*}
        eval "$command"
        """)
        tools = SleepLock.Tools(pmset: pmset, sudo: sudo, osascript: osascript)
    }

    private func write(_ value: String) throws {
        try value.write(to: folder.appending(path: "state"), atomically: true, encoding: .utf8)
    }

    private func mark(_ name: String) throws {
        try Data().write(to: folder.appending(path: name))
    }

    @Test func pmsetCiktisindanDurumOkunur() {
        #expect(SleepLock.parse("System-wide power settings:\n SleepDisabled\t\t1\n") == true)
        #expect(SleepLock.parse(" SleepDisabled\t\t0\n hibernatemode 3") == false)
        #expect(SleepLock.parse("Currently in use:\n standby 1") == nil)
    }

    @Test func parolasizIzinleAcilipKapanir() async throws {
        let lock = SleepLock(tools: tools)
        await lock.refresh()
        #expect(lock.isOn == false)
        await lock.set(true)
        #expect(lock.isOn == true)
        #expect(lock.failure == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "prompted").path))
        await lock.set(false)
        #expect(lock.isOn == false)
    }

    @Test func izinYoksaParolaSorulurVazgecilirseAyarDegismez() async throws {
        try mark("nosudo")
        let lock = SleepLock(tools: tools)
        await lock.set(true)
        #expect(lock.isOn == true)
        #expect(lock.failure == nil)
        let prompt = try String(contentsOf: folder.appending(path: "prompted"), encoding: .utf8)
        #expect(prompt.contains("with administrator privileges"))

        try mark("cancel")
        await lock.set(false)
        #expect(lock.isOn == true)
        #expect(lock.failure == "İptal edildi; ayar değişmedi.")
    }

    /// Kısayol ayarı Kokpit'in dışından değiştirir; izleme döngüsü bunu kendiliğinden görür.
    @Test func disaridanYapilanDegisiklikGorulur() async throws {
        let lock = SleepLock(tools: tools)
        lock.start()
        defer { lock.stop() }
        let deadline = ContinuousClock.now + .seconds(10)
        while lock.isOn != false && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(lock.isOn == false)
        try write("1")
        while lock.isOn != true && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(50)) }
        #expect(lock.isOn == true)
    }

    /// Telefondan gelen istekte Mac'te parola penceresi açılmaz: başında kimse yokken beklemesin.
    @Test func telefondanIstenirseParolaSorulmaz() async throws {
        try mark("nosudo")
        let lock = SleepLock(tools: tools)
        await lock.refresh()
        let failure = await lock.set(true, allowsPrompt: false)
        #expect(failure.map { String($0, in: .turkish) }?.contains("parolasız izin") == true)
        #expect(lock.isOn == false)
        #expect(!lock.isChanging)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "prompted").path))
    }

    @Test func uykuIletileriGidipGelir() throws {
        for message in [ClientMessage.setKeepAwake(on: true), .setKeepAwake(on: false), .sleepNow] {
            let data = try #require(RemoteCoding.encode(message))
            #expect(RemoteCoding.decode(ClientMessage.self, from: data) == message)
        }
        let snapshot = RemoteSnapshot(macName: "Mac", power: RemotePower(keepAwake: true, isChanging: true))
        for message in [ServerMessage.sleeping, .snapshot(snapshot), .snapshot(RemoteSnapshot(macName: "Mac", power: RemotePower(keepAwake: nil)))] {
            let data = try #require(RemoteCoding.encode(message))
            #expect(RemoteCoding.decode(ServerMessage.self, from: data) == message)
        }
        // Uyku denetimi olmayan eski Mac'in durumu da çözülür; telefon denetimleri göstermez.
        let old = try #require(RemoteCoding.decode(RemoteSnapshot.self, from: Data(#"{"macName":"Mac","projects":[],"accounts":[],"models":[],"efforts":[]}"#.utf8)))
        #expect(old.power == nil)
    }

    @MainActor private final class Phone {
        let socket: RemoteSocket
        var messages: [ServerMessage] = []
        var isClosed = false

        init(port: UInt16, token: String) {
            socket = RemoteSocket(host: "127.0.0.1", port: port, token: token)
            socket.onMessage = { [unowned self] data in
                if let message = RemoteCoding.decode(ServerMessage.self, from: data) { messages.append(message) }
            }
            socket.onClose = { [unowned self] _ in isClosed = true }
            socket.start()
        }

        func send(_ message: ClientMessage) throws { socket.send(try #require(RemoteCoding.encode(message))) }

        func wait(_ seconds: Double = 5, for match: (ServerMessage) -> Bool) async -> ServerMessage? {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline {
                if let index = messages.firstIndex(where: match) { return messages.remove(at: index) }
                try? await Task.sleep(for: .milliseconds(25))
            }
            return nil
        }
    }

    private func power(_ message: ServerMessage) -> RemotePower? {
        if case .snapshot(let snapshot) = message { snapshot.power } else { nil }
    }

    /// Eşleşmemiş bağlantı ayarı değiştiremez ve Mac'i uyutamaz. Eşleşmiş telefon ayarı görür ve değiştirir; Mac'i
    /// uyutma isteğinde yanıt telefona ulaştıktan sonra uyunur.
    @Test func telefonUykuAyariniDegistirirVeMaciYanittanSonraUyutur() async throws {
        let store = WorkspaceStore(fileURL: folder.appending(path: "workspace.json"))
        let lock = SleepLock(tools: tools)
        await lock.refresh()
        let token = RemoteToken.generate()
        @MainActor final class Sleeps { var count = 0; var sawReply = false; var phone: Phone? }
        let sleeps = Sleeps()
        let server = RemoteServer(store: store, usage: UsageMonitor(), token: token, sleepLock: lock) {
            sleeps.count += 1
            sleeps.sawReply = sleeps.phone?.messages.contains(.sleeping) == true
        }
        let port = try freeLoopbackPort()
        try server.listen(host: "127.0.0.1", port: port)
        server.observe()
        defer { server.stop() }
        try await Task.sleep(for: .milliseconds(300))

        // Anahtarı göstermeden gönderilen komutlar uygulanmaz.
        let intruder = Phone(port: port, token: token)
        try await Task.sleep(for: .milliseconds(300))
        try intruder.send(.setKeepAwake(on: true))
        try intruder.send(.sleepNow)
        for _ in 0..<60 where !intruder.isClosed { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: RemoteServer.sleepDelay + .milliseconds(500))
        #expect(intruder.isClosed)
        #expect(sleeps.count == 0)
        await lock.refresh()
        #expect(lock.isOn == false)

        let paired = Phone(port: port, token: token)
        sleeps.phone = paired
        try await Task.sleep(for: .milliseconds(300))
        try paired.send(.hello(token: token, device: "iPhone", version: RemoteProtocol.version))
        let first = await paired.wait { power($0) != nil }
        #expect(first.flatMap(power) == RemotePower(keepAwake: false))

        // Telefondan açılır; Mac'teki yeni durum telefona yansır.
        try paired.send(.setKeepAwake(on: true))
        #expect(await paired.wait { power($0)?.keepAwake == true && power($0)?.isChanging == false } != nil)
        #expect(lock.isOn == true)

        // Hep uyanık açıkken uyutma reddedilir.
        try paired.send(.sleepNow)
        #expect(await paired.wait { if case .notice(let text) = $0 { text.contains("Hep uyanık") } else { false } } != nil)
        try await Task.sleep(for: RemoteServer.sleepDelay + .milliseconds(300))
        #expect(sleeps.count == 0)

        // Mac'te (ya da kısayolla) değişen ayar telefona da yansır.
        await lock.set(false)
        #expect(await paired.wait { power($0)?.keepAwake == false && power($0)?.isChanging == false } != nil)

        // Parolasız izin yoksa telefona neden bildirilir, Mac'te parola penceresi açılmaz.
        try mark("nosudo")
        try paired.send(.setKeepAwake(on: true))
        #expect(await paired.wait { if case .notice(let text) = $0 { text.contains("parolasız izin") } else { false } } != nil)
        #expect(lock.isOn == false)
        #expect(!FileManager.default.fileExists(atPath: folder.appending(path: "prompted").path))

        // Uyutma: önce yanıt telefona ulaşır, sonra Mac bir kez uyutulur.
        try paired.send(.sleepNow)
        try paired.send(.sleepNow)
        let deadline = ContinuousClock.now + .seconds(5)
        while sleeps.count == 0 && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(25)) }
        #expect(sleeps.count == 1)
        #expect(sleeps.sawReply)

        // Telefondan erişim tercihi bu komutlarla değişmez; varsayılanı kapalı kalır.
        #expect(store.preferences.remoteAccess == false)
        paired.socket.close()
        intruder.socket.close()
    }

    @Test func pmsetCalismazsaDurumBilinmez() async {
        let lock = SleepLock(tools: SleepLock.Tools(pmset: folder.appending(path: "yok").path))
        await lock.refresh()
        #expect(lock.isOn == nil)
    }
}
