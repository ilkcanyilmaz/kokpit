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

    /// Satırı gerçek listenin kendi sürükleme yoluyla bırakır; liste kabul etmezse `false`.
    private func drag(_ row: Int, in table: NSOutlineView, toChild child: Int, ofRow parentRow: Int) async throws -> Bool {
        let source = try #require(table.dataSource), item = try #require(table.item(atRow: row)), parent = table.item(atRow: parentRow)
        let board = NSPasteboard(name: .init("kokpit-deneme-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.writeObjects([try #require(source.outlineView?(table, pasteboardWriterForItem: item))])
        let session = NSDraggingSession()
        source.outlineView?(table, draggingSession: session, willBeginAt: .zero, forItems: [item])
        let info = FakeDrag(board, table.convert(table.rect(ofRow: parentRow).origin, to: nil), table)
        let operation = source.outlineView?(table, validateDrop: info, proposedItem: parent, proposedChildIndex: child) ?? []
        let accepted = operation != [] && source.outlineView?(table, acceptDrop: info, item: parent, childIndex: child) == true
        source.outlineView?(table, draggingSession: session, endedAt: .zero, operation: operation)
        try await Task.sleep(for: .milliseconds(300))
        return accepted
    }

    @Test func satirlarYalnizcaKendiListesindeSuruklenir() async throws {
        let projects = ["bir", "iki"].map { store.addProject(at: folder.appending(path: $0)) }
        let tabs = try projects.map { project in try (0..<2).map { _ in try #require(store.addSession(.shell, to: project)) } }
        func order() -> [[UUID]] { store.projects.map { [$0.id] + $0.sessions.map(\.id) } }
        let table = try await show()
        // 0 genel bakış, 1 başlık, 2 bir, 3-4 sekmeleri, 5 iki, 6-7 sekmeleri.
        try await settle(table, rows: 8)
        #expect(try await drag(3, in: table, toChild: 2, ofRow: 2))
        let moved = [[projects[0], tabs[0][1], tabs[0][0]], [projects[1]] + tabs[1]]
        #expect(order() == moved)
        // Sekme başka projeye, proje başka projenin içine bırakılamaz.
        #expect(try await !drag(3, in: table, toChild: 1, ofRow: 5))
        #expect(try await !drag(5, in: table, toChild: 1, ofRow: 2))
        #expect(order() == moved)
        #expect(try await drag(5, in: table, toChild: 0, ofRow: 1))
        #expect(order() == [moved[1], moved[0]])
        #expect(leftovers(in: table) == 0 && table.numberOfRows == 8)
    }
}

/// Sürüklenen satırı listeye, fareyi oynatmadan bırakır.
private final class FakeDrag: NSObject, NSDraggingInfo {
    let board: NSPasteboard, point: NSPoint, view: NSView
    init(_ board: NSPasteboard, _ point: NSPoint, _ view: NSView) { self.board = board; self.point = point; self.view = view }
    var draggingDestinationWindow: NSWindow? { view.window }
    var draggingSourceOperationMask: NSDragOperation { [.move, .copy, .generic] }
    var draggingLocation: NSPoint { point }
    var draggedImageLocation: NSPoint { point }
    var draggedImage: NSImage? { nil }
    var draggingPasteboard: NSPasteboard { board }
    var draggingSource: Any? { view }
    var draggingSequenceNumber: Int { 7 }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 1
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass], searchOptions: [NSPasteboard.ReadingOptionKey: Any], using block: @escaping (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func resetSpringLoading() {}
}

/// Kenar çubuğunun sırası ve sabitleme.
@MainActor @Suite struct ArrangementTests {
    private struct Row: Pinnable, Equatable { var id: String; var isPinned: Bool? }

    private func rows(_ text: String) -> [Row] { text.split(separator: " ").map { Row(id: String($0.replacing("*", with: "")), isPinned: $0.hasSuffix("*") ? true : nil) } }
    private func text(_ rows: [Row]) -> String { rows.map { $0.id + ($0.isPinned == true ? "*" : "") }.joined(separator: " ") }

    @Test(arguments: [
        ("a b c d", 0, 3, "b c a d"), ("a b c d", 3, 0, "d a b c"), ("a b c d", 0, 4, "b c d a"), ("a b c d", 1, 1, "a b c d"), ("a b c d", 1, 2, "a b c d"),
        // Sabitlenmemiş satır sabitlenenlerin üstüne, sabitlenen satır ötekilerin arasına geçemez.
        ("a* b* c d", 3, 0, "a* b* d c"), ("a* b* c d", 0, 4, "b* a* c d"), ("a* b* c d", 1, 0, "b* a* c d"), ("a* b* c d", 2, 4, "a* b* d c"),
    ]) func surukleme(_ before: String, _ from: Int, _ to: Int, _ after: String) {
        var list = rows(before)
        list.moveRows([from], to: to)
        #expect(text(list) == after)
    }

    @Test func sabitlemeVeAdimAdimTasima() {
        var list = rows("a b c d")
        list.setPinned(true, id: "c")
        list.setPinned(true, id: "a")
        #expect(text(list) == "c* a* b d")
        #expect(!list.canStep("c", by: -1) && list.canStep("c", by: 1) && !list.canStep("a", by: 1) && !list.canStep("b", by: -1) && !list.canStep("d", by: 1))
        list.step("b", by: -1)
        #expect(text(list) == "c* a* b d")
        list.step("d", by: -1)
        list.step("c", by: 1)
        #expect(text(list) == "a* c* d b")
        list.setPinned(false, id: "a")
        #expect(text(list) == "c* a d b")
        list.setPinned(true, id: "yok")
        list.moveRows([9], to: 0)
        #expect(text(list) == "c* a d b")
    }

    @Test func siraVeSabitlemeKaydedilirSecimDegismez() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "kokpit-sira-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "workspace.json"), store = WorkspaceStore(fileURL: file)
        let projects = ["bir", "iki", "uc"].map { store.addProject(at: folder.appending(path: $0)) }
        let tabs = try (0..<3).map { _ in try #require(store.addSession(.shell, to: projects[0])) }
        let selected = store.selectedProject?.selectedSessionID
        store.arrangeProjects { $0.setPinned(true, id: projects[2]) }
        store.arrangeSessions(of: projects[0]) { $0.moveRows([2], to: 0) }
        store.arrangeSessions(of: projects[0]) { $0.setPinned(true, id: tabs[1]) }
        #expect(store.selectedProject?.selectedSessionID == selected)
        let restored = WorkspaceStore(fileURL: file)
        #expect(restored.projects.map(\.id) == [projects[2], projects[0], projects[1]])
        #expect(restored.projects[1].sessions.map(\.id) == [tabs[1], tabs[2], tabs[0]])
        #expect(restored.projects[0].isPinned == true && restored.projects[1].sessions[0].isPinned == true)
        // Yeni sekme ve proje sabitlenenlerin üstüne çıkmaz.
        restored.addSession(.shell, to: projects[0])
        #expect(restored.projects[1].sessions.first?.id == tabs[1])
    }
}
