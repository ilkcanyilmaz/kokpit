import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Bir simülatörün ya da emülatörün sekmesi: cihaz seçimi, canlı ekran ve denetimler.
struct DevicePane: View {
    let store: WorkspaceStore
    let hub: DeviceHub
    let platform: DevicePlatform
    /// Sekmenin cihazı. `nil`: henüz seçilmedi.
    let deviceID: VirtualDevice.ID?
    let project: Project
    /// Çalıştır komutunun aranacağı klasör: etkin oturumun klasörü.
    let directory: String
    @State private var width: CGFloat = 520
    @State private var found: String?
    @State private var isChoosing = false
    @State private var isAskingCommand = false
    @State private var command = ""
    @State private var notice: String?
    @State private var shot: Data?

    private var tab: SideTab { .device(platform, deviceID) }
    private var device: VirtualDevice? { deviceID.flatMap { hub.device($0, platform) } }
    private var runCommand: String? { store.runCommand(platform, for: project) ?? found }

    var body: some View {
        VStack(spacing: 0) {
            if let reason = hub.missing[platform] {
                missingView(reason)
            } else if let device {
                bar(device)
                Divider()
                if device.isRunning, !hub.stopping.contains(device.id) { running(device) } else { stopped(device) }
            } else if hub.isChecked.contains(platform) {
                chooser
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let notice {
                noticeBar(notice) { self.notice = nil; shot = nil }
            } else if let device, device.isRunning, let failure = hub.failure[device.id] {
                noticeBar(failure) { hub.failure[device.id] = nil }
            }
            if !hub.allowsClaude(in: project.id) {
                agentBar(String(localized: "Claude bu projede cihazları kullanamaz"), isAllowed: false)
            } else if let use = hub.activity(on: deviceID, in: project, store: store) {
                agentBar(use.deviceID == deviceID ? String(localized: "Claude deniyor: \(use.text)") : String(localized: "Claude \(use.deviceName) cihazında deniyor: \(use.text)"), isAllowed: true)
            }
        }
        .background(Surface.panel)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: platform) {
            while !Task.isCancelled {
                await hub.refresh(platform, showing: deviceID)
                settle()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .task(id: "\(directory)|\(platform)") {
            let directory = directory, platform = platform
            found = await Task.detached { RunCommandFinder.find(platform, in: directory) }.value
        }
    }

    // MARK: Üst satır

    private func bar(_ device: VirtualDevice) -> some View {
        HStack(spacing: 8) {
            deviceMenu(device)
            Spacer(minLength: 0)
            if device.isRunning {
                Button { stop(device) } label: { Image(systemName: "power").frame(width: 28, height: 28).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .disabled(hub.stopping.contains(device.id))
                    .help("Cihazı kapat")
                    .accessibilityLabel("Cihazı kapat")
            }
            Button { run(on: device) } label: { Label("Çalıştır", systemImage: "play.fill").padding(.horizontal, 2) }
                .buttonStyle(.borderedProminent)
                .disabled(hub.starting.contains(device.id))
                .help(runCommand.map { "Projeyi cihazda çalıştırır; komut yan panelde bir terminalde başlar:\n\($0)" } ?? "Projeyi cihazda çalıştırır; önce komutunu sorar")
                .contextMenu { Button("Komutu değiştir…") { askCommand() } }
                .popover(isPresented: $isAskingCommand, arrowEdge: .bottom) { commandForm(device) }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        .frame(height: 46)
    }

    /// Cihazın adı; tıklanınca bütün cihazlar listelenir. Sistem menüsü değildir: açık cihazlar yeşil yazılır ve oradan kapatılır.
    private func deviceMenu(_ device: VirtualDevice) -> some View {
        Button { isChoosing.toggle() } label: { deviceMenuLabel(device) }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(device.isRunning ? "Cihaz: \(device.name), açık" : "Cihaz: \(device.name), kapalı")
            .popover(isPresented: $isChoosing, arrowEdge: .bottom) {
                let count = CGFloat((hub.devices[platform] ?? []).count)
                ScrollView {
                    DeviceList(store: store, hub: hub, platform: platform, project: project, current: device.id, takesKeys: true, pick: pick) {
                        isChoosing = false
                        addDevice()
                    }
                    .padding(10)
                }
                .frame(width: 340, height: min(110 + count * 36, 460))
            }
    }

    /// Cihazı bu projede kendi sekmesinde gösterir; kapalıysa açar. Bu sekmenin cihazı açıksa sekmesi yerinde kalır, yenisi yanına gelir.
    private func pick(_ item: VirtualDevice) {
        isChoosing = false
        let isBusy = device.map { $0.isRunning || hub.starting.contains($0.id) } ?? false
        store.showDevice(item, from: tab, replacing: !isBusy, in: project.id)
        if !item.isRunning { Task { await hub.start(item) } }
    }

    /// Cihazı olmayan sekme: Mac'te tek cihaz varsa ve projede başka cihaz sekmesi yoksa seçim gerekmez.
    private func settle() {
        guard deviceID == nil, let project = store.projects.first(where: { $0.id == project.id }), store.deviceIDs(platform, of: project).isEmpty,
              let only = hub.chosen(platform, in: project) else { return }
        store.showDevice(only, from: tab, in: project.id)
    }

    private func deviceMenuLabel(_ device: VirtualDevice) -> some View {
        HStack(spacing: 6) {
            Circle().fill(device.isRunning ? Surface.done : Color.secondary.opacity(0.5)).frame(width: 7, height: 7).accessibilityHidden(true)
            Text(device.name).fontWeight(.medium).lineLimit(1)
            if width >= 380 { Text(device.system).foregroundStyle(.secondary).lineLimit(1) }
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .frame(height: 30)
        .background(Surface.raised, in: .rect(cornerRadius: 7))
        .contentShape(Rectangle())
    }

    private func stop(_ device: VirtualDevice) { DeviceStop.ask([device], hub: hub, store: store, projectID: project.id) }

    private func askCommand() {
        command = runCommand ?? ""
        isAskingCommand = true
    }

    /// Cihazın listedeki son hali.
    private func latest(_ device: VirtualDevice) -> VirtualDevice? { hub.device(device.id, platform) }

    private func run(on device: VirtualDevice) {
        guard let runCommand else { return askCommand() }
        Task {
            if latest(device)?.isRunning != true { await hub.start(device) }
            guard let current = latest(device), current.isRunning, hub.failure[current.id] == nil else { return }
            let filled = RunCommandFinder.fill(runCommand, device: current.serial ?? current.id)
            store.run(directory == project.path ? filled : "cd \(RunCommandFinder.quoted(directory)) && \(filled)", on: device.id, in: project.id)
        }
    }

    private func commandForm(_ device: VirtualDevice) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(found == nil && store.runCommand(platform, for: project) == nil ? "Çalıştırma komutu bulunamadı" : "Çalıştır düğmesinin komutu").font(.headline)
            Text("Komut yan panelde bir terminalde çalışır. \(RunCommandFinder.placeholder) yerine seçili cihazın kimliği yazılır. Sonradan Ayarlar › Yan panel'den değiştirebilirsin.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            TextField("Komut", text: $command, prompt: Text(platform == .ios ? "npm run ios" : "npm run android"), axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.roundedBorder)
                .font(.callout.monospaced())
            HStack {
                Spacer()
                Button("Vazgeç", role: .cancel) { isAskingCommand = false }
                Button("Kaydet ve çalıştır") {
                    isAskingCommand = false
                    // Bulunan komut olduğu gibi bırakıldıysa saklanmaz; proje değişince yenisi bulunabilsin.
                    store.setRunCommand(command.trimmingCharacters(in: .whitespacesAndNewlines) == found ? "" : command, platform, for: project.id)
                    Task { @MainActor in run(on: device) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(16)
        .frame(width: 400)
    }

    private func addDevice() {
        switch platform {
        case .ios:
            if let xcode = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.dt.Xcode") { NSWorkspace.shared.open(xcode) }
            notice = String(localized: "Xcode'da Window › Devices and Simulators bölümünden yeni simülatör ekle; birkaç saniye içinde burada görünür.")
        case .android:
            if let studio = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.google.android.studio") {
                NSWorkspace.shared.open(studio)
                notice = String(localized: "Android Studio'da Device Manager'dan yeni cihaz oluştur; birkaç saniye içinde burada görünür.")
            } else {
                notice = String(localized: "Yeni cihaz oluşturmak için Android Studio gerekir.")
            }
        }
    }

    // MARK: Ekran

    @ViewBuilder private func running(_ device: VirtualDevice) -> some View {
        let showsTitles = width >= 460
        HStack(alignment: .center, spacing: showsTitles ? 18 : 8) {
            screen(device).frame(maxWidth: .infinity, maxHeight: .infinity)
            controls(device, showsTitles: showsTitles)
        }
        .padding(12)
        .overlay(alignment: .top) {
            if hub.starting.contains(device.id) {
                Label { Text("\(device.name) açılıyor…") } icon: { ProgressView().controlSize(.small) }
                    .font(.callout).padding(.horizontal, 12).padding(.vertical, 7).background(.regularMaterial, in: .capsule).padding(10)
            }
        }
        .task(id: "\(device.id)|\(hub.starting.contains(device.id))") {
            if !hub.starting.contains(device.id) { await hub.readAppearance(device) }
        }
    }

    @ViewBuilder private func screen(_ device: VirtualDevice) -> some View {
        switch platform {
        case .ios: SimulatorSlot(hub: hub, device: device)
        case .android: EmulatorSlot(hub: hub, device: device)
        }
    }

    private func controls(_ device: VirtualDevice, showsTitles: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            control("house", String(localized: "Ana ekran"), showsTitles) { hub.goHome(device) }
            if platform == .ios {
                control("keyboard", String(localized: "Klavye"), showsTitles, help: String(localized: "Ekran klavyesini gösterir ya da gizler")) { hub.toggleKeyboard(device) }
            } else {
                control("arrow.uturn.backward", String(localized: "Geri"), showsTitles, help: String(localized: "Geri tuşu; ekranda sağ tık da aynısını yapar")) { hub.screens[device.id]?.press("GoBack") }
                control("square.stack", String(localized: "Son uygulamalar"), showsTitles) { hub.screens[device.id]?.press("AppSwitch") }
            }
            control("rotate.right", String(localized: "Döndür"), showsTitles) { Task { await hub.rotate(device) } }
            let isDark = hub.darkDevices.contains(device.id)
            control(isDark ? "sun.max" : "moon", isDark ? String(localized: "Açık görünüm") : String(localized: "Koyu görünüm"), showsTitles) { Task { await hub.toggleAppearance(device) } }
            control("camera", String(localized: "Ekran görüntüsü"), showsTitles, help: String(localized: "Ekranın görüntüsünü panoya kopyalar")) { Task { await copyShot(of: device) } }
            Button { Task { await showClaude(device) } } label: {
                Group {
                    if showsTitles { Text("Claude'a göster").fontWeight(.medium).padding(.horizontal, 12) } else { Glyph("agent", 16).frame(width: 30) }
                }
                .frame(height: 30)
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Surface.accent))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(Surface.accent)
            .disabled(store.activeSession?.kind != .claude)
            .help("Ekran görüntüsünü Claude'un giriş satırına ekler; göndermek için Return'e sen basarsın")
            .accessibilityLabel("Claude'a göster")
            .padding(.top, 6)
        }
        .font(.callout)
        .fixedSize()
    }

    private func control(_ symbol: String, _ title: String, _ showsTitle: Bool, help: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).frame(width: 18).foregroundStyle(.secondary)
                if showsTitle { Text(title) }
            }
            .padding(.horizontal, 6)
            .frame(height: 29)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help ?? title)
        .accessibilityLabel(title)
    }

    private func copyShot(of device: VirtualDevice) async {
        guard let data = await hub.screenshot(of: device) else { return notice = String(localized: "Ekran görüntüsü alınamadı.") }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setData(data, forType: .png)
        shot = data
        notice = String(localized: "Ekran görüntüsü panoya kopyalandı.")
    }

    private func save(_ data: Data) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(device?.name ?? String(localized: "Cihaz")).png"
        if panel.runModal() == .OK, let url = panel.url {
            do { try data.write(to: url) } catch { notice = String(localized: "Kaydedilemedi: \(error.localizedDescription)") }
        }
    }

    private func showClaude(_ device: VirtualDevice) async {
        guard let data = await hub.screenshot(of: device) else { return notice = String(localized: "Ekran görüntüsü alınamadı.") }
        let folder = RuntimeDirectory.make(beside: WorkspaceStore.defaultFileURL).appending(path: "shots")
        let file = folder.appending(path: "\(platform.rawValue)-\(Int(Date().timeIntervalSince1970)).png")
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try data.write(to: file)
            store.requestInput(String(localized: "\(device.name) ekranının görüntüsü: \(file.path(percentEncoded: false)) "))
        } catch {
            notice = String(localized: "Ekran görüntüsü kaydedilemedi: \(error.localizedDescription)")
        }
    }

    // MARK: Öteki durumlar

    /// Sekmenin cihazı yokken: hiç seçilmedi ya da seçilen silindi. Açık cihazlar üstte durur.
    private var chooser: some View {
        let hasOthers = store.side(of: project).tabs.contains { $0.platform == platform && $0 != tab }
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(deviceID != nil ? "Bu sekmenin cihazı artık yok" : hasOthers ? "Hangi cihazı açalım?" : "Bu projede hangi cihazı kullanalım?").font(.title3.weight(.semibold))
                    Text("Her cihaz kendi sekmesinde açılır; aynı anda birden çok cihaz açabilirsin.").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                DeviceList(store: store, hub: hub, platform: platform, project: project, current: nil, pick: pick, add: addDevice)
            }
            .font(.callout)
            .padding(16)
            .frame(maxWidth: 480, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Alçak alanda (Git açık, pencere küçük) önce resim kalkar, yine sığmazsa içerik kayar; "Başlat" hep erişilir.
    private func stopped(_ device: VirtualDevice) -> some View {
        ViewThatFits(in: .vertical) {
            stoppedCard(device, showsImage: true)
            stoppedCard(device, showsImage: false)
            ScrollView { stoppedCard(device, showsImage: false) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func stoppedCard(_ device: VirtualDevice, showsImage: Bool) -> some View {
        let isStarting = hub.starting.contains(device.id)
        return VStack(spacing: showsImage ? 14 : 8) {
            if showsImage {
                Image(systemName: device.name.contains("iPad") || device.name.contains("Tablet") ? "ipad" : platform == .ios ? "iphone" : "smartphone")
                    .font(.system(size: 64, weight: .ultraLight)).foregroundStyle(.secondary).accessibilityHidden(true)
            }
            Text(device.name).font(.title3.weight(.semibold))
            if hub.stopping.contains(device.id) {
                ProgressView().controlSize(.small)
                Text("Kapanıyor…").foregroundStyle(.secondary)
            } else if isStarting {
                ProgressView().controlSize(.small)
                Text("Açılıyor… İlk açılış bir dakika sürebilir.").foregroundStyle(.secondary)
            } else {
                Text("\(device.system) · kapalı").foregroundStyle(.secondary)
                if let failure = hub.failure[device.id] {
                    Text(failure).font(.callout).foregroundStyle(Surface.removed).multilineTextAlignment(.center).textSelection(.enabled).frame(maxWidth: 380)
                }
                Button("Başlat") { pick(device) }.buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .padding(showsImage ? 20 : 10)
        .frame(maxWidth: .infinity)
    }

    private func missingView(_ reason: DeviceHub.Missing) -> some View {
        ContentUnavailableView {
            Label { Text(missingTitle(reason)) } icon: { Glyph("phone", 34).foregroundStyle(Surface.accent) }
        } description: {
            Text(missingText(reason))
        } actions: {
            switch reason {
            case .xcode:
                Button("Xcode'u indir") { open("https://apps.apple.com/app/xcode/id497799835") }.buttonStyle(.borderedProminent)
            case .androidStudio:
                Button("Android Studio'yu indir") { open("https://developer.android.com/studio") }.buttonStyle(.borderedProminent)
            case .noDevices:
                Button("Cihaz ekle…") { addDevice() }.buttonStyle(.borderedProminent)
            }
            Button("Yeniden denetle") { Task { await hub.refresh(platform) } }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func missingTitle(_ reason: DeviceHub.Missing) -> String {
        switch reason {
        case .xcode: String(localized: "iOS simülatörü bu Mac'te yok")
        case .androidStudio: String(localized: "Android emülatörü bu Mac'te yok")
        case .noDevices: platform == .ios ? String(localized: "Kurulu simülatör yok") : String(localized: "Sanal cihaz yok")
        }
    }

    private func missingText(_ reason: DeviceHub.Missing) -> String {
        switch reason {
        case .xcode: String(localized: "Simülatör Xcode ile gelir. Xcode kuruluysa bir kez açıp kurulumunu tamamla. Kokpit kendisi bir şey kurmaz.")
        case .androidStudio: String(localized: "Emülatör Android Studio ile gelir. Kurup bir sanal cihaz oluşturunca burada görünür. Kokpit kendisi bir şey kurmaz.")
        case .noDevices: platform == .ios ? String(localized: "Xcode'da Window › Devices and Simulators bölümünden bir iPhone ekle.") : String(localized: "Android Studio'da Device Manager'dan bir cihaz oluştur.")
        }
    }

    private func open(_ address: String) { if let url = URL(string: address) { NSWorkspace.shared.open(url) } }

    private func noticeBar(_ text: String, close: @escaping () -> Void) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if notice != nil, let shot { Button("Dosyaya kaydet…") { save(shot) }.controlSize(.small) }
                PanelCloseButton(title: String(localized: "Bildirimi kapat"), close: close)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
    }

    private func agentBar(_ text: String, isAllowed: Bool) -> some View {
        VStack(spacing: 0) {
            Divider()
            HStack(spacing: 8) {
                Circle().fill(isAllowed ? Surface.accent : Surface.waiting).frame(width: 7, height: 7).accessibilityHidden(true)
                Text(text).font(.callout).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Button(isAllowed ? "Durdur" : "İzin ver") { hub.setAllowsClaude(!isAllowed, in: project.id) }
                    .help(isAllowed ? "Bu projedeki Claude'un cihazları kullanmasını durdurur" : "Bu projedeki Claude cihazları yeniden kullanabilir")
            }
            .padding(.horizontal, 12)
            .frame(height: 40)
        }
    }
}

/// Simülatörün ekranı ya da bağlanılamadıysa nedeni.
private struct SimulatorSlot: View {
    let hub: DeviceHub
    let device: VirtualDevice
    @State private var failure: String?

    var body: some View {
        if let simulator = hub.simulators[device.id] {
            SimulatorScreen(simulator: simulator, rotation: hub.rotations[device.id, default: 0]).id(device.id)
        } else if let failure {
            ContentUnavailableView("Simülatörün ekranı gösterilemiyor", systemImage: "iphone.slash", description: Text(failure))
        } else {
            ProgressView().task(id: device.id) {
                do { _ = try hub.simulator(of: device) } catch { failure = error.localizedDescription }
            }
        }
    }
}

private struct EmulatorSlot: View {
    let hub: DeviceHub
    let device: VirtualDevice
    @State private var isForeign = false

    var body: some View {
        if let screen = hub.screens[device.id], !screen.hasEnded {
            if screen.size == .zero {
                ProgressView()
            } else {
                EmulatorScreen(screen: screen, size: screen.size).id(ObjectIdentifier(screen))
            }
        } else if isForeign {
            ContentUnavailableView {
                Label("Bu cihaz Kokpit dışında açılmış", systemImage: "smartphone")
            } description: {
                Text("Ekranını burada görmek için cihazı kapatıp Kokpit'ten başlat.")
            } actions: {
                Button("Kapat ve buradan başlat") {
                    Task {
                        await hub.stop(device)
                        await hub.start(device)
                    }
                }
            }
        } else {
            ProgressView().task(id: device.id) {
                // Emülatör erişim kaydını açılıştan birkaç saniye sonra yazar.
                for _ in 0..<8 {
                    if hub.screen(of: device) != nil { return }
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { return }
                }
                isForeign = true
            }
        }
    }
}
