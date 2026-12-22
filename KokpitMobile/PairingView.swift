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
