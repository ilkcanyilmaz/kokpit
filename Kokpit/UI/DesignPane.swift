import SwiftUI
import WebKit

/// Projedeki tasarım çerçevelerini gösterir; bir çerçevede öğe seçip Claude'a düzenletmeyi ya da metnini doğrudan değiştirmeyi sağlar.
struct DesignPane: View {
    @Bindable var store: WorkspaceStore
    let directory: String

    @State private var project: DesignProject?
    @State private var hasLoaded = false
    @State private var focusedID: DesignBoard.ID?
    @State private var selection: DesignSelection?
    @State private var request = ""
    @State private var textDraft = ""
    @State private var notice: String?

    private var focused: DesignBoard? { project?.boards.first { $0.id == focusedID } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if let project {
                if let board = focused {
                    boardView(board)
                } else {
                    grid(project)
                }
            } else if hasLoaded {
                ContentUnavailableView {
                    Label { Text("Tasarım bulunamadı") } icon: { Glyph("design", 32).foregroundStyle(Surface.accent) }
                } description: {
                    Text("Önizlemek istediğin `.dc.html` dosyalarını projenin `design` klasörüne ekle.")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Surface.panel)
        // Dosyalar Claude ya da editör tarafından değişince görünüm kendiliğinden yenilensin diye klasör aralıklarla okunur.
        .task(id: directory) {
            while !Task.isCancelled {
                await reload()
                try? await Task.sleep(for: .seconds(1.5))
            }
        }
    }

    private func reload() async {
        let directory = directory
        let loaded = await Task.detached(priority: .utility) { DesignLibrary.find(in: directory).flatMap { DesignLibrary.load(folder: $0) } }.value
        guard !Task.isCancelled, directory == self.directory else { return }
        if loaded != project { project = loaded }
        hasLoaded = true
        if let focusedID, loaded?.boards.contains(where: { $0.id == focusedID }) != true { self.focusedID = nil }
    }

    private var header: some View {
        HStack(spacing: 8) {
            if let board = focused {
                Button("Bütün çerçeveler", systemImage: "chevron.left") { focusedID = nil; selection = nil; notice = nil }
                    .buttonStyle(.borderless)
                Text(board.title).font(.headline).lineLimit(1)
                Text(board.file).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            } else {
                Glyph("design", 16).foregroundStyle(.secondary).accessibilityHidden(true)
                Text(project?.title ?? String(localized: "Tasarım")).font(.headline).lineLimit(1)
                if let count = project?.boards.count { Text("\(count) çerçeve").font(.caption).foregroundStyle(.secondary) }
            }
            Spacer(minLength: 0)
            if let board = focused {
                Button("Editörde aç", systemImage: "square.and.pencil") { FileLink(path: board.path, line: nil).open(with: store.preferences.editor) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help("Dosyayı editörde aç")
            }
            if let folder = project?.folder {
                Button("Klasörü Finder'da göster", systemImage: "folder") { NSWorkspace.shared.selectFile(nil, inFileViewerRootedAtPath: folder) }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .help(folder)
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
    }

    // MARK: Bütün çerçeveler

    private func grid(_ project: DesignProject) -> some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 260, maximum: 520), spacing: 14)], spacing: 14) {
                ForEach(project.boards) { board in
                    Button {
                        focusedID = board.id
                        selection = nil
                        notice = nil
                    } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            GeometryReader { geometry in
                                DesignWebView(board: board, scale: geometry.size.width / board.width, picks: false, onPick: { _ in })
                                    .allowsHitTesting(false)
                            }
                            .aspectRatio(board.width / board.height, contentMode: .fit)
                            .clipShape(.rect(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.separator))
                            Text(board.title).font(.callout.weight(.medium)).lineLimit(1)
                            Text("\(board.file) · \(Int(board.width)) × \(Int(board.height))").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(board.title) çerçevesini aç")
                }
            }
            .padding(14)
        }
    }

    // MARK: Tek çerçeve

    private func boardView(_ board: DesignBoard) -> some View {
        VStack(spacing: 0) {
            GeometryReader { geometry in
                ScrollView {
                    DesignWebView(board: board, scale: geometry.size.width / board.width, picks: true) { picked in
                        selection = picked
                        textDraft = picked?.editable?.text ?? ""
                        notice = nil
                    }
                    .frame(width: geometry.size.width, height: geometry.size.width * board.height / board.width)
                }
            }
            Divider()
            editBar(board)
        }
    }

    private func editBar(_ board: DesignBoard) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let selection {
                HStack(spacing: 6) {
                    Image(systemName: "scope").foregroundStyle(.orange).accessibilityHidden(true)
                    Text("Seçili öğe: <\(selection.tag)>\(selection.text.isEmpty ? "" : " · \(selection.text)")")
                        .font(.caption)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 0)
                    Button("Seçimi kaldır") { self.selection = nil }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
                if let editable = selection.editable {
                    HStack(spacing: 6) {
                        TextField("Metin", text: $textDraft)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit { saveText(editable, in: board) }
                        Button("Metni kaydet") { saveText(editable, in: board) }
                            .disabled(textDraft == editable.text)
                            .help("Bu öğenin metnini dosyada doğrudan değiştirir")
                    }
                }
            } else {
                Text("Düzenlemek istediğin öğeye tıkla ya da çerçevenin bütünü için aşağıya ne değişeceğini yaz.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                TextField("Ne değişsin?", text: $request, prompt: Text(selection == nil ? "Bu çerçevede ne değişsin?" : "Seçili öğede ne değişsin?"), axis: .vertical)
                    .textFieldStyle(.roundedBorder)
                    .lineLimit(1...4)
                    .onSubmit { askClaude(board) }
                Button("Claude'a düzenlet", systemImage: "sparkle") { askClaude(board) }
                    .buttonStyle(.borderedProminent)
                    .disabled(request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let notice {
                Text(notice).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
    }

    /// Etkin sekme Claude ise istem oraya yazılır (Return'e kullanıcı basar); değilse yeni bir Claude sekmesi istemle açılır.
    private func askClaude(_ board: DesignBoard) {
        guard !request.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let prompt = DesignLibrary.prompt(board: board, selection: selection, request: request)
        if let session = store.activeSession, session.kind == .claude {
            guard store.requestInput(prompt) else {
                notice = String(localized: "Etkin sekmedeki Claude çalışmıyor; istem yazılmadı. Sekmeyi yeniden başlatıp tekrar dene.")
                return
            }
            notice = String(localized: "İstem Claude sekmesine yazıldı; göndermek için Return'e bas. Dosya değişince çerçeve kendiliğinden yenilenir.")
        } else {
            store.addSession(.claude, initialPrompt: prompt)
            notice = String(localized: "Yeni bir Claude sekmesi istemle açıldı. Dosya değişince çerçeve kendiliğinden yenilenir.")
        }
        request = ""
    }

    private func saveText(_ editable: DesignSelection.EditableText, in board: DesignBoard) {
        guard textDraft != editable.text else { return }
        guard let html = try? String(contentsOfFile: board.path, encoding: .utf8),
              let updated = DesignLibrary.replaceText(in: html, editable, with: textDraft) else {
            notice = String(localized: "Bu metin dosyada doğrudan bulunamadı (başka biçimde yazılmış ya da birden fazla yerde farklı geçiyor). Claude'a düzenlet ya da dosyayı editörde aç.")
            return
        }
        do {
            try updated.write(toFile: board.path, atomically: true, encoding: .utf8)
            notice = String(localized: "Metin değiştirildi.")
            selection = nil
            Task { await reload() }
        } catch {
            notice = String(localized: "Dosya yazılamadı: \(error.localizedDescription)")
        }
    }
}

/// Bir çerçeveyi kendi tasarım genişliğinde çizip verilen ölçeğe küçültür. `picks` açıkken tıklanan öğeyi bildirir.
private struct DesignWebView: NSViewRepresentable {
    let board: DesignBoard
    let scale: Double
    let picks: Bool
    let onPick: (DesignSelection?) -> Void

    /// Fareyle gezilen öğeyi çerçeveler, tıklananı seçer ve bilgisini uygulamaya gönderir.
    private static let picker = """
    (function () {
      var style = document.createElement('style');
      style.textContent = '.__kp_h{outline:2px dashed #7AB2FF!important;outline-offset:-2px;cursor:pointer!important}.__kp_s{outline:2px solid #F5A742!important;outline-offset:-2px}';
      document.documentElement.appendChild(style);
      var hovered = null, selected = null;
      function textNodes() {
        var walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT, { acceptNode: function (node) {
          var tag = node.parentNode && node.parentNode.nodeName;
          return tag === 'SCRIPT' || tag === 'STYLE' ? NodeFilter.FILTER_REJECT : NodeFilter.FILTER_ACCEPT;
        } });
        var nodes = [], node;
        while ((node = walker.nextNode())) nodes.push(node);
        return nodes;
      }
      function describe(element) {
        var copy = element.cloneNode(true);
        [copy].concat(Array.prototype.slice.call(copy.querySelectorAll('.__kp_h,.__kp_s'))).forEach(function (item) {
          item.classList.remove('__kp_h', '__kp_s');
          if (!item.getAttribute('class')) item.removeAttribute('class');
        });
        var editable = null;
        if (element.childNodes.length === 1 && element.firstChild.nodeType === 3 && element.firstChild.nodeValue.trim()) {
          var value = element.firstChild.nodeValue;
          var same = textNodes().filter(function (node) { return node.nodeValue === value && node.parentNode.childNodes.length === 1; });
          editable = { text: value, index: same.indexOf(element.firstChild), count: same.length };
        }
        return { tag: element.tagName.toLowerCase(), text: (element.innerText || '').trim().replace(/\\s+/g, ' ').slice(0, 160), html: copy.outerHTML.slice(0, 500), editable: editable };
      }
      document.addEventListener('mouseover', function (event) {
        if (hovered) hovered.classList.remove('__kp_h');
        hovered = event.target;
        if (hovered && hovered !== document.documentElement && hovered !== document.body) hovered.classList.add('__kp_h');
      }, true);
      document.addEventListener('mouseleave', function () { if (hovered) hovered.classList.remove('__kp_h'); hovered = null; }, true);
      document.addEventListener('click', function (event) {
        event.preventDefault();
        event.stopPropagation();
        if (selected) selected.classList.remove('__kp_s');
        selected = event.target;
        if (!selected || selected === document.documentElement || selected === document.body) {
          selected = null;
          window.webkit.messageHandlers.pick.postMessage(null);
          return;
        }
        selected.classList.add('__kp_s');
        window.webkit.messageHandlers.pick.postMessage(describe(selected));
      }, true);
    })();
    """

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick) }

    func makeNSView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        if picks {
            configuration.userContentController.addUserScript(WKUserScript(source: Self.picker, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
            configuration.userContentController.add(context.coordinator, name: "pick")
        }
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onPick = onPick
        // Sayfa yakınlaştırması düzeni çerçevenin kendi genişliğinde tutar: görünüm genişliği ÷ ölçek = tasarım genişliği.
        if scale.isFinite, scale > 0, abs(webView.pageZoom - scale) > 0.001 { webView.pageZoom = scale }
        let stamp = "\(board.path)|\(board.modified.timeIntervalSince1970)"
        if context.coordinator.loaded != stamp {
            context.coordinator.loaded = stamp
            let url = URL(filePath: board.path)
            webView.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }
    }

    static func dismantleNSView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
    }

    @MainActor
    final class Coordinator: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
        var onPick: (DesignSelection?) -> Void
        var loaded: String?

        init(onPick: @escaping (DesignSelection?) -> Void) { self.onPick = onPick }

        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any], let tag = body["tag"] as? String else {
                onPick(nil)
                return
            }
            var editable: DesignSelection.EditableText?
            if let raw = body["editable"] as? [String: Any], let text = raw["text"] as? String,
               let index = (raw["index"] as? NSNumber)?.intValue, let count = (raw["count"] as? NSNumber)?.intValue, index >= 0 {
                editable = .init(text: text, index: index, count: count)
            }
            onPick(DesignSelection(tag: tag, text: body["text"] as? String ?? "", html: body["html"] as? String ?? "", editable: editable))
        }

        /// Çerçeve bir önizlemedir: içindeki bağlantılar başka sayfaya götürmez.
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
            navigationAction.navigationType == .other || navigationAction.navigationType == .reload ? .allow : .cancel
        }
    }
}
