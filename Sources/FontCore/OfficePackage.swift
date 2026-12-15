import Foundation
import ZIPFoundation

struct CheckError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

final class Element {
    let name: String
    let attributes: [String: String]
    var children: [Element] = []
    var text = ""

    init(_ name: String, _ attributes: [String: String] = [:]) {
        self.name = name
        self.attributes = attributes
    }

    subscript(_ key: String) -> String? { attributes[key] }
    func child(_ name: String) -> Element? { children.first { $0.name == name } }
    func path(_ names: String...) -> Element? { names.reduce(Optional(self)) { $0?.child($1) } }

}

private final class XMLTree: NSObject, XMLParserDelegate {
    private var stack = [Element("#")]
    private var count = 0

    func read(_ data: Data, path: String) throws -> Element {
        let parser = XMLParser(data: data)
        parser.shouldResolveExternalEntities = false
        parser.externalEntityResolvingPolicy = .never
        parser.delegate = self
        // UTF-16/32 markup includes zero bytes. Check before passing the XML to Foundation.
        let markup = data.prefix(4).contains(0) ? data.filter { $0 != 0 } : data
        guard markup.range(of: Data("<!DOCTYPE".utf8)) == nil,
              parser.parse(), parser.parserError == nil, stack.count == 1,
              let root = stack.first?.children.first else {
            throw CheckError("XML 损坏、包含 DTD 或超出解析限制（\(path)）")
        }
        return root
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        count += 1
        guard stack.count < 128, count < 600_000 else { parser.abortParsing(); return }
        func local(_ key: String) -> String { String(key.split(separator: ":").last ?? "") }
        var values = [String: String]()
        for (key, value) in attributes {
            values[local(key)] = value
            if key.contains(":") { values[key] = value }
        }
        let node = Element(local(name), values)
        stack.last?.children.append(node)
        stack.append(node)
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if let current = stack.last, current.name == "t" || current.name == "v" {
            current.text += string
        }
    }

    func parser(_ parser: XMLParser, foundCDATA data: Data) {
        self.parser(parser, foundCharacters: String(decoding: data, as: UTF8.self))
    }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?,
                qualifiedName: String?) {
        if stack.count > 1 { stack.removeLast() }
    }
}

final class OfficePackage {
    private let archive: Archive
    private var entries = [String: Entry]()
    private var remaining = 128 * 1024 * 1024
    private var cache = [String: Element]()

    init(_ url: URL) throws {
        do { archive = try Archive(url: url, accessMode: .read) }
        catch { throw CheckError("无法打开文档，请确认文件可读、未加密且为有效的 Office 文档") }
        for entry in archive where entry.type == .file {
            guard entries.count < 50_000, entries[entry.path] == nil else {
                throw CheckError("文档条目重复或过多")
            }
            entries[entry.path] = entry
        }
    }

    // A saved package can retain stale ZIP entries after the user removes slides or sheets.
    func parts(in main: String, list: String, type: String, fallbackPrefix prefix: String) throws -> [String] {
        if let refs = try optional(main)?.child(list) {
            let ids = Set(refs.children.compactMap { item in
                item.attributes.first { $0.key.hasSuffix(":id") }?.value
            })
            return try linked(main, type: type, ids: ids)
        }
        return entries.keys.filter {
            $0.hasPrefix(prefix) && $0.hasSuffix(".xml") && !$0.dropFirst(prefix.count).contains("/")
        }.sorted()
    }

    func read(_ path: String, cached: Bool = false) throws -> Element {
        if let existing = cache[path] { return existing }
        let root = try XMLTree().read(data(path), path: path)
        if cached { cache[path] = root }
        return root
    }

    func data(_ path: String) throws -> Data {
        guard let entry = entries[path] else { throw CheckError("文档缺少 \(path)") }
        let limit = min(32 * 1024 * 1024, remaining)
        let tooLarge = CheckError("文档部件超出大小限制（\(path)）")
        guard entry.uncompressedSize <= limit else { throw tooLarge }
        var data = Data()
        let crc = try archive.extract(entry) { chunk in
            guard chunk.count <= limit - data.count else { throw tooLarge }
            data.append(chunk)
        }
        guard crc == entry.checksum, data.count == entry.uncompressedSize else {
            throw CheckError("文档数据损坏（\(path)）")
        }
        remaining -= data.count
        return data
    }

    func optional(_ path: String) throws -> Element? {
        try entries[path] == nil ? nil : read(path, cached: true)
    }

    // Resolve internal OPC relationships only. Targets are keys in the ZIP, never filesystem URLs.
    func linked(_ path: String, type: String, ids: Set<String>? = nil, strict: Bool = false) throws -> [String] {
        let directory = (path as NSString).deletingLastPathComponent
        let rels = directory + "/_rels/" + (path as NSString).lastPathComponent + ".rels"
        guard let links = try optional(rels) else { return [] }
        let selected = links.children.filter { link in
            link["Type"]?.hasSuffix("/" + type) == true && (ids?.contains(link["Id"] ?? "") ?? true)
        }
        let targets = selected.compactMap { link -> String? in
            guard (link["TargetMode"] ?? "Internal") == "Internal",
                  let target = link["Target"], !target.isEmpty, !target.contains(":") else { return nil }
            var parts = target.hasPrefix("/") ? [] : directory.split(separator: "/").map(String.init)
            for part in target.split(separator: "/") {
                if part == ".." {
                    guard parts.popLast() != nil else { return nil }
                } else if part != "." { parts.append(String(part)) }
            }
            return parts.joined(separator: "/")
        }
        if strict && (targets.count != selected.count || links.name != "Relationships") {
            throw CheckError("内嵌字体或字体表关系无效")
        }
        return targets
    }
}
