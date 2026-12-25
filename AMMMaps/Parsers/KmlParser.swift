import CoreGraphics
import Foundation

/// Full KML 2.2 & KMZ parser supporting Avenza Maps iOS/Android exports
/// (Style, StyleMap, IconStyle href, SchemaData/SimpleData, ExtendedData, Point/LineString/Polygon, photos).
final class KmlParser: NSObject, XMLParserDelegate {

    static func parseFile(at url: URL, extractMediaDir: URL? = nil) -> KmlDocument {
        let ext = url.pathExtension.lowercased()
        if ext == "kmz" {
            return parseKmz(at: url, extractMediaDir: extractMediaDir)
        }
        guard let data = try? Data(contentsOf: url) else {
            return KmlDocument(name: url.deletingPathExtension().lastPathComponent, features: [])
        }
        return parseKmlData(data, fallbackName: url.deletingPathExtension().lastPathComponent)
    }

    private static func parseKmz(at url: URL, extractMediaDir: URL?) -> KmlDocument {
        let fallbackName = url.deletingPathExtension().lastPathComponent
        guard let entries = try? ZipArchiveHelper.readEntries(from: url) else {
            return KmlDocument(name: fallbackName, features: [])
        }

        var kmlData: Data?
        for entry in entries {
            let lower = entry.name.lowercased()
            if lower == "doc.kml" || (lower.hasSuffix(".kml") && kmlData == nil) {
                kmlData = entry.data
            } else if let mediaDir = extractMediaDir,
                      (lower.hasSuffix(".jpg") || lower.hasSuffix(".jpeg") || lower.hasSuffix(".png")),
                      !lower.hasPrefix("icons/") {
                let target = mediaDir.appendingPathComponent(entry.name)
                try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? entry.data.write(to: target)
            }
        }
        guard let data = kmlData else { return KmlDocument(name: fallbackName, features: []) }
        return parseKmlData(data, fallbackName: fallbackName)
    }

    static func parseKmlData(_ data: Data, fallbackName: String) -> KmlDocument {
        let delegate = KmlParser(fallbackName: fallbackName)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        parser.parse()
        return delegate.buildDocument()
    }

    // MARK: - Parser State

    private let fallbackName: String
    private var docName: String = ""
    private var features: [KmlFeature] = []
    private var styles: [String: KmlStyle] = [:]
    private var styleMaps: [String: String] = [:]

    private var elementStack: [String] = []
    private var folderStack: [String] = []
    private var currentText = ""

    private var currentStyleId: String?
    private var currentStyle: KmlStyle?
    private var currentStyleMapId: String?
    private var currentPairKey = ""
    private var currentPairStyleUrl = ""

    private var inPlacemark = false
    private var pmName = ""
    private var pmDesc = ""
    private var pmStyleUrl = ""
    private var pmInlineStyle: KmlStyle?
    private var pmAttrs: [String: String] = [:]
    private var pmGeoms: [KmlGeometry] = []
    private var pmTimestampMs: Double?

    private var currentDataKey: String?
    private var currentSimpleDataKey: String?

    private var inOuterBoundary = false
    private var inInnerBoundary = false
    private var currentPolyOuter: [GeoPoint] = []
    private var currentPolyInners: [[GeoPoint]] = []

    private init(fallbackName: String) {
        self.fallbackName = fallbackName
    }

    private func buildDocument() -> KmlDocument {
        // Resolve StyleUrls now that all styles & StyleMaps have been parsed
        let resolved = features.map { feat -> KmlFeature in
            var copy = feat
            if let refUrl = copy.attributes["__styleUrl"] {
                copy.attributes.removeValue(forKey: "__styleUrl")
                if let st = resolveStyle(refUrl) {
                    copy.style = st
                }
            }
            return copy
        }
        return KmlDocument(name: docName.isEmpty ? fallbackName : docName, features: resolved)
    }

    private func resolveStyle(_ rawUrl: String) -> KmlStyle? {
        let key = rawUrl.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        if let mapped = styleMaps[key] {
            let mappedKey = mapped.replacingOccurrences(of: "#", with: "")
            if let st = styles[mappedKey] { return st }
        }
        return styles[key]
    }

    // MARK: - XMLParserDelegate

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        let tag = elementName.components(separatedBy: ":").last ?? elementName
        elementStack.append(tag)
        currentText = ""

        switch tag {
        case "Style":
            let sid = attributeDict["id"] ?? ""
            if inPlacemark {
                pmInlineStyle = KmlStyle()
            } else {
                currentStyleId = sid
                currentStyle = KmlStyle()
            }
        case "StyleMap":
            currentStyleMapId = attributeDict["id"] ?? ""
        case "Pair":
            currentPairKey = ""
            currentPairStyleUrl = ""
        case "Folder":
            folderStack.append("")
        case "Placemark":
            inPlacemark = true
            pmName = ""
            pmDesc = ""
            pmStyleUrl = ""
            pmInlineStyle = nil
            pmAttrs = [:]
            pmGeoms = []
            pmTimestampMs = nil
        case "Data":
            currentDataKey = attributeDict["name"]
        case "SimpleData":
            currentSimpleDataKey = attributeDict["name"]
        case "Polygon":
            currentPolyOuter = []
            currentPolyInners = []
        case "outerBoundaryIs":
            inOuterBoundary = true
        case "innerBoundaryIs":
            inInnerBoundary = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        currentText += string
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        let tag = elementName.components(separatedBy: ":").last ?? elementName
        let text = currentText.trimmingCharacters(in: .whitespacesAndNewlines)
        let parent = elementStack.count >= 2 ? elementStack[elementStack.count - 2] : ""

        switch tag {
        case "name":
            if inPlacemark {
                pmName = text
            } else if parent == "Folder", !folderStack.isEmpty {
                folderStack[folderStack.count - 1] = text
            } else if parent == "Document", docName.isEmpty {
                docName = text
            }
        case "description":
            if inPlacemark { pmDesc = stripSimpleHtml(text) }
        case "styleUrl":
            if parent == "Pair" {
                currentPairStyleUrl = text
            } else if inPlacemark {
                pmStyleUrl = text
            }
        case "key":
            if parent == "Pair" { currentPairKey = text }
        case "Pair":
            if let smId = currentStyleMapId, !smId.isEmpty, currentPairKey == "normal" || styleMaps[smId] == nil {
                styleMaps[smId] = currentPairStyleUrl
            }
        case "color":
            let argb = kmlColorToArgb(text)
            if inPlacemark {
                if parent == "LineStyle" { pmInlineStyle?.lineColorArgb = argb }
                else if parent == "PolyStyle" { pmInlineStyle?.polyColorArgb = argb }
                else if parent == "IconStyle" { pmInlineStyle?.iconColorArgb = argb }
            } else {
                if parent == "LineStyle" { currentStyle?.lineColorArgb = argb }
                else if parent == "PolyStyle" { currentStyle?.polyColorArgb = argb }
                else if parent == "IconStyle" { currentStyle?.iconColorArgb = argb }
            }
        case "width":
            if let w = Double(text), parent == "LineStyle" {
                if inPlacemark { pmInlineStyle?.lineWidth = CGFloat(w) }
                else { currentStyle?.lineWidth = CGFloat(w) }
            }
        case "fill":
            if parent == "PolyStyle" {
                let flag = text != "0"
                if inPlacemark { pmInlineStyle?.polyFill = flag } else { currentStyle?.polyFill = flag }
            }
        case "outline":
            if parent == "PolyStyle" {
                let flag = text != "0"
                if inPlacemark { pmInlineStyle?.polyOutline = flag } else { currentStyle?.polyOutline = flag }
            }
        case "href":
            if parent == "Icon" {
                if inPlacemark { pmInlineStyle?.iconHref = text }
                else { currentStyle?.iconHref = text }
            }
        case "Style":
            if !inPlacemark, let sid = currentStyleId, !sid.isEmpty, let st = currentStyle {
                styles[sid] = st
            }
            currentStyleId = nil
            currentStyle = nil
        case "StyleMap":
            currentStyleMapId = nil
        case "value":
            if inPlacemark, let key = currentDataKey, !key.isEmpty {
                pmAttrs[key] = text
            }
        case "Data":
            currentDataKey = nil
        case "SimpleData":
            if inPlacemark, let key = currentSimpleDataKey, !key.isEmpty {
                pmAttrs[key] = text
            }
            currentSimpleDataKey = nil
        case "when":
            if inPlacemark, let date = ISO8601DateFormatter().date(from: text) {
                pmTimestampMs = date.timeIntervalSince1970
            }
        case "coordinates":
            if inPlacemark {
                let pts = parseCoordinates(text)
                if parent == "Point", let first = pts.first {
                    pmGeoms.append(.point(first))
                } else if parent == "LineString", pts.count >= 2 {
                    pmGeoms.append(.lineString(pts))
                } else if parent == "LinearRing", pts.count >= 3 {
                    if inOuterBoundary { currentPolyOuter = pts }
                    else if inInnerBoundary { currentPolyInners.append(pts) }
                }
            }
        case "outerBoundaryIs":
            inOuterBoundary = false
        case "innerBoundaryIs":
            inInnerBoundary = false
        case "Polygon":
            if inPlacemark, currentPolyOuter.count >= 3 {
                pmGeoms.append(.polygon(outer: currentPolyOuter, inner: currentPolyInners))
            }
            currentPolyOuter = []
            currentPolyInners = []
        case "Placemark":
            if !pmGeoms.isEmpty {
                var attrs = pmAttrs
                if pmInlineStyle == nil && !pmStyleUrl.isEmpty {
                    attrs["__styleUrl"] = pmStyleUrl
                }
                let folder = folderStack.filter { !$0.isEmpty }.joined(separator: " / ")
                let photoRel = pmAttrs["pdfmaps_photos"] ?? pmAttrs["photo"]
                let desc = pmDesc.isEmpty ? (pmAttrs["Description"] ?? pmAttrs["description"] ?? "") : pmDesc
                features.append(
                    KmlFeature(
                        name: pmName.isEmpty ? "Titik" : pmName,
                        description: desc,
                        folderPath: folder,
                        style: pmInlineStyle ?? KmlStyle(),
                        attributes: attrs,
                        geometries: pmGeoms,
                        photoRelativePath: photoRel,
                        timestampMs: pmTimestampMs
                    )
                )
            }
            inPlacemark = false
        case "Folder":
            if !folderStack.isEmpty { folderStack.removeLast() }
        default:
            break
        }

        if !elementStack.isEmpty { elementStack.removeLast() }
        currentText = ""
    }

    private func parseCoordinates(_ raw: String) -> [GeoPoint] {
        var pts: [GeoPoint] = []
        let tokens = raw.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        for tok in tokens {
            let parts = tok.split(separator: ",")
            guard parts.count >= 2,
                  let lon = Double(parts[0]),
                  let lat = Double(parts[1]),
                  (-90.0...90.0).contains(lat),
                  (-180.0...180.0).contains(lon) else { continue }
            let alt = parts.count >= 3 ? Double(parts[2]) : nil
            pts.append(GeoPoint(latitude: lat, longitude: lon, altitude: alt))
        }
        return pts
    }

    private func kmlColorToArgb(_ kmlHex: String) -> UInt32 {
        let clean = kmlHex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard clean.count == 8, let v = UInt32(clean, radix: 16) else { return 0xFF1D4ED8 }
        // KML format: AABBGGRR -> ARGB: AARRGGBB
        let a = (v >> 24) & 0xFF
        let b = (v >> 16) & 0xFF
        let g = (v >> 8) & 0xFF
        let r = v & 0xFF
        return (a << 24) | (r << 16) | (g << 8) | b
    }

    private func stripSimpleHtml(_ text: String) -> String {
        text.replacingOccurrences(of: #"<br\s*/?>"#, with: "\n", options: [.regularExpression, .caseInsensitive])
            .replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
