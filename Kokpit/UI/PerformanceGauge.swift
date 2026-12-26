import SwiftUI

/// Alt çubuğun sağındaki gösterge: Kokpit ile oturumlarının toplam belleği. Rengi sayıya değil etkisine bakar;
/// tıklanınca nedeni ve oturumların kullanımı açılır.
struct PerformanceGauge: View {
    let monitor: PerformanceMonitor
    let store: WorkspaceStore
    @State private var isShowingDetails = false

    var body: some View {
        if let status = monitor.status {
            Button { isShowingDetails.toggle() } label: {
                HStack(spacing: 6) {
                    Circle().fill(monitor.level.color).frame(width: 7, height: 7)
                    Text(ProcessUsage.format(status.total)).foregroundStyle(monitor.level == .normal ? AnyShapeStyle(.secondary) : AnyShapeStyle(monitor.level.color))
                }
                .padding(.horizontal, 8)
                .frame(height: 27)
                .background(isShowingDetails ? AnyShapeStyle(Surface.raised) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 7))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .help("Kokpit ve oturumlarının kullandığı bellek. Tıklayınca ayrıntısı açılır.")
            .accessibilityLabel("Performans")
            .accessibilityValue("\(ProcessUsage.format(status.total)), \(monitor.level.label)")
            .popover(isPresented: $isShowingDetails, arrowEdge: .top) {
                PerformanceDetails(monitor: monitor, store: store) { isShowingDetails = false }
            }
        }
    }
}

extension PerformanceMonitor.Level {
    var color: Color {
        switch self {
        case .normal: .secondary
        case .strained: Surface.waiting
        case .critical: .red
        }
    }

    var label: String {
        switch self {
        case .normal: String(localized: "yolunda")
        case .strained: String(localized: "zorlanıyor")
        case .critical: String(localized: "kritik")
        }
    }
}

struct PerformanceDetails: View {
    let monitor: PerformanceMonitor
    let store: WorkspaceStore
    let close: () -> Void
    @State private var restarting: Session.ID?

    private struct Row: Identifiable {
        var project: Project
        var session: Session
        var load: ProcessUsage.Load
        var id: Session.ID { session.id }
    }

    private var rows: [Row] {
        guard let status = monitor.status else { return [] }
        return store.projects.flatMap { project in
            project.sessions.compactMap { session in status.sessions[session.id].map { Row(project: project, session: session, load: $0) } }
        }
        .sorted { $0.load.bytes > $1.load.bytes }
    }

    var body: some View {
        let rows = rows
        VStack(alignment: .leading, spacing: 12) {
            if let status = monitor.status {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Circle().fill(monitor.level.color).frame(width: 9, height: 9)
                    Text(PerformanceMonitor.explanation(monitor.level, status) { id in rows.first { $0.id == id }.map { store.title(for: $0.session) } })
                        .font(.headline)
                        .fixedSize(horizontal: false, vertical: true)
                }
                typing(status.typing)
                Divider()
                HStack {
                    Text("Oturumlar").fontWeight(.semibold)
                    Spacer()
                    Text("Toplam \(ProcessUsage.format(status.total))").foregroundStyle(.secondary)
                }
                .font(.callout)
                if rows.isEmpty {
                    Text("Açık oturum yok.").font(.callout).foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(spacing: 2) { ForEach(rows) { row($0) } }
                    }
                    .frame(height: min(CGFloat(rows.count) * 42 + (restarting == nil ? 0 : 96), 320))
                }
                HStack {
                    Text("Kokpit'in kendisi")
                    Spacer()
                    numbers(status.app)
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.trailing, 30)
                Text("Oturumların belleğine başlattıkları komutlar dahildir. Dahili tarayıcıdaki sayfaları macOS ayrı süreçlerde çalıştırır; onlar sayılmaz.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .monospacedDigit()
        // Pencere, açıldığı alt çubuğun tek satır sınırını ve soluk rengini devralır; uyarı cümlesi kesilmesin.
        .lineLimit(nil)
        .foregroundStyle(.primary)
        .padding(16)
        .frame(width: 400)
    }

    @ViewBuilder private func typing(_ typing: TypingSummary?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if let typing {
                Text("Yazma gecikmesi: ortanca \(Self.milliseconds(typing.median)), en kötü \(Self.milliseconds(typing.worst.total))")
                // Başlık nedeni zaten söylüyorsa yinelenmez.
                if typing.worst.total >= TypingSummary.slow, monitor.level == .normal || monitor.status?.pressure ?? 1 > 1 {
                    Text("En uzun beklemenin nedeni: \(typing.worst.slowest.label).").foregroundStyle(.secondary)
                }
            } else {
                Text("Yazma gecikmesi: son bir dakikada yazılmadı").foregroundStyle(.secondary)
            }
            if let last = monitor.records.last(where: { Double($0.totalMs) / 1000 >= TypingSummary.slow }) {
                Text("Son geç çizilen harf: \(last.at.formatted(.dateTime.day().month().hour().minute().locale(AppLanguage.locale))), \(last.totalMs) ms")
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
    }

    private static func milliseconds(_ value: TimeInterval) -> String { "\(Int((value * 1000).rounded())) ms" }

    private func numbers(_ load: ProcessUsage.Load) -> some View {
        HStack(spacing: 10) {
            Text("%\(Int(load.cpu.rounded()))").frame(width: 48, alignment: .trailing).foregroundStyle(.secondary)
            Text(ProcessUsage.format(load.bytes)).frame(width: 64, alignment: .trailing)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Bellek \(ProcessUsage.format(load.bytes)), işlemci yüzde \(Int(load.cpu.rounded()))")
    }

    @ViewBuilder private func row(_ row: Row) -> some View {
        let title = store.title(for: row.session)
        let canRestart = monitor.canRestart(row.session)
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button {
                    store.selectSession(row.id, in: row.project.id)
                    close()
                } label: {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(title).lineLimit(1).truncationMode(.tail)
                            Text(row.project.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        numbers(row.load)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Bu oturuma git")
                Button { restarting = restarting == row.id ? nil : row.id } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 24, height: 24).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(canRestart ? AnyShapeStyle(Surface.accent) : AnyShapeStyle(.quaternary))
                .disabled(!canRestart)
                .help(canRestart ? "Oturumu yeniden başlat; belleği boşalır, konuşma kaldığı yerden sürer"
                                 : "Claude açılırken, çalışırken ya da yanıt beklerken yeniden başlatılamaz")
                .accessibilityLabel("\(title) oturumunu yeniden başlat")
                // Terminal sekmesinin süreci geri getirilemez.
                .opacity(row.session.kind == .claude ? 1 : 0)
                .accessibilityHidden(row.session.kind != .claude)
            }
            if restarting == row.id, canRestart {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Konuşma kaldığı yerden sürer. Göndermediğin metin silinir, oturumun arka planda çalıştırdığı komutlar durur.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Spacer()
                        Button("Vazgeç") { restarting = nil }
                        Button("Yeniden başlat") {
                            restarting = nil
                            store.restart(row.id)
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .controlSize(.small)
                }
                .padding(10)
                .background(Surface.raised, in: .rect(cornerRadius: 8))
            }
        }
        .font(.callout)
        .frame(minHeight: 40)
    }
}
