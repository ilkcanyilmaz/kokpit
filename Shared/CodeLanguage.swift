import Foundation

/// Dosya adından bulunan dil: adı, renklendirme kuralları ve yorum işareti.
struct CodeLanguage: Equatable, Sendable {
    var id: String
    var label: String
    /// Dosya simgesinde görünen kısa ad.
    var badge: String
    var extensions: [String]
    var names: [String] = []
    var lineComment: String?
    var blockComment: [String]?

    static let plain = CodeLanguage(id: "text", label: String(localized: "Düz metin"), badge: "≡", extensions: ["txt", "log", "text", "csv", "tsv"])

    static let all: [CodeLanguage] = [
        .init(id: "swift", label: "Swift", badge: "SW", extensions: ["swift"], lineComment: "//"),
        .init(id: "ts", label: "TypeScript", badge: "TS", extensions: ["ts", "mts", "cts"], lineComment: "//"),
        .init(id: "tsx", label: "TSX", badge: "TS", extensions: ["tsx"], lineComment: "//"),
        .init(id: "js", label: "JavaScript", badge: "JS", extensions: ["js", "mjs", "cjs"], lineComment: "//"),
        .init(id: "jsx", label: "JSX", badge: "JS", extensions: ["jsx"], lineComment: "//"),
        .init(id: "kotlin", label: "Kotlin", badge: "KT", extensions: ["kt", "kts"], lineComment: "//"),
        .init(id: "java", label: "Java", badge: "JV", extensions: ["java"], lineComment: "//"),
        .init(id: "groovy", label: "Groovy", badge: "GR", extensions: ["groovy", "gradle"], names: ["jenkinsfile"], lineComment: "//"),
        .init(id: "scala", label: "Scala", badge: "SC", extensions: ["scala", "sc", "sbt"], lineComment: "//"),
        .init(id: "dart", label: "Dart", badge: "DA", extensions: ["dart"], lineComment: "//"),
        .init(id: "go", label: "Go", badge: "GO", extensions: ["go"], lineComment: "//"),
        .init(id: "rust", label: "Rust", badge: "RS", extensions: ["rs"], lineComment: "//"),
        .init(id: "zig", label: "Zig", badge: "ZG", extensions: ["zig"], lineComment: "//"),
        .init(id: "c", label: "C", badge: "C", extensions: ["c", "h"], lineComment: "//"),
        .init(id: "cpp", label: "C++", badge: "C+", extensions: ["cpp", "cc", "cxx", "hpp", "hh", "hxx", "ino", "metal"], lineComment: "//"),
        .init(id: "objc", label: "Objective-C", badge: "OC", extensions: ["m", "mm"], lineComment: "//"),
        .init(id: "cs", label: "C#", badge: "C#", extensions: ["cs"], lineComment: "//"),
        .init(id: "php", label: "PHP", badge: "PH", extensions: ["php"], lineComment: "//"),
        .init(id: "solidity", label: "Solidity", badge: "SO", extensions: ["sol"], lineComment: "//"),
        .init(id: "proto", label: "Protocol Buffers", badge: "PB", extensions: ["proto"], lineComment: "//"),
        .init(id: "graphql", label: "GraphQL", badge: "GQ", extensions: ["graphql", "gql"], lineComment: "#"),
        .init(id: "python", label: "Python", badge: "PY", extensions: ["py", "pyi", "pyw"], names: ["sconstruct"], lineComment: "#"),
        .init(id: "ruby", label: "Ruby", badge: "RB", extensions: ["rb", "rake", "gemspec", "podspec"], names: ["gemfile", "rakefile", "podfile", "fastfile", "brewfile"], lineComment: "#"),
        .init(id: "perl", label: "Perl", badge: "PL", extensions: ["pl", "pm"], lineComment: "#"),
        .init(id: "lua", label: "Lua", badge: "LU", extensions: ["lua"], lineComment: "--"),
        .init(id: "r", label: "R", badge: "R", extensions: ["r", "rmd"], lineComment: "#"),
        .init(id: "julia", label: "Julia", badge: "JL", extensions: ["jl"], lineComment: "#"),
        .init(id: "elixir", label: "Elixir", badge: "EX", extensions: ["ex", "exs"], lineComment: "#"),
        .init(id: "haskell", label: "Haskell", badge: "HS", extensions: ["hs"], lineComment: "--"),
        .init(id: "ocaml", label: "OCaml / F#", badge: "ML", extensions: ["ml", "mli", "fs", "fsx"], blockComment: ["(*", "*)"]),
        .init(id: "clojure", label: "Clojure", badge: "CL", extensions: ["clj", "cljs", "cljc", "edn", "lisp", "el", "scm"], lineComment: ";"),
        .init(id: "bash", label: String(localized: "Kabuk"), badge: "SH", extensions: ["sh", "bash", "zsh", "fish", "command"],
              names: [".zshrc", ".bashrc", ".zprofile", ".bash_profile", ".profile", ".zshenv"], lineComment: "#"),
        .init(id: "powershell", label: "PowerShell", badge: "PS", extensions: ["ps1", "psm1"], lineComment: "#"),
        .init(id: "batch", label: "Batch", badge: "BA", extensions: ["bat", "cmd"], lineComment: "REM"),
        .init(id: "sql", label: "SQL", badge: "SQ", extensions: ["sql"], lineComment: "--"),
        .init(id: "json", label: "JSON", badge: "{ }", extensions: ["json", "jsonc", "json5", "webmanifest", "geojson", "ipynb", "resolved"], names: [".prettierrc", ".babelrc", ".eslintrc"], lineComment: "//"),
        .init(id: "yaml", label: "YAML", badge: "YM", extensions: ["yaml", "yml"], names: [".clang-format"], lineComment: "#"),
        .init(id: "toml", label: "TOML", badge: "TM", extensions: ["toml"], names: ["cargo.lock", "poetry.lock"], lineComment: "#"),
        .init(id: "ini", label: String(localized: "Ayar dosyası"), badge: "•", extensions: ["ini", "conf", "cfg", "properties", "xcconfig", "env", "editorconfig"],
              names: [".gitconfig", ".npmrc", ".editorconfig", ".env"], lineComment: "#"),
        .init(id: "ignore", label: String(localized: "Yok sayma listesi"), badge: "•", extensions: ["gitignore", "dockerignore", "npmignore", "gitattributes"],
              names: [".gitignore", ".dockerignore", ".npmignore", ".gitattributes", ".prettierignore", ".eslintignore"], lineComment: "#"),
        .init(id: "dockerfile", label: "Dockerfile", badge: "DK", extensions: ["dockerfile"], names: ["dockerfile", "containerfile"], lineComment: "#"),
        .init(id: "make", label: "Makefile", badge: "MK", extensions: ["mk", "mak"], names: ["makefile", "gnumakefile", "justfile"], lineComment: "#"),
        .init(id: "cmake", label: "CMake", badge: "CM", extensions: ["cmake"], names: ["cmakelists.txt"], lineComment: "#"),
        .init(id: "terraform", label: "Terraform", badge: "TF", extensions: ["tf", "tfvars", "hcl"], lineComment: "#"),
        .init(id: "nix", label: "Nix", badge: "NX", extensions: ["nix"], lineComment: "#"),
        .init(id: "tex", label: "LaTeX", badge: "TX", extensions: ["tex", "sty", "bib"], lineComment: "%"),
        .init(id: "html", label: "HTML", badge: "<>", extensions: ["html", "htm", "xhtml", "ejs", "hbs"], blockComment: ["<!--", "-->"]),
        .init(id: "vue", label: "Vue", badge: "VU", extensions: ["vue"], blockComment: ["<!--", "-->"]),
        .init(id: "svelte", label: "Svelte", badge: "SV", extensions: ["svelte", "astro"], blockComment: ["<!--", "-->"]),
        .init(id: "xml", label: "XML", badge: "<>", extensions: ["xml", "plist", "svg", "xib", "storyboard", "entitlements", "xsd", "xsl", "csproj", "xcscheme", "rss"], blockComment: ["<!--", "-->"]),
        .init(id: "css", label: "CSS", badge: "#", extensions: ["css"], blockComment: ["/*", "*/"]),
        .init(id: "scss", label: "SCSS / Less", badge: "#", extensions: ["scss", "sass", "less"], lineComment: "//"),
        .init(id: "markdown", label: "Markdown", badge: "M↓", extensions: ["md", "markdown", "mdx", "mdown"], blockComment: ["<!--", "-->"]),
        .init(id: "diff", label: String(localized: "Fark"), badge: "±", extensions: ["diff", "patch"]),
        plain,
    ]

    /// Kod çitlerinde ve eski çağrılarda geçen öteki adlar.
    private static let aliases = ["javascript": "js", "typescript": "ts", "node": "js", "golang": "go", "kt": "kotlin", "py": "python", "rb": "ruby", "rs": "rust",
        "sh": "bash", "zsh": "bash", "shell": "bash", "console": "bash", "shellsession": "bash", "c++": "cpp", "csharp": "cs", "c#": "cs", "objective-c": "objc",
        "sqlite": "sql", "postgres": "sql", "postgresql": "sql", "mysql": "sql", "yml": "yaml", "makefile": "make", "docker": "dockerfile", "md": "markdown",
        "hcl": "terraform", "patch": "diff", "ps": "powershell", "latex": "tex", "plaintext": "text"]

    private static let byName: [String: CodeLanguage] = {
        var table: [String: CodeLanguage] = [:]
        for language in all {
            for name in [language.id] + language.extensions where table[name] == nil { table[name] = language }
        }
        for (alias, id) in aliases { table[alias] = all.first { $0.id == id } }
        return table
    }()

    private static let byFile: [String: CodeLanguage] = Dictionary(all.flatMap { language in language.names.map { ($0, language) } }) { first, _ in first }

    /// Dil adı, kısaltması ya da uzantısı.
    static func named(_ name: String) -> CodeLanguage? { byName[name.lowercased()] }

    /// Tanınmayan dosyada `nil`; düz metin olarak gösterilir.
    static func of(file name: String) -> CodeLanguage? {
        let lower = name.lowercased()
        if let exact = byFile[lower] { return exact }
        // `.env.local`, `Dockerfile.dev` gibi adlar.
        if lower.hasPrefix(".env") { return byName["ini"] }
        if lower.hasPrefix("dockerfile.") { return byName["dockerfile"] }
        guard let dot = lower.lastIndex(of: "."), dot != lower.startIndex else { return nil }
        let kind = String(lower[lower.index(after: dot)...])
        return all.first { $0.extensions.contains(kind) }
    }
}
