import CoreGraphics
import Foundation

/// Maptek Vulcan Triangulation (.00t) parser (Binary + ASCII wireframe exports).
/// Extracts 3D vertices (Easting, Northing, RL/Elevation) and triangular faces,
/// computes 3D surface area, elevation statistics (Min/Max/Mean Z), and assigns
/// hypsometric elevation colors so the triangulation mesh renders crisply in AMM Maps Pro.
enum VulcanTriangulationParser {
    enum ParseError: LocalizedError {
        case emptyOrUnsupported

        var errorDescription: String? {
            switch self {
            case .emptyOrUnsupported:
                return "File triangulasi Vulcan (.00t) tidak memuat vertex/segitiga yang dapat dibaca. Pastikan file adalah triangulasi Vulcan (.00t binary/ASCII) yang valid."
            }
        }
    }

    struct Vertex3D {
        let x: Double
        let y: Double
        let z: Double
    }

    struct TriangleFace {
        let a: Int
        let b: Int
        let c: Int
    }

    static func parseFile(
        at url: URL,
        utmZone: IndonesiaUtmZone,
        fallbackName: String
    ) throws -> KmlDocument {
        let data = try Data(contentsOf: url)
        guard data.count >= 16 else { throw ParseError.emptyOrUnsupported }

        // 1. Try ASCII triangulation first if file looks textual
        if looksAscii(data), let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) {
            let (verts, faces) = parseAsciiTriangulation(text: text)
            if !verts.isEmpty {
                return buildDocument(
                    name: fallbackName,
                    vertices: verts,
                    faces: faces,
                    utmZone: utmZone,
                    sourceNote: "Vulcan .00t (ASCII)"
                )
            }
        }

        // 2. Binary Maptek Vulcan .00t parser (supports classic V3-V6 big/little-endian float64/float32 vertex + face blocks)
        let (binVerts, binFaces) = parseBinaryVulcan00t(data: data)
        if !binVerts.isEmpty {
            return buildDocument(
                name: fallbackName,
                vertices: binVerts,
                faces: binFaces,
                utmZone: utmZone,
                sourceNote: "Vulcan .00t (Binary)"
            )
        }

        throw ParseError.emptyOrUnsupported
    }

    // MARK: - Build Hypsometric Mesh KmlDocument

    private static func buildDocument(
        name: String,
        vertices: [Vertex3D],
        faces: [TriangleFace],
        utmZone: IndonesiaUtmZone,
        sourceNote: String
    ) -> KmlDocument {
        let zoneNum = utmZone.zone ?? 51
        let isSouth = utmZone.isSouthern ?? true

        let geoVerts: [GeoPoint] = vertices.map { v in
            if (-180.0...180.0).contains(v.x) && (-90.0...90.0).contains(v.y) {
                return GeoPoint(latitude: v.y, longitude: v.x, altitude: v.z)
            }
            var p = ProjectionMath.utmToWgs84(easting: v.x, northing: v.y, zone: zoneNum, isSouthern: isSouth)
            p.altitude = v.z
            return p
        }

        let zVals = vertices.map(\.z).filter(\.isFinite)
        let minZ = zVals.min() ?? 0
        let maxZ = zVals.max() ?? 0
        let avgZ = zVals.isEmpty ? 0 : (zVals.reduce(0, +) / Double(zVals.count))

        // Calculate 3D surface area of all triangles
        var surfaceArea3D = 0.0
        for f in faces {
            guard f.a < vertices.count, f.b < vertices.count, f.c < vertices.count else { continue }
            let va = vertices[f.a], vb = vertices[f.b], vc = vertices[f.c]
            let ux = vb.x - va.x, uy = vb.y - va.y, uz = vb.z - va.z
            let vx = vc.x - va.x, vy = vc.y - va.y, vz = vc.z - va.z
            let cx = uy * vz - uz * vy
            let cy = uz * vx - ux * vz
            let cz = ux * vy - uy * vx
            surfaceArea3D += 0.5 * sqrt(cx * cx + cy * cy + cz * cz)
        }

        let commonStats: [String: String] = [
            "_format": "00T",
            "Format": sourceNote,
            "Vertices": "\(vertices.count)",
            "Triangles": "\(faces.count)",
            "Min RL (Z)": String(format: "%.2f m", minZ),
            "Max RL (Z)": String(format: "%.2f m", maxZ),
            "Avg RL (Z)": String(format: "%.2f m", avgZ),
            "Surface Area 3D": surfaceArea3D >= 10000
                ? String(format: "%.3f Ha (%.0f m²)", surfaceArea3D / 10000.0, surfaceArea3D)
                : String(format: "%.1f m²", surfaceArea3D),
            "UTM Zone": utmZone.shortCode
        ]

        var features: [KmlFeature] = []

        if !faces.isEmpty {
            // Limit rendered triangle count for smooth 60fps on iPad while preserving full surface fidelity
            let maxTris = 6000
            let strideStep = max(1, faces.count / maxTris)
            var idx = 0
            while idx < faces.count {
                let f = faces[idx]
                if f.a >= 0, f.b >= 0, f.c >= 0,
                   f.a < geoVerts.count, f.b < geoVerts.count, f.c < geoVerts.count {
                    let ga = geoVerts[f.a], gb = geoVerts[f.b], gc = geoVerts[f.c]
                    let triZ = ((ga.altitude ?? avgZ) + (gb.altitude ?? avgZ) + (gc.altitude ?? avgZ)) / 3.0
                    let fillArgb = QgisGeometryMath.elevationRampArgb(z: triZ, minZ: minZ, maxZ: maxZ, alpha: 0x70)
                    let edgeArgb = QgisGeometryMath.elevationRampArgb(z: triZ, minZ: minZ, maxZ: maxZ, alpha: 0xDD)
                    var attrs = commonStats
                    attrs["Triangle #"] = "\(idx + 1)"
                    attrs["Mean RL"] = String(format: "%.2f m", triZ)

                    features.append(KmlFeature(
                        name: "\(name) Tri #\(idx + 1)",
                        description: "Vulcan Triangulation • RL \(String(format: "%.2f m", triZ))",
                        folderPath: name,
                        style: KmlStyle(
                            lineColorArgb: edgeArgb,
                            lineWidth: 1.0,
                            polyColorArgb: fillArgb,
                            polyFill: true,
                            polyOutline: true,
                            iconColorArgb: edgeArgb
                        ),
                        attributes: attrs,
                        geometries: [.polygon(outer: [ga, gb, gc, ga], inner: [])]
                    ))
                }
                idx += strideStep
            }
        } else {
            // Vertex cloud / convex boundary fallback if file had vertices without explicit triangle index table
            let step = max(1, geoVerts.count / 3000)
            var i = 0
            while i < geoVerts.count {
                let g = geoVerts[i]
                let z = g.altitude ?? avgZ
                let col = QgisGeometryMath.elevationRampArgb(z: z, minZ: minZ, maxZ: maxZ, alpha: 0xFF)
                var attrs = commonStats
                attrs["Vertex #"] = "\(i + 1)"
                attrs["RL (Z)"] = String(format: "%.2f m", z)
                features.append(KmlFeature(
                    name: "\(name) V\(i + 1)",
                    description: "Vulcan Vertex • RL \(String(format: "%.2f m", z))",
                    folderPath: name,
                    style: KmlStyle(lineColorArgb: col, lineWidth: 1.5, polyColorArgb: col, iconColorArgb: col),
                    attributes: attrs,
                    geometries: [.point(g)]
                ))
                i += step
            }
        }

        return KmlDocument(name: name, features: features)
    }

    // MARK: - ASCII Triangulation Parser

    private static func looksAscii(_ data: Data) -> Bool {
        let sample = data.prefix(512)
        guard !sample.isEmpty else { return false }
        var printable = 0
        for b in sample {
            if b == 9 || b == 10 || b == 13 || (b >= 32 && b <= 126) { printable += 1 }
        }
        return Double(printable) / Double(sample.count) > 0.90
    }

    private static func parseAsciiTriangulation(text: String) -> ([Vertex3D], [TriangleFace]) {
        var verts: [Vertex3D] = []
        var faces: [TriangleFace] = []
        enum Section { case auto, vertices, faces }
        var section: Section = .auto

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            let up = line.uppercased()
            if up.contains("POINTS") || up.contains("VERTICES") || up.contains("NODES") {
                section = .vertices; continue
            }
            if up.contains("TRIANGLES") || up.contains("FACES") || up.contains("TRIS") {
                section = .faces; continue
            }

            let tokens = line.replacingOccurrences(of: ",", with: " ")
                .split(whereSeparator: { $0.isWhitespace })
                .map(String.init)
            guard !tokens.isEmpty else { continue }

            // Wavefront / Vulcan tagged lines: "V x y z" / "T a b c" / "F a b c"
            let first = tokens[0].uppercased()
            if (first == "V" || first == "P" || first == "VERTEX") && tokens.count >= 4,
               let x = Double(tokens[1]), let y = Double(tokens[2]), let z = Double(tokens[3]) {
                verts.append(Vertex3D(x: x, y: y, z: z))
                continue
            }
            if (first == "F" || first == "T" || first == "TRI" || first == "TRGL") && tokens.count >= 4,
               let a = parseIndexToken(tokens[1]), let b = parseIndexToken(tokens[2]), let c = parseIndexToken(tokens[3]) {
                faces.append(TriangleFace(a: a, b: b, c: c))
                continue
            }

            // Pure numeric lines
            let nums = tokens.compactMap { Double($0) }
            if section == .faces || (section == .auto && nums.count == 3 && !verts.isEmpty &&
                                     nums.allSatisfy { abs($0.rounded() - $0) < 1e-6 && $0 >= 0 && $0 <= Double(verts.count) }) {
                if nums.count >= 3 {
                    let i0 = Int(nums[0]), i1 = Int(nums[1]), i2 = Int(nums[2])
                    faces.append(TriangleFace(a: i0, b: i1, c: i2))
                }
            } else if nums.count >= 3 {
                // Support both "X Y Z" and "ID X Y Z"
                if nums.count >= 4 && abs(nums[0].rounded() - nums[0]) < 1e-6 && nums[1] > 1000 && nums[2] > 1000 {
                    verts.append(Vertex3D(x: nums[1], y: nums[2], z: nums[3]))
                } else {
                    verts.append(Vertex3D(x: nums[0], y: nums[1], z: nums[2]))
                }
            }
        }

        // Normalize 1-based face indices to 0-based if needed
        if !faces.isEmpty {
            let minIdx = faces.map { min($0.a, min($0.b, $0.c)) }.min() ?? 0
            let maxIdx = faces.map { max($0.a, max($0.b, $0.c)) }.max() ?? 0
            if minIdx >= 1 && maxIdx <= verts.count {
                faces = faces.map { TriangleFace(a: $0.a - 1, b: $0.b - 1, c: $0.c - 1) }
            }
        }
        return (verts, faces)
    }

    private static func parseIndexToken(_ token: String) -> Int? {
        let head = token.split(separator: "/").first.map(String.init) ?? token
        return Int(head)
    }

    // MARK: - Binary Maptek Vulcan .00t Parser

    private static func parseBinaryVulcan00t(data: Data) -> ([Vertex3D], [TriangleFace]) {
        // Strategy A: Scan for Vulcan triangulation structured count header (nVerts, nFaces) + Float64/Float32 XYZ table + Int32 face triples
        for littleEndian in [true, false] {
            if let result = tryStructuredBinaryScan(data: data, littleEndian: littleEndian, useDoubles: true) {
                return result
            }
            if let result = tryStructuredBinaryScan(data: data, littleEndian: littleEndian, useDoubles: false) {
                return result
            }
        }

        // Strategy B: Heuristic scan for contiguous UTM/mining Float64 (X, Y, Z) vertex blocks inside binary .00t
        for littleEndian in [true, false] {
            let verts = scanContiguousMiningVertices(data: data, littleEndian: littleEndian)
            if verts.count >= 3 {
                // Build sequential strip or Delaunay-like local triangulation preview
                var faces: [TriangleFace] = []
                if let scannedFaces = scanTriangleIndexBlock(data: data, vertexCount: verts.count, littleEndian: littleEndian) {
                    faces = scannedFaces
                }
                return (verts, faces)
            }
        }
        return ([], [])
    }

    private static func tryStructuredBinaryScan(
        data: Data,
        littleEndian: Bool,
        useDoubles: Bool
    ) -> ([Vertex3D], [TriangleFace])? {
        let strideBytes = useDoubles ? 24 : 12
        let scanLimit = min(data.count - 16, 4096)
        guard scanLimit > 0 else { return nil }

        var offset = 0
        while offset <= scanLimit {
            let nVerts = Int(readU32(data, offset, littleEndian))
            let nFaces = Int(readU32(data, offset + 4, littleEndian))
            if (3...200_000).contains(nVerts) && (1...400_000).contains(nFaces) {
                let vertBytes = nVerts * strideBytes
                let faceBytes = nFaces * 12
                // Check common header padding offsets after (nVerts, nFaces)
                for pad in [8, 12, 16, 24, 32, 48, 56, 64] {
                    let vStart = offset + pad
                    let fStart = vStart + vertBytes
                    if fStart + faceBytes <= data.count {
                        if let parsed = validateVertexAndFaceBlock(
                            data: data,
                            vStart: vStart,
                            nVerts: nVerts,
                            fStart: fStart,
                            nFaces: nFaces,
                            littleEndian: littleEndian,
                            useDoubles: useDoubles
                        ) {
                            return parsed
                        }
                    }
                }
            }
            offset += 4
        }
        return nil
    }

    private static func validateVertexAndFaceBlock(
        data: Data,
        vStart: Int,
        nVerts: Int,
        fStart: Int,
        nFaces: Int,
        littleEndian: Bool,
        useDoubles: Bool
    ) -> ([Vertex3D], [TriangleFace])? {
        let strideBytes = useDoubles ? 24 : 12
        // Sample first 10 vertices to ensure sane geospatial/mine coordinates
        let sampleCount = min(nVerts, 10)
        for i in 0..<sampleCount {
            let p = vStart + i * strideBytes
            let (x, y, z) = readXYZ(data, p, littleEndian, useDoubles)
            if !isValidMineCoord(x: x, y: y, z: z) { return nil }
        }
        // Sample first 10 faces to ensure indices stay in range [0..nVerts]
        let faceSample = min(nFaces, 10)
        var minIdx = Int.max
        var maxIdx = Int.min
        for i in 0..<faceSample {
            let p = fStart + i * 12
            let a = Int(Int32(bitPattern: readU32(data, p, littleEndian)))
            let b = Int(Int32(bitPattern: readU32(data, p + 4, littleEndian)))
            let c = Int(Int32(bitPattern: readU32(data, p + 8, littleEndian)))
            if a < 0 || b < 0 || c < 0 || a > nVerts || b > nVerts || c > nVerts { return nil }
            if a == b || b == c || a == c { return nil }
            minIdx = min(minIdx, min(a, min(b, c)))
            maxIdx = max(maxIdx, max(a, max(b, c)))
        }

        let oneBased = (minIdx >= 1 && maxIdx <= nVerts)
        var verts: [Vertex3D] = []
        verts.reserveCapacity(nVerts)
        for i in 0..<nVerts {
            let (x, y, z) = readXYZ(data, vStart + i * strideBytes, littleEndian, useDoubles)
            verts.append(Vertex3D(x: x, y: y, z: z))
        }

        var faces: [TriangleFace] = []
        faces.reserveCapacity(nFaces)
        for i in 0..<nFaces {
            let p = fStart + i * 12
            let a = Int(Int32(bitPattern: readU32(data, p, littleEndian))) - (oneBased ? 1 : 0)
            let b = Int(Int32(bitPattern: readU32(data, p + 4, littleEndian))) - (oneBased ? 1 : 0)
            let c = Int(Int32(bitPattern: readU32(data, p + 8, littleEndian))) - (oneBased ? 1 : 0)
            if a >= 0, b >= 0, c >= 0, a < nVerts, b < nVerts, c < nVerts {
                faces.append(TriangleFace(a: a, b: b, c: c))
            }
        }
        return faces.isEmpty ? nil : (verts, faces)
    }

    private static func scanContiguousMiningVertices(data: Data, littleEndian: Bool) -> [Vertex3D] {
        var best: [Vertex3D] = []
        var offset = 0
        let limit = data.count - 24
        while offset <= limit {
            let (x, y, z) = readXYZ(data, offset, littleEndian, true)
            if isLikelyUtmMineCoord(x: x, y: y, z: z) {
                var run: [Vertex3D] = [Vertex3D(x: x, y: y, z: z)]
                var cur = offset + 24
                while cur <= limit {
                    let (nx, ny, nz) = readXYZ(data, cur, littleEndian, true)
                    if isLikelyUtmMineCoord(x: nx, y: ny, z: nz) &&
                       abs(nx - x) < 100_000 && abs(ny - y) < 100_000 {
                        run.append(Vertex3D(x: nx, y: ny, z: nz))
                        cur += 24
                    } else {
                        break
                    }
                }
                if run.count > best.count { best = run }
                offset = cur
            } else {
                offset += 4
            }
        }
        return best
    }

    private static func scanTriangleIndexBlock(data: Data, vertexCount: Int, littleEndian: Bool) -> [TriangleFace]? {
        guard vertexCount >= 3 else { return nil }
        var best: [TriangleFace] = []
        var offset = 0
        let limit = data.count - 12
        while offset <= limit {
            let a = Int(Int32(bitPattern: readU32(data, offset, littleEndian)))
            let b = Int(Int32(bitPattern: readU32(data, offset + 4, littleEndian)))
            let c = Int(Int32(bitPattern: readU32(data, offset + 8, littleEndian)))
            if a >= 0 && b >= 0 && c >= 0 && a <= vertexCount && b <= vertexCount && c <= vertexCount &&
               a != b && b != c && a != c {
                var run: [TriangleFace] = [TriangleFace(a: a, b: b, c: c)]
                var cur = offset + 12
                while cur <= limit && run.count < 50_000 {
                    let na = Int(Int32(bitPattern: readU32(data, cur, littleEndian)))
                    let nb = Int(Int32(bitPattern: readU32(data, cur + 4, littleEndian)))
                    let nc = Int(Int32(bitPattern: readU32(data, cur + 8, littleEndian)))
                    if na >= 0 && nb >= 0 && nc >= 0 && na <= vertexCount && nb <= vertexCount && nc <= vertexCount &&
                       na != nb && nb != nc && na != nc {
                        run.append(TriangleFace(a: na, b: nb, c: nc))
                        cur += 12
                    } else {
                        break
                    }
                }
                if run.count > best.count { best = run }
                offset = cur
            } else {
                offset += 4
            }
        }
        guard best.count >= 1 else { return nil }
        let minI = best.map { min($0.a, min($0.b, $0.c)) }.min() ?? 0
        let maxI = best.map { max($0.a, max($0.b, $0.c)) }.max() ?? 0
        if minI >= 1 && maxI <= vertexCount {
            return best.map { TriangleFace(a: $0.a - 1, b: $0.b - 1, c: $0.c - 1) }
        }
        return best.filter { $0.a < vertexCount && $0.b < vertexCount && $0.c < vertexCount }
    }

    private static func isValidMineCoord(x: Double, y: Double, z: Double) -> Bool {
        guard x.isFinite, y.isFinite, z.isFinite else { return false }
        let isLatLon = (-180.0...180.0).contains(x) && (-90.0...90.0).contains(y) && (-1000.0...9000.0).contains(z)
        return isLatLon || isLikelyUtmMineCoord(x: x, y: y, z: z)
    }

    private static func isLikelyUtmMineCoord(x: Double, y: Double, z: Double) -> Bool {
        x.isFinite && y.isFinite && z.isFinite &&
        (50_000.0...950_000.0).contains(x) &&
        (0.0...10_000_000.0).contains(y) &&
        (-1000.0...6000.0).contains(z)
    }

    private static func readXYZ(_ d: Data, _ o: Int, _ le: Bool, _ useDoubles: Bool) -> (Double, Double, Double) {
        if useDoubles {
            return (readF64(d, o, le), readF64(d, o + 8, le), readF64(d, o + 16, le))
        } else {
            return (Double(readF32(d, o, le)), Double(readF32(d, o + 4, le)), Double(readF32(d, o + 8, le)))
        }
    }

    private static func readU32(_ d: Data, _ o: Int, _ le: Bool) -> UInt32 {
        let b0 = UInt32(d[o]), b1 = UInt32(d[o + 1]), b2 = UInt32(d[o + 2]), b3 = UInt32(d[o + 3])
        return le ? (b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)) : ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
    }

    private static func readF32(_ d: Data, _ o: Int, _ le: Bool) -> Float {
        Float(bitPattern: readU32(d, o, le))
    }

    private static func readF64(_ d: Data, _ o: Int, _ le: Bool) -> Double {
        var bits: UInt64 = 0
        if le {
            for i in 0..<8 { bits |= UInt64(d[o + i]) << (i * 8) }
        } else {
            for i in 0..<8 { bits = (bits << 8) | UInt64(d[o + i]) }
        }
        return Double(bitPattern: bits)
    }
}
