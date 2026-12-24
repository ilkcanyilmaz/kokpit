import Foundation

/// Kodu satır satır renklendirir. Her satır bir önceki satırdan kalan durumla (açık yorum, çok satırlı metin, açık etiket)
/// başlar; böylece editör yalnızca değişen satırdan sonrasını yeniden okur. Tam bir ayrıştırıcı değildir.
struct CodeGrammar: Sendable {
    typealias Kind = SyntaxHighlighter.Kind

    struct Span: Equatable, Sendable {
        /// Satır içindeki UTF-16 aralığı.
        var range: Range<Int>
        var kind: Kind
    }

    indirect enum State: Hashable, Sendable {
        case normal
        case comment(depth: Int)
        case quote(Int)
        /// Etiketin içi; kapanınca içeriği başka dilde okunacaksa (script, style) o dil.
        case tag(embeds: String?)
        case tagQuote(UInt16, embeds: String?)
        /// Başka dilde bir bölüm. `end`: bölümü bitiren satır başı ya da etiket.
        case embedded(language: String, end: String, State)
        /// Markdown'un başındaki YAML bölümü henüz başlayabilir.
        case start
    }

    private struct Quote: Sendable {
        var open: [UInt16]
        var close: [UInt16]
        var isMultiline = false
        var escapes = true

        init(_ open: String, _ close: String? = nil, multiline: Bool = false, escapes: Bool = true) {
            self.open = Array(open.utf16)
            self.close = Array((close ?? open).utf16)
            isMultiline = multiline
            self.escapes = escapes
        }
    }

    private enum Style { case code, stylesheet, markup, markdown, diff }

    private var style = Style.code
    private var keywords: Set<String> = []
    private var lineComments: [[UInt16]] = []
    private var blockComment: (open: [UInt16], close: [UInt16])?
    private var nestsComments = false
    private var quotes: [Quote] = []
    private var capitalTypes = true
    private var ignoresCase = false
    private var dollarVariables = false
    private var atWords = false
    private var hashDirectives = false
    private var tags = false
    /// Anahtarı değerden ayıran işaret (JSON, YAML, TOML).
    private var keySeparators: [UInt16] = []
    private var quotedKeys = false
    private var dashWords = false
    /// `<<EOF … EOF` metni; içindeki tırnaklar sonraki satırları boyamasın.
    private var heredocs = false

    private init(_ change: (inout CodeGrammar) -> Void) { change(&self) }

    private static func code(_ keywords: String, comments: [String] = ["//"], block: (String, String)? = ("/*", "*/"), quotes: [Quote] = [Quote("\""), Quote("'")],
                             _ change: (inout CodeGrammar) -> Void = { _ in }) -> CodeGrammar {
        CodeGrammar {
            $0.keywords = Set(keywords.split(separator: " ").map(String.init))
            $0.lineComments = comments.map { Array($0.utf16) }
            $0.blockComment = block.map { (Array($0.0.utf16), Array($0.1.utf16)) }
            // Uzun açılış önce denenir: `"""`, `"`ten önce gelir.
            $0.quotes = quotes.sorted { $0.open.count > $1.open.count }
            change(&$0)
        }
    }

    private static let script = "abstract any as async await boolean break case catch class const continue debugger declare default delete do else enum export extends false finally for from function get if implements import in infer instanceof interface is keyof let namespace never new null number of override package private protected public readonly return satisfies set static string super switch symbol this throw true try type typeof undefined unknown var void while with yield"
    private static let cWords = "auto bool break case char const continue default do double else enum extern false float for goto if inline int long nullptr NULL register restrict return short signed sizeof static struct switch true typedef union unsigned void volatile while"
    private static let javaWords = "abstract assert boolean break byte case catch char class const continue default do double else enum exports extends false final finally float for if implements import instanceof int interface long module native new null package permits private protected public record requires return sealed short static strictfp super switch synchronized this throw throws transient true try var void volatile while yield"

    private static let grammars: [String: CodeGrammar] = {
        let backtick = Quote("`", multiline: true)
        let triple = Quote("\"\"\"", multiline: true), tripleSingle = Quote("'''", multiline: true)
        let hash = ["#"]
        var table: [String: CodeGrammar] = [:]
        table["swift"] = code("actor any as associatedtype async await borrowing break case catch class consume consuming continue convenience default defer deinit didSet do dynamic else enum extension fallthrough false fileprivate final for func get guard if import in indirect infix init inout internal is isolated lazy let mutating nil nonisolated open operator optional override package postfix precedencegroup prefix private protocol public repeat required rethrows return self Self sending set some static struct subscript super switch throw throws true try typealias unowned var weak where while willSet",
                              quotes: [Quote("#\"\"\"", "\"\"\"#", multiline: true, escapes: false), triple, Quote("#\"", "\"#", escapes: false), Quote("\"")]) {
            $0.nestsComments = true; $0.atWords = true; $0.hashDirectives = true
        }
        for id in ["js", "ts", "jsx", "tsx"] {
            table[id] = code(script, quotes: [Quote("\""), Quote("'"), backtick]) { $0.atWords = true; $0.tags = id.hasSuffix("x") }
        }
        table["kotlin"] = code("abstract actual annotation as break by catch class companion const constructor continue crossinline data do else enum expect external false final finally for fun get if import in infix init inline inner interface internal is it lateinit noinline null object open operator out override package private protected public reified return sealed set super suspend tailrec this throw true try typealias val value var vararg when where while", quotes: [triple, Quote("\""), Quote("'")]) {
            $0.nestsComments = true; $0.atWords = true
        }
        table["java"] = code(javaWords, quotes: [triple, Quote("\""), Quote("'")]) { $0.atWords = true }
        table["groovy"] = code(javaWords + " def in as trait it", quotes: [triple, tripleSingle, Quote("\""), Quote("'")]) { $0.atWords = true }
        table["scala"] = code("abstract case catch class def do else enum export extends false final finally for given if implicit import lazy match new null object override package private protected return sealed super then this throw trait true try type using val var while with yield", quotes: [triple, Quote("\""), Quote("'")]) { $0.atWords = true }
        table["dart"] = code("abstract as assert async await base break case catch class const continue covariant default deferred do dynamic else enum export extends extension external factory false final finally for get hide if implements import in interface is late library mixin new null on operator part required rethrow return sealed set show static super switch sync this throw true try typedef var void when while with yield int double bool num", quotes: [triple, tripleSingle, Quote("\""), Quote("'")]) { $0.atWords = true }
        table["go"] = code("any bool break byte case chan complex64 complex128 const continue default defer else error fallthrough false float32 float64 for func go goto if import int int8 int16 int32 int64 interface iota map nil package range return rune select string struct switch true type uint uint8 uint16 uint32 uint64 uintptr var", quotes: [Quote("\""), Quote("'"), Quote("`", multiline: true, escapes: false)])
        // Tek tırnak Rust'ta yaşam süresidir ('a); metin sayılmaz.
        table["rust"] = code("as async await bool break char const continue crate dyn else enum extern f32 f64 false fn for i8 i16 i32 i64 i128 if impl in isize let loop macro match mod move mut pub ref return self Self static str struct super trait true type u8 u16 u32 u64 u128 union unsafe use usize where while", quotes: [Quote("r#\"", "\"#", multiline: true, escapes: false), Quote("\"", multiline: true)]) { $0.nestsComments = true }
        table["zig"] = code("align and anyerror anytype asm async await bool break catch comptime const continue defer else enum errdefer error export extern false fn for if inline noalias null or orelse packed pub resume return struct suspend switch test threadlocal true try undefined union unreachable usize usingnamespace var void volatile while", block: nil) { $0.atWords = true }
        table["c"] = code(cWords) { $0.hashDirectives = true }
        table["cpp"] = code(cWords + " alignas alignof and catch class concept consteval constexpr constinit co_await co_return co_yield decltype delete explicit export final friend mutable namespace new noexcept not operator or override private protected public requires static_assert template this thread_local throw try typeid typename using virtual wchar_t") { $0.hashDirectives = true }
        table["objc"] = code(cWords + " BOOL YES NO nil Nil id self super instancetype SEL IBOutlet IBAction nonatomic strong weak copy assign readonly nullable nonnull") { $0.hashDirectives = true; $0.atWords = true }
        table["cs"] = code("abstract as async await base bool break byte case catch char checked class const continue decimal default delegate do double dynamic else enum event explicit extern false finally fixed float for foreach get global goto if implicit in init int interface internal is lock long namespace new null object operator out override params partial private protected public readonly record ref required return sbyte sealed set short sizeof stackalloc static string struct switch this throw true try typeof uint ulong unchecked unsafe ushort using value var virtual void volatile when where while with yield", quotes: [triple, Quote("@\"", "\"", multiline: true, escapes: false), Quote("\""), Quote("'")]) { $0.hashDirectives = true }
        table["php"] = code("abstract and array as break callable case catch class clone const continue declare default do echo else elseif empty enum extends false final finally fn for foreach function global if implements include include_once instanceof insteadof interface isset list match namespace new null or print private protected public readonly require require_once return self static switch throw trait true try unset use var while yield int string bool float void mixed", comments: ["//", "#"]) { $0.dollarVariables = true }
        table["solidity"] = code("abstract address as assembly bool break bytes bytes32 calldata case catch constant constructor continue contract delete do else emit enum error event external fallback false for from function if immutable import indexed inherit int int256 interface internal is let library mapping memory modifier new override payable pragma private public pure receive return returns revert storage string struct super switch this true try type uint uint8 uint256 unchecked using var view virtual while")
        table["proto"] = code("bool bytes double enum extend extensions false fixed32 fixed64 float import int32 int64 map message oneof option optional package public repeated required reserved returns rpc service sint32 sint64 stream string syntax to true uint32 uint64")
        table["graphql"] = code("directive enum extend false fragment implements input interface mutation null on query scalar schema subscription true type union", comments: hash, block: nil, quotes: [triple, Quote("\"")]) { $0.atWords = true; $0.dollarVariables = true }
        table["python"] = code("False None True and as assert async await break case class continue def del elif else except finally for from global if import in is lambda match nonlocal not or pass raise return self try type while with yield", comments: hash, block: nil, quotes: [triple, tripleSingle, Quote("\""), Quote("'")]) { $0.atWords = true }
        table["ruby"] = code("BEGIN END alias and begin break case class def defined? do else elsif end ensure extend false for if in include loop module next nil not or prepend private protected public puts raise redo require require_relative rescue retry return self super then true undef unless until when while yield", comments: hash, block: nil) { $0.atWords = true; $0.heredocs = true }
        table["perl"] = code("and BEGIN chomp cmp die do each else elsif eq exists for foreach ge gt if keys last le local lt my ne next no not or our package print push qw redo ref require return shift sub undef unless until use values while", comments: hash, block: nil) { $0.dollarVariables = true; $0.heredocs = true }
        table["lua"] = code("and break do else elseif end false for function goto if in local nil not or repeat return self then true until while", comments: ["--"], block: ("--[[", "]]"), quotes: [Quote("[[", "]]", multiline: true, escapes: false), Quote("\""), Quote("'")])
        table["r"] = code("FALSE NA NULL TRUE break else for function if in library next repeat return while", comments: hash, block: nil)
        table["julia"] = code("abstract baremodule begin break catch const continue do else elseif end export false finally for function global if import in let local macro module mutable nothing primitive quote return struct true try type using where while", comments: hash, block: ("#=", "=#"), quotes: [triple, Quote("\"")]) { $0.atWords = true }
        table["elixir"] = code("after alias and case catch cond def defdelegate defexception defimpl defmacro defmodule defp defprotocol defstruct do else end false fn for if import in nil not or quote raise receive require rescue true try unless unquote use when with", comments: hash, block: nil, quotes: [triple, Quote("\""), Quote("'")]) { $0.atWords = true }
        table["haskell"] = code("case class data default deriving do else family forall foreign if import in infix infixl infixr instance let module newtype of qualified then type where", comments: ["--"], block: ("{-", "-}"), quotes: [Quote("\"")]) { $0.nestsComments = true }
        table["ocaml"] = code("abstract and as assert async begin class constraint do done downto else end exception external false finally for fun function functor if in include inherit initializer interface lazy let match member method module mutable namespace new object of open or override private rec return sig static struct then to true try type use val virtual when while with yield", comments: ["//"], block: ("(*", "*)"), quotes: [triple, Quote("\"")]) { $0.nestsComments = true }
        table["clojure"] = code("and case comment cond def defmacro defmethod defmulti defn defn- defonce defprotocol defrecord defun do doseq else false fn for if if-let import lambda let letfn loop nil not ns or quote recur require setq throw true try use when when-let while", comments: [";"], block: nil, quotes: [Quote("\"", multiline: true)]) { $0.dashWords = true }
        table["bash"] = code("alias break case cd continue declare do done echo elif else esac eval exec exit export false fi for function if in local printf read readonly return select set shift source sudo then trap true typeset unset until while", comments: hash, block: nil, quotes: [Quote("\"", multiline: true), Quote("'", multiline: true, escapes: false), Quote("`")]) {
            $0.capitalTypes = false; $0.dollarVariables = true; $0.dashWords = true; $0.heredocs = true
        }
        table["powershell"] = code("begin break catch class continue data do dynamicparam else elseif end enum exit filter finally for foreach from function if in param process return switch throw trap try until using while", comments: hash, block: ("<#", "#>")) { $0.capitalTypes = false; $0.ignoresCase = true; $0.dollarVariables = true }
        table["batch"] = code("call cd copy del do echo else endlocal errorlevel exist exit for goto if in md mkdir move not off on pause rd ren set setlocal shift start", comments: ["REM ", "rem ", "::"], block: nil, quotes: [Quote("\"", escapes: false)]) { $0.capitalTypes = false; $0.ignoresCase = true }
        table["sql"] = code("all alter and as asc avg begin between bigint blob boolean by cascade case check commit constraint count create cross date default delete desc distinct drop else end exists explain false foreign from full function group having if in index inner insert int integer into is join json jsonb key left like limit materialized max min not null offset on or order outer partition primary real references replace returning returns right rollback select serial set sum table text then timestamp timestamptz trigger true union unique update using uuid values varchar view when where with", comments: ["--"], quotes: [Quote("'", multiline: true, escapes: false), Quote("\"", escapes: false)]) { $0.capitalTypes = false; $0.ignoresCase = true }
        table["json"] = code("true false null", quotes: [Quote("\"")]) { $0.capitalTypes = false; $0.quotedKeys = true }
        table["yaml"] = code("true false null yes no on off", comments: hash, block: nil) { $0.capitalTypes = false; $0.keySeparators = [58] }
        table["toml"] = code("true false", comments: hash, block: nil, quotes: [triple, tripleSingle, Quote("\""), Quote("'", escapes: false)]) { $0.capitalTypes = false; $0.keySeparators = [61] }
        table["ini"] = code("true false yes no on off", comments: ["#", ";"], block: nil) { $0.capitalTypes = false; $0.keySeparators = [61, 58]; $0.dollarVariables = true }
        table["ignore"] = code("", comments: hash, block: nil, quotes: []) { $0.capitalTypes = false }
        table["dockerfile"] = code("ADD ARG AS CMD COPY ENTRYPOINT ENV EXPOSE FROM HEALTHCHECK LABEL MAINTAINER ONBUILD RUN SHELL STOPSIGNAL USER VOLUME WORKDIR", comments: hash, block: nil) { $0.capitalTypes = false; $0.dollarVariables = true }
        table["make"] = code("define else endef endif export ifdef ifeq ifndef ifneq include override unexport vpath", comments: hash, block: nil) { $0.capitalTypes = false; $0.dollarVariables = true }
        table["cmake"] = code("add_custom_command add_custom_target add_executable add_library add_subdirectory cmake_minimum_required else elseif endforeach endfunction endif endmacro endwhile find_package foreach function if include install macro message option project return set target_compile_definitions target_include_directories target_link_libraries target_sources unset while ON OFF TRUE FALSE", comments: hash, block: ("#[[", "]]"), quotes: [Quote("\"", multiline: true)]) { $0.capitalTypes = false; $0.dollarVariables = true }
        table["terraform"] = code("bool data dynamic each false for for_each if in local locals module null number output provider resource string terraform true var variable", comments: ["#", "//"], quotes: [Quote("\"")]) { $0.capitalTypes = false; $0.keySeparators = [61] }
        table["nix"] = code("assert else false if import in inherit let null or rec then true with", comments: hash, quotes: [Quote("''", multiline: true, escapes: false), Quote("\"", multiline: true)]) { $0.dashWords = true }
        table["tex"] = code("", comments: ["%"], block: nil, quotes: []) { $0.capitalTypes = false }
        table["css"] = code("", comments: []) { $0.style = .stylesheet }
        table["scss"] = code("") { $0.style = .stylesheet; $0.dollarVariables = true }
        for id in ["html", "xml", "vue", "svelte"] { table[id] = CodeGrammar { $0.style = .markup } }
        table["markdown"] = CodeGrammar { $0.style = .markdown }
        table["diff"] = CodeGrammar { $0.style = .diff }
        return table
    }()

    /// Kuralı olmayan dilde `nil`; metin renksiz kalır.
    static func named(_ language: String) -> CodeGrammar? {
        grammars[language] ?? CodeLanguage.named(language).flatMap { grammars[$0.id] }
    }

    var initial: State { style == .markdown ? .start : .normal }

    // MARK: Tarama

    /// Bir satırı (satır sonu olmadan) okur; renkli parçaları `spans`e ekler, sonraki satırın durumunu döner.
    func scan(_ line: [UInt16], from state: State, into spans: inout [Span]) -> State {
        scan(line, 0, line.count, state, &spans)
    }

    private func scan(_ line: [UInt16], _ start: Int, _ end: Int, _ state: State, _ spans: inout [Span]) -> State {
        switch style {
        case .code, .stylesheet:
            if case .embedded(_, let marker, _) = state {
                let text = String(decoding: line[start..<end], as: UTF16.self)
                if end > start { spans.append(Span(range: start..<end, kind: .string)) }
                return text.trimmingCharacters(in: .whitespaces) == marker ? .normal : state
            }
            let next = scanCode(line, start, end, state, &spans)
            guard heredocs, next == .normal, let marker = heredoc(line, start, end, spans) else { return next }
            return .embedded(language: "text", end: marker, .normal)
        case .markup: return scanMarkup(line, start, end, state, &spans)
        case .markdown: return scanMarkdown(line, state, &spans)
        case .diff:
            let text = String(decoding: line.prefix(12), as: UTF16.self)
            let kind: Kind? = ["@@", "diff ", "index ", "+++", "---"].contains(where: text.hasPrefix) ? .meta : text.hasPrefix("+") ? .added : text.hasPrefix("-") ? .removed : nil
            if let kind, end > 0 { spans.append(Span(range: 0..<end, kind: kind)) }
            return .normal
        }
    }

    private static func isDigit(_ unit: UInt16) -> Bool { unit >= 48 && unit <= 57 }
    private static func isUpper(_ unit: UInt16) -> Bool { unit >= 65 && unit <= 90 }
    private static func isLetter(_ unit: UInt16) -> Bool { unit >= 65 && unit <= 90 || unit >= 97 && unit <= 122 || unit == 95 || unit >= 0xC0 && !(0x2000...0x303F).contains(unit) }
    static func isWord(_ unit: UInt16) -> Bool { isLetter(unit) || isDigit(unit) }
    private static func isSpace(_ unit: UInt16) -> Bool { unit == 32 || unit == 9 || unit == 13 }

    private static func matches(_ wanted: [UInt16], _ line: [UInt16], _ index: Int, _ end: Int) -> Bool {
        guard index + wanted.count <= end, !wanted.isEmpty else { return false }
        for offset in wanted.indices where line[index + offset] != wanted[offset] { return false }
        return true
    }

    private func closeComment(_ line: [UInt16], _ start: Int, _ end: Int, depth: Int) -> (index: Int, depth: Int) {
        guard let block = blockComment else { return (end, 0) }
        var index = start, depth = depth
        while index < end {
            if Self.matches(block.close, line, index, end) {
                index += block.close.count
                depth -= 1
                if depth == 0 { return (index, 0) }
            } else if nestsComments, Self.matches(block.open, line, index, end) {
                index += block.open.count
                depth += 1
            } else {
                index += 1
            }
        }
        return (end, depth)
    }

    /// Kapanışın bittiği yer; satırda kapanmıyorsa `nil`.
    private func closeQuote(_ quote: Quote, _ line: [UInt16], _ start: Int, _ end: Int) -> Int? {
        var index = start
        while index < end {
            if quote.escapes, line[index] == 92 { index += 2; continue }
            if Self.matches(quote.close, line, index, end) { return index + quote.close.count }
            index += 1
        }
        return nil
    }

    private func scanCode(_ line: [UInt16], _ start: Int, _ end: Int, _ state: State, _ spans: inout [Span]) -> State {
        var index = start
        switch state {
        case .comment(let depth):
            let closed = closeComment(line, start, end, depth: depth)
            if closed.index > start { spans.append(Span(range: start..<closed.index, kind: .comment)) }
            if closed.depth > 0 { return .comment(depth: closed.depth) }
            index = closed.index
        case .quote(let number) where quotes.indices.contains(number):
            let close = closeQuote(quotes[number], line, start, end)
            if (close ?? end) > start { spans.append(Span(range: start..<(close ?? end), kind: .string)) }
            guard let close else { return state }
            index = close
        default: break
        }
        if !keySeparators.isEmpty, index == start { index = scanKey(line, index, end, &spans) }
        var inSelector = style == .stylesheet && isSelector(line, index, end)
        while index < end {
            let unit = line[index]
            if Self.isSpace(unit) { index += 1; continue }
            if let block = blockComment, Self.matches(block.open, line, index, end) {
                let closed = closeComment(line, index + block.open.count, end, depth: 1)
                spans.append(Span(range: index..<closed.index, kind: .comment))
                if closed.depth > 0 { return .comment(depth: closed.depth) }
                index = closed.index
                continue
            }
            // `a#b` ve `$#` yorum değildir.
            if lineComments.contains(where: { Self.matches($0, line, index, end) }), unit != 35 || index == start || !(Self.isWord(line[index - 1]) || line[index - 1] == 36) {
                spans.append(Span(range: index..<end, kind: .comment))
                return .normal
            }
            if let number = quotes.firstIndex(where: { Self.matches($0.open, line, index, end) }) {
                let quote = quotes[number]
                let close = closeQuote(quote, line, index + quote.open.count, end)
                var kind = Kind.string
                if quotedKeys, let close {
                    var after = close
                    while after < end, Self.isSpace(line[after]) { after += 1 }
                    if after < end, line[after] == 58 { kind = .type }
                }
                spans.append(Span(range: index..<min(close ?? end, end), kind: kind))
                if close == nil, quote.isMultiline { return .quote(number) }
                index = close ?? end
                continue
            }
            if dollarVariables, unit == 36, index + 1 < end, Self.isWord(line[index + 1]) || line[index + 1] == 123 || line[index + 1] == 40 && style == .code && keywords.contains("ifeq") {
                var stop = index + 1
                if line[stop] == 123 || line[stop] == 40 {
                    let close: UInt16 = line[stop] == 123 ? 125 : 41
                    while stop < end, line[stop] != close { stop += 1 }
                    stop = min(stop + 1, end)
                } else {
                    while stop < end, Self.isWord(line[stop]) { stop += 1 }
                }
                spans.append(Span(range: index..<stop, kind: .variable))
                index = stop
                continue
            }
            if style == .stylesheet {
                if unit == 123 { inSelector = false; index += 1; continue }
                if unit == 125 { index += 1; inSelector = isSelector(line, index, end); continue }
                index = scanStyleWord(line, index, end, inSelector, &spans)
                continue
            }
            if unit == 92, keywords.isEmpty, index + 1 < end, Self.isLetter(line[index + 1]) {
                // LaTeX komutu.
                let stop = word(line, index + 1, end)
                spans.append(Span(range: index..<stop, kind: .keyword))
                index = stop
                continue
            }
            if atWords && unit == 64 || hashDirectives && unit == 35, index + 1 < end, Self.isLetter(line[index + 1]) {
                let stop = word(line, index + 1, end)
                spans.append(Span(range: index..<stop, kind: unit == 64 ? .variable : .keyword))
                index = stop
                continue
            }
            if Self.isDigit(unit), index == start || !Self.isWord(line[index - 1]) {
                var stop = index
                while stop < end, Self.isWord(line[stop]) || line[stop] == 46 && stop + 1 < end && Self.isDigit(line[stop + 1]) { stop += 1 }
                spans.append(Span(range: index..<stop, kind: .number))
                index = stop
                continue
            }
            if Self.isLetter(unit) {
                let stop = word(line, index, end)
                if let kind = kind(of: line, index, stop, start) { spans.append(Span(range: index..<stop, kind: kind)) }
                index = stop
                continue
            }
            index += 1
        }
        return .normal
    }

    private func heredoc(_ line: [UInt16], _ start: Int, _ end: Int, _ spans: [Span]) -> String? {
        guard var index = find("<<", line, start, end), !spans.contains(where: { $0.kind == .comment && $0.range.contains(index) }) else { return nil }
        index += 2
        while index < end, [45, 126, 34, 39].contains(line[index]) { index += 1 }
        guard index < end, Self.isLetter(line[index]) else { return nil }
        var stop = index
        while stop < end, Self.isWord(line[stop]) { stop += 1 }
        return String(decoding: line[index..<stop], as: UTF16.self)
    }

    private func word(_ line: [UInt16], _ start: Int, _ end: Int) -> Int {
        var stop = start
        while stop < end, Self.isWord(line[stop]) || dashWords && line[stop] == 45 && stop + 1 < end && Self.isLetter(line[stop + 1]) { stop += 1 }
        return stop
    }

    private static let memberKeywords: Set<String> = ["self", "Self", "init", "await", "class"]

    private func kind(of line: [UInt16], _ start: Int, _ stop: Int, _ first: Int) -> Kind? {
        if tags, start > first, line[start - 1] == 60 || line[start - 1] == 47 && start - 1 > first && line[start - 2] == 60 {
            // `<div>` etikettir; `Array<string>` değildir.
            let open = line[start - 1] == 60 ? start - 1 : start - 2
            if open == first || !Self.isWord(line[open - 1]) { return Self.isUpper(line[start]) ? .type : .keyword }
        }
        if stop - start <= 28 {
            let text = String(decoding: line[start..<stop], as: UTF16.self)
            if keywords.contains(ignoresCase ? text.lowercased() : text) {
                // `ayar.default` bir üye adıdır.
                let isMember = start > first && line[start - 1] == 46 && !(start - 1 > first && line[start - 2] == 46)
                if !isMember || Self.memberKeywords.contains(text) { return .keyword }
                return nil
            }
        }
        return capitalTypes && Self.isUpper(line[start]) && stop - start > 1 ? .type : nil
    }

    /// Satır başındaki `anahtar:` ya da `anahtar =`, `[bölüm]`.
    private func scanKey(_ line: [UInt16], _ start: Int, _ end: Int, _ spans: inout [Span]) -> Int {
        var index = start
        while index < end, Self.isSpace(line[index]) || line[index] == 45 && index + 1 < end && Self.isSpace(line[index + 1]) { index += 1 }
        guard index < end else { return start }
        if line[index] == 91, keySeparators.contains(61) {
            var stop = index
            while stop < end, line[stop] != 93 { stop += 1 }
            while stop < end, line[stop] == 93 { stop += 1 }
            spans.append(Span(range: index..<stop, kind: .keyword))
            return stop
        }
        var stop = index
        while stop < end {
            let unit = line[stop]
            if keySeparators.contains(unit), unit != 58 || keySeparators.count > 1 || stop + 1 == end || Self.isSpace(line[stop + 1]) {
                var last = stop
                while last > index, Self.isSpace(line[last - 1]) { last -= 1 }
                if last > index { spans.append(Span(range: index..<last, kind: .type)) }
                return stop + 1
            }
            if [34, 39, 35, 123, 40, 91].contains(unit) { return start }
            stop += 1
        }
        return start
    }

    private func isSelector(_ line: [UInt16], _ start: Int, _ end: Int) -> Bool {
        var index = start, last: UInt16 = 0
        while index < end {
            if line[index] == 123 { return true }
            if line[index] == 59 || line[index] == 125 { return false }
            if !Self.isSpace(line[index]) { last = line[index] }
            index += 1
        }
        return last == 44
    }

    private func scanStyleWord(_ line: [UInt16], _ start: Int, _ end: Int, _ inSelector: Bool, _ spans: inout [Span]) -> Int {
        let unit = line[start]
        var stop = start + 1
        func isName(_ unit: UInt16) -> Bool { Self.isWord(unit) || unit == 45 }
        if [64, 46, 35, 33, 38].contains(unit) || Self.isLetter(unit) || unit == 45 && stop < end && isName(line[stop]) && !Self.isDigit(line[stop]) {
            while stop < end, isName(line[stop]) { stop += 1 }
            if unit == 64 || unit == 33 || inSelector {
                spans.append(Span(range: start..<stop, kind: .keyword))
            } else if unit == 35 {
                spans.append(Span(range: start..<stop, kind: .number))
            } else {
                var after = stop
                while after < end, Self.isSpace(line[after]) { after += 1 }
                if after < end, line[after] == 58, isName(unit) { spans.append(Span(range: start..<stop, kind: .type)) }
            }
            return stop
        }
        if Self.isDigit(unit) {
            while stop < end, Self.isWord(line[stop]) || line[stop] == 46 || line[stop] == 37 { stop += 1 }
            spans.append(Span(range: start..<stop, kind: .number))
        }
        return stop
    }

    // MARK: HTML ve XML

    private func scanEmbedded(_ line: [UInt16], _ start: Int, _ end: Int, language: String, end marker: String, inner: State, _ spans: inout [Span]) -> (index: Int, state: State) {
        let lowered = line.map { $0 >= 65 && $0 <= 90 ? $0 + 32 : $0 }
        let stop = find(marker, lowered, start, end) ?? end
        let next = Self.named(language)?.scan(line, start, stop, inner, &spans) ?? .normal
        return stop < end ? (stop, .normal) : (end, .embedded(language: language, end: marker, next))
    }

    private func scanMarkup(_ line: [UInt16], _ start: Int, _ end: Int, _ state: State, _ spans: inout [Span]) -> State {
        var index = start, state = state
        if case .embedded(let language, let marker, let inner) = state {
            let result = scanEmbedded(line, start, end, language: language, end: marker, inner: inner, &spans)
            index = result.index
            state = result.state
            if index == end { return state }
        }
        if case .comment = state {
            guard let close = find("-->", line, index, end) else {
                if end > index { spans.append(Span(range: index..<end, kind: .comment)) }
                return state
            }
            spans.append(Span(range: index..<(close + 3), kind: .comment))
            index = close + 3
            state = .normal
        }
        while index < end {
            switch state {
            case .tagQuote(let quote, let embeds):
                var stop = index
                while stop < end, line[stop] != quote { stop += 1 }
                let isClosed = stop < end
                if isClosed { stop += 1 }
                if stop > index { spans.append(Span(range: index..<stop, kind: .string)) }
                index = stop
                if !isClosed { return state }
                state = .tag(embeds: embeds)
            case .tag(let embeds):
                let unit = line[index]
                if unit == 62 {
                    let closesItself = index > start && line[index - 1] == 47
                    index += 1
                    if let embeds, !closesItself {
                        let marker = embeds == "css" ? "</style" : "</script"
                        let result = scanEmbedded(line, index, end, language: embeds, end: marker, inner: .normal, &spans)
                        index = result.index
                        state = result.state
                        if index == end { return state }
                    } else {
                        state = .normal
                    }
                } else if unit == 34 || unit == 39 {
                    // Açılış tırnağı metne dahildir; kapanışı bir sonraki adım arar.
                    spans.append(Span(range: index..<(index + 1), kind: .string))
                    index += 1
                    state = .tagQuote(unit, embeds: embeds)
                } else if Self.isLetter(unit) || unit == 58 || unit == 64 {
                    var stop = index + 1
                    while stop < end, Self.isWord(line[stop]) || [45, 58, 46, 64].contains(line[stop]) { stop += 1 }
                    spans.append(Span(range: index..<stop, kind: .type))
                    index = stop
                } else {
                    index += 1
                }
            default:
                if Self.matches(Array("<!--".utf16), line, index, end) {
                    let close = find("-->", line, index + 4, end)
                    spans.append(Span(range: index..<(close.map { $0 + 3 } ?? end), kind: .comment))
                    guard let close else { return .comment(depth: 1) }
                    index = close + 3
                } else if line[index] == 60, index + 1 < end, line[index + 1] == 33 || line[index + 1] == 63 {
                    var stop = index
                    while stop < end, line[stop] != 62 { stop += 1 }
                    stop = min(stop + 1, end)
                    spans.append(Span(range: index..<stop, kind: .meta))
                    index = stop
                } else if line[index] == 60, index + 1 < end, Self.isLetter(line[index + 1]) || line[index + 1] == 47 {
                    let isClosing = line[index + 1] == 47
                    let name = index + (isClosing ? 2 : 1)
                    var stop = name
                    while stop < end, Self.isWord(line[stop]) || [45, 58, 46].contains(line[stop]) { stop += 1 }
                    if stop > name { spans.append(Span(range: name..<stop, kind: Self.isUpper(line[name]) ? .type : .keyword)) }
                    let text = String(decoding: line[name..<stop], as: UTF16.self).lowercased()
                    state = .tag(embeds: isClosing ? nil : text == "script" ? "ts" : text == "style" ? "scss" : nil)
                    if case .tag(embeds: "scss") = state { state = .tag(embeds: "css") }
                    index = stop
                } else if line[index] == 38, let close = (index..<min(index + 12, end)).first(where: { line[$0] == 59 }) {
                    spans.append(Span(range: index..<(close + 1), kind: .number))
                    index = close + 1
                } else {
                    index += 1
                }
            }
        }
        return state
    }

    private func find(_ text: String, _ line: [UInt16], _ start: Int, _ end: Int) -> Int? {
        let wanted = Array(text.utf16)
        guard end - start >= wanted.count else { return nil }
        return (start...(end - wanted.count)).first { Self.matches(wanted, line, $0, end) }
    }

    // MARK: Markdown

    private func scanMarkdown(_ line: [UInt16], _ state: State, _ spans: inout [Span]) -> State {
        let end = line.count
        let text = String(decoding: line, as: UTF16.self)
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        switch state {
        case .start where trimmed == "---":
            spans.append(Span(range: 0..<end, kind: .meta))
            return .embedded(language: "yaml", end: "---", .normal)
        case .embedded(let language, let marker, let inner):
            let isClosing = marker == "---" ? trimmed == marker : trimmed.hasPrefix(marker) && trimmed.allSatisfy { $0 == marker.first }
            if isClosing {
                if end > 0 { spans.append(Span(range: 0..<end, kind: .meta)) }
                return .normal
            }
            let next = Self.named(language)?.scan(line, 0, end, inner, &spans) ?? .normal
            return .embedded(language: language, end: marker, next)
        case .comment:
            guard let close = find("-->", line, 0, end) else {
                if end > 0 { spans.append(Span(range: 0..<end, kind: .comment)) }
                return state
            }
            spans.append(Span(range: 0..<(close + 3), kind: .comment))
            return .normal
        default: break
        }
        guard let first = trimmed.first else { return state == .start ? .start : .normal }
        if first == "`" || first == "~" {
            let fence = String(trimmed.prefix { $0 == first })
            let info = trimmed.dropFirst(fence.count).trimmingCharacters(in: .whitespaces)
            if fence.count >= 3, first == "~" || !info.contains("`") {
                spans.append(Span(range: 0..<end, kind: .meta))
                return .embedded(language: String(info.prefix { !$0.isWhitespace && $0 != "{" }).lowercased(), end: fence, .normal)
            }
        }
        if first == "#", let mark = trimmed.firstIndex(where: { $0 != "#" }), trimmed[mark] == " " {
            spans.append(Span(range: 0..<end, kind: .keyword))
            return .normal
        }
        var index = 0
        while index < end, Self.isSpace(line[index]) { index += 1 }
        if first == ">" {
            spans.append(Span(range: index..<end, kind: .comment))
            return .normal
        }
        if index + 1 < end, [45, 42, 43].contains(line[index]), Self.isSpace(line[index + 1]) {
            spans.append(Span(range: index..<(index + 1), kind: .keyword))
            index += 1
        }
        while index < end {
            let unit = line[index]
            if unit == 92 { index += 2; continue }
            if unit == 96 {
                var ticks = index
                while ticks < end, line[ticks] == 96 { ticks += 1 }
                let mark = String(repeating: "`", count: ticks - index)
                if let close = find(mark, line, ticks, end) {
                    spans.append(Span(range: index..<(close + mark.count), kind: .string))
                    index = close + mark.count
                } else {
                    index = ticks
                }
            } else if Self.matches(Array("<!--".utf16), line, index, end) {
                let close = find("-->", line, index, end)
                spans.append(Span(range: index..<(close.map { $0 + 3 } ?? end), kind: .comment))
                guard let close else { return .comment(depth: 1) }
                index = close + 3
            } else if unit == 91, let close = find("](", line, index, end), let stop = (close..<end).first(where: { line[$0] == 41 }) {
                spans.append(Span(range: index..<(close + 1), kind: .type))
                spans.append(Span(range: (close + 1)..<(stop + 1), kind: .string))
                index = stop + 1
            } else if unit == 42, index + 1 < end, line[index + 1] == 42, let close = find("**", line, index + 2, end) {
                spans.append(Span(range: index..<(close + 2), kind: .number))
                index = close + 2
            } else {
                index += 1
            }
        }
        return .normal
    }
}
