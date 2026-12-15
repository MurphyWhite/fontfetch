import Foundation
import FontCore

let help = """
用法  fontfetch [--download] [--output 目录] [--json] 文件…
支持  docx、pptx、xlsx 及对应的 docm、pptm、xlsm
默认只在本机检查。--download 自动获取匹配的开放授权字体，不安装。
默认保存到 ~/Downloads/FontFetch。若只有旧版下载目录，则沿用该目录。
--output 需与 --download 一起使用。
退出码  0 已完成，1 文档或下载出错，2 参数错误
"""

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n" + help + "\n").utf8))
    exit(2)
}

var arguments = CommandLine.arguments.dropFirst().makeIterator()
var download = false
var json = false
var pathsOnly = false
var output: URL?
var files = [URL]()
while let argument = arguments.next() {
    if pathsOnly || !argument.hasPrefix("-") {
        files.append(URL(fileURLWithPath: argument))
        continue
    }
    switch argument {
    case "--": pathsOnly = true
    case "-h", "--help": print(help); exit(0)
    case "--download": download = true
    case "--json": json = true
    case "--output":
        guard let path = arguments.next(), !path.isEmpty, !path.hasPrefix("-") else { fail("请提供下载目录") }
        output = URL(fileURLWithPath: (path as NSString).expandingTildeInPath, isDirectory: true)
    default: fail("未知参数 \(argument)")
    }
}
guard !files.isEmpty else { fail("请选择文档") }
guard download || output == nil else { fail("--output 需与 --download 一起使用") }
let directory = download ? (output ?? Inspector.defaultFolder) : nil
let report = await Inspector().run(files, downloadTo: directory)
if json {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    print(String(decoding: try encoder.encode(report), as: UTF8.self))
} else {
    print("检查 \(files.count) 份文档，识别 \(report.findings.count) 种字体，待补齐 \(report.missing) 种")
    for item in report.findings {
        print("[\(item.status.title)] \(item.name)  \(item.detail)")
        for row in item.evidence ?? [] {
            print("  " + (files.count > 1 ? row.document + " · " : "") + row.reason)
        }
        if let file = item.file { print("  " + file) }
    }
    for warning in report.warnings { print("[提示] " + warning) }
    for error in report.errors { print("[错误] " + error) }
    if report.findings.contains(where: { $0.status == .available }) { print("添加 --download 可自动下载可用字体") }
    if report.findings.contains(where: { $0.file != nil }) { print("在 Finder 中双击字体文件，确认后用「字体册」安装。") }
}
exit(report.hasFailures ? 1 : 0)
