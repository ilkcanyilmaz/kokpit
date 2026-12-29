import SwiftUI

/// Pencerenin sağ altındaki git bildirimleri; en yenisi en alttadır.
struct GitToastStack: View {
    let center: GitCenter
    /// Ekrandaki repo. Bildirim başka bir repodansa adı da yazar.
    let directory: String

    var body: some View {
        VStack(alignment: .trailing, spacing: 9) {
            ForEach(center.toasts) { toast in
                GitToastCard(center: center, toast: toast, showsRepository: !center.isSameWorkTree(toast.directory, directory))
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.18), value: center.toasts.map(\.id))
    }
}

struct GitToastCard: View {
    let center: GitCenter
    let toast: GitToast
    let showsRepository: Bool
    @State private var isHovered = false

    private var report: GitReport { toast.report }

    private var icon: (symbol: String, color: Color) {
        switch report.style {
        case .running: ("", Surface.accent)
        case .success: ("checkmark.circle", Surface.done)
        case .info: ("info.circle", Surface.working)
        case .choice: ("exclamationmark.triangle", Surface.waiting)
        case .failure: ("xmark.circle", Surface.removed)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Group {
                if report.style == .running {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: icon.symbol).font(.system(size: 17)).foregroundStyle(icon.color)
                }
            }
            .frame(width: 20, height: 20)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(report.title).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                    if showsRepository, let name = toast.repositoryName { Text(name).font(.caption).foregroundStyle(Surface.muted).lineLimit(1) }
                }
                if !report.message.isEmpty {
                    Text(report.message)
                        .font(.callout)
                        .foregroundStyle(Surface.muted)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 2)
                }
                if let output = report.output { outputBox(output) }
                if toast.canStop {
                    Button("Durdur") { center.stop(toast.id) }.buttonStyle(ToastButtonStyle()).padding(.top, 10)
                } else if !report.actions.isEmpty {
                    actions.padding(.top, 10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if report.style != .running {
                Button { center.dismiss(toast.id) } label: { Glyph("close", 13).frame(width: 20, height: 20).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Surface.muted)
                    .help("Bildirimi kapat")
                    .accessibilityLabel("Bildirimi kapat")
            }
        }
        .padding(.leading, 13)
        .padding(.trailing, 10)
        .padding(.vertical, 12)
        .frame(width: 392)
        .background(Surface.raised, in: .rect(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.13)).allowsHitTesting(false))
        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
        .onHover { isHovered = $0 }
        // Üstüne gelince süre durur; ayrılınca baştan başlar.
        .task(id: "\(report.title)|\(isHovered)") {
            guard let lifetime = report.lifetime, !isHovered else { return }
            try? await Task.sleep(for: lifetime)
            if !Task.isCancelled { center.dismiss(toast.id) }
        }
        .onChange(of: report.title, initial: true) {
            if report.style != .running { AccessibilityNotification.Announcement("\(report.title). \(report.message)").post() }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Git bildirimi")
    }

    /// Uzun çıktı kartı büyütmez; kutunun içinde kayar.
    private func outputBox(_ output: String) -> some View {
        ScrollView {
            Text(output)
                .font(.system(size: 11.5, design: .monospaced))
                .foregroundStyle(Surface.muted)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 112)
        .fixedSize(horizontal: false, vertical: true)
        .background(Surface.terminal, in: .rect(cornerRadius: 7))
        .padding(.top, 8)
    }

    private var actions: some View {
        FlowRow(spacing: 7) {
            ForEach(report.actions) { action in
                Button(action.title) { center.perform(action, of: toast) }
                    .buttonStyle(ToastButtonStyle(isPrimary: action.isPrimary, isPlain: action.id == .cancel))
            }
        }
    }
}

struct ToastButtonStyle: ButtonStyle {
    var isPrimary = false
    var isPlain = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.callout.weight(isPrimary ? .semibold : .regular))
            .foregroundStyle(isPrimary ? AnyShapeStyle(.white) : isPlain ? AnyShapeStyle(Surface.muted) : AnyShapeStyle(.primary))
            .lineLimit(1)
            .truncationMode(.middle)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(isPrimary ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.primary.opacity(isPlain ? 0 : 0.1)), in: .rect(cornerRadius: 7))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(.rect)
    }
}

/// Düğmeleri yan yana dizer, sığmayanı alt satıra geçirir.
struct FlowRow: Layout {
    var spacing: CGFloat = 7

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (size: CGSize, frames: [CGRect]) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            var size = subview.sizeThatFits(.unspecified)
            size.width = min(size.width, width)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return (CGSize(width: widest, height: y + rowHeight), frames)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { arrange(proposal.width ?? .infinity, subviews).size }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, arrange(bounds.width, subviews).frames) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }
}

/// Bildirimlerin örtmemesi gereken alt alanın yüksekliği (commit iletisi ve düğmeleri).
struct ToastInsetKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
