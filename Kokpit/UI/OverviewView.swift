import Charts
import SwiftUI

/// Bütün projelerdeki Claude oturumlarının durumu. Yalnızca hook'lardan gelen gerçek durum gösterilir.
struct OverviewView: View {
    let store: WorkspaceStore
    let usage: UsageMonitor

    private enum Column: CaseIterable {
        case waiting, working, done

        var title: String {
            switch self {
            case .waiting: String(localized: "Yanıt bekliyor")
            case .working: String(localized: "Çalışıyor")
            case .done: String(localized: "Tamamlandı")
            }
        }

        var tone: Color {
            switch self {
            case .waiting: Surface.waiting
            case .working: Surface.working
            case .done: Surface.done
            }
        }

        var sample: SessionStatus {
            switch self {
            case .waiting: .waiting(nil)
            case .working: .working
            case .done: .done
            }
        }

        func contains(_ status: SessionStatus) -> Bool {
            switch (self, status) {
            case (.waiting, .waiting), (.working, .working), (.done, .done): true
            default: false
            }
        }
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.width < 710
            ScrollView {
                VStack(alignment: .leading, spacing: 24) {
                    sessions(compact: compact)
                    UsageStrip(store: store, usage: usage, compact: compact)
                }
                .frame(maxWidth: 1360)
                .padding(compact ? 16 : 24)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Surface.terminal)
    }

    @ViewBuilder private func sessions(compact: Bool) -> some View {
        let entries = store.statusEntries
        if entries.isEmpty {
            VStack(spacing: 12) {
                Glyph("cockpit", 38).foregroundStyle(Surface.accent)
                Text("Etkin görev yok").font(.title2.weight(.semibold))
                Text("Çalışan, yanıt bekleyen ve tamamlanan Claude oturumları burada görünür.")
                    .foregroundStyle(.secondary).multilineTextAlignment(.center)
                if let project = store.selectedProject {
                    Button("Oturum aç · \(project.name)") {
                        store.showsOverview = false
                        store.addSession(.claude, to: project.id)
                    }
                } else {
                    Button("Proje ekle…") { store.isPickingProject = true }
                }
            }
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        } else {
            let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
                                 : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
            layout {
                ForEach(Column.allCases, id: \.self) { column in
                    let items = entries.filter { column.contains($0.status) }
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            StatusIcon(status: column.sample)
                            Text(column.title).font(.headline)
                            Spacer()
                            Text("\(items.count)")
                                .font(.body.monospacedDigit().weight(.semibold))
                                .foregroundStyle(column.tone)
                                .accessibilityLabel("\(items.count) oturum")
                        }
                        .padding(.horizontal, 4)
                        if items.isEmpty {
                            Text("Oturum yok")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(Surface.panel, in: .rect(cornerRadius: 9))
                        }
                        ForEach(items) { entry in
                            VStack(alignment: .leading, spacing: 0) {
                                Button {
                                    store.reveal(entry.session.id)
                                } label: {
                                    card(entry)
                                }
                                .buttonStyle(.plain)
                                // İzin sorusu sekmesine gitmeden yanıtlanabilir. Başka türden bir soruda (ör. Claude
                                // bir şey soruyorsa) düğme gösterilmez; onu sekmede yanıtlamak gerekir.
                                if case .waiting(let message?) = entry.status, message.localizedCaseInsensitiveContains("permission") {
                                    HStack(spacing: 8) {
                                        Button("İzin ver") { store.answer(entry.session.id, allow: true) }
                                            .buttonStyle(.borderedProminent)
                                        Button("Reddet") { store.answer(entry.session.id, allow: false) }
                                        Spacer()
                                    }
                                    .controlSize(.small)
                                    .padding([.horizontal, .bottom], 14)
                                }
                            }
                            .card()
                            .overlay(alignment: .leading) {
                                Capsule().fill(column.tone).frame(width: 3).padding(.vertical, 13)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
    }

    private func card(_ entry: WorkspaceStore.StatusEntry) -> some View {
        let account = store.account(entry.session.accountID)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label { Text(entry.project.name).lineLimit(1) } icon: { Glyph("folder", 14) }.font(.callout).foregroundStyle(.secondary)
                Spacer()
                Circle().fill(account.tint.color).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(account.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(store.title(for: entry.session)).fontWeight(.semibold).lineLimit(2)
            if case .waiting(let message?) = entry.status {
                Text(message).font(.callout).foregroundStyle(.secondary).lineLimit(3)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

/// Hesap başına token kullanımı ve limit geçmişi. Token sayıları yerel konuşma kayıtlarından hesaplanır;
/// plan limitinin yüzdesi değildir. Limit eğrisi yerel limit kayıtlarından birikir.
private struct UsageStrip: View {
    let store: WorkspaceStore
    let usage: UsageMonitor

    let compact: Bool

    private struct Day: Identifiable {
        let account: Account.ID
        let date: Date
        let tokens: Int
        var id: String { "\(account)-\(date.timeIntervalSince1970)" }
    }

    private static let dayCount = 14
    @State private var days: [Day]?
    private enum Mode: String, CaseIterable {
        case summary, breakdown

        var label: LocalizedStringKey {
            switch self {
            case .summary: "Özet"
            case .breakdown: "Döküm"
            }
        }
    }

    @State private var mode = Mode.summary

    private var names: [String] { store.accounts.map(\.name) }
    private var colors: [Color] { store.accounts.map(\.tint.color) }

    private func total(_ account: Account.ID, last count: Int) -> Int {
        let start = Calendar.current.date(byAdding: .day, value: -(count - 1), to: Calendar.current.startOfDay(for: Date())) ?? Date()
        return (days ?? []).filter { $0.account == account && $0.date >= start }.reduce(0) { $0 + $1.tokens }
    }

    var body: some View {
        let recent = usage.history.filter { usage.refreshedAt.timeIntervalSince($0.date) < 86_400 && $0.fiveHour != nil }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label { Text("Kullanım") } icon: { Glyph("usage", 18).foregroundStyle(Surface.accent) }.font(.headline)
                Picker("Görünüm", selection: $mode) {
                    ForEach(Mode.allCases, id: \.self) { Text($0.label) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .padding(.leading, 8)
                .help("Özet: hesap başına günlük kullanım. Döküm: hangi proje ve konuşma ne kadar harcadı.")
                Spacer()
                if mode == .breakdown, usage.isLoadingSpend { ProgressView().controlSize(.small) }
                Button {
                    Task {
                        if mode == .summary { await load() } else { await usage.refreshSpend(accounts: store.accounts, folders: store.spendFolders) }
                    }
                } label: { Glyph("refresh", 15) }
                    .buttonStyle(.borderless)
                    .help("Kullanımı yeniden hesapla")
                    .accessibilityLabel("Kullanımı yenile")
            }
            if mode == .breakdown {
                SpendBreakdown(store: store, report: usage.spend)
                    .task { if usage.spend == nil { await usage.refreshSpend(accounts: store.accounts, folders: store.spendFolders) } }
            } else if let days {
                let charts = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 18))
                                     : AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                charts {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Günlük token · son \(Self.dayCount) gün").font(.caption).foregroundStyle(.secondary)
                        if days.contains(where: { $0.tokens > 0 }) {
                            Chart(days) { day in
                                BarMark(x: .value("Gün", day.date, unit: .day), y: .value("Token", day.tokens))
                                    .foregroundStyle(by: .value("Hesap", store.account(day.account).name))
                            }
                            .chartForegroundStyleScale(domain: names, range: colors)
                            .chartLegend(store.accounts.count > 1 ? .visible : .hidden)
                            .chartYAxis {
                                AxisMarks { value in
                                    AxisGridLine()
                                    AxisValueLabel { if let number = value.as(Int.self) { Text(number.compactTokens) } }
                                }
                            }
                            .frame(height: 120)
                            .accessibilityLabel("Günlük token kullanımı, son \(Self.dayCount) gün")
                        } else {
                            placeholder(String(localized: "Son 14 gün için yerel token kaydı yok."))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("5 saatlik limit · son 24 saat").font(.caption).foregroundStyle(.secondary)
                        if Dictionary(grouping: recent, by: \.account).values.contains(where: { $0.count >= 2 }) {
                            Chart(recent) { sample in
                                LineMark(x: .value("Saat", sample.date), y: .value("Doluluk", sample.fiveHour ?? 0))
                                    .foregroundStyle(by: .value("Hesap", store.account(sample.account).name))
                                    .interpolationMethod(.stepEnd)
                            }
                            .chartForegroundStyleScale(domain: names, range: colors)
                            .chartLegend(.hidden)
                            .chartYScale(domain: 0...100)
                            .chartYAxis {
                                AxisMarks(values: [0, 50, 100]) { value in
                                    AxisGridLine()
                                    AxisValueLabel { if let number = value.as(Int.self) { Text("%\(number)") } }
                                }
                            }
                            .frame(height: 120)
                            .accessibilityLabel("5 saatlik limit doluluğu, son 24 saat")
                        } else {
                            placeholder(String(localized: "Grafik için aynı hesaptan iki ayrı ölçüm gerekiyor."))
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                Divider()
                Grid(alignment: .leading, horizontalSpacing: compact ? 10 : 30, verticalSpacing: 7) {
                    GridRow {
                        Text("Hesap")
                        Text("Bugün")
                        Text("Son 7 gün")
                        Text("Son \(Self.dayCount) gün")
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    ForEach(store.accounts) { account in
                        GridRow {
                            HStack(spacing: 6) {
                                Circle().fill(account.tint.color).frame(width: 7, height: 7).accessibilityHidden(true)
                                Text(account.name).fontWeight(.medium).lineLimit(1)
                            }
                            Text(describe(total(account.id, last: 1)))
                            Text(describe(total(account.id, last: 7)))
                            Text(describe(total(account.id, last: Self.dayCount)))
                        }
                    }
                }
                .monospacedDigit()
            } else {
                ProgressView().controlSize(.small)
            }
            Text("Bu Mac’te işlenen tokenlar alt ajanları içerir. Önbellek okumaları hariçtir. Plan limitleri ayrı ölçülür.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
        .task { await load() }
    }

    private func placeholder(_ message: String) -> some View {
        Text(message)
            .font(.callout)
            .multilineTextAlignment(.center)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity, minHeight: compact ? 50 : 120)
            .background(Surface.panel, in: .rect(cornerRadius: 8))
    }

    private func describe(_ tokens: Int) -> String {
        tokens == 0 ? "—" : "\(tokens.compactTokens) token"
    }

    private func load() async {
        let accounts = store.accounts
        let home = FileManager.default.homeDirectoryForCurrentUser
        let count = Self.dayCount
        days = await Task.detached(priority: .utility) {
            let calendar = Calendar.current
            let today = calendar.startOfDay(for: Date())
            // starts[0] bugün, starts[1] dün… Her biri "o günden beri" toplamını verir; günlük değer ardışık farktır.
            let starts = (0..<count).compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
            return accounts.flatMap { account in
                let totals = UsageReader.usage(configDir: account.configDir, home: home, since: starts).map(\.processed)
                return UsageReader.daily(fromCumulative: totals).enumerated().map { Day(account: account.id, date: starts[$0.offset], tokens: $0.element) }
            }
        }.value
    }
}

/// Proje ve konuşma başına harcama: hangi iş hangi hesaptan ne kadar token kullandı.
private struct SpendBreakdown: View {
    let store: WorkspaceStore
    let report: SpendReport?

    @State private var period = SpendReport.Period.today
    @State private var expanded: Set<String> = []
    private static let conversationLimit = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Dönem", selection: $period) {
                ForEach(SpendReport.Period.allCases, id: \.self) { Text($0.title) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            if let report {
                let groups = report.sorted(period)
                let total = report.total(period)
                if groups.isEmpty {
                    Text(period == .today ? "Bugün bu Mac'te kayıtlı kullanım yok." : "Son 7 günde bu Mac'te kayıtlı kullanım yok.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 120)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(groups) { group in
                                row(group, total: total)
                            }
                        }
                    }
                    .frame(height: 190)
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 120)
            }
        }
    }

    private static func share(_ part: Int, of total: Int) -> String {
        guard total > 0 else { return "" }
        let percent = Double(part) / Double(total) * 100
        return percent < 1 ? String(localized: "<%1") : String(localized: "%\(Int(percent.rounded()))")
    }

    @ViewBuilder private func row(_ group: SpendReport.Group, total: Int) -> some View {
        let tokens = group.tokens(period)
        let isOpen = expanded.contains(group.id)
        VStack(alignment: .leading, spacing: 4) {
            Button {
                if isOpen { expanded.remove(group.id) } else { expanded.insert(group.id) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                    Image(systemName: group.isProject ? "folder.fill" : "folder").foregroundStyle(.secondary).accessibilityHidden(true)
                    Text(group.name).fontWeight(.medium).lineLimit(1)
                    ForEach(group.byAccount(period, order: store.accounts.map(\.id)), id: \.account) { part in
                        let account = store.account(part.account)
                        HStack(spacing: 4) {
                            Circle().fill(account.tint.color).frame(width: 7, height: 7).accessibilityHidden(true)
                            Text("\(account.name) \(part.tokens.compactTokens)")
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    ProgressView(value: Double(tokens), total: Double(max(total, 1)))
                        .frame(width: 90)
                        .accessibilityHidden(true)
                    Text(Self.share(tokens, of: total)).foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                    Text("\(tokens.compactTokens) token").frame(width: 96, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(group.name), \(tokens.compactTokens) token, toplamın \(Self.share(tokens, of: total))")
            .accessibilityHint(isOpen ? "Konuşmaları gizler" : "Konuşmaları gösterir")
            .help(group.isProject ? "Konuşmaları göster" : "Kokpit'te proje olarak ekli olmayan bir klasör")
            if isOpen {
                let top = group.top(period, limit: Self.conversationLimit)
                ForEach(top) { item in
                    let account = store.account(item.account)
                    HStack(spacing: 8) {
                        Circle().fill(account.tint.color).frame(width: 7, height: 7).accessibilityHidden(true)
                        Text(item.title ?? String(localized: "Adsız konuşma")).lineLimit(1).foregroundStyle(item.title == nil ? .secondary : .primary)
                        Text(account.name).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        Spacer(minLength: 8)
                        Text(Self.share(item.tokens(period), of: tokens)).foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                        Text("\(item.tokens(period).compactTokens) token").frame(width: 96, alignment: .trailing)
                    }
                    .font(.callout)
                    .padding(.leading, 30)
                    .accessibilityElement(children: .combine)
                }
                let rest = group.items.count { $0.tokens(period) > 0 } - top.count
                if rest > 0 {
                    Text("ve \(rest) konuşma daha").font(.caption).foregroundStyle(.tertiary).padding(.leading, 30)
                }
            }
        }
        .monospacedDigit()
        .padding(.vertical, 3)
    }
}
