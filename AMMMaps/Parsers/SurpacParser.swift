import Foundation

/// Clean-room GEOVIA Surpac Parser for AMM Maps Pro iPad (v4.1):
/// - `.str`: ASCII & Surpac 6.9+ big-endian binary strings (Y Northing, X Easting, Z RL)
/// - `.dtm`: ASCII (`OBJECT`/`TRISOLATION` + legacy inline-vertex) & Surpac 6.9+ binary wireframes
/// - `.mdl`: Binary Octree Block Models (Version 3.0 & Version 4.0, 4-byte & 8-byte Morton codes)
///
/// Produces BOTH 2D georeferenced `KmlDocument` layers AND full 3D `Mining3DModel` assets
/// for the interactive SceneKit + Metal 3D Viewer!
enum SurpacParser {
    enum SurpacError: LocalizedError {
        case invalidFormat(String)
        case missingCompanionStr(suggestedName: String)

        var errorDescription: String? {
            switch self {
            case .invalidFormat(let msg):
                return msg
            case .missingCompanionStr(let name):
                return "File Surpac .dtm membutuhkan pasangan file string '\(name)' agar koordinat vertex 3D dapat direkonstruksi."
            }
        }
    }

    struct ParsedStr {
        let name: String
        let isBinary: Bool
        let strings: [Polyline3D]
        let allPoints: [Vec3D]
        /// Preserves 1-based `.dtm` record slots (`nil` on `0,0,0,0` segment breaks!)
        let recordPoints: [Vec3D?]
    }

    // MARK: - 1. Surpac String File (.str)

    static func parseStrFile(
        at url: URL,
        utmZone: IndonesiaUtmZone,
        fallbackName: String,
        layerId: String? = nil
    ) throws -> (document: KmlDocument, mesh3D: Mining3DMesh) {
        let parsed = try readRawStr(at: url, fallbackName: fallbackName)
        guard !parsed.allPoints.isEmpty else {
            throw SurpacError.invalidFormat("File Surpac .str tidak memuat koordinat titik yang terbaca.")
        }

        var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        var minZ = Double.greatestFiniteMagnitude, maxZ = -Double.greatestFiniteMagnitude
        for p in parsed.allPoints {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
            minZ = min(minZ, p.z); maxZ = max(maxZ, p.z)
        }

        let meta: [String: String] = [
            "_format": parsed.isBinary ? "Surpac .str (Binary 6.9+)" : "Surpac .str (ASCII)",
            "Jumlah String": "\(parsed.strings.count)",
            "Jumlah Titik": "\(parsed.allPoints.count)",
            "Elevasi Min (RL)": String(format: "%.2f m", minZ),
            "Elevasi Max (RL)": String(format: "%.2f m", maxZ),
            "Zona UTM": utmZone.shortCode
        ]

        let mesh = Mining3DMesh(
            title: parsed.name.isEmpty ? fallbackName : parsed.name,
            sourceFormat: parsed.isBinary ? "Surpac .str (Binary)" : "Surpac .str (ASCII)",
            vertices: parsed.allPoints,
            triangles: [],
            polylines: parsed.strings,
            minBound: Vec3D(x: minX, y: minY, z: minZ),
            maxBound: Vec3D(x: maxX, y: maxY, z: maxZ),
            surfaceArea3D: 0,
            metadata: meta
        )
        if let lid = layerId {
            Mining3DLayerStore.shared.set(.mesh(id: UUID().uuidString, layerId: lid, mesh: mesh), forLayerId: lid)
        }

        // Convert to 2D KmlDocument colored by String ID
        let epsg = utmZone.epsg ?? 0
        let palette: [UInt32] = [0xFF0891B2, 0xFFEA580C, 0xFF16A34A, 0xFF7C3AED, 0xFFDC2626, 0xFFD97706, 0xFF2563EB, 0xFFDB2777]
        var features: [KmlFeature] = []
        for s in parsed.strings {
            let geoPts = s.points.compactMap {
                GeoPackageParser.projectToWgs84(x: $0.x, y: $0.y, z: $0.z, epsgCode: epsg, fallbackUtmZone: utmZone)
            }
            guard !geoPts.isEmpty else { continue }
            let col = palette[abs(s.stringId) % palette.count]
            let geom: KmlGeometry
            if geoPts.count >= 3,
               let first = geoPts.first, let last = geoPts.last,
               GeoMath.distanceMeters(first, last) < 0.25 {
                geom = .polygon(outer: geoPts, inner: [])
            } else if geoPts.count >= 2 {
                geom = .lineString(geoPts)
            } else {
                geom = .point(geoPts[0])
            }
            var attrs = meta
            attrs["String ID"] = "\(s.stringId)"
            if !s.label.isEmpty { attrs["Deskripsi"] = s.label }
            features.append(KmlFeature(
                name: s.label.isEmpty ? "String \(s.stringId)" : "String \(s.stringId) (\(s.label))",
                description: "Surpac .str • \(s.points.count) titik",
                folderPath: fallbackName,
                style: KmlStyle(
                    lineColorArgb: col,
                    lineWidth: 2.0,
                    polyColorArgb: (col & 0x00FFFFFF) | 0x26000000,
                    polyFill: false,
                    polyOutline: true,
                    iconColorArgb: col
                ),
                attributes: attrs,
                geometries: [geom]
            ))
        }
        return (KmlDocument(name: fallbackName, features: features), mesh)
    }

    static func readRawStr(at url: URL, fallbackName: String = "") throws -> ParsedStr {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard !data.isEmpty else { throw SurpacError.invalidFormat("File .str kosong.") }
        if data.contains(0) {
            return try readBinaryStr(data: data, fallbackName: fallbackName)
        }
        return try readAsciiStr(data: data, fallbackName: fallbackName)
    }

    private static func readBinaryStr(data: Data, fallbackName: String) throws -> ParsedStr {
        guard let (line1, p1) = readAsciiLine(data, from: 0),
              let (_, p2) = readAsciiLine(data, from: p1) else {
            throw SurpacError.invalidFormat("Header binary .str Surpac tidak valid.")
        }
        var pos = p2
        guard pos + 5 <= data.count,
              data[pos] == 0, data[pos + 1] == 0, data[pos + 2] == 0, data[pos + 3] == 0, data[pos + 4] == 0 else {
            throw SurpacError.invalidFormat("Prefix 5-byte NUL binary .str Surpac tidak ditemukan.")
        }
        pos += 5

        let endMarker: [UInt8] = [0x45, 0x4E, 0x44, 0x00] // END\0
        let endPos: Int
        if data.count >= pos + 4 && Array(data.suffix(4)) == endMarker {
            endPos = data.count - 4
        } else {
            endPos = data.count
        }

        let hdrName = line1.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? fallbackName
        var strings: [Polyline3D] = []
        var allPoints: [Vec3D] = []
        var recordPoints: [Vec3D?] = []
        var curPts: [Vec3D] = []
        var curId: Int? = nil
        var curLabel = ""

        while pos + 28 <= endPos {
            let sid = Int(readI32BE(data, pos))
            let yVal = readDoubleBE(data, pos + 4)
            let xVal = readDoubleBE(data, pos + 12)
            let zVal = readDoubleBE(data, pos + 20)
            pos += 28

            guard sid >= 0, yVal.isFinite, xVal.isFinite, zVal.isFinite else { break }

            if pos == endPos {
                if sid == 0 && yVal == 0 && xVal == 0 && zVal == 0 {
                    if !curPts.isEmpty, let cid = curId {
                        strings.append(Polyline3D(stringId: cid, points: curPts, label: curLabel))
                        curPts = []; curId = nil; curLabel = ""
                    }
                    recordPoints.append(nil)
                }
                break
            }

            let (descStr, nextPos) = readCString(data, from: pos, limit: endPos)
            pos = nextPos

            if sid == 0 {
                if !curPts.isEmpty, let cid = curId {
                    strings.append(Polyline3D(stringId: cid, points: curPts, label: curLabel))
                    curPts = []; curId = nil; curLabel = ""
                }
                recordPoints.append(nil)
                continue
            }

            if let cid = curId, cid != sid, !curPts.isEmpty {
                strings.append(Polyline3D(stringId: cid, points: curPts, label: curLabel))
                curPts = []; curLabel = ""
            }
            curId = sid
            if curLabel.isEmpty && !descStr.isEmpty { curLabel = descStr }
            let pt = Vec3D(x: xVal, y: yVal, z: zVal)
            curPts.append(pt)
            allPoints.append(pt)
            recordPoints.append(pt)
        }

        if !curPts.isEmpty, let cid = curId {
            strings.append(Polyline3D(stringId: cid, points: curPts, label: curLabel))
        }
        return ParsedStr(name: hdrName, isBinary: true, strings: strings, allPoints: allPoints, recordPoints: recordPoints)
    }

    private static func readAsciiStr(data: Data, fallbackName: String) throws -> ParsedStr {
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        let lines = text.components(separatedBy: .newlines)
        guard !lines.isEmpty else { throw SurpacError.invalidFormat("File ASCII .str kosong.") }

        let hdrName = lines[0].split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? fallbackName
        var strings: [Polyline3D] = []
        var allPoints: [Vec3D] = []
        var recordPoints: [Vec3D?] = []
        var curPts: [Vec3D] = []
        var curId: Int? = nil
        var curLabel = ""

        for ln in lines.dropFirst(2) {
            let s = ln.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty { continue }
            let parts = s.split(separator: ",", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 4,
                  let sid = Int(parts[0]),
                  let yVal = Double(parts[1]),
                  let xVal = Double(parts[2]),
                  let zVal = Double(parts[3]) else { continue }

            if sid == 0 {
                if !curPts.isEmpty, let cid = curId {
                    strings.append(Polyline3D(stringId: cid, points: curPts, label: curLabel))
                    curPts = []; curId = nil; curLabel = ""
                }
                if parts.count >= 5 && parts[4].uppercased() == "END" {
                    break
                }
                recordPoints.append(nil)
                continue
            }

            if let cid = curId, cid != sid, !curPts.isEmpty {
                strings.append(Polyline3D(stringId: cid, points: curPts, label: curLabel))
                curPts = []; curLabel = ""
            }
            curId = sid
            if curLabel.isEmpty && parts.count >= 5 && !parts[4].isEmpty { curLabel = parts[4] }
            let pt = Vec3D(x: xVal, y: yVal, z: zVal)
            curPts.append(pt)
            allPoints.append(pt)
            recordPoints.append(pt)
        }

        if !curPts.isEmpty, let cid = curId {
            strings.append(Polyline3D(stringId: cid, points: curPts, label: curLabel))
        }
        return ParsedStr(name: hdrName, isBinary: false, strings: strings, allPoints: allPoints, recordPoints: recordPoints)
    }

    // MARK: - 2. Surpac DTM / Wireframe (.dtm)

    static func parseDtmFile(
        at url: URL,
        companionStrURL: URL? = nil,
        utmZone: IndonesiaUtmZone,
        fallbackName: String,
        layerId: String? = nil
    ) throws -> (document: KmlDocument, mesh3D: Mining3DMesh) {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard !data.isEmpty else { throw SurpacError.invalidFormat("File Surpac .dtm kosong.") }

        let isBinary = data.contains(0) || (data.count >= 8 && data.suffix(8).allSatisfy { $0 == 0xFF })
        let strRef: String
        var rawTris: [TriIndex] = []
        var inlineSlots: [Vec3D?] = []

        if isBinary {
            let bin = try parseBinaryDtmTriangles(data: data)
            strRef = bin.strRef
            rawTris = bin.triangles
        } else {
            let asc = try parseAsciiDtmTriangles(data: data)
            strRef = asc.strRef
            rawTris = asc.triangles
            inlineSlots = asc.inlineSlots
        }

        // Resolve companion .str file (explicitly picked, sibling .str, or referenced name)
        var resolvedStrURL: URL? = companionStrURL
        if resolvedStrURL == nil {
            let sibling = url.deletingPathExtension().appendingPathExtension("str")
            if FileManager.default.fileExists(atPath: sibling.path) {
                resolvedStrURL = sibling
            } else if !strRef.isEmpty {
                let refCand = url.deletingLastPathComponent().appendingPathComponent((strRef as NSString).lastPathComponent)
                if FileManager.default.fileExists(atPath: refCand.path) {
                    resolvedStrURL = refCand
                }
            }
        }

        var strSlots: [Vec3D?] = []
        if let sURL = resolvedStrURL, FileManager.default.fileExists(atPath: sURL.path) {
            strSlots = (try? readRawStr(at: sURL, fallbackName: fallbackName).recordPoints) ?? []
        }

        let authoritativeSlots = !strSlots.isEmpty ? strSlots : inlineSlots
        if authoritativeSlots.isEmpty {
            let suggested = !strRef.isEmpty ? (strRef as NSString).lastPathComponent : url.deletingPathExtension().lastPathComponent + ".str"
            throw SurpacError.missingCompanionStr(suggestedName: suggested)
        }

        // Compact slots (removing nil segment breaks) and remap triangle indices cleanly
        var denseVerts: [Vec3D] = []
        var slotToDense: [Int: Int] = [:]
        for (rawIdx, pt) in authoritativeSlots.enumerated() {
            if let p = pt {
                slotToDense[rawIdx] = denseVerts.count
                denseVerts.append(p)
            }
        }

        var remappedTris: [TriIndex] = []
        remappedTris.reserveCapacity(rawTris.count)
        for t in rawTris {
            if let a = slotToDense[t.a], let b = slotToDense[t.b], let c = slotToDense[t.c], a != b, b != c, a != c {
                remappedTris.append(TriIndex(a: a, b: b, c: c))
            }
        }

        guard !denseVerts.isEmpty else {
            throw SurpacError.invalidFormat("Tidak ada vertex valid yang dapat dipetakan dari .dtm/.str.")
        }

        let out = VulcanTriangulationParser.buildOutputs(
            title: fallbackName,
            creatorStamp: isBinary ? "Surpac 6.9+ Binary DTM" : "Surpac ASCII DTM",
            isCompressed: false,
            vertices: denseVerts,
            triangles: remappedTris,
            extraProps: strRef.isEmpty ? [:] : ["String Ref": strRef],
            utmZone: utmZone,
            sourceFormatLabel: isBinary ? "Surpac .dtm (Binary)" : "Surpac .dtm (ASCII)"
        )
        if let lid = layerId {
            Mining3DLayerStore.shared.set(.mesh(id: UUID().uuidString, layerId: lid, mesh: out.mesh3D), forLayerId: lid)
        }
        return (out.document, out.mesh3D)
    }

    private static func parseBinaryDtmTriangles(data: Data) throws -> (strRef: String, triangles: [TriIndex]) {
        guard let (header, p1) = readAsciiLine(data, from: 0) else {
            throw SurpacError.invalidFormat("Header binary .dtm Surpac tidak valid.")
        }
        let strRef = header.split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        var pos = p1

        // Skip direct prefix (33x NUL + END\0) or embedded-coord prefix (4x NUL + N*29B + 58x NUL + END\0)
        let endTag: [UInt8] = [0x45, 0x4E, 0x44, 0x00]
        if let endRange = data.range(of: Data(endTag), in: pos..<min(data.count, pos + 200_000)) {
            pos = endRange.upperBound
        } else {
            throw SurpacError.invalidFormat("Marker END\\0 pada prefix binary .dtm tidak ditemukan.")
        }

        let endPos = (data.count >= 8 && data.suffix(8).allSatisfy { $0 == 0xFF }) ? (data.count - 8) : data.count
        var triangles: [TriIndex] = []
        var prevMeshId = 0

        while pos + 9 < endPos {
            let firstI32 = readI32BE(data, pos)
            if pos + 17 <= endPos && firstI32 == 1 {
                prevMeshId = Int(readI32BE(data, pos + 13))
                pos += 17
            } else if firstI32 == 0 && data[pos + 4] == 2 {
                prevMeshId = Int(readI32BE(data, pos + 5))
                pos += 9
            } else {
                break
            }

            // Skip NUL-terminated metadata string
            let (_, nextP) = readCString(data, from: pos, limit: endPos)
            pos = nextP

            // Read 32-byte triangle records: >8i (vcount=3, tri_num, v1, v2, v3, n1, n2, n3) + optional 1B NUL
            while pos + 32 <= endPos && readI32BE(data, pos) == 3 {
                let v1 = Int(readI32BE(data, pos + 8)) - 1
                let v2 = Int(readI32BE(data, pos + 12)) - 1
                let v3 = Int(readI32BE(data, pos + 16)) - 1
                pos += 32
                if v1 >= 0 && v2 >= 0 && v3 >= 0 {
                    triangles.append(TriIndex(a: v1, b: v2, c: v3))
                }
                // Check if compact submesh header follows directly without NUL
                if pos + 9 <= endPos && readI32BE(data, pos) == 0 && data[pos + 4] == 2 && Int(readI32BE(data, pos + 5)) > prevMeshId {
                    break
                }
                if pos < endPos && data[pos] == 0 {
                    pos += 1
                }
            }
        }

        return (strRef, triangles)
    }

    private static func parseAsciiDtmTriangles(data: Data) throws -> (strRef: String, triangles: [TriIndex], inlineSlots: [Vec3D?]) {
        let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) ?? ""
        let lines = text.components(separatedBy: .newlines)
        guard !lines.isEmpty else { throw SurpacError.invalidFormat("File ASCII .dtm kosong.") }

        let strRef = lines[0].split(separator: ",").first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? ""
        var triangles: [TriIndex] = []
        var inlineSlots: [Vec3D?] = []
        var inTris = false

        for ln in lines.dropFirst() {
            let s = ln.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.isEmpty { continue }
            let up = s.uppercased()
            if up == "END" || up.hasSuffix(", END") || up.hasSuffix(",END") {
                if up.hasPrefix("0") { continue }
                break
            }
            if up.hasPrefix("OBJECT") || up.hasPrefix("TRISOLATION") {
                inTris = true
                continue
            }
            let parts = s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.count >= 4 else { continue }

            if !inTris && (parts[1].contains(".") || parts[2].contains(".") || parts[3].contains(".")) {
                if let sid = Int(parts[0]) {
                    if sid == 0 {
                        inlineSlots.append(nil)
                        continue
                    }
                    if let y = Double(parts[1]), let x = Double(parts[2]), let z = Double(parts[3]) {
                        inlineSlots.append(Vec3D(x: x, y: y, z: z))
                        continue
                    }
                }
            }

            if let _ = Int(parts[0]), let v1 = Int(parts[1]), let v2 = Int(parts[2]), let v3 = Int(parts[3]) {
                inTris = true
                if v1 > 0 && v2 > 0 && v3 > 0 {
                    triangles.append(TriIndex(a: v1 - 1, b: v2 - 1, c: v3 - 1))
                }
            }
        }
        return (strRef, triangles, inlineSlots)
    }

    // MARK: - 3. Surpac Binary Octree Block Model (.mdl v3.0 & v4.0)

    private struct MdlAttr {
        let name: String
        let typeCode: UInt32
        let calculated: Bool
    }

    static func parseMdlFile(
        at url: URL,
        utmZone: IndonesiaUtmZone,
        fallbackName: String,
        layerId: String? = nil
    ) throws -> (document: KmlDocument, blockModel3D: Mining3DBlockModel) {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        let magic = Data("### Block Model ###".utf8)
        guard data.count >= 64, data.prefix(magic.count) == magic else {
            throw SurpacError.invalidFormat("Bukan file Block Model Surpac .mdl yang valid.")
        }

        guard let (_, nl1Next) = readAsciiLine(data, from: 0),
              let (verLine, nl2Next) = readAsciiLine(data, from: nl1Next) else {
            throw SurpacError.invalidFormat("Header versi Surpac .mdl terpotong.")
        }
        let verNum = Double(verLine.split(separator: " ").last ?? "3.0") ?? 3.0
        let isV4 = verNum >= 4.0

        var pos = nl2Next
        guard pos < data.count, data[pos] == 0 else {
            throw SurpacError.invalidFormat("Separator NUL Surpac .mdl tidak ditemukan.")
        }
        pos += 1
        let (modelName, pName) = readCString(data, from: pos, limit: data.count)
        let (_, pDesc) = readCString(data, from: pName, limit: data.count)
        pos = pDesc

        let origin: Vec3D
        let extent: Vec3D
        let nAttrs: Int
        let axisDepths: (Int, Int, Int)
        let maxDepth: Int

        if isV4 {
            guard pos + 100 <= data.count else { throw SurpacError.invalidFormat("Header .mdl v4.0 terpotong.") }
            let dxd = Int(readU32BE(data, pos + 8))
            let dyd = Int(readU32BE(data, pos + 12))
            let dzd = Int(readU32BE(data, pos + 16))
            pos += 20
            origin = Vec3D(x: readDoubleBE(data, pos), y: readDoubleBE(data, pos + 8), z: readDoubleBE(data, pos + 16))
            extent = Vec3D(x: readDoubleBE(data, pos + 24), y: readDoubleBE(data, pos + 32), z: readDoubleBE(data, pos + 40))
            pos += 72
            nAttrs = Int(readU32BE(data, pos + 4))
            pos += 8
            axisDepths = (dxd, dyd, dzd)
            maxDepth = max(dxd, dyd, dzd)
        } else {
            guard pos + 60 <= data.count else { throw SurpacError.invalidFormat("Header .mdl v3.0 terpotong.") }
            maxDepth = Int(readU32BE(data, pos + 4))
            pos += 8
            origin = Vec3D(x: readDoubleBE(data, pos), y: readDoubleBE(data, pos + 8), z: readDoubleBE(data, pos + 16))
            extent = Vec3D(x: readDoubleBE(data, pos + 24), y: readDoubleBE(data, pos + 32), z: readDoubleBE(data, pos + 40))
            pos += 48
            nAttrs = Int(readU32BE(data, pos))
            pos += 4
            axisDepths = (maxDepth, maxDepth, maxDepth)
        }

        // Parse attribute table
        var storedAttrs: [MdlAttr] = []
        for _ in 0..<min(nAttrs, 128) {
            let (aname, pA) = readCString(data, from: pos, limit: data.count)
            pos = pA
            guard pos + 8 <= data.count else { break }
            let aFlags = readU32BE(data, pos)
            pos += 8
            if aFlags == 1 {
                let (_, pF) = readCString(data, from: pos, limit: data.count)
                pos = pF
                continue
            }
            guard pos + 4 <= data.count else { break }
            let aType = readU32BE(data, pos)
            pos += 4
            switch aType {
            case 0x01, 0x12: pos += 4
            case 0x02: pos += 8
            case 0x03:
                let (_, pD) = readCString(data, from: pos, limit: data.count)
                pos = pD
            default:
                throw SurpacError.invalidFormat("Tipe atribut Surpac .mdl tidak dikenal (0x\(String(aType, radix: 16))).")
            }
            let (_, pDescA) = readCString(data, from: pos, limit: data.count)
            pos = pDescA
            storedAttrs.append(MdlAttr(name: aname, typeCode: aType, calculated: false))
        }

        // Version 4.0 always precedes block stream with 4-byte 0x00000000 pad
        let codeBytes = (isV4 && (axisDepths.0 + axisDepths.1 + axisDepths.2) > 28) ? 8 : 4
        if isV4 && pos + 4 <= data.count && readU32BE(data, pos) == 0 {
            pos += 4
        }

        var strTable: [UInt32: String] = [:]
        var allBlocks: [Mining3DBlock] = []
        var colNums: [[Double]] = Array(repeating: [], count: min(storedAttrs.count, 16))
        var colStrs: [[String]] = Array(repeating: [], count: min(storedAttrs.count, 16))
        let trackedAttrCount = min(storedAttrs.count, 16)
        var totalBlocksRead = 0
        var totalVolume = 0.0
        let maxKeepBlocks = 35_000

        // First read sequentially; if file is huge, thin gracefully with deterministic stride
        var sampleMod = 1
        while pos + codeBytes <= data.count {
            let code: UInt64
            if codeBytes == 8 {
                let lo = readU32BE(data, pos)
                let hi = readU32BE(data, pos + 4)
                if isV4 && lo == 0xFFFFFFF0 { break }
                code = UInt64(lo) | (UInt64(hi) << 32)
                pos += 8
            } else {
                let c32 = readU32BE(data, pos)
                if isV4 && c32 == 0xFFFFFFF0 { break }
                code = UInt64(c32)
                pos += 4
            }

            let depth = Int(code & 0x0F)
            if depth == 0 || depth > 15 { break }

            let keepThis = (totalBlocksRead % sampleMod == 0)
            var attrNums: [Double] = keepThis ? Array(repeating: .nan, count: trackedAttrCount) : []
            var attrStrs: [String] = keepThis ? Array(repeating: "", count: trackedAttrCount) : []

            var truncated = false
            for (ai, attr) in storedAttrs.enumerated() {
                switch attr.typeCode {
                case 0x12: // float32
                    guard pos + 4 <= data.count else { truncated = true; break }
                    let f = Float(bitPattern: readU32BE(data, pos))
                    pos += 4
                    if keepThis && ai < trackedAttrCount { attrNums[ai] = Double(f) }
                case 0x02: // float64
                    guard pos + 8 <= data.count else { truncated = true; break }
                    let d = readDoubleBE(data, pos)
                    pos += 8
                    if keepThis && ai < trackedAttrCount { attrNums[ai] = d }
                case 0x01: // int32
                    guard pos + 4 <= data.count else { truncated = true; break }
                    let iv = readI32BE(data, pos)
                    pos += 4
                    if keepThis && ai < trackedAttrCount { attrNums[ai] = Double(iv) }
                case 0x03: // interned string
                    guard pos + 4 <= data.count else { truncated = true; break }
                    let sid = readU32BE(data, pos)
                    pos += 4
                    let sVal: String
                    if sid >= 0xFFFF0000 {
                        let (s, nextP) = readCString(data, from: pos, limit: data.count)
                        pos = nextP
                        let key = UInt32(truncatingIfNeeded: (UInt64(0x1_0000_0000) &- UInt64(sid)))
                        strTable[key] = s
                        sVal = s
                    } else {
                        sVal = strTable[sid] ?? ""
                    }
                    if keepThis && ai < trackedAttrCount { attrStrs[ai] = sVal }
                default:
                    truncated = true
                }
                if truncated { break }
            }
            if truncated { break }

            let box = decodeOctreeBox(code: code, origin: origin, extent: extent, isV4: isV4, maxDepth: maxDepth, axisDepths: axisDepths)
            totalVolume += box.dx * box.dy * box.dz
            totalBlocksRead += 1

            if keepThis {
                allBlocks.append(box)
                for ai in 0..<trackedAttrCount {
                    if storedAttrs[ai].typeCode == 0x03 {
                        colStrs[ai].append(attrStrs[ai])
                        colNums[ai].append(Double(attrStrs[ai].hashValue & 0xFFFF))
                    } else {
                        colNums[ai].append(attrNums[ai])
                    }
                }
                if allBlocks.count >= maxKeepBlocks {
                    // Thin existing arrays by 2x and double stride so we cover the full model evenly!
                    sampleMod *= 2
                    allBlocks = strideFilter(allBlocks)
                    for ai in 0..<trackedAttrCount {
                        colNums[ai] = strideFilter(colNums[ai])
                        if !colStrs[ai].isEmpty { colStrs[ai] = strideFilter(colStrs[ai]) }
                    }
                }
            }
        }

        guard !allBlocks.isEmpty else {
            throw SurpacError.invalidFormat("Tidak ada blok valid yang terbaca dari Surpac .mdl.")
        }

        var variables: [BlockModelVariable] = []
        for ai in 0..<trackedAttrCount {
            let attr = storedAttrs[ai]
            let isCat = (attr.typeCode == 0x03)
            var minV = Double.greatestFiniteMagnitude
            var maxV = -Double.greatestFiniteMagnitude
            if !isCat {
                for v in colNums[ai] where v.isFinite && v > -99.0 {
                    minV = min(minV, v); maxV = max(maxV, v)
                }
            }
            if !minV.isFinite { minV = 0; maxV = 1 }
            let cats = isCat ? Array(Set(colStrs[ai]).filter { !$0.isEmpty }).sorted() : []
            variables.append(BlockModelVariable(
                name: attr.name,
                isCategorical: isCat,
                numericValues: colNums[ai],
                stringValues: colStrs[ai],
                minVal: minV,
                maxVal: maxV,
                distinctCategories: cats
            ))
        }

        let res = VulcanBlockModelParser.buildOutputs(
            title: modelName.isEmpty ? fallbackName : modelName,
            formatLabel: isV4 ? "Surpac .mdl (v4.0 Octree)" : "Surpac .mdl (v3.0 Octree)",
            totalBlockCount: totalBlocksRead,
            blocks: allBlocks,
            variables: variables,
            totalVolume: totalVolume,
            utmZone: utmZone,
            extraMeta: ["Versi Surpac": verLine]
        )
        if let lid = layerId {
            Mining3DLayerStore.shared.set(.blockModel(id: UUID().uuidString, layerId: lid, model: res.blockModel3D), forLayerId: lid)
        }
        return (res.document, res.blockModel3D)
    }

    private static func decodeOctreeBox(
        code: UInt64,
        origin: Vec3D,
        extent: Vec3D,
        isV4: Bool,
        maxDepth: Int,
        axisDepths: (Int, Int, Int)
    ) -> Mining3DBlock {
        let depth = Int(code & 0x0F)
        let bits = code >> 4
        var ox = origin.x, oy = origin.y, oz = origin.z
        var dx = extent.x, dy = extent.y, dz = extent.z

        if isV4 {
            let (dxd, dyd, dzd) = axisDepths
            var bitPos = 0
            for step in 0..<depth {
                if step < dzd {
                    dz *= 0.5
                    if ((bits >> bitPos) & 1) != 0 { oz += dz }
                    bitPos += 1
                }
                if step < dyd {
                    dy *= 0.5
                    if ((bits >> bitPos) & 1) != 0 { oy += dy }
                    bitPos += 1
                }
                if step < dxd {
                    dx *= 0.5
                    if ((bits >> bitPos) & 1) != 0 { ox += dx }
                    bitPos += 1
                }
            }
        } else {
            for step in 0..<depth {
                let lvl = max(0, (maxDepth - 1) - step)
                let octant = (bits >> (lvl * 3)) & 0x07
                dx *= 0.5; dy *= 0.5; dz *= 0.5
                if (octant & 0x04) != 0 { ox += dx }
                if (octant & 0x02) != 0 { oy += dy }
                if (octant & 0x01) != 0 { oz += dz }
            }
        }
        return Mining3DBlock(cx: ox + dx * 0.5, cy: oy + dy * 0.5, cz: oz + dz * 0.5, dx: dx, dy: dy, dz: dz)
    }

    private static func strideFilter<T>(_ arr: [T]) -> [T] {
        var out: [T] = []
        out.reserveCapacity(arr.count / 2 + 1)
        for i in stride(from: 0, to: arr.count, by: 2) { out.append(arr[i]) }
        return out
    }

    // MARK: - Binary Helpers

    private static func readAsciiLine(_ d: Data, from start: Int) -> (String, Int)? {
        guard start < d.count else { return nil }
        let slice = d.subdata(in: start..<min(d.count, start + 4096))
        guard let nlRel = slice.firstIndex(of: 0x0A) else { return nil }
        let lineBytes = slice.prefix(nlRel)
        let str = (String(data: lineBytes, encoding: .isoLatin1) ?? "").trimmingCharacters(in: CharacterSet(charactersIn: "\r"))
        return (str, start + nlRel + 1)
    }

    private static func readCString(_ d: Data, from start: Int, limit: Int) -> (String, Int) {
        guard start < limit else { return ("", limit) }
        var p = start
        while p < limit && d[p] != 0 { p += 1 }
        let str = String(data: d.subdata(in: start..<p), encoding: .isoLatin1) ?? ""
        return (str, min(p + 1, limit))
    }

    private static func readU32BE(_ d: Data, _ o: Int) -> UInt32 {
        (UInt32(d[o]) << 24) | (UInt32(d[o + 1]) << 16) | (UInt32(d[o + 2]) << 8) | UInt32(d[o + 3])
    }

    private static func readI32BE(_ d: Data, _ o: Int) -> Int32 {
        Int32(bitPattern: readU32BE(d, o))
    }

    private static func readDoubleBE(_ d: Data, _ o: Int) -> Double {
        var v: UInt64 = 0
        for i in 0..<8 { v = (v << 8) | UInt64(d[o + i]) }
        return Double(bitPattern: v)
    }
}
