import SwiftUI
import VisionKit

struct PairingView: View {
    let fleet: MacFleet
    /// Eşleşmiş telefona ikinci bir Mac eklenirken sayfa olarak açılır; eşleşince kapanır.
    var isAdding = false
    @Environment(\.dismiss) private var dismiss
    @State private var link = ""
    @State private var isScanning = false
    @State private var failure: String?
    @State private var manual = false
    /// Eşleştirme istenen Mac (adres ya da ad) ve Mac'te onay beklenip beklenmediği.
    @State private var requesting: String?
    @State private var isAsking = false
    @State private var macName = ""
    @State private var requestFailure: String?
    @FocusState private var focused: Bool
    @State private var scanAvailable = DataScannerViewController.isSupported && DataScannerViewController.isAvailable
    @Environment(\.scenePhase) private var phase

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(spacing: 9) {
                        Glyph("cockpit", 32).foregroundStyle(Surface.accent)
                        Text("Kokpit").font(.title2.bold())
                    }
                    .padding(.top, 16)
                    Text(isAdding ? "Başka bir Mac ekle" : "Mac’inle eşleştir").font(.largeTitle.bold())
                    nearby
                    VStack(alignment: .leading, spacing: 16) {
                        step("network", "Mac ve iPhone’u aynı Tailscale ağına bağla.")
                        NavigationLink {
                            TailnetView(fleet: fleet)
                        } label: {
                            HStack {
                                Text(TailnetView.summary(fleet.tailnet))
                                    .font(.subheadline.weight(.medium))
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption.bold())
                            }
                            .padding(.horizontal, 14).frame(minHeight: 46).card()
                        }
                        .padding(.leading, 36)
                        Divider()
                        step("settings", "Mac’te Kokpit → Ayarlar → Telefon bölümünde **Telefondan erişime izin ver** seçeneğini aç.")
                    }
                    if scanAvailable {
                        Button { focused = false; isScanning = true } label: {
                            HStack {
                                Glyph("scan", 23)
                                Text("QR kodunu tara").fontWeight(.semibold)
                            }
                            .frame(maxWidth: .infinity, minHeight: 48)
                            .background(Surface.accent, in: .rect(cornerRadius: 14))
                            .foregroundStyle(Surface.terminal)
                        }.buttonStyle(.plain)
                    } else {
                        Label("Kamera kullanılamıyor. Mac’teki eşleştirme bağlantısını yapıştır.", systemImage: "camera.fill")
                            .font(.subheadline).foregroundStyle(Surface.muted)
                    }
                    if manual || !scanAvailable {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Eşleştirme bağlantısı").font(.headline)
                            HStack {
                                SecureField("kokpit://pair?…", text: $link)
                                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                                    .focused($focused).submitLabel(.go).onSubmit { submit(link) }
                                    .onChange(of: link) { failure = nil }
                                Button("Bağlan") { submit(link) }
                                    .fontWeight(.semibold).frame(minHeight: 48)
                                    .disabled(link.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            }.padding(.horizontal, 14).card()
                            Text("Bu bağlantı Mac’ine erişim sağlar. Kimseyle paylaşma.")
                                .font(.footnote).foregroundStyle(Surface.muted)
                        }
                    } else {
                        Button("Bağlantıyla eşleştir") { manual = true; focused = true }
                            .frame(maxWidth: .infinity, minHeight: 44)
                    }
                    if let failure {
                        Label(failure, systemImage: "exclamationmark.triangle").foregroundStyle(Surface.waiting)
                    }
                    if !isAdding {
                        Divider()
                        VStack(alignment: .leading, spacing: 6) {
                            Button("Mac’in yok mu? Demoyu dene") { focused = false; fleet.startDemo() }
                                .fontWeight(.semibold).frame(minHeight: 44)
                            Text("Kurgusal projelerle uygulamayı dolaşırsın; hiçbir Mac’e bağlanılmaz.")
                                .font(.footnote).foregroundStyle(Surface.muted)
                        }
                    }
                }
                .frame(maxWidth: 500, alignment: .leading).padding(24).frame(maxWidth: .infinity)
            }
            .background(Surface.terminal).scrollDismissesKeyboard(.interactively)
            .toolbar(isAdding ? .visible : .hidden, for: .navigationBar)
            .toolbar {
                if isAdding { ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { dismiss() } } }
            }
            .onChange(of: phase) {
                if phase == .active { scanAvailable = DataScannerViewController.isSupported && DataScannerViewController.isAvailable }
            }
            .sheet(isPresented: $isScanning) {
                NavigationStack {
                    CodeScanner { text in
                        isScanning = false
                        if let text { submit(text) }
                        else {
                            manual = true
                            failure = "Kamera başlatılamadı. Kamera iznini kontrol et veya bağlantıyla eşleştir."
                        }
                    }
                    .navigationTitle("Mac’teki kodu tara").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Vazgeç") { isScanning = false } } }
                }
            }
        }
    }

    /// Ağdaki Mac'ler: birine dokununca Mac'ten eşleştirme istenir, Mac'te onaylanınca eklenir.
    private var nearby: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Ağdaki Mac’ler").font(.headline)
            let macs = fleet.nearbyMacs
            if macs.isEmpty {
                Text(fleet.tailnet.isRunning || !fleet.clients.isEmpty
                     ? "Ağda eşleşmemiş Mac bulunamadı."
                     : "Uygulamadaki Tailscale açıkken ya da bir Mac eşleştikten sonra ağdaki Mac’ler burada listelenir.")
                    .font(.footnote).foregroundStyle(Surface.muted)
            }
            ForEach(macs, id: \.host) { mac in
                Button { request(mac.host) } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "laptopcomputer").foregroundStyle(Surface.accent)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mac.name).fontWeight(.semibold)
                            Text(mac.dnsName.isEmpty ? mac.host : "\(mac.dnsName) · \(mac.host)")
                                .font(.caption).foregroundStyle(Surface.muted)
                        }
                        Spacer()
                        if requesting == mac.host { progress } else { Text("Bağlan").fontWeight(.semibold).foregroundStyle(Surface.accent) }
                    }
                    .padding(.horizontal, 14).frame(minHeight: 54).card()
                }
                .buttonStyle(.plain).disabled(requesting != nil)
            }
            HStack {
                TextField("Mac’in Tailscale adı", text: $macName)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                    .submitLabel(.go).onSubmit { request(macName) }
                if let requesting, !macs.contains(where: { $0.host == requesting }) { progress } else {
                    Button("Bağlan") { request(macName) }
                        .fontWeight(.semibold)
                        .disabled(macName.trimmingCharacters(in: .whitespaces).isEmpty || requesting != nil)
                }
            }
            .padding(.horizontal, 14).frame(minHeight: 48).card()
            if requesting != nil {
                Text(isAsking ? "Mac’te çıkan pencerede **İzin Ver**’e bas." : "Mac’e bağlanılıyor…")
                    .font(.footnote).foregroundStyle(Surface.muted)
            }
            if let requestFailure {
                Label(requestFailure, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(Surface.waiting)
            }
        }
    }

    private var progress: some View {
        HStack(spacing: 6) {
            ProgressView()
            Text(isAsking ? "Mac’te onayla" : "Bağlanılıyor").font(.caption).foregroundStyle(Surface.muted)
        }
    }

    private func request(_ target: String) {
        let host = target.trimmingCharacters(in: .whitespacesAndNewlines)
        guard requesting == nil, !host.isEmpty, !host.contains("/"), !host.contains(" ") else { return }
        focused = false
        requestFailure = nil
        requesting = host
        isAsking = false
        Task {
            let outcome = await fleet.requestPairing(host: host) { isAsking = true }
            requesting = nil
            isAsking = false
            switch outcome {
            case .approved:
                macName = ""
                if isAdding { dismiss() }
            case .declined(let reason), .unreachable(let reason):
                requestFailure = reason
            }
        }
    }

    private func step(_ icon: String, _ title: LocalizedStringKey) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Glyph(icon, 22).foregroundStyle(Surface.accent)
            Text(title).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func submit(_ text: String) {
        guard let pairing = RemotePairing(link: text.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            failure = "Bu bir Kokpit eşleştirme kodu değil."
            return
        }
        failure = nil
        if fleet.contains(pairing) {
            failure = "Bu Mac zaten ekli."
        } else if !fleet.pair(pairing) {
            failure = "Eşleştirme Anahtar Zinciri’ne kaydedilemedi."
        } else if isAdding {
            dismiss()
        }
    }
}

private struct CodeScanner: UIViewControllerRepresentable {
    let onCode: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])], isHighlightingEnabled: true)
        scanner.delegate = context.coordinator
        do { try scanner.startScanning() } catch { Task { @MainActor in onCode(nil) } }
        return scanner
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    @MainActor
    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onCode: (String?) -> Void
        private var isDone = false
        init(onCode: @escaping (String?) -> Void) { self.onCode = onCode }

        func dataScanner(_ dataScanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            guard !isDone else { return }
            isDone = true
            onCode(nil)
        }

        func dataScanner(_ dataScanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            guard !isDone else { return }
            for item in addedItems {
                if case .barcode(let code) = item, let text = code.payloadStringValue, text.hasPrefix("kokpit://") {
                    isDone = true
                    dataScanner.stopScanning()
                    onCode(text)
                    return
                }
            }
        }
    }
}
