import SwiftUI
import UIKit

struct ReaderContent: Sendable {
    var text: String
    var note: String?
}

struct ReaderRequest: Identifiable {
    let id = UUID()
    let load: @MainActor () async -> ReaderContent
}

/// Okuma kipi: sekmenin çıktısı düz metin olarak; sistem kaydırması, metin seçme ve kopyalama, ayarlanabilir yazı boyutu.
/// Açıldığı andaki içeriği gösterir, canlı değildir.
struct ReaderView: View {
    let title: String
    let load: @MainActor () async -> ReaderContent
    @State private var searchRequest = 0
    @State private var copied = false
    @State private var content: ReaderContent?
    @AppStorage("readerFontSize") private var fontSize = 13.0
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if let content {
                    if content.text.isEmpty {
                        ContentUnavailableView("Çıktı yok", systemImage: "doc.plaintext", description: Text(content.note ?? String(localized: "Bu sekmede henüz gösterilecek metin yok.")))
                    } else {
                        SelectableText(text: content.text, fontSize: fontSize, searchRequest: searchRequest)
                            .ignoresSafeArea(edges: .bottom)
                            .safeAreaInset(edge: .top, spacing: 0) {
                                if let note = content.note {
                                    Text(note)
                                        .font(.footnote)
                                        .foregroundStyle(Surface.muted)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.horizontal, 14)
                                        .padding(.vertical, 8)
                                        .background(.bar)
                                }
                            }
                    }
                } else {
                    ProgressView("Yükleniyor…")
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Surface.terminal)
            .navigationTitle(title)
            .navigationSubtitle("Çıktı · Anlık kopya")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Bitti") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Metinde ara", image: .kpSearch) { searchRequest += 1 }
                        .disabled(content?.text.isEmpty != false)
                }
                ToolbarItemGroup(placement: .bottomBar) {
                    Button("Yazıyı küçült", systemImage: "textformat.size.smaller") { fontSize = max(fontSize - 1, 9) }
                        .disabled(fontSize <= 9)
                    Button("Yazıyı büyüt", systemImage: "textformat.size.larger") { fontSize = min(fontSize + 1, 24) }
                        .disabled(fontSize >= 24)
                    Spacer()
                    Button(copied ? "Kopyalandı" : "Tümünü kopyala", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        UIPasteboard.general.string = content?.text
                        copied = true
                    }
                        .labelStyle(.titleAndIcon)
                        .disabled(content?.text.isEmpty != false)
                }
            }
            .task(id: copied) {
                if copied, (try? await Task.sleep(for: .seconds(2))) != nil { copied = false }
            }
            .task { if content == nil { content = await load() } }
        }
    }
}

private struct SelectableText: UIViewRepresentable {
    let text: String
    let fontSize: Double
    let searchRequest: Int

    final class Coordinator {
        var handled = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.isEditable = false
        view.backgroundColor = .clear
        view.textColor = .label
        view.isFindInteractionEnabled = true
        view.alwaysBounceVertical = true
        view.textContainerInset = UIEdgeInsets(top: 12, left: 10, bottom: 24, right: 10)
        view.text = text
        view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular)
        // Son çıktı en altta; okuma oradan başlar.
        DispatchQueue.main.async { [weak view] in
            guard let view else { return }
            view.layoutIfNeeded()
            view.setContentOffset(CGPoint(x: 0, y: max(view.contentSize.height - view.bounds.height + view.adjustedContentInset.bottom, -view.adjustedContentInset.top)), animated: false)
        }
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        if context.coordinator.handled != searchRequest {
            context.coordinator.handled = searchRequest
            view.findInteraction?.presentFindNavigator(showingReplace: false)
        }
        if Double(view.font?.pointSize ?? 0) != fontSize { view.font = .monospacedSystemFont(ofSize: fontSize, weight: .regular) }
    }
}
