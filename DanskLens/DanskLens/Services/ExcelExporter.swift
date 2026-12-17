import Foundation

/// A single master-sheet row, detached from SwiftData so export can run off
/// the main actor.
struct SheetRow: Sendable, Equatable {
    var dateAdded: Date
    var lastSeen: Date
    var danishText: String
    var englishText: String
    var category: String
    var timesScanned: Int
    var store: String
    var notes: String
}

/// Writes and maintains the single master spreadsheet.
///
/// Design note — "one file that grows for months":
/// SwiftData is the source of truth. The `.xlsx` is **regenerated** from the
/// database into the *same* path on every export, so the user always has one
/// file called `DanskLens_Master_Log.xlsx` that gains rows over time and never
/// forks into `…(2).xlsx`. A real append is impossible for a zipped XML format
/// without rewriting its parts anyway, and regenerating also lets edits and
/// deletions in History take effect.
///
/// The parallel `.csv` is genuinely appended line by line as rows are logged,
/// so a crash mid-trip still leaves today's words on disk.
struct ExcelExporter {
    static let workbookName = "DanskLens_Master_Log.xlsx"
    static let csvName = "DanskLens_Master_Log.csv"
    static let folderName = "DanskLens"

    static let columns = [
        "Date Added", "Last Seen", "Danish Text", "English Translation",
        "Category", "Times Scanned", "Location/Store", "Notes"
    ]

    // MARK: - Destinations

    /// `url(forUbiquityContainerIdentifier:)` does file-system and account work
    /// and must not run on the main thread repeatedly, so resolve it once per
    /// launch. (Signing into iCloud mid-session therefore needs a relaunch.)
    private static let ubiquityDocumentsURL: URL? = {
        let fileManager = FileManager.default
        guard let container = fileManager.url(forUbiquityContainerIdentifier: nil) else { return nil }
        let documents = container.appendingPathComponent("Documents", isDirectory: true)
        try? fileManager.createDirectory(at: documents, withIntermediateDirectories: true)
        guard fileManager.fileExists(atPath: documents.path) else { return nil }
        return documents
    }()

    /// Where the master files live. iCloud Drive when the capability is
    /// enabled and the account is signed in, otherwise the app's local
    /// Documents folder (visible in Files thanks to `UIFileSharingEnabled`).
    static func masterFolder() -> URL {
        if let ubiquityDocumentsURL { return ubiquityDocumentsURL }
        let local = URL.documentsDirectory.appendingPathComponent(folderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: local, withIntermediateDirectories: true)
        return local
    }

    static var isUsingICloud: Bool { ubiquityDocumentsURL != nil }

    static func workbookURL() -> URL { masterFolder().appendingPathComponent(workbookName) }
    static func csvURL() -> URL { masterFolder().appendingPathComponent(csvName) }

    // MARK: - Workbook

    /// Regenerate the master workbook from `rows` and return its URL.
    @discardableResult
    static func writeWorkbook(rows: [SheetRow], to url: URL? = nil) throws -> URL {
        let destination = url ?? workbookURL()
        let data = workbookData(rows: rows)
        try data.write(to: destination, options: .atomic)
        return destination
    }

    static func workbookData(rows: [SheetRow]) -> Data {
        var zip = ZipArchiveWriter()
        zip.addFile(name: "[Content_Types].xml", contents: contentTypesXML)
        zip.addFile(name: "_rels/.rels", contents: rootRelsXML)
        zip.addFile(name: "xl/workbook.xml", contents: workbookXML)
        zip.addFile(name: "xl/_rels/workbook.xml.rels", contents: workbookRelsXML)
        zip.addFile(name: "xl/styles.xml", contents: stylesXML)
        zip.addFile(name: "xl/worksheets/sheet1.xml", contents: sheetXML(rows: rows))
        return zip.build()
    }

    // MARK: - CSV (UTF-8 BOM so Excel opens Danish characters correctly)

    static let bom = Data([0xEF, 0xBB, 0xBF])

    static func csvHeaderLine() -> String {
        columns.map(csvEscape).joined(separator: ",") + "\r\n"
    }

    static func csvLine(for row: SheetRow) -> String {
        [
            isoFormatter.string(from: row.dateAdded),
            isoFormatter.string(from: row.lastSeen),
            row.danishText,
            row.englishText,
            row.category,
            String(row.timesScanned),
            row.store,
            row.notes
        ]
        .map(csvEscape)
        .joined(separator: ",") + "\r\n"
    }

    /// Rewrite the whole CSV (used by "Export" and after deletions).
    @discardableResult
    static func writeCSV(rows: [SheetRow], to url: URL? = nil) throws -> URL {
        let destination = url ?? csvURL()
        var data = bom
        data.append(Data(csvHeaderLine().utf8))
        for row in rows {
            data.append(Data(csvLine(for: row).utf8))
        }
        try data.write(to: destination, options: .atomic)
        return destination
    }

    /// True append for a single freshly logged row.
    static func appendToCSV(_ row: SheetRow) {
        let url = csvURL()
        let fileManager = FileManager.default

        guard fileManager.fileExists(atPath: url.path) else {
            var data = bom
            data.append(Data(csvHeaderLine().utf8))
            data.append(Data(csvLine(for: row).utf8))
            try? data.write(to: url, options: .atomic)
            return
        }

        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        try? handle.seekToEnd()
        try? handle.write(contentsOf: Data(csvLine(for: row).utf8))
    }

    private static func csvEscape(_ value: String) -> String {
        let needsQuotes = value.contains(",") || value.contains("\"")
            || value.contains("\n") || value.contains("\r")
        guard needsQuotes else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static let isoFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter
    }()

    // MARK: - OOXML parts

    private static let contentTypesXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">\
    <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>\
    <Default Extension="xml" ContentType="application/xml"/>\
    <Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>\
    <Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>\
    <Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/>\
    </Types>
    """

    private static let rootRelsXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>\
    </Relationships>
    """

    private static let workbookXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" \
    xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">\
    <sheets><sheet name="DanskLens Log" sheetId="1" r:id="rId1"/></sheets>\
    </workbook>
    """

    private static let workbookRelsXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">\
    <Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/>\
    <Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/>\
    </Relationships>
    """

    /// Style indexes: 0 plain · 1 header · 2 wrapped body · 3 date
    private static let stylesXML = """
    <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
    <styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
    <numFmts count="1"><numFmt numFmtId="164" formatCode="yyyy\\-mm\\-dd\\ hh:mm"/></numFmts>\
    <fonts count="2">\
    <font><sz val="11"/><color theme="1"/><name val="Calibri"/><family val="2"/></font>\
    <font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/><family val="2"/></font>\
    </fonts>\
    <fills count="3">\
    <fill><patternFill patternType="none"/></fill>\
    <fill><patternFill patternType="gray125"/></fill>\
    <fill><patternFill patternType="solid"><fgColor rgb="FF8C1D18"/><bgColor indexed="64"/></patternFill></fill>\
    </fills>\
    <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>\
    <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>\
    <cellXfs count="4">\
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>\
    <xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1" applyAlignment="1"><alignment vertical="center"/></xf>\
    <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0" applyAlignment="1"><alignment vertical="top" wrapText="1"/></xf>\
    <xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>\
    </cellXfs>\
    <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>\
    </styleSheet>
    """

    private static func sheetXML(rows: [SheetRow]) -> String {
        let lastRow = rows.count + 1
        var xml = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">\
        <dimension ref="A1:H\(lastRow)"/>\
        <sheetViews><sheetView tabSelected="1" workbookViewId="0">\
        <pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/>\
        </sheetView></sheetViews>\
        <sheetFormatPr defaultRowHeight="15"/>\
        <cols>\
        <col min="1" max="1" width="18" customWidth="1"/>\
        <col min="2" max="2" width="18" customWidth="1"/>\
        <col min="3" max="3" width="34" customWidth="1"/>\
        <col min="4" max="4" width="34" customWidth="1"/>\
        <col min="5" max="5" width="14" customWidth="1"/>\
        <col min="6" max="6" width="14" customWidth="1"/>\
        <col min="7" max="7" width="20" customWidth="1"/>\
        <col min="8" max="8" width="40" customWidth="1"/>\
        </cols>\
        <sheetData>
        """

        xml += "<row r=\"1\" ht=\"22\" customHeight=\"1\">"
        for (index, title) in columns.enumerated() {
            xml += inlineCell(column: index, row: 1, value: title, style: 1)
        }
        xml += "</row>"

        for (offset, row) in rows.enumerated() {
            let rowNumber = offset + 2
            xml += "<row r=\"\(rowNumber)\">"
            xml += dateCell(column: 0, row: rowNumber, date: row.dateAdded)
            xml += dateCell(column: 1, row: rowNumber, date: row.lastSeen)
            xml += inlineCell(column: 2, row: rowNumber, value: row.danishText, style: 2)
            xml += inlineCell(column: 3, row: rowNumber, value: row.englishText, style: 2)
            xml += inlineCell(column: 4, row: rowNumber, value: row.category, style: 0)
            xml += numberCell(column: 5, row: rowNumber, value: Double(row.timesScanned))
            xml += inlineCell(column: 6, row: rowNumber, value: row.store, style: 0)
            xml += inlineCell(column: 7, row: rowNumber, value: row.notes, style: 2)
            xml += "</row>"
        }

        xml += "</sheetData>"
        xml += "<autoFilter ref=\"A1:H\(lastRow)\"/>"
        xml += "</worksheet>"
        return xml
    }

    private static func inlineCell(column: Int, row: Int, value: String, style: Int) -> String {
        let reference = "\(columnLetter(column))\(row)"
        guard !value.isEmpty else {
            return style == 0 ? "<c r=\"\(reference)\"/>" : "<c r=\"\(reference)\" s=\"\(style)\"/>"
        }
        let styleAttribute = style == 0 ? "" : " s=\"\(style)\""
        return "<c r=\"\(reference)\"\(styleAttribute) t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escapeXML(value))</t></is></c>"
    }

    private static func numberCell(column: Int, row: Int, value: Double) -> String {
        "<c r=\"\(columnLetter(column))\(row)\"><v>\(formatNumber(value))</v></c>"
    }

    private static func dateCell(column: Int, row: Int, date: Date) -> String {
        "<c r=\"\(columnLetter(column))\(row)\" s=\"3\"><v>\(formatNumber(excelSerial(from: date)))</v></c>"
    }

    /// Excel's 1900 date system, shifted into the device's local time zone so
    /// the sheet shows the time the shopper actually saw the word.
    static func excelSerial(from date: Date) -> Double {
        let offset = Double(TimeZone.current.secondsFromGMT(for: date))
        // Round to whole seconds first: sub-second noise plus decimal
        // truncation can otherwise render 11:00 as 10:59 in Excel.
        let seconds = (date.timeIntervalSince1970 + offset).rounded()
        return seconds / 86_400 + 25_569
    }

    private static func formatNumber(_ value: Double) -> String {
        if value == value.rounded(), abs(value) < 1e15 {
            return String(Int64(value))
        }
        // 10 decimals of a day ≈ 9 microseconds: enough that a timestamp
        // never renders one minute early.
        return String(format: "%.10f", value)
    }

    private static func columnLetter(_ index: Int) -> String {
        var index = index
        var letters = ""
        repeat {
            letters = String(UnicodeScalar(UInt8(65 + index % 26))) + letters
            index = index / 26 - 1
        } while index >= 0
        return letters
    }

    static func escapeXML(_ value: String) -> String {
        var output = ""
        output.reserveCapacity(value.count + 16)
        for character in value.unicodeScalars {
            switch character {
            case "&": output += "&amp;"
            case "<": output += "&lt;"
            case ">": output += "&gt;"
            case "\"": output += "&quot;"
            case "'": output += "&apos;"
            default:
                // Strip control characters that are illegal in XML 1.0.
                if character.value < 0x20, character != "\n", character != "\t", character != "\r" {
                    continue
                }
                output.unicodeScalars.append(character)
            }
        }
        return output
    }
}
