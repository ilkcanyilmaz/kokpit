import SwiftUI

/// Çakışan bir dosyada, her blok için iki taraftan hangi satırların kalacağını seçtiren pencere.
struct MergeEditor: View {
    let path: String
    let directory: String
    /// Rebase'de taraflar terstir: "bu taraf" üzerine taşınan dal, "gelen" kendi commit'indir.
    let isRebase: Bool
    /// Claude bu klasörde çalışıyor ya da başka bir git işlemi sürüyor; seçimler durur, kaydetmek için beklenir.
    let isBlocked: Bool
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var document: ConflictDocument?
    @State private var choices: [ConflictDocument.Choice] = []
    @State private var failure: String?
    @State private var editing: LineID?
    @FocusState private var focused: LineID?

    private struct LineID: Hashable {
        var hunk: Int
        var isOurs: Bool
        var line: Int
    }

    private var oursTitle: String { isRebase ? String(localized: "Ours (üzerine rebase edilen)") : String(localized: "Ours (bu branch)") }
    private var theirsTitle: String { isRebase ? String(localized: "Theirs (kendi commit'in)") : String(localized: "Theirs (gelen)") }
    private var decidedCount: Int { choices.count { $0.decided } }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.merge").foregroundStyle(.secondary).accessibilityHidden(true)
                Text(path).font(.headline.monospaced()).lineLimit(1).truncationMode(.head)
                Spacer()
                if document != nil {
                    Text("\(decidedCount) / \(choices.count) conflict karara bağlandı")
                        .font(.callout.monospacedDigit())
                        .foregroundStyle(decidedCount == choices.count ? .green : .secondary)
                }
            }
            .padding(12)
            Divider()
            if let document {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(numbered(document).enumerated()), id: \.offset) { _, item in
                            switch item.segment {
                            case .text(let lines): contextBlock(lines)
                            case .conflict(let hunk): hunkBlock(hunk, index: item.hunkIndex)
                            }
                        }
                    }
                    .padding(.vertical, 8)
                }
            } else {
                ContentUnavailableView("Dosya açılamadı", systemImage: "doc.questionmark",
                                       description: Text(failure ?? String(localized: "Dosya okunuyor…")))
                    .frame(maxHeight: .infinity)
            }
            Divider()
            HStack {
                Text("Seçili satırlar kalır: önce “\(oursTitle)”, sonra “\(theirsTitle)” altında seçilenler. Bir satırı kalem simgesiyle yerinde düzenle; bloğu serbestçe yazmak için “Sonucu düzenle”ye bas.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Vazgeç", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Kaydet ve çözüldü işaretle") {
                    if let text = document?.resolved(choices) {
                        onSave(text)
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(document == nil || decidedCount != choices.count || isBlocked)
                .help(isBlocked ? "Claude'un turu ya da süren git işlemi bitince kaydedebilirsin" : "")
            }
            .padding(12)
        }
        .frame(minWidth: 720, idealWidth: 860, minHeight: 480, idealHeight: 640)
        .task { load() }
    }

    private func load() {
        guard let text = try? String(contentsOfFile: directory + "/" + path, encoding: .utf8) else {
            failure = String(localized: "Dosya metin olarak okunamadı (ikili dosya olabilir). Bir tarafın halini bütünüyle almak için “Elle çöz” menüsünü kullan.")
            return
        }
        guard let parsed = ConflictDocument.parse(text) else {
            failure = String(localized: "Dosyada conflict bloğu bulunamadı ya da işaretler bozuk. Düzenlediysen “Düzenledim: çözüldü olarak işaretle”yi kullan.")
            return
        }
        choices = Array(repeating: .init(), count: parsed.hunks.count)
        document = parsed
    }

    private struct Numbered {
        var segment: ConflictDocument.Segment
        var hunkIndex: Int
    }

    private func numbered(_ document: ConflictDocument) -> [Numbered] {
        var index = -1
        return document.segments.map { segment in
            if case .conflict = segment { index += 1 }
            return Numbered(segment: segment, hunkIndex: max(index, 0))
        }
    }

    /// Çakışmayan metin: bağlam için baştan ve sondan birkaç satır.
    private func contextBlock(_ lines: [String]) -> some View {
        let edge = 3
        let shown: [String] = lines.count > edge * 2 + 1
            ? Array(lines.prefix(edge)) + [String(localized: "⋯ \(lines.count - edge * 2) satır")] + Array(lines.suffix(edge))
            : lines
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(shown.enumerated()), id: \.offset) { _, line in
                Text(line.isEmpty ? " " : line)
                    .font(.callout.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.leading, 38)
                    .padding(.vertical, 1)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func hunkBlock(_ hunk: ConflictDocument.Hunk, index: Int) -> some View {
        let choice = choices[index]
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: choice.decided ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(choice.decided ? .green : .orange)
                    .accessibilityLabel(choice.decided ? "Karara bağlandı" : "Karar bekliyor")
                Text("Conflict \(index + 1)").font(.callout.weight(.semibold))
                Spacer()
                if choice.custom == nil {
                    Button(oursTitle) { set(index, ours: Set(hunk.ours.indices), theirs: []) }
                    Button(theirsTitle) { set(index, ours: [], theirs: Set(hunk.theirs.indices)) }
                    Button("İkisi de") { set(index, ours: Set(hunk.ours.indices), theirs: Set(hunk.theirs.indices)) }
                    Button("Hiçbiri") { set(index, ours: [], theirs: []) }
                    Button("Sonucu düzenle", systemImage: "pencil") { startCustom(index, hunk: hunk) }
                        .help("Bu bloğun sonucunu serbestçe yaz: satır ekle, sil, iki tarafı harmanla")
                } else {
                    Button("Seçime dön") { choices[index].custom = nil }
                        .help("Yazdığın metni bırakır ve satır seçimine döner")
                }
            }
            .controlSize(.small)
            if choice.custom != nil {
                Text("Bu bloğun yerine geçecek metin").font(.caption.weight(.medium)).foregroundStyle(.green)
                TextEditor(text: Binding { choices[index].custom ?? "" } set: { choices[index].custom = $0 })
                    .font(.callout.monospaced())
                    .scrollContentBackground(.hidden)
                    .padding(4)
                    .background(.background.opacity(0.6), in: .rect(cornerRadius: 6))
                    .frame(height: CGFloat(min(max((choice.custom ?? "").components(separatedBy: "\n").count + 1, 4), 16)) * 18)
                    .accessibilityLabel("Conflict \(index + 1) sonucu")
            } else {
                side(title: "\(oursTitle) · \(hunk.oursLabel)", hunk: index, isOurs: true, lines: hunk.ours, selected: choice.ours, edits: choice.oursEdits, tint: .blue)
                side(title: "\(theirsTitle) · \(hunk.theirsLabel)", hunk: index, isOurs: false, lines: hunk.theirs, selected: choice.theirs, edits: choice.theirsEdits, tint: .purple)
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 8))
        .padding(.horizontal, 10)
        .padding(.vertical, 4)
    }

    private func side(title: String, hunk: Int, isOurs: Bool, lines: [String], selected: Set<Int>, edits: [Int: String], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(tint).lineLimit(1).padding(.bottom, 2)
            if lines.isEmpty {
                Text("Bu tarafta satır yok (silinmiş).").font(.caption).foregroundStyle(.secondary).padding(.leading, 28)
            }
            ForEach(Array(lines.enumerated()), id: \.offset) { offset, line in
                let id = LineID(hunk: hunk, isOurs: isOurs, line: offset)
                let isOn = selected.contains(offset)
                let original = ConflictDocument.Hunk.bare(line)
                let shown = edits[offset] ?? original
                HStack(spacing: 8) {
                    Button { toggle(hunk, line: offset, ours: isOurs) } label: {
                        Image(systemName: isOn ? "checkmark.square.fill" : "square").foregroundStyle(isOn ? tint : .secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(shown.isEmpty ? String(localized: "Boş satır") : shown)
                    .accessibilityValue(isOn ? "Seçili" : "Seçili değil")
                    if editing == id {
                        TextField("Satır", text: Binding { shown } set: { edit(id, text: $0, original: original) })
                            .textFieldStyle(.plain)
                            .font(.callout.monospaced())
                            .focused($focused, equals: id)
                            .onSubmit { editing = nil }
                            .onExitCommand { editing = nil }
                    } else {
                        Text(shown.isEmpty ? " " : shown)
                            .font(.callout.monospaced())
                            .foregroundStyle(isOn ? .primary : .secondary)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(.rect)
                            .onTapGesture { toggle(hunk, line: offset, ours: isOurs) }
                            .accessibilityHidden(true)
                    }
                    if edits[offset] != nil, editing != id {
                        Button("Düzenlemeyi geri al", systemImage: "arrow.uturn.backward") { edit(id, text: original, original: original) }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .help("Satırı özgün haline döndür")
                    }
                    Button(editing == id ? "Düzenlemeyi bitir" : "Satırı düzenle", systemImage: editing == id ? "checkmark" : (edits[offset] != nil ? "pencil.circle.fill" : "pencil")) {
                        if editing == id {
                            editing = nil
                        } else {
                            editing = id
                            focused = id
                        }
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
                    .foregroundStyle(edits[offset] != nil ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
                    .help(editing == id ? "Düzenlemeyi bitir (Return)" : "Bu satırı yerinde düzenle")
                }
                .padding(.vertical, 2)
                .padding(.horizontal, 6)
                .background(isOn ? tint.opacity(0.14) : .clear, in: .rect(cornerRadius: 4))
            }
        }
    }

    /// Düzenlenen satır seçilir; özgün metne dönülürse düzenleme kaydı silinir.
    private func edit(_ id: LineID, text: String, original: String) {
        var choice = choices[id.hunk]
        let value: String? = text == original ? nil : text
        if id.isOurs {
            choice.oursEdits[id.line] = value
            if value != nil { choice.ours.insert(id.line) }
        } else {
            choice.theirsEdits[id.line] = value
            if value != nil { choice.theirs.insert(id.line) }
        }
        if value != nil { choice.decided = true }
        choices[id.hunk] = choice
    }

    /// Serbest düzenleme şimdiki seçimle başlar; henüz seçim yoksa iki tarafın bütün satırlarıyla.
    private func startCustom(_ index: Int, hunk: ConflictDocument.Hunk) {
        var choice = choices[index]
        if !choice.decided {
            choice.ours = Set(hunk.ours.indices)
            choice.theirs = Set(hunk.theirs.indices)
        }
        choice.custom = hunk.lines(for: choice).map(ConflictDocument.Hunk.bare).joined(separator: "\n")
        choice.decided = true
        editing = nil
        choices[index] = choice
    }

    private func set(_ index: Int, ours: Set<Int>, theirs: Set<Int>) {
        var choice = choices[index]
        choice.ours = ours
        choice.theirs = theirs
        choice.decided = true
        choices[index] = choice
    }

    private func toggle(_ index: Int, line: Int, ours: Bool) {
        var choice = choices[index]
        if ours { choice.ours.formSymmetricDifference([line]) } else { choice.theirs.formSymmetricDifference([line]) }
        choice.decided = true
        choices[index] = choice
    }
}
