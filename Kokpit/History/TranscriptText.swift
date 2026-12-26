import Foundation

/// Bir Claude konuşmasının kaydını telefondaki okuma kipi için düz metne çevirir: istemler, yanıtlar ve araç
/// çağrılarının tek satırlık özeti. Düşünme blokları ve araç çıktıları alınmaz. Hiçbir şey yazmaz.
enum TranscriptText {
    /// Metin telefona hazırlanıyorsa telefonun dili; `nil` iken (Mac'in konuşma görünümü) arayüzün dili kullanılır.
    @TaskLocal static var phoneLanguage: AppLanguage?

    private static func text(_ resource: LocalizedStringResource) -> String {
        phoneLanguage.map { String(resource, in: $0) } ?? String(localized: resource)
    }

    struct Result: Equatable, Sendable {
        var text: String
        /// Konuşmanın başı sınıra sığmadığı için atıldı.
        var truncated: Bool
    }

    /// Kayıt sondan başa okunur; `limit` karaktere ulaşınca ya da `scanLimit` bayt tarandığında durulur.
    static func render(file: URL, limit: Int = 300_000, scanLimit: Int = 48 * 1024 * 1024) -> Result? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        var blocks: [String] = []
        var count = 0
        var end = data.endIndex
        var truncated = false
        while end > data.startIndex {
            if count >= limit || data.endIndex - end > scanLimit {
                truncated = true
                break
            }
            let start = data[data.startIndex..<end].lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex
            let line = data[start..<end]
            end = max(start - 1, data.startIndex)
            if start == data.startIndex { end = data.startIndex }
            guard !line.isEmpty, let block = block(from: line) else { continue }
            blocks.append(block)
            count += block.count
        }
        return Result(text: blocks.reversed().joined(separator: "\n\n"), truncated: truncated)
    }

    /// Konuşma görünümü için kaydın son kısmı ve okumanın kaldığı yer.
    struct Tail: Equatable, Sendable {
        var items: [ChatItem]
        var truncated = false
        /// Son tam satırın bittiği bayt; sonraki okuma buradan sürer.
        var offset: Int
    }

    /// Kaydın sonundan `limit` karakterlik parça; yalnızca tamamlanmış satırlar okunur. Dosya yoksa `nil`.
    static func tail(file: URL, limit: Int = 200_000, scanLimit: Int = 48 * 1024 * 1024) -> Tail? {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return nil }
        let complete = data.lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex
        var groups: [[ChatItem]] = []
        var count = 0
        var end = complete
        var truncated = false
        while end > data.startIndex {
            if count >= limit || complete - end > scanLimit {
                truncated = true
                break
            }
            // `end` bir satır sonunun hemen ardıdır; satır ondan önceki satır sonuna kadar uzanır.
            let start = data[data.startIndex..<(end - 1)].lastIndex(of: 0x0A).map { $0 + 1 } ?? data.startIndex
            let line = data[start..<(end - 1)]
            end = start
            let found = items(from: line)
            guard !found.isEmpty else { continue }
            groups.append(found)
            count += found.reduce(0) { $0 + $1.text.count + ($1.detail?.count ?? 0) }
        }
        return Tail(items: groups.reversed().flatMap { $0 }, truncated: truncated, offset: complete - data.startIndex)
    }

    /// `offset`ten sonra eklenen tam satırlar. Dosya yoksa, küçüldüyse ya da eklenen kısım `maxBytes`ı aşıyorsa `nil`:
    /// çağıran baştan okur.
    static func appended(file: URL, from offset: Int, maxBytes: Int = 8 * 1024 * 1024) -> Tail? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        guard let size = try? handle.seekToEnd(), Int(size) >= offset, Int(size) - offset <= maxBytes,
              (try? handle.seek(toOffset: UInt64(offset))) != nil, let data = try? handle.readToEnd() ?? Data() else { return nil }
        guard let last = data.lastIndex(of: 0x0A) else { return Tail(items: [], offset: offset) }
        let lines = data[data.startIndex...last].split(separator: 0x0A, omittingEmptySubsequences: true)
        return Tail(items: lines.flatMap { items(from: Data($0)) }, offset: offset + (last - data.startIndex) + 1)
    }

    /// Tek bir kayıt satırının parçaları: kullanıcı iletisi tek parça, yanıt ise metin ve araç çağrıları sırasıyla.
    static func items(from line: Data) -> [ChatItem] {
        guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = object["type"] as? String, type == "user" || type == "assistant",
              object["isSidechain"] as? Bool != true, object["isMeta"] as? Bool != true,
              let message = object["message"] as? [String: Any] else { return [] }
        var parts: [ChatItem] = []
        var results: [ChatItem] = []
        if let string = message["content"] as? String {
            parts.append(ChatItem(role: .assistant, text: string))
        } else if let items = message["content"] as? [[String: Any]] {
            for item in items {
                switch item["type"] as? String {
                case "text":
                    if let text = item["text"] as? String { parts.append(ChatItem(role: .assistant, text: text)) }
                case "tool_use" where type == "assistant":
                    let name = item["name"] as? String ?? text("araç"), input = item["input"] as? [String: Any] ?? [:]
                    parts.append(ChatItem(role: .tool, text: toolSummary(name: name, input: input), id: item["id"] as? String, detail: toolDetail(input: input)))
                case "tool_result" where type == "user":
                    let output = resultText(item["content"])
                    if !output.isEmpty, let id = item["tool_use_id"] as? String {
                        results.append(ChatItem(role: .result, text: output, id: id, isError: item["is_error"] as? Bool == true ? true : nil))
                    }
                case "image" where type == "user":
                    parts.append(ChatItem(role: .assistant, text: text("[görsel]")))
                default:
                    break
                }
            }
        }
        parts = parts.compactMap { part in
            let text = part.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : ChatItem(role: part.role, text: text, id: part.id, detail: part.detail)
        }
        guard type == "user" else { return parts }
        let text = parts.map(\.text).joined(separator: "\n")
        // Komut ve sistem etiketleriyle başlayan iletiler kullanıcının yazdığı istem değildir.
        guard !text.isEmpty, !text.hasPrefix("<") else { return results }
        return results + [ChatItem(role: object["isCompactSummary"] as? Bool == true ? .summary : .user, text: text)]
    }

    /// Araç çıktısının metni, `limit` karakterle sınırlı: uzun çıktının başı ve sonu kalır.
    static func resultText(_ content: Any?, limit: Int = 1500) -> String {
        var text = ""
        if let string = content as? String {
            text = string
        } else if let items = content as? [[String: Any]] {
            text = items.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }.joined(separator: "\n")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count > limit else { return text }
        return String(text.prefix(limit * 2 / 3)) + "\n" + Self.text("… (\(text.count - limit) karakter atlandı) …") + "\n" + String(text.suffix(limit / 3))
    }

    /// Araç çağrısının tamamı: komut varsa o, yoksa girdiler satır satır.
    static func toolDetail(input: [String: Any], limit: Int = 2000) -> String? {
        guard !input.isEmpty else { return nil }
        let text: String
        if let command = input["command"] as? String, input.keys.allSatisfy({ ["command", "description", "timeout", "run_in_background"].contains($0) }) {
            text = command
        } else {
            text = input.keys.sorted().map { key in
                let value = input[key]
                let shown = value as? String ?? (value.flatMap { try? JSONSerialization.data(withJSONObject: $0, options: [.fragmentsAllowed, .sortedKeys]) }.map { String(decoding: $0, as: UTF8.self) } ?? "")
                return "\(key): \(shown)"
            }.joined(separator: "\n")
        }
        return text.count > limit ? String(text.prefix(limit)) + "…" : text
    }

    /// Tek bir kayıt satırının metni; gösterilecek bir şeyi yoksa `nil`.
    static func block(from line: Data) -> String? {
        let text = items(from: line).compactMap { item -> String? in
            switch item.role {
            case .user: "❯ " + item.text
            case .summary: Self.text("── Önceki konuşmanın özeti ──") + "\n" + item.text
            case .tool: "⏺ " + item.text
            case .assistant: item.text
            case .result: nil
            }
        }.joined(separator: "\n")
        return text.isEmpty ? nil : text
    }

    /// Araç çağrısı tek satırda: adı ve ne üzerinde çalıştığı.
    static func toolLine(name: String, input: [String: Any]) -> String { "⏺ " + toolSummary(name: name, input: input) }

    static func toolSummary(name: String, input: [String: Any]) -> String {
        let detail = ["command", "file_path", "pattern", "description", "url", "query", "prompt", "skill"].lazy
            .compactMap { input[$0] as? String }
            .first { !$0.isEmpty }
        guard let detail else { return name }
        let single = detail.split(whereSeparator: \.isNewline).first.map(String.init) ?? detail
        return "\(name): \(single.count > 140 ? String(single.prefix(140)) + "…" : single)"
    }
}
