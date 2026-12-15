import Foundation

public struct Evidence: Codable {
    public enum Result: String, Codable {
        case installed, embedded, missing, unknown
    }

    public let document: String
    public let style: FontStyle
    public let used: Int
    public let localCovered: Int?
    public let embeddedName: String?
    public let subset: Bool?
    public let matches: Bool?
    public let embeddedMapped: Int?
    public let embeddedMissing: Int?
    public let missing: Int?
    public let result: Result
    public let reason: String

    init(document: String, style: FontStyle, characters: Set<UInt32>, local: Set<UInt32>?, embedded: Embedded?) {
        self.document = document
        self.style = style
        used = characters.count
        let available = local?.intersection(characters)
        localCovered = available?.count
        var remaining = characters.subtracting(available ?? [])
        var details = [String]()
        if style != .regular { details.append(style.title) }
        if characters.isEmpty {
            details.append("无可核验的实际用字")
        } else {
            details.append("用字 \(used) 个")
            if let localCovered {
                if localCovered > 0 { details.append("本机覆盖 \(localCovered)/\(used)") }
            } else { details.append("本机覆盖未知") }
        }
        var uncertain = available == nil
        if case .verified(let name, let match, let isSubset, let mapped) = embedded {
            embeddedName = name
            matches = match
            subset = isSubset
            embeddedMapped = mapped.count
            embeddedMissing = used - mapped.count
            let kind = isSubset ? "内嵌子集" : "内嵌字体"
            if match {
                remaining.subtract(mapped)
                details.append("\(kind)覆盖 \(mapped.count)/\(used)")
            } else {
                details.append("\(kind)为 \(name)，字体或样式不符")
                details.append("映射 \(mapped.count)/\(used)，缺 \(used - mapped.count) 个，不计入覆盖")
            }
        } else {
            embeddedName = nil
            matches = nil
            subset = nil
            embeddedMapped = nil
            embeddedMissing = nil
            if case .unknown(let problem) = embedded {
                uncertain = true
                details.append(problem)
            }
        }
        if characters.isEmpty || (!remaining.isEmpty && uncertain) {
            result = .unknown
            missing = nil
            details.append("暂不下载")
        } else if remaining.isEmpty {
            result = localCovered == used ? .installed : .embedded
            missing = 0
        } else {
            result = .missing
            missing = remaining.count
            if matches != false {
                details.append("仍需补齐 \(remaining.count) 个")
            }
        }
        reason = details.joined(separator: " · ")
    }
}

extension References {
    func evidence(for name: String, document: String, fonts: FontInventory) -> [Evidence] {
        let key = fontKey(name)
        var rows = [Evidence]()
        for style in FontStyle.allCases {
            let face = Face(key: key, style: style)
            guard let characters = usage[face], !characters.isEmpty else { continue }
            rows.append(Evidence(document: document, style: style, characters: characters,
                                 local: fonts.covered(name, style: style, characters: characters),
                                 embedded: embedded[face] ?? embeddingError.map(Embedded.unknown)))
        }
        if rows.isEmpty {
            rows.append(Evidence(document: document, style: .regular, characters: [], local: nil, embedded: nil))
        }
        return rows
    }
}
