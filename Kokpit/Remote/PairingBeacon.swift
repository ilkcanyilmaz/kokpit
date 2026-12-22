import Foundation
import dnssd

/// Kodsuz eşleştirme açıkken Mac'i yerel ağda (Bonjour) duyurur: aynı Wi-Fi'deki telefon Mac'i listede görür.
/// Duyuruda yalnızca Mac'in adı ve Tailscale adresi vardır; istek yine Tailscale üzerinden gelir ve Mac'te onaylanır.
@MainActor
final class PairingBeacon {
    static let serviceType = "_kokpit._tcp"
    private var service: DNSServiceRef?

    init?(name: String, host: String, port: UInt16) {
        guard RemoteNetwork.isTailscale(host), let record = Self.txtRecord(host: host) else { return nil }
        var service: DNSServiceRef?
        let error = record.withUnsafeBytes { bytes in
            DNSServiceRegister(&service, 0, 0, name, Self.serviceType, nil, nil, port.bigEndian,
                               UInt16(bytes.count), bytes.baseAddress, nil, nil)
        }
        guard error == kDNSServiceErr_NoError, let service else { return nil }
        DNSServiceSetDispatchQueue(service, .main)
        self.service = service
    }

    /// Duyurunun TXT kaydı: telefonun okuyacağı Tailscale adresi (`h`).
    static func txtRecord(host: String) -> Data? {
        var record = TXTRecordRef()
        TXTRecordCreate(&record, 0, nil)
        defer { TXTRecordDeallocate(&record) }
        let value = Array(host.utf8)
        guard value.count <= 255, TXTRecordSetValue(&record, "h", UInt8(value.count), value) == kDNSServiceErr_NoError,
              let bytes = TXTRecordGetBytesPtr(&record) else { return nil }
        return Data(bytes: bytes, count: Int(TXTRecordGetLength(&record)))
    }

    func stop() {
        if let service { DNSServiceRefDeallocate(service) }
        service = nil
    }
}
