import Foundation
import FontCore

private final class Recorder: FontSource {
    var lookups = [String]()
    var saves = [String]()

    func lookup(_ family: String) -> FontDownload? {
        lookups.append(family)
        return FontDownload(source: "离线测试", size: 1) { folder in
            self.saves.append(family)
            return (folder.appendingPathComponent("test.ttf"), false)
        }
    }
}

private struct PartialInventory: FontInventory {
    func contains(_ name: String) -> Bool { true }
    func covered(_ name: String, style: FontStyle, characters: Set<UInt32>) -> Set<UInt32>? {
        characters.intersection([0x4e2d])
    }
}

private struct Declarations: DocumentReader {
    let extensions = ["test"]
    func read(_ url: URL) -> References {
        var refs = References()
        refs.add("Lato")
        return refs
    }
}

func coverageTests() async throws {
    // Only the test machine's standard macOS font is read, with no font data in the repository.
    let dir = URL(fileURLWithPath: "/System/Library/Fonts/Supplemental")
    let regular = try Data(contentsOf: dir.appendingPathComponent("Arial.ttf"))
    let bold = try Data(contentsOf: dir.appendingPathComponent("Arial Bold.ttf"))
    func embedded(_ filename: String, family: String = "Arial", text: String = "AA",
                  bytes: Data? = nil, external: Bool = false, slot: String = "Regular",
                  runStyle: String = "", key: String = "{00010203-0405-0607-0809-0A0B0C0D0E0F}") throws -> URL {
        var data = bytes ?? regular
        for i in 0..<min(32, data.count) { data[i] ^= UInt8(15 - i % 16) }
        return try fixture(filename + ".docx", [
            "word/document.xml": """
            <document><body><p><r><rPr><rFonts ascii="\(family)" eastAsia="\(family)"/>\(runStyle)</rPr>
            <t> \(text) </t></r></p></body></document>
            """,
            "word/_rels/document.xml.rels": """
            <Relationships><Relationship Id="t" Type="rel/fontTable" Target="meta/type.xml"/></Relationships>
            """,
            "word/meta/type.xml": """
            <fonts xmlns:r="urn:r"><font name="\(family)"><altName val="Arial"/>
            <embed\(slot) r:id="f" fontKey="\(key)" subsetted="1"/></font>
            <font name="Unused"><embedRegular r:id="none"/></font></fonts>
            """,
            "word/meta/_rels/type.xml.rels": """
            <Relationships><Relationship Id="f" Type="rel/font" Target="../fonts/test.odttf"
              \(external ? "TargetMode=\"External\"" : "")/></Relationships>
            """
        ], binary: ["word/fonts/test.odttf": data])
    }

    let output = root.appendingPathComponent("fake")
    let source = Recorder()
    let inspector = Inspector(fonts: MacFonts(names: []), sources: [source])
    let complete = try embedded("complete")
    let covered = await inspector.run([complete], downloadTo: output)
    let evidence = covered.findings.first?.evidence?.first
    try expect(covered.findings.count == 1 && covered.findings.first?.status == .embedded &&
               evidence?.subset == true && evidence?.used == 1 && evidence?.embeddedMapped == 1 &&
               evidence?.matches == true && covered.missing == 0, "内存解混淆、去重、子集覆盖和非标准字体表路径")
    let wrong = try embedded("wrong-family", family: "Lato")
    let mismatch = await inspector.run([wrong])
    let details = mismatch.findings.first?.evidence?.first
    try expect(details?.embeddedName == "Arial" && details?.matches == false && details?.embeddedMapped == 1 &&
               details?.missing == 1 && mismatch.findings.first?.status == .available && source.saves.isEmpty,
               "不采信文档自报的别名，错配且映射完整仍需补齐，离线不保存")
    source.lookups.removeAll()
    let corrupt = try embedded("damaged", bytes: Data(repeating: 0, count: 40))
    let external = try embedded("external", external: true)
    let invalid = try embedded("invalid", key: "bad")
    let uncertain = await inspector.run([corrupt, external, invalid], downloadTo: output)
    try expect(uncertain.findings.first?.status == .unknown && uncertain.missing == 0 &&
               uncertain.findings.first?.evidence?.filter { $0.result == .unknown }.count == 3,
               "损坏文件、外部关系与无效密钥仅提示待核实")
    let declaration = await Inspector(readers: [Declarations()], fonts: MacFonts(names: []), sources: [source])
        .run([root.appendingPathComponent("declared.test")], downloadTo: output)
    try expect(declaration.findings.first?.status == .unknown && declaration.missing == 0,
               "旧读取器只报告名称时不自动下载")
    let partial = try embedded("partial", text: "A中")
    let combined = await Inspector(fonts: PartialInventory(), sources: [source]).run([partial], downloadTo: output)
    try expect(combined.missing == 0 && combined.findings.first?.status == .embedded &&
               combined.findings.first?.evidence?.first?.localCovered == 1, "本机与同文档内嵌可互补")
    let local = await Inspector(fonts: MacFonts(names: ["Lato", "Arial"]), sources: [source])
        .run([wrong, corrupt], downloadTo: output)
    try expect(local.findings.allSatisfy { $0.status == .installed }, "本机覆盖时不受错误内嵌影响")
    let boldDoc = try embedded("bold", bytes: bold, slot: "Bold", runStyle: "<b/>")
    let styled = await inspector.run([boldDoc], downloadTo: output)
    try expect(styled.findings.first?.status == .embedded &&
               styled.findings.first?.evidence?.first?.style == .bold, "粗体用字核对粗体资源")
    try expect(source.lookups.isEmpty && source.saves.isEmpty, "完整、未知、仅声明均不查询或调用下载源")

    let incomplete = await inspector.run([partial], downloadTo: output)
    let gap = incomplete.findings.first?.evidence?.first
    try expect(gap?.used == 2 && gap?.embeddedMapped == 1 && gap?.missing == 1 &&
               incomplete.findings.first?.status == .downloaded && source.saves == ["Arial"],
               "直接映射未回退到系统中文字体，确有缺字触发下载")
    let unembedded = try fixture("plain.docx", ["word/document.xml": word(["Arial"])])
    let mixed = await inspector.run([complete, unembedded, corrupt, partial, unembedded], downloadTo: output)
    try expect(mixed.missing == 1 && mixed.findings.first?.documents.count == 4 &&
               mixed.findings.first?.evidence?.map(\.result) == [.embedded, .missing, .unknown, .missing] &&
               source.saves == ["Arial","Arial"], "跨文件不借用内嵌，同名的确切缺口只下载一次")
    let fakeBold = try embedded("fake-bold", slot: "Bold", runStyle: "<b/>")
    let styles = await inspector.run([fakeBold, wrong], downloadTo: output)
    try expect(styles.missing == 2 && styles.findings.allSatisfy { $0.evidence?.first?.matches == false }
               && source.saves.suffix(2) == ["Arial","Lato"], "真实字重不符和冒用名称均触发补齐")

    let live = MacFonts()
    try expect(live.covered("Arial", style: .regular, characters: [65,0x4e2d]) == [65],
               "本机清单按真实字形校验，不借用其他家族")
    let filtered = try fixture("filtered.docm", [
        "word/document.xml": """
        <document><p><r><rPr><rFonts ascii="Blank"/></rPr><t>   </t></r>
        <r><rPr><rFonts ascii="Hidden"/><vanish/></rPr><t>H</t></r>
        <r><rPr><rStyle val="East"/></rPr><t>中—中</t></r>
        <r><footnoteReference id="1"/></r></p></document>
        """,
        "word/styles.xml": """
        <styles><style styleId="East"><basedOn val="Base"/><rPr><rFonts hint="eastAsia"/></rPr></style>
        <style styleId="Base"><rPr><rFonts hAnsi="Unused" eastAsia="SimSun"/></rPr></style></styles>
        """,
        "word/_rels/document.xml.rels": """
        <Relationships><Relationship Type="rel/header" Id="unused" Target="stale.xml"/>
        <Relationship Type="rel/footnotes" Target="notes.xml"/></Relationships>
        """,
        "word/notes.xml": """
        <footnotes><footnote id="1">\(word(["宋体"]))</footnote><footnote id="2">\(word(["Unused"]))</footnote></footnotes>
        """
    ])
    let filteredReport = await inspector.run([filtered])
    try expect(filteredReport.findings.count == 1 && filteredReport.findings.first?.evidence?.first?.used == 6,
               "隐藏和空白文字、失效页眉及未引用脚注不计，继承东亚标点并合并别名")
    let sheet = try fixture("empty.xlsm", [
        "xl/styles.xml": "<styleSheet><fonts><font><name val=\"Unused\"/></font></fonts></styleSheet>",
        "xl/worksheets/sheet1.xml": "<worksheet><sheetData><row><c><is><t> </t></is></c></row></sheetData></worksheet>"
    ])
    let deck = try fixture("embedded.pptm", [
        "ppt/presentation.xml": "<presentation><embeddedFontLst><embeddedFont><font typeface=\"Lato\"/></embeddedFont></embeddedFontLst></presentation>",
        "ppt/slides/slide1.xml": "<sld><p><r><rPr><latin typeface=\"Lato\"/></rPr><t>test</t></r></p></sld>"
    ])
    let ambiguous = try fixture("ambiguous.docx", [
        "word/document.xml": """
        <document><p><r><rPr><rFonts ascii="Lato"/></rPr><t>中</t></r>
        <r><rPr><rFonts asciiTheme="unknown" ascii="Roboto"/></rPr><t>Text</t></r></p></document>
        """
    ])
    let badTable = try fixture("bad-table.docx", [
        "word/document.xml": word(["Lato"]),
        "word/_rels/document.xml.rels": """
        <Relationships><Relationship Id="bad" Type="rel/fontTable" TargetMode="External" Target="table.xml"/></Relationships>
        """
    ])
    let previous = source.lookups
    let office = await inspector.run([sheet,deck], downloadTo: output)
    try expect(office.findings.count == 1 && office.findings.first?.status == .unknown &&
               office.findings.first?.evidence?.first?.used == 3 && source.lookups == previous,
               "空白表格、暂不能核验的幻灯片内嵌字体不触发下载")
    let unclear = await inspector.run([ambiguous, badTable], downloadTo: output)
    try expect(unclear.missing == 0 && source.lookups == previous && !unclear.warnings.isEmpty &&
               unclear.findings.contains { $0.status == .unknown },
               "不借用未使用的西文字体槽，不信任未解析主题和无效字体表关系")
    let json = try JSONEncoder().encode(mixed)
    let decoded = try JSONDecoder().decode(Report.self, from: json)
    try expect(decoded.missing == 1 && decoded.findings.first?.evidence?.count == 4,
               "JSON 保留每份文档的核验结果")
}
