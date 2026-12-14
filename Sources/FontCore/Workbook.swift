import Foundation

public struct ExcelReader: DocumentReader {
    public let extensions = ["xlsx", "xlsm"]
    public init() {}

    public func read(_ url: URL) throws -> References {
        let package = try OfficePackage(url)
        let sheets = try package.parts(in: "xl/workbook.xml", list: "sheets", type: "worksheet",
                                      fallbackPrefix: "xl/worksheets/sheet")
        guard !sheets.isEmpty else { throw CheckError("未找到工作表") }
        let styles = try package.optional("xl/styles.xml")
        let fonts = styles?.child("fonts")?.children ?? []
        let formats = styles?.child("cellXfs")?.children ?? []
        let bases = styles?.child("cellStyleXfs")?.children ?? []
        let strings = try package.optional("xl/sharedStrings.xml")?.children.filter { $0.name == "si" } ?? []
        let theme = Theme(try package.optional("xl/theme/theme1.xml"))
        var result = References()

        func record(_ font: Element?, _ text: String) {
            let name = font?.child("rFont")?["val"] ?? font?.child("name")?["val"]
            if let scheme = font?.child("scheme")?["val"], ["major","minor"].contains(scheme) {
                for script in Script.used(in: text) {
                    if let resolved = theme.resolve(scheme, script: script) ?? name { result.add(resolved) }
                    else { result.warnings.insert("无法解析主题字体 \(scheme)") }
                }
            } else { result.add(name) }
        }

        for path in sheets {
            let sheet = try package.read(path)
            guard sheet.name == "worksheet" else { throw CheckError("工作表格式错误（\(path)）") }
            let columns = sheet.child("cols")?.children ?? []
            for row in sheet.child("sheetData")?.children ?? [] where row.name == "row" {
                for cell in row.children where cell.name == "c" {
                    let value = cell.child("v")?.text ?? ""
                    guard !value.isEmpty || cell.child("f") != nil || cell.child("is") != nil else { continue }
                    var style = cell["s"] ?? row["s"]
                    if style == nil, !columns.isEmpty, let address = cell["r"] {
                        var column = 0
                        for byte in address.utf8.prefix(3) where (65...90).contains(byte) {
                            column = 26 * column + Int(byte) - 64
                        }
                        style = columns.last {
                            (Int($0["min"] ?? "") ?? .max) <= column && column <= (Int($0["max"] ?? "") ?? 0)
                        }?["style"]
                    }
                    let format = formats.item(style ?? "0")
                    let base = bases.item(format?["xfId"])
                    let fontID = format?["applyFont"] == "0" ? base?["fontId"] : format?["fontId"] ?? base?["fontId"]
                    let font = fonts.item(fontID ?? "0")
                    if style != nil && format == nil || !fonts.isEmpty && font == nil {
                        result.warnings.insert("部分单元格的样式索引无效")
                    }
                    let rich: Element?
                    if cell["t"] == "s" {
                        guard let item = strings.item(value) else { throw CheckError("共享字符串索引无效（\(path)）") }
                        rich = item
                    } else { rich = cell.child("is") }
                    if let rich {
                        if let text = rich.child("t")?.text, !text.isEmpty { record(font, text) }
                        for run in rich.children where run.name == "r" {
                            guard let text = run.child("t")?.text, !text.isEmpty else { continue }
                            let props = run.child("rPr")
                            record(props?.child("rFont") == nil && props?.child("scheme") == nil ? font : props, text)
                        }
                    } else { record(font, value.isEmpty ? "0" : value) }
                }
            }
        }
        return result
    }
}

private extension Array where Element: AnyObject {
    func item(_ key: String?) -> Element? {
        guard let index = key.flatMap(Int.init), indices.contains(index) else { return nil }
        return self[index]
    }
}
