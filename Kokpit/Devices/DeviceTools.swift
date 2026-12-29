import AppKit

/// Claude'un cihaz araçları. Yerler son ekran görüntüsünün pikselleriyle verilir.
extension DeviceHub {
    static let toolNames: Set<String> = ["device_open", "device_screenshot", "device_tap", "device_swipe", "device_type", "device_press"]
    /// Claude'a verilen görüntünün uzun kenarı.
    static let agentLongSide: CGFloat = 1000

    /// - sessionID: aracı çağıran Claude sekmesi. Araçlar yalnızca onun projesinde açık olan cihazlara dokunur.
    func runTool(_ name: String, arguments: [String: Any], sessionID: Session.ID, in projectID: Project.ID, store: WorkspaceStore) async -> ToolOutput {
        guard allowsClaude(in: projectID) else { return .failure("Kullanıcı bu projede cihazları kullanmanı durdurdu. Devam etmek için izin vermesini iste.") }
        guard let platform = (arguments["platform"] as? String).flatMap(DevicePlatform.init) else { return .failure("platform \"ios\" ya da \"android\" olmalı.") }
        guard let project = store.projects.first(where: { $0.id == projectID }) else { return .failure("Proje bulunamadı.") }
        await refresh(platform, showing: agentDevices[sessionID]?[platform] ?? chosen(platform, in: project)?.id)
        switch missing[platform] {
        case .xcode: return .failure("Bu Mac'te Xcode yok; iOS simülatörü kullanılamaz.")
        case .androidStudio: return .failure("Bu Mac'te Android emülatörü yok.")
        case .noDevices: return .failure("Kurulu sanal cihaz yok.")
        case nil: break
        }
        let wanted = (arguments["device"] as? String ?? "").trimmingCharacters(in: .whitespaces)
        // Projenin cihazları: sekmesi açık olanlar ve son seçilen.
        let own = (devices[platform] ?? []).filter { store.deviceIDs(platform, of: project).contains($0.id) }
        // Bu Claude'un en son açtığı cihaz; kullanıcı başka bir cihazın sekmesine bakarken de Claude'unki aynı kalır.
        let last = agentDevices[sessionID]?[platform], current = own.first { $0.id == last } ?? chosen(platform, in: project)
        if name == "device_open" {
            let all = devices[platform] ?? []
            guard let device = wanted.isEmpty ? current : Self.match(wanted, in: all) else {
                let reason = wanted.isEmpty ? "Bu projede seçili cihaz yok. device ile hangisini açacağını söyle; açık olanlar başka bir işe ait olabilir." : "\"\(wanted)\" bulunamadı."
                return .failure(reason + " Olanlar: " + all.map { describe($0, for: projectID, store: store) }.joined(separator: ", "))
            }
            agentDevices[sessionID, default: [:]][platform] = device.id
            store.showDevice(device, in: projectID)
            self.note(String(localized: "\(device.name) cihazını açtı"), on: device, by: sessionID, in: projectID)
            return await open(device)
        }
        if wanted.isEmpty, let last, current?.id != last {
            return .failure("Kullandığın cihaz artık bu projede açık değil. Hangi cihazı kullanacağını device_open ile söyle.")
        }
        guard let device = wanted.isEmpty ? current : Self.match(wanted, in: own) else {
            return .failure(wanted.isEmpty ? "Bu projede açık cihaz yok. Önce device_open kullan." : "\"\(wanted)\" bu projede açık değil. Önce device_open ile aç.")
        }
        guard device.isRunning else { return .failure("\(device.name) kapalı. Önce device_open kullan.") }
        func note(_ text: String) { self.note(text, on: device, by: sessionID, in: projectID) }
        switch name {
        case "device_screenshot":
            note(String(localized: "ekrana baktı"))
            guard let shot = await screenshot(of: device, prefersLive: true), let fitted = DeviceImage.fitted(shot, longSide: Self.agentLongSide) else { return .failure("Ekran görüntüsü alınamadı.") }
            return .image(fitted.data)
        case "device_tap":
            guard let point = await point(arguments, "x", "y", on: device) else { return .failure("x ve y son ekran görüntüsünün içinde olmalı.") }
            note(String(localized: "ekrana dokundu"))
            let seconds = min(max(arguments["seconds"] as? Double ?? 0.08, 0.05), 5)
            return await drag(device, from: point, to: point, seconds: seconds)
        case "device_swipe":
            guard let from = await point(arguments, "x", "y", on: device), let to = await point(arguments, "to_x", "to_y", on: device) else {
                return .failure("x, y, to_x ve to_y son ekran görüntüsünün içinde olmalı.")
            }
            note(String(localized: "ekranı kaydırdı"))
            return await drag(device, from: from, to: to, seconds: min(max(arguments["seconds"] as? Double ?? 0.3, 0.1), 5))
        case "device_type":
            guard let text = arguments["text"] as? String, !text.isEmpty, text.count <= 5000 else { return .failure("text boş olamaz.") }
            note(String(localized: "yazı yazdı"))
            if platform == .android {
                guard let screen = screen(of: device) else { return foreign }
                await screen.type(text)
            } else {
                guard await simctl(["pbcopy", device.id], input: Data(text.utf8)).status == 0, let simulator = try? simulator(of: device) else { return .failure("Yazı gönderilemedi.") }
                simulator.pressPaste()
                try? await Task.sleep(for: .milliseconds(400))
            }
            return .text("Yazıldı. Sonucu görmek için device_screenshot kullan.")
        case "device_press":
            return await press(arguments["key"] as? String ?? "", on: device, note: note)
        default: return .failure("Bilinmeyen araç: \(name)")
        }
    }

    private var foreign: ToolOutput { .failure("Bu emülatör Kokpit dışında açılmış. Kullanıcı kapatıp Kokpit'ten başlatmalı.") }

    /// Kimlik ya da ad; ad tam tutmuyorsa içinde geçtiği ilk cihaz.
    static func match(_ text: String, in all: [VirtualDevice]) -> VirtualDevice? {
        all.first { $0.id.caseInsensitiveCompare(text) == .orderedSame } ?? all.first { $0.name.localizedCaseInsensitiveCompare(text) == .orderedSame }
            ?? all.first { $0.name.localizedCaseInsensitiveContains(text) }
    }

    private func describe(_ device: VirtualDevice, for projectID: Project.ID, store: WorkspaceStore) -> String {
        let other = store.otherProject(using: device, than: projectID).map { "\($0.name) projesi kullanıyor" }
        return device.name + " (" + [device.system, device.isRunning ? "açık" : nil, other].compactMap(\.self).joined(separator: ", ") + ")"
    }

    private func open(_ device: VirtualDevice) async -> ToolOutput {
        if !device.isRunning { await start(device) }
        if let failure = failure[device.id] { return .failure(failure) }
        let all = devices[device.platform] ?? []
        guard let current = all.first(where: { $0.id == device.id }), current.isRunning else { return .failure("Cihaz açılamadı.") }
        return .text("\(current.name) (\(current.system)) açık. Kimliği: \(current.serial ?? current.id). Diğer cihazlar: "
            + all.filter { $0.id != current.id }.prefix(20).map(\.name).joined(separator: ", "))
    }

    /// Ekran görüntüsündeki yer → 0…1.
    private func point(_ arguments: [String: Any], _ x: String, _ y: String, on device: VirtualDevice) async -> CGPoint? {
        guard let x = (arguments[x] as? NSNumber)?.doubleValue, let y = (arguments[y] as? NSNumber)?.doubleValue,
              let shot = await screenshot(of: device, prefersLive: true), let size = DeviceImage.fitted(shot, longSide: Self.agentLongSide)?.size,
              x >= 0, y >= 0, x <= size.width, y <= size.height else { return nil }
        return CGPoint(x: x / size.width, y: y / size.height)
    }

    private func drag(_ device: VirtualDevice, from: CGPoint, to: CGPoint, seconds: Double) async -> ToolOutput {
        let steps = from == to ? 1 : max(Int(seconds / 0.016), 4)
        func place(_ step: Int) -> CGPoint {
            let part = Double(step) / Double(steps)
            return CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part)
        }
        let send: (CGPoint, NSEvent.EventType) -> Void
        if device.platform == .android {
            guard let screen = screen(of: device) else { return foreign }
            send = { screen.touch($0, isDown: $1 != .leftMouseUp) }
        } else {
            guard let simulator = try? simulator(of: device) else { return .failure("Simülatörün ekranına bağlanılamadı.") }
            let degrees = rotations[device.id, default: 0]
            send = { simulator.touch(at: Self.upright($0, clockwise: degrees), type: $1) }
        }
        send(from, .leftMouseDown)
        for step in 1...steps {
            try? await Task.sleep(for: .seconds(seconds / Double(steps)))
            if from != to { send(place(step), .leftMouseDragged) }
        }
        send(to, .leftMouseUp)
        try? await Task.sleep(for: .milliseconds(500))
        return .text("Yapıldı. Sonucu görmek için device_screenshot kullan.")
    }

    /// Saat yönünde çevrilmiş ekrandaki yer (0…1) → cihazın dik duruşundaki yer.
    static func upright(_ point: CGPoint, clockwise degrees: Int) -> CGPoint {
        switch degrees {
        case 90: CGPoint(x: point.y, y: 1 - point.x)
        case 180: CGPoint(x: 1 - point.x, y: 1 - point.y)
        case 270: CGPoint(x: 1 - point.y, y: point.x)
        default: point
        }
    }

    private func press(_ key: String, on device: VirtualDevice, note: (String) -> Void) async -> ToolOutput {
        switch (key, device.platform) {
        case ("home", _): goHome(device)
        case ("back", .android), ("recents", .android), ("enter", .android):
            guard let screen = screen(of: device) else { return foreign }
            screen.press(key == "back" ? "GoBack" : key == "recents" ? "AppSwitch" : "Enter")
        case ("enter", .ios): (try? simulator(of: device))?.pressReturn()
        case ("rotate", _): await rotate(device)
        case ("dark_mode", _): await toggleAppearance(device)
        default: return .failure("key şunlardan biri olmalı: home, enter, rotate, dark_mode; Android'de ayrıca back ve recents.")
        }
        let done = ["home": String(localized: "ana ekrana döndü"), "back": String(localized: "geri gitti"), "recents": String(localized: "son uygulamaları açtı"), "enter": String(localized: "Enter'a bastı"),
                    "rotate": String(localized: "ekranı döndürdü"), "dark_mode": String(localized: "koyu görünümü değiştirdi")]
        if let text = done[key] { note(text) }
        try? await Task.sleep(for: .milliseconds(600))
        return .text("Yapıldı. Sonucu görmek için device_screenshot kullan.")
    }
}
