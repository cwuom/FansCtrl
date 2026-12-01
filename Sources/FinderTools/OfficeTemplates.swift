import Foundation

/// 最小但完整的 Office Open XML 空白文档（docx/xlsx/pptx）。WPS 也能打开这几种格式。
enum OfficeTemplates {
    static let xmlHeader = #"<?xml version="1.0" encoding="UTF-8" standalone="yes"?>"# + "\n"
    static let relNS = "http://schemas.openxmlformats.org/package/2006/relationships"
    static let docRel = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"

    static func contentTypes(_ overrides: [(String, String)]) -> String {
        xmlHeader + #"<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">"#
            + #"<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>"#
            + #"<Default Extension="xml" ContentType="application/xml"/>"#
            + overrides.map { #"<Override PartName="\#($0.0)" ContentType="\#($0.1)"/>"# }.joined()
            + "</Types>"
    }

    static func rels(_ items: [(id: String, type: String, target: String)]) -> String {
        xmlHeader + #"<Relationships xmlns="\#(relNS)">"#
            + items.map { #"<Relationship Id="\#($0.id)" Type="\#(docRel)/\#($0.type)" Target="\#($0.target)"/>"# }.joined()
            + "</Relationships>"
    }

    static func package(_ parts: [(String, String)]) throws -> Data {
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("macsteward-\(UUID().uuidString).zip")
        defer { try? FileManager.default.removeItem(at: tmp) }
        let writer = try ZipArchiveWriter(url: tmp)
        for (name, xml) in parts { try writer.addData(Data(xml.utf8), name: name) }
        try writer.finish()
        return try Data(contentsOf: tmp)
    }

    /// 美国用 Letter 纸，其他地区用 A4
    static var usesLetter: Bool { Locale.current.measurementSystem == .us }

    // MARK: - Word

    static func docx() throws -> Data {
        let (w, h) = usesLetter ? (12240, 15840) : (11906, 16838)
        let document = xmlHeader
            + #"<w:document xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main"><w:body><w:p/>"#
            + #"<w:sectPr><w:pgSz w:w="\#(w)" w:h="\#(h)"/>"#
            + #"<w:pgMar w:top="1440" w:right="1440" w:bottom="1440" w:left="1440" w:header="720" w:footer="720" w:gutter="0"/>"#
            + "</w:sectPr></w:body></w:document>"
        return try package([
            ("[Content_Types].xml", contentTypes([
                ("/word/document.xml", "application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"),
            ])),
            ("_rels/.rels", rels([("rId1", "officeDocument", "word/document.xml")])),
            ("word/document.xml", document),
        ])
    }

    // MARK: - Excel

    static func xlsx() throws -> Data {
        let ns = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
        let workbook = xmlHeader + #"<workbook xmlns="\#(ns)" xmlns:r="\#(docRel)"><sheets>"#
            + #"<sheet name="Sheet1" sheetId="1" r:id="rId1"/></sheets></workbook>"#
        let sheet = xmlHeader + #"<worksheet xmlns="\#(ns)"><sheetData/></worksheet>"#
        let styles = xmlHeader + #"<styleSheet xmlns="\#(ns)">"#
            + #"<fonts count="1"><font><sz val="11"/><name val="Calibri"/><family val="2"/></font></fonts>"#
            + #"<fills count="2"><fill><patternFill patternType="none"/></fill><fill><patternFill patternType="gray125"/></fill></fills>"#
            + #"<borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>"#
            + #"<cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>"#
            + #"<cellXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/></cellXfs>"#
            + #"<cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>"#
            + "</styleSheet>"
        return try package([
            ("[Content_Types].xml", contentTypes([
                ("/xl/workbook.xml", "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"),
                ("/xl/worksheets/sheet1.xml", "application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"),
                ("/xl/styles.xml", "application/vnd.openxmlformats-officedocument.spreadsheetml.styles+xml"),
            ])),
            ("_rels/.rels", rels([("rId1", "officeDocument", "xl/workbook.xml")])),
            ("xl/workbook.xml", workbook),
            ("xl/_rels/workbook.xml.rels", rels([
                ("rId1", "worksheet", "worksheets/sheet1.xml"),
                ("rId2", "styles", "styles.xml"),
            ])),
            ("xl/worksheets/sheet1.xml", sheet),
            ("xl/styles.xml", styles),
        ])
    }

    // MARK: - PowerPoint

    static let pNS = #"xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" "#
        + #"xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships" "#
        + #"xmlns:p="http://schemas.openxmlformats.org/presentationml/2006/main""#

    static let emptyTree = #"<p:spTree><p:nvGrpSpPr><p:cNvPr id="1" name=""/><p:cNvGrpSpPr/><p:nvPr/></p:nvGrpSpPr>"#
        + #"<p:grpSpPr><a:xfrm><a:off x="0" y="0"/><a:ext cx="0" cy="0"/><a:chOff x="0" y="0"/><a:chExt cx="0" cy="0"/></a:xfrm>"#
        + "</p:grpSpPr></p:spTree>"

    static func pptx() throws -> Data {
        let presentation = xmlHeader + "<p:presentation \(pNS) saveSubsetFonts=\"1\">"
            + #"<p:sldMasterIdLst><p:sldMasterId id="2147483648" r:id="rId1"/></p:sldMasterIdLst>"#
            + #"<p:sldIdLst><p:sldId id="256" r:id="rId2"/></p:sldIdLst>"#
            + #"<p:sldSz cx="12192000" cy="6858000"/><p:notesSz cx="6858000" cy="9144000"/>"#
            + "</p:presentation>"
        let master = xmlHeader + "<p:sldMaster \(pNS)>"
            + #"<p:cSld><p:bg><p:bgRef idx="1001"><a:schemeClr val="bg1"/></p:bgRef></p:bg>\#(emptyTree)</p:cSld>"#
            + #"<p:clrMap bg1="lt1" tx1="dk1" bg2="lt2" tx2="dk2" accent1="accent1" accent2="accent2" accent3="accent3" "#
            + #"accent4="accent4" accent5="accent5" accent6="accent6" hlink="hlink" folHlink="folHlink"/>"#
            + #"<p:sldLayoutIdLst><p:sldLayoutId id="2147483649" r:id="rId1"/></p:sldLayoutIdLst>"#
            + "</p:sldMaster>"
        let layout = xmlHeader + "<p:sldLayout \(pNS) type=\"blank\" preserve=\"1\">"
            + #"<p:cSld name="Blank">\#(emptyTree)</p:cSld><p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sldLayout>"#
        let slide = xmlHeader + "<p:sld \(pNS)><p:cSld>\(emptyTree)</p:cSld>"
            + "<p:clrMapOvr><a:masterClrMapping/></p:clrMapOvr></p:sld>"
        let ct = "application/vnd.openxmlformats-officedocument.presentationml"
        return try package([
            ("[Content_Types].xml", contentTypes([
                ("/ppt/presentation.xml", "\(ct).presentation.main+xml"),
                ("/ppt/slideMasters/slideMaster1.xml", "\(ct).slideMaster+xml"),
                ("/ppt/slideLayouts/slideLayout1.xml", "\(ct).slideLayout+xml"),
                ("/ppt/slides/slide1.xml", "\(ct).slide+xml"),
                ("/ppt/theme/theme1.xml", "application/vnd.openxmlformats-officedocument.theme+xml"),
            ])),
            ("_rels/.rels", rels([("rId1", "officeDocument", "ppt/presentation.xml")])),
            ("ppt/presentation.xml", presentation),
            ("ppt/_rels/presentation.xml.rels", rels([
                ("rId1", "slideMaster", "slideMasters/slideMaster1.xml"),
                ("rId2", "slide", "slides/slide1.xml"),
                ("rId3", "theme", "theme/theme1.xml"),
            ])),
            ("ppt/slideMasters/slideMaster1.xml", master),
            ("ppt/slideMasters/_rels/slideMaster1.xml.rels", rels([
                ("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml"),
                ("rId2", "theme", "../theme/theme1.xml"),
            ])),
            ("ppt/slideLayouts/slideLayout1.xml", layout),
            ("ppt/slideLayouts/_rels/slideLayout1.xml.rels", rels([("rId1", "slideMaster", "../slideMasters/slideMaster1.xml")])),
            ("ppt/slides/slide1.xml", slide),
            ("ppt/slides/_rels/slide1.xml.rels", rels([("rId1", "slideLayout", "../slideLayouts/slideLayout1.xml")])),
            ("ppt/theme/theme1.xml", theme),
        ])
    }

    /// 标准 Office 主题：PowerPoint 要求母版必须关联一个完整主题
    static var theme: String {
        func srgb(_ name: String, _ hex: String) -> String { "<a:\(name)><a:srgbClr val=\"\(hex)\"/></a:\(name)>" }
        let colors = "<a:clrScheme name=\"Office\">"
            + #"<a:dk1><a:sysClr val="windowText" lastClr="000000"/></a:dk1><a:lt1><a:sysClr val="window" lastClr="FFFFFF"/></a:lt1>"#
            + srgb("dk2", "44546A") + srgb("lt2", "E7E6E6") + srgb("accent1", "4472C4") + srgb("accent2", "ED7D31")
            + srgb("accent3", "A5A5A5") + srgb("accent4", "FFC000") + srgb("accent5", "5B9BD5") + srgb("accent6", "70AD47")
            + srgb("hlink", "0563C1") + srgb("folHlink", "954F72") + "</a:clrScheme>"
        let fonts = #"<a:fontScheme name="Office"><a:majorFont><a:latin typeface="Calibri Light"/><a:ea typeface=""/><a:cs typeface=""/></a:majorFont>"#
            + #"<a:minorFont><a:latin typeface="Calibri"/><a:ea typeface=""/><a:cs typeface=""/></a:minorFont></a:fontScheme>"#
        let solid = #"<a:solidFill><a:schemeClr val="phClr"/></a:solidFill>"#
        let line = #"<a:ln w="6350"><a:solidFill><a:schemeClr val="phClr"/></a:solidFill></a:ln>"#
        let format = #"<a:fmtScheme name="Office"><a:fillStyleLst>\#(solid)\#(solid)\#(solid)</a:fillStyleLst>"#
            + "<a:lnStyleLst>\(line)\(line)\(line)</a:lnStyleLst>"
            + "<a:effectStyleLst><a:effectStyle><a:effectLst/></a:effectStyle><a:effectStyle><a:effectLst/></a:effectStyle>"
            + "<a:effectStyle><a:effectLst/></a:effectStyle></a:effectStyleLst>"
            + "<a:bgFillStyleLst>\(solid)\(solid)\(solid)</a:bgFillStyleLst></a:fmtScheme>"
        return xmlHeader + #"<a:theme xmlns:a="http://schemas.openxmlformats.org/drawingml/2006/main" name="Office Theme">"#
            + "<a:themeElements>\(colors)\(fonts)\(format)</a:themeElements><a:objectDefaults/><a:extraClrSchemeLst/></a:theme>"
    }
}
