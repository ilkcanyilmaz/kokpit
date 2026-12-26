import SwiftUI

/// Bir dosyanın farkı: bölüm başlıkları, satır numaraları, kod renkleri ve satır içinde değişen parçanın vurgusu.
struct DiffPageView: View {
    let file: ChangedFile
    let page: DiffPage?
    let isSplit: Bool
    let canSend: Bool
    /// Kapalıyken kaydırmayı dıştaki görünüm yapar.
    var scrolls = true
    /// Dosyanın tamamını okur; gizlenen değişmemiş satırlar için.
    let content: () async -> [String]?
    let send: (String) -> Void

    /// Açılan boşluklar: bölüm kimliği → satırlar.
    @State private var opened: [Int: [DiffRow]] = [:]

    private var language: String? { file.name.contains(".") ? file.name.split(separator: ".").last.map(String.init) : file.name }

    var body: some View {
        Group {
            if let page, page.path == file.path {
                if page.sections.isEmpty {
                    ContentUnavailableView("Gösterilecek satır yok", systemImage: "doc", description: Text(emptyReason))
                } else if scrolls {
                    ScrollView { sections(page) }
                        // Dosya değişince baştan başlanır.
                        .id(file.path)
                } else {
                    sections(page)
                }
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: scrolls ? .infinity : nil)
        .background(Surface.terminal)
        // Dosya değişince ya da yeniden okununca satır numaraları kaymış olabilir.
        .onChange(of: page) { opened = [:] }
    }

    private func sections(_ page: DiffPage) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(page.sections) { section in
                gap(before: section)
                header(section)
                rows(section.rows)
            }
        }
        .padding(.bottom, 14)
    }

    private var emptyReason: String {
        if file.change == .renamed { return String(localized: "Dosya yalnızca taşındı; içeriği aynı.") }
        if file.added == nil { return String(localized: "Dosyanın içeriği metin olarak gösterilemiyor.") }
        return String(localized: "Dosya boş ya da yalnızca izinleri değişmiş.")
    }

    @ViewBuilder
    private func gap(before section: DiffSection) -> some View {
        if let lines = opened[section.id] {
            rows(lines)
        } else if !section.hidden.isEmpty {
            Button {
                Task { await open(section) }
            } label: {
                Label("\(section.hidden.count) değişmeyen satırı göster", systemImage: "ellipsis")
                    .font(.caption)
                    .foregroundStyle(Surface.muted)
                    .padding(.horizontal, 14)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }

    private func open(_ section: DiffSection) async {
        let shown = page
        guard let all = await content(), shown == page else { return }
        opened[section.id] = section.hidden.compactMap { number in
            guard all.indices.contains(number - 1) else { return nil }
            // Kimlikler farkın kendi satırlarıyla çakışmasın diye eksidir.
            return DiffRow(id: -1 - number, kind: .context, text: all[number - 1],
                           old: section.hiddenOld + number - section.hidden.lowerBound, new: number)
        }
    }

    private func header(_ section: DiffSection) -> some View {
        HStack(spacing: 8) {
            if !title(of: section).isEmpty {
                Text(title(of: section)).fontWeight(.semibold).lineLimit(1).truncationMode(.tail)
            }
            if let range = section.lineRange {
                Text(range.count == 1 ? "satır \(range.lowerBound)" : "satır \(range.lowerBound)–\(range.upperBound)")
                    .foregroundStyle(Surface.muted)
                    .monospacedDigit()
                    .fixedSize()
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .padding(.horizontal, 14)
        .frame(minHeight: 28)
        .background(Surface.panel)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func title(of section: DiffSection) -> String {
        if !section.title.isEmpty { return section.title }
        switch file.change {
        case .added: return String(localized: "Yeni dosya")
        case .deleted: return String(localized: "Silinen dosya")
        default: return section.lineRange?.lowerBound == 1 ? String(localized: "Dosya başı") : ""
        }
    }

    @ViewBuilder
    private func rows(_ rows: [DiffRow]) -> some View {
        if isSplit {
            ForEach(DiffSection.pairs(rows)) { pair in
                HStack(alignment: .top, spacing: 0) {
                    cell(pair.left, number: pair.left?.old)
                    Divider()
                    cell(pair.right, number: pair.right?.new)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            ForEach(rows) { row in
                HStack(alignment: .top, spacing: 0) {
                    number(row.old)
                    number(row.new)
                    line(row)
                }
                .background(background(row.kind))
                .contextMenu { menu(row) }
            }
        }
    }

    @ViewBuilder
    private func cell(_ row: DiffRow?, number value: Int?) -> some View {
        if let row {
            HStack(alignment: .top, spacing: 0) {
                number(value)
                line(row)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(background(row.kind))
            .contextMenu { menu(row) }
        } else {
            Surface.panel.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func number(_ value: Int?) -> some View {
        Text(value.map(String.init) ?? "")
            .foregroundStyle(Surface.muted)
            .font(.system(size: 11, design: .monospaced))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(width: 36, alignment: .trailing)
            .padding(.vertical, 2)
            .accessibilityHidden(true)
    }

    private func line(_ row: DiffRow) -> some View {
        HStack(alignment: .top, spacing: 0) {
            // Ekleme ve silme yalnızca renkle değil işaretle de ayrışır.
            Text(row.kind == .added ? "+" : row.kind == .removed ? "−" : "")
                .foregroundStyle(row.kind == .added ? Surface.done : Surface.removed)
                .frame(width: 24)
            Text(styled(row))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 1.5)
        .padding(.trailing, 12)
        .accessibilityElement(children: .combine)
    }

    private func background(_ kind: DiffLine.Kind) -> Color {
        switch kind {
        case .added: Surface.done.opacity(0.13)
        case .removed: Surface.removed.opacity(0.13)
        default: .clear
        }
    }

    /// Küçültülmüş dosyaların tek satırı yüz binlerce karakter olabilir; gösterimde kısaltılır.
    private static let longestLine = 2_000

    /// Renkli satır zemininin üstünde de okunan kod renkleri; sistem renkleri açık görünümde soluk kalıyor.
    private static func color(of kind: SyntaxHighlighter.Kind) -> Color? {
        switch kind {
        case .keyword: Surface.accountColor("pink")
        case .string: Surface.waiting
        case .type, .variable: Surface.adaptive(0x7FD6E8, 0x0B6478)
        case .number: Surface.accountColor("purple")
        case .comment, .meta: Surface.muted
        case .plain, .added, .removed: nil
        }
    }

    private func styled(_ row: DiffRow) -> AttributedString {
        guard !row.text.isEmpty else { return AttributedString(" ") }
        guard row.text.utf8.count <= Self.longestLine else { return AttributedString(row.text.prefix(Self.longestLine) + String(localized: " … (uzun satır kısaltıldı)")) }
        var text = AttributedString()
        for token in SyntaxHighlighter.tokens(row.text, language: language) {
            var part = AttributedString(token.text)
            if let color = Self.color(of: token.kind) { part.foregroundColor = color }
            text.append(part)
        }
        if let highlight = row.highlight, highlight.upperBound <= text.characters.count {
            let start = text.index(text.startIndex, offsetByCharacters: highlight.lowerBound)
            let end = text.index(text.startIndex, offsetByCharacters: highlight.upperBound)
            text[start..<end].backgroundColor = (row.kind == .added ? Surface.done : Surface.removed).opacity(0.32)
        }
        return text
    }

    private func menu(_ row: DiffRow) -> some View {
        Button("Bu satırı Claude'a gönder") { send(row.text) }.disabled(!canSend)
    }
}
