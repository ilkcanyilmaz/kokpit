import Foundation

/// Mac'siz demo: eşleştirme ekranındaki "Demoyu dene" düğmesiyle ya da `-demo` başlatma argümanıyla (ekran
/// görüntüleri) açılır. Bağlantı kurulmaz, Mac'in iletileri bu kurgusal sunucudan gelir. Projeler, hesaplar ve
/// çıktılar README'deki Mac demosuyla (Patika) aynı hikâyeyi anlatır; metinleri arayüzün dilini izler. Anahtar
/// zincirine ve ağa dokunmaz; Mac'i olmayan biri (App Store incelemesi gibi) uygulamayı böyle görebilir.
@MainActor
final class DemoServer {
    static var isRequested: Bool { ProcessInfo.processInfo.arguments.contains("-demo") }

    /// Anahtar zincirine yazılmaz; yalnızca eşleşmiş görünmek için.
    static let pairing = RemotePairing(host: "100.64.0.1", port: RemoteProtocol.defaultPort, token: String(repeating: "d", count: 43))

    private let studio = UUID(), lab = UUID()
    private let patika = UUID(), pusula = UUID(), fener = UUID()
    private let routeCard = UUID(), tests = UUID(), devServer = UUID(), mapLayer = UUID(), palette = UUID()
    private var snapshot = RemoteSnapshot()

    init(now: Date = Date()) {
        let hour: TimeInterval = 3600
        snapshot = RemoteSnapshot(
            macName: String(localized: "Stüdyo MacBook"),
            power: RemotePower(keepAwake: true),
            projects: [
                RemoteProject(id: patika, name: "Patika", path: "~/Projects/Patika", accountID: studio, selectedSessionID: routeCard, sessions: [
                    session(routeCard, claude: true, String(localized: "Rota kartı"), .waiting, account: studio, model: "claude-sonnet-5-6",
                            prompt: RemotePrompt(text: String(localized: "Bash command\nnpm run build\nÜretim paketini derle\nDo you want to proceed?"), options: [
                                .init(key: "1", label: "Yes"),
                                .init(key: "2", label: "Yes, and don't ask again for npm run build commands in ~/Projects/Patika"),
                                .init(key: "3", label: "No, and tell Claude what to do differently (esc)"),
                            ], selected: "1"),
                            waitingText: "Claude needs your permission to use Bash"),
                    session(tests, claude: false, String(localized: "Testler"), .done),
                    session(devServer, claude: false, "Terminal", .working),
                ]),
                RemoteProject(id: pusula, name: "Pusula", path: "~/Projects/Pusula", accountID: lab, selectedSessionID: mapLayer, sessions: [
                    session(mapLayer, claude: true, String(localized: "Harita katmanı"), .working, account: lab, model: "claude-opus-5-6"),
                ]),
                RemoteProject(id: fener, name: "Fener", path: "~/Projects/Fener", accountID: studio, selectedSessionID: palette, sessions: [
                    session(palette, claude: true, String(localized: "Renk paleti"), .done, account: studio, model: "claude-sonnet-5-6",
                            suggestion: String(localized: "Koyu tema için de kontrast testleri ekle")),
                ]),
            ],
            accounts: [
                RemoteAccount(id: studio, name: String(localized: "Stüdyo"), tint: "teal", limits: [
                    RemoteLimit(label: String(localized: "5 saatlik"), percent: 34, resetsAt: now + 3 * hour + 360),
                    RemoteLimit(label: String(localized: "Haftalık"), percent: 62, resetsAt: now + 4 * 24 * hour + 5 * hour),
                ], limitsFetchedAt: now - 4),
                RemoteAccount(id: lab, name: "Lab", tint: "purple", limits: [
                    RemoteLimit(label: String(localized: "5 saatlik"), percent: 18, resetsAt: now + 3 * hour + 360),
                    RemoteLimit(label: String(localized: "Haftalık"), percent: 43, resetsAt: now + 4 * 24 * hour + 5 * hour),
                ], limitsFetchedAt: now - 4),
            ],
            selectedProjectID: patika,
            models: ["fable", "opus", "sonnet", "haiku"],
            modelVersions: ["claude-fable-5-2", "claude-opus-5-6", "claude-opus-5-5", "claude-sonnet-5-6", "claude-sonnet-5-5", "claude-haiku-5-5"],
            efforts: [String(localized: "düşük"), String(localized: "orta"), String(localized: "yüksek")])
    }

    private func session(_ id: UUID, claude: Bool, _ title: String, _ status: RemoteSession.Status, account: UUID? = nil,
                         model: String? = nil, prompt: RemotePrompt? = nil, waitingText: String? = nil, suggestion: String? = nil) -> RemoteSession {
        var session = RemoteSession(id: id, kind: claude ? "claude" : "shell", title: title, status: status)
        session.prompt = prompt
        session.waitingText = waitingText
        session.blocksPrompt = prompt == nil ? nil : true
        session.suggestion = suggestion
        session.accountID = account
        session.model = model
        session.effort = claude ? String(localized: "yüksek") : nil
        session.isRunning = true
        session.acceptsCommands = claude && status != .working
        return session
    }

    /// Bağlantı kurulmuş gibi ilk iletiler.
    var greeting: [ServerMessage] {
        [.welcome(version: RemoteProtocol.version, macName: snapshot.macName, features: [RemoteProtocol.accountFeature]), .snapshot(snapshot)]
    }

    /// Telefonun iletisine Mac'in vereceği yanıtlar. Komutlar (istem, tuş, sekme açma) demoda bir şey değiştirmez.
    func reply(to message: ClientMessage) -> [ServerMessage] {
        switch message {
        case .subscribe(let session):
            return [.output(session: session, data: Data(terminal(session).utf8), reset: true, cols: 0, rows: 0)]
        case .follow(let session, true):
            let items = chat(session)
            return [.chat(session: session, items: items, reset: true, truncated: false, available: !items.isEmpty)]
        case .fit(let session, let cols, let rows) where cols > 0 && rows > 0:
            // Mac sekmeyi telefonun boyutuna daraltır ve ekranı o boyutta yeniden çizer.
            return [.output(session: session, data: Data(terminal(session).utf8), reset: true, cols: cols, rows: rows)]
        case .transcript(let session):
            let text = chat(session).filter { $0.role == .user || $0.role == .assistant }.map(\.text).joined(separator: "\n\n")
            return [.transcript(session: session, text: text.isEmpty ? nil : text, truncated: false)]
        case .setKeepAwake(let on):
            // Uyku ayarı demoda da değişir: denetimler ekran görüntüsünde gerçekteki gibi davransın.
            snapshot.power = RemotePower(keepAwake: on)
            return [.snapshot(snapshot)]
        case .setAccount(let project, let account, let tabs):
            // Mac gibi: boştaki sekme hemen, çalışan turu bitince geçer.
            guard let index = snapshot.projects.firstIndex(where: { $0.id == project }) else { return [] }
            snapshot.projects[index].accountID = account
            for position in snapshot.projects[index].sessions.indices where snapshot.projects[index].sessions[position].isClaude {
                let session = snapshot.projects[index].sessions[position]
                if session.accountID == account {
                    snapshot.projects[index].sessions[position].pendingAccountID = nil
                } else if tabs != .newTabsOnly {
                    if session.isBusy {
                        snapshot.projects[index].sessions[position].pendingAccountID = account
                    } else {
                        snapshot.projects[index].sessions[position].accountID = account
                    }
                }
            }
            return [.snapshot(snapshot)]
        case .cancelAccountSwitch(let session):
            for index in snapshot.projects.indices {
                for position in snapshot.projects[index].sessions.indices where snapshot.projects[index].sessions[position].id == session {
                    snapshot.projects[index].sessions[position].pendingAccountID = nil
                }
            }
            return [.snapshot(snapshot)]
        case .sleepNow:
            return [.notice(text: String(localized: "Bu bir demo: Mac uyutulmadı."))]
        case .prompt, .input, .answer, .setModel, .setEffort, .newSession, .closeSession:
            return [.notice(text: String(localized: "Bu bir demo: komutlar bir Mac'e gönderilmiyor."))]
        case .attach(let id, _, _, _):
            return [.attached(id: id, error: String(localized: "Bu bir demo: görsel bir Mac'e gönderilmedi."))]
        default:
            return []
        }
    }

    // MARK: Konuşmalar

    private func chat(_ session: UUID) -> [ChatItem] {
        switch session {
        case routeCard:
            return [
                ChatItem(role: .user, text: String(localized: "Rota kartına yükselti ve kaydetme düğmesi ekle. Testleri çalıştır.")),
                ChatItem(role: .assistant, text: String(localized: "Rota kartını güncelliyorum. Yükselti `TrailStats` satırına, **Rotayı kaydet** düğmesi kartın altına gelecek.")),
                ChatItem(role: .tool, text: "Edit: src/RouteCard.tsx", id: "t1", detail: "src/RouteCard.tsx"),
                ChatItem(role: .result, text: String(localized: "+  <TrailStats route={route} />\n+  <Elevation gain={route.gain} />\n+  <button>Rotayı kaydet</button>"), id: "t1"),
                ChatItem(role: .tool, text: "Edit: src/theme.css", id: "t2", detail: "src/theme.css"),
                ChatItem(role: .result, text: String(localized: "Kart köşeleri ve düğme rengi"), id: "t2"),
                ChatItem(role: .tool, text: "Bash: npm test", id: "t3", detail: "npm test"),
                ChatItem(role: .result, text: String(localized: "✓ 12 test geçti · 428 ms"), id: "t3"),
                ChatItem(role: .assistant, text: String(localized: "Kart hazır. Mesafe, süre ve yükselti aynı satırda:\n\n- `Elevation` bileşeni metreyi binlik ayraçla gösteriyor\n- Düğme seçili rotayı `localStorage`'a kaydediyor\n- 12 testin hepsi geçti\n\nSon olarak üretim paketini derleyip kontrol edeceğim.")),
                ChatItem(role: .tool, text: "Bash: npm run build", id: "t4", detail: "npm run build"),
            ]
        case mapLayer:
            return [
                ChatItem(role: .user, text: String(localized: "Haritaya yürüyüş yollarını ayrı bir katman olarak ekle; açılıp kapanabilsin.")),
                ChatItem(role: .assistant, text: String(localized: "Mevcut harita kurulumuna bakıyorum.")),
                ChatItem(role: .tool, text: "Read: src/map/MapView.tsx", id: "m1", detail: "src/map/MapView.tsx"),
                ChatItem(role: .result, text: String(localized: "142 satır"), id: "m1"),
                ChatItem(role: .tool, text: "Grep: addLayer", id: "m2", detail: "addLayer"),
                ChatItem(role: .result, text: "src/map/layers.ts:18", id: "m2"),
                ChatItem(role: .assistant, text: String(localized: "Katmanlar `layers.ts` içinde tanımlanıyor. Yollar için `trails` katmanını ve kenar çubuğuna bir anahtar ekliyorum.")),
                ChatItem(role: .tool, text: "Edit: src/map/layers.ts", id: "m3", detail: "src/map/layers.ts"),
            ]
        case palette:
            return [
                ChatItem(role: .user, text: String(localized: "Renk paletini erişilebilirlik için kontrol et ve düşük kontrastlı çiftleri düzelt.")),
                ChatItem(role: .tool, text: "Bash: npm run contrast", id: "p1", detail: "npm run contrast"),
                ChatItem(role: .result, text: String(localized: "2 çift 4.5:1'in altında"), id: "p1"),
                ChatItem(role: .tool, text: "Edit: src/palette.ts", id: "p2", detail: "src/palette.ts"),
                ChatItem(role: .assistant, text: String(localized: "İki çift düzeltildi:\n\n| Çift | Önce | Sonra |\n| --- | --- | --- |\n| Sis / Kum | 3.1:1 | 4.8:1 |\n| Yosun / Gece | 4.2:1 | 5.6:1 |\n\nAçık temadaki bütün metin çiftleri artık AA düzeyinde.")),
            ]
        default:
            return []
        }
    }

    // MARK: Terminaller

    private func terminal(_ session: UUID) -> String {
        let red = "\u{1B}[31m", yellow = "\u{1B}[33m"
        let green = "\u{1B}[32m", dim = "\u{1B}[2m", bold = "\u{1B}[1m", cyan = "\u{1B}[36m", magenta = "\u{1B}[35m", reset = "\u{1B}[0m"
        let prompt = "\(cyan)patika\(reset) \(magenta)feat/route-card\(reset)\r\n\(green)❯\(reset) "
        switch session {
        case tests:
            return prompt + "npm test\r\n\r\n"
                + " \(bold)RUN\(reset)  v3.2.4 \(dim)~/Projects/Patika\(reset)\r\n\r\n"
                + " \(green)✓\(reset) src/format.test.ts \(dim)(4 tests)\(reset) 12ms\r\n"
                + " \(green)✓\(reset) src/RouteCard.test.tsx \(dim)(5 tests)\(reset) 241ms\r\n"
                + " \(green)✓\(reset) src/Elevation.test.tsx \(dim)(3 tests)\(reset) 98ms\r\n\r\n"
                + " \(dim)Test Files\(reset)  \(bold)\(green)3 passed\(reset) (3)\r\n"
                + " \(dim)     Tests\(reset)  \(bold)\(green)12 passed\(reset) (12)\r\n"
                + " \(dim)  Duration\(reset)  428ms\r\n\r\n"
                + prompt + "git status --short\r\n"
                + " \(red)M\(reset) src/RouteCard.tsx\r\n"
                + " \(red)M\(reset) src/theme.css\r\n"
                + "\(red)??\(reset) src/Elevation.tsx\r\n"
                + "\(red)??\(reset) src/Elevation.test.tsx\r\n\r\n"
                + prompt + "git log --oneline -4\r\n"
                + "\(yellow)b812ecc\(reset) \(String(localized: "Rota istatistiklerini grupla"))\r\n"
                + "\(yellow)4e01a9d\(reset) \(String(localized: "Yükselti göstergesini ekle"))\r\n"
                + "\(yellow)91c3f70\(reset) \(String(localized: "Rota kartını oluştur"))\r\n"
                + "\(yellow)2d6b8e5\(reset) \(String(localized: "Rota verilerini ekle"))\r\n\r\n"
                + prompt
        case devServer:
            return prompt + "npm run dev\r\n\r\n"
                + "  \(green)\(bold)VITE\(reset) \(green)v7.1.2\(reset)  ready in \(bold)184\(reset) ms\r\n\r\n"
                + "  \(green)➜\(reset)  \(bold)Local\(reset):   \(cyan)http://localhost:4173/\(reset)\r\n"
                + "  \(dim)➜  press h + enter to show help\(reset)\r\n\r\n"
                + "\(dim)10:21:08\(reset) \(cyan)[vite]\(reset) hmr update \(dim)/src/RouteCard.tsx\(reset)\r\n"
                + "\(dim)10:21:12\(reset) \(cyan)[vite]\(reset) hmr update \(dim)/src/theme.css\(reset)\r\n"
        default:
            let title = chat(session).first?.text ?? ""
            return "\(bold)✻ Claude Code\(reset)\r\n\(dim)~/Projects\(reset)\r\n\r\n\(green)❯\(reset) \(title)\r\n"
        }
    }
}
