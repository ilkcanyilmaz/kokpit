import Foundation

/// Bu Mac'teki bir sanal cihaz: iOS simülatörü ya da Android sanal cihazı (AVD).
struct VirtualDevice: Identifiable, Hashable, Sendable {
    /// iOS'ta UDID, Android'de AVD adı.
    var id: String
    var platform: DevicePlatform
    var name: String
    /// "iOS 27.2" ya da "Android API 37" gibi.
    var system: String
    var isRunning = false
    /// Çalışan emülatörün adb seri numarası.
    var serial: String?
    /// Emülatörün çalıştığı adb'den değil kendi kaydından biliniyor.
    var isRecorded = false
    /// Android ekranının dik duruştaki piksel boyutu.
    var pixels: CGSize = .zero
    /// Android'in tuş aygıtı var; yoksa emülatöre gönderilen tuşlar kaybolur.
    var hasKeyboard = true

    /// Aranan her sözcük adda ya da sistem sürümünde geçmeli; büyük/küçük harf ve aksan fark etmez.
    func matches(_ query: String) -> Bool {
        let text = PaletteItem.fold(name + " " + system)
        return PaletteItem.fold(query).split(separator: " ").allSatisfy { text.contains($0) }
    }
}

/// `simctl` ve Android SDK çıktılarının ayrıştırılması; süreç çalıştırmadığı için ayrı sınanır.
enum DeviceParser {
    /// `xcrun simctl list devices available -j` çıktısındaki iPhone ve iPad'ler: en yeni iOS önce, içinde simctl sırasıyla.
    static func simulators(_ json: Data) -> [VirtualDevice] {
        struct List: Decodable {
            struct Device: Decodable { var udid: String; var name: String; var state: String }
            var devices: [String: [Device]]
        }
        guard let list = try? JSONDecoder().decode(List.self, from: json) else { return [] }
        return list.devices.compactMap { runtime, devices -> (version: String, devices: [List.Device])? in
            guard let range = runtime.range(of: "SimRuntime.iOS-") else { return nil }
            return (runtime[range.upperBound...].replacingOccurrences(of: "-", with: "."), devices)
        }
        .sorted { $0.version.compare($1.version, options: .numeric) == .orderedDescending }
        .flatMap { runtime in
            runtime.devices.map {
                VirtualDevice(id: $0.udid, platform: .ios, name: $0.name, system: "iOS \(runtime.version)", isRunning: $0.state == "Booted")
            }
        }
    }

    /// `emulator -list-avds`: satır başına bir ad; araya karışan günlük satırları boşluk ya da `|` içerir.
    static func avds(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty && !$0.contains(" ") && !$0.contains("|") }
    }

    /// `ad=değer` satırları (config.ini ve çalışan emülatör kayıtları).
    static func ini(_ text: String) -> [String: String] {
        var values: [String: String] = [:]
        for line in text.split(whereSeparator: \.isNewline) {
            guard let equals = line.firstIndex(of: "=") else { continue }
            values[line[..<equals].trimmingCharacters(in: .whitespaces)] = line[line.index(after: equals)...].trimmingCharacters(in: .whitespaces)
        }
        return values
    }

    static func android(avd: String, config: [String: String]) -> VirtualDevice {
        let level = config["target"].flatMap { $0.split(separator: "-").last.map(String.init) }
            ?? config["image.sysdir.1"].flatMap { path in path.split(separator: "/").first { $0.hasPrefix("android-") }.map { String($0.dropFirst(8)) } }
        return VirtualDevice(id: avd, platform: .android, name: config["avd.ini.displayname"] ?? avd.replacingOccurrences(of: "_", with: " "),
                             system: level.map { "Android API \($0)" } ?? "Android",
                             pixels: CGSize(width: Double(config["hw.lcd.width"] ?? "") ?? 1080, height: Double(config["hw.lcd.height"] ?? "") ?? 2400),
                             // Ayar yazılmamışsa emülatör klavyeyi kapalı sayar.
                             hasKeyboard: ["yes", "true", "1"].contains(config["hw.keyboard"]?.lowercased()))
    }

    /// adb'nin bildirdiği emülatörleri listeye işler. Android Studio ya da Unity adb'yi yeniden başlatınca liste bir süre boş
    /// ya da eksik gelir; önceden açık olan cihaz, süreci yaşıyorsa ya da liste hiç alınamadıysa açık kalır. Kendi kaydından
    /// bilinen emülatör, kaydı silinince kapanmıştır; adb'ye sorulmamış olsa da açık sayılmaz.
    static func running(_ found: [VirtualDevice], serials: [VirtualDevice.ID: String], recorded: Set<VirtualDevice.ID> = [], before: [VirtualDevice],
                        isListed: Bool, isAlive: (VirtualDevice.ID) -> Bool) -> [VirtualDevice] {
        found.map { device in
            var device = device
            let last = before.first { $0.id == device.id && $0.isRunning }
            let isGone = (isListed || last?.isRecorded == true) && !isAlive(device.id)
            device.serial = serials[device.id] ?? (isGone ? nil : last?.serial)
            device.isRunning = device.serial != nil
            device.isRecorded = recorded.contains(device.id)
            return device
        }
    }

    /// `adb devices` çıktısındaki emülatörlerin seri numaraları.
    static func emulatorSerials(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).compactMap { line in
            let parts = line.split(whereSeparator: \.isWhitespace)
            guard parts.count == 2, parts[0].hasPrefix("emulator-"), parts[1] == "device" || parts[1] == "offline" else { return nil }
            return String(parts[0])
        }
    }
}

/// gRPC iletilerinde kullanılan protobuf kodlaması; yalnızca emülatörün gereken alanları için.
enum Wire {
    static func varint(_ value: UInt64) -> Data {
        var value = value, bytes = Data()
        repeat {
            let low = UInt8(value & 0x7F)
            value >>= 7
            bytes.append(value == 0 ? low : low | 0x80)
        } while value != 0
        return bytes
    }

    static func field(_ number: Int, _ value: Int) -> Data { varint(UInt64(number << 3)) + varint(UInt64(max(value, 0))) }
    static func field(_ number: Int, _ bytes: Data) -> Data { varint(UInt64(number << 3 | 2)) + varint(UInt64(bytes.count)) + bytes }
    static func field(_ number: Int, _ text: String) -> Data { field(number, Data(text.utf8)) }

    /// gRPC çerçevesi: sıkıştırma baytı, büyük uçlu uzunluk, ileti.
    static func frame(_ message: Data) -> Data {
        var length = UInt32(message.count).bigEndian
        return Data([0]) + withUnsafeBytes(of: &length) { Data($0) } + message
    }

    enum Value { case number(UInt64), bytes(Data) }

    /// İletinin alanları. Bozuk ileti okunabildiği yere kadar döner.
    static func fields(_ data: Data) -> [Int: Value] {
        var result: [Int: Value] = [:]
        var index = data.startIndex
        func readVarint() -> UInt64? {
            var value: UInt64 = 0, shift: UInt64 = 0
            while index < data.endIndex, shift < 64 {
                let byte = data[index]
                index += 1
                value |= UInt64(byte & 0x7F) << shift
                if byte & 0x80 == 0 { return value }
                shift += 7
            }
            return nil
        }
        while index < data.endIndex, let key = readVarint() {
            let number = Int(key >> 3)
            switch key & 7 {
            case 0:
                guard let value = readVarint() else { return result }
                result[number] = .number(value)
            case 2:
                guard let count = readVarint(), count <= UInt64(data.endIndex - index) else { return result }
                result[number] = .bytes(data[index..<(index + Int(count))])
                index += Int(count)
            case 1: index += 8
            case 5: index += 4
            default: return result
            }
        }
        return result
    }
}
