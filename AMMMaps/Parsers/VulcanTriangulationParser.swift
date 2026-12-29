import Foundation

/// Clean-room Maptek Vulcan `.00t` Triangulation Parser (v4.1 — Raw & `vulZ`-Compressed Binary + ASCII).
///
/// Exact binary layout after transparent `vulZ` unwrapping:
/// - Fixed 120-byte header (`0x00..0x77`):
///   - `0x00..0x17`: 24-byte ASCII name
///   - `0x30..0x47`: 24-byte creator/timestamp stamp
///   - `0x48..0x4B`: Big-Endian UInt32 `n_vertices`
///   - `0x60..0x63`: Big-Endian UInt32 `n_triangles`
/// - `0x78`: `n_vertices * 24` bytes of Big-Endian `>3d` `(X, Y, Z)` float64 vertices
/// - `0x78 + n_vertices * 24`: `n_triangles * 24` bytes of Big-Endian `>3i` 1-based vertex indices + 12 trailing slot bytes
/// - Optional little-endian `0x05` typed property dictionary footer
///
/// Outputs BOTH a 2D georeferenced `KmlDocument` (hypsometric color-ramped plan projection)
/// AND a full 3D `Mining3DMesh` ready for the interactive SceneKit + Metal 3D Viewer on iPad!
enum VulcanTriangulationParser {
    struct ParseResult {
        let document: KmlDocument
        let mesh3D: Mining3DMesh
    }

    enum VulcanError: LocalizedError {
        case emptyOrInvalid(String)
        var errorDescription: String? {
            switch self {
            case .emptyOrInvalid(let msg): return msg
            }
        }
    }

    static func parseFile(
        at url: URL,
        utmZone: IndonesiaUtmZone,
        fallbackName: String,
        layerId: String? = nil
    ) throws -> KmlDocument {
        let res = try parseFull(at: url, utmZone: utmZone, fallbackName: fallbackName)
        if let lid = layerId {
            Mining3DLayerStore.shared.set(.mesh(id: UUID().uuidString, layerId: lid, mesh: res.mesh3D), forLayerId: lid)
        }
        return res.document
    }

    static func parseFull(
        at url: URL,
        utmZone: IndonesiaUtmZone,
        fallbackName: String
    ) throws -> ParseResult {
        let raw = try Data(contentsOf: url, options: .mappedIfSafe)
        guard !raw.isEmpty else {
            throw VulcanError.emptyOrInvalid("File Vulcan .00t kosong.")
        }

        // 1. Transparently unwrap `vulZ` compression container if present (Vulcan v8+)
        let (dec, vulzHdr) = try VulzContainer.unwrap(raw)

        // 2. Try exact Vulcan binary 120-byte header format first
        if let parsed = parseExactBinary00t(data: dec, fallbackName: fallbackName, isCompressed: vulzHdr != nil) {
            return buildOutputs(
                title: parsed.name.isEmpty ? fallbackName : parsed.name,
                creatorStamp: parsed.creator,
                isCompressed: vulzHdr != nil,
                vertices: parsed.vertices,
                triangles: parsed.triangles,
                extraProps: parsed.properties,
                utmZone: utmZone
            )
        }

        // 3. Fallback: ASCII / exported text triangulation (.00t / .tri)
        if let text = String(data: dec, encoding: .utf8) ?? String(data: dec, encoding: .isoLatin1),
           let ascii = parseAsciiTriangulation(text: text),
           !ascii.vertices.isEmpty {
            return buildOutputs(
                title: fallbackName,
                creatorStamp: "ASCII Triangulation",
                isCompressed: vulzHdr != nil,
                vertices: ascii.vertices,
                triangles: ascii.triangles,
                extraProps: [:],
                utmZone: utmZone
            )
        }

        throw VulcanError.emptyOrInvalid(
            "File .00t Vulcan tidak memiliki struktur header 120-byte atau vulZ yang valid (\(raw.count) byte)."
        )
    }

    // MARK: - Exact Maptek Vulcan 120-Byte Big-Endian Binary Reader

    private struct Raw00t {
        let name: String
        let creator: String
        let vertices: [Vec3D]
        let triangles: [TriIndex]
        let properties: [String: String]
    }

    private static func parseExactBinary00t(data: Data, fallbackName: String, isCompressed: Bool) -> Raw00t? {
        guard data.count >= 0x78 else { return nil }

        let nVerts = Int(readU32BE(data, 0x48))
        let nTris = Int(readU32BE(data, 0x60))
        guard nVerts >= 3, nVerts <= 5_000_000, nTris >= 0, nTris <= 10_000_000 else {
            return nil
        }

        let vStart = 0x78
        let tStart = vStart + nVerts * 24
        let tEnd = tStart + nTris * 24
        guard tEnd <= data.count else { return nil }

        let name = readCleanAscii(data, offset: 0x00, length: 24)
        let creator = readCleanAscii(data, offset: 0x30, length: 24)

        var vertices: [Vec3D] = []
        vertices.reserveCapacity(nVerts)
        var finiteCount = 0
        for i in 0..<nVerts {
            let off = vStart + i * 24
            let x = readDoubleBE(data, off)
            let y = readDoubleBE(data, off + 8)
            let z = readDoubleBE(data, off + 16)
            if x.isFinite && y.isFinite && z.isFinite {
                finiteCount += 1
                vertices.append(Vec3D(x: x, y: y, z: z))
            } else {
                vertices.append(Vec3D(x: 0, y: 0, z: 0))
            }
        }
        guard finiteCount >= 3 else { return nil }

        var triangles: [TriIndex] = []
        triangles.reserveCapacity(nTris)
        for i in 0..<nTris {
            let off = tStart + i * 24
            let a = Int(readI32BE(data, off)) - 1
            let b = Int(readI32BE(data, off + 4)) - 1
            let c = Int(readI32BE(data, off + 8)) - 1
            if a >= 0 && a < nVerts && b >= 0 && b < nVerts && c >= 0 && c < nVerts && a != b && b != c && a != c {
                triangles.append(TriIndex(a: a, b: b, c: c))
            }
        }

        // Optional Vulcan v6+ little-endian typed property dictionary footer
        var props: [String: String] = [:]
        let tailLen = data.count - tEnd
        if tailLen >= 13 && data[tEnd + 8] == 0x05 {
            props = parsePropertyDict(data, offset: tEnd + 8)
        }

        return Raw00t(
            name: name.isEmpty ? fallbackName : name,
            creator: creator,
            vertices: vertices,
            triangles: triangles,
            properties: props
        )
    }

    private static func parsePropertyDict(_ data: Data, offset: Int) -> [String: String] {
        guard offset + 5 <= data.count, data[offset] == 0x05 else { return [:] }
        let totalLen = Int(readU32LE(data, offset + 1))
        let end = min(offset + totalLen, data.count)
        var pos = offset + 5
        var out: [String: String] = [:]

        while pos + 4 <= end {
            let krecLen = Int(readU32LE(data, pos))
            guard krecLen >= 4, pos + krecLen <= end else { break }
            let keyData = data.subdata(in: (pos + 4)..<(pos + krecLen))
            let key = (String(data: keyData, encoding: .isoLatin1) ?? "").trimmingCharacters(in: .controlCharacters.union(.whitespaces))
            pos += krecLen

            guard pos + 5 <= end else { break }
            let vtype = data[pos]
            let vrecLen = Int(readU32LE(data, pos + 1))
            guard vrecLen >= 5, pos + vrecLen <= end else { break }
            let bodyStart = pos + 5
            let bodyLen = vrecLen - 5

            if !key.isEmpty {
                switch vtype {
                case 0x01, 0x04:
                    if bodyLen >= 8 {
                        let d = readDoubleLE(data, bodyStart)
                        if d.isFinite { out[key] = String(format: "%.3f", d) }
                    }
                case 0x02:
                    let s = String(data: data.subdata(in: bodyStart..<(bodyStart + bodyLen)), encoding: .isoLatin1) ?? ""
                    let clean = s.trimmingCharacters(in: .controlCharacters.union(.whitespaces))
                    if !clean.isEmpty { out[key] = clean }
                case 0x03:
                    if bodyLen >= 4 {
                        out[key] = "\(readI32LE(data, bodyStart))"
                    }
                default:
                    break
                }
            }
            pos += vrecLen
        }
        return out
    }

    // MARK: - ASCII Fallback

    private static func parseAsciiTriangulation(text: String) -> (vertices: [Vec3D], triangles: [TriIndex])? {
        var vertices: [Vec3D] = []
        var triangles: [TriIndex] = []
        let lines = text.components(separatedBy: .newlines)
        var mode = 0 // 1 = vertices, 2 = triangles

        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            let up = line.uppercased()
            if up.contains("VERT") || up == "POINTS" || up == "NODES" { mode = 1; continue }
            if up.contains("TRI") || up == "FACES" || up == "ELEMENTS" { mode = 2; continue }

            let toks = line.replacingOccurrences(of: ",", with: " ")
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
            if toks.count >= 3 {
                if mode == 2, let a = Int(toks[0]), let b = Int(toks[1]), let c = Int(toks[2]) {
                    let base = (a > 0 && b > 0 && c > 0) ? 1 : 0
                    triangles.append(TriIndex(a: a - base, b: b - base, c: c - base))
                } else if let x = Double(toks[0]), let y = Double(toks[1]), let z = Double(toks[2]),
                          abs(x) > 10 || abs(y) > 10 {
                    vertices.append(Vec3D(x: x, y: y, z: z))
                } else if toks.count >= 4,
                          let x = Double(toks[1]), let y = Double(toks[2]), let z = Double(toks[3]) {
                    vertices.append(Vec3D(x: x, y: y, z: z))
                }
            }
        }
        guard !vertices.isEmpty else { return nil }
        let validTris = triangles.filter {
            $0.a >= 0 && $0.a < vertices.count &&
            $0.b >= 0 && $0.b < vertices.count &&
            $0.c >= 0 && $0.c < vertices.count
        }
        return (vertices, validTris)
    }

    // MARK: - Build 3D Mesh + 2D Plan-View KmlDocument

    static func buildOutputs(
        title: String,
        creatorStamp: String,
        isCompressed: Bool,
        vertices: [Vec3D],
        triangles: [TriIndex],
        extraProps: [String: String],
        utmZone: IndonesiaUtmZone,
        sourceFormatLabel: String = "Maptek Vulcan (.00t)"
    ) -> ParseResult {
        var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        var minZ = Double.greatestFiniteMagnitude, maxZ = -Double.greatestFiniteMagnitude

        for v in vertices {
            minX = min(minX, v.x); maxX = max(maxX, v.x)
            minY = min(minY, v.y); maxY = max(maxY, v.y)
            minZ = min(minZ, v.z); maxZ = max(maxZ, v.z)
        }
        if !minZ.isFinite { minZ = 0; maxZ = 0 }

        // Compute true 3D surface area
        var totalArea3D = 0.0
        for t in triangles {
            let p1 = vertices[t.a], p2 = vertices[t.b], p3 = vertices[t.c]
            let ux = p2.x - p1.x, uy = p2.y - p1.y, uz = p2.z - p1.z
            let vx = p3.x - p1.x, vy = p3.y - p1.y, vz = p3.z - p1.z
            let cx = uy * vz - uz * vy
            let cy = uz * vx - ux * vz
            let cz = ux * vy - uy * vx
            totalArea3D += 0.5 * sqrt(cx * cx + cy * cy + cz * cz)
        }

        var meta: [String: String] = [
            "_format": sourceFormatLabel,
            "Kompresi": isCompressed ? "vulZ (Vulcan v8+)" : "Uncompressed Binary",
            "Jumlah Vertex": "\(vertices.count)",
            "Jumlah Segitiga": "\(triangles.count)",
            "Elevasi Min (RL)": String(format: "%.2f m", minZ),
            "Elevasi Max (RL)": String(format: "%.2f m", maxZ),
            "Luas Permukaan 3D": totalArea3D >= 10_000
                ? String(format: "%.2f Ha (%.0f m²)", totalArea3D / 10_000.0, totalArea3D)
                : String(format: "%.1f m²", totalArea3D),
            "Zona UTM": utmZone.shortCode
        ]
        if !creatorStamp.isEmpty { meta["Pembuat"] = creatorStamp }
        for (k, v) in extraProps.prefix(6) { meta[k] = v }

        let mesh3D = Mining3DMesh(
            title: title,
            sourceFormat: sourceFormatLabel,
            vertices: vertices,
            triangles: triangles,
            polylines: [],
            minBound: Vec3D(x: minX, y: minY, z: minZ),
            maxBound: Vec3D(x: maxX, y: maxY, z: maxZ),
            surfaceArea3D: totalArea3D,
            metadata: meta
        )

        // Convert vertices to WGS84 for 2D plan-view overlay (subsample cleanly if > 3,500 triangles so 2D pan/zoom stays 60fps)
        let epsg = utmZone.epsg ?? 0
        var projectedVerts: [GeoPoint?] = []
        projectedVerts.reserveCapacity(vertices.count)
        for v in vertices {
            projectedVerts.append(
                GeoPackageParser.projectToWgs84(x: v.x, y: v.y, z: v.z, epsgCode: epsg, fallbackUtmZone: utmZone)
            )
        }

        var features: [KmlFeature] = []
        if !triangles.isEmpty {
            let maxDrawTris = 3200
            let strideStep = max(1, triangles.count / maxDrawTris)
            let numBuckets = 6
            var bucketGeoms = Array(repeating: [KmlGeometry](), count: numBuckets)

            for idx in stride(from: 0, to: triangles.count, by: strideStep) {
                let t = triangles[idx]
                guard let g1 = projectedVerts[t.a], let g2 = projectedVerts[t.b], let g3 = projectedVerts[t.c] else { continue }
                let avgZ = (vertices[t.a].z + vertices[t.b].z + vertices[t.c].z) / 3.0
                let ratio = (maxZ > minZ) ? min(max((avgZ - minZ) / (maxZ - minZ), 0.0), 0.9999) : 0.5
                let bucket = Int(ratio * Double(numBuckets))
                bucketGeoms[bucket].append(.polygon(outer: [g1, g2, g3, g1], inner: []))
            }

            for b in 0..<numBuckets where !bucketGeoms[b].isEmpty {
                let zLow = minZ + (maxZ - minZ) * (Double(b) / Double(numBuckets))
                let zHigh = minZ + (maxZ - minZ) * (Double(b + 1) / Double(numBuckets))
                let zMid = 0.5 * (zLow + zHigh)
                let fillArgb = QgisGeometryMath.elevationRampArgb(z: zMid, minZ: minZ, maxZ: maxZ, alpha: 0x58)
                let lineArgb = QgisGeometryMath.elevationRampArgb(z: zMid, minZ: minZ, maxZ: maxZ, alpha: 0xDD)
                var attrs = meta
                attrs["Rentang RL Band"] = String(format: "%.1f – %.1f m", zLow, zHigh)
                features.append(KmlFeature(
                    name: "\(title) (RL \(String(format: "%.0f–%.0f", zLow, zHigh))m)",
                    description: "\(sourceFormatLabel) • \(triangles.count) segitiga • Ketuk tombol 3D untuk putar model 3D",
                    folderPath: title,
                    style: KmlStyle(
                        lineColorArgb: lineArgb,
                        lineWidth: 1.0,
                        polyColorArgb: fillArgb,
                        polyFill: true,
                        polyOutline: true,
                        iconColorArgb: lineArgb
                    ),
                    attributes: attrs,
                    geometries: bucketGeoms[b]
                ))
            }
        } else {
            // Point-cloud fallback if 0 triangles
            let step = max(1, vertices.count / 1500)
            var geoms: [KmlGeometry] = []
            for i in stride(from: 0, to: vertices.count, by: step) {
                if let gp = projectedVerts[i] { geoms.append(.point(gp)) }
            }
            if !geoms.isEmpty {
                features.append(KmlFeature(
                    name: title,
                    description: "\(sourceFormatLabel) • \(vertices.count) titik 3D",
                    folderPath: title,
                    style: KmlStyle(lineColorArgb: 0xFFEA580C, lineWidth: 1.5, polyColorArgb: 0x44EA580C, iconColorArgb: 0xFFEA580C),
                    attributes: meta,
                    geometries: geoms
                ))
            }
        }

        return ParseResult(document: KmlDocument(name: title, features: features), mesh3D: mesh3D)
    }

    // MARK: - Binary Helpers

    private static func readCleanAscii(_ d: Data, offset: Int, length: Int) -> String {
        guard offset >= 0, offset + length <= d.count else { return "" }
        let slice = d.subdata(in: offset..<(offset + length))
        let zeroCut = slice.firstIndex(of: 0) ?? slice.count
        return (String(data: slice.prefix(zeroCut), encoding: .isoLatin1) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func readU32BE(_ d: Data, _ o: Int) -> UInt32 {
        (UInt32(d[o]) << 24) | (UInt32(d[o + 1]) << 16) | (UInt32(d[o + 2]) << 8) | UInt32(d[o + 3])
    }

    private static func readI32BE(_ d: Data, _ o: Int) -> Int32 {
        Int32(bitPattern: readU32BE(d, o))
    }

    private static func readDoubleBE(_ d: Data, _ o: Int) -> Double {
        var bits: UInt64 = 0
        for i in 0..<8 { bits = (bits << 8) | UInt64(d[o + i]) }
        return Double(bitPattern: bits)
    }

    private static func readU32LE(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
    }

    private static func readI32LE(_ d: Data, _ o: Int) -> Int32 {
        Int32(bitPattern: readU32LE(d, o))
    }

    private static func readDoubleLE(_ d: Data, _ o: Int) -> Double {
        var bits: UInt64 = 0
        for i in 0..<8 { bits |= UInt64(d[o + i]) << (i * 8) }
        return Double(bitPattern: bits)
    }
}
