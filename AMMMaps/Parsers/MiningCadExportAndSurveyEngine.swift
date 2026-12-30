import Foundation
import UIKit

// MARK: - 1. AutoCAD DXF Writer (UTM Meters, AutoCAD R2000 ASCII)

enum DxfExporter {
    static func exportToDxf(
        mapName: String,
        placemarks: [UserPlacemark],
        digitized: [DigitizedFeature],
        kmlLayers: [KmlLayerRecord],
        tinMesh: Mining3DMesh? = nil,
        utmZone: IndonesiaUtmZone,
        outputURL: URL
    ) throws -> URL {
        var lines: [String] = []
        lines.reserveCapacity(4096)

        func pair(_ code: Int, _ value: String) {
            lines.append(String(code))
            lines.append(value)
        }

        let resolvedZone = utmZone.zone ?? 51
        let resolvedSouth = utmZone.isSouthern ?? true

        func toUtm(_ g: GeoPoint) -> (Double, Double, Double) {
            let u = ProjectionMath.wgs84ToUtm(
                latDeg: g.latitude,
                lonDeg: g.longitude,
                forcedZone: resolvedZone,
                forcedSouthern: resolvedSouth
            )
            return (u.easting, u.northing, g.altitude ?? 0.0)
        }

        // Collect unique layer names
        var layerNames = Set<String>(["0", "AMM_POINTS", "AMM_DIGITIZE", "AMM_TIN_3DFACE"])
        for pm in placemarks { layerNames.insert(sanitizeLayer(pm.category.isEmpty ? "AMM_POINTS" : pm.category)) }
        for df in digitized { layerNames.insert(sanitizeLayer(df.layerName.isEmpty ? "AMM_DIGITIZE" : df.layerName)) }
        for l in kmlLayers where l.isVisible { layerNames.insert(sanitizeLayer(l.name)) }

        // HEADER
        pair(0, "SECTION")
        pair(2, "HEADER")
        pair(9, "$ACADVER"); pair(1, "AC1015")
        pair(9, "$INSUNITS"); pair(70, "6") // Meters
        pair(0, "ENDSEC")

        // TABLES -> LAYER
        pair(0, "SECTION")
        pair(2, "TABLES")
        pair(0, "TABLE")
        pair(2, "LAYER")
        pair(70, String(layerNames.count))
        for (idx, lname) in layerNames.sorted().enumerated() {
            pair(0, "LAYER")
            pair(2, lname)
            pair(70, "0")
            pair(62, String(((idx % 6) + 1)))
            pair(6, "CONTINUOUS")
        }
        pair(0, "ENDTAB")
        pair(0, "ENDSEC")

        // ENTITIES
        pair(0, "SECTION")
        pair(2, "ENTITIES")

        // 1. Placemarks as POINT + TEXT label
        for pm in placemarks {
            let (e, n, z) = toUtm(GeoPoint(latitude: pm.latitude, longitude: pm.longitude, altitude: pm.altitude))
            let layer = sanitizeLayer(pm.category.isEmpty ? "AMM_POINTS" : pm.category)
            let aci = hexToAci(pm.colorHex)
            pair(0, "POINT"); pair(8, layer); pair(62, String(aci))
            pair(10, fmt(e)); pair(20, fmt(n)); pair(30, fmt(z))

            let label = pm.title.isEmpty ? "PIN" : pm.title
            pair(0, "TEXT"); pair(8, layer); pair(62, String(aci))
            pair(10, fmt(e + 0.8)); pair(20, fmt(n + 0.8)); pair(30, fmt(z))
            pair(40, "1.5"); pair(1, label)
        }

        // 2. Digitized features
        for df in digitized {
            let layer = sanitizeLayer(df.layerName.isEmpty ? "AMM_DIGITIZE" : df.layerName)
            let aci = hexToAci(df.strokeColorHex)
            let utmPts = df.coordinates.map { toUtm($0) }
            guard !utmPts.isEmpty else { continue }
            if df.geometryType == .point || utmPts.count == 1 {
                let p = utmPts[0]
                pair(0, "POINT"); pair(8, layer); pair(62, String(aci))
                pair(10, fmt(p.0)); pair(20, fmt(p.1)); pair(30, fmt(p.2))
            } else {
                let isClosed = df.geometryType == .polygon
                pair(0, "LWPOLYLINE"); pair(8, layer); pair(62, String(aci))
                pair(90, String(utmPts.count))
                pair(70, isClosed ? "1" : "0")
                if let z0 = df.coordinates.first?.altitude { pair(38, fmt(z0)) }
                for p in utmPts {
                    pair(10, fmt(p.0)); pair(20, fmt(p.1))
                }
            }
        }

        // 3. Visible KML/Vector layers
        for layerRec in kmlLayers where layerRec.isVisible {
            guard let doc = layerRec.document else { continue }
            let lname = sanitizeLayer(layerRec.name)
            for feat in doc.features {
                for geom in feat.geometries {
                    switch geom {
                    case .point(let pt):
                        let (e, n, z) = toUtm(pt)
                        pair(0, "POINT"); pair(8, lname); pair(62, "3")
                        pair(10, fmt(e)); pair(20, fmt(n)); pair(30, fmt(z))
                    case .lineString(let pts):
                        guard pts.count >= 2 else { continue }
                        let up = pts.map { toUtm($0) }
                        pair(0, "LWPOLYLINE"); pair(8, lname); pair(62, "4")
                        pair(90, String(up.count)); pair(70, "0")
                        for p in up { pair(10, fmt(p.0)); pair(20, fmt(p.1)) }
                    case .polygon(let outer, _):
                        guard outer.count >= 3 else { continue }
                        let up = outer.map { toUtm($0) }
                        pair(0, "LWPOLYLINE"); pair(8, lname); pair(62, "2")
                        pair(90, String(up.count)); pair(70, "1")
                        for p in up { pair(10, fmt(p.0)); pair(20, fmt(p.1)) }
                    }
                }
            }
        }

        // 4. Optional 3D TIN Surface as 3DFACE entities
        if let mesh = tinMesh {
            for t in mesh.triangles {
                guard t.a < mesh.vertices.count, t.b < mesh.vertices.count, t.c < mesh.vertices.count else { continue }
                let v0 = mesh.vertices[t.a]
                let v1 = mesh.vertices[t.b]
                let v2 = mesh.vertices[t.c]
                pair(0, "3DFACE"); pair(8, "AMM_TIN_3DFACE"); pair(62, "30")
                pair(10, fmt(v0.x)); pair(20, fmt(v0.y)); pair(30, fmt(v0.z))
                pair(11, fmt(v1.x)); pair(21, fmt(v1.y)); pair(31, fmt(v1.z))
                pair(12, fmt(v2.x)); pair(22, fmt(v2.y)); pair(32, fmt(v2.z))
                pair(13, fmt(v2.x)); pair(23, fmt(v2.y)); pair(33, fmt(v2.z))
            }
        }

        pair(0, "ENDSEC")
        pair(0, "EOF")

        let content = lines.joined(separator: "\r\n") + "\r\n"
        try content.write(to: outputURL, atomically: true, encoding: .utf8)
        return outputURL
    }

    private static func fmt(_ v: Double) -> String { String(format: "%.3f", v) }
    private static func sanitizeLayer(_ s: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        let cleaned = s.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let out = String(cleaned).trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        return out.isEmpty ? "AMM_LAYER" : String(out.prefix(48))
    }
    private static func hexToAci(_ hex: String) -> Int {
        let h = hex.uppercased()
        if h.contains("EF4444") || h.contains("DC2626") { return 1 }
        if h.contains("EAB308") || h.contains("F59E0B") { return 2 }
        if h.contains("22C55E") || h.contains("10B981") || h.contains("059669") { return 3 }
        if h.contains("06B6D4") || h.contains("0EA5E9") { return 4 }
        if h.contains("2563EB") || h.contains("3B82F6") { return 5 }
        if h.contains("D946EF") || h.contains("7C3AED") { return 6 }
        if h.contains("F97316") || h.contains("EA580C") { return 30 }
        return 7
    }
}

// MARK: - 2. ESRI Shapefile Writer (.shp + .shx + .dbf + .prj packed in .zip)

enum ShapefileExporter {
    static func exportToShapefileZip(
        baseName: String,
        placemarks: [UserPlacemark],
        digitized: [DigitizedFeature],
        outputZipURL: URL
    ) throws -> URL {
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("shp_\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let prjWkt = #"GEOGCS["GCS_WGS_1984",DATUM["D_WGS_1984",SPHEROID["WGS_1984",6378137.0,298.257223563]],PRIMEM["Greenwich",0.0],UNIT["Degree",0.0174532925199433]]"#

        // Export Points Shapefile (placemarks + point digitized)
        var pointRecords: [(lon: Double, lat: Double, name: String, grade: String, assay: String, desc: String)] = []
        for pm in placemarks {
            pointRecords.append((pm.longitude, pm.latitude, pm.title, pm.oreGrade, pm.assayValue, pm.description))
        }
        for df in digitized where df.geometryType == .point {
            if let p = df.coordinates.first {
                pointRecords.append((p.longitude, p.latitude, df.title, df.oreGrade, df.assayValue, df.description))
            }
        }
        if !pointRecords.isEmpty {
            try writePointShapefile(baseURL: tempDir.appendingPathComponent("\(baseName)_points"), records: pointRecords, prj: prjWkt)
        }

        // Export Polylines Shapefile
        let lines = digitized.filter { $0.geometryType == .polyline && $0.coordinates.count >= 2 }
        if !lines.isEmpty {
            try writePolyShapefile(baseURL: tempDir.appendingPathComponent("\(baseName)_lines"), shapeType: 3, features: lines, prj: prjWkt)
        }

        // Export Polygons Shapefile
        let polys = digitized.filter { $0.geometryType == .polygon && $0.coordinates.count >= 3 }
        if !polys.isEmpty {
            try writePolyShapefile(baseURL: tempDir.appendingPathComponent("\(baseName)_polygons"), shapeType: 5, features: polys, prj: prjWkt)
        }

        if pointRecords.isEmpty && lines.isEmpty && polys.isEmpty {
            throw NSError(domain: "ShapefileExporter", code: 1, userInfo: [NSLocalizedDescriptionKey: "Tidak ada titik atau fitur digitasi untuk diekspor ke Shapefile."])
        }

        // Pack all generated files into ZIP
        let files = try FileManager.default.contentsOfDirectory(at: tempDir, includingPropertiesForKeys: nil)
        let entries = try files.map { ZipArchiveHelper.Entry(name: $0.lastPathComponent, data: try Data(contentsOf: $0)) }
        try ZipArchiveHelper.writeArchive(entries: entries, to: outputZipURL)
        return outputZipURL
    }

    private static func writePointShapefile(
        baseURL: URL,
        records: [(lon: Double, lat: Double, name: String, grade: String, assay: String, desc: String)],
        prj: String
    ) throws {
        var minX = Double.greatestFiniteMagnitude, minY = Double.greatestFiniteMagnitude
        var maxX = -Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        for r in records {
            minX = min(minX, r.lon); maxX = max(maxX, r.lon)
            minY = min(minY, r.lat); maxY = max(maxY, r.lat)
        }

        var shpBody = Data()
        var shxBody = Data()
        var offsetWords: Int32 = 50 // 100-byte header = 50 16-bit words

        for (i, r) in records.enumerated() {
            let contentLenWords: Int32 = 10 // 4 (shapeType) + 8 (X) + 8 (Y) = 20 bytes = 10 words
            appendBEInt32(&shxBody, offsetWords)
            appendBEInt32(&shxBody, contentLenWords)

            appendBEInt32(&shpBody, Int32(i + 1))
            appendBEInt32(&shpBody, contentLenWords)
            appendLEInt32(&shpBody, 1) // Point
            appendLEDouble(&shpBody, r.lon)
            appendLEDouble(&shpBody, r.lat)

            offsetWords += (4 + contentLenWords)
        }

        let shpData = buildShpHeader(fileLenWords: offsetWords, shapeType: 1, minX: minX, minY: minY, maxX: maxX, maxY: maxY) + shpBody
        let shxLenWords = Int32(50 + records.count * 4)
        let shxData = buildShpHeader(fileLenWords: shxLenWords, shapeType: 1, minX: minX, minY: minY, maxX: maxX, maxY: maxY) + shxBody
        let dbfData = buildDbf(rows: records.map { [$0.name, $0.grade, $0.assay, $0.desc] }, fieldNames: ["NAME", "GRADE", "ASSAY", "DESC"])

        try shpData.write(to: baseURL.appendingPathExtension("shp"))
        try shxData.write(to: baseURL.appendingPathExtension("shx"))
        try dbfData.write(to: baseURL.appendingPathExtension("dbf"))
        try prj.write(to: baseURL.appendingPathExtension("prj"), atomically: true, encoding: .utf8)
    }

    private static func writePolyShapefile(
        baseURL: URL,
        shapeType: Int32, // 3 = PolyLine, 5 = Polygon
        features: [DigitizedFeature],
        prj: String
    ) throws {
        var gMinX = Double.greatestFiniteMagnitude, gMinY = Double.greatestFiniteMagnitude
        var gMaxX = -Double.greatestFiniteMagnitude, gMaxY = -Double.greatestFiniteMagnitude

        var shpBody = Data()
        var shxBody = Data()
        var offsetWords: Int32 = 50

        for (i, f) in features.enumerated() {
            var pts = f.coordinates
            if shapeType == 5, let first = pts.first, let last = pts.last, first != last {
                pts.append(first)
            }
            var rMinX = Double.greatestFiniteMagnitude, rMinY = Double.greatestFiniteMagnitude
            var rMaxX = -Double.greatestFiniteMagnitude, rMaxY = -Double.greatestFiniteMagnitude
            for p in pts {
                rMinX = min(rMinX, p.longitude); rMaxX = max(rMaxX, p.longitude)
                rMinY = min(rMinY, p.latitude); rMaxY = max(rMaxY, p.latitude)
            }
            gMinX = min(gMinX, rMinX); gMaxX = max(gMaxX, rMaxX)
            gMinY = min(gMinY, rMinY); gMaxY = max(gMaxY, rMaxY)

            // 4 (type) + 32 (box) + 4 (numParts=1) + 4 (numPoints) + 4 (part0=0) + 16*n
            let contentBytes = 48 + pts.count * 16
            let contentWords = Int32(contentBytes / 2)
            appendBEInt32(&shxBody, offsetWords)
            appendBEInt32(&shxBody, contentWords)

            appendBEInt32(&shpBody, Int32(i + 1))
            appendBEInt32(&shpBody, contentWords)
            appendLEInt32(&shpBody, shapeType)
            appendLEDouble(&shpBody, rMinX); appendLEDouble(&shpBody, rMinY)
            appendLEDouble(&shpBody, rMaxX); appendLEDouble(&shpBody, rMaxY)
            appendLEInt32(&shpBody, 1)
            appendLEInt32(&shpBody, Int32(pts.count))
            appendLEInt32(&shpBody, 0)
            for p in pts {
                appendLEDouble(&shpBody, p.longitude)
                appendLEDouble(&shpBody, p.latitude)
            }
            offsetWords += (4 + contentWords)
        }

        let shpData = buildShpHeader(fileLenWords: offsetWords, shapeType: shapeType, minX: gMinX, minY: gMinY, maxX: gMaxX, maxY: gMaxY) + shpBody
        let shxData = buildShpHeader(fileLenWords: Int32(50 + features.count * 4), shapeType: shapeType, minX: gMinX, minY: gMinY, maxX: gMaxX, maxY: gMaxY) + shxBody
        let dbfData = buildDbf(rows: features.map { [$0.title, $0.oreGrade, $0.assayValue, $0.description] }, fieldNames: ["NAME", "GRADE", "ASSAY", "DESC"])

        try shpData.write(to: baseURL.appendingPathExtension("shp"))
        try shxData.write(to: baseURL.appendingPathExtension("shx"))
        try dbfData.write(to: baseURL.appendingPathExtension("dbf"))
        try prj.write(to: baseURL.appendingPathExtension("prj"), atomically: true, encoding: .utf8)
    }

    private static func buildShpHeader(fileLenWords: Int32, shapeType: Int32, minX: Double, minY: Double, maxX: Double, maxY: Double) -> Data {
        var d = Data(capacity: 100)
        appendBEInt32(&d, 9994)
        for _ in 0..<5 { appendBEInt32(&d, 0) }
        appendBEInt32(&d, fileLenWords)
        appendLEInt32(&d, 1000)
        appendLEInt32(&d, shapeType)
        appendLEDouble(&d, minX); appendLEDouble(&d, minY)
        appendLEDouble(&d, maxX); appendLEDouble(&d, maxY)
        appendLEDouble(&d, 0); appendLEDouble(&d, 0) // Z min/max
        appendLEDouble(&d, 0); appendLEDouble(&d, 0) // M min/max
        return d
    }

    private static func buildDbf(rows: [[String]], fieldNames: [String]) -> Data {
        let fieldLen: UInt8 = 40
        let headerBytes = UInt16(32 + fieldNames.count * 32 + 1)
        let recordBytes = UInt16(1 + fieldNames.count * Int(fieldLen))
        var d = Data()
        d.append(0x03) // dBASE III
        d.append(contentsOf: [26, 12, 30]) // YY MM DD
        appendLEInt32(&d, Int32(rows.count))
        appendLEUInt16(&d, headerBytes)
        appendLEUInt16(&d, recordBytes)
        d.append(Data(count: 20))
        for fn in fieldNames {
            var nameBytes = Array(fn.prefix(10).utf8)
            while nameBytes.count < 11 { nameBytes.append(0) }
            d.append(contentsOf: nameBytes)
            d.append(UInt8(ascii: "C"))
            d.append(Data(count: 4))
            d.append(fieldLen)
            d.append(0)
            d.append(Data(count: 14))
        }
        d.append(0x0D)
        for row in rows {
            d.append(0x20) // active record flag
            for idx in 0..<fieldNames.count {
                let raw = idx < row.count ? row[idx] : ""
                var bytes = Array(raw.prefix(Int(fieldLen)).utf8)
                if bytes.count > Int(fieldLen) { bytes = Array(bytes.prefix(Int(fieldLen))) }
                while bytes.count < Int(fieldLen) { bytes.append(0x20) }
                d.append(contentsOf: bytes)
            }
        }
        d.append(0x1A)
        return d
    }

    private static func appendBEInt32(_ d: inout Data, _ v: Int32) {
        var be = v.bigEndian
        withUnsafeBytes(of: &be) { d.append(contentsOf: $0) }
    }
    private static func appendLEInt32(_ d: inout Data, _ v: Int32) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }
    private static func appendLEUInt16(_ d: inout Data, _ v: UInt16) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }
    private static func appendLEDouble(_ d: inout Data, _ v: Double) {
        var le = v.bitPattern.littleEndian
        withUnsafeBytes(of: &le) { d.append(contentsOf: $0) }
    }
}

// MARK: - 3. Drone Point Cloud (.LAS / .XYZ / .PTS / .ASC) & Micromine / Minescape Parser

struct ParsedPointCloudResult {
    let document: KmlDocument
    let mesh3D: Mining3DMesh
    let pointCount: Int
    let minZ: Double
    let maxZ: Double
}

enum DronePointCloudParser {
    /// Parses binary LAS 1.0–1.4, ASCII XYZ/PTS, ESRI ASCII Grid (.ASC), or Micromine .DAT/.STR into 2D footprint + 3D point/TIN model.
    static func parseFile(at url: URL, utmZone: IndonesiaUtmZone) throws -> ParsedPointCloudResult {
        let ext = url.pathExtension.lowercased()
        let rawPts: [(x: Double, y: Double, z: Double)]
        if ext == "las" {
            rawPts = try parseBinaryLas(at: url, maxPoints: 40_000)
        } else if ext == "asc" {
            rawPts = try parseAsciiGrid(at: url, maxPoints: 25_000)
        } else {
            rawPts = try parseDelimitedXyz(at: url, maxPoints: 40_000)
        }
        guard !rawPts.isEmpty else {
            throw NSError(domain: "DronePointCloud", code: 1, userInfo: [NSLocalizedDescriptionKey: "File Point Cloud / Grid tidak memiliki titik XYZ valid."])
        }

        let zn = utmZone.zone ?? 51
        let south = utmZone.isSouthern ?? true
        let isGeo = rawPts.prefix(20).allSatisfy { abs($0.x) <= 180 && abs($0.y) <= 90 }

        var minZ = Double.greatestFiniteMagnitude, maxZ = -Double.greatestFiniteMagnitude
        var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude

        var vertices: [Vec3D] = []
        vertices.reserveCapacity(rawPts.count)
        for p in rawPts {
            minZ = min(minZ, p.z); maxZ = max(maxZ, p.z)
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
            vertices.append(Vec3D(x: p.x, y: p.y, z: p.z))
        }

        // Build lightweight Delaunay TIN from downsampled subset (max 1200 pts) for 3D surface rendering
        let step = max(1, vertices.count / 1200)
        let subVerts = stride(from: 0, to: vertices.count, by: step).map { vertices[$0] }
        let tris = DelaunayTinEngine.triangulate(vertices: subVerts)

        let mesh = Mining3DMesh(
            title: url.deletingPathExtension().lastPathComponent,
            sourceFormat: ext.uppercased(),
            vertices: subVerts,
            triangles: tris,
            polylines: [],
            minBound: Vec3D(x: minX, y: minY, z: minZ),
            maxBound: Vec3D(x: maxX, y: maxY, z: maxZ),
            surfaceArea3D: DelaunayTinEngine.computeSurfaceArea(vertices: subVerts, triangles: tris),
            metadata: ["PointCount": "\(rawPts.count)", "Format": ext.uppercased()]
        )

        // Build 2D KML document (bounding box + sampled points)
        func toGeo(_ x: Double, _ y: Double, _ z: Double) -> GeoPoint {
            if isGeo { return GeoPoint(latitude: y, longitude: x, altitude: z) }
            let g = ProjectionMath.utmToWgs84(easting: x, northing: y, zone: zn, isSouthern: south)
            return GeoPoint(latitude: g.latitude, longitude: g.longitude, altitude: z)
        }

        var features: [KmlFeature] = []
        let boxCorners = [
            toGeo(minX, minY, minZ), toGeo(maxX, minY, minZ),
            toGeo(maxX, maxY, maxZ), toGeo(minX, maxY, maxZ), toGeo(minX, minY, minZ)
        ]
        features.append(KmlFeature(
            name: "\(mesh.title) Footprint",
            description: "\(rawPts.count) titik • RL \(String(format: "%.1f–%.1f m", minZ, maxZ))",
            folderPath: "Point Cloud",
            style: KmlStyle(lineColorArgb: 0xFF06B6D4, lineWidth: 2.5, polyColorArgb: 0x2206B6D4, polyFill: true, polyOutline: true, iconColorArgb: 0xFF06B6D4),
            attributes: ["Format": ext.uppercased(), "Points": "\(rawPts.count)"],
            geometries: [.polygon(outer: boxCorners, inner: [])]
        ))

        let ptStep = max(1, rawPts.count / 250)
        for i in stride(from: 0, to: rawPts.count, by: ptStep) {
            let p = rawPts[i]
            features.append(KmlFeature(
                name: String(format: "RL %.2f", p.z),
                description: "Point Cloud XYZ",
                folderPath: "Point Cloud",
                style: KmlStyle(lineColorArgb: 0xFF38BDF8, lineWidth: 2, polyColorArgb: 0x3338BDF8, polyFill: false, polyOutline: false, iconColorArgb: 0xFF38BDF8),
                attributes: ["RL": String(format: "%.2f", p.z)],
                geometries: [.point(toGeo(p.x, p.y, p.z))]
            ))
        }

        return ParsedPointCloudResult(
            document: KmlDocument(name: mesh.title, features: features),
            mesh3D: mesh,
            pointCount: rawPts.count,
            minZ: minZ,
            maxZ: maxZ
        )
    }

    private static func parseBinaryLas(at url: URL, maxPoints: Int) throws -> [(x: Double, y: Double, z: Double)] {
        let data = try Data(contentsOf: url)
        guard data.count >= 227 else { return [] }
        let sig = String(data: data.prefix(4), encoding: .ascii)
        guard sig == "LASF" else { return [] }

        func u16(_ off: Int) -> Int { Int(UInt16(data[off]) | (UInt16(data[off + 1]) << 8)) }
        func u32(_ off: Int) -> Int {
            Int(UInt32(data[off]) | (UInt32(data[off + 1]) << 8) | (UInt32(data[off + 2]) << 16) | (UInt32(data[off + 3]) << 24))
        }
        func i32(_ off: Int) -> Int32 {
            let u = UInt32(data[off]) | (UInt32(data[off + 1]) << 8) | (UInt32(data[off + 2]) << 16) | (UInt32(data[off + 3]) << 24)
            return Int32(bitPattern: u)
        }
        func f64(_ off: Int) -> Double {
            var u: UInt64 = 0
            for k in 0..<8 { u |= UInt64(data[off + k]) << UInt64(k * 8) }
            return Double(bitPattern: u)
        }

        let offsetToPoints = u32(96)
        let recordLen = max(12, u16(105))
        var numPoints = u32(107)
        if numPoints == 0 && data.count >= 255 {
            var u: UInt64 = 0
            for k in 0..<8 { u |= UInt64(data[247 + k]) << UInt64(k * 8) }
            numPoints = Int(min(u, 50_000_000))
        }
        let scaleX = f64(131), scaleY = f64(139), scaleZ = f64(147)
        let offX = f64(155), offY = f64(163), offZ = f64(171)

        let availCount = min(numPoints, max(0, (data.count - offsetToPoints) / recordLen))
        let strideStep = max(1, availCount / maxPoints)
        var pts: [(Double, Double, Double)] = []
        pts.reserveCapacity(min(availCount, maxPoints))

        var idx = 0
        while idx < availCount {
            let base = offsetToPoints + idx * recordLen
            if base + 12 > data.count { break }
            let x = Double(i32(base)) * scaleX + offX
            let y = Double(i32(base + 4)) * scaleY + offY
            let z = Double(i32(base + 8)) * scaleZ + offZ
            if x.isFinite && y.isFinite && z.isFinite {
                pts.append((x, y, z))
            }
            idx += strideStep
        }
        return pts
    }

    private static func parseAsciiGrid(at url: URL, maxPoints: Int) throws -> [(x: Double, y: Double, z: Double)] {
        let text = try String(contentsOf: url, encoding: .utf8)
        let lines = text.components(separatedBy: .newlines)
        var ncols = 0, nrows = 0
        var xll = 0.0, yll = 0.0, cell = 1.0, nodata = -9999.0
        var dataStart = 0
        for (i, line) in lines.enumerated() {
            let toks = line.trimmingCharacters(in: .whitespaces).split(whereSeparator: { $0.isWhitespace })
            if toks.count == 2, let val = Double(toks[1]) {
                switch toks[0].lowercased() {
                case "ncols": ncols = Int(val)
                case "nrows": nrows = Int(val)
                case "xllcorner", "xllcenter": xll = val
                case "yllcorner", "yllcenter": yll = val
                case "cellsize": cell = val
                case "nodata_value": nodata = val
                default: continue
                }
                dataStart = i + 1
            } else if toks.count > 2 {
                dataStart = i
                break
            }
        }
        guard ncols > 0, nrows > 0 else { return [] }
        let strideRC = max(1, Int(sqrt(Double(ncols * nrows) / Double(maxPoints))))
        var pts: [(Double, Double, Double)] = []
        var r = 0
        for i in dataStart..<lines.count {
            let toks = lines[i].split(whereSeparator: { $0.isWhitespace })
            if toks.count < ncols { continue }
            if r % strideRC == 0 {
                let y = yll + Double(nrows - 1 - r) * cell
                for c in stride(from: 0, to: ncols, by: strideRC) {
                    if let z = Double(toks[c]), abs(z - nodata) > 1e-3, z.isFinite {
                        pts.append((xll + Double(c) * cell, y, z))
                    }
                }
            }
            r += 1
            if r >= nrows { break }
        }
        return pts
    }

    private static func parseDelimitedXyz(at url: URL, maxPoints: Int) throws -> [(x: Double, y: Double, z: Double)] {
        let text = try String(contentsOf: url, encoding: .utf8)
        let lines = text.components(separatedBy: .newlines)
        let step = max(1, lines.count / maxPoints)
        var pts: [(Double, Double, Double)] = []
        for i in stride(from: 0, to: lines.count, by: step) {
            let line = lines[i].trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            let sep: Character = line.contains(",") ? "," : (line.contains(";") ? ";" : " ")
            let cols = line.split(separator: sep, omittingEmptySubsequences: true).map { String($0).trimmingCharacters(in: .whitespaces) }
            let nums = cols.compactMap { Double($0) }
            if nums.count >= 3 {
                pts.append((nums[0], nums[1], nums[2]))
            }
        }
        return pts
    }
}

// MARK: - 4. Delaunay TIN 3D Surface Builder & Contour Generator

enum DelaunayTinEngine {
    /// Bowyer-Watson 2D Delaunay Triangulation in UTM/projected XY meters.
    static func triangulate(vertices: [Vec3D]) -> [TriIndex] {
        let n = vertices.count
        guard n >= 3 else { return [] }

        var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        for v in vertices {
            minX = min(minX, v.x); maxX = max(maxX, v.x)
            minY = min(minY, v.y); maxY = max(maxY, v.y)
        }
        let dx = max(maxX - minX, 1.0)
        let dy = max(maxY - minY, 1.0)
        let deltaMax = max(dx, dy) * 20.0
        let midX = (minX + maxX) * 0.5
        let midY = (minY + maxY) * 0.5

        var pts = vertices
        let s0 = pts.count; pts.append(Vec3D(x: midX - deltaMax, y: midY - deltaMax, z: 0))
        let s1 = pts.count; pts.append(Vec3D(x: midX, y: midY + deltaMax, z: 0))
        let s2 = pts.count; pts.append(Vec3D(x: midX + deltaMax, y: midY - deltaMax, z: 0))

        struct Tri { var a: Int; var b: Int; var c: Int }
        var tris: [Tri] = [Tri(a: s0, b: s1, c: s2)]

        func inCircumcircle(_ p: Vec3D, _ t: Tri) -> Bool {
            let ax = pts[t.a].x - p.x, ay = pts[t.a].y - p.y
            let bx = pts[t.b].x - p.x, by = pts[t.b].y - p.y
            let cx = pts[t.c].x - p.x, cy = pts[t.c].y - p.y
            let det = (ax * ax + ay * ay) * (bx * cy - cx * by)
                    - (bx * bx + by * by) * (ax * cy - cx * ay)
                    + (cx * cx + cy * cy) * (ax * by - bx * ay)
            let orient = (pts[t.b].x - pts[t.a].x) * (pts[t.c].y - pts[t.a].y) - (pts[t.b].y - pts[t.a].y) * (pts[t.c].x - pts[t.a].x)
            return orient > 0 ? det > 0 : det < 0
        }

        for pi in 0..<n {
            let p = pts[pi]
            var bad: [Int] = []
            for ti in 0..<tris.count {
                if inCircumcircle(p, tris[ti]) { bad.append(ti) }
            }
            var edgeCount: [UInt64: (Int, Int, Int)] = [:]
            for ti in bad {
                let t = tris[ti]
                for (u, v) in [(t.a, t.b), (t.b, t.c), (t.c, t.a)] {
                    let lo = min(u, v), hi = max(u, v)
                    let key = (UInt64(lo) << 32) | UInt64(hi)
                    if let cur = edgeCount[key] {
                        edgeCount[key] = (cur.0, cur.1, cur.2 + 1)
                    } else {
                        edgeCount[key] = (u, v, 1)
                    }
                }
            }
            for ti in bad.reversed() { tris.remove(at: ti) }
            for (_, e) in edgeCount where e.2 == 1 {
                tris.append(Tri(a: e.0, b: e.1, c: pi))
            }
        }

        return tris.compactMap { t in
            if t.a >= n || t.b >= n || t.c >= n { return nil }
            return TriIndex(a: t.a, b: t.b, c: t.c)
        }
    }

    static func computeSurfaceArea(vertices: [Vec3D], triangles: [TriIndex]) -> Double {
        var area = 0.0
        for t in triangles {
            let a = vertices[t.a], b = vertices[t.b], c = vertices[t.c]
            let ux = b.x - a.x, uy = b.y - a.y, uz = b.z - a.z
            let vx = c.x - a.x, vy = c.y - a.y, vz = c.z - a.z
            let cx = uy * vz - uz * vy
            let cy = uz * vx - ux * vz
            let cz = ux * vy - uy * vx
            area += 0.5 * sqrt(cx * cx + cy * cy + cz * cz)
        }
        return area
    }

    /// Generates contour line segments directly from a 3D TIN mesh at specified interval (e.g. 1m, 2m, 5m).
    static func generateContours(
        mesh: Mining3DMesh,
        intervalMeters: Double,
        utmZone: IndonesiaUtmZone
    ) -> KmlDocument {
        let step = max(0.25, intervalMeters)
        let zn = utmZone.zone ?? 51
        let south = utmZone.isSouthern ?? true
        let startZ = floor(mesh.minBound.z / step) * step
        let endZ = ceil(mesh.maxBound.z / step) * step

        var features: [KmlFeature] = []
        var level = startZ
        var levelCount = 0
        while level <= endZ && levelCount < 200 {
            levelCount += 1
            let isIndex = abs(level.truncatingRemainder(dividingBy: step * 5.0)) < 1e-3
            let argb: UInt32 = isIndex ? 0xFFEA580C : 0xFFD97706
            let style = KmlStyle(lineColorArgb: argb, lineWidth: isIndex ? 2.4 : 1.3, polyColorArgb: 0x00000000, polyFill: false, polyOutline: false, iconColorArgb: argb)

            var segs: [KmlGeometry] = []
            for t in mesh.triangles {
                let v0 = mesh.vertices[t.a], v1 = mesh.vertices[t.b], v2 = mesh.vertices[t.c]
                var hits: [(Double, Double)] = []
                for (a, b) in [(v0, v1), (v1, v2), (v2, v0)] {
                    if (a.z <= level && b.z > level) || (b.z <= level && a.z > level) {
                        let frac = (level - a.z) / (b.z - a.z)
                        hits.append((a.x + frac * (b.x - a.x), a.y + frac * (b.y - a.y)))
                    }
                }
                if hits.count == 2 {
                    let g0 = ProjectionMath.utmToWgs84(easting: hits[0].0, northing: hits[0].1, zone: zn, isSouthern: south)
                    let g1 = ProjectionMath.utmToWgs84(easting: hits[1].0, northing: hits[1].1, zone: zn, isSouthern: south)
                    segs.append(.lineString([GeoPoint(latitude: g0.latitude, longitude: g0.longitude, altitude: level),
                                             GeoPoint(latitude: g1.latitude, longitude: g1.longitude, altitude: level)]))
                }
            }
            if !segs.isEmpty {
                features.append(KmlFeature(
                    name: String(format: "Kontur RL %.1f m", level),
                    description: "Kontur TIN • Interval \(step) m",
                    folderPath: "Kontur TIN",
                    style: style,
                    attributes: ["Elevation_RL": String(format: "%.2f", level)],
                    geometries: segs
                ))
            }
            level += step
        }
        return KmlDocument(name: "Kontur_\(mesh.title)_\(step)m", features: features)
    }

    /// Exports TIN surface to Surpac ASCII `.str` + `.dtm` pair zipped into `.zip`.
    static func exportSurpacDtmZip(mesh: Mining3DMesh, baseName: String, outputZipURL: URL) throws -> URL {
        var strLines: [String] = ["\(baseName),30-Dec-26,AMM Maps iPad v6.0,", "0,0.000,0.000,0.000,0.000,0.000,0.000"]
        for (i, v) in mesh.vertices.enumerated() {
            strLines.append(String(format: "1,%.3f,%.3f,%.3f,PT_%d", v.y, v.x, v.z, i + 1))
        }
        strLines.append("0,0.000,0.000,0.000,END")
        strLines.append("0,0.000,0.000,0.000,END")

        var dtmLines: [String] = ["\(baseName).str,30-Dec-26,AMM Maps iPad v6.0,", "1,1"]
        for t in mesh.triangles {
            dtmLines.append("\(t.a + 1),\(t.b + 1),\(t.c + 1)")
        }
        dtmLines.append("0,0,0")

        let strData = (strLines.joined(separator: "\r\n") + "\r\n").data(using: .utf8) ?? Data()
        let dtmData = (dtmLines.joined(separator: "\r\n") + "\r\n").data(using: .utf8) ?? Data()
        try ZipArchiveHelper.writeArchive(entries: [
            ZipArchiveHelper.Entry(name: "\(baseName).str", data: strData),
            ZipArchiveHelper.Entry(name: "\(baseName).dtm", data: dtmData)
        ], to: outputZipURL)
        return outputZipURL
    }
}

// MARK: - 5. Survey Instrument Controller Codec (Leica .GSI, Sokkia .SDR, Trimble/Stonex P,N,E,Z,Code + Auto-Linework)

struct SurveyPointRecord: Identifiable {
    let id = UUID()
    let pointId: String
    let easting: Double
    let northing: Double
    let elevation: Double
    let code: String
}

enum SurveyControllerCodec {
    static func parseControllerFile(at url: URL) throws -> [SurveyPointRecord] {
        let ext = url.pathExtension.lowercased()
        let text = try String(contentsOf: url, encoding: .utf8)
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var out: [SurveyPointRecord] = []

        if ext == "gsi" || lines.first?.contains("110") == true || lines.first?.hasPrefix("*11") == true {
            for line in lines {
                let words = line.split(whereSeparator: { $0.isWhitespace })
                var ptId = ""; var e: Double?; var n: Double?; var z = 0.0; var code = ""
                for w in words {
                    let s = w.hasPrefix("*") ? String(w.dropFirst()) : String(w)
                    guard s.count >= 8 else { continue }
                    let wi = String(s.prefix(2))
                    let valPart = String(s.dropFirst(7))
                    switch wi {
                    case "11": ptId = valPart.trimmingCharacters(in: CharacterSet(charactersIn: "0+"))
                    case "81": e = parseGsiMeters(valPart)
                    case "82": n = parseGsiMeters(valPart)
                    case "83": z = parseGsiMeters(valPart) ?? 0.0
                    case "71": code = valPart.trimmingCharacters(in: CharacterSet(charactersIn: "0+"))
                    default: break
                    }
                }
                if let e, let n {
                    out.append(SurveyPointRecord(pointId: ptId.isEmpty ? "GSI\(out.count + 1)" : ptId, easting: e, northing: n, elevation: z, code: code))
                }
            }
        } else if ext == "sdr" {
            for line in lines where line.hasPrefix("08") || line.hasPrefix("02") {
                let parts = line.split(whereSeparator: { $0.isWhitespace || $0 == "," }).map(String.init)
                let nums = parts.compactMap { Double($0) }
                if nums.count >= 3 {
                    let ptId = parts.count > 1 ? parts[1] : "SDR\(out.count + 1)"
                    let code = parts.last ?? ""
                    let (e, n) = nums[0] > 1_000_000 ? (nums[1], nums[0]) : (nums[0], nums[1])
                    out.append(SurveyPointRecord(pointId: ptId, easting: e, northing: n, elevation: nums[2], code: Double(code) == nil ? code : ""))
                }
            }
        } else {
            for (i, line) in lines.enumerated() {
                if i == 0 && line.lowercased().contains("north") { continue }
                let sep: Character = line.contains(",") ? "," : (line.contains(";") ? ";" : " ")
                let cols = line.split(separator: sep, omittingEmptySubsequences: true).map { String($0).trimmingCharacters(in: .whitespaces) }
                guard cols.count >= 4 else { continue }
                let ptId = cols[0]
                guard let c1 = Double(cols[1]), let c2 = Double(cols[2]) else { continue }
                let z = Double(cols[3]) ?? 0.0
                let code = cols.count >= 5 ? cols[4] : ""
                let (e, n) = (c1 > 1_000_000 && c2 < 1_000_000) ? (c2, c1) : (c1, c2)
                out.append(SurveyPointRecord(pointId: ptId, easting: e, northing: n, elevation: z, code: code))
            }
        }
        return out
    }

    private static func parseGsiMeters(_ raw: String) -> Double? {
        let sign = raw.hasPrefix("-") ? -1.0 : 1.0
        let digits = raw.dropFirst().trimmingCharacters(in: .whitespaces)
        guard let iv = Double(digits) else { return nil }
        return sign * (iv / 1000.0)
    }

    static func buildAutoLineworkDocument(
        name: String,
        points: [SurveyPointRecord],
        utmZone: IndonesiaUtmZone,
        autoConnectLinework: Bool = true
    ) -> KmlDocument {
        let zn = utmZone.zone ?? 51
        let south = utmZone.isSouthern ?? true
        var features: [KmlFeature] = []
        var codeGroups: [String: [GeoPoint]] = [:]

        let lineCodes = ["CREST", "TOE", "ROAD", "DRAIN", "BENCH", "RAMP", "BOUND", "BDR", "EDGE", "PIT", "SUMP", "CL", "BERM"]

        for p in points {
            let g = ProjectionMath.utmToWgs84(easting: p.easting, northing: p.northing, zone: zn, isSouthern: south)
            let gp = GeoPoint(latitude: g.latitude, longitude: g.longitude, altitude: p.elevation)
            let codeKey = p.code.uppercased()
            features.append(KmlFeature(
                name: p.pointId,
                description: "Survey \(p.code) • RL \(String(format: "%.2f", p.elevation)) m",
                folderPath: codeKey.isEmpty ? "Survey Points" : codeKey,
                style: KmlStyle(lineColorArgb: 0xFF0EA5E9, lineWidth: 2.0, polyColorArgb: 0x330EA5E9, polyFill: false, polyOutline: false, iconColorArgb: 0xFF0EA5E9),
                attributes: ["PointID": p.pointId, "Code": p.code, "RL": String(format: "%.3f", p.elevation)],
                geometries: [.point(gp)]
            ))
            if autoConnectLinework && !codeKey.isEmpty {
                let isLineCode = lineCodes.contains(where: { codeKey.contains($0) }) || codeKey.count >= 2
                if isLineCode {
                    codeGroups[codeKey, default: []].append(gp)
                }
            }
        }

        if autoConnectLinework {
            for (code, pts) in codeGroups.sorted(by: { $0.key < $1.key }) where pts.count >= 2 {
                let argb: UInt32 = code.contains("CREST") ? 0xFFEF4444 : (code.contains("TOE") ? 0xFF2563EB : (code.contains("ROAD") ? 0xFFF59E0B : 0xFF10B981))
                features.append(KmlFeature(
                    name: "Linework \(code) (\(pts.count) pts)",
                    description: "Auto-Linework Feature Code: \(code)",
                    folderPath: "Auto-Linework",
                    style: KmlStyle(lineColorArgb: argb, lineWidth: 2.8, polyColorArgb: 0x22000000, polyFill: false, polyOutline: false, iconColorArgb: argb),
                    attributes: ["Code": code, "Vertices": "\(pts.count)"],
                    geometries: [.lineString(pts)]
                ))
            }
        }

        return KmlDocument(name: name, features: features)
    }
}

// MARK: - 6. Site Localization & Coordinate Transformer (Local Mine Grid / TM-3° DGN95 ↔ WGS84 UTM)

struct ControlPointPair: Identifiable, Codable {
    var id = UUID().uuidString
    var label: String
    var localX: Double
    var localY: Double
    var localZ: Double
    var utmE: Double
    var utmN: Double
    var utmZ: Double
}

struct Helmert2DParams: Codable {
    var scale: Double
    var rotationDeg: Double
    var shiftE: Double
    var shiftN: Double
    var shiftZ: Double
    var rmsMeters: Double
}

enum SiteLocalizationEngine {
    static func solveHelmert(pairs: [ControlPointPair]) -> Helmert2DParams? {
        guard pairs.count >= 2 else { return nil }
        let n = Double(pairs.count)
        let meanLX = pairs.reduce(0.0) { $0 + $1.localX } / n
        let meanLY = pairs.reduce(0.0) { $0 + $1.localY } / n
        let meanUE = pairs.reduce(0.0) { $0 + $1.utmE } / n
        let meanUN = pairs.reduce(0.0) { $0 + $1.utmN } / n
        let shiftZ = pairs.reduce(0.0) { $0 + ($1.utmZ - $1.localZ) } / n

        var numA = 0.0, numB = 0.0, denom = 0.0
        for p in pairs {
            let x = p.localX - meanLX, y = p.localY - meanLY
            let E = p.utmE - meanUE, N = p.utmN - meanUN
            numA += (x * E + y * N)
            numB += (x * N - y * E)
            denom += (x * x + y * y)
        }
        guard denom > 1e-6 else { return nil }
        let a = numA / denom
        let b = numB / denom
        let scale = hypot(a, b)
        let rotRad = atan2(b, a)
        let shiftE = meanUE - (a * meanLX - b * meanLY)
        let shiftN = meanUN - (b * meanLX + a * meanLY)

        var sqErr = 0.0
        for p in pairs {
            let pe = a * p.localX - b * p.localY + shiftE
            let pn = b * p.localX + a * p.localY + shiftN
            sqErr += pow(pe - p.utmE, 2) + pow(pn - p.utmN, 2)
        }
        let rms = sqrt(sqErr / n)
        return Helmert2DParams(scale: scale, rotationDeg: rotRad * 180.0 / .pi, shiftE: shiftE, shiftN: shiftN, shiftZ: shiftZ, rmsMeters: rms)
    }

    static func transformLocalToUtm(x: Double, y: Double, z: Double, params: Helmert2DParams) -> (Double, Double, Double) {
        let rad = params.rotationDeg * .pi / 180.0
        let a = params.scale * cos(rad)
        let b = params.scale * sin(rad)
        return (a * x - b * y + params.shiftE, b * x + a * y + params.shiftN, z + params.shiftZ)
    }

    static func tm3ToWgs84(easting: Double, northing: Double, centralMeridianDeg: Double) -> GeoPoint {
        let a = 6378137.0
        let f = 1.0 / 298.257223563
        let e2 = 2 * f - f * f
        let ep2 = e2 / (1.0 - e2)
        let k0 = 0.9999
        let x = easting - 200_000.0
        let y = northing - 1_500_000.0
        let m = y / k0
        let e1 = (1.0 - sqrt(1.0 - e2)) / (1.0 + sqrt(1.0 - e2))
        let mu = m / (a * (1.0 - e2 / 4.0 - 3.0 * e2 * e2 / 64.0 - 5.0 * e2 * e2 * e2 / 256.0))
        let phi1 = mu
            + (3.0 * e1 / 2.0 - 27.0 * pow(e1, 3) / 32.0) * sin(2.0 * mu)
            + (21.0 * e1 * e1 / 16.0 - 55.0 * pow(e1, 4) / 32.0) * sin(4.0 * mu)
            + (151.0 * pow(e1, 3) / 96.0) * sin(6.0 * mu)
        let sinP = sin(phi1), cosP = cos(phi1), tanP = tan(phi1)
        let n1 = a / sqrt(1.0 - e2 * sinP * sinP)
        let t1 = tanP * tanP
        let c1 = ep2 * cosP * cosP
        let r1 = a * (1.0 - e2) / pow(1.0 - e2 * sinP * sinP, 1.5)
        let d = x / (n1 * k0)
        let latRad = phi1 - (n1 * tanP / r1) * (d * d / 2.0 - (5.0 + 3.0 * t1 + 10.0 * c1 - 4.0 * c1 * c1 - 9.0 * ep2) * pow(d, 4) / 24.0)
        let lonRad = (centralMeridianDeg * .pi / 180.0) + (d - (1.0 + 2.0 * t1 + c1) * pow(d, 3) / 6.0) / cosP
        return GeoPoint(latitude: latRad * 180.0 / .pi, longitude: lonRad * 180.0 / .pi)
    }
}

// MARK: - 7. Cross-OS Project Package (.ammpack) Exporter & Importer

struct AmmProjectPackageManifest: Codable {
    var version: String = "6.0.0"
    var mapName: String
    var exportedAt: Double
    var placemarks: [UserPlacemark]
    var digitizedFeatures: [DigitizedFeature]
    var hazardZones: [HazardZone]
}

enum AmmProjectPackageCodec {
    static func exportPackage(
        map: PdfMapRecord,
        placemarks: [UserPlacemark],
        digitized: [DigitizedFeature],
        hazardZones: [HazardZone],
        outputURL: URL
    ) throws -> URL {
        var entries: [ZipArchiveHelper.Entry] = []
        let manifest = AmmProjectPackageManifest(
            mapName: map.name,
            exportedAt: Date().timeIntervalSince1970,
            placemarks: placemarks,
            digitizedFeatures: digitized,
            hazardZones: hazardZones
        )
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted]
        entries.append(ZipArchiveHelper.Entry(name: "manifest.json", data: try enc.encode(manifest)))

        for pm in placemarks {
            if let path = pm.photoPath, FileManager.default.fileExists(atPath: path),
               let imgData = try? Data(contentsOf: URL(fileURLWithPath: path)) {
                entries.append(ZipArchiveHelper.Entry(name: "photos/\(URL(fileURLWithPath: path).lastPathComponent)", data: imgData))
            }
        }
        try ZipArchiveHelper.writeArchive(entries: entries, to: outputURL)
        return outputURL
    }

    static func importPackage(from url: URL) throws -> AmmProjectPackageManifest {
        let extracted = try ZipArchiveHelper.readEntries(from: url)
        guard let manifestEntry = extracted.first(where: { $0.name == "manifest.json" }) else {
            throw NSError(domain: "AmmPack", code: 1, userInfo: [NSLocalizedDescriptionKey: "File .ammpack tidak memuat manifest.json."])
        }
        return try JSONDecoder().decode(AmmProjectPackageManifest.self, from: manifestEntry.data)
    }
}
