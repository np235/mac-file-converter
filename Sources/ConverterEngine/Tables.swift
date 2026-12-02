import Foundation

/// Spreadsheets: CSV, TSV and Excel (.xlsx). Reads the first sheet as rows of text,
/// and writes rows out as a spreadsheet, JSON, a web page table or Markdown.
enum Tables {

    static let inputs = ["csv", "tsv", "xlsx"]

    // MARK: - Reading

    static func read(_ url: URL) throws -> [[String]] {
        let rows: [[String]]
        switch url.pathExtension.lowercased() {
        case "xlsx": rows = try readExcel(url)
        case "tsv": rows = parse(try TextTools.plainString(url), separator: "\t")
        default: rows = parse(try TextTools.plainString(url), separator: guessSeparator(try TextTools.plainString(url)))
        }
        let trimmed = trimEmpty(rows)
        guard !trimmed.isEmpty else { throw ConversionError.noText(url.lastPathComponent) }
        return trimmed
    }

    /// Some countries use semicolons, because their decimal point is a comma.
    private static func guessSeparator(_ text: String) -> Character {
        let firstLine = text.prefix { $0 != "\n" && $0 != "\r" }
        return firstLine.filter { $0 == ";" }.count > firstLine.filter { $0 == "," }.count ? ";" : ","
    }

    /// Reads CSV the standard way: quotes around fields, "" for a quote inside one.
    static func parse(_ text: String, separator: Character) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var quoted = false
        var iterator = text.makeIterator()
        var pending: Character?
        func next() -> Character? {
            if let held = pending { pending = nil; return held }
            return iterator.next()
        }
        while let char = next() {
            if quoted {
                if char == "\"" {
                    if let after = next() {
                        if after == "\"" { field.append("\"") } else { quoted = false; pending = after }
                    } else {
                        quoted = false
                    }
                } else {
                    field.append(char)
                }
            } else if char == "\"" && field.isEmpty {
                quoted = true
            } else if char == separator {
                row.append(field)
                field = ""
            } else if char == "\n" || char == "\r\n" || char == "\r" {
                row.append(field)
                rows.append(row)
                row = []
                field = ""
            } else {
                field.append(char)
            }
        }
        if !field.isEmpty || !row.isEmpty {
            row.append(field)
            rows.append(row)
        }
        return rows
    }

    /// Drops empty rows at the end and empty columns on the right, and evens up the rows.
    private static func trimEmpty(_ rows: [[String]]) -> [[String]] {
        var rows = rows
        while let last = rows.last, last.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) {
            rows.removeLast()
        }
        let width = rows.map { row in
            (row.lastIndex { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? -1) + 1
        }.max() ?? 0
        return rows.map { row in
            Array((row + Array(repeating: "", count: max(0, width - row.count))).prefix(width))
        }
    }

    /// The first sheet of an Excel file.
    private static func readExcel(_ url: URL) throws -> [[String]] {
        let name = url.lastPathComponent
        let folder = try OutputFile.workFolder()
        defer { OutputFile.discard(folder) }
        try Zip.extract(url, to: folder, name: name)
        func xml(_ path: String) -> XMLDocument? {
            (try? Data(contentsOf: folder.appendingPathComponent(path))).flatMap { try? XMLDocument(data: $0) }
        }
        // Words used in many cells are stored once, in a list.
        var shared: [String] = []
        if let strings = xml("xl/sharedStrings.xml"),
           let items = try? strings.nodes(forXPath: "//*[local-name()='si']") {
            shared = items.map { item in
                ((try? item.nodes(forXPath: ".//*[local-name()='t']")) ?? []).compactMap(\.stringValue).joined()
            }
        }
        // The first sheet listed in the workbook.
        var sheetPath = "xl/worksheets/sheet1.xml"
        if let workbook = xml("xl/workbook.xml"),
           let first = (try? workbook.nodes(forXPath: "//*[local-name()='sheet']"))?.first as? XMLElement,
           let id = first.attributes?.first(where: { $0.localName == "id" })?.stringValue,
           let links = xml("xl/_rels/workbook.xml.rels"),
           let link = (try? links.nodes(forXPath: "//*[local-name()='Relationship'][@Id='\(id)']"))?.first
               as? XMLElement,
           let target = link.attribute(forName: "Target")?.stringValue {
            sheetPath = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
        }
        guard let sheet = xml(sheetPath),
              let cells = try? sheet.nodes(forXPath: "//*[local-name()='c']") else {
            throw ConversionError.unreadable(name)
        }
        var grid: [Int: [Int: String]] = [:]
        for case let cell as XMLElement in cells {
            guard let place = cell.attribute(forName: "r")?.stringValue, let (row, column) = position(place)
            else { continue }
            let kind = cell.attribute(forName: "t")?.stringValue
            let value = (try? cell.nodes(forXPath: "./*[local-name()='v']"))?.first?.stringValue ?? ""
            let text: String
            switch kind {
            case "s": text = Int(value).flatMap { shared.indices.contains($0) ? shared[$0] : nil } ?? ""
            case "inlineStr":
                text = ((try? cell.nodes(forXPath: ".//*[local-name()='t']")) ?? []).compactMap(\.stringValue).joined()
            case "b": text = value == "1" ? "TRUE" : "FALSE"
            default: text = value
            }
            grid[row, default: [:]][column] = text
        }
        guard let lastRow = grid.keys.max() else { return [] }
        let lastColumn = grid.values.flatMap(\.keys).max() ?? 0
        return (0...lastRow).map { row in (0...lastColumn).map { grid[row]?[$0] ?? "" } }
    }

    /// "B3" is row 2, column 1, counting from 0.
    private static func position(_ reference: String) -> (Int, Int)? {
        var column = 0
        var digits = ""
        for char in reference.uppercased() {
            if let ascii = char.asciiValue, char.isLetter {
                column = column * 26 + Int(ascii - 64)
            } else if char.isNumber {
                digits.append(char)
            }
        }
        guard column > 0, let row = Int(digits), row > 0 else { return nil }
        return (row - 1, column - 1)
    }

    // MARK: - Writing

    static func write(_ rows: [[String]], as format: DocumentFormat, title: String, to output: URL) throws {
        switch format {
        case .csv: try delimited(rows, ",").write(to: output, atomically: true, encoding: .utf8)
        case .tsv: try delimited(rows, "\t").write(to: output, atomically: true, encoding: .utf8)
        case .json: try json(rows).write(to: output)
        case .md: try markdown(rows).write(to: output, atomically: true, encoding: .utf8)
        case .txt: try plain(rows).write(to: output, atomically: true, encoding: .utf8)
        case .html: try html(rows, title: title).write(to: output, atomically: true, encoding: .utf8)
        case .xlsx: try excel(rows, to: output)
        default: throw ConversionError.cannotWrite
        }
    }

    static func delimited(_ rows: [[String]], _ separator: String) -> String {
        rows.map { row in
            row.map { field in
                let needsQuotes = field.contains(separator) || field.contains("\"") || field.contains("\n")
                return needsQuotes ? "\"" + field.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : field
            }.joined(separator: separator)
        }.joined(separator: "\n") + "\n"
    }

    /// One object per row, named by the first row. Numbers stay numbers.
    static func json(_ rows: [[String]]) throws -> Data {
        guard let header = rows.first else { return Data("[]\n".utf8) }
        let names = header.enumerated().map { index, name in
            name.trimmingCharacters(in: .whitespaces).isEmpty ? "Column \(index + 1)" : name
        }
        let objects: [[String: Any]] = rows.dropFirst().map { row in
            var object: [String: Any] = [:]
            for (index, name) in names.enumerated() {
                let value = index < row.count ? row[index] : ""
                object[name] = Double(value).map { $0.rounded() == $0 && abs($0) < 1e15 ? Int($0) as Any : $0 as Any }
                    ?? value
            }
            return object
        }
        var data = try JSONSerialization.data(withJSONObject: objects, options: [.prettyPrinted, .sortedKeys])
        data.append(contentsOf: Array("\n".utf8))
        return data
    }

    static func markdown(_ rows: [[String]]) -> String {
        guard let header = rows.first else { return "" }
        func line(_ row: [String]) -> String {
            "| " + row.map { $0.replacingOccurrences(of: "|", with: "\\|").replacingOccurrences(of: "\n", with: " ") }
                .joined(separator: " | ") + " |"
        }
        return ([line(header), line(header.map { _ in "---" })] + rows.dropFirst().map(line))
            .joined(separator: "\n") + "\n"
    }

    /// Columns lined up with spaces, for reading as plain text.
    static func plain(_ rows: [[String]]) -> String {
        let widths = (0..<(rows.first?.count ?? 0)).map { column in
            min(40, rows.map { $0[column].count }.max() ?? 0)
        }
        return rows.map { row in
            row.enumerated().map { index, field in
                field.padding(toLength: max(widths[index], 1), withPad: " ", startingAt: 0)
            }.joined(separator: "  ").replacingOccurrences(of: "\\s+$", with: "", options: .regularExpression)
        }.joined(separator: "\n") + "\n"
    }

    static func html(_ rows: [[String]], title: String) -> String {
        guard let header = rows.first else { return Markdown.page(body: "", title: title) }
        func cells(_ row: [String], _ tag: String) -> String {
            "<tr>" + row.map { "<\(tag)>\(Markdown.escape($0))</\(tag)>" }.joined() + "</tr>"
        }
        let table = "<table>\n<thead>\(cells(header, "th"))</thead>\n<tbody>\n"
            + rows.dropFirst().map { cells($0, "td") }.joined(separator: "\n") + "\n</tbody>\n</table>"
        return Markdown.page(body: table, title: title)
    }

    /// A plain Excel file with one sheet. Numbers are stored as numbers.
    static func excel(_ rows: [[String]], to output: URL) throws {
        let folder = try OutputFile.workFolder()
        defer { OutputFile.discard(folder) }
        func put(_ path: String, _ text: String) throws {
            let url = folder.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        let head = "<?xml version=\"1.0\" encoding=\"UTF-8\" standalone=\"yes\"?>\n"
        try put("[Content_Types].xml", head + """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
        <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
        <Default Extension="xml" ContentType="application/xml"/>\
        <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>\
        <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>\
        <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>\
        </Types>
        """)
        try put("_rels/.rels", head + """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>\
        </Relationships>
        """)
        try put("xl/workbook.xml", head + """
        <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" \
        xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">\
        <sheets><sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>
        """)
        try put("xl/_rels/workbook.xml.rels", head + """
        <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
        <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>\
        <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>\
        </Relationships>
        """)
        // The first row is bold, as a heading.
        try put("xl/styles.xml", head + """
        <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <fonts count="2"><font><sz val="12"/><name val="Calibri"/></font><font><b/><sz val="12"/><name val="Calibri"/></font></fonts>\
        <fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>\
        <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>\
        <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>\
        <cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>\
        <xf numFmtId="0" fontId="1" fillId="0" borderId="0" xfId="0" applyFont="1"/></cellXfs>\
        </styleSheet>
        """)
        var sheet = head + "<worksheet xmlns=\"http://schemas.openxmlformats.org/spreadsheetml/2006/main\"><sheetData>"
        for (rowIndex, row) in rows.enumerated() {
            sheet += "<row r=\"\(rowIndex + 1)\">"
            for (columnIndex, value) in row.enumerated() where !value.isEmpty {
                let place = columnName(columnIndex) + "\(rowIndex + 1)"
                let style = rowIndex == 0 ? " s=\"1\"" : ""
                if rowIndex > 0, let number = Double(value), number.isFinite, !value.hasPrefix("0") || value == "0"
                    || value.hasPrefix("0.") {
                    sheet += "<c r=\"\(place)\"\(style)><v>\(value)</v></c>"
                } else {
                    sheet += "<c r=\"\(place)\" t=\"inlineStr\"\(style)><is><t xml:space=\"preserve\">"
                        + Markdown.escape(value) + "</t></is></c>"
                }
            }
            sheet += "</row>"
        }
        sheet += "</sheetData></worksheet>"
        try put("xl/worksheets/sheet1.xml", sheet)
        try Zip.create(folder, to: output, first: "[Content_Types].xml")
    }

    /// 0 is A, 25 is Z, 26 is AA.
    private static func columnName(_ index: Int) -> String {
        var index = index + 1
        var name = ""
        while index > 0 {
            let remainder = (index - 1) % 26
            name = String(UnicodeScalar(65 + remainder)!) + name
            index = (index - 1) / 26
        }
        return name
    }
}

/// Zip files, which Office documents are underneath. Uses the zip tools built into macOS.
enum Zip {
    static func extract(_ archive: URL, to folder: URL, name: String) throws {
        try run("/usr/bin/unzip", ["-qq", "-o", archive.path, "-d", folder.path], name: name)
    }

    /// - Parameter first: a file that must come first in the archive.
    static func create(_ folder: URL, to output: URL, first: String) throws {
        try? FileManager.default.removeItem(at: output)
        try run("/usr/bin/zip", ["-q", "-X", output.path, first], in: folder, name: output.lastPathComponent)
        try run("/usr/bin/zip", ["-q", "-X", "-r", output.path, ".", "-x", first], in: folder,
                name: output.lastPathComponent)
    }

    private static func run(_ tool: String, _ arguments: [String], in folder: URL? = nil, name: String) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = folder
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw ConversionError.unreadable(name) }
    }
}
