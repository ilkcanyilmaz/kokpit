import AppKit

/// Claude'un cihaz araçları. Yerler son ekran görüntüsünün pikselleriyle verilir.
extension DeviceHub {
    static let toolNames: Set<String> = ["device_open", "device_screenshot", "device_tap", "device_swipe", "device_type", "device_press"]
    /// Claude'a verilen görüntünün uzun kenarı.
    static let agentLongSide: CGFloat = 1000

    /// - show: ilgili sekmeyi yan panelde açar.
    func runTool(_ name: String, arguments: [String: Any], show: (DevicePlatform) -> Void) async -> ToolOutput {
        guard allowsClaude else { return .failure("Kullanıcı cihazları kullanmanı durdurdu. Devam etmek için izin vermesini iste.") }
        guard let platform = (arguments["platform"] as? String).flatMap(DevicePlatform.init) else { return .failure("platform \"ios\" ya da \"android\" olmalı.") }
        await refresh(platform)
        switch missing[platform] {
        case .xcode: return .failure("Bu Mac'te Xcode yok; iOS simülatörü kullanılamaz.")
        case .androidStudio: return .failure("Bu Mac'te Android emülatörü yok.")
        case .noDevices: return .failure("Kurulu sanal cihaz yok.")
        case nil: break
        }
        if name == "device_open" { return await open(platform, named: arguments["device"] as? String, show: show) }
        guard let device = chosen(platform), device.isRunning else { return .failure("Açık cihaz yok. Önce device_open kullan.") }
        switch name {
        case "device_screenshot":
            agentActivity[platform] = String(localized: "ekrana baktı")
            guard let shot = await screenshot(of: device, prefersLive: true), let fitted = DeviceImage.fitted(shot, longSide: Self.agentLongSide) else { return .failure("Ekran görüntüsü alınamadı.") }
            return .image(fitted.data)
        case "device_tap":
            guard let point = await point(arguments, "x", "y", on: device) else { return .failure("x ve y son ekran görüntüsünün içinde olmalı.") }
            agentActivity[platform] = String(localized: "ekrana dokundu")
            let seconds = min(max(arguments["seconds"] as? Double ?? 0.08, 0.05), 5)
            return await drag(device, from: point, to: point, seconds: seconds)
        case "device_swipe":
            guard let from = await point(arguments, "x", "y", on: device), let to = await point(arguments, "to_x", "to_y", on: device) else {
                return .failure("x, y, to_x ve to_y son ekran görüntüsünün içinde olmalı.")
            }
            agentActivity[platform] = String(localized: "ekranı kaydırdı")
            return await drag(device, from: from, to: to, seconds: min(max(arguments["seconds"] as? Double ?? 0.3, 0.1), 5))
        case "device_type":
            guard let text = arguments["text"] as? String, !text.isEmpty, text.count <= 5000 else { return .failure("text boş olamaz.") }
            agentActivity[platform] = String(localized: "yazı yazdı")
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
            return await press(arguments["key"] as? String ?? "", on: device)
        default: return .failure("Bilinmeyen araç: \(name)")
        }
    }

    private var foreign: ToolOutput { .failure("Bu emülatör Kokpit dışında açılmış. Kullanıcı kapatıp Kokpit'ten başlatmalı.") }

    private func open(_ platform: DevicePlatform, named name: String?, show: (DevicePlatform) -> Void) async -> ToolOutput {
        let all = devices[platform] ?? []
        if let name, !name.isEmpty {
            guard let match = all.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) ?? all.first(where: { $0.name.localizedCaseInsensitiveContains(name) }) else {
                return .failure("\"\(name)\" bulunamadı. Olanlar: " + all.map(\.name).joined(separator: ", "))
            }
            choose(match)
        }
        guard let device = chosen(platform) else { return .failure("Kurulu sanal cihaz yok.") }
        show(platform)
        agentActivity[platform] = String(localized: "\(device.name) cihazını açtı")
        if !device.isRunning { await start(device) }
        if let failure = failure[device.id] { return .failure(failure) }
        guard let current = chosen(platform), current.isRunning else { return .failure("Cihaz açılamadı.") }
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

    private func press(_ key: String, on device: VirtualDevice) async -> ToolOutput {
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
        agentActivity[device.platform] = ["home": String(localized: "ana ekrana döndü"), "back": String(localized: "geri gitti"), "recents": String(localized: "son uygulamaları açtı"), "enter": String(localized: "Enter'a bastı"),
                                          "rotate": String(localized: "ekranı döndürdü"), "dark_mode": String(localized: "koyu görünümü değiştirdi")][key]
        try? await Task.sleep(for: .milliseconds(600))
        return .text("Yapıldı. Sonucu görmek için device_screenshot kullan.")
    }
}
