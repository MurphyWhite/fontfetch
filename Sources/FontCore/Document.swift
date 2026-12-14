import Foundation

public struct References {
    public var names = Set<String>()
    public var warnings = Set<String>()
    public init() {}

    public mutating func add(_ value: String?) {
        guard let name = value?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return }
        guard name.count <= 150, name.rangeOfCharacter(from: .controlCharacters) == nil else {
            warnings.insert("已忽略异常字体名称")
            return
        }
        if name.hasPrefix("+") {
            warnings.insert("无法解析主题字体 \(name)")
        } else {
            names.insert(name)
        }
    }
}

public protocol DocumentReader {
    var extensions: [String] { get }
    func read(_ url: URL) throws -> References
}

enum Script: Hashable {
    case ascii, latin, east, complex

    static func used(in text: String) -> Set<Script> {
        var result = Set<Script>()
        for scalar in text.unicodeScalars where !scalar.properties.isWhitespace {
            switch scalar.value {
            case 0...127: result.insert(.ascii)
            case 0x2e80...0x9fff, 0xac00...0xd7ff, 0xf900...0xfaff, 0xff00...0xffef,
                 0x20000...0x323af: result.insert(.east)
            case 0x0590...0x0dff, 0xfb1d...0xfdff, 0xfe70...0xfeff: result.insert(.complex)
            default: result.insert(.latin)
            }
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
        let major = token.hasPrefix("major") || token.hasPrefix("+mj")
        guard let group = scheme?.child(major ? "majorFont" : "minorFont") else { return nil }
        let key: String
        switch token.lowercased() {
        case "majorascii","minorascii","majorhansi","minorhansi","+mj-lt","+mn-lt": key = "latin"
        case "majoreastasia","minoreastasia","+mj-ea","+mn-ea": key = "ea"
        case "majorbidi","minorbidi","+mj-cs","+mn-cs": key = "cs"
        default: key = script.drawingKey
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
        func scan(_ node: Element, inherited: [Element]) {
            if node.name == "del" || node.name == "moveFrom" { return }
            if node.name == "r" {
                let text = node.children.filter { $0.name == "t" }.map(\.text).joined()
                result.add(node.child("sym")?["font"])
                let direct = node.child("rPr")
                let layers = [direct].compactMap { $0 } + chain(direct?.child("rStyle")?["val"]) + inherited
                for script in Script.used(in: text) {
                    let keys: [String]
                    switch script {
                    case .ascii: keys = ["ascii", "hAnsi"]
                    case .latin: keys = ["hAnsi", "ascii"]
                    case .east: keys = ["eastAsia", "hAnsi", "ascii"]
                    case .complex: keys = ["cs", "hAnsi", "ascii"]
                    }
                    let lang = layers.lazy.compactMap { $0.child("lang")?[script == .east ? "eastAsia" : "bidi"] }.first
                    resolve: for key in keys {
                        for layer in layers {
                            guard let fonts = layer.child("rFonts") else { continue }
                            let explicit = fonts[key]
                            if let token = fonts[key + "Theme"] ?? fonts[key + "theme"] {
                                if let name = theme.resolve(token, script: script, language: lang ?? language) ?? explicit {
                                    result.add(name)
                                } else { result.warnings.insert("无法解析主题字体 \(token)") }
                                break resolve
                            } else if let explicit {
                                result.add(explicit)
                                break resolve
                            }
                        }
                    }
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
            for part in Set(try package.linked("word/document.xml", type: type)) {
                scan(try package.read(part), inherited: [])
            }
        }
        return result
    }
}
