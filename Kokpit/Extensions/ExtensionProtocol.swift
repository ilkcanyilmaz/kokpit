import Foundation

/// Kokpit eklenti protokolü, sürüm 1 (ayrıntısı `docs/EXTENSIONS.md`). Eklenti ayrı bir programdır; Kokpit onu başlatır ve
/// standart girdi/çıktı üzerinden satır satır JSON konuşur. Kokpit önce `hello` gönderir, sonra kullanıcının seçtiği
/// eylemleri `action` olarak iletir. Eklenti alt çubuktaki durumunu, panelini, komut paletindeki komutlarını ve
/// bildirimlerini gönderir; her ileti öncekinin yerine geçer. Bilinmeyen ileti türleri ve alanlar yok sayılır.
enum ExtensionProtocol {
    static let version = 1
    /// Bundan uzun satır okunmaz: eklenti hatalıysa bellek dolmasın.
    static let maxLine = 1 << 20
}

/// Alt çubukta ve panelde rengi belirleyen anlam.
enum ExtensionTone: String, Sendable, Equatable, Decodable {
    case neutral, ok, busy, warning, error

    init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .neutral
    }
}

/// Alt çubuktaki gösterge. `text` boşsa gösterge gizlenir.
struct ExtensionStatus: Sendable, Equatable, Decodable {
    var text: String?
    /// SF Symbols adı.
    var symbol: String?
    var tone: ExtensionTone = .neutral
    var help: String?

    private enum CodingKeys: String, CodingKey { case text, symbol, tone, help }

    init(text: String? = nil, symbol: String? = nil, tone: ExtensionTone = .neutral, help: String? = nil) {
        self.text = text
        self.symbol = symbol
        self.tone = tone
        self.help = help
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = try container.decodeIfPresent(String.self, forKey: .text).flatMap { $0.isEmpty ? nil : $0 }
        symbol = try container.decodeIfPresent(String.self, forKey: .symbol)
        tone = try container.decodeIfPresent(ExtensionTone.self, forKey: .tone) ?? .neutral
        help = try container.decodeIfPresent(String.self, forKey: .help)
    }
}

/// Eklentinin bir düğmesi ya da komutu. Seçilince Kokpit eklentiye `action` iletisi gönderir; `confirm` varsa önce onay,
/// `form` varsa önce form ister.
struct ExtensionAction: Sendable, Equatable, Identifiable, Decodable {
    var id: String
    var title: String
    var symbol: String?
    /// Geri alınamayan işler (silme gibi) kırmızı gösterilir.
    var destructive = false
    var confirm: String?
    var form: ExtensionForm?

    private enum CodingKeys: String, CodingKey { case id, title, symbol, destructive, confirm, form }

    init(id: String, title: String, symbol: String? = nil, destructive: Bool = false, confirm: String? = nil, form: ExtensionForm? = nil) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.destructive = destructive
        self.confirm = confirm
        self.form = form
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        title = try container.decodeIfPresent(String.self, forKey: .title) ?? id
        symbol = try container.decodeIfPresent(String.self, forKey: .symbol)
        destructive = try container.decodeIfPresent(Bool.self, forKey: .destructive) ?? false
        confirm = try container.decodeIfPresent(String.self, forKey: .confirm)
        form = try container.decodeIfPresent(ExtensionForm.self, forKey: .form)
    }
}

/// Eylemden önce doldurulan form. Girilenler `values` içinde alan kimlikleriyle gider.
struct ExtensionForm: Sendable, Equatable, Decodable {
    var title: String?
    var message: String?
    /// Gönder düğmesinin adı.
    var submit: String?
    var fields: [ExtensionField]

    private enum CodingKeys: String, CodingKey { case title, message, submit, fields }

    init(title: String? = nil, message: String? = nil, submit: String? = nil, fields: [ExtensionField]) {
        self.title = title
        self.message = message
        self.submit = submit
        self.fields = fields
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        title = try container.decodeIfPresent(String.self, forKey: .title)
        message = try container.decodeIfPresent(String.self, forKey: .message)
        submit = try container.decodeIfPresent(String.self, forKey: .submit)
        fields = try container.decodeIfPresent([ExtensionField].self, forKey: .fields) ?? []
    }
}

struct ExtensionField: Sendable, Equatable, Identifiable, Decodable {
    enum Kind: String, Sendable, Decodable {
        /// Tek satır metin.
        case text
        /// Klasör: elle yazılır ya da seçilir.
        case folder

        init(from decoder: any Decoder) throws {
            self = Self(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .text
        }
    }

    var id: String
    var label: String
    var kind: Kind = .text
    var placeholder: String?
    /// Başlangıç değeri.
    var value: String?
    /// Boş bırakılabilir mi.
    var optional = false

    private enum CodingKeys: String, CodingKey { case id, label, kind, placeholder, value, optional }

    init(id: String, label: String, kind: Kind = .text, placeholder: String? = nil, value: String? = nil, optional: Bool = false) {
        self.id = id
        self.label = label
        self.kind = kind
        self.placeholder = placeholder
        self.value = value
        self.optional = optional
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? id
        kind = try container.decodeIfPresent(Kind.self, forKey: .kind) ?? .text
        placeholder = try container.decodeIfPresent(String.self, forKey: .placeholder)
        value = try container.decodeIfPresent(String.self, forKey: .value)
        optional = try container.decodeIfPresent(Bool.self, forKey: .optional) ?? false
    }
}

/// Eklentinin paneli: alt çubuktaki göstergeye tıklanınca ve Ayarlar › Eklentiler'de görünür.
struct ExtensionPanel: Sendable, Equatable, Decodable {
    struct Section: Sendable, Equatable, Identifiable, Decodable {
        var id: String
        var title: String?
        var footer: String?
        var rows: [Row]
        /// Bölümün altındaki düğmeler ("Ekle…" gibi).
        var actions: [ExtensionAction]

        private enum CodingKeys: String, CodingKey { case id, title, footer, rows, actions }

        init(id: String, title: String? = nil, footer: String? = nil, rows: [Row] = [], actions: [ExtensionAction] = []) {
            self.id = id
            self.title = title
            self.footer = footer
            self.rows = rows
            self.actions = actions
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            title = try container.decodeIfPresent(String.self, forKey: .title)
            id = try container.decodeIfPresent(String.self, forKey: .id) ?? title ?? ""
            footer = try container.decodeIfPresent(String.self, forKey: .footer)
            rows = try container.decodeIfPresent([Row].self, forKey: .rows) ?? []
            actions = try container.decodeIfPresent([ExtensionAction].self, forKey: .actions) ?? []
        }
    }

    struct Row: Sendable, Equatable, Identifiable, Decodable {
        var id: String
        var title: String
        var subtitle: String?
        var symbol: String?
        var tone: ExtensionTone = .neutral
        /// Varsa satırda "Finder'da göster" düğmesi çıkar.
        var path: String?
        /// Varsa satırda kopyalama düğmesi çıkar (cihaz kimliği gibi).
        var copy: String?
        var actions: [ExtensionAction]

        private enum CodingKeys: String, CodingKey { case id, title, subtitle, symbol, tone, path, copy, actions }

        init(id: String, title: String, subtitle: String? = nil, symbol: String? = nil, tone: ExtensionTone = .neutral, path: String? = nil,
             copy: String? = nil, actions: [ExtensionAction] = []) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.symbol = symbol
            self.tone = tone
            self.path = path
            self.copy = copy
            self.actions = actions
        }

        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            title = try container.decodeIfPresent(String.self, forKey: .title) ?? ""
            id = try container.decodeIfPresent(String.self, forKey: .id) ?? title
            subtitle = try container.decodeIfPresent(String.self, forKey: .subtitle)
            symbol = try container.decodeIfPresent(String.self, forKey: .symbol)
            tone = try container.decodeIfPresent(ExtensionTone.self, forKey: .tone) ?? .neutral
            path = try container.decodeIfPresent(String.self, forKey: .path)
            copy = try container.decodeIfPresent(String.self, forKey: .copy)
            actions = try container.decodeIfPresent([ExtensionAction].self, forKey: .actions) ?? []
        }
    }

    var sections: [Section]

    private enum CodingKeys: String, CodingKey { case sections }

    init(sections: [Section]) {
        self.sections = sections
    }

    init(from decoder: any Decoder) throws {
        sections = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent([Section].self, forKey: .sections) ?? []
    }
}

/// Eklentiden gelen ileti.
enum ExtensionMessage: Sendable, Equatable {
    case status(ExtensionStatus)
    case panel(ExtensionPanel)
    case commands([ExtensionAction])
    case notify(title: String, body: String)
    /// Bu sürümün tanımadığı tür.
    case unknown(String)

    private struct Envelope: Decodable {
        var type: String
    }

    private struct Commands: Decodable {
        var commands: [ExtensionAction]?
    }

    private struct Notification: Decodable {
        var title: String?
        var body: String?
    }

    /// JSON nesnesi olmayan ya da türü bozuk satırda `nil`.
    static func decode(_ line: Data) -> ExtensionMessage? {
        let decoder = JSONDecoder()
        guard let envelope = try? decoder.decode(Envelope.self, from: line) else { return nil }
        switch envelope.type {
        case "status": return (try? decoder.decode(ExtensionStatus.self, from: line)).map(Self.status)
        case "panel": return (try? decoder.decode(ExtensionPanel.self, from: line)).map(Self.panel)
        case "commands": return (try? decoder.decode(Commands.self, from: line)).map { .commands($0.commands ?? []) }
        case "notify":
            guard let note = try? decoder.decode(Notification.self, from: line), let title = note.title, !title.isEmpty else { return nil }
            return .notify(title: title, body: note.body ?? "")
        default: return .unknown(envelope.type)
        }
    }
}

/// Kokpit'ten eklentiye giden ileti.
enum ExtensionRequest: Sendable, Equatable {
    case hello(version: String, language: String)
    /// `row`: eylem bir panel satırındaysa satırın kimliği. `values`: formdan girilenler.
    case action(id: String, row: String?, values: [String: String]?)

    /// Sonunda satır sonu olan tek satırlık JSON.
    var line: Data {
        var object: [String: Any]
        switch self {
        case .hello(let version, let language):
            object = ["type": "hello", "protocol": ExtensionProtocol.version, "app": "Kokpit", "version": version, "language": language]
        case .action(let id, let row, let values):
            object = ["type": "action", "action": id]
            if let row { object["row"] = row }
            if let values { object["values"] = values }
        }
        var data = (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys, .withoutEscapingSlashes])) ?? Data()
        data.append(0x0A)
        return data
    }
}

/// Gelen baytları satırlara böler; satır sonu gelmeden `ExtensionProtocol.maxLine` aşılırsa o satır atılır.
struct LineBuffer: Sendable {
    private var pending = Data()
    private var discarding = false
    let limit: Int

    init(limit: Int = ExtensionProtocol.maxLine) {
        self.limit = limit
    }

    mutating func append(_ chunk: Data) -> [Data] {
        var lines: [Data] = []
        var rest = chunk[...]
        while let newline = rest.firstIndex(of: 0x0A) {
            let piece = rest[rest.startIndex..<newline]
            if discarding {
                discarding = false
            } else {
                pending.append(contentsOf: piece)
                if pending.count <= limit { lines.append(pending) }
            }
            pending = Data()
            rest = rest[rest.index(after: newline)...]
        }
        if !discarding {
            pending.append(contentsOf: rest)
            if pending.count > limit {
                pending = Data()
                discarding = true
            }
        }
        return lines.map { $0.last == 0x0D ? $0.dropLast() : $0 }.filter { !$0.isEmpty }
    }
}

/// Eklentiden gelen bir öğe ve listede onu ayıran kimlik.
struct ExtensionListItem<Item>: Identifiable {
    let id: String
    let item: Item
}

extension Array where Element: Identifiable, Element.ID == String {
    /// Listede çizilecek öğeler, hepsi ayrı kimlikle. Eklenti kimliği boş bırakabilir ya da yineleyebilir (adsız iki bölüm
    /// gibi); SwiftUI aynı kimlikli öğeleri hiç çizmez. Öğenin eklentiye geri gönderilen kendi kimliği değişmez.
    var listed: [ExtensionListItem<Element>] {
        var used: Set<String> = []
        return enumerated().map { index, item in
            var id = item.id
            while !used.insert(id).inserted { id = "\(id)#\(index)" }
            return ExtensionListItem(id: id, item: item)
        }
    }
}
