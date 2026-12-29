import SwiftUI

/// Proje ekleme ve boş proje ekranlarında yalnızca o anda yapılabilen işlemler görünür.
struct LaunchView: View {
    let store: WorkspaceStore
    let project: Project?
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        ViewThatFits(in: .vertical) {
            actions
            ScrollView { actions }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { Surface.terminal.ignoresSafeArea() }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                if let project {
                    Glyph("folder", 32).foregroundStyle(Surface.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(project.name).font(.title2.weight(.semibold)).lineLimit(1)
                        Text(project.path.abbreviatingHome).foregroundStyle(.secondary)
                            .lineLimit(1).truncationMode(.head).help(project.path)
                    }
                } else {
                    Image(nsImage: Bundle.main.image(forResource: "AppIcon") ?? NSApp.applicationIconImage).resizable().frame(width: 70, height: 70)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Kokpit").font(.system(size: 29, weight: .semibold))
                        Text("Terminal ve Claude Code için bir proje klasörü seç.").foregroundStyle(.secondary)
                    }
                }
            }
            VStack(spacing: 0) {
                if let project {
                    LaunchAction("agent", String(localized: "Claude oturumu aç"), Shortcuts.shared.hint(for: .newClaudeTab)) { store.addSession(.claude, to: project.id) }
                    Divider().padding(.leading, 44)
                    LaunchAction("terminal", String(localized: "Terminal aç"), Shortcuts.shared.hint(for: .newTerminalTab)) { store.addSession(.shell, to: project.id) }
                    Divider().padding(.leading, 44)
                    LaunchAction("branch", String(localized: "Ayrı çalışma kopyasında görev aç"), Shortcuts.shared.hint(for: .newTask)) { store.isNamingWorktree = true }
                } else {
                    LaunchAction("folder-add", String(localized: "Proje klasörü aç…"), Shortcuts.shared.hint(for: .addProject)) { store.isPickingProject = true }
                    Divider().padding(.leading, 44)
                    LaunchAction("cockpit", String(localized: "Başlangıç rehberi"), Shortcuts.shared.hint(for: .help)) { openWindow(id: "help") }
                }
            }.padding(4).card()
            Button { store.isPaletteOpen = true } label: {
                HStack {
                    Glyph("search", 14)
                    Text("Komut paleti")
                    Spacer()
                    Text(verbatim: Shortcuts.shared.hint(for: .commandPalette)).monospaced()
                }.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
        }
        .frame(maxWidth: 390)
        .padding(24)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct LaunchAction: View {
    let glyph: String
    let title: String
    let shortcut: String
    let action: () -> Void
    @State private var hovering = false

    init(_ glyph: String, _ title: String, _ shortcut: String, action: @escaping () -> Void) {
        self.glyph = glyph
        self.title = title
        self.shortcut = shortcut
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Glyph(glyph, 19).foregroundStyle(Surface.accent)
                Text(title).fontWeight(.medium)
                Spacer()
                Text(shortcut).monospaced().foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12)
            .frame(minHeight: 43)
            .background(Surface.accent.opacity(hovering ? 0.11 : 0), in: .rect(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
