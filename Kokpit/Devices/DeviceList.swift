import AppKit
import SwiftUI

/// Bir platformun cihazları: açık olanlar üstte, yeşil ve kapatma düğmesiyle; kapalılar sistem sürümüne göre altta.
/// Cihaz adının altında açılan listede ve cihaz seçilmemiş sekmede kullanılır.
struct DeviceList: View {
    let store: WorkspaceStore
    let hub: DeviceHub
    let platform: DevicePlatform
    let project: Project
    /// Listenin açıldığı sekmenin cihazı.
    let current: VirtualDevice.ID?
    /// Açılır pencerede: arama kutusu üstte sabit durur, ok tuşlarıyla gezilir, Return seçer, Esc kapatır.
    var takesKeys = false
    let pick: (VirtualDevice) -> Void
    let add: () -> Void
    @State private var hovered: VirtualDevice.ID?
    @State private var selected: VirtualDevice.ID?
    @State private var query = ""
    @FocusState private var focus: Focus?
    @Environment(\.dismiss) private var dismiss
    /// Bundan az cihazda liste bir bakışta görülür; arama kutusu çıkmaz.
    static let searchThreshold = 7
    private enum Focus { case search, list }

    private var isSearchable: Bool { (hub.devices[platform] ?? []).count >= Self.searchThreshold }
    private var isSearching: Bool { isSearchable && !query.trimmingCharacters(in: .whitespaces).isEmpty }
    private var devices: [VirtualDevice] {
        let all = hub.devices[platform] ?? []
        return isSearching ? all.filter { $0.matches(query) } : all
    }
    private var running: [VirtualDevice] { devices.filter(\.isRunning) }

    /// Kapalı cihazlar sistem sürümüne göre, yenisi üstte.
    private var groups: [(system: String, devices: [VirtualDevice])] {
        let groups: [String: [VirtualDevice]] = Dictionary(grouping: devices.filter { !$0.isRunning }, by: \.system)
        let systems: [String] = groups.keys.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
        return systems.map { (system: $0, devices: groups[$0] ?? []) }
    }

    var body: some View {
        ScrollViewReader { proxy in
            Group {
                if takesKeys {
                    VStack(spacing: 0) {
                        if isSearchable {
                            searchField.padding(10)
                            Divider()
                        }
                        ScrollView { list.padding(10) }
                    }
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        if isSearchable { searchField }
                        list
                    }
                }
            }
            .font(.callout)
            .focusable(takesKeys && !isSearchable)
            .focusEffectDisabled()
            .focused($focus, equals: .list)
            .onKeyPress(.downArrow) { move(1, proxy) }
            .onKeyPress(.upArrow) { move(-1, proxy) }
            .onKeyPress(.return) { pickSelected() }
            .onKeyPress(.escape) {
                if isSearching {
                    query = ""
                } else if takesKeys {
                    dismiss()
                } else {
                    return .ignored
                }
                return .handled
            }
            .onAppear { if takesKeys { focus = isSearchable ? .search : .list } }
            // Yazarken ilk eşleşen seçilir; Return onu açar.
            .onChange(of: query) { selected = isSearching ? order.first : nil }
        }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !running.isEmpty { runningSection }
            ForEach(groups, id: \.system) { group in
                VStack(alignment: .leading, spacing: 3) {
                    Text(group.system).font(.caption.weight(.medium)).foregroundStyle(.secondary).padding(.leading, 10)
                    ForEach(group.devices) { row($0) }
                }
            }
            if isSearching, devices.isEmpty {
                Text("Eşleşen cihaz yok.").foregroundStyle(.secondary).padding(.horizontal, 10)
            }
            Button(action: add) {
                Label("Cihaz ekle…", systemImage: "plus").padding(.horizontal, 10).frame(height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Surface.accent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var searchField: some View {
        HStack(spacing: 6) {
            Glyph("search", 14).foregroundStyle(.secondary).accessibilityHidden(true)
            TextField("Cihaz ara", text: $query, prompt: Text("Ad ya da sürüm"))
                .textFieldStyle(.plain)
                .focused($focus, equals: .search)
            if !query.isEmpty {
                Button { query = ""; focus = .search } label: { Image(systemName: "xmark.circle.fill") }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("Aramayı temizle")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(Surface.raised, in: .rect(cornerRadius: 7))
    }

    /// Cihazlar listede göründükleri sırayla.
    private var order: [VirtualDevice.ID] { running.map(\.id) + groups.flatMap { $0.devices.map(\.id) } }

    private func pickSelected() -> KeyPress.Result {
        guard let device = devices.first(where: { $0.id == selected }), !hub.stopping.contains(device.id) else { return .ignored }
        pick(device)
        return .handled
    }

    private func move(_ step: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let order = order
        guard !order.isEmpty else { return .ignored }
        let index = (selected ?? current).flatMap { order.firstIndex(of: $0) }
        let next = order[index.map { min(max($0 + step, 0), order.count - 1) } ?? (step > 0 ? 0 : order.count - 1)]
        selected = next
        proxy.scrollTo(next)
        return .handled
    }

    // MARK: Açık cihazlar

    private var runningSection: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text("Açık cihazlar").font(.caption.weight(.medium)).foregroundStyle(Surface.done)
                Spacer(minLength: 8)
                // Arama sürerken liste eksiktir; "hepsi" yanlış anlaşılırdı.
                if running.count > 1, !isSearching {
                    Button("Hepsini kapat") { stop(running) }
                        .buttonStyle(.plain).font(.caption).foregroundStyle(.secondary)
                        .help("Açık olan bütün cihazları kapatır; önce sorar")
                }
            }
            .padding(.horizontal, 10)
            ForEach(running) { runningRow($0) }
        }
    }

    private func runningRow(_ item: VirtualDevice) -> some View {
        let isStopping = hub.stopping.contains(item.id)
        return HStack(spacing: 0) {
            Button { pick(item) } label: {
                HStack(spacing: 9) {
                    mark(item)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.name).fontWeight(.medium).foregroundStyle(isStopping ? Color.secondary : Surface.done).lineLimit(1)
                        Text(detail(item)).font(.caption).foregroundStyle(hub.failure[item.id] == nil ? Color.secondary : Surface.removed).lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 8)
                }
                .padding(.leading, 10)
                .frame(height: 42)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isStopping)
            .help(hub.failure[item.id] ?? detail(item))
            .accessibilityLabel("Cihaz: \(item.name), açık")
            Button { stop([item]) } label: {
                Image(systemName: "power").font(.system(size: 12, weight: .medium)).frame(width: 30, height: 30).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .disabled(isStopping)
            .help("\(item.name) cihazını kapat")
            .accessibilityLabel("\(item.name) cihazını kapat")
            .padding(.trailing, 6)
        }
        .background(background(item, base: Surface.done.opacity(0.1)), in: .rect(cornerRadius: 7))
        .onHover { hovered = $0 ? item.id : (hovered == item.id ? nil : hovered) }
        .id(item.id)
    }

    /// Yeşil noktanın yerine, açılırken ve kapanırken dönen gösterge.
    @ViewBuilder private func mark(_ item: VirtualDevice) -> some View {
        if hub.starting.contains(item.id) || hub.stopping.contains(item.id) {
            ProgressView().controlSize(.mini).frame(width: 8)
        } else {
            Circle().fill(item.isRunning ? Surface.done : Color.secondary.opacity(0.4)).frame(width: 8, height: 8).accessibilityHidden(true)
        }
    }

    private func detail(_ item: VirtualDevice) -> String {
        if let failure = hub.failure[item.id] { return failure }
        if hub.stopping.contains(item.id) { return String(localized: "Kapanıyor…") }
        let state = hub.starting.contains(item.id) ? String(localized: "Açılıyor…") : String(localized: "\(item.system) · açık")
        return [state, place(item)].compactMap(\.self).joined(separator: " · ")
    }

    /// Cihazın nerede durduğu: bu sekmede, bu projenin başka bir sekmesinde ya da başka bir projede.
    private func place(_ item: VirtualDevice) -> String? {
        if item.id == current { return String(localized: "bu sekmede") }
        if store.side(of: project).tabs.contains(.device(platform, item.id)) { return String(localized: "sekmesi var") }
        return store.otherProject(using: item, than: project.id).map { String(localized: "\($0.name) kullanıyor") }
    }

    private func stop(_ devices: [VirtualDevice]) { DeviceStop.ask(devices, hub: hub, store: store, projectID: project.id) }

    // MARK: Kapalı cihazlar

    private func row(_ item: VirtualDevice) -> some View {
        Button { pick(item) } label: {
            HStack(spacing: 9) {
                mark(item)
                Text(item.name).lineLimit(1)
                Spacer(minLength: 8)
                if hub.starting.contains(item.id) {
                    Text("Açılıyor…").foregroundStyle(.secondary)
                } else if let place = place(item) {
                    Text(place).foregroundStyle(.secondary).lineLimit(1)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 30)
            .background(background(item, base: .clear), in: .rect(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovered = $0 ? item.id : (hovered == item.id ? nil : hovered) }
        .accessibilityLabel("Cihaz: \(item.name), kapalı")
        .id(item.id)
    }

    private func background(_ item: VirtualDevice, base: Color) -> Color {
        selected == item.id ? Surface.accent.opacity(0.18) : hovered == item.id ? Color.primary.opacity(0.08) : base
    }
}

/// Cihazları kapatır. Başka bir proje ya da Claude kullanıyorsa ve birden çok cihaz kapanacaksa önce sorar.
@MainActor
enum DeviceStop {
    static func ask(_ devices: [VirtualDevice], hub: DeviceHub, store: WorkspaceStore, projectID: Project.ID) {
        Task {
            if let warning = hub.stopWarning(devices, in: projectID, store: store), await !confirms(devices, warning) { return }
            for device in devices { Task { await hub.stop(device) } }
        }
    }

    private static func confirms(_ devices: [VirtualDevice], _ warning: String) async -> Bool {
        // Liste açılır penceredeyse soru onun değil asıl pencerenin üstünde sorulur. `runModal` kullanılmaz: soru açık
        // durdukça terminaller dahil bütün uygulamayı bekletir.
        guard let window = NSApp.mainWindow ?? NSApp.windows.first(where: { $0.isVisible && $0.canBecomeMain }), window.attachedSheet == nil else { return false }
        let alert = NSAlert()
        alert.messageText = devices.count == 1 ? String(localized: "\(devices[0].name) kapatılsın mı?") : String(localized: "Açık \(devices.count) cihaz kapatılsın mı?")
        alert.informativeText = warning
        alert.addButton(withTitle: devices.count == 1 ? String(localized: "Cihazı kapat") : String(localized: "Hepsini kapat"))
        alert.addButton(withTitle: String(localized: "Vazgeç"))
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }
}
