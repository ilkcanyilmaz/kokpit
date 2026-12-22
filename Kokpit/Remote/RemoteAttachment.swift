import Foundation

/// Telefondan paylaşılan dosyaların Mac'te saklanması. Dosyalar terminale bırakılan görüntülerle aynı geçici klasöre,
/// her biri kendi alt klasörüne yazılır; adı korunur ki Claude ve kullanıcı neyin geldiğini görsün.
enum RemoteAttachment {
    /// Telefondan gelen ad: yol ayırıcıları, denetim karakterleri ve baştaki noktalar atılır; boş kalırsa "gorsel".
    nonisolated static func safeName(_ name: String) -> String {
        let cleaned = String(name.unicodeScalars.filter { $0.properties.generalCategory != .control && $0 != "/" && $0 != ":" }
            .map(Character.init))
        let trimmed = cleaned.trimmingCharacters(in: .whitespaces).drop { $0 == "." }
        let limited = String(trimmed.prefix(120))
        return limited.isEmpty ? "gorsel" : limited
    }

    /// Dosyayı `directory` altında yeni bir klasöre yazar; boşsa, sınırı aşıyorsa ya da yazılamazsa `nil`.
    nonisolated static func save(_ data: Data, name: String, in directory: URL) -> URL? {
        guard !data.isEmpty, data.count <= RemoteProtocol.attachmentLimit else { return nil }
        let folder = directory.appending(path: UUID().uuidString)
        let file = folder.appending(path: safeName(name))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try data.write(to: file, options: .withoutOverwriting)
            return file
        } catch {
            return nil
        }
    }
}
