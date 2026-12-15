import Foundation

public struct PowerPointReader: DocumentReader {
    public let extensions = ["pptx", "pptm"]
    public init() {}

    public func read(_ url: URL) throws -> References {
        let package = try OfficePackage(url)
        let presentation = try package.optional("ppt/presentation.xml")
        let slides = try package.parts(in: "ppt/presentation.xml", list: "sldIdLst", type: "slide",
                                      fallbackPrefix: "ppt/slides/slide")
        guard !slides.isEmpty else { throw CheckError("未找到幻灯片") }
        var result = References()
        for path in slides {
            let slide = try package.read(path)
            guard slide.name == "sld" else { throw CheckError("幻灯片格式错误（\(path)）") }
            let layout = try package.linked(path, type: "slideLayout").first
            let master = try layout.flatMap { try package.linked($0, type: "slideMaster").first }
            let themePath = try master.flatMap { try package.linked($0, type: "theme").first }
            let theme = Theme(try package.optional(themePath ?? "ppt/theme/theme1.xml"))
            let layoutRoot = try layout.map { try package.read($0, cached: true) }
            let masterRoot = try master.map { try package.read($0, cached: true) }

            func placeholder(_ shape: Element?) -> Element? { shape?.path("nvSpPr","nvPr","ph") }
            func match(_ root: Element?, _ predicate: (Element) -> Bool) -> Element? {
                root?.path("cSld","spTree")?.children.first {
                    guard let ph = placeholder($0) else { return false }
                    return predicate(ph)
                }
            }
            func scan(_ node: Element, shape: Element?, body: Element?) {
                let shape = node.name == "sp" ? node : shape
                let body = node.name == "txBody" ? node : body
                if node.name == "p" {
                    let ph = placeholder(shape)
                    let layoutShape = ph.flatMap { target in
                        match(layoutRoot) { ($0["idx"] ?? "0") == (target["idx"] ?? "0") }
                    }
                    let kind = ph?["type"] ?? placeholder(layoutShape)?["type"] ?? "obj"
                    let title = ["title","ctrTitle"].contains(kind)
                    let style = ph == nil ? "otherStyle" : (title ? "titleStyle" : "bodyStyle")
                    let masterShape = ph == nil ? nil : match(masterRoot) {
                        $0["type"] == (title ? "title" : "body")
                    }
                    let props = node.child("pPr")
                    let level = "lvl\((Int(props?["lvl"] ?? "") ?? 0).clampedLevel)pPr"
                    let lists = [body?.child("lstStyle"), layoutShape?.path("txBody","lstStyle"),
                                 masterShape?.path("txBody","lstStyle"), masterRoot?.path("txStyles",style),
                                 presentation?.child("defaultTextStyle")]
                    var layers = [props?.child("defRPr")].compactMap { $0 }
                    for list in lists.compactMap({ $0 }) {
                        for key in [level,"defPPr"] {
                            if let layer = list.path(key,"defRPr") { layers.append(layer) }
                        }
                    }
                    let ref = [shape,layoutShape,masterShape].lazy.compactMap { $0?.path("style","fontRef")?["idx"] }.first
                    for run in node.children where run.name == "r" || run.name == "fld" {
                        guard let text = run.child("t")?.text else { continue }
                        let props = [run.child("rPr")].compactMap { $0 } + layers
                        let style = FontStyle(bold: ["1","true"].contains(props.lazy.compactMap { $0["b"] }.first),
                                              italic: ["1","true"].contains(props.lazy.compactMap { $0["i"] }.first))
                        for (script, characters) in Script.groups(text) {
                            func first(_ key: String) -> String? {
                                props.lazy.compactMap { $0.child(key)?["typeface"] }.first { !$0.isEmpty }
                            }
                            let lang = props.lazy.compactMap { $0["lang"] }.first
                            if let name = first(script.drawingKey) {
                                if name.hasPrefix("+mj-") || name.hasPrefix("+mn-") {
                                    let resolved = theme.resolve(name, script: script, language: lang)
                                    result.add(resolved ?? name, characters: characters, style: style)
                                } else { result.add(name, characters: characters, style: style) }
                            } else if let ref, ref == "major" || ref == "minor" {
                                if let name = theme.resolve(ref, script: script, language: lang) {
                                    result.add(name, characters: characters, style: style)
                                } else { result.warnings.insert("无法解析主题字体 \(ref)") }
                            } else { result.warnings.insert("部分文字无法确定对应字体，已跳过") }
                        }
                    }
                }
                for child in node.children { scan(child, shape: shape, body: body) }
            }
            scan(slide, shape: nil, body: nil)
        }
        for entry in presentation?.child("embeddedFontLst")?.children ?? [] {
            guard let family = entry.child("font")?["typeface"] else { continue }
            for face in result.usage.keys where face.key == fontKey(family) {
                result.embedded[face] = .unknown("暂不支持核验 PowerPoint 内嵌字体")
            }
        }
        return result
    }
}

private extension Int {
    var clampedLevel: Int { Swift.min(Swift.max(self, 0), 8) + 1 }
}
