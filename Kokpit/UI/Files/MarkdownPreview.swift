import SwiftUI

/// Markdown dosyasının önizlemesi. Göreli bağlantılar Kokpit'te açılır, internetteki görseller istenince yüklenir.
struct MarkdownPreview: View {
    let page: MarkdownPage
    /// Göreli yolların çözüleceği klasör.
    let folder: String
    let fontSize: Double
    /// En üstte görünen öğe; değiştirilince oraya kayar.
    @Binding var position: Int?
    let openFile: (String, String?) -> Void
    @State private var loadsRemote = false

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 11) {
                ForEach(page.items) { item in view(for: item).frame(maxWidth: .infinity, alignment: .leading) }
            }
            .scrollTargetLayout()
            .frame(maxWidth: 780, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition(id: $position, anchor: .top)
        .font(.system(size: fontSize + 1))
        .background(Surface.terminal)
        .environment(\.openURL, OpenURLAction { open($0) })
        .overlay {
            if page.items.isEmpty { Text("Dosya boş").foregroundStyle(.secondary) }
        }
    }

    private func open(_ url: URL) -> OpenURLAction.Result {
        if url.scheme != nil, !url.isFileURL { return .systemAction }
        let path = url.path(percentEncoded: false), fragment = url.fragment(percentEncoded: false)
        if path.isEmpty {
            if let fragment, let entry = page.entry(for: fragment) { position = page.item(at: entry.line)?.id }
        } else {
            openFile(path.hasPrefix("/") ? path : folder + "/" + path, fragment)
        }
        return .handled
    }

    @ViewBuilder private func view(for item: MarkdownPage.Item) -> some View {
        switch item.content {
        case .block(.heading(let level, let text)):
            VStack(alignment: .leading, spacing: 6) {
                Text(Markdown.inline(text))
                    .font(.system(size: fontSize + [11, 6, 3, 1, 1, 0][min(max(level, 1), 6) - 1], weight: level <= 2 ? .bold : .semibold))
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                if level == 2 { Divider() }
            }
            .padding(.top, item.id == 0 ? 0 : level <= 2 ? 12 : 6)
        case .block(let block): MarkdownView(blocks: [block]).lineSpacing(3)
        case .frontMatter(let text):
            DisclosureGroup("Üst bilgi") { CodeBlock(language: "yaml", text: text) }
                .font(.callout)
                .foregroundStyle(.secondary)
        case .pictures(let pictures):
            Flow(spacing: 8) {
                ForEach(Array(pictures.enumerated()), id: \.offset) { _, picture in
                    MarkdownPicture(picture: picture, folder: folder, loadsRemote: loadsRemote, load: { loadsRemote = true }, open: { _ = open($0) })
                }
            }
        }
    }
}

private struct MarkdownPicture: View {
    let picture: MarkdownPage.Picture
    let folder: String
    let loadsRemote: Bool
    let load: () -> Void
    let open: (URL) -> Void
    @Environment(\.openURL) private var openURL
    @State private var image: NSImage?
    @State private var isMissing = false

    private var remote: URL? {
        guard let url = URL(string: picture.source), let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" else { return nil }
        return url
    }

    private var local: String {
        let path = picture.source.removingPercentEncoding ?? picture.source
        let plain = path.split(whereSeparator: { $0 == "?" || $0 == "#" }).first.map(String.init) ?? path
        return plain.hasPrefix("/") ? plain : folder + "/" + plain
    }

    var body: some View {
        if let link = picture.link.flatMap({ URL(string: $0) }), remote == nil || loadsRemote {
            Button { openURL(link) } label: { content }.buttonStyle(.plain).help(link.absoluteString)
        } else {
            content
        }
    }

    @ViewBuilder private var content: some View {
        if let remote {
            if loadsRemote {
                AsyncImage(url: remote) { phase in
                    if let image = phase.image {
                        fitted(image, size: nil)
                    } else if phase.error != nil {
                        placeholder(String(localized: "Görsel yüklenemedi"))
                    } else {
                        ProgressView().controlSize(.small).frame(width: 60, height: 24)
                    }
                }
            } else {
                HStack(spacing: 10) {
                    Label("\(picture.alt.isEmpty ? String(localized: "Görsel") : picture.alt) · \(remote.host() ?? "")", systemImage: "photo").foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    Button("Yükle", action: load).controlSize(.small).help("Bu dosyadaki bütün internet görsellerini yükler")
                }
                .font(.callout)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Surface.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
            }
        } else if let image {
            fitted(Image(nsImage: image), size: image.size)
        } else if isMissing {
            placeholder(String(localized: "Görsel bulunamadı: \(picture.source)"))
        } else {
            Color.clear.frame(width: 60, height: 24).task(id: local) {
                let path = local
                let data = await Task.detached { try? Data(contentsOf: URL(filePath: path)) }.value
                image = data.flatMap(NSImage.init(data:))
                isMissing = image == nil
            }
        }
    }

    @ViewBuilder private func fitted(_ image: Image, size: NSSize?) -> some View {
        if let size, size.width > 0 {
            image.resizable().scaledToFit().frame(maxWidth: size.width, maxHeight: 640).clipShape(.rect(cornerRadius: 6)).accessibilityLabel(picture.alt)
        } else {
            image.clipShape(.rect(cornerRadius: 4)).accessibilityLabel(picture.alt)
        }
    }

    private func placeholder(_ text: String) -> some View {
        Label(text, systemImage: "photo.badge.exclamationmark").font(.callout).foregroundStyle(.secondary)
    }
}

/// Öğeleri yan yana dizer, sığmayanı alt satıra indirir.
private struct Flow: Layout {
    let spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let frames = arrange(subviews, width: proposal.width ?? .infinity)
        return CGSize(width: frames.map(\.maxX).max() ?? 0, height: frames.map(\.maxY).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (subview, frame) in zip(subviews, arrange(subviews, width: bounds.width)) {
            subview.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(_ subviews: Subviews, width: CGFloat) -> [CGRect] {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(ProposedViewSize(width: width.isFinite ? width : nil, height: nil))
            if x > 0, x + size.width > width {
                x = 0
                y += height + spacing
                height = 0
            }
            frames.append(CGRect(x: x, y: y, width: min(size.width, width), height: size.height))
            x += size.width + spacing
            height = max(height, size.height)
        }
        return frames
    }
}
