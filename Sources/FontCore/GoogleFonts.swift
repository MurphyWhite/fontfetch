import CoreText
import CryptoKit
import Foundation

private final class NoRedirect: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

public struct GoogleFonts: FontSource {
    private struct Entry {
        let revision: String
        let folder: String
        let filename: String
        let size: Int
        let fontID: String
        let licenseID: String
    }

    private static let index: [String: Entry] = {
        let bundle = Bundle.main.bundleURL.pathExtension == "app" ? Bundle.main : Bundle.module
        let url = bundle.url(forResource: "catalog", withExtension: "tsv")
        guard let url, let data = try? String(contentsOf: url, encoding: .utf8) else { return [:] }
        let lines = data.split(separator: "\n")
        guard let revision = lines.first else { return [:] }
        var result = [String: Entry]()
        for line in lines.dropFirst() {
            let fields = line.split(separator: "\t").map(String.init)
            guard fields.count == 5, let size = Int(fields[2]) else { continue }
            let entry = Entry(revision: String(revision), folder: fields[0], filename: fields[1],
                              size: size, fontID: fields[3], licenseID: fields[4])
            result[entry.folder] = entry
        }
        return result
    }()

    private let fetch: (URL, Int) async throws -> Data

    public init() {
        fetch = { url, limit in
            var request = URLRequest(url: url, timeoutInterval: 45)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (file, response) = try await URLSession.shared.download(for: request, delegate: NoRedirect())
            defer { try? FileManager.default.removeItem(at: file) }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, response.url == url else {
                throw CheckError("字体源请求失败（HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)）")
            }
            return try Self.read(file, limit: limit)
        }
    }

    package init(fetch: @escaping (URL, Int) async throws -> Data) { self.fetch = fetch }

    public func lookup(_ family: String) -> FontDownload? {
        let key = fontKey(family).replacingOccurrences(of: " ", with: "")
        guard let entry = Self.index[key] else { return nil }
        return FontDownload(source: "Google Fonts · SIL OFL", size: entry.size) { directory in
            let fm = FileManager.default
            let folder = directory.appendingPathComponent(entry.folder, isDirectory: true)
            let font = folder.appendingPathComponent(entry.filename)
            let license = folder.appendingPathComponent("OFL.txt")
            let cached = fm.fileExists(atPath: folder.path)
            func load(_ file: URL, limit: Int, id: String) async throws -> Data {
                let data: Data
                if cached {
                    guard (try folder.resourceValues(forKeys: [.isSymbolicLinkKey])).isSymbolicLink != true,
                          let existing = try? Self.read(file, limit: limit) else {
                        throw CheckError("目录已存在且内容不完整，已保留原文件（\(folder.path)）")
                    }
                    data = existing
                } else {
                    let root = URL(string: "https://raw.githubusercontent.com/google/fonts/")!
                    let url = root.appendingPathComponent(entry.revision).appendingPathComponent("ofl")
                        .appendingPathComponent(entry.folder).appendingPathComponent(file.lastPathComponent)
                    data = try await fetch(url, limit)
                }
                guard data.count <= limit, Self.gitID(data) == id else {
                    throw CheckError(cached ? "已有文件校验失败，未覆盖（\(file.path)）" : "下载内容与固定版本不符")
                }
                return data
            }

            let bytes = try await load(font, limit: entry.size, id: entry.fontID)
            guard bytes.count == entry.size, let descriptor = CTFontManagerCreateFontDescriptorFromData(bytes as CFData),
                  let actual = CTFontDescriptorCopyAttribute(descriptor, kCTFontFamilyNameAttribute) as? String,
                  fontKey(actual) == fontKey(family) else {
                throw CheckError("字体格式或内部家族名不匹配，已跳过")
            }
            let terms = try await load(license, limit: 128 * 1024, id: entry.licenseID)
            if !cached {
                let stage = directory.appendingPathComponent("." + UUID().uuidString, isDirectory: true)
                try fm.createDirectory(at: stage, withIntermediateDirectories: true)
                defer { try? fm.removeItem(at: stage) }
                try bytes.write(to: stage.appendingPathComponent(entry.filename), options: .withoutOverwriting)
                try terms.write(to: stage.appendingPathComponent("OFL.txt"), options: .withoutOverwriting)
                try fm.moveItem(at: stage, to: folder)
            }
            return (font, cached)
        }
    }

    private static func read(_ file: URL, limit: Int) throws -> Data {
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true,
              let size = info.fileSize, size <= limit else { throw CheckError("文件大小或类型不符合预期") }
        return try Data(contentsOf: file)
    }

    // Compare against the pinned repository's Git blob IDs, including Git's object header.
    private static func gitID(_ data: Data) -> String {
        var hasher = Insecure.SHA1()
        hasher.update(data: Data("blob \(data.count)\0".utf8))
        hasher.update(data: data)
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
