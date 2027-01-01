import Foundation

/// Claude modellerinin adları; Mac ve telefon aynı biçimde yazar.
enum ModelName {
    /// "opus" → "Opus"; tam model adı ise "Opus 5.5".
    static func label(_ model: String) -> String {
        model.hasPrefix("claude-") ? versioned(model) : model.capitalized
    }

    /// "claude-haiku-5-5" → "Haiku 5.5", "claude-opus-4-1-20250805" → "Opus 4.1". Tanınmayan ad olduğu gibi kalır.
    static func versioned(_ id: String) -> String {
        let base = id.split(separator: "[").first.map(String.init) ?? id
        var parts = base.split(separator: "-").map(String.init)
        guard parts.first == "claude", parts.count >= 2 else { return id }
        parts.removeFirst()
        let numbers = parts.dropFirst().filter { $0.allSatisfy(\.isNumber) && $0.count < 4 }
        guard parts[0].allSatisfy(\.isLetter) else { return id }
        return ([parts[0].capitalized] + (numbers.isEmpty ? [] : [numbers.joined(separator: ".")])).joined(separator: " ")
    }

    /// Model menüsünün bölümleri: her takma adın altında o ailenin sürümleri.
    static func families(aliases: [String], versions: [String]) -> [(alias: String, versions: [String])] {
        aliases.map { alias in (alias, versions.filter { $0.hasPrefix("claude-\(alias)-") }) }
    }

    /// Menüde işaretlenecek satır: bağlam eki ("[1m]") ve tarih atılır. Sürüm listede yoksa `nil`: yanlış satır işaretlenmez.
    static func selection(_ model: String?, aliases: [String], versions: [String]) -> String? {
        guard let model else { return nil }
        let base = model.lowercased().split(separator: "[").first.map(String.init) ?? ""
        if aliases.contains(base) || versions.contains(base) { return base }
        let undated = base.replacing(/-\d{8}$/, with: "")
        if versions.contains(undated) { return undated }
        // Sürümleri bildirmeyen eski Mac: yalnızca aile bilinir.
        return versions.isEmpty ? aliases.first { base.contains($0) } : nil
    }
}
