import CoreGraphics
import Foundation

/// Native ESRI Shapefile (.shp + companion .dbf / .prj OR zipped .zip bundle) parser.
/// Supports Point, PolyLine, Polygon, MultiPoint (2D, Z, and M variants), full dBASE attribute tables,
/// and automatic .prj WKT CRS detection for WGS84 & Indonesian UTM Zones (46N–54S).
enum ShapefileParser {
    enum ParseError: LocalizedError {
        case invalidShpHeader
        case noShpInZip
        case needsUtmZone

        var errorDescription: String? {
            switch self {
            case .invalidShpHeader: return "Header file Shapefile (.shp) tidak valid."
            case .noShpInZip: return "Tidak ditemukan file .shp di dalam arsip ZIP."
            case .needsUtmZone: return "Shapefile menggunakan koordinat meter UTM. Pilih Zona UTM Indonesia."
            }
        }
    }

    /// Returns true if the Shapefile uses projected UTM coordinates and has no embedded .prj zone.
    static func needsUtmZoneSelection(at url: URL) -> Bool {
        let resolved = resolveShapefileBundle(at: url)
        defer { if let tmp = resolved.tempDir { try? FileManager.default.removeItem(at: tmp) } }
        guard let shpURL = resolved.shpURL,
              let data = try? Data(contentsOf: shpURL),
              data.count >= 100 else { return false }

        if let prjURL = resolved.prjURL,
           let prjText = try? String(contentsOf: prjURL, encoding: .utf8),
           detectEpsgFromPrj(prjText) != nil {
            return false
        }

        let minX = readDoubleLE(data, 36)
        let minY = readDoubleLE(data, 44)
        let maxX = readDoubleLE(data, 52)
        let maxY = readDoubleLE(data, 60)
        let looksLatLon = (-180.0...180.0).contains(minX) && (-180.0...180.0).contains(maxX) &&
                          (-90.0...90.0).contains(minY) && (-90.0...90.0).contains(maxY)
        return !looksLatLon
    }

    static func parseFile(
        at url: URL,
        utmZone: IndonesiaUtmZone,
        fallbackName: String
    ) throws -> KmlDocument {
        let resolved = resolveShapefileBundle(at: url)
        defer { if let tmp = resolved.tempDir { try? FileManager.default.removeItem(at: tmp) } }

        guard let shpURL = resolved.shpURL else {
            throw ParseError.noShpInZip
        }
        let data = try Data(contentsOf: shpURL)
        guard data.count >= 100, readInt32BE(data, 0) == 9994 else {
            throw ParseError.invalidShpHeader
        }

        // Resolve CRS from .prj or bounding box + selected UTM zone
        var detectedEpsg = 0
        if let prjURL = resolved.prjURL,
           let prjText = try? String(contentsOf: prjURL, encoding: .utf8),
           let epsg = detectEpsgFromPrj(prjText) {
            detectedEpsg = epsg
        } else {
            let minX = readDoubleLE(data, 36)
            let minY = readDoubleLE(data, 44)
            let maxX = readDoubleLE(data, 52)
            let maxY = readDoubleLE(data, 60)
            if (-180.0...180.0).contains(minX) && (-180.0...180.0).contains(maxX) &&
               (-90.0...90.0).contains(minY) && (-90.0...90.0).contains(maxY) {
                detectedEpsg = 4326
            } else if let epsg = utmZone.epsg {
                detectedEpsg = epsg
            } else {
                detectedEpsg = 32751
            }
        }

        // Parse optional companion .dbf attribute rows
        let dbfRows: [[String: String]]
        if let dbfURL = resolved.dbfURL, let dbfData = try? Data(contentsOf: dbfURL) {
            dbfRows = parseDbfAttributes(data: dbfData)
        } else {
            dbfRows = []
        }

        let style = KmlStyle(
            lineColorArgb: 0xFF2563EB,
            lineWidth: 2.5,
            polyColorArgb: 0x382563EB,
            polyFill: true,
            polyOutline: true,
            iconColorArgb: 0xFF2563EB
        )

        var features: [KmlFeature] = []
        var offset = 100
        var recordIdx = 0

        while offset + 8 <= data.count {
            let contentLengthWords = Int(readInt32BE(data, offset + 4))
            let contentBytes = contentLengthWords * 2
            offset += 8
            guard contentBytes >= 4, offset + contentBytes <= data.count else { break }

            let shapeType = Int(readInt32LE(data, offset))
            let geoms = parseShapeRecord(
                data: data,
                start: offset,
                length: contentBytes,
                shapeType: shapeType,
                epsgCode: detectedEpsg,
                fallbackUtmZone: utmZone
            )

            if !geoms.isEmpty {
                var attrs = recordIdx < dbfRows.count ? dbfRows[recordIdx] : [:]
                attrs["_format"] = "SHP"
                attrs["_epsg"] = String(detectedEpsg)

                let title = pickTitle(from: attrs, fallback: "\(fallbackName) #\(recordIdx + 1)")
                features.append(KmlFeature(
                    name: title,
                    description: "Shapefile (EPSG:\(detectedEpsg))",
                    folderPath: fallbackName,
                    style: style,
                    attributes: attrs,
                    geometries: geoms
                ))
            }

            offset += contentBytes
            recordIdx += 1
        }

        return KmlDocument(name: fallbackName, features: features)
    }

    // MARK: - Bundle Resolution (.shp or .zip)

    private struct ResolvedShp {
        let shpURL: URL?
        let dbfURL: URL?
        let prjURL: URL?
        let tempDir: URL?
    }

    private static func resolveShapefileBundle(at url: URL) -> ResolvedShp {
        let fm = FileManager.default
        if url.pathExtension.lowercased() == "zip" {
            let tmp = fm.temporaryDirectory.appendingPathComponent("shp_\(UUID().uuidString)", isDirectory: true)
            try? fm.createDirectory(at: tmp, withIntermediateDirectories: true)

            var shp: URL?
            var dbf: URL?
            var prj: URL?
            if let entries = try? ZipArchiveHelper.readEntries(from: url) {
                for entry in entries {
                    let baseName = (entry.name as NSString).lastPathComponent
                    if baseName.isEmpty || baseName.hasPrefix(".") { continue }
                    let ext = (baseName as NSString).pathExtension.lowercased()
                    if ext == "shp" || ext == "dbf" || ext == "prj" || ext == "shx" {
                        let outURL = tmp.appendingPathComponent(baseName)
                        if (try? entry.data.write(to: outURL, options: .atomic)) != nil {
                            if ext == "shp" && shp == nil { shp = outURL }
                            if ext == "dbf" && dbf == nil { dbf = outURL }
                            if ext == "prj" && prj == nil { prj = outURL }
                        }
                    }
                }
            }
            return ResolvedShp(shpURL: shp, dbfURL: dbf, prjURL: prj, tempDir: tmp)
        } else {
            let base = url.deletingPathExtension()
            let dbfCand = base.appendingPathExtension("dbf")
            let prjCand = base.appendingPathExtension("prj")
            return ResolvedShp(
                shpURL: url,
                dbfURL: fm.fileExists(atPath: dbfCand.path) ? dbfCand : nil,
                prjURL: fm.fileExists(atPath: prjCand.path) ? prjCand : nil,
                tempDir: nil
            )
        }
    }

    // MARK: - Shape Geometry Decoder

    private static func parseShapeRecord(
        data: Data,
        start: Int,
        length: Int,
        shapeType: Int,
        epsgCode: Int,
        fallbackUtmZone: IndonesiaUtmZone
    ) -> [KmlGeometry] {
        switch shapeType {
        case 1, 11, 21: // Point, PointZ, PointM
            guard length >= 20 else { return [] }
            let x = readDoubleLE(data, start + 4)
            let y = readDoubleLE(data, start + 12)
            let z: Double? = (shapeType == 11 && length >= 28) ? readDoubleLE(data, start + 20) : nil
            if let p = GeoPackageParser.projectToWgs84(x: x, y: y, z: z, epsgCode: epsgCode, fallbackUtmZone: fallbackUtmZone) {
                return [.point(p)]
            }
            return []

        case 8, 18, 28: // MultiPoint, MultiPointZ, MultiPointM
            guard length >= 40 else { return [] }
            let numPts = Int(readInt32LE(data, start + 36))
            let ptsOffset = start + 40
            guard numPts > 0, ptsOffset + numPts * 16 <= start + length else { return [] }
            let zStart = ptsOffset + numPts * 16 + 16
            var out: [KmlGeometry] = []
            for i in 0..<numPts {
                let x = readDoubleLE(data, ptsOffset + i * 16)
                let y = readDoubleLE(data, ptsOffset + i * 16 + 8)
                var z: Double? = nil
                if shapeType == 18 && zStart + (i + 1) * 8 <= start + length {
                    z = readDoubleLE(data, zStart + i * 8)
                }
                if let p = GeoPackageParser.projectToWgs84(x: x, y: y, z: z, epsgCode: epsgCode, fallbackUtmZone: fallbackUtmZone) {
                    out.append(.point(p))
                }
            }
            return out

        case 3, 13, 23, 5, 15, 25: // PolyLine / Polygon (2D, Z, M)
            guard length >= 44 else { return [] }
            let numParts = Int(readInt32LE(data, start + 36))
            let numPoints = Int(readInt32LE(data, start + 40))
            guard numParts > 0, numPoints > 0 else { return [] }

            let partsOffset = start + 44
            let pointsOffset = partsOffset + numParts * 4
            guard pointsOffset + numPoints * 16 <= start + length else { return [] }

            var partStarts: [Int] = []
            partStarts.reserveCapacity(numParts)
            for i in 0..<numParts {
                partStarts.append(Int(readInt32LE(data, partsOffset + i * 4)))
            }

            let isZ = (shapeType == 13 || shapeType == 15)
            let zArrayStart = pointsOffset + numPoints * 16 + 16

            var allPts: [GeoPoint] = []
            allPts.reserveCapacity(numPoints)
            for i in 0..<numPoints {
                let x = readDoubleLE(data, pointsOffset + i * 16)
                let y = readDoubleLE(data, pointsOffset + i * 16 + 8)
                var z: Double? = nil
                if isZ && zArrayStart + (i + 1) * 8 <= start + length {
                    let zv = readDoubleLE(data, zArrayStart + i * 8)
                    if zv.isFinite { z = zv }
                }
                if let p = GeoPackageParser.projectToWgs84(x: x, y: y, z: z, epsgCode: epsgCode, fallbackUtmZone: fallbackUtmZone) {
                    allPts.append(p)
                }
            }

            let isPoly = (shapeType == 5 || shapeType == 15 || shapeType == 25)
            var out: [KmlGeometry] = []
            for pIdx in 0..<numParts {
                let sIdx = max(0, min(partStarts[pIdx], allPts.count))
                let eIdx = (pIdx + 1 < numParts) ? max(sIdx, min(partStarts[pIdx + 1], allPts.count)) : allPts.count
                let slice = Array(allPts[sIdx..<eIdx])
                if isPoly {
                    if slice.count >= 3 { out.append(.polygon(outer: slice, inner: [])) }
                } else {
                    if slice.count >= 2 { out.append(.lineString(slice)) }
                }
            }
            return out

        default:
            return []
        }
    }

    // MARK: - dBASE (.dbf) Attribute Table Parser

    private static func parseDbfAttributes(data: Data) -> [[String: String]] {
        guard data.count >= 32 else { return [] }
        let numRecords = Int(readUInt32LE(data, 4))
        let headerLength = Int(readUInt16LE(data, 8))
        let recordLength = Int(readUInt16LE(data, 10))
        guard numRecords > 0, headerLength >= 32, recordLength > 1 else { return [] }

        var fields: [(name: String, length: Int)] = []
        var pos = 32
        while pos + 32 <= min(headerLength, data.count) {
            if data[pos] == 0x0D { break }
            let nameData = data.subdata(in: pos..<(pos + 11))
            let rawName = String(data: nameData, encoding: .utf8) ?? String(data: nameData, encoding: .isoLatin1) ?? ""
            let cleanName = rawName.replacingOccurrences(of: "\0", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            let fieldLen = Int(data[pos + 16])
            if fieldLen > 0 {
                fields.append((cleanName.isEmpty ? "field_\(fields.count)" : cleanName, fieldLen))
            }
            pos += 32
        }

        var rows: [[String: String]] = []
        rows.reserveCapacity(min(numRecords, 25000))
        var recStart = headerLength
        for _ in 0..<min(numRecords, 25000) {
            guard recStart + recordLength <= data.count else { break }
            let deletedFlag = data[recStart]
            var row: [String: String] = [:]
            if deletedFlag != 0x2A { // '*' means deleted
                var fPos = recStart + 1
                for f in fields {
                    guard fPos + f.length <= recStart + recordLength else { break }
                    let slice = data.subdata(in: fPos..<(fPos + f.length))
                    let val = (String(data: slice, encoding: .utf8) ?? String(data: slice, encoding: .isoLatin1) ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !val.isEmpty {
                        row[f.name] = val
                    }
                    fPos += f.length
                }
            }
            rows.append(row)
            recStart += recordLength
        }
        return rows
    }

    // MARK: - .prj CRS Sniffer

    static func detectEpsgFromPrj(_ prj: String) -> Int? {
        let up = prj.uppercased()
        if up.contains("UTM") {
            if let range = up.range(of: #"UTM[_\s]*ZONE[_\s]*(\d{1,2})\s*([NS])?"#, options: .regularExpression) {
                let matched = String(up[range])
                let digits = matched.components(separatedBy: CharacterSet.decimalDigits.inverted).joined()
                if let z = Int(digits), (1...60).contains(z) {
                    let isSouth = matched.hasSuffix("S") || up.contains("FALSE_NORTHING\",10000000") || up.contains("SOUTH")
                    return (isSouth ? 32700 : 32600) + z
                }
            }
        }
        if up.contains("3857") || up.contains("PSEUDO-MERCATOR") || up.contains("AUXILIARY_SPHERE") {
            return 3857
        }
        if up.contains("GEOGCS") && !up.contains("PROJCS") {
            return 4326
        }
        return nil
    }

    private static func pickTitle(from attrs: [String: String], fallback: String) -> String {
        for key in ["name", "NAME", "Name", "nama", "NAMA", "label", "LABEL", "bhid", "BHID", "kode", "KODE", "id", "ID"] {
            if let v = attrs[key], !v.isEmpty { return v }
        }
        return fallback
    }

    private static func readInt32BE(_ d: Data, _ o: Int) -> Int32 {
        let u = (UInt32(d[o]) << 24) | (UInt32(d[o + 1]) << 16) | (UInt32(d[o + 2]) << 8) | UInt32(d[o + 3])
        return Int32(bitPattern: u)
    }

    private static func readInt32LE(_ d: Data, _ o: Int) -> Int32 {
        Int32(bitPattern: readUInt32LE(d, o))
    }

    private static func readUInt32LE(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
    }

    private static func readUInt16LE(_ d: Data, _ o: Int) -> UInt16 {
        UInt16(d[o]) | (UInt16(d[o + 1]) << 8)
    }

    private static func readDoubleLE(_ d: Data, _ o: Int) -> Double {
        var bits: UInt64 = 0
        for i in 0..<8 { bits |= UInt64(d[o + i]) << (i * 8) }
        return Double(bitPattern: bits)
    }
}
