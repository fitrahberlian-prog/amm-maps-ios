import Foundation

/// Exports placemarks + visible KML/DXF vector layers into 100% Avenza Maps iOS/Android-compatible
/// KML 2.2 and KMZ archives (with official Avenza icons, Classic bundled icons, photos, and schema0).
enum KmlExporter {

    private static let isoFormatter: ISO8601DateFormatter = {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f
    }()

    static func exportKmlFile(
        to url: URL,
        documentName: String,
        placemarks: [UserPlacemark],
        vectorLayers: [KmlLayerRecord]
    ) throws -> URL {
        let kml = buildKmlString(
            documentName: documentName,
            placemarks: placemarks,
            vectorLayers: vectorLayers,
            isKmzBundle: false,
            embedPhotoFilenames: [:]
        )
        try kml.write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    static func exportKmzFile(
        to url: URL,
        documentName: String,
        placemarks: [UserPlacemark],
        vectorLayers: [KmlLayerRecord]
    ) throws -> URL {
        var photoMap: [String: String] = [:]
        var entries: [ZipArchiveHelper.Entry] = []

        for (idx, pm) in placemarks.enumerated() {
            if let path = pm.photoPath, FileManager.default.fileExists(atPath: path),
               let data = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                let fname = "photo_\(idx + 1)_\(pm.id.prefix(6)).jpg"
                photoMap[pm.id] = fname
                entries.append(ZipArchiveHelper.Entry(name: "files/\(fname)", data: data))
            }
        }

        let kml = buildKmlString(
            documentName: documentName,
            placemarks: placemarks,
            vectorLayers: vectorLayers,
            isKmzBundle: true,
            embedPhotoFilenames: photoMap
        )
        entries.insert(ZipArchiveHelper.Entry(name: "doc.kml", data: Data(kml.utf8)), at: 0)

        // Bundle Classic symbol PNGs under icons/ just like official Avenza iOS exports
        let classicSymbols = Set(placemarks.map { AvenzaSymbolCatalog.byId($0.symbolId) }.filter { $0.bundleInKmzIconsDir })
        for sym in classicSymbols {
            if let iconBytes = AvenzaIconCache.shared.iconData(for: sym.id) {
                entries.append(ZipArchiveHelper.Entry(name: sym.kmzBundledHref, data: iconBytes))
            }
        }

        try ZipArchiveHelper.writeArchive(entries: entries, to: url)
        return url
    }

    static func buildKmlString(
        documentName: String,
        placemarks: [UserPlacemark],
        vectorLayers: [KmlLayerRecord],
        isKmzBundle: Bool,
        embedPhotoFilenames: [String: String]
    ) -> String {
        var s = ""
        s += "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        s += "<kml xmlns=\"http://www.opengis.net/kml/2.2\" xmlns:gx=\"http://www.google.com/kml/ext/2.2\">\n"
        s += "  <Document>\n"
        s += "    <name>\(escapeXml(documentName))</name>\n"
        s += "    <description>Diekspor dari AMM Maps v\(AMMAppVersion.short) (Developer: Fitra Berlian - PT Antareja Mahada Makmur)</description>\n"
        s += "    <Schema id=\"schema0\" name=\"schema0\">\n"
        s += "      <SimpleField name=\"Description\" type=\"string\"/>\n"
        s += "      <SimpleField name=\"Grade\" type=\"string\"><displayName>Grade</displayName></SimpleField>\n"
        s += "      <SimpleField name=\"Selektivitas\" type=\"string\"><displayName>Selektivitas</displayName></SimpleField>\n"
        s += "      <SimpleField name=\"Assay\" type=\"string\"><displayName>Assay</displayName></SimpleField>\n"
        s += "      <SimpleField name=\"Elevasi\" type=\"string\"><displayName>Elevasi (m)</displayName></SimpleField>\n"
        s += "      <SimpleField name=\"kategori\" type=\"string\"><displayName>Kategori</displayName></SimpleField>\n"
        s += "      <SimpleField name=\"pdfmaps_photos\" type=\"string\"><displayName>Photos</displayName></SimpleField>\n"
        s += "    </Schema>\n"

        var seenSyms = Set<String>()
        for pm in placemarks {
            let sym = AvenzaSymbolCatalog.byId(pm.symbolId)
            guard seenSyms.insert(sym.id).inserted else { continue }
            let href = (isKmzBundle && sym.bundleInKmzIconsDir) ? sym.kmzBundledHref : sym.avenzaRemoteHref
            s += "    <Style id=\"avenza_\(sym.id)\">\n"
            s += "      <IconStyle>\n"
            s += "        <Icon><href>\(escapeXml(href))</href></Icon>\n"
            s += "        <hotSpot x=\"0.5\" xunits=\"fraction\" y=\"0.5\" yunits=\"fraction\"/>\n"
            s += "      </IconStyle>\n"
            s += "    </Style>\n"
        }

        let grouped = Dictionary(grouping: placemarks) { $0.folderPath.trimmingCharacters(in: .whitespaces) }
        for (folder, items) in grouped.sorted(by: { $0.key < $1.key }) {
            let inFolder = !folder.isEmpty
            let indent = inFolder ? "      " : "    "
            if inFolder {
                s += "    <Folder>\n      <name>\(escapeXml(folder))</name>\n"
            }
            for pm in items {
                appendPlacemark(&s, pm: pm, indent: indent, photoEntry: embedPhotoFilenames[pm.id])
            }
            if inFolder { s += "    </Folder>\n" }
        }

        var vecIdx = 0
        for layer in vectorLayers where layer.isVisible {
            let vecFeats = (layer.document?.features ?? []).filter { feat in
                feat.geometries.contains {
                    if case .point = $0 { return false }
                    return true
                }
            }
            guard !vecFeats.isEmpty else { continue }
            s += "    <Folder>\n      <name>\(escapeXml(layer.name))</name>\n"
            for feat in vecFeats {
                vecIdx += 1
                let sid = "vec_\(vecIdx)"
                s += "      <Style id=\"\(sid)\">\n"
                s += "        <LineStyle><color>\(argbToKmlColor(feat.style.lineColorArgb))</color><width>\(feat.style.lineWidth)</width></LineStyle>\n"
                s += "        <PolyStyle><color>\(argbToKmlColor(feat.style.polyColorArgb))</color><fill>\(feat.style.polyFill ? 1 : 0)</fill><outline>\(feat.style.polyOutline ? 1 : 0)</outline></PolyStyle>\n"
                s += "      </Style>\n"

                for geom in feat.geometries {
                    switch geom {
                    case .point: continue
                    case .lineString(let pts):
                        s += "      <Placemark>\n        <name>\(escapeXml(feat.name))</name>\n        <styleUrl>#\(sid)</styleUrl>\n"
                        s += "        <LineString><coordinates>\n          "
                        s += pts.map { String(format: "%.7f,%.7f,%.1f", $0.longitude, $0.latitude, $0.altitude ?? 0.0) }.joined(separator: " ")
                        s += "\n        </coordinates></LineString>\n      </Placemark>\n"
                    case .polygon(let outer, _):
                        s += "      <Placemark>\n        <name>\(escapeXml(feat.name))</name>\n        <styleUrl>#\(sid)</styleUrl>\n"
                        s += "        <Polygon><outerBoundaryIs><LinearRing><coordinates>\n          "
                        s += outer.map { String(format: "%.7f,%.7f,%.1f", $0.longitude, $0.latitude, $0.altitude ?? 0.0) }.joined(separator: " ")
                        s += "\n        </coordinates></LinearRing></outerBoundaryIs></Polygon>\n      </Placemark>\n"
                    }
                }
            }
            s += "    </Folder>\n"
        }

        s += "  </Document>\n</kml>\n"
        return s
    }

    private static func appendPlacemark(_ s: inout String, pm: UserPlacemark, indent: String, photoEntry: String?) {
        let sym = AvenzaSymbolCatalog.byId(pm.symbolId)
        var descParts: [String] = []
        let mining = pm.miningSummary()
        if !mining.isEmpty { descParts.append(mining) }
        if !pm.description.isEmpty { descParts.append(pm.description) }
        if let photoEntry { descParts.append("<img src=\"files/\(photoEntry)\" width=\"320\"/>") }
        let desc = descParts.joined(separator: "\n")

        s += "\(indent)<Placemark>\n"
        s += "\(indent)  <name>\(escapeXml(pm.title))</name>\n"
        if !desc.isEmpty { s += "\(indent)  <description><![CDATA[\(desc)]]></description>\n" }
        s += "\(indent)  <TimeStamp><when>\(isoFormatter.string(from: Date(timeIntervalSince1970: pm.createdAt)))</when></TimeStamp>\n"
        s += "\(indent)  <styleUrl>#avenza_\(sym.id)</styleUrl>\n"
        s += "\(indent)  <ExtendedData>\n"
        s += "\(indent)    <SchemaData schemaUrl=\"#schema0\">\n"
        if !pm.description.isEmpty { s += "\(indent)      <SimpleData name=\"Description\">\(escapeXml(pm.description))</SimpleData>\n" }
        if !pm.oreGrade.isEmpty { s += "\(indent)      <SimpleData name=\"Grade\">\(escapeXml(pm.oreGrade))</SimpleData>\n" }
        if !pm.miningMethod.isEmpty { s += "\(indent)      <SimpleData name=\"Selektivitas\">\(escapeXml(pm.miningMethod))</SimpleData>\n" }
        if !pm.assayValue.isEmpty { s += "\(indent)      <SimpleData name=\"Assay\">\(escapeXml(pm.assayValue))</SimpleData>\n" }
        if let alt = pm.altitude { s += String(format: "%@      <SimpleData name=\"Elevasi\">%.1f m</SimpleData>\n", indent, alt) }
        if !pm.category.isEmpty { s += "\(indent)      <SimpleData name=\"kategori\">\(escapeXml(pm.category))</SimpleData>\n" }
        if let photoEntry { s += "\(indent)      <SimpleData name=\"pdfmaps_photos\">\(escapeXml("files/\(photoEntry)"))</SimpleData>\n" }
        s += "\(indent)    </SchemaData>\n"
        let skip: Set<String> = ["description", "grade", "selektivitas", "assay", "elevasi", "kategori", "pdfmaps_photos"]
        for (k, v) in pm.attributes where !skip.contains(k.lowercased()) {
            s += "\(indent)    <Data name=\"\(escapeXml(k))\"><value>\(escapeXml(v))</value></Data>\n"
        }
        if let acc = pm.gpsAccuracyMeters {
            s += String(format: "%@    <Data name=\"akurasi_gps_m\"><value>%.1f</value></Data>\n", indent, acc)
        }
        s += "\(indent)  </ExtendedData>\n"
        s += String(format: "%@  <Point><coordinates>%.7f,%.7f,%.1f</coordinates></Point>\n", indent, pm.longitude, pm.latitude, pm.altitude ?? 0.0)
        s += "\(indent)</Placemark>\n"
    }

    private static func escapeXml(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    private static func argbToKmlColor(_ argb: UInt32) -> String {
        let a = (argb >> 24) & 0xFF
        let r = (argb >> 16) & 0xFF
        let g = (argb >> 8) & 0xFF
        let b = argb & 0xFF
        return String(format: "%02x%02x%02x%02x", a, b, g, r)
    }
}
