import SwiftUI

/// Claude'un beklediği yanıt: ne sorduğu ve alt alta seçenekleri. Mac'teki konuşma görünümü ve telefon aynı kartı kullanır.
struct QuestionCard: View {
    let prompt: RemotePrompt?
    /// Claude Code'un bildirimi; soru ekrandan okunamadıysa türü buradan anlaşılır.
    let message: String?
    let onChoose: (RemotePrompt.Option) -> Void
    /// "Kendi yanıtını yaz" satırı; yazma terminalde sürer.
    let onCustom: (String) -> Void
    /// Seçenek okunamadığında: Return ya da "izin ver".
    let onAccept: (_ isPermission: Bool) -> Void
    let onCancel: () -> Void
    var onTerminal: (() -> Void)?

    @State private var chosen: String?

    private var options: [RemotePrompt.Option] { prompt?.options ?? [] }
    private var isQuestion: Bool { prompt?.step != nil }
    private var isPermission: Bool { !isQuestion && Self.isPermission(prompt: prompt, message: message) }

    static func isPermission(prompt: RemotePrompt?, message: String?) -> Bool {
        if let text = prompt?.text, text.localizedCaseInsensitiveContains("do you want to") { return true }
        guard message?.localizedCaseInsensitiveContains("permission") == true else { return false }
        // Seçenekli sorular da aynı bildirimi gönderir; onların seçenekleri "Yes" ile başlamaz.
        return prompt.map { $0.options.isEmpty || $0.options[0].label.hasPrefix("Yes") } ?? true
    }

    /// Ekrandan okunan metnin son satırı soru, üstü ayrıntıdır (ör. çalıştırılacak komut).
    static func split(_ text: String) -> (detail: String, question: String) {
        var lines = text.components(separatedBy: "\n")
        guard let last = lines.last, last.hasSuffix("?"), lines.count > 1 else { return (text, "") }
        lines.removeLast()
        return (lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines), last)
    }

    /// "(Önerilen)" eki addan ayrılır; kartta rozet olur.
    static func label(_ text: String) -> (name: String, isRecommended: Bool) {
        for suffix in ["(Önerilen)", "(Recommended)", "(önerilen)", "(recommended)"] where text.hasSuffix(suffix) {
            return (text.dropLast(suffix.count).trimmingCharacters(in: .whitespaces), true)
        }
        let always = "Yes, and don't ask again for "
        let plain = text.replacingOccurrences(of: "\u{2019}", with: "'")
        if plain.hasPrefix(always) { return (String(localized: "Evet, bir daha sorma: \(String(plain.dropFirst(always.count)))"), false) }
        if plain.hasPrefix("Yes, allow all edits during this session") { return (String(localized: "Evet, bu oturumdaki bütün düzenlemelere izin ver"), false) }
        switch text {
        case "Yes": return (String(localized: "Evet"), false)
        case "No": return (String(localized: "Hayır"), false)
        case "No, and tell Claude what to do differently (esc)": return (String(localized: "Hayır, ne yapacağını ben söyleyeyim"), false)
        case "Submit answers": return (String(localized: "Yanıtları gönder"), false)
        case "Cancel": return (String(localized: "Vazgeç"), false)
        case "Chat about this": return (String(localized: "Bunu konuşalım"), false)
        default: return (text, false)
        }
    }

    func onTerminal(_ action: (() -> Void)?) -> QuestionCard {
        var copy = self
        copy.onTerminal = action
        return copy
    }

    private var title: String {
        if isPermission { return String(localized: "Claude izin istiyor") }
        return isQuestion ? String(localized: "Claude sana soruyor") : String(localized: "Claude yanıtını bekliyor")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            #if os(iOS)
            content
            #else
            // Sığdığı sürece kendi boyunda; uzunsa kaydırılır.
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }.scrollBounceBehavior(.basedOnSize)
            }
            .frame(maxHeight: 400)
            .fixedSize(horizontal: false, vertical: true)
            #endif
            footer
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(.regular, in: .rect(cornerRadius: 22))
        .onChange(of: prompt) { chosen = nil }
        .task(id: chosen) {
            // Tuş bir şey değiştirmediyse düğmeler yeniden açılır.
            guard chosen != nil, (try? await Task.sleep(for: .seconds(3))) != nil else { return }
            chosen = nil
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            Glyph("waiting", 20).foregroundStyle(Surface.waiting).accessibilityHidden(true)
            Text(title).font(.subheadline.weight(.semibold))
            if let name = prompt?.header, !name.isEmpty {
                Text(name).font(.caption).foregroundStyle(Surface.muted)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(.quaternary, in: Capsule())
            }
            Spacer(minLength: 8)
            if let step = prompt?.step, let steps = prompt?.steps, steps > 1 {
                Text("Soru \(step) / \(steps)").font(.caption).foregroundStyle(Surface.muted).monospacedDigit()
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let text = prompt?.text, !text.isEmpty {
                if isQuestion {
                    Text(text).font(.title3.weight(.medium)).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                } else {
                    let parts = Self.split(text)
                    if !parts.detail.isEmpty {
                        Text(parts.detail)
                            .font(.callout.monospaced())
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
                    }
                    if !parts.question.isEmpty {
                        Text(parts.question == "Do you want to proceed?" ? String(localized: "İzin veriyor musun?") : parts.question)
                            .font(.headline).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            if !options.isEmpty {
                VStack(spacing: 6) {
                    ForEach(options) { option in
                        if option.key == prompt?.customKey {
                            row(option, name: String(localized: "Kendi yanıtını yaz"), detail: String(localized: "Terminalde açılır; yazıp Return'e basarsın."), symbol: "pencil") { onCustom(option.key) }
                        } else {
                            row(option, name: Self.label(option.label).name, detail: option.detail, isRecommended: Self.label(option.label).isRecommended) { onChoose(option) }
                        }
                    }
                }
            }
            if prompt?.isMultiple == true {
                Text("Birden fazla seçebilirsin. Seçtikten sonra terminalde onayla.").font(.caption).foregroundStyle(Surface.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func row(_ option: RemotePrompt.Option, name: String, detail: String?, symbol: String? = nil, isRecommended: Bool = false,
                     action: @escaping () -> Void) -> some View {
        Button {
            chosen = option.key
            action()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Group {
                    if chosen == option.key {
                        ProgressView().controlSize(.small)
                    } else if let symbol {
                        Image(systemName: symbol)
                    } else if let isChecked = option.isChecked {
                        Image(systemName: isChecked ? "checkmark.square.fill" : "square")
                    } else {
                        Text(option.key).monospacedDigit()
                    }
                }
                .font(.callout.weight(.semibold))
                .foregroundStyle(Surface.muted)
                .frame(width: 20)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(name).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                        if isRecommended {
                            Text("Önerilen").font(.caption2.weight(.semibold)).foregroundStyle(.tint)
                                .padding(.horizontal, 6).padding(.vertical, 1)
                                .background(.tint.opacity(0.15), in: Capsule())
                                .fixedSize()
                        }
                    }
                    if let detail {
                        Text(detail).font(.callout).foregroundStyle(Surface.muted).fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(.rect(cornerRadius: 12))
        }
        .buttonStyle(OptionRowStyle())
        .disabled(chosen != nil)
        .accessibilityLabel([name, isRecommended ? String(localized: "önerilen") : nil, detail].compactMap(\.self).joined(separator: ", "))
    }

    private var footer: some View {
        #if os(iOS)
        let layout = AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        #else
        let layout = AnyLayout(HStackLayout(spacing: 10))
        #endif
        return layout {
            if options.isEmpty {
                Button(isPermission ? "İzin ver" : "Devam et") { onAccept(isPermission) }.buttonStyle(.borderedProminent)
            }
            Button(isPermission ? "Reddet" : "Vazgeç", role: .cancel, action: onCancel)
                .help("Soruyu yanıtlamadan kapatır (Esc)")
            #if os(macOS)
            Spacer()
            #endif
            if let onTerminal {
                Button("Terminalde yanıtla", image: .kpTerminal, action: onTerminal)
                    .buttonStyle(.borderless)
                    .help("Claude Code'un kendi ekranına geçer")
            }
        }
        #if os(iOS)
        .controlSize(.large)
        #endif
        .disabled(chosen != nil)
    }
}

/// Bütün genişliği kaplayan seçenek satırı; üzerine gelinince ve basılınca koyulaşır.
private struct OptionRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { Row(configuration: configuration) }

    private struct Row: View {
        let configuration: Configuration
        @State private var isHovered = false

        var body: some View {
            configuration.label
                .background(.primary.opacity(configuration.isPressed ? 0.3 : isHovered ? 0.2 : 0.11), in: .rect(cornerRadius: 12))
                .onHover { isHovered = $0 }
        }
    }
}
