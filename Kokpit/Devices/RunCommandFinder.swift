import Foundation

/// Projeyi cihazda çalıştıracak komutu klasördeki dosyalardan bulur. `{cihaz}` yerine cihazın kimliği konur.
enum RunCommandFinder {
    static let placeholder = "{cihaz}"
    private static let skipped: Set<String> = ["node_modules", "Pods", "build", "dist", "DerivedData", "vendor", "Vendor", "ios", "android", "Carthage"]

    /// Önce klasörün kendisine, sonra iki düzeye kadar alt klasörlere bakar.
    static func find(_ platform: DevicePlatform, in directory: String) -> String? {
        var level = [""]
        for _ in 0...2 {
            var next: [String] = []
            for relative in level {
                let folder = relative.isEmpty ? directory : directory + "/" + relative
                if let command = command(platform, in: folder) {
                    return relative.isEmpty ? command : "cd \(quoted(relative)) && \(command)"
                }
                next += names(in: folder).filter { name in
                    var isFolder: ObjCBool = false
                    return !name.hasPrefix(".") && !skipped.contains(name) && !name.contains(".xc")
                        && FileManager.default.fileExists(atPath: folder + "/" + name, isDirectory: &isFolder) && isFolder.boolValue
                }.map { relative.isEmpty ? $0 : relative + "/" + $0 }
            }
            level = Array(next.prefix(60))
        }
        return nil
    }

    /// Komuttaki yer tutucuyu cihazın kimliğiyle değiştirir.
    static func fill(_ command: String, device: String) -> String { command.replacingOccurrences(of: placeholder, with: device) }

    static func quoted(_ text: String) -> String {
        let isPlain = !text.isEmpty && text.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "/._-+@".contains($0)) }
        return isPlain ? text : "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private static func names(in folder: String) -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []).sorted() }

    private static func command(_ platform: DevicePlatform, in folder: String) -> String? {
        let files = Set(names(in: folder))
        if files.contains("pubspec.yaml"), read(folder + "/pubspec.yaml").contains("sdk: flutter") { return "flutter run -d \(placeholder)" }
        if files.contains("package.json"), let command = node(platform, folder: folder, files: files) { return command }
        switch platform {
        case .ios: return xcode(folder: folder, files: files)
        case .android: return files.contains("gradlew") ? gradle(folder: folder) : nil
        }
    }

    private static func read(_ path: String) -> String { (try? String(contentsOfFile: path, encoding: .utf8)) ?? "" }

    private static func node(_ platform: DevicePlatform, folder: String, files: Set<String>) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: Data(read(folder + "/package.json").utf8)) as? [String: Any] else { return nil }
        let environment = platform == .android ? "ANDROID_SERIAL=\(placeholder) " : ""
        guard let script = (object["scripts"] as? [String: String])?[platform.rawValue] else {
            guard (object["dependencies"] as? [String: Any])?["expo"] != nil else { return nil }
            return platform == .ios ? "npx expo run:ios --device \(placeholder)" : environment + "npx expo run:android"
        }
        let runner = files.contains("pnpm-lock.yaml") ? "pnpm run" : files.contains("yarn.lock") ? "yarn"
            : files.contains("bun.lock") || files.contains("bun.lockb") ? "bun run" : "npm run"
        var command = "\(environment)\(runner) \(platform.rawValue)"
        // Tanınan araçlara seçili cihaz da söylenir; ötekiler açık olan cihazı kendileri bulur.
        if platform == .ios, !script.contains("&&") {
            let flag = script.contains("expo run:ios") ? "--device" : script.contains("react-native run-ios") ? "--udid" : nil
            if let flag, !script.contains(flag), !script.contains("--simulator") { command += (runner == "npm run" ? " --" : "") + " \(flag) \(placeholder)" }
        }
        return command
    }

    private static func xcode(folder: String, files: Set<String>) -> String? {
        guard let project = files.sorted().first(where: { $0.hasSuffix(".xcodeproj") }) else { return nil }
        guard read(folder + "/\(project)/project.pbxproj").contains("IPHONEOS_DEPLOYMENT_TARGET") else { return nil }
        let name = String(project.dropLast(10))
        let workspace = files.sorted().first { $0.hasSuffix(".xcworkspace") }
        let schemes = [workspace, project].compactMap(\.self).flatMap { names(in: folder + "/\($0)/xcshareddata/xcschemes") }
            .filter { $0.hasSuffix(".xcscheme") }.map { String($0.dropLast(9)) }
        let scheme = schemes.first { $0.localizedCaseInsensitiveContains("ios") || $0.localizedCaseInsensitiveContains("mobile") }
            ?? schemes.first { $0 == name } ?? schemes.first ?? name
        let source = workspace.map { "-workspace \(quoted($0))" } ?? "-project \(quoted(project))"
        // Derleme çıktısı projeye değil geçici klasöre yazılır. Aynı anda iki cihazda çalıştırılınca ikincisi derlemenin
        // bitmesini bekler; Xcode aynı klasöre iki derlemeyi birden yazamaz.
        return "OUT=\"${TMPDIR:-/tmp/}kokpit-ios/\"\(quoted(scheme)) && mkdir -p \"$OUT\" && lockf -k \"$OUT/kokpit.lock\" xcodebuild \(source) -scheme \(quoted(scheme)) -destination 'id=\(placeholder)' -derivedDataPath \"$OUT\" build"
            + " && APP=$(ls -dt \"$OUT\"/Build/Products/*-iphonesimulator/*.app | head -1)"
            + " && xcrun simctl install \(placeholder) \"$APP\""
            + " && xcrun simctl launch \(placeholder) \"$(defaults read \"$APP/Info\" CFBundleIdentifier)\""
    }

    private static func gradle(folder: String) -> String? {
        for module in ["app"] + names(in: folder).filter({ $0 != "app" }) {
            for file in ["build.gradle.kts", "build.gradle"] {
                let text = read(folder + "/\(module)/\(file)")
                guard let match = text.firstMatch(of: /applicationId\s*=?\s*["']([A-Za-z0-9_.]+)["']/) else { continue }
                return "ANDROID_SERIAL=\(placeholder) ./gradlew :\(module):installDebug && \"${ANDROID_HOME:-$HOME/Library/Android/sdk}/platform-tools/adb\" -s \(placeholder) shell monkey -p \(match.1) -c android.intent.category.LAUNCHER 1"
            }
        }
        return nil
    }
}
