import SwiftUI

/// Değişen dosyaların klasör ağacındaki bir satırı: klasör (`file == nil`) ya da dosya.
struct FileTreeNode: Identifiable, Equatable {
    /// Klasör ya da dosya yolu.
    var id: String
    var name: String
    var file: ChangedFile?
    var children: [FileTreeNode] = []
    /// Altındaki dosya sayısı.
    var count = 1

    /// Önce klasörler, sonra dosyalar; ada göre. İçinde tek klasör olan klasörler birleşir: `src/map/cache`.
    static func build(_ files: [ChangedFile]) -> [FileTreeNode] {
        build(files.map { ($0.path.split(separator: "/").map(String.init)[...], $0) }, prefix: "")
    }

    private static func build(_ items: [(parts: ArraySlice<String>, file: ChangedFile)], prefix: String) -> [FileTreeNode] {
        func ordered(_ a: FileTreeNode, _ b: FileTreeNode) -> Bool { a.name.localizedStandardCompare(b.name) == .orderedAscending }
        let files = items.filter { $0.parts.count <= 1 }.map { FileTreeNode(id: $0.file.path, name: $0.parts.first ?? $0.file.path, file: $0.file) }
        let folders = Dictionary(grouping: items.filter { $0.parts.count > 1 }) { $0.parts.first ?? "" }.map { name, members in
            var id = prefix + name, label = name
            var children = build(members.map { ($0.parts.dropFirst(), $0.file) }, prefix: id + "/")
            while children.count == 1, let only = children.first, only.file == nil {
                label += "/" + only.name
                id = only.id
                children = only.children
            }
            return FileTreeNode(id: id, name: label, children: children, count: members.count)
        }
        return folders.sorted(by: ordered) + files.sorted(by: ordered)
    }

    /// Açık klasörlerin altındakilerle birlikte, girintisiyle düz liste.
    static func rows(_ nodes: [FileTreeNode], closed: Set<String>, depth: Int = 0) -> [(node: FileTreeNode, depth: Int)] {
        nodes.flatMap { node in
            [(node, depth)] + (node.file != nil || closed.contains(node.id) ? [] : rows(node.children, closed: closed, depth: depth + 1))
        }
    }
}

extension ChangedFile.Change {
    /// Dosya ağacındaki tek harflik işaret.
    var letter: String {
        switch self {
        case .added: "A"
        case .modified: "M"
        case .deleted: "D"
        case .renamed: "R"
        case .conflicted: "C"
        }
    }
}

/// Toplam eklenen ve silinen satırlar.
struct LineCounts: View {
    let added: Int
    let removed: Int

    init(_ files: [ChangedFile]) {
        added = files.compactMap(\.added).reduce(0, +)
        removed = files.compactMap(\.removed).reduce(0, +)
    }

    var body: some View {
        HStack(spacing: 6) {
            if added > 0 { Text("+\(added)").foregroundStyle(Surface.done) }
            if removed > 0 { Text("−\(removed)").foregroundStyle(Surface.removed) }
        }
        .monospacedDigit()
        .fixedSize()
    }
}

/// Klasörlere ayrılmış dosya listesi. Klasörler açık gelir.
struct ChangedFileTree: View {
    let files: [ChangedFile]
    var selected: String?
    let open: (ChangedFile) -> Void
    @State private var closed: Set<String> = []

    var body: some View {
        LazyVStack(spacing: 0) {
            ForEach(FileTreeNode.rows(FileTreeNode.build(files), closed: closed), id: \.node.id) { row in
                if let file = row.node.file { fileRow(file, row.depth) } else { folderRow(row.node, row.depth) }
            }
        }
    }

    private func folderRow(_ node: FileTreeNode, _ depth: Int) -> some View {
        let isClosed = closed.contains(node.id)
        return Button {
            if isClosed { closed.remove(node.id) } else { closed.insert(node.id) }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: isClosed ? "chevron.right" : "chevron.down").font(.system(size: 9, weight: .semibold)).frame(width: 10)
                Image(systemName: "folder")
                Text(node.name).lineLimit(1).truncationMode(.middle)
                Text("\(node.count)").font(.caption).foregroundStyle(.tertiary)
                Spacer(minLength: 0)
            }
            .foregroundStyle(.secondary)
            .modifier(TreeRow(depth: depth))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "\(node.name) klasörü, \(node.count) dosya"))
        .accessibilityValue(isClosed ? "kapalı" : "açık")
    }

    private func fileRow(_ file: ChangedFile, _ depth: Int) -> some View {
        Button { open(file) } label: {
            HStack(spacing: 8) {
                Text(file.change.letter).font(.system(size: 11, weight: .bold, design: .monospaced)).foregroundStyle(file.change.tint).frame(width: 12)
                Text(file.name).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                LineCounts([file]).font(.callout)
            }
            .padding(.leading, 16)
            .modifier(TreeRow(depth: depth, isSelected: selected == file.path))
        }
        .buttonStyle(.plain)
        .help(file.oldPath.map { "\($0) → \(file.path)" } ?? file.path)
        .accessibilityLabel("\(file.change.title), \(file.path)")
    }

    private struct TreeRow: ViewModifier {
        let depth: Int
        var isSelected = false

        func body(content: Content) -> some View {
            content
                .font(.callout)
                .padding(.leading, 12 + CGFloat(depth) * 14)
                .padding(.trailing, 12)
                .frame(height: 25)
                .background(isSelected ? AnyShapeStyle(.tint.opacity(0.22)) : AnyShapeStyle(.clear))
                .contentShape(.rect)
        }
    }
}
