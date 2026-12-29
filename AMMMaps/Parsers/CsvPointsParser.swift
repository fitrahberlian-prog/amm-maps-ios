import Foundation

/// Smart CSV / TSV / TXT Points parser for QGIS-style delimited text import.
/// Auto-detects delimiter (`,` `;` `\t`), WGS84 Lat/Lon vs UTM Easting/Northing, Elevation/RL,
/// Label/BHID, Ore Grade, Assay, and preserves every extra column as feature attributes.
enum CsvPointsParser {
    enum ParseError: LocalizedError {
        case emptyFile
        case noCoordinateColumns

        var errorDescription: String? {
            switch self {
            case .emptyFile: return "File CSV kosong atau tidak dapat dibaca."
            case .noCoordinateColumns: return "Kolom koordinat (Lat/Lon atau Easting/Northing / X/Y) tidak ditemukan pada CSV."
            }
        }
    }

    static func needsUtmZoneSelection(at url: URL) -> Bool {
        guard let text = (try? String(contentsOf: url, encoding: .utf8)) ?? (try? String(contentsOf: url, encoding: .isoLatin1)) else {
            return false
        }
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard lines.count >= 2 else { return false }
        let delim = detectDelimiter(lines[0])
        let headers = parseCsvRow(lines[0], delimiter: delim)
        let cols = detectColumns(headers: headers)
        guard let xIdx = cols.xIdx, let yIdx = cols.yIdx else { return false }

        // Check first valid data row
        for line in lines.dropFirst().prefix(10) {
            let cells = parseCsvRow(line, delimiter: delim)
            if xIdx < cells.count, yIdx < cells.count,
               let xv = parseNum(cells[xIdx]), let yv = parseNum(cells[yIdx]) {
                let looksLatLon = (-180.0...180.0).contains(xv) && (-90.0...90.0).contains(yv)
                return !looksLatLon
            }
        }
        return false
    }

    static func parseFile(
        at url: URL,
        utmZone: IndonesiaUtmZone,
        fallbackName: String
    ) throws -> KmlDocument {
        let rawText: String
        if let u8 = try? String(contentsOf: url, encoding: .utf8) {
            rawText = u8
        } else if let latin = try? String(contentsOf: url, encoding: .isoLatin1) {
            rawText = latin
        } else {
            throw ParseError.emptyFile
        }

        let cleanText = rawText.replacingOccurrences(of: "\u{FEFF}", with: "")
        let lines = cleanText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard lines.count >= 2 else { throw ParseError.emptyFile }

        let delim = detectDelimiter(lines[0])
        let headers = parseCsvRow(lines[0], delimiter: delim)
        let cols = detectColumns(headers: headers)
        guard let xIdx = cols.xIdx, let yIdx = cols.yIdx else {
            throw ParseError.noCoordinateColumns
        }

        let zoneNum = utmZone.zone ?? 51
        let isSouth = utmZone.isSouthern ?? true
        let style = KmlStyle(
            lineColorArgb: 0xFF0D9488,
            lineWidth: 2.0,
            polyColorArgb: 0x330D9488,
            iconColorArgb: 0xFF0D9488,
            iconHref: "teal_pin"
        )

        var features: [KmlFeature] = []
        for (idx, line) in lines.dropFirst().enumerated() {
            let cells = parseCsvRow(line, delimiter: delim)
            guard xIdx < cells.count, yIdx < cells.count,
                  let rawX = parseNum(cells[xIdx]),
                  let rawY = parseNum(cells[yIdx]) else { continue }

            var elev: Double? = nil
            if let zIdx = cols.zIdx, zIdx < cells.count {
                elev = parseNum(cells[zIdx])
            }

            let geo: GeoPoint
            if (-180.0...180.0).contains(rawX) && (-90.0...90.0).contains(rawY) {
                geo = GeoPoint(latitude: rawY, longitude: rawX, altitude: elev)
            } else {
                var p = ProjectionMath.utmToWgs84(easting: rawX, northing: rawY, zone: zoneNum, isSouthern: isSouth)
                p.altitude = elev
                geo = p
            }

            var attrs: [String: String] = ["_format": "CSV"]
            for (cIdx, h) in headers.enumerated() where cIdx < cells.count {
                let val = cells[cIdx].trimmingCharacters(in: .whitespacesAndNewlines)
                if !val.isEmpty {
                    attrs[h] = val
                }
            }
            if let elev {
                attrs["Elevasi"] = String(format: "%.2f", elev)
            }

            let label: String
            if let nIdx = cols.nameIdx, nIdx < cells.count, !cells[nIdx].isEmpty {
                label = cells[nIdx]
            } else {
                label = "\(fallbackName) #\(idx + 1)"
            }

            let desc: String
            if let dIdx = cols.descIdx, dIdx < cells.count, !cells[dIdx].isEmpty {
                desc = cells[dIdx]
            } else {
                desc = "Impor CSV (\(fallbackName))"
            }

            features.append(KmlFeature(
                name: label,
                description: desc,
                folderPath: fallbackName,
                style: style,
                attributes: attrs,
                geometries: [.point(geo)]
            ))
        }

        return KmlDocument(name: fallbackName, features: features)
    }

    // MARK: - Helpers

    private struct ColumnMapping {
        var xIdx: Int?
        var yIdx: Int?
        var zIdx: Int?
        var nameIdx: Int?
        var descIdx: Int?
    }

    private static func detectColumns(headers: [String]) -> ColumnMapping {
        var m = ColumnMapping()
        let normalized = headers.map {
            $0.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: " ", with: "_")
        }

        let xNames = ["lon", "lng", "longitude", "long", "x", "easting", "east", "utm_e", "utm_x", "coord_x", "bujur"]
        let yNames = ["lat", "latitude", "y", "northing", "north", "utm_n", "utm_y", "coord_y", "lintang"]
        let zNames = ["z", "elev", "elevation", "rl", "alt", "altitude", "elevasi", "tinggi", "mdpl"]
        let nameNames = ["name", "nama", "title", "id", "point", "point_id", "bhid", "hole_id", "kode", "label", "station", "patok"]
        let descNames = ["desc", "description", "keterangan", "note", "notes", "catatan", "remark", "remarks"]

        for (i, h) in normalized.enumerated() {
            if m.xIdx == nil && xNames.contains(h) { m.xIdx = i }
            if m.yIdx == nil && yNames.contains(h) { m.yIdx = i }
            if m.zIdx == nil && zNames.contains(h) { m.zIdx = i }
            if m.nameIdx == nil && nameNames.contains(h) { m.nameIdx = i }
            if m.descIdx == nil && descNames.contains(h) { m.descIdx = i }
        }

        // Substring fallback if exact headers didn't match
        if m.xIdx == nil {
            m.xIdx = normalized.firstIndex { $0.contains("east") || $0.contains("lon") || $0.contains("lng") }
        }
        if m.yIdx == nil {
            m.yIdx = normalized.firstIndex { $0.contains("north") || $0.contains("lat") }
        }
        if m.zIdx == nil {
            m.zIdx = normalized.firstIndex { $0.contains("elev") || $0.contains("alt") || $0 == "rl" }
        }
        return m
    }

    private static func detectDelimiter(_ headerLine: String) -> Character {
        let commas = headerLine.filter { $0 == "," }.count
        let semis = headerLine.filter { $0 == ";" }.count
        let tabs = headerLine.filter { $0 == "\t" }.count
        if tabs >= commas && tabs >= semis && tabs > 0 { return "\t" }
        if semis > commas { return ";" }
        return ","
    }

    private static func parseCsvRow(_ line: String, delimiter: Character) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        let chars = Array(line)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if ch == "\"" {
                if inQuotes && i + 1 < chars.count && chars[i + 1] == "\"" {
                    current.append("\"")
                    i += 1
                } else {
                    inQuotes.toggle()
                }
            } else if ch == delimiter && !inQuotes {
                result.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
            i += 1
        }
        result.append(current.trimmingCharacters(in: .whitespaces))
        return result
    }

    private static func parseNum(_ raw: String) -> Double? {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        return Double(cleaned)
    }
}
