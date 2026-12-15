import Foundation
import FontCore
import ZIPFoundation

// Standalone so the tests also run on Macs with Command Line Tools and no XCTest SDK.
struct TestFailure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

var passed = 0
func expect(_ result: Bool, _ label: String) throws {
    if !result { throw TestFailure(label) }
    passed += 1
    print("✓ " + label)
}

let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
func fixture(_ filename: String, _ contents: [String: String], binary: [String: Data] = [:]) throws -> URL {
    let url = root.appendingPathComponent(filename)
    let archive = try Archive(url: url, accessMode: .create)
    for (key, data) in contents.mapValues({ Data($0.utf8) }).merging(binary, uniquingKeysWith: { _, data in data }) {
        try archive.addEntry(with: key, type: .file, uncompressedSize: Int64(data.count),
                             compressionMethod: .deflate) { offset, length in
            data.subdata(in: Int(offset)..<(Int(offset) + length))
        }
    }
    return url
}

let theme = """
<a:theme xmlns:a="urn:drawing"><a:themeElements><a:fontScheme>
<a:majorFont><a:latin typeface="Title Font"/></a:majorFont>
<a:minorFont><a:latin typeface="Body Font"/><a:ea typeface=""/>
<a:font script="Hans" typeface="宋体"/><a:font script="Hant" typeface="新細明體"/></a:minorFont>
</a:fontScheme></a:themeElements></a:theme>
"""
func word(_ fonts: [String]) -> String {
    let runs = fonts.map { "<r><rPr><rFonts ascii=\"\($0)\"/></rPr><t>Test</t></r>" }
    return "<document><body><p>" + runs.joined() + "</p></body></document>"
}

func runTests() async throws {
    let downloads = root.appendingPathComponent("default-folders", isDirectory: true)
    let current = downloads.appendingPathComponent("FontFetch", isDirectory: true)
    let legacy = downloads.appendingPathComponent("FontCheck", isDirectory: true)
    try expect(Inspector.defaultFolder(in: downloads) == current, "首次下载默认使用 FontFetch")
    try FileManager.default.createDirectory(at: legacy, withIntermediateDirectories: true)
    let marker = legacy.appendingPathComponent("keep.txt")
    try Data("keep".utf8).write(to: marker)
    try expect(Inspector.defaultFolder(in: downloads) == legacy, "仅有旧版目录时沿用 FontCheck")
    try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
    try expect(Inspector.defaultFolder(in: downloads) == current && (try Data(contentsOf: marker)) == Data("keep".utf8),
               "新旧目录并存时优先使用 FontFetch，保留旧文件")

    let doc = try fixture("例子.DOCX", [
        "word/document.xml": """
        <w:document xmlns:w="urn:word"><w:body>
        <w:p><w:pPr><w:pStyle w:val="Heading"/></w:pPr>
        <w:r><w:t>Hi中文</w:t></w:r>
        <w:r><w:rPr><w:rFonts w:ascii="Lato" w:eastAsia="Unused"/></w:rPr><w:t>Latin</w:t></w:r>
        <w:del><w:r><w:rPr><w:rFonts w:ascii="Deleted"/></w:rPr><w:t>old</w:t></w:r></w:del></w:p>
        <w:p><w:r><w:t>default</w:t></w:r></w:p></w:body></w:document>
        """,
        "word/styles.xml": """
        <styles><docDefaults><rPrDefault><rPr><rFonts ascii="Arial"/></rPr></rPrDefault></docDefaults>
        <style styleId="Heading"><basedOn val="Base"/><rPr><rFonts asciiTheme="majorAscii"/></rPr></style>
        <style styleId="Base"><rPr><rFonts eastAsiaTheme="minorEastAsia"/></rPr></style>
        <style styleId="Unused"><rPr><rFonts ascii="Unused"/></rPr></style></styles>
        """,
        "word/theme/theme1.xml": theme,
        "word/_rels/document.xml.rels": """
        <Relationships><Relationship Type="rel/header" Target="header1.xml"/>
        <Relationship Type="rel/header" TargetMode="External" Target="https://invalid/"/></Relationships>
        """,
        "word/header1.xml": "<hdr><p><r><rPr><rFonts ascii=\"Header\"/></rPr><t>H</t></r></p></hdr>"
    ])
    let wordRefs = try WordReader().read(doc)
    try expect(wordRefs.names == ["Title Font","宋体","Lato","Arial","Header"], "Word 继承、默认值、主题、中英文、页眉和未使用样式")

    let ppt = try fixture("slides.pptx", [
        "ppt/slides/slide1.xml": """
        <sld><cSld><spTree><sp><nvSpPr><nvPr><ph type="title"/></nvPr></nvSpPr>
        <txBody><p><r><t>Title</t></r><r><rPr lang="zh-TW"><ea typeface="+mn-ea"/></rPr><t>漢</t></r>
        <r><rPr><latin typeface="Lato"/></rPr><t>abc</t></r></p></txBody></sp></spTree></cSld></sld>
        """,
        "ppt/slides/_rels/slide1.xml.rels": "<Relationships><Relationship Type=\"rel/slideLayout\" Target=\"../slideLayouts/slideLayout2.xml\"/></Relationships>",
        "ppt/slideLayouts/slideLayout2.xml": "<sldLayout/>",
        "ppt/slideLayouts/_rels/slideLayout2.xml.rels": "<Relationships><Relationship Type=\"rel/slideMaster\" Target=\"../slideMasters/master.xml\"/></Relationships>",
        "ppt/slideMasters/master.xml": """
        <sldMaster><txStyles><titleStyle><lvl1pPr><defRPr><latin typeface="+mj-lt"/></defRPr></lvl1pPr></titleStyle>
        <bodyStyle><lvl1pPr><defRPr><latin typeface="Unused"/></defRPr></lvl1pPr></bodyStyle></txStyles></sldMaster>
        """,
        "ppt/slideMasters/_rels/master.xml.rels": "<Relationships><Relationship Type=\"rel/theme\" Target=\"../theme/theme2.xml\"/></Relationships>",
        "ppt/theme/theme2.xml": theme
    ])
    try expect(try PowerPointReader().read(ppt).names == ["Title Font","新細明體","Lato"], "PowerPoint 母版、分级样式、繁体主题和直接格式")

    let xls = try fixture("book.xlsx", [
        "xl/workbook.xml": """
        <workbook xmlns:r="urn:rel"><sheets><sheet r:id="id1"/></sheets></workbook>
        """,
        "xl/_rels/workbook.xml.rels": """
        <Relationships><Relationship Id="id1" Type="rel/worksheet" Target="/xl/worksheets/sheet1.xml"/>
        <Relationship Id="id2" Type="rel/worksheet" Target="worksheets/sheet2.xml"/></Relationships>
        """,
        "xl/worksheets/sheet2.xml": "<worksheet><sheetData><row><c s=\"1\"><v>5</v></c></row></sheetData></worksheet>",
        "xl/styles.xml": """
        <styleSheet><fonts><font><name val="Default"/></font><font><name val="Unused"/></font>
        <font><name val="Stored"/><scheme val="minor"/></font></fonts>
        <cellXfs><xf fontId="0"/><xf fontId="1"/><xf fontId="2"/></cellXfs></styleSheet>
        """,
        "xl/sharedStrings.xml": """
        <sst><si><r><rPr><rFont val="Rich"/></rPr><t>rich</t></r></si>
        <si><r><rPr><rFont val="Unused"/></rPr><t>unused</t></r></si></sst>
        """,
        "xl/worksheets/sheet1.xml": """
        <worksheet><sheetData><row><c><v>123</v></c><c s="1"/><c s="1" t="s"><v>0</v></c>
        <c s="2"><f>1+2</f></c><c t="inlineStr"><is><r><rPr><rFont val="Inline"/></rPr><t>x</t></r></is></c>
        </row></sheetData></worksheet>
        """,
        "xl/theme/theme1.xml": theme
    ])
    try expect(try ExcelReader().read(xls).names == ["Default","Rich","Inline","Body Font"], "Excel 样式、公式、共享与内联富文本、空白单元格及已移除的工作表")

    let inventory = MacFonts(names: ["SimSun", "Arial"])
    try expect(inventory.contains("@宋体") && inventory.contains("ARIAL") && !inventory.contains("Arial Narrow"), "别名、大小写和精确匹配")
    try expect(MacFonts().contains("Helvetica"), "本机 Core Text 字体枚举")
    let inspector = Inspector(fonts: inventory)
    let report = await inspector.run([doc, ppt, xls])
    let lato = report.findings.first { $0.name == "Lato" }
    try expect(lato?.documents.count == 2 && lato?.status == .available && report.missing == report.findings.count - 3, "跨文档去重、离线识别")
    try expect(report.findings.first { $0.name == "Header" }?.status == .manual, "无授权来源时不替换")

    try expect(report.findings.first { $0.name == "Body Font" }?.status == .unknown,
               "无缓存公式不虚构用字、不计入缺失")
    try await coverageTests()

    let broken = try fixture("bad.docx", ["word/document.xml": "<document><body></document>"])
    let entity = try fixture("dtd.docx", ["word/document.xml": "<!DOCTYPE document><document/>"])
    let bad = await inspector.run([broken, entity, root.appendingPathComponent("missing.docx"), root.appendingPathComponent("old.xls"), xls])
    try expect(bad.errors.count == 4 && bad.findings.count == 4, "错误隔离、拒绝 DTD、损坏和旧格式")
    let unresolved = try fixture("unknown.pptx", ["ppt/slides/slide1.xml": "<sld><p><r><rPr><latin typeface=\"+mn-lt\"/></rPr><t>abc</t></r></p></sld>"])
    let refs = try PowerPointReader().read(unresolved)
    try expect(refs.names.isEmpty && !refs.warnings.isEmpty, "无法解析的主题不作为字体下载")

    let sample = try fixture("download.docx", ["word/document.xml": word(["Lato"])])
    let output = root.appendingPathComponent("downloads")
    let invalid = GoogleFonts { _, _ in Data("invalid".utf8) }
    let offline = Inspector(fonts: inventory, sources: [invalid])
    let failed = await offline.run([sample], downloadTo: output)
    try expect(failed.hasFailures && !FileManager.default.fileExists(atPath: output.path), "拒绝损坏下载，不残留文件")
    let existing = root.appendingPathComponent("existing")
    let folder = existing.appendingPathComponent("lato")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("Lato-Regular.ttf")
    try Data("keep".utf8).write(to: file)
    let conflict = await offline.run([sample], downloadTo: existing)
    let preserved = try Data(contentsOf: file)
    try expect(conflict.hasFailures && preserved == Data("keep".utf8), "已存在的文件不覆盖")

    if CommandLine.arguments.contains("--live") {
        let live = try fixture("live.docx", ["word/document.xml": word(["Lato","Roboto","Ma Shan Zheng","Noto Sans SC"])])
        let downloaded = await inspector.run([live], downloadTo: output)
        for row in downloaded.findings { print(row.name, row.status.title, row.detail) }
        try expect(downloaded.findings.count == 4 && downloaded.findings.allSatisfy { $0.status == .downloaded }, "真实下载、Git 对象校验、字体名称及许可文件")
        let cached = await offline.run([live], downloadTo: output)
        try expect(cached.findings.count == 4 && cached.findings.allSatisfy { $0.status == .cached }, "离线复用已校验的字体及许可")
        let mismatch = try fixture("wrong.docx", ["word/document.xml": word(["La to"])])
        let wrong = await offline.run([mismatch], downloadTo: output)
        try expect(wrong.hasFailures && wrong.findings.first?.detail.contains("家族名") == true, "拒绝内部家族名不一致的字体")
    }
}

do {
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: root) }
    try await runTests()
    print("\(passed) 项通过")
} catch {
    print("测试失败  \(error)")
    exit(1)
}
