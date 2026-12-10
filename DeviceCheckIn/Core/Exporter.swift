import Foundation

/// CSV and Excel (.xlsx) export. In the workbook every value is stored as text, so Excel shows
/// IMEIs and ICCIDs in full instead of turning them into 3.51E+14.
enum Exporter {
    static let headers = ["Checked in", "Complete", "Carrier line cancelled", "Removed from Jamf", "Released from ABM",
                          "Serial", "Model", "Model ID", "Device name", "Phone number", "Phone number 2",
                          "IMEI", "IMEI 2", "ICCID", "ICCID 2", "Assigned user", "Activation Lock", "Supervised",
                          "iOS", "In Jamf Pro", "Jamf ID", "In ABM", "ABM status", "ABM MDM server",
                          "UDID", "ECID", "Data from", "Notes"]

    static let dateFormat: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f
    }()

    static func row(_ r: CheckIn) -> [String] {
        func yn(_ b: Bool?) -> String { b.map { $0 ? "Yes" : "No" } ?? "" }
        func x(_ b: Bool) -> String { b ? "x" : "" }
        return [dateFormat.string(from: r.checkedInAt), r.isComplete ? "Yes" : "Missing " + r.missing.joined(separator: ", "),
                x(r.carrierDone), x(r.jamfDone), x(r.abmDone),
                r.serial, r.displayModel, r.productType, r.deviceName, r.phone, r.phone2,
                r.imei, r.imei2, r.iccid, r.iccid2, r.assignedUser, r.activationLock, yn(r.supervised),
                r.osVersion, yn(r.inJamf), r.jamfID, yn(r.inABM), r.abmStatus, r.abmServer,
                r.udid, r.ecid.isEmpty ? "" : "0x" + r.ecid,
                r.sources.joined(separator: " + "), r.notes]
    }

    static func csv(_ rows: [CheckIn]) -> String {
        func cell(_ s: String) -> String {
            var v = s
            if let f = v.first, "=+@".contains(f) { v = "'" + v }   // don't let Excel run it as a formula
            if v.contains(where: { ",\"\n\r".contains($0) }) { v = "\"" + v.replacingOccurrences(of: "\"", with: "\"\"") + "\"" }
            return v
        }
        return ([headers] + rows.map(row)).map { $0.map(cell).joined(separator: ",") }.joined(separator: "\r\n") + "\r\n"
    }

    static func writeCSV(_ rows: [CheckIn], to url: URL) throws {
        try Data(("\u{FEFF}" + csv(rows)).utf8).write(to: url, options: .atomic)
    }

    // MARK: xlsx

    static func xml(_ s: String) -> String {
        var out = ""
        for ch in s.unicodeScalars {
            switch ch {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "\t", "\n", "\r": out.unicodeScalars.append(ch)
            default: if ch.value >= 0x20 { out.unicodeScalars.append(ch) }   // drop other control chars (invalid XML)
            }
        }
        return out
    }

    static func column(_ i: Int) -> String {   // 0 -> A, 25 -> Z, 26 -> AA
        var n = i + 1, s = ""
        while n > 0 { let r = (n - 1) % 26; s = String(UnicodeScalar(65 + r)!) + s; n = (n - 1) / 26 }
        return s
    }

    static func sheetXML(_ rows: [CheckIn]) -> String {
        let widths: [String: Int] = ["Checked in": 17, "Complete": 12, "Serial": 15, "Model": 20, "Device name": 20,
                                     "Phone number": 14, "Phone number 2": 14, "IMEI": 17, "IMEI 2": 17,
                                     "ICCID": 22, "ICCID 2": 22, "Assigned user": 20, "UDID": 28, "Notes": 60]
        var x = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"#
        x += #"<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">"#
        x += #"<sheetViews><sheetView workbookViewId="0"><pane xSplit="1" ySplit="1" topLeftCell="B2" activePane="bottomRight" state="frozen"/></sheetView></sheetViews>"#
        x += "<cols>"
        for (i, h) in headers.enumerated() {
            x += #"<col min="\#(i + 1)" max="\#(i + 1)" width="\#(widths[h] ?? 12)" customWidth="1"/>"#
        }
        x += "</cols><sheetData>"
        for (r, values) in ([headers] + rows.map(row)).enumerated() {
            x += #"<row r="\#(r + 1)">"#
            for (c, v) in values.enumerated() where !v.isEmpty {
                let style = r == 0 ? #" s="1""# : ""
                x += #"<c r="\#(column(c))\#(r + 1)" t="inlineStr"\#(style)><is><t xml:space="preserve">\#(xml(v))</t></is></c>"#
            }
            x += "</row>"
        }
        x += "</sheetData>"
        x += #"<autoFilter ref="A1:\#(column(headers.count - 1))\#(rows.count + 1)"/>"#
        x += "</worksheet>"
        return x
    }

    static func writeXLSX(_ rows: [CheckIn], to url: URL) throws {
        let fm = FileManager.default
        let dir = fm.temporaryDirectory.appendingPathComponent("xlsx-" + UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        let files: [String: String] = [
            "[Content_Types].xml": #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="xml" ContentType="application/xml"/><Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/><Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/><Override PartName="/xl/styles.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"/></Types>"#,
            "_rels/.rels": #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/></Relationships>"#,
            "xl/workbook.xml": #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"><sheets><sheet name="Check-ins" sheetId="1" r:id="rId1"/></sheets><definedNames><definedName name="_xlnm._FilterDatabase" localSheetId="0" hidden="1">'Check-ins'!$A$1:$\#(column(headers.count - 1))$\#(rows.count + 1)</definedName></definedNames></workbook>"#,
            "xl/_rels/workbook.xml.rels": #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="worksheets/sheet1.xml"/><Relationship Id="rId2" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/styles" Target="styles.xml"/></Relationships>"#,
            "xl/styles.xml": #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?><styleSheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main"><fonts count="2"><font><sz val="11"/><name val="Calibri"/></font><font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font></fonts><fills count="3"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill><fill><patternFill patternType="solid"><fgColor rgb="FF1F4E78"/><bgColor indexed="64"/></patternFill></fill></fills><borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders><cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs><cellXfs count="2"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/><xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/></cellXfs><cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>"#,
            "xl/worksheets/sheet1.xml": sheetXML(rows),
        ]
        for (name, content) in files {
            let u = dir.appendingPathComponent(name)
            try fm.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: u)
        }
        let tmpZip = dir.appendingPathComponent("out.xlsx")
        // [Content_Types].xml first, then the rest; -X leaves out Mac extra attributes
        let (rc, _, err) = Shell.run("/bin/sh", ["-c", "cd \"\(dir.path)\" && /usr/bin/zip -X -q -r out.xlsx '[Content_Types].xml' _rels xl"])
        guard rc == 0 else { throw NSError(domain: "Export", code: Int(rc), userInfo: [NSLocalizedDescriptionKey: "zip failed: \(err)"]) }
        if fm.fileExists(atPath: url.path) { try fm.removeItem(at: url) }
        try fm.moveItem(at: tmpZip, to: url)
    }
}
