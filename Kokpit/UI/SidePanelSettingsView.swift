import SwiftUI

/// Ayarlar › Yan panel: açılış hâli, ilk sekme ve Çalıştır düğmesinin proje başına komutları.
struct SidePanelSettingsView: View {
    @Bindable var store: WorkspaceStore
    @State private var projectID: Project.ID?
    @State private var commands: [DevicePlatform: String] = [:]
    @State private var found: [DevicePlatform: String] = [:]

    private var project: Project? {
        store.state.projects.first { $0.id == projectID } ?? store.selectedProject ?? store.state.projects.first
    }

    var body: some View {
        Form {
            Section("Proje açılınca yan panel") {
                Picker("Proje açılınca yan panel", selection: $store.preferences.sidePanelStart) {
                    ForEach(SidePanelStart.allCases, id: \.self) { start in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(start.label)
                            Text(start.help).font(.callout).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 2)
                        .tag(start)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()
                Picker("Yeni projede ilk gelen sekme", selection: $store.preferences.firstSideTab) {
                    Text("Seçim ekranı").tag(SideTab?.none)
                    ForEach(SideTab.choices, id: \.self) { Text($0.title).tag(SideTab?.some($0)) }
                }
            }
            if let project {
                Section {
                    Picker("Proje", selection: Binding { project.id } set: { projectID = $0 }) {
                        ForEach(store.state.projects) { Text($0.name).tag($0.id) }
                    }
                    ForEach(DevicePlatform.allCases, id: \.self) { platform in
                        TextField(platform == .ios ? "iOS" : "Android", text: Binding { commands[platform] ?? "" } set: { text in
                            commands[platform] = text
                            // Bulunan komutla aynı olan saklanmaz; proje değişince yenisi bulunabilsin.
                            store.setRunCommand(text == found[platform] ? "" : text, platform, for: project.id)
                        }, prompt: Text("Komut bulunamadı"), axis: .vertical)
                        .lineLimit(1...4)
                        .font(.callout.monospaced())
                    }
                } header: {
                    Text("Çalıştır düğmesinin komutu")
                } footer: {
                    Text(footer(project))
                }
                .task(id: project.id) { await load(project) }
            }
        }
        .formStyle(.grouped)
        .frame(width: 604, height: 560)
    }

    private func footer(_ project: Project) -> String {
        let isCustom = DevicePlatform.allCases.contains { store.runCommand($0, for: project) != nil }
        let start = isCustom ? String(localized: "Alanı boşaltırsan Kokpit'in projede bulduğu komuta dönülür.") : found.isEmpty ? String(localized: "Bu projede hazır bir komut bulunamadı; kendin yazabilirsin.") : String(localized: "Kokpit bu komutları projede buldu.")
        return String(localized: "\(start) Çalıştır, komutu yan panelde bir terminalde başlatır. \(RunCommandFinder.placeholder) yerine seçili cihazın kimliği yazılır.")
    }

    private func load(_ project: Project) async {
        let path = project.path
        let result = await Task.detached {
            Dictionary(uniqueKeysWithValues: DevicePlatform.allCases.compactMap { platform in RunCommandFinder.find(platform, in: path).map { (platform, $0) } })
        }.value
        guard !Task.isCancelled else { return }
        found = result
        commands = result.merging(DevicePlatform.allCases.compactMap { platform in store.runCommand(platform, for: project).map { (platform, $0) } }) { $1 }
    }
}
