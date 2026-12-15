import Foundation

public struct References {
    public var names = Set<String>()
    public var warnings = Set<String>()
    var usage = [Face: Set<UInt32>]()
    var embedded = [Face: Embedded]()
    var embeddingError: String?
    public init() {}

    // A declaration alone is useful for diagnostics, never evidence for downloading.
    public mutating func add(_ value: String?) {
        _ = register(value)
    }

    public mutating func add(_ value: String?, text: String, style: FontStyle = .regular) {
        add(value, characters: Set(Script.groups(text).values.joined()), style: style)
    }

    mutating func add(_ value: String?, characters: Set<UInt32>, style: FontStyle) {
        guard !characters.isEmpty, let name = register(value) else { return }
        usage[Face(key: fontKey(name), style: style), default: []].formUnion(characters)
    }

    private mutating func register(_ value: String?) -> String? {
        guard let name = value?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return nil }
        guard name.count <= 150, name.rangeOfCharacter(from: .controlCharacters) == nil else {
            warnings.insert("已忽略异常字体名称")
            return nil
        }
        if name.hasPrefix("+") {
            warnings.insert("无法解析主题字体 \(name)")
            return nil
        }
        names.insert(name)
        return name
    }
}

struct Face: Hashable {
    let key: String
    let style: FontStyle
}

public enum FontStyle: String, Codable, CaseIterable {
    case regular, bold, italic, boldItalic

    init(bold: Bool, italic: Bool) {
        self = bold ? (italic ? .boldItalic : .bold) : (italic ? .italic : .regular)
    }

    var title: String {
        switch self {
        case .regular: return "常规"
        case .bold: return "粗体"
        case .italic: return "斜体"
        case .boldItalic: return "粗斜体"
        }
    }
}

extension Element {
    var enabled: Bool { !["0","false","off"].contains(self["val"]?.lowercased()) }
}

public protocol DocumentReader {
    var extensions: [String] { get }
    func read(_ url: URL) throws -> References
}

enum Script: Hashable {
    case ascii, latin, east, complex

    static func groups(_ text: String, eastHint: Bool = false, complex: Bool = false) -> [Script: Set<UInt32>] {
        var result = [Script: Set<UInt32>]()
        for scalar in text.unicodeScalars where !scalar.properties.isWhitespace &&
            !scalar.properties.isDefaultIgnorableCodePoint && scalar.properties.generalCategory != .control {
            let script: Script
            switch scalar.value {
            case 0...127: script = .ascii
            case 0x1100...0x11ff, 0x2e80...0x9fff, 0xac00...0xd7ff, 0xf900...0xfaff,
                 0xfe30...0xfe4f, 0xff00...0xffef, 0x20000...0x323af: script = .east
            case 0x2000...0x206f where eastHint: script = .east
            case 0x0590...0x0dff, 0xfb1d...0xfdff, 0xfe70...0xfeff: script = .complex
            default: script = .latin
            }
            result[complex ? .complex : script, default: []].insert(scalar.value)
        }
        return result
    }

    var drawingKey: String {
        switch self {
        case .east: return "ea"
        case .complex: return "cs"
        default: return "latin"
        }
    }
}

struct Theme {
    let scheme: Element?
    init(_ root: Element?) { scheme = root?.path("themeElements", "fontScheme") }

    func resolve(_ token: String, script: Script, language: String? = nil) -> String? {
        let major = token.lowercased().hasPrefix("major") || token.hasPrefix("+mj")
        guard let group = scheme?.child(major ? "majorFont" : "minorFont") else { return nil }
        let key: String
        switch token.lowercased() {
        case "majorascii","minorascii","majorhansi","minorhansi","+mj-lt","+mn-lt": key = "latin"
        case "majoreastasia","minoreastasia","+mj-ea","+mn-ea": key = "ea"
        case "majorbidi","minorbidi","+mj-cs","+mn-cs": key = "cs"
        case "major","minor": key = script.drawingKey
        default: return nil
        }
        if let family = group.child(key)?["typeface"], !family.isEmpty { return family }
        let lang = language?.lowercased() ?? ""
        let code: String
        if key == "ea" {
            if lang.hasPrefix("ja") { code = "Jpan" }
            else if lang.hasPrefix("ko") { code = "Hang" }
            else if ["zh-tw","zh-hk","zh-mo","zh-hant"].contains(lang) { code = "Hant" }
            else { code = "Hans" }
        } else if key == "cs" {
            code = lang.hasPrefix("he") ? "Hebr" : "Arab"
        } else { return nil }
        return group.children.first { $0["script"] == code }?["typeface"]
    }
}

public struct WordReader: DocumentReader {
    public let extensions = ["docx", "docm"]
    public init() {}

    public func read(_ url: URL) throws -> References {
        let package = try OfficePackage(url)
        let theme = Theme(try package.optional("word/theme/theme1.xml"))
        let language = try package.optional("word/settings.xml")?.child("themeFontLang")?["eastAsia"]
        let styles = try package.optional("word/styles.xml")
        var index = [String: Element]()
        var normal: String?
        for style in styles?.children ?? [] where style.name == "style" {
            guard let id = style["styleId"] else { continue }
            index[id] = style
            if style["type"] == "paragraph", ["1","true"].contains(style["default"]) { normal = id }
        }
        func chain(_ id: String?) -> [Element] {
            var result = [Element]()
            var seen = Set<String>()
            var next = id
            while let key = next, let style = index[key], seen.insert(key).inserted, seen.count <= 64 {
                if let properties = style.child("rPr") { result.append(properties) }
                next = style.child("basedOn")?["val"]
            }
            return result
        }
        let defaults = styles?.path("docDefaults", "rPrDefault", "rPr")
        var result = References()
        var partIDs = [String: Set<String>]()
        func scan(_ node: Element, inherited: [Element]) {
            if node.name == "del" || node.name == "moveFrom" { return }
            if node.name.hasSuffix("Reference"), let id = node["id"] {
                partIDs[node.name, default: []].insert(id)
            }
            if node.name == "r" {
                let text = node.children.filter { $0.name == "t" }.map(\.text).joined()
                let direct = node.child("rPr")
                let layers = [direct].compactMap { $0 } + chain(direct?.child("rStyle")?["val"]) + inherited
                func flag(_ key: String) -> Bool {
                    layers.lazy.compactMap { $0.child(key) }.first?.enabled ?? false
                }
                if flag("vanish") || flag("webHidden") { return }
                for symbol in node.children where symbol.name == "sym" {
                    if let hex = symbol["char"], let code = UInt32(hex, radix: 16), let scalar = Unicode.Scalar(code) {
                        result.add(symbol["font"], text: String(scalar))
                    } else { result.add(symbol["font"]) }
                }
                let hint = layers.lazy.compactMap { $0.child("rFonts")?["hint"] }.first
                for (script, characters) in Script.groups(text, eastHint: hint == "eastAsia",
                                                          complex: flag("cs") || flag("rtl")) {
                    let style = FontStyle(bold: flag(script == .complex ? "bCs" : "b"),
                                          italic: flag(script == .complex ? "iCs" : "i"))
                    let keys: [String]
                    switch script {
                    case .ascii: keys = ["ascii", "hAnsi"]
                    case .latin: keys = ["hAnsi", "ascii"]
                    case .east: keys = ["eastAsia"]
                    case .complex: keys = ["cs"]
                    }
                    let lang = layers.lazy.compactMap { $0.child("lang")?[script == .east ? "eastAsia" : "bidi"] }.first
                    var resolved = false
                    resolve: for key in keys {
                        for layer in layers {
                            guard let fonts = layer.child("rFonts") else { continue }
                            let explicit = fonts[key]
                            if let token = fonts[key + "Theme"] ?? fonts[key + "theme"] {
                                if let name = theme.resolve(token, script: script, language: lang ?? language) {
                                    result.add(name, characters: characters, style: style)
                                } else {
                                    result.warnings.insert("无法解析主题字体 \(token)")
                                    result.add(explicit)
                                }
                                resolved = true
                                break resolve
                            } else if let explicit {
                                result.add(explicit, characters: characters, style: style)
                                resolved = true
                                break resolve
                            }
                        }
                    }
                    if !resolved { result.warnings.insert("部分文字无法确定对应字体，已跳过") }
                }
            }
            var next = inherited
            if node.name == "p" {
                next = chain(node.path("pPr","pStyle")?["val"] ?? normal) + [defaults].compactMap { $0 }
            }
            for child in node.children { scan(child, inherited: next) }
        }
        let main = try package.read("word/document.xml")
        guard main.name == "document" else { throw CheckError("Word 主文档格式错误") }
        scan(main, inherited: [defaults].compactMap { $0 })
        for type in ["header","footer","footnotes","endnotes"] {
            let ids = type == "header" || type == "footer" ? partIDs[type + "Reference"] ?? [""] : nil
            for part in Set(try package.linked("word/document.xml", type: type, ids: ids)) {
                let root = try package.read(part)
                if ids != nil {
                    scan(root, inherited: [])
                } else {
                    for note in root.children where partIDs[note.name + "Reference"]?.contains(note["id"] ?? "") == true {
                        scan(note, inherited: [])
                    }
                }
            }
        }
        result.inspectWordFonts(in: package)
        return result
    }
}
