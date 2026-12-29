import CoreGraphics
import Foundation
import SQLite3

/// Native OGC GeoPackage (.gpkg) reader using Apple's built-in SQLite3 framework.
/// Decodes `gpkg_contents`, `gpkg_geometry_columns`, `gpkg_spatial_ref_sys`,
/// OGC GeoPackage Binary (GP) headers, ISO WKB geometries (Point/LineString/Polygon/Multi* 2D/Z/M/ZM),
/// and full tabular attributes for QGIS Attribute Table inspection.
enum GeoPackageParser {
    enum ParseError: LocalizedError {
        case cannotOpenDatabase(String)
        case noFeatureTables

        var errorDescription: String? {
            switch self {
            case .cannotOpenDatabase(let msg): return "Gagal membuka GeoPackage (.gpkg): \(msg)"
            case .noFeatureTables: return "Tidak ditemukan tabel fitur vektor pada file GeoPackage (.gpkg) ini."
            }
        }
    }

    private struct TableMeta {
        let tableName: String
        let geomColumn: String
        let srsId: Int
        let epsgCode: Int
    }

    static func parseFile(
        at url: URL,
        fallbackUtmZone: IndonesiaUtmZone,
        fallbackName: String
    ) throws -> KmlDocument {
        var db: OpaquePointer?
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(url.path, &db, flags, nil) == SQLITE_OK, let handle = db else {
            let errMsg = db.flatMap { String(cString: sqlite3_errmsg($0)) } ?? "SQLite error"
            if let db { sqlite3_close(db) }
            throw ParseError.cannotOpenDatabase(errMsg)
        }
        defer { sqlite3_close(handle) }

        let srsMap = loadSrsEpsgMap(db: handle)
        let tables = loadFeatureTables(db: handle, srsMap: srsMap)
        guard !tables.isEmpty else {
            throw ParseError.noFeatureTables
        }

        let palette: [UInt32] = [
            0xFF059669, 0xFF2563EB, 0xFFD97706, 0xFFDC2626, 0xFF7C3AED, 0xFF0891B2
        ]

        var allFeatures: [KmlFeature] = []
        for (tIdx, meta) in tables.enumerated() {
            let color = palette[tIdx % palette.count]
            let fillColor = (0x38 << 24) | (color & 0x00FFFFFF)
            let tableFeats = readFeaturesFromTable(
                db: handle,
                meta: meta,
                strokeArgb: color,
                fillArgb: fillColor,
                fallbackUtmZone: fallbackUtmZone
            )
            allFeatures.append(contentsOf: tableFeats)
        }

        return KmlDocument(name: fallbackName, features: allFeatures)
    }

    private static func loadSrsEpsgMap(db: OpaquePointer) -> [Int: Int] {
        var map: [Int: Int] = [:]
        let sql = "SELECT srs_id, organization_coordsys_id FROM gpkg_spatial_ref_sys;"
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt {
            while sqlite3_step(s) == SQLITE_ROW {
                let srsId = Int(sqlite3_column_int(s, 0))
                let epsg = Int(sqlite3_column_int(s, 1))
                map[srsId] = epsg
            }
            sqlite3_finalize(s)
        }
        return map
    }

    private static func loadFeatureTables(db: OpaquePointer, srsMap: [Int: Int]) -> [TableMeta] {
        var out: [TableMeta] = []
        let sql = """
        SELECT gc.table_name, gc.column_name, gc.srs_id
        FROM gpkg_geometry_columns gc
        JOIN gpkg_contents c ON c.table_name = gc.table_name
        WHERE c.data_type = 'features';
        """
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt {
            while sqlite3_step(s) == SQLITE_ROW {
                guard let tPtr = sqlite3_column_text(s, 0),
                      let cPtr = sqlite3_column_text(s, 1) else { continue }
                let tableName = String(cString: tPtr)
                let colName = String(cString: cPtr)
                let srsId = Int(sqlite3_column_int(s, 2))
                let epsg = srsMap[srsId] ?? srsId
                out.append(TableMeta(tableName: tableName, geomColumn: colName, srsId: srsId, epsgCode: epsg))
            }
            sqlite3_finalize(s)
        }
        return out
    }

    private static func readFeaturesFromTable(
        db: OpaquePointer,
        meta: TableMeta,
        strokeArgb: UInt32,
        fillArgb: UInt32,
        fallbackUtmZone: IndonesiaUtmZone
    ) -> [KmlFeature] {
        let safeTable = meta.tableName.replacingOccurrences(of: "\"", with: "\"\"")
        let sql = "SELECT * FROM \"\(safeTable)\" LIMIT 25000;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK, let s = stmt else {
            return []
        }
        defer { sqlite3_finalize(s) }

        let colCount = Int(sqlite3_column_count(s))
        var colNames: [String] = []
        var geomIdx = -1
        for i in 0..<colCount {
            let name = sqlite3_column_name(s, Int32(i)).map { String(cString: $0) } ?? "col_\(i)"
            colNames.append(name)
            if name.caseInsensitiveCompare(meta.geomColumn) == .orderedSame {
                geomIdx = i
            }
        }
        guard geomIdx >= 0 else { return [] }

        var features: [KmlFeature] = []
        var rowNum = 0

        while sqlite3_step(s) == SQLITE_ROW {
            rowNum += 1
            guard let blobPtr = sqlite3_column_blob(s, Int32(geomIdx)) else { continue }
            let blobLen = Int(sqlite3_column_bytes(s, Int32(geomIdx)))
            guard blobLen > 8 else { continue }

            let blobData = Data(bytes: blobPtr, count: blobLen)
            let geoms = decodeGpkgGeometry(
                data: blobData,
                epsgCode: meta.epsgCode,
                fallbackUtmZone: fallbackUtmZone
            )
            guard !geoms.isEmpty else { continue }

            var attrs: [String: String] = ["_layer": meta.tableName, "_format": "GPKG"]
            var featureTitle = ""
            for i in 0..<colCount where i != geomIdx {
                let colName = colNames[i]
                let cType = sqlite3_column_type(s, Int32(i))
                let valStr: String
                switch cType {
                case SQLITE_INTEGER:
                    valStr = String(sqlite3_column_int64(s, Int32(i)))
                case SQLITE_FLOAT:
                    let d = sqlite3_column_double(s, Int32(i))
                    valStr = abs(d.rounded() - d) < 1e-6 ? String(format: "%.0f", d) : String(format: "%.4f", d)
                case SQLITE_TEXT:
                    valStr = sqlite3_column_text(s, Int32(i)).map { String(cString: $0) } ?? ""
                default:
                    valStr = ""
                }
                if !valStr.isEmpty {
                    attrs[colName] = valStr
                    let lower = colName.lowercased()
                    if featureTitle.isEmpty && (lower == "name" || lower == "nama" || lower == "title" || lower == "label" || lower == "bhid" || lower == "kode" || lower == "id") {
                        featureTitle = valStr
                    }
                }
            }
            if featureTitle.isEmpty {
                featureTitle = "\(meta.tableName) #\(rowNum)"
            }

            let style = KmlStyle(
                lineColorArgb: strokeArgb,
                lineWidth: 2.5,
                polyColorArgb: fillArgb,
                polyFill: true,
                polyOutline: true,
                iconColorArgb: strokeArgb
            )

            features.append(KmlFeature(
                name: featureTitle,
                description: "GeoPackage Layer: \(meta.tableName) (EPSG:\(meta.epsgCode))",
                folderPath: meta.tableName,
                style: style,
                attributes: attrs,
                geometries: geoms
            ))
        }
        return features
    }

    // MARK: - GeoPackage Binary (GP) + ISO WKB Decoder

    private static func decodeGpkgGeometry(
        data: Data,
        epsgCode: Int,
        fallbackUtmZone: IndonesiaUtmZone
    ) -> [KmlGeometry] {
        var offset = 0
        var activeEpsg = epsgCode

        // Check OGC GeoPackage Binary header magic "GP" (0x47, 0x50)
        if data.count >= 8 && data[0] == 0x47 && data[1] == 0x50 {
            let flags = data[3]
            let isEmpty = (flags & 0x10) != 0
            if isEmpty { return [] }
            let envIndicator = Int((flags >> 1) & 0x07)
            let isLittleEndian = (flags & 0x01) != 0
            let headerSrs = Int(readUInt32(data, offset: 4, littleEndian: isLittleEndian))
            if headerSrs > 0 && activeEpsg <= 0 {
                activeEpsg = headerSrs
            }
            let envBytes: Int
            switch envIndicator {
            case 0: envBytes = 0
            case 1: envBytes = 32 // XY
            case 2, 3: envBytes = 48 // XYZ or XYM
            case 4: envBytes = 64 // XYZM
            default: envBytes = 0
            }
            offset = 8 + envBytes
        }

        guard offset < data.count else { return [] }
        return parseWkb(data: data, offset: &offset, epsgCode: activeEpsg, fallbackUtmZone: fallbackUtmZone)
    }

    private static func parseWkb(
        data: Data,
        offset: inout Int,
        epsgCode: Int,
        fallbackUtmZone: IndonesiaUtmZone
    ) -> [KmlGeometry] {
        guard offset + 5 <= data.count else { return [] }
        let byteOrder = data[offset]
        let le = (byteOrder == 1)
        offset += 1

        let rawType = readUInt32(data, offset: offset, littleEndian: le)
        offset += 4

        let hasZ = (rawType & 0x80000000) != 0 || ((rawType / 1000) == 1) || ((rawType / 1000) == 3)
        let hasM = (rawType & 0x40000000) != 0 || ((rawType / 1000) == 2) || ((rawType / 1000) == 3)
        let hasSrid = (rawType & 0x20000000) != 0
        var activeEpsg = epsgCode
        if hasSrid {
            guard offset + 4 <= data.count else { return [] }
            activeEpsg = Int(readUInt32(data, offset: offset, littleEndian: le))
            offset += 4
        }
        let baseType = Int((rawType & 0x0FFFFFFF) % 1000)

        func readCoord() -> GeoPoint? {
            guard offset + 16 <= data.count else { return nil }
            let x = readDouble(data, offset: offset, littleEndian: le); offset += 8
            let y = readDouble(data, offset: offset, littleEndian: le); offset += 8
            var z: Double? = nil
            if hasZ {
                guard offset + 8 <= data.count else { return nil }
                let zv = readDouble(data, offset: offset, littleEndian: le); offset += 8
                if zv.isFinite { z = zv }
            }
            if hasM {
                guard offset + 8 <= data.count else { return nil }
                offset += 8
            }
            return projectToWgs84(x: x, y: y, z: z, epsgCode: activeEpsg, fallbackUtmZone: fallbackUtmZone)
        }

        switch baseType {
        case 1: // Point
            if let pt = readCoord() { return [.point(pt)] }
            return []

        case 2: // LineString
            guard offset + 4 <= data.count else { return [] }
            let count = Int(readUInt32(data, offset: offset, littleEndian: le)); offset += 4
            var pts: [GeoPoint] = []
            pts.reserveCapacity(min(count, 4096))
            for _ in 0..<count {
                if let p = readCoord() { pts.append(p) }
            }
            return pts.count >= 2 ? [.lineString(pts)] : []

        case 3: // Polygon
            guard offset + 4 <= data.count else { return [] }
            let ringCount = Int(readUInt32(data, offset: offset, littleEndian: le)); offset += 4
            var rings: [[GeoPoint]] = []
            for _ in 0..<ringCount {
                guard offset + 4 <= data.count else { break }
                let ptCount = Int(readUInt32(data, offset: offset, littleEndian: le)); offset += 4
                var ring: [GeoPoint] = []
                for _ in 0..<ptCount {
                    if let p = readCoord() { ring.append(p) }
                }
                if ring.count >= 3 { rings.append(ring) }
            }
            guard let outer = rings.first else { return [] }
            return [.polygon(outer: outer, inner: Array(rings.dropFirst()))]

        case 4, 5, 6, 7: // MultiPoint, MultiLineString, MultiPolygon, GeometryCollection
            guard offset + 4 <= data.count else { return [] }
            let geomCount = Int(readUInt32(data, offset: offset, littleEndian: le)); offset += 4
            var results: [KmlGeometry] = []
            for _ in 0..<geomCount {
                let sub = parseWkb(data: data, offset: &offset, epsgCode: activeEpsg, fallbackUtmZone: fallbackUtmZone)
                results.append(contentsOf: sub)
            }
            return results

        default:
            return []
        }
    }

    static func projectToWgs84(
        x: Double,
        y: Double,
        z: Double?,
        epsgCode: Int,
        fallbackUtmZone: IndonesiaUtmZone
    ) -> GeoPoint? {
        guard x.isFinite, y.isFinite else { return nil }
        if epsgCode == 4326 || ((-180.0...180.0).contains(x) && (-90.0...90.0).contains(y)) {
            return GeoPoint(latitude: y, longitude: x, altitude: z)
        }
        if epsgCode == 3857 || epsgCode == 900913 {
            var p = ProjectionMath.webMercatorToWgs84(x: x, y: y)
            p.altitude = z
            return p
        }
        if (32701...32760).contains(epsgCode) {
            var p = ProjectionMath.utmToWgs84(easting: x, northing: y, zone: epsgCode - 32700, isSouthern: true)
            p.altitude = z
            return p
        }
        if (32601...32660).contains(epsgCode) {
            var p = ProjectionMath.utmToWgs84(easting: x, northing: y, zone: epsgCode - 32600, isSouthern: false)
            p.altitude = z
            return p
        }
        // Fallback to user's Indonesia UTM Zone
        let zone = fallbackUtmZone.zone ?? 51
        let isSouth = fallbackUtmZone.isSouthern ?? true
        var p = ProjectionMath.utmToWgs84(easting: x, northing: y, zone: zone, isSouthern: isSouth)
        p.altitude = z
        return p
    }

    private static func readUInt32(_ data: Data, offset: Int, littleEndian: Bool) -> UInt32 {
        let b0 = UInt32(data[offset])
        let b1 = UInt32(data[offset + 1])
        let b2 = UInt32(data[offset + 2])
        let b3 = UInt32(data[offset + 3])
        return littleEndian
            ? (b0 | (b1 << 8) | (b2 << 16) | (b3 << 24))
            : ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
    }

    private static func readDouble(_ data: Data, offset: Int, littleEndian: Bool) -> Double {
        var bits: UInt64 = 0
        if littleEndian {
            for i in 0..<8 { bits |= UInt64(data[offset + i]) << (i * 8) }
        } else {
            for i in 0..<8 { bits = (bits << 8) | UInt64(data[offset + i]) }
        }
        return Double(bitPattern: bits)
    }
}
