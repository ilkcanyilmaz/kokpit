import UIKit
import UniformTypeIdentifiers

/// Paylaşılan görüntüyü gönderilecek hale getirir: sınırı aşan görüntü küçültülüp JPEG olarak yeniden kodlanır.
enum ShareImage {
    /// Claude'un okuyabildiği biçimler; diğerleri (HEIC gibi) JPEG'e çevrilir.
    private static let readable: [UTType] = [.png, .jpeg, .gif, .webP]

    static func prepare(_ data: Data, name: String, type: UTType? = nil,
                        limit: Int = RemoteProtocol.attachmentLimit) -> (data: Data, name: String)? {
        guard !data.isEmpty else { return nil }
        let isReadable = type.map { kind in readable.contains { kind.conforms(to: $0) } } ?? true
        if isReadable, data.count <= limit { return (data, name) }
        guard let image = UIImage(data: data) else { return nil }
        var side: CGFloat = 3000
        while side >= 600 {
            if let jpeg = scaled(image, longestSide: side).jpegData(compressionQuality: 0.8), jpeg.count <= limit {
                return (jpeg, (name as NSString).deletingPathExtension + ".jpg")
            }
            side *= 0.75
        }
        return nil
    }

    /// Paylaşım menüsünden gelen görüntünün adı; adı olmayan (ekran görüntüsü düzenleyicisinden gelen) görüntüye tarihli ad verilir.
    static func defaultName(type: UTType?, date: Date = .now) -> String {
        let stamp = date.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false).timeSeparator(.omitted))
        return "\(String(localized: "ekran"))-\(stamp).\(type?.preferredFilenameExtension ?? "png")"
    }

    private static func scaled(_ image: UIImage, longestSide: CGFloat) -> UIImage {
        let size = image.size
        let factor = min(1, longestSide / max(size.width, size.height))
        guard factor < 1 else { return image }
        let target = CGSize(width: (size.width * factor).rounded(), height: (size.height * factor).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: target)) }
    }
}
