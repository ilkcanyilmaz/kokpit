import AppKit
import SwiftUI
import Testing
@testable import Kokpit

/// Kenar çubuğunun listesi gerçek bir pencerede kurulur: aranan hata yalnızca listenin çizdiği satırlarda görülür.
@MainActor final class SidebarTests {
    private let folder: URL
    private let store: WorkspaceStore
    private let window: NSWindow

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "kokpit-kenar-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        store = WorkspaceStore(fileURL: folder.appending(path: "workspace.json"))
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 900, height: 800), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
    }

    isolated deinit {
        window.close()
        try? FileManager.default.removeItem(at: folder)
    }

    private var table: NSOutlineView? {
        var views = [window.contentView].compactMap(\.self)
        while let view = views.popLast() {
            if let table = view as? NSOutlineView { return table }
            views += view.subviews
        }
        return nil
    }

    private func show() async throws -> NSOutlineView {
        let usage = UsageMonitor(archive: LimitArchive(file: folder.appending(path: "limits.json")), home: folder)
        let macs = RemoteMacs(store: store, workspace: folder.appending(path: "workspace.json"), peers: { [] })
        window.contentView = NSHostingView(rootView: NavigationSplitView { SidebarView(store: store, usage: usage, macs: macs) } detail: { Color.clear })
        for _ in 0..<100 where table == nil { try await Task.sleep(for: .milliseconds(20)) }
        return try #require(table)
    }

    private func settle(_ table: NSTableView, rows: Int) async throws {
        for _ in 0..<150 where table.numberOfRows != rows { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: .milliseconds(300))
        #expect(table.numberOfRows == rows)
    }

    /// Listenin saydığı satırlardan hiçbirine ait olmayan, yine de ekranda duran satırlar.
    private func leftovers(in table: NSTableView) -> Int {
        table.subviews.count { ($0 as? NSTableRowView).map { table.row(for: $0) < 0 && !$0.isHidden } ?? false }
    }

    @Test(arguments: [false, true]) func ilkSekmeListedeBirKezCizilir(projectBelow: Bool) async throws {
        let first = store.addProject(at: folder.appending(path: "ilk"))
        store.addSession(.shell, to: first)
        let empty = store.addProject(at: folder.appending(path: "bos"))
        if projectBelow {
            store.addProject(at: folder.appending(path: "alttaki"))
            store.selectProject(empty)
        }
        let table = try await show()
        // Genel bakış, "Projeler" başlığı, projeler ve sekmeler.
        let rows = projectBelow ? 6 : 5
        try await settle(table, rows: rows)
        #expect(leftovers(in: table) == 0)

        let session = try #require(store.addSession(.shell, to: empty))
        try await settle(table, rows: rows + 1)
        #expect(leftovers(in: table) == 0)
        // Vurgu, boş projenin hemen altına eklenen yeni sekmededir.
        #expect(Array(table.selectedRowIndexes) == [5])
        #expect((0..<table.numberOfRows).filter { table.rowView(atRow: $0, makeIfNecessary: false)?.isSelected == true } == [5])

        store.closeSession(session)
        try await settle(table, rows: rows)
        #expect(leftovers(in: table) == 0)
    }

    @Test func sekmesizProjedeOkGorunmez() async throws {
        let full = store.addProject(at: folder.appending(path: "dolu"))
        store.addSession(.shell, to: full)
        store.addProject(at: folder.appending(path: "bos"))
        let table = try await show()
        try await settle(table, rows: 5)
        let arrows = (0..<5).map { row in table.item(atRow: row).map { table.isExpandable($0) } }
        #expect(arrows[2] == true)
        #expect(arrows[4] == false)
    }
}
