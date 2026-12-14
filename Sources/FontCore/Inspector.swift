import CoreText
import Foundation

public protocol FontInventory {
    func contains(_ name: String) -> Bool
}

public struct MacFonts: FontInventory {
    private let installed: Set<String>

    public init() {
        var names = CTFontManagerCopyAvailableFontFamilyNames() as? [String] ?? []
        let collection = CTFontCollectionCreateFromAvailableFonts(nil)
        let descriptors = CTFontCollectionCreateMatchingFontDescriptors(collection) as? [CTFontDescriptor] ?? []
        for descriptor in descriptors {
            for key in [kCTFontFamilyNameAttribute, kCTFontDisplayNameAttribute, kCTFontNameAttribute] {
                if let value = CTFontDescriptorCopyAttribute(descriptor, key) as? String { names.append(value) }
                if let value = CTFontDescriptorCopyLocalizedAttribute(descriptor, key, nil) as? String { names.append(value) }
            }
        }
        self.init(names: names)
    }

    public init(names: [String]) { installed = Set(names.map(fontKey)) }
    public func contains(_ name: String) -> Bool { installed.contains(fontKey(name)) }
}

private let aliases = [
    "宋体": "simsun", "新宋体": "nsimsun", "黑体": "simhei", "楷体": "kaiti", "仿宋": "fangsong",
    "微软雅黑": "microsoft yahei", "微軟正黑體": "microsoft jhenghei", "細明體": "mingliu",
    "新細明體": "pmingliu", "標楷體": "dfkai-sb", "苹方-简": "pingfang sc", "蘋方-繁": "pingfang tc",
    "华文黑体": "stheiti", "华文宋体": "stsong", "华文楷体": "stkaiti", "华文仿宋": "stfangsong",
    "站酷快乐体": "zcool kuaile", "站酷小薇体": "zcool xiaowei", "站酷庆科黄油体": "zcool qingke huangyou"
]

func fontKey(_ name: String) -> String {
    let key = name.precomposedStringWithCanonicalMapping.lowercased()
        .drop(while: { $0 == "@" }).split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    return aliases[key] ?? key
}

public enum Status: String, Codable {
    case installed, available, manual, downloaded, cached, failed

    public var title: String {
        switch self {
        case .installed: return "已安装"
        case .available: return "可下载"
        case .manual: return "需手动获取"
        case .downloaded: return "已下载"
        case .cached: return "已在下载目录"
        case .failed: return "下载失败"
        }
    }
}

public struct Finding: Codable, Identifiable {
    public var id: String { name }
    public let name: String
    public let documents: [String]
    public let status: Status
    public let detail: String
    public let file: String?
}

public struct Report: Codable {
    public var findings: [Finding] = []
    public var errors: [String] = []
    public var warnings: [String] = []
    public var missing: Int { findings.filter { $0.status != .installed }.count }
    public var hasFailures: Bool { !errors.isEmpty || findings.contains { $0.status == .failed } }
    public init() {}
}

public protocol FontSource {
    func lookup(_ family: String) -> FontDownload?
}

public struct FontDownload {
    let source: String
    let size: Int
    let save: (URL) async throws -> (file: URL, cached: Bool)

    public init(source: String, size: Int, save: @escaping (URL) async throws -> (URL, Bool)) {
        self.source = source
        self.size = size
        self.save = save
    }
}

public struct Inspector {
    public static let readers: [DocumentReader] = [WordReader(), PowerPointReader(), ExcelReader()]
    public static var defaultFolder: URL {
        defaultFolder(in: FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0])
    }

    package static func defaultFolder(in downloads: URL) -> URL {
        let current = downloads.appendingPathComponent("FontFetch", isDirectory: true)
        let legacy = downloads.appendingPathComponent("FontCheck", isDirectory: true)
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        if !fm.fileExists(atPath: current.path),
           fm.fileExists(atPath: legacy.path, isDirectory: &isDirectory), isDirectory.boolValue {
            return legacy
        }
        return current
    }

    private let readers: [DocumentReader]
    private let fonts: FontInventory
    private let sources: [FontSource]

    public init(readers: [DocumentReader] = Inspector.readers, fonts: FontInventory = MacFonts(),
                sources: [FontSource] = [GoogleFonts()]) {
        self.readers = readers
        self.fonts = fonts
        self.sources = sources
    }

    public func run(_ files: [URL], downloadTo directory: URL? = nil,
                    progress: (String) -> Void = { _ in }) async -> Report {
        var report = Report()
        var references = [String: Set<String>]()
        var names = [String: String]()
        for file in files {
            progress("正在检查 " + file.lastPathComponent)
            do {
                guard let reader = readers.first(where: { $0.extensions.contains(file.pathExtension.lowercased()) }) else {
                    throw CheckError("不支持此格式，请另存为 .docx、.pptx 或 .xlsx")
                }
                let refs = try reader.read(file)
                for name in refs.names.sorted() {
                    let key = fontKey(name)
                    references[key, default: []].insert(file.path)
                    names[key] = names[key] ?? name
                }
                if refs.names.isEmpty { report.warnings.append("\(file.lastPathComponent) 未找到可识别的字体引用") }
                for warning in refs.warnings.sorted() { report.warnings.append("\(file.lastPathComponent) · \(warning)") }
            } catch { report.errors.append("\(file.path) · \(error.localizedDescription)") }
        }
        var budget = 150 * 1024 * 1024
        var count = 0
        for key in references.keys.sorted() {
            guard let name = names[key], let paths = references[key] else { continue }
            func record(_ status: Status, _ detail: String, file: URL? = nil) {
                report.findings.append(Finding(name: name, documents: paths.sorted(), status: status,
                                               detail: detail, file: file?.path))
            }
            if fonts.contains(name) { record(.installed, "本机可用"); continue }
            guard let plan = sources.lazy.compactMap({ $0.lookup(name) }).first else {
                record(.manual, "未找到同名开放授权字体，请向文档提供者或字体厂商获取")
                continue
            }
            guard let directory else { record(.available, plan.source); continue }
            guard count < 30, plan.size >= 0, plan.size <= budget else {
                record(.failed, "超出单次下载上限，请分批检查")
                continue
            }
            count += 1
            budget -= plan.size
            progress("正在获取 " + name)
            do {
                let saved = try await plan.save(directory)
                record(saved.cached ? .cached : .downloaded, plan.source + " · 尚未安装", file: saved.file)
            } catch { record(.failed, error.localizedDescription) }
        }
        report.findings.sort { ($0.status == .installed ? 1 : 0, $0.name) < ($1.status == .installed ? 1 : 0, $1.name) }
        return report
    }
}
