import AppKit
import SwiftUI

/// Bir dosyanın editörü. Sekme değişince de yaşar; imleç, seçim, kaydırma, katlama ve geri alma geçmişi korunur.
@MainActor
final class CodeEditor: NSObject {
    struct Style: Equatable {
        var fontSize: Double
        var wraps: Bool
    }

    let view = CodeEditorView()
    let textView: CodeTextView
    private let storage = NSTextStorage()
    private let layout = NSLayoutManager()
    private let undo = UndoManager()

    private(set) var map = LineMap()
    private var grammar: CodeGrammar?
    private let lineComment: String?
    private let blockComment: [String]?
    /// Her satırın başındaki renklendirme durumu; bilinen kısım baştan başlar.
    private var states: [CodeGrammar.State] = []
    private var colored = IndexSet()

    /// Katlanınca gizlenen metin aralıkları, sıralı ve ayrık.
    private(set) var folds: [NSRange] = []
    var hunks: [LineHunk] = [] { didSet { if hunks != oldValue { view.gutter.needsDisplay = true } } }
    private(set) var matches: [NSRange] = []
    private(set) var currentMatch: Int?
    private var brackets: [Int] = []

    private var style = Style(fontSize: 13, wraps: false)
    var isEditable: Bool { get { textView.isEditable } set { textView.isEditable = newValue } }

    var onEdit: (() -> Void)?
    var onSelection: (() -> Void)?
    var onScroll: (() -> Void)?
    var onHunk: ((LineHunk, NSView, NSRect) -> Void)?
    var onFind: ((NSFindPanelAction) -> Void)?

    static let gutterRule: CGFloat = 0.28

    init(language: CodeLanguage?, isHighlighted: Bool = true) {
        grammar = isHighlighted ? language.flatMap { CodeGrammar.named($0.id) } : nil
        lineComment = language?.lineComment
        blockComment = language?.blockComment
        let container = NSTextContainer(size: NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude))
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        textView = CodeTextView(frame: .zero, textContainer: container)
        super.init()
        // Parçalı düzende satırların yeri tahmini kalır ve satıra gidince üstte boşluk oluşur. 2 MB'lık metnin bütün
        // düzeni yarım saniyenin altında; yalnızca renklendirilmeyen daha büyük dosyalarda parçalı düzen kullanılır.
        layout.allowsNonContiguousLayout = !isHighlighted
        layout.delegate = self
        storage.delegate = self
        textView.editor = self
        textView.delegate = self
        textView.isRichText = false
        textView.importsGraphics = false
        textView.allowsUndo = true
        textView.usesFindPanel = false
        textView.isAutomaticQuoteSubstitutionEnabled = false
        textView.isAutomaticDashSubstitutionEnabled = false
        textView.isAutomaticTextReplacementEnabled = false
        textView.isAutomaticSpellingCorrectionEnabled = false
        textView.isContinuousSpellCheckingEnabled = false
        textView.isGrammarCheckingEnabled = false
        textView.isAutomaticLinkDetectionEnabled = false
        textView.isAutomaticDataDetectionEnabled = false
        textView.smartInsertDeleteEnabled = false
        textView.drawsBackground = false
        textView.textContainerInset = NSSize(width: 2, height: 8)
        textView.minSize = .zero
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.isVerticallyResizable = true
        textView.insertionPointColor = NSColor(Surface.accent)
        textView.setAccessibilityLabel(String(localized: "Dosyanın metni"))
        view.install(self)
        apply(style, force: true)
    }

    // MARK: Metin

    var text: String { storage.string }
    var string: NSString { storage.mutableString }
    var length: Int { storage.length }

    /// Dosyanın ilk okunan içeriği; geri alınamaz.
    func load(_ text: String) {
        storage.setAttributedString(NSAttributedString(string: text, attributes: attributes))
        undo.removeAllActions()
        textView.setSelectedRange(NSRange(location: 0, length: 0))
        refresh()
    }

    /// Metni yalnızca farklı olan yerinden değiştirir; imleç, kaydırma ve katlamalar yerinde kalır.
    /// - undoable: kullanıcının seçtiği bir değişiklik; ⌘Z ile geri alınabilir.
    func replaceAll(with text: String, undoable: Bool) {
        let old = string, new = text as NSString
        var top = 0
        let shared = min(old.length, new.length)
        while top < shared, old.character(at: top) == new.character(at: top) { top += 1 }
        var bottom = 0
        while bottom < shared - top, old.character(at: old.length - 1 - bottom) == new.character(at: new.length - 1 - bottom) { bottom += 1 }
        let range = NSRange(location: top, length: old.length - top - bottom)
        let part = new.substring(with: NSRange(location: top, length: new.length - top - bottom))
        guard range.length > 0 || !part.isEmpty else { return }
        if undoable {
            edit(range, part)
        } else {
            storage.replaceCharacters(in: range, with: NSAttributedString(string: part, attributes: attributes))
            undo.removeAllActions()
            refresh()
        }
    }

    /// Kullanıcı yazmış gibi değiştirir: geri alınır, salt okunursa yapılmaz.
    @discardableResult
    func edit(_ range: NSRange, _ text: String) -> Bool {
        let wasEditable = textView.isEditable
        // Kendi geri alma adımı olsun; yazılan harflerle birleşmesin.
        textView.breakUndoCoalescing()
        guard wasEditable, textView.shouldChangeText(in: range, replacementString: text) else { return false }
        storage.replaceCharacters(in: range, with: NSAttributedString(string: text, attributes: attributes))
        textView.didChangeText()
        textView.breakUndoCoalescing()
        return true
    }

    private var font: NSFont { .monospacedSystemFont(ofSize: style.fontSize, weight: .regular) }
    var gutterFont: NSFont { .monospacedDigitSystemFont(ofSize: max(style.fontSize - 2, 8), weight: .regular) }
    /// Satır aralığı satırın altına eklenir; zeminler yarısı kadar yukarı kaydırılarak yazı ortalanır.
    var leading: CGFloat { (style.fontSize * Self.gutterRule).rounded() }

    private var attributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.tabStops = []
        paragraph.defaultTabInterval = (" " as NSString).size(withAttributes: [.font: font]).width * 4
        return [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: paragraph]
    }

    func apply(_ style: Style, force: Bool = false) {
        guard force || style != self.style else { return }
        let top = topLine
        self.style = style
        let attributes = attributes
        storage.setAttributes(attributes, range: NSRange(location: 0, length: storage.length))
        textView.typingAttributes = attributes
        textView.font = font
        let wide = CGFloat.greatestFiniteMagnitude
        textView.isHorizontallyResizable = !style.wraps
        textView.autoresizingMask = style.wraps ? [.width] : []
        view.scroll.hasHorizontalScroller = !style.wraps
        textView.textContainer?.widthTracksTextView = style.wraps
        textView.textContainer?.size = NSSize(width: style.wraps ? view.scroll.contentSize.width : wide, height: wide)
        if style.wraps { textView.setFrameSize(NSSize(width: view.scroll.contentSize.width, height: textView.frame.height)) }
        refresh()
        if !force { scroll(toLine: top) }
    }

    // MARK: Görünen satırlar

    private var visibleCharacters: NSRange {
        let rect = textView.visibleRect.offsetBy(dx: -textView.textContainerOrigin.x, dy: -textView.textContainerOrigin.y)
        guard let container = textView.textContainer, rect.height > 0 else { return NSRange(location: 0, length: min(length, 4_000)) }
        return layout.characterRange(forGlyphRange: layout.glyphRange(forBoundingRect: rect, in: container), actualGlyphRange: nil)
    }

    var visibleLines: ClosedRange<Int> {
        let range = visibleCharacters
        let first = map.line(at: range.location)
        return first...max(first, map.line(at: NSMaxRange(range)))
    }

    /// Ekranda en üstte duran satır.
    var topLine: Int { map.line(at: visibleCharacters.location) }

    func isHidden(_ line: Int) -> Bool {
        let start = map.starts[line]
        return folds.contains { $0.location < start && start <= NSMaxRange($0) }
    }

    /// Satırın ilk parçasının metin görünümündeki yeri. Kaydırılan uzun satırda yalnızca ilk parça döner.
    func rect(ofLine line: Int) -> NSRect? {
        guard line < map.count else { return nil }
        let start = map.starts[line]
        let origin = textView.textContainerOrigin
        var rect: NSRect
        if start >= length {
            layout.ensureLayout(forCharacterRange: NSRange(location: max(length - 1, 0), length: min(length, 1)))
            rect = layout.extraLineFragmentRect
            if rect.height == 0 { rect.size.height = layout.defaultLineHeight(for: font) }
        } else {
            rect = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: start), effectiveRange: nil)
        }
        rect.origin.y += origin.y - leading / 2
        return rect
    }

    func refresh() {
        color()
        textView.needsDisplay = true
        view.gutter.needsDisplay = true
    }

    // MARK: Renk

    private static let colors: [SyntaxHighlighter.Kind: NSColor] = [
        .keyword: NSColor(Surface.accountColor("pink")), .string: NSColor(Surface.waiting), .type: NSColor(Surface.adaptive(0x7FD6E8, 0x0B6478)),
        .variable: NSColor(Surface.adaptive(0x7FD6E8, 0x0B6478)), .number: NSColor(Surface.accountColor("purple")), .comment: NSColor(Surface.muted),
        .meta: NSColor(Surface.muted), .added: NSColor(Surface.done), .removed: NSColor(Surface.removed),
    ]
    /// Küçültülmüş dosyaların dev satırları renklendirilmez.
    private static let longestLine = 5_000

    private func units(of line: Int) -> [UInt16] {
        let range = map.range(of: line)
        guard range.length <= Self.longestLine else { return [] }
        return [UInt16](unsafeUninitializedCapacity: range.length) { buffer, count in
            if let base = buffer.baseAddress { string.getCharacters(base, range: range) }
            count = range.length
        }
    }

    /// Ekrandaki satırları renklendirir; daha önce renklenenlere dokunmaz.
    func color() {
        guard let grammar else { return }
        if states.isEmpty { states = [grammar.initial] }
        let visible = visibleLines
        let lines = max(visible.lowerBound - 40, 0)...min(visible.upperBound + 40, map.count - 1)
        var ignored: [CodeGrammar.Span] = []
        while states.count <= lines.lowerBound {
            ignored.removeAll(keepingCapacity: true)
            states.append(grammar.scan(units(of: states.count - 1), from: states[states.count - 1], into: &ignored))
        }
        for line in lines where !colored.contains(line) {
            var spans: [CodeGrammar.Span] = []
            let next = grammar.scan(units(of: line), from: states[line], into: &spans)
            if line + 1 == states.count { states.append(next) }
            let range = map.range(of: line)
            layout.removeTemporaryAttribute(.foregroundColor, forCharacterRange: range)
            for span in spans {
                guard let color = Self.colors[span.kind], range.location + span.range.upperBound <= length else { continue }
                layout.addTemporaryAttribute(.foregroundColor, value: color, forCharacterRange: NSRange(location: range.location + span.range.lowerBound, length: span.range.count))
            }
            colored.insert(line)
        }
    }

    /// Düzenlemeden sonra durumları yeniler. Durum eski hâline kavuştuğu satırda durur; aşağısı olduğu gibi kalır.
    private func rescan(from first: Int, oldLast: Int, newLast: Int) {
        guard let grammar, first < states.count else { return }
        colored.shift(startingAt: oldLast + 1, by: newLast - oldLast)
        colored.remove(integersIn: first...max(first, newLast))
        if oldLast + 1 < states.count {
            states.replaceSubrange((first + 1)..<(oldLast + 1), with: Array(repeating: .normal, count: newLast - first))
        } else {
            states.removeSubrange((first + 1)...)
            return
        }
        var spans: [CodeGrammar.Span] = []
        for line in first..<(states.count - 1) {
            spans.removeAll(keepingCapacity: true)
            let next = grammar.scan(units(of: line), from: states[line], into: &spans)
            if line >= newLast, states[line + 1] == next { return }
            states[line + 1] = next
            colored.remove(line + 1)
            if line > newLast + 2_000 {
                states.removeSubrange((line + 2)...)
                colored.remove(integersIn: (line + 1)...max(line + 1, map.count))
                return
            }
        }
    }

    fileprivate func storageChanged(_ edited: NSRange, delta: Int) {
        let oldEnd = NSMaxRange(edited) - delta
        let first = map.line(at: edited.location), oldLast = map.line(at: oldEnd)
        map.edit(edited, delta: delta, in: string)
        rescan(from: first, oldLast: oldLast, newLast: map.line(at: NSMaxRange(edited)))
        // Düzenlemenin değdiği katlama açılır, sonrakiler kayar.
        folds = folds.compactMap { fold in
            if NSMaxRange(fold) < edited.location { return fold }
            if fold.location > oldEnd { return NSRange(location: fold.location + delta, length: fold.length) }
            return nil
        }
        matches = []
        currentMatch = nil
        onEdit?()
    }

    // MARK: Katlama

    func isFolded(_ line: Int) -> Bool {
        let end = NSMaxRange(map.range(of: line))
        return folds.contains { $0.location == end }
    }

    func isFoldable(_ line: Int) -> Bool { isFolded(line) || CodeFolding.isFoldable(line, in: map, string) }

    func toggleFold(_ line: Int) {
        let end = NSMaxRange(map.range(of: line))
        if let index = folds.firstIndex(where: { $0.location == end }) {
            let fold = folds.remove(at: index)
            relayout(fold)
        } else if let range = foldRange(line) {
            // İçteki katlamalar dıştakinin içinde kaybolur.
            folds = (folds.filter { NSIntersectionRange($0, range).length == 0 } + [range]).sorted { $0.location < $1.location }
            relayout(range)
            let caret = textView.selectedRange()
            if NSLocationInRange(caret.location, range), caret.location > range.location { textView.setSelectedRange(NSRange(location: range.location, length: 0)) }
        }
    }

    private func foldRange(_ line: Int) -> NSRange? {
        guard let region = CodeFolding.region(from: line, in: map, string) else { return nil }
        let start = NSMaxRange(map.range(of: line))
        return NSRange(location: start, length: NSMaxRange(map.range(of: region.upperBound)) - start)
    }

    func foldAll() {
        let old = folds
        folds = []
        var line = 0
        while line < map.count {
            if let range = foldRange(line) {
                folds.append(range)
                line = map.line(at: NSMaxRange(range)) + 1
            } else {
                line += 1
            }
        }
        for range in old + folds { relayout(range) }
    }

    func unfoldAll() {
        let old = folds
        folds = []
        for range in old { relayout(range) }
    }

    /// Konumu gizleyen katlamaları açar.
    private func reveal(_ location: Int) {
        for fold in folds where fold.location < location && location < NSMaxRange(fold) {
            folds.removeAll { $0 == fold }
            relayout(fold)
        }
    }

    private func relayout(_ range: NSRange) {
        guard NSMaxRange(range) <= length else { return }
        let lines = string.lineRange(for: range)
        layout.invalidateGlyphs(forCharacterRange: lines, changeInLength: 0, actualCharacterRange: nil)
        layout.invalidateLayout(forCharacterRange: lines, actualCharacterRange: nil)
        refresh()
    }

    // MARK: Konum

    /// Satır ve sütun, 1'den başlar.
    var position: (line: Int, column: Int) {
        let caret = min(textView.selectedRange().location, length)
        let line = map.line(at: caret)
        return (line + 1, caret - map.starts[line] + 1)
    }

    var selection: NSRange { textView.selectedRange() }

    /// Seçili satırlar, 1'den başlar. Satır başında biten seçim o satırı saymaz.
    var selectedLines: ClosedRange<Int> {
        let range = selection
        let first = map.line(at: range.location)
        var last = map.line(at: NSMaxRange(range))
        if last > first, map.starts[last] == NSMaxRange(range) { last -= 1 }
        return (first + 1)...(last + 1)
    }

    /// Seçimin son satırının altı, `view` koordinatlarında; yüzen düğme için.
    var selectionAnchor: CGPoint? {
        guard selection.length > 0, let rect = rect(ofLine: selectedLines.upperBound - 1) else { return nil }
        let point = view.convert(NSPoint(x: 0, y: rect.maxY), from: textView)
        return point.y > 20 && point.y < view.bounds.height + 20 ? CGPoint(x: view.gutter.frame.width + 8, y: point.y) : nil
    }

    /// - line: 1'den başlar. - end: seçilecek son satır.
    func go(toLine line: Int, end: Int? = nil) {
        let first = min(max(line, 1), map.count) - 1, last = min(max(end ?? line, line), map.count) - 1
        let start = map.starts[first]
        reveal(start)
        textView.setSelectedRange(NSRange(location: start, length: end == nil ? 0 : NSMaxRange(map.range(of: max(first, last))) - start))
        center(start)
    }

    func select(_ range: NSRange) {
        guard NSMaxRange(range) <= length else { return }
        reveal(range.location)
        textView.setSelectedRange(range)
        center(range.location, onlyIfHidden: true)
    }

    private func center(_ location: Int, onlyIfHidden: Bool = false) {
        guard let rect = rect(ofLine: map.line(at: location)) else { return }
        let visible = view.scroll.contentView.bounds
        if onlyIfHidden, rect.minY > visible.minY + 10, rect.maxY < visible.maxY - 30 {
            textView.scrollRangeToVisible(NSRange(location: location, length: 0))
            return
        }
        scroll(to: rect.midY - visible.height / 3)
        textView.scrollRangeToVisible(NSRange(location: location, length: 0))
    }

    func scroll(toLine line: Int) {
        guard let rect = rect(ofLine: min(line, map.count - 1)) else { return }
        scroll(to: rect.minY - (line == 0 ? textView.textContainerOrigin.y : 0))
    }

    private func scroll(to y: CGFloat) {
        let clip = view.scroll.contentView
        let limit = max(textView.frame.height - clip.bounds.height, 0)
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: min(max(y, 0), limit)))
        view.scroll.reflectScrolledClipView(clip)
    }

    func focus() {
        DispatchQueue.main.async { [textView] in textView.window?.makeFirstResponder(textView) }
    }

    var isFocused: Bool { textView.window?.firstResponder === textView }

    // MARK: Bul

    func show(_ matches: [NSRange], current: Int?) {
        self.matches = matches
        currentMatch = current
        if let current, matches.indices.contains(current) { select(matches[current]) }
        textView.needsDisplay = true
    }

    /// Eşleşmeleri imleci oynatmadan işaretler.
    func mark(_ matches: [NSRange], current: Int?) {
        self.matches = matches
        currentMatch = current
        textView.needsDisplay = true
    }

    // MARK: Yazma

    /// Dosyanın kullandığı girinti: ilk girintili satırlardan bulunur.
    var indentUnit: String {
        var smallest = 0
        for line in 0..<min(map.count, 300) {
            let range = map.range(of: line)
            guard range.length > 1 else { continue }
            let first = string.character(at: range.location)
            if first == 9 { return "\t" }
            guard first == 32, let width = CodeFolding.indent(of: line, in: map, string), width >= 2 else { continue }
            smallest = smallest == 0 ? width : min(smallest, width)
        }
        return String(repeating: " ", count: smallest == 0 || smallest > 8 ? 4 : smallest)
    }

    func insertNewline() {
        let caret = selection
        let line = map.range(of: map.line(at: caret.location))
        let before = string.substring(with: NSRange(location: line.location, length: caret.location - line.location))
        let indent = String(before.prefix { $0 == " " || $0 == "\t" })
        let last = before.last { $0 != " " && $0 != "\t" }
        let opens = last.map { "{([".contains($0) } == true || last == ":" && lineComment == "#"
        let after = NSMaxRange(caret) < length ? string.character(at: NSMaxRange(caret)) : 0
        // `{|}`: kapanış kendi satırına iner.
        if opens, let last, let close = ["{": 125, "(": 41, "[": 93][String(last)], after == close {
            let head = "\n" + indent + indentUnit
            textView.insertText(head + "\n" + indent, replacementRange: caret)
            textView.setSelectedRange(NSRange(location: caret.location + (head as NSString).length, length: 0))
        } else {
            textView.insertText("\n" + indent + (opens ? indentUnit : ""), replacementRange: caret)
        }
    }

    func insertTab() {
        if selection.length > 0, selectedLines.count > 1 { return shift(right: true) }
        textView.insertText(indentUnit == "\t" ? "\t" : String(repeating: " ", count: indentUnit.count - (position.column - 1) % indentUnit.count), replacementRange: selection)
    }

    func shift(right: Bool) {
        let unit = indentUnit
        changeLines { lines in
            lines.map { line in
                if right { return line.isEmpty ? line : unit + line }
                if line.hasPrefix("\t") { return String(line.dropFirst()) }
                return String(line.dropFirst(min(line.prefix { $0 == " " }.count, unit == "\t" ? 4 : unit.count)))
            }
        }
    }

    func toggleComment() {
        guard let mark = lineComment else {
            if let blockComment, blockComment.count == 2 { toggleBlock(blockComment[0], blockComment[1]) }
            return
        }
        changeLines { lines in
            let filled = lines.filter { !$0.allSatisfy(\.isWhitespace) }
            guard !filled.isEmpty else { return lines }
            func body(_ line: String) -> Substring { line.drop { $0 == " " || $0 == "\t" } }
            if filled.allSatisfy({ body($0).hasPrefix(mark) }) {
                return lines.map { line in
                    let rest = body(line)
                    guard rest.hasPrefix(mark) else { return line }
                    let kept = rest.dropFirst(mark.count)
                    return String(line.prefix(line.count - rest.count)) + (kept.hasPrefix(" ") ? kept.dropFirst() : kept)
                }
            }
            // İşaret en sığ girintiye konur; blok hizalı kalır.
            let depth = filled.map { $0.count - body($0).count }.min() ?? 0
            return lines.map { $0.allSatisfy(\.isWhitespace) ? $0 : String($0.prefix(depth)) + mark + " " + $0.dropFirst(depth) }
        }
    }

    private func toggleBlock(_ open: String, _ close: String) {
        changeLines { lines in
            let text = lines.joined(separator: "\n")
            let body = text.trimmingCharacters(in: .whitespaces)
            let indent = text.prefix { $0 == " " || $0 == "\t" }
            guard !body.isEmpty else { return lines }
            if body.hasPrefix(open), body.hasSuffix(close), body.count >= open.count + close.count {
                return [indent + body.dropFirst(open.count).dropLast(close.count).trimmingCharacters(in: .whitespaces)]
            }
            return [indent + open + " " + body + " " + close]
        }
    }

    /// Seçili satırları tek bir geri alma adımında değiştirir ve seçili bırakır.
    private func changeLines(_ change: ([String]) -> [String]) {
        let lines = selectedLines, caret = selection
        let start = map.starts[lines.lowerBound - 1], end = NSMaxRange(map.range(of: lines.upperBound - 1))
        let range = NSRange(location: start, length: end - start)
        let old = string.substring(with: range)
        let new = change(old.components(separatedBy: "\n")).joined(separator: "\n")
        guard new != old, edit(range, new) else { return }
        let length = (new as NSString).length
        if caret.length > 0 {
            textView.setSelectedRange(NSRange(location: start, length: length))
        } else {
            textView.setSelectedRange(NSRange(location: min(max(caret.location + length - range.length, start), start + length), length: 0))
        }
    }

    /// Bölümü son commit'teki hâline döndürür; ⌘Z ile geri alınır.
    func revert(_ hunk: LineHunk, to old: [String]) {
        guard hunk.new.upperBound <= map.count else { return }
        let text = old.joined(separator: "\n")
        if hunk.new.isEmpty {
            // Silinen satırlar bulundukları yere geri yazılır.
            if hunk.new.lowerBound < map.count {
                edit(NSRange(location: map.starts[hunk.new.lowerBound], length: 0), text + "\n")
            } else {
                edit(NSRange(location: length, length: 0), "\n" + text)
            }
            return
        }
        var start = map.starts[hunk.new.lowerBound], end = NSMaxRange(map.range(of: hunk.new.upperBound - 1))
        if old.isEmpty {
            // Eklenen satırlar satır sonuyla birlikte kalkar.
            if end < length { end += 1 } else if start > 0 { start -= 1 }
        }
        edit(NSRange(location: start, length: end - start), text)
    }

    // MARK: Çizim

    fileprivate func selectionChanged() {
        let caret = selection
        if caret.length == 0 { reveal(caret.location) }
        brackets = caret.length == 0 ? matchingBrackets(at: caret.location) : []
        textView.needsDisplay = true
        view.gutter.needsDisplay = true
        onSelection?()
    }

    private static let pairs: [unichar: (other: unichar, forward: Bool)] = [40: (41, true), 91: (93, true), 123: (125, true), 41: (40, false), 93: (91, false), 125: (123, false)]

    private func matchingBrackets(at caret: Int) -> [Int] {
        for index in [caret, caret - 1] where index >= 0 && index < length {
            let unit = string.character(at: index)
            guard let pair = Self.pairs[unit] else { continue }
            var depth = 0, position = index
            for _ in 0..<20_000 {
                guard position >= 0, position < length else { break }
                let current = string.character(at: position)
                if current == unit { depth += 1 } else if current == pair.other { depth -= 1 }
                if depth == 0 { return [index, position] }
                position += pair.forward ? 1 : -1
            }
        }
        return []
    }

    fileprivate func drawBackground(in dirty: NSRect) {
        if selection.length == 0, isEditable || isFocused, let rect = rect(ofLine: position.line - 1) {
            NSColor.labelColor.withAlphaComponent(0.055).setFill()
            var full = rect
            // Kaydırılmış uzun satırın bütün parçaları.
            let characters = map.range(of: position.line - 1)
            if style.wraps, characters.length > 0 {
                let glyphs = layout.glyphRange(forCharacterRange: characters, actualCharacterRange: nil)
                if let container = textView.textContainer { full.size.height = max(layout.boundingRect(forGlyphRange: glyphs, in: container).height, rect.height) }
            }
            NSRect(x: dirty.minX, y: full.minY, width: dirty.width, height: full.height).fill()
        }
        for index in brackets { fill(NSRange(location: index, length: 1), NSColor(Surface.accent).withAlphaComponent(0.28)) }
        if !matches.isEmpty {
            let visible = visibleCharacters
            var index = matches.partitioningIndex { NSMaxRange($0) >= visible.location }
            while index < matches.count, matches[index].location <= NSMaxRange(visible) {
                fill(matches[index], NSColor(Surface.waiting).withAlphaComponent(index == currentMatch ? 0.6 : 0.28))
                index += 1
            }
        }
        for fold in folds { drawFoldMark(fold) }
    }

    private func fill(_ range: NSRange, _ color: NSColor) {
        guard let container = textView.textContainer, NSMaxRange(range) <= length else { return }
        let origin = textView.textContainerOrigin
        color.setFill()
        layout.enumerateEnclosingRects(forGlyphRange: layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil),
                                       withinSelectedGlyphRange: NSRange(location: NSNotFound, length: 0), in: container) { rect, _ in
            MainActor.assumeIsolated {
                NSBezierPath(roundedRect: rect.offsetBy(dx: origin.x, dy: origin.y - self.leading / 2).insetBy(dx: -1, dy: 1), xRadius: 3, yRadius: 3).fill()
            }
        }
    }

    /// Katlanan bölümün yerinde duran "⋯" işareti.
    private func drawFoldMark(_ fold: NSRange) {
        let line = map.line(at: fold.location)
        guard !isHidden(line), let rect = rect(ofLine: line), rect.intersects(textView.visibleRect) else { return }
        let x = markX(of: fold)
        let box = NSRect(x: x, y: rect.midY - 7, width: 22, height: 14)
        NSColor.labelColor.withAlphaComponent(0.12).setFill()
        NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4).fill()
        let mark = NSAttributedString(string: "•••", attributes: [.font: NSFont.systemFont(ofSize: 7), .foregroundColor: NSColor.secondaryLabelColor])
        mark.draw(at: NSPoint(x: box.midX - mark.size().width / 2, y: box.midY - mark.size().height / 2))
    }

    private func markX(of fold: NSRange) -> CGFloat {
        guard let container = textView.textContainer, fold.location > 0 else { return 0 }
        let glyph = layout.glyphRange(forCharacterRange: NSRange(location: fold.location - 1, length: 1), actualCharacterRange: nil)
        return layout.boundingRect(forGlyphRange: glyph, in: container).maxX + textView.textContainerOrigin.x + 6
    }

    /// Katlama işaretine tıklandıysa açar.
    fileprivate func openFold(at point: NSPoint) -> Bool {
        for fold in folds {
            let line = map.line(at: fold.location)
            guard !isHidden(line), let rect = rect(ofLine: line), rect.minY...rect.maxY ~= point.y, markX(of: fold)...(markX(of: fold) + 24) ~= point.x else { continue }
            toggleFold(line)
            return true
        }
        return false
    }
}

private extension Array {
    /// Koşulu ilk sağlayan öğenin yeri; dizi koşula göre bölünmüş olmalı.
    func partitioningIndex(where belongs: (Element) -> Bool) -> Int {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            if belongs(self[middle]) { high = middle } else { low = middle + 1 }
        }
        return low
    }
}

extension CodeEditor: NSTextStorageDelegate {
    nonisolated func textStorage(_ textStorage: NSTextStorage, didProcessEditing editedMask: NSTextStorageEditActions, range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        MainActor.assumeIsolated { storageChanged(editedRange, delta: delta) }
    }
}

extension CodeEditor: NSLayoutManagerDelegate {
    nonisolated func layoutManager(_ layoutManager: NSLayoutManager, lineSpacingAfterGlyphAt glyphIndex: Int, withProposedLineFragmentRect rect: NSRect) -> CGFloat {
        MainActor.assumeIsolated { leading }
    }

    /// Katlanan karakterlere çizilmeyen ve yer kaplamayan işaret üretilir; metnin kendisi değişmez.
    nonisolated func layoutManager(_ layoutManager: NSLayoutManager, shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>, properties props: UnsafePointer<NSLayoutManager.GlyphProperty>,
                                   characterIndexes: UnsafePointer<Int>, font: NSFont, forGlyphRange glyphRange: NSRange) -> Int {
        let folds = MainActor.assumeIsolated { self.folds }
        let first = characterIndexes[0], last = characterIndexes[glyphRange.length - 1]
        let hidden = folds.filter { $0.location <= last && NSMaxRange($0) > first }
        guard !hidden.isEmpty else { return 0 }
        var properties = Array(UnsafeBufferPointer(start: props, count: glyphRange.length))
        for index in properties.indices where hidden.contains(where: { NSLocationInRange(characterIndexes[index], $0) }) { properties[index] = .null }
        layoutManager.setGlyphs(glyphs, properties: properties, characterIndexes: characterIndexes, font: font, forGlyphRange: glyphRange)
        return glyphRange.length
    }
}

extension CodeEditor: NSTextViewDelegate {
    func undoManager(for view: NSTextView) -> UndoManager? { undo }
    func textDidChange(_ notification: Notification) { refresh() }
    func textViewDidChangeSelection(_ notification: Notification) { selectionChanged() }

    func textView(_ textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        guard isEditable else { return false }
        switch selector {
        case #selector(NSResponder.insertNewline(_:)): insertNewline()
        case #selector(NSResponder.insertTab(_:)): insertTab()
        case #selector(NSResponder.insertBacktab(_:)): shift(right: false)
        default: return false
        }
        return true
    }
}

/// Zemini (geçerli satır, eşleşmeler, parantezler) kendi çizen metin görünümü.
final class CodeTextView: NSTextView {
    weak var editor: CodeEditor?

    override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        editor?.drawBackground(in: rect)
    }

    /// ⌘F, ⌘G ve ⇧⌘G menüden ilk yanıtlayıcıya gelir.
    override func performFindPanelAction(_ sender: Any?) {
        guard let tag = (sender as? NSMenuItem)?.tag, let action = NSFindPanelAction(rawValue: UInt(tag)) else { return }
        editor?.onFind?(action)
    }

    /// Windows satır sonlu metin dosyanın kendi satır sonuna uyar.
    override func paste(_ sender: Any?) {
        guard let text = NSPasteboard.general.string(forType: .string), text.utf8.contains(13) else { return super.paste(sender) }
        let plain = text.replacingOccurrences(of: "\r\n", with: "\n", options: .literal).replacingOccurrences(of: "\r", with: "\n", options: .literal)
        insertText(plain, replacementRange: selectedRange())
    }

    override func mouseDown(with event: NSEvent) {
        if editor?.openFold(at: convert(event.locationInWindow, from: nil)) == true { return }
        super.mouseDown(with: event)
    }

    override func becomeFirstResponder() -> Bool {
        needsDisplay = true
        return super.becomeFirstResponder()
    }
}

/// Satır numaraları ile metnin yan yana durduğu görünüm.
final class CodeEditorView: NSView {
    let scroll = NSScrollView()
    let gutter = CodeGutter()
    private weak var editor: CodeEditor?

    override var isFlipped: Bool { true }

    func install(_ editor: CodeEditor) {
        self.editor = editor
        gutter.editor = editor
        scroll.documentView = editor.textView
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.contentView.postsBoundsChangedNotifications = true
        addSubview(scroll)
        addSubview(gutter)
        clipsToBounds = true
        NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
    }

    @objc private func scrolled() {
        editor?.color()
        gutter.needsDisplay = true
        editor?.onScroll?()
    }

    override func layout() {
        super.layout()
        let width = gutter.idealWidth
        gutter.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        scroll.frame = NSRect(x: width, y: 0, width: max(bounds.width - width, 0), height: bounds.height)
        editor?.color()
    }
}

/// Satır numaraları, değişen satır işaretleri ve katlama okları.
final class CodeGutter: NSView {
    weak var editor: CodeEditor?
    private var digits = 0

    override var isFlipped: Bool { true }

    var idealWidth: CGFloat {
        guard let editor else { return 40 }
        digits = max(String(editor.map.count).count, 2)
        return ceil(("0" as NSString).size(withAttributes: [.font: editor.gutterFont]).width * CGFloat(digits)) + 32
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let editor else { return }
        if max(String(editor.map.count).count, 2) != digits { DispatchQueue.main.async { [weak self] in self?.superview?.needsLayout = true } }
        let current = editor.position.line - 1
        let lines = editor.visibleLines
        let origin = convert(NSPoint.zero, from: editor.textView).y
        for line in lines where !editor.isHidden(line) {
            guard let rect = editor.rect(ofLine: line)?.offsetBy(dx: 0, dy: origin), rect.maxY >= dirtyRect.minY, rect.minY <= dirtyRect.maxY else { continue }
            let label = NSAttributedString(string: "\(line + 1)", attributes: [
                .font: editor.gutterFont, .foregroundColor: line == current ? NSColor.labelColor : NSColor(Surface.muted).withAlphaComponent(0.75)])
            let size = label.size()
            label.draw(at: NSPoint(x: bounds.width - 22 - size.width, y: rect.midY - size.height / 2))
            if editor.isFoldable(line) { drawArrow(at: NSPoint(x: bounds.width - 11, y: rect.midY), isFolded: editor.isFolded(line)) }
        }
        for hunk in editor.hunks {
            if hunk.kind == .removed {
                guard lines.contains(min(hunk.new.lowerBound, editor.map.count - 1)), let rect = editor.rect(ofLine: min(hunk.new.lowerBound, editor.map.count - 1))?.offsetBy(dx: 0, dy: origin) else { continue }
                let y = hunk.new.lowerBound < editor.map.count ? rect.minY : rect.maxY
                let mark = NSBezierPath()
                mark.move(to: NSPoint(x: 0, y: y - 5))
                mark.line(to: NSPoint(x: 7, y: y))
                mark.line(to: NSPoint(x: 0, y: y + 5))
                NSColor(Surface.removed).setFill()
                mark.fill()
            } else {
                let shown = hunk.new.clamped(to: lines.lowerBound..<(lines.upperBound + 1))
                guard !shown.isEmpty, let top = editor.rect(ofLine: shown.lowerBound), let bottom = editor.rect(ofLine: shown.upperBound - 1) else { continue }
                NSColor(hunk.kind == .added ? Surface.done : Surface.working).setFill()
                NSRect(x: 0, y: top.minY + origin, width: 3, height: max(bottom.maxY - top.minY, 3)).fill()
            }
        }
    }

    private func drawArrow(at center: NSPoint, isFolded: Bool) {
        let path = NSBezierPath()
        if isFolded {
            path.move(to: NSPoint(x: center.x - 1.5, y: center.y - 3.5))
            path.line(to: NSPoint(x: center.x + 2, y: center.y))
            path.line(to: NSPoint(x: center.x - 1.5, y: center.y + 3.5))
        } else {
            path.move(to: NSPoint(x: center.x - 3.5, y: center.y - 1.5))
            path.line(to: NSPoint(x: center.x, y: center.y + 2))
            path.line(to: NSPoint(x: center.x + 3.5, y: center.y - 1.5))
        }
        path.lineWidth = 1.2
        path.lineCapStyle = .round
        (isFolded ? NSColor.labelColor : NSColor(Surface.muted)).setStroke()
        path.stroke()
    }

    override func mouseDown(with event: NSEvent) {
        guard let editor else { return }
        let point = convert(event.locationInWindow, from: nil)
        let origin = convert(NSPoint.zero, from: editor.textView).y
        guard let line = editor.visibleLines.first(where: { line in
            guard !editor.isHidden(line), let rect = editor.rect(ofLine: line)?.offsetBy(dx: 0, dy: origin) else { return false }
            return rect.minY...rect.maxY ~= point.y
        }) else { return }
        if point.x > bounds.width - 20, editor.isFoldable(line) {
            editor.toggleFold(line)
        } else if point.x < 12, let hunk = editor.hunks.first(where: { $0.new.contains(line) || $0.new.isEmpty && ($0.new.lowerBound == line || $0.new.lowerBound == line + 1) }) {
            editor.onHunk?(hunk, self, NSRect(x: 0, y: point.y - 8, width: 10, height: 16))
        } else {
            editor.select(NSUnionRange(editor.map.range(of: line), NSRange(location: editor.map.starts[line], length: 0)))
            editor.focus()
        }
    }
}

/// Editörü SwiftUI içinde gösterir; dosya değişince görünüm yenisiyle değişir, eskisi belgesinde yaşar.
struct CodeEditorHost: NSViewRepresentable {
    let editor: CodeEditor
    let style: CodeEditor.Style

    func makeNSView(context: Context) -> NSView {
        let host = NSView()
        host.clipsToBounds = true
        return host
    }

    func updateNSView(_ host: NSView, context: Context) {
        editor.apply(style)
        guard editor.view.superview !== host else { return }
        host.subviews.forEach { $0.removeFromSuperview() }
        editor.view.frame = host.bounds
        editor.view.autoresizingMask = [.width, .height]
        host.addSubview(editor.view)
        editor.refresh()
    }
}
