import AppKit

/// Dahili tarayıcının sitelere bildirdiği kimlik: bu Mac'teki Safari.
///
/// WKWebView varsayılan olarak `Version/… Safari/…` bölümü olmayan bir User-Agent gönderir. Google Ads bunu tanımadığı
/// için sayfayı "tarayıcı desteklenmiyor" adresine yönlendirir. Chrome kimliği seçilmez: motor WebKit'tir, Client Hints
/// (`Sec-CH-UA`, `navigator.userAgentData`) göndermez ve `navigator.vendor` "Apple Computer, Inc." der. Chrome yazan bir
/// User-Agent bunlarla çelişirdi. Safari de Client Hints göndermediği için Safari kimliği her yerde tutarlıdır.
enum BrowserIdentity {
    /// WebKit'in kendi User-Agent'ının sonuna eklenen bölüm. Baş kısmını (işletim sistemi, motor) WebKit yazar.
    static let applicationName = applicationName(safariVersion: installedSafariVersion, system: ProcessInfo.processInfo.operatingSystemVersion)

    /// Safari bulunamazsa işletim sisteminin sürümü kullanılır; macOS 26'dan beri ikisi aynı numarayı taşır.
    static func applicationName(safariVersion: String?, system: OperatingSystemVersion) -> String {
        let isValid = safariVersion?.wholeMatch(of: /\d+(\.\d+){1,3}/) != nil
        let version = isValid ? safariVersion! : "\(system.majorVersion).\(system.minorVersion)"
        return "Version/\(version) Safari/605.1.15"
    }

    private static var installedSafariVersion: String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Safari")
            .flatMap(Bundle.init(url:))?.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
    }
}
