import CoreServices
import Foundation
import Observation
import WebKit

/// Dahili tarayıcıdan inen bir dosya.
@MainActor
@Observable
final class BrowserDownload: Identifiable {
    enum State: Equatable {
        case running
        case finished(URL)
        case failed(String)
    }

    nonisolated let id = UUID()
    /// Sunucu yanıt verene kadar boştur.
    fileprivate(set) var name: String
    fileprivate(set) var state = State.running
    @ObservationIgnored fileprivate let download: WKDownload?
    /// Dosyanın bitene kadar durduğu klasör.
    @ObservationIgnored fileprivate var temporaryFolder: URL?

    fileprivate init(name: String = "", download: WKDownload? = nil) {
        self.name = name
        self.download = download
    }

    var progress: Progress? { download?.progress }
}

/// Bir projenin tarayıcısından inen dosyalar. Sekme kapansa da indirme sürer. Dosya geçici klasöre iner, bitince
/// İndirilenler'e taşınır; yarım kalan dosya orada görünmez ve var olan dosyanın üzerine yazılmaz.
@MainActor
@Observable
final class BrowserDownloads: NSObject, WKDownloadDelegate {
    private static let finishedLimit = 10

    private(set) var items: [BrowserDownload] = []
    @ObservationIgnored private let folder: URL

    init(folder: URL = .downloadsDirectory) {
        self.folder = folder
    }

    func add(_ download: WKDownload) {
        download.delegate = self
        append(BrowserDownload(download: download))
    }

    /// Sayfanın elindeki veriyi (PDF görüntüleyicinin kaydet düğmesi) dosya olarak kaydeder.
    func save(_ data: Data, suggestedName: String) {
        let item = BrowserDownload(name: Self.safeName(suggestedName))
        append(item)
        do {
            let file = try makeTemporaryFile(for: item)
            try data.write(to: file)
            store(file, of: item)
        } catch {
            fail(item, error.localizedDescription)
        }
    }

    /// Süren indirmeyi durdurur, bitmiş olanı yalnızca listeden çıkarır.
    func remove(_ item: BrowserDownload) {
        items.removeAll { $0.id == item.id }
        guard item.state == .running, let download = item.download else { return }
        Task {
            _ = await download.cancel()
            Self.discard(item)
        }
    }

    func removeAll() { items.forEach(remove) }

    private func append(_ item: BrowserDownload) {
        items.append(item)
        let finished = items.filter { $0.state != .running }.dropLast(Self.finishedLimit).map(\.id)
        items.removeAll { finished.contains($0.id) }
    }

    private func item(for download: WKDownload) -> BrowserDownload? { items.first { $0.download === download } }

    private func fail(_ item: BrowserDownload, _ message: String) {
        guard item.state == .running else { return }
        item.state = .failed(message)
        Self.discard(item)
    }

    // MARK: WKDownloadDelegate

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        guard let item = item(for: download) else { return nil }
        item.name = Self.safeName(suggestedFilename)
        // Sunucunun hata sayfası istenen dosyanın adıyla kaydedilmesin.
        if let status = (response as? HTTPURLResponse)?.statusCode, status >= 400 {
            fail(item, String(localized: "Sunucu dosyayı göndermedi (\(status))."))
            return nil
        }
        do {
            return try makeTemporaryFile(for: item)
        } catch {
            fail(item, error.localizedDescription)
            return nil
        }
    }

    func downloadDidFinish(_ download: WKDownload) {
        guard let item = item(for: download), let file = item.temporaryFolder.map(Self.temporaryFile) else { return }
        store(file, of: item)
    }

    func download(_ download: WKDownload, didFailWithError error: any Error, resumeData: Data?) {
        if let item = item(for: download) { fail(item, error.localizedDescription) }
    }

    // MARK: Dosya

    private static func temporaryFile(in folder: URL) -> URL { folder.appending(path: "indirilen") }

    private func makeTemporaryFile(for item: BrowserDownload) throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kokpit-indirilen/\(item.id.uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        item.temporaryFolder = folder
        return Self.temporaryFile(in: folder)
    }

    private static func discard(_ item: BrowserDownload) {
        if let folder = item.temporaryFolder { try? FileManager.default.removeItem(at: folder) }
        item.temporaryFolder = nil
    }

    /// macOS, İndirilenler'e ilk yazışta kullanıcıya sorar ve yanıt gelene kadar bekletir; arayüz donmasın diye arka planda taşınır.
    private func store(_ file: URL, of item: BrowserDownload) {
        let name = item.name, folder = folder
        Task {
            let result = await Task.detached { Result { try Self.move(file, to: folder, name: name) } }.value
            switch result {
            case .success(let target):
                item.name = target.lastPathComponent
                item.state = .finished(target)
                Self.discard(item)
            case .failure(CocoaError.fileWriteNoPermission):
                fail(item, String(localized: "Kokpit'in İndirilenler klasörüne yazma izni yok. macOS Ayarlar › Gizlilik ve Güvenlik › Dosyalar ve Klasörler altından izin ver."))
            case .failure(let error):
                fail(item, error.localizedDescription)
            }
        }
    }

    /// Aynı adda dosya varsa sonuna sayı ekler: `rapor.pdf`, `rapor 2.pdf`.
    nonisolated static func move(_ file: URL, to folder: URL, name: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try quarantine(file)
        let base = (name as NSString).deletingPathExtension, suffix = (name as NSString).pathExtension
        for number in 1...999 {
            let target = folder.appending(path: number == 1 ? name : "\(base) \(number)" + (suffix.isEmpty ? "" : ".\(suffix)"), directoryHint: .notDirectory)
            do {
                try FileManager.default.moveItem(at: file, to: target)
                return target
            } catch CocoaError.fileWriteFileExists {
                continue
            }
        }
        throw CocoaError(.fileWriteFileExists)
    }

    /// İnternetten gelen dosyayı macOS açmadan önce denetlesin (Gatekeeper). WebKit kendi indirdiğine bu işareti zaten koyar.
    nonisolated private static func quarantine(_ file: URL) throws {
        guard try file.resourceValues(forKeys: [.quarantinePropertiesKey]).quarantineProperties == nil else { return }
        var values = URLResourceValues(), file = file
        values.quarantineProperties = [kLSQuarantineTypeKey as String: kLSQuarantineTypeWebDownload as String]
        try file.setResourceValues(values)
    }

    /// Sayfanın önerdiği addan klasör değiştiren, dosyayı gizleyen ya da uzantıyı farklı gösteren karakterleri çıkarır.
    nonisolated static func safeName(_ suggested: String) -> String {
        let visible = String(String.UnicodeScalarView(suggested.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }))
        let name = visible.replacing(/[\/:\\]/, with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let shown = String(name.drop { $0 == "." || $0 == " " })
        guard !shown.isEmpty else { return "download" }
        // Dosya sistemi adı 255 baytla sınırlar; sona eklenecek sayıya da yer kalsın.
        var suffix = (shown as NSString).pathExtension
        if suffix.utf8.count > 20 { suffix = "" }
        var base = suffix.isEmpty ? shown : (shown as NSString).deletingPathExtension
        while base.utf8.count + suffix.utf8.count > 230 { base.removeLast() }
        return suffix.isEmpty ? base : "\(base).\(suffix)"
    }
}
