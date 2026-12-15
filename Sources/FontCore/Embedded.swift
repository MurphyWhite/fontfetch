import CoreText
import Foundation

enum Embedded {
    case unknown(String)
    case verified(name: String, matches: Bool, subset: Bool, mapped: Set<UInt32>)
}

extension References {
    mutating func inspectWordFonts(in package: OfficePackage) {
        do {
            let paths = try package.linked("word/document.xml", type: "fontTable", strict: true)
            guard paths.count <= 1 else { throw CheckError("字体表关系不唯一") }
            let path = paths.first ?? "word/fontTable.xml"
            let root = try package.optional(path)
            if paths.isEmpty && root == nil { return }
            guard let table = root, table.name == "fonts" else {
                throw CheckError("缺少有效的字体表")
            }
            let slots: [String: FontStyle] = ["embedRegular": .regular, "embedBold": .bold,
                                               "embedItalic": .italic, "embedBoldItalic": .boldItalic]
            for font in table.children where font.name == "font" {
                guard let family = font["name"] else { continue }
                for link in font.children {
                    guard let style = slots[link.name] else { continue }
                    let face = Face(key: fontKey(family), style: style)
                    guard let characters = usage[face] else { continue }
                    guard embedded[face] == nil else {
                        embedded[face] = .unknown("同一字形样式有多个内嵌资源")
                        continue
                    }
                    do {
                        guard let id = link["id"], !id.isEmpty else { throw CheckError("缺少内嵌字体关系") }
                        let targets = try package.linked(path, type: "font", ids: [id], strict: true)
                        guard targets.count == 1 else { throw CheckError("内嵌字体关系无效") }
                        var data = try package.data(targets[0])
                        if let key = link["fontKey"] {
                            try deobfuscate(&data, key: key)
                        } else if targets[0].lowercased().hasSuffix(".odttf") {
                            throw CheckError("内嵌字体缺少密钥")
                        }
                        embedded[face] = try inspect(data, face: face, characters: characters,
                                                     subset: ["1","true","on"].contains(link["subsetted"]))
                    } catch { embedded[face] = .unknown(error.localizedDescription) }
                }
            }
        } catch { embeddingError = error.localizedDescription }
    }
}

// The GUID's hex bytes in reverse order are repeated over the first 32 bytes only.
private func deobfuscate(_ data: inout Data, key: String) throws {
    let value = key.hasPrefix("{") && key.hasSuffix("}") ? String(key.dropFirst().dropLast()) : key
    guard var uuid = UUID(uuidString: value)?.uuid, data.count >= 32 else {
        throw CheckError("内嵌字体密钥或长度无效")
    }
    withUnsafeBytes(of: &uuid) { bytes in
        for i in 0..<32 { data[i] ^= bytes[15 - i % 16] }
    }
}

private func inspect(_ data: Data, face: Face, characters: Set<UInt32>, subset: Bool) throws -> Embedded {
    // Bind to these bytes, never ask the font manager to look up a name or register the font.
    guard [Data([0,1,0,0]), Data("OTTO".utf8), Data("true".utf8)].contains(data.prefix(4)),
          let provider = CGDataProvider(data: data as CFData), let graphics = CGFont(provider) else {
        throw CheckError("无法读取内嵌字体")
    }
    let font = CTFontCreateWithGraphicsFont(graphics, 12, nil, nil)
    guard CTFontCopyTable(font, CTFontTableTag(kCTFontTableCmap), []) != nil,
          CTFontCopyTable(font, CTFontTableTag(kCTFontTableName), []) != nil,
          CTFontGetGlyphCount(font) > 1, !(CTFontCopyCharacterSet(font) as CharacterSet).isEmpty else {
        throw CheckError("内嵌字体缺少名称或字符映射")
    }
    // Word can replace family and full names with a generated subset ID.
    let family = CTFontCopyFamilyName(font) as String
    let postScript = CTFontCopyPostScriptName(font) as String
    let placeholder = family.hasPrefix("___WRD_EMBED_SUB_")
    let identity = placeholder ? postScript : family
    guard !identity.isEmpty, !identity.hasPrefix("___WRD_EMBED_SUB_"), identity.count <= 150,
          identity.rangeOfCharacter(from: .controlCharacters) == nil else {
        throw CheckError("无法识别内嵌字体身份")
    }
    var keys = [fontKey(identity)]
    if !placeholder, let localized = CTFontCopyLocalizedName(font, kCTFontFamilyNameKey, nil) as String? {
        keys.append(fontKey(localized))
    }
    return .verified(name: identity, matches: keys.contains(face.key) && font.style == face.style,
                     subset: subset, mapped: font.mapped(characters))
}

extension CTFont {
    var style: FontStyle {
        let traits = CTFontGetSymbolicTraits(self)
        return FontStyle(bold: traits.contains(.traitBold), italic: traits.contains(.traitItalic))
    }

    // Direct scalar-to-glyph mapping avoids the fallback fonts used by text layout.
    func mapped(_ characters: Set<UInt32>) -> Set<UInt32> {
        characters.filter { code in
            guard let scalar = Unicode.Scalar(code) else { return false }
            let units = Array(scalar.utf16)
            var glyphs = [CGGlyph](repeating: 0, count: units.count)
            CTFontGetGlyphsForCharacters(self, units, &glyphs, units.count)
            return glyphs[0] != 0
        }
    }
}
