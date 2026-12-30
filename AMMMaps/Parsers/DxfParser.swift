import Foundation

enum DxfParseError: LocalizedError {
    case binaryNotSupported
    case needsUtmZone
    case emptyFile

    var errorDescription: String? {
        switch self {
        case .binaryNotSupported:
            return "File DXF biner rusak atau tidak dapat dibaca."
        case .needsUtmZone:
            return "File DXF menggunakan koordinat meter UTM. Pilih Zona WGS 1984 UTM Indonesia terlebih dahulu."
        case .emptyFile:
            return "Tidak ada geometri valid di dalam file DXF."
        }
    }
}

/// Universal AutoCAD / Mining DXF parser (ASCII + Binary DXF, R12–R2024) for iPhone & iPad.
/// Supports Binary DXF, UTF-8/UTF-16/Latin-1 BOM & CRLF-safe parsing, BLOCKS/INSERT expansion,
/// 3D Polyface Mesh, 3DFACE, SOLID, TRACE, LINE, 3DLINE, LWPOLYLINE (with bulge arcs),
/// POLYLINE/VERTEX, CIRCLE, ARC, ELLIPSE, SPLINE, HATCH boundaries, LEADER, MLINE, POINT,
/// TEXT, MTEXT, ATTRIB/ATTDEF, AutoCAD ACI colors, and auto-CRS (WGS84 / Indonesia UTM / EPSG:3857).
enum DxfParser {

    private struct RawEntity {
        let type: String
        let layer: String
        let aci: Int
        let textLabel: String
        let points: [(Double, Double, Double?)]
        let isClosed: Bool
    }

    private struct BlockDef {
        let name: String
        let baseX: Double
        let baseY: Double
        let baseZ: Double
        let entities: [RawEntity]
    }

    private enum DetectedCrs {
        case geographicWgs84
        case utmProjected
        case webMercator3857
        case unknown
    }

    static func parseFile(
        at url: URL,
        utmZone: IndonesiaUtmZone,
        fallbackName: String? = nil
    ) throws -> KmlDocument {
        let data = try Data(contentsOf: url)
        let name = fallbackName ?? url.deletingPathExtension().lastPathComponent
        let pairs: [(Int, String)]
        if data.count >= 22,
           let prefix = String(data: data.prefix(22), encoding: .ascii),
           prefix.hasPrefix("AutoCAD Binary DXF") {
            pairs = readBinaryDxfPairs(data: data)
        } else {
            let text = decodeBestText(data)
            pairs = readAsciiDxfPairs(text: text)
        }
        guard !pairs.isEmpty else { throw DxfParseError.emptyFile }
        return try parsePairs(pairs: pairs, utmZone: utmZone, name: name)
    }

    static func parseAscii(text: String, utmZone: IndonesiaUtmZone, name: String) throws -> KmlDocument {
        let pairs = readAsciiDxfPairs(text: text)
        guard !pairs.isEmpty else { throw DxfParseError.emptyFile }
        return try parsePairs(pairs: pairs, utmZone: utmZone, name: name)
    }

    // MARK: - ASCII & Binary Pair Readers

    private static func decodeBestText(_ data: Data) -> String {
        if data.count >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF {
            return String(data: data.dropFirst(3), encoding: .utf8) ?? String(data: data.dropFirst(3), encoding: .isoLatin1) ?? ""
        }
        if data.count >= 2 && data[0] == 0xFF && data[1] == 0xFE {
            return String(data: data, encoding: .utf16LittleEndian) ?? ""
        }
        if data.count >= 2 && data[0] == 0xFE && data[1] == 0xFF {
            return String(data: data, encoding: .utf16BigEndian) ?? ""
        }
        if let u8 = String(data: data, encoding: .utf8) { return u8 }
        return String(data: data, encoding: .isoLatin1) ?? ""
    }

    private static func readAsciiDxfPairs(text: String) -> [(Int, String)] {
        // Normalize Windows CRLF and bare CR before splitting so empty value lines NEVER desync code/value pairs
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.split(separator: "\n", omittingEmptySubsequences: false)
        var pairs: [(Int, String)] = []
        pairs.reserveCapacity(lines.count / 2 + 16)

        var i = 0
        while i < lines.count && lines[i].trimmingCharacters(in: .whitespaces).isEmpty { i += 1 }
        while i + 1 < lines.count {
            let rawCode = lines[i].trimmingCharacters(in: .whitespaces).replacingOccurrences(of: "\u{FEFF}", with: "")
            if let code = Int(rawCode) {
                let val = lines[i + 1].trimmingCharacters(in: .whitespaces)
                pairs.append((code, val))
                i += 2
            } else {
                i += 1
            }
        }
        return pairs
    }

    private static func readBinaryDxfPairs(data: Data) -> [(Int, String)] {
        guard data.count > 24 else { return [] }
        let bytes = [UInt8](data)
        var pos = 22
        let isR12OneByte = (pos + 2 < bytes.count) && bytes[pos] == 0 && bytes[pos + 1] != 0
        var pairs: [(Int, String)] = []
        pairs.reserveCapacity(4096)

        func readNullString() -> String {
            let start = pos
            while pos < bytes.count && bytes[pos] != 0 { pos += 1 }
            let slice = Data(bytes[start..<pos])
            if pos < bytes.count { pos += 1 }
            return (String(data: slice, encoding: .utf8) ?? String(data: slice, encoding: .isoLatin1) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func readInt16() -> Int? {
            guard pos + 2 <= bytes.count else { return nil }
            let u = UInt16(bytes[pos]) | (UInt16(bytes[pos + 1]) << 8)
            pos += 2
            return Int(Int16(bitPattern: u))
        }

        func readInt32() -> Int32? {
            guard pos + 4 <= bytes.count else { return nil }
            let u = UInt32(bytes[pos]) | (UInt32(bytes[pos + 1]) << 8) | (UInt32(bytes[pos + 2]) << 16) | (UInt32(bytes[pos + 3]) << 24)
            pos += 4
            return Int32(bitPattern: u)
        }

        func readInt64() -> Int64? {
            guard pos + 8 <= bytes.count else { return nil }
            var u: UInt64 = 0
            for k in 0..<8 { u |= UInt64(bytes[pos + k]) << UInt64(k * 8) }
            pos += 8
            return Int64(bitPattern: u)
        }

        func readFloat64() -> Double? {
            guard pos + 8 <= bytes.count else { return nil }
            var u: UInt64 = 0
            for k in 0..<8 { u |= UInt64(bytes[pos + k]) << UInt64(k * 8) }
            pos += 8
            return Double(bitPattern: u)
        }

        while pos < bytes.count {
            let code: Int
            if isR12OneByte {
                let b = Int(bytes[pos]); pos += 1
                if b == 255 {
                    guard let c = readInt16() else { break }
                    code = c
                } else {
                    code = b
                }
            } else {
                guard let c = readInt16() else { break }
                code = c
            }

            let valStr: String
            switch code {
            case 0...9, 100...105, 300...309, 320...369, 390...399,
                 410...419, 430...439, 470...479, 480...481, 999, 1000...1009:
                valStr = readNullString()
            case 10...59, 110...149, 210...239, 460...469, 1010...1059:
                guard let d = readFloat64() else { return pairs }
                valStr = String(d)
            case 60...79, 170...179, 270...289, 370...389, 400...409, 1060...1070:
                guard let s = readInt16() else { return pairs }
                valStr = String(s)
            case 90...99, 420...429, 440...459, 1071:
                guard let iv = readInt32() else { return pairs }
                valStr = String(iv)
            case 160...169:
                guard let lv = readInt64() else { return pairs }
                valStr = String(lv)
            case 290...299:
                guard pos < bytes.count else { return pairs }
                valStr = String(bytes[pos]); pos += 1
            case 310...319, 1004:
                guard pos < bytes.count else { return pairs }
                let len = Int(bytes[pos]); pos += 1
                pos = min(bytes.count, pos + len)
                valStr = ""
            default:
                valStr = readNullString()
            }

            pairs.append((code, valStr))
            if code == 0 && valStr.uppercased() == "EOF" { break }
        }
        return pairs
    }

    // MARK: - Core Pair Parser

    private static func parsePairs(pairs: [(Int, String)], utmZone: IndonesiaUtmZone, name: String) throws -> KmlDocument {
        let layerColors = parseLayerColors(pairs)
        let blocks = parseBlocks(pairs, layerColors: layerColors)

        var rawEntities = parseEntitiesSection(pairs, layerColors: layerColors, blocks: blocks, requireSection: true)
        if rawEntities.isEmpty {
            rawEntities = parseEntitiesSection(pairs, layerColors: layerColors, blocks: blocks, requireSection: false)
        }
        guard !rawEntities.isEmpty else { throw DxfParseError.emptyFile }

        var sampleCoords: [(Double, Double)] = []
        outer: for e in rawEntities {
            for pt in e.points {
                if pt.0.isFinite && pt.1.isFinite && (abs(pt.0) > 1e-6 || abs(pt.1) > 1e-6) {
                    sampleCoords.append((pt.0, pt.1))
                    if sampleCoords.count >= 64 { break outer }
                }
            }
        }

        let crs = classifyCoords(sampleCoords)
        if crs == .utmProjected && (utmZone.zone == nil || utmZone.isSouthern == nil) {
            throw DxfParseError.needsUtmZone
        }

        func toGeo(_ x: Double, _ y: Double, _ z: Double?) -> GeoPoint? {
            guard x.isFinite && y.isFinite else { return nil }
            let alt = z.flatMap { ($0.isFinite && abs($0) < 20_000.0 && abs($0) > 1e-6) ? $0 : nil }
            switch crs {
            case .geographicWgs84:
                guard (-180.0...180.0).contains(x), (-85.05...85.05).contains(y) else { return nil }
                return GeoPoint(latitude: y, longitude: x, altitude: alt)
            case .webMercator3857:
                let lon = (x / 20_037_508.342789244) * 180.0
                let lat = (2.0 * atan(exp((y / 20_037_508.342789244) * .pi)) - .pi / 2.0) * 180.0 / .pi
                guard (-180.0...180.0).contains(lon), (-85.05...85.05).contains(lat) else { return nil }
                return GeoPoint(latitude: lat, longitude: lon, altitude: alt)
            case .utmProjected:
                guard let zn = utmZone.zone, let south = utmZone.isSouthern else { return nil }
                let g = ProjectionMath.utmToWgs84(easting: x, northing: y, zone: zn, isSouthern: south)
                guard (-85.05...85.05).contains(g.latitude), (-180.0...180.0).contains(g.longitude) else { return nil }
                return GeoPoint(latitude: g.latitude, longitude: g.longitude, altitude: alt)
            case .unknown:
                if (-180.0...180.0).contains(x), (-85.05...85.05).contains(y) {
                    return GeoPoint(latitude: y, longitude: x, altitude: alt)
                }
                if let zn = utmZone.zone, let south = utmZone.isSouthern {
                    let g = ProjectionMath.utmToWgs84(easting: x, northing: y, zone: zn, isSouthern: south)
                    if (-85.05...85.05).contains(g.latitude), (-180.0...180.0).contains(g.longitude) {
                        return GeoPoint(latitude: g.latitude, longitude: g.longitude, altitude: alt)
                    }
                }
                return nil
            }
        }

        var features: [KmlFeature] = []
        features.reserveCapacity(rawEntities.count)

        for (nIdx, e) in rawEntities.enumerated() {
            let geos = e.points.compactMap { toGeo($0.0, $0.1, $0.2) }
            guard !geos.isEmpty else { continue }
            let resolvedAci = (e.aci == 256 || e.aci == 0) ? (layerColors[e.layer] ?? 7) : abs(e.aci)
            let argb = aciToArgb(resolvedAci)
            let polyArgb = (0x33 << 24) | (argb & 0x00FFFFFF)
            let style = KmlStyle(
                lineColorArgb: argb,
                lineWidth: 2.6,
                polyColorArgb: polyArgb,
                polyFill: e.isClosed,
                polyOutline: true,
                iconColorArgb: argb
            )
            let label = !e.textLabel.isEmpty ? e.textLabel : "\(e.layer) #\(nIdx + 1)"
            let geom: KmlGeometry
            if geos.count == 1 {
                geom = .point(geos[0])
            } else if e.isClosed && geos.count >= 3 {
                var closedPts = geos
                if closedPts.first != closedPts.last { closedPts.append(closedPts[0]) }
                geom = .polygon(outer: closedPts, inner: [])
            } else {
                geom = .lineString(geos)
            }
            features.append(
                KmlFeature(
                    name: label,
                    description: "DXF \(e.type) • Layer: \(e.layer)",
                    folderPath: e.layer,
                    style: style,
                    attributes: ["DXF_Layer": e.layer, "DXF_Entity": e.type],
                    geometries: [geom]
                )
            )
        }

        guard !features.isEmpty else { throw DxfParseError.emptyFile }
        return KmlDocument(name: name, features: features)
    }

    private static func classifyCoords(_ coords: [(Double, Double)]) -> DetectedCrs {
        guard !coords.isEmpty else { return .unknown }
        var geo = 0; var utm = 0; var merc = 0
        for (x, y) in coords {
            if abs(x) <= 180.0 && abs(y) <= 90.0 { geo += 1 }
            else if (50_000.0...950_000.0).contains(x) && (-1_000_000.0...10_500_000.0).contains(y) { utm += 1 }
            else if abs(x) > 950_000.0 && abs(x) <= 20_037_509.0 && abs(y) <= 20_037_509.0 { merc += 1 }
        }
        if utm > 0 && utm >= geo && utm >= merc { return .utmProjected }
        if merc > 0 && merc >= geo { return .webMercator3857 }
        if geo > 0 { return .geographicWgs84 }
        return .unknown
    }

    private static func parseLayerColors(_ pairs: [(Int, String)]) -> [String: Int] {
        var colors: [String: Int] = [:]
        var section = ""
        var inLayer = false
        var curName = ""
        var curAci = 7
        var idx = 0
        while idx < pairs.count {
            let (code, val) = pairs[idx]
            if code == 0 && val.uppercased() == "SECTION", idx + 1 < pairs.count, pairs[idx + 1].0 == 2 {
                section = pairs[idx + 1].1.uppercased()
                idx += 2
                continue
            }
            if code == 0 && val.uppercased() == "ENDSEC" {
                if inLayer && !curName.isEmpty { colors[curName] = abs(curAci) }
                section = ""; inLayer = false; idx += 1; continue
            }
            if section == "TABLES" {
                if code == 0 && val.uppercased() == "LAYER" {
                    if !curName.isEmpty { colors[curName] = abs(curAci) }
                    inLayer = true; curName = ""; curAci = 7
                } else if code == 0 && val.uppercased() == "ENDTAB" {
                    if !curName.isEmpty { colors[curName] = abs(curAci) }
                    inLayer = false; curName = ""
                } else if inLayer {
                    if code == 2 { curName = val }
                    else if code == 62, let a = Int(val) { curAci = abs(a) }
                }
            }
            idx += 1
        }
        return colors
    }

    private static func parseBlocks(_ pairs: [(Int, String)], layerColors: [String: Int]) -> [String: BlockDef] {
        var blocks: [String: BlockDef] = [:]
        var idx = 0
        var inBlocks = false
        while idx < pairs.count {
            let (code, val) = pairs[idx]
            if code == 0 && val.uppercased() == "SECTION", idx + 1 < pairs.count, pairs[idx + 1].0 == 2 {
                inBlocks = pairs[idx + 1].1.uppercased() == "BLOCKS"
                idx += 2
                continue
            }
            if code == 0 && val.uppercased() == "ENDSEC" {
                inBlocks = false; idx += 1; continue
            }
            guard inBlocks else { idx += 1; continue }
            if code == 0 && val.uppercased() == "BLOCK" {
                idx += 1
                var bName = ""; var bx = 0.0; var by = 0.0; var bz = 0.0
                while idx < pairs.count && pairs[idx].0 != 0 {
                    switch pairs[idx].0 {
                    case 2: bName = pairs[idx].1
                    case 10: if let v = parseNum(pairs[idx].1) { bx = v }
                    case 20: if let v = parseNum(pairs[idx].1) { by = v }
                    case 30: if let v = parseNum(pairs[idx].1) { bz = v }
                    default: break
                    }
                    idx += 1
                }
                let start = idx
                while idx < pairs.count && !(pairs[idx].0 == 0 && pairs[idx].1.uppercased() == "ENDBLK") {
                    idx += 1
                }
                let end = idx
                if !bName.isEmpty && !bName.lowercased().hasPrefix("*model_space") && !bName.lowercased().hasPrefix("*paper_space") {
                    let slice = Array(pairs[start..<end])
                    let ents = parseEntityList(slice, layerColors: layerColors, blocks: [:], depth: 1)
                    if !ents.isEmpty {
                        blocks[bName] = BlockDef(name: bName, baseX: bx, baseY: by, baseZ: bz, entities: ents)
                    }
                }
                if idx < pairs.count { idx += 1 }
                continue
            }
            idx += 1
        }
        return blocks
    }

    private static func parseEntitiesSection(
        _ pairs: [(Int, String)],
        layerColors: [String: Int],
        blocks: [String: BlockDef],
        requireSection: Bool
    ) -> [RawEntity] {
        if !requireSection {
            return parseEntityList(pairs, layerColors: layerColors, blocks: blocks, depth: 0)
        }
        var idx = 0
        var startIdx: Int? = nil
        var endIdx = pairs.count
        while idx < pairs.count {
            let (code, val) = pairs[idx]
            if code == 0 && val.uppercased() == "SECTION", idx + 1 < pairs.count, pairs[idx + 1].0 == 2 {
                if pairs[idx + 1].1.uppercased() == "ENTITIES" {
                    startIdx = idx + 2
                }
                idx += 2
                continue
            }
            if startIdx != nil && code == 0 && val.uppercased() == "ENDSEC" {
                endIdx = idx
                break
            }
            idx += 1
        }
        guard let s = startIdx, s < endIdx else { return [] }
        return parseEntityList(Array(pairs[s..<endIdx]), layerColors: layerColors, blocks: blocks, depth: 0)
    }

    private static func parseEntityList(
        _ pairs: [(Int, String)],
        layerColors: [String: Int],
        blocks: [String: BlockDef],
        depth: Int
    ) -> [RawEntity] {
        var rawEntities: [RawEntity] = []
        var idx = 0

        while idx < pairs.count {
            let (code, val) = pairs[idx]
            guard code == 0 else { idx += 1; continue }
            let entityType = val.uppercased()
            idx += 1
            var group: [(Int, String)] = []
            while idx < pairs.count && pairs[idx].0 != 0 {
                group.append(pairs[idx])
                idx += 1
            }

            let layer = group.first(where: { $0.0 == 8 })?.1.nilIfEmpty ?? "0"
            let explicitAci = group.first(where: { $0.0 == 62 }).flatMap { Int($0.1) }.map { abs($0) }
            let aci = explicitAci ?? layerColors[layer] ?? 7

            switch entityType {
            case "LINE", "3DLINE":
                if let x1 = dbl(group, 10), let y1 = dbl(group, 20),
                   let x2 = dbl(group, 11), let y2 = dbl(group, 21) {
                    rawEntities.append(RawEntity(type: entityType, layer: layer, aci: aci, textLabel: "", points: [(x1, y1, dbl(group, 30)), (x2, y2, dbl(group, 31))], isClosed: false))
                }

            case "LWPOLYLINE":
                let flags = Int(group.first(where: { $0.0 == 70 })?.1 ?? "0") ?? 0
                let closed = (flags & 1) != 0
                let elev = dbl(group, 38)
                var rawVerts: [(Double, Double, Double)] = []
                var px: Double?; var py: Double?; var bulge = 0.0
                func commit() {
                    if let x = px, let y = py { rawVerts.append((x, y, bulge)) }
                    px = nil; py = nil; bulge = 0.0
                }
                for (c, v) in group {
                    if c == 10 {
                        if px != nil && py != nil { commit() }
                        px = parseNum(v)
                    } else if c == 20 {
                        py = parseNum(v)
                    } else if c == 42, let b = parseNum(v) {
                        bulge = b
                    }
                }
                commit()
                if rawVerts.count >= 2 {
                    let pts = expandBulgeVertices(rawVerts, closed: closed, elev: elev)
                    rawEntities.append(RawEntity(type: "LWPOLYLINE", layer: layer, aci: aci, textLabel: "", points: pts, isClosed: closed))
                }

            case "POLYLINE":
                let flags = Int(group.first(where: { $0.0 == 70 })?.1 ?? "0") ?? 0
                let closed = (flags & 1) != 0
                let isPolyface = (flags & 64) != 0
                var vertices: [(Double, Double, Double?)] = []
                var faces: [[Int]] = []
                while idx < pairs.count {
                    if pairs[idx].0 == 0 {
                        let sub = pairs[idx].1.uppercased()
                        if sub == "SEQEND" {
                            idx += 1
                            while idx < pairs.count && pairs[idx].0 != 0 { idx += 1 }
                            break
                        }
                        if sub == "VERTEX" {
                            idx += 1
                            var vx: Double?; var vy: Double?; var vz: Double?
                            var vFlags = 0
                            var fIdx: [Int] = []
                            while idx < pairs.count && pairs[idx].0 != 0 {
                                let (vc, vv) = pairs[idx]
                                if vc == 10 { vx = parseNum(vv) }
                                else if vc == 20 { vy = parseNum(vv) }
                                else if vc == 30 { vz = parseNum(vv) }
                                else if vc == 70 { vFlags = Int(vv) ?? 0 }
                                else if vc >= 71 && vc <= 74, let fi = Int(vv), fi != 0 { fIdx.append(abs(fi)) }
                                idx += 1
                            }
                            let isFaceRec = (vFlags & 128) != 0 && (vFlags & 64) == 0
                            if isFaceRec && fIdx.count >= 3 {
                                faces.append(fIdx)
                            } else if let vx, let vy {
                                vertices.append((vx, vy, vz))
                            }
                            continue
                        }
                        break
                    }
                    idx += 1
                }
                if isPolyface && !faces.isEmpty && !vertices.isEmpty {
                    for face in faces {
                        let fPts = face.compactMap { i1 -> (Double, Double, Double?)? in
                            let i0 = i1 - 1
                            return (i0 >= 0 && i0 < vertices.count) ? vertices[i0] : nil
                        }
                        if fPts.count >= 3 {
                            rawEntities.append(RawEntity(type: "POLYFACE", layer: layer, aci: aci, textLabel: "", points: fPts, isClosed: true))
                        }
                    }
                } else if vertices.count >= 2 {
                    rawEntities.append(RawEntity(type: "POLYLINE", layer: layer, aci: aci, textLabel: "", points: vertices, isClosed: closed))
                }

            case "CIRCLE":
                if let cx = dbl(group, 10), let cy = dbl(group, 20), let r = dbl(group, 40), r > 0 {
                    let cz = dbl(group, 30)
                    let pts = (0..<32).map { k -> (Double, Double, Double?) in
                        let ang = Double(k) * 2.0 * .pi / 32.0
                        return (cx + r * cos(ang), cy + r * sin(ang), cz)
                    }
                    rawEntities.append(RawEntity(type: "CIRCLE", layer: layer, aci: aci, textLabel: "", points: pts, isClosed: true))
                }

            case "ARC":
                if let cx = dbl(group, 10), let cy = dbl(group, 20), let r = dbl(group, 40), r > 0 {
                    let cz = dbl(group, 30)
                    let startDeg = dbl(group, 50) ?? 0
                    var endDeg = dbl(group, 51) ?? 360
                    if endDeg <= startDeg { endDeg += 360 }
                    let steps = max(8, min(36, Int((endDeg - startDeg) / 10.0)))
                    let pts = (0...steps).map { k -> (Double, Double, Double?) in
                        let rad = (startDeg + (endDeg - startDeg) * Double(k) / Double(steps)) * .pi / 180.0
                        return (cx + r * cos(rad), cy + r * sin(rad), cz)
                    }
                    rawEntities.append(RawEntity(type: "ARC", layer: layer, aci: aci, textLabel: "", points: pts, isClosed: false))
                }

            case "ELLIPSE":
                if let cx = dbl(group, 10), let cy = dbl(group, 20),
                   let mx = dbl(group, 11), let my = dbl(group, 21) {
                    let cz = dbl(group, 30)
                    let ratio = min(max(dbl(group, 40) ?? 1.0, 0.01), 100.0)
                    let t0 = dbl(group, 41) ?? 0.0
                    let t1Raw = dbl(group, 42) ?? (2.0 * .pi)
                    let t1 = t1Raw <= t0 ? t1Raw + 2.0 * .pi : t1Raw
                    let a = hypot(mx, my)
                    let b = a * ratio
                    let rot = atan2(my, mx)
                    let pts = (0...32).map { k -> (Double, Double, Double?) in
                        let t = t0 + (t1 - t0) * Double(k) / 32.0
                        let lx = a * cos(t); let ly = b * sin(t)
                        return (cx + lx * cos(rot) - ly * sin(rot), cy + lx * sin(rot) + ly * cos(rot), cz)
                    }
                    let isFull = abs((t1 - t0) - 2.0 * .pi) < 0.05
                    rawEntities.append(RawEntity(type: "ELLIPSE", layer: layer, aci: aci, textLabel: "", points: pts, isClosed: isFull))
                }

            case "SPLINE", "LEADER", "MLINE":
                var fitPts: [(Double, Double, Double?)] = []
                var ctrlPts: [(Double, Double, Double?)] = []
                var px11: Double?; var px10: Double?
                for (c, v) in group {
                    if c == 11 { px11 = parseNum(v) }
                    else if c == 21, let x = px11, let y = parseNum(v) { fitPts.append((x, y, nil)); px11 = nil }
                    else if c == 10 { px10 = parseNum(v) }
                    else if c == 20, let x = px10, let y = parseNum(v) { ctrlPts.append((x, y, nil)); px10 = nil }
                }
                let chosen = fitPts.count >= 2 ? fitPts : ctrlPts
                if chosen.count >= 2 {
                    rawEntities.append(RawEntity(type: entityType, layer: layer, aci: aci, textLabel: "", points: chosen, isClosed: false))
                }

            case "3DFACE", "SOLID", "TRACE":
                var pts: [(Double, Double, Double?)] = []
                for (xc, yc, zc) in [(10, 20, 30), (11, 21, 31), (12, 22, 32), (13, 23, 33)] {
                    if let x = dbl(group, xc), let y = dbl(group, yc) {
                        if pts.isEmpty || pts.last!.0 != x || pts.last!.1 != y {
                            pts.append((x, y, dbl(group, zc)))
                        }
                    }
                }
                if pts.count >= 3 {
                    rawEntities.append(RawEntity(type: entityType, layer: layer, aci: aci, textLabel: "", points: pts, isClosed: true))
                }

            case "HATCH":
                var pts: [(Double, Double, Double?)] = []
                var inBoundary = false
                var px: Double?
                for (c, v) in group {
                    if c == 92 {
                        if pts.count >= 3 {
                            rawEntities.append(RawEntity(type: "HATCH", layer: layer, aci: aci, textLabel: "", points: pts, isClosed: true))
                            pts.removeAll()
                        }
                        inBoundary = true
                    } else if c == 75 || c == 97 || c == 78 {
                        inBoundary = false
                    } else if inBoundary {
                        if c == 10 { px = parseNum(v) }
                        else if c == 20, let x = px, let y = parseNum(v) { pts.append((x, y, nil)); px = nil }
                    }
                }
                if pts.count >= 3 {
                    rawEntities.append(RawEntity(type: "HATCH", layer: layer, aci: aci, textLabel: "", points: pts, isClosed: true))
                }

            case "POINT":
                if let x = dbl(group, 10), let y = dbl(group, 20) {
                    rawEntities.append(RawEntity(type: "POINT", layer: layer, aci: aci, textLabel: "", points: [(x, y, dbl(group, 30))], isClosed: false))
                }

            case "TEXT", "MTEXT", "ATTRIB", "ATTDEF":
                if let x = dbl(group, 10) ?? dbl(group, 11), let y = dbl(group, 20) ?? dbl(group, 21) {
                    let z = dbl(group, 30) ?? dbl(group, 31)
                    let txt = group.filter { $0.0 == 3 || $0.0 == 1 }.map { $0.1 }.joined()
                    let cleaned = txt
                        .replacingOccurrences(of: "\\P", with: " ")
                        .replacingOccurrences(of: #"\\[A-Za-z][^;]*;"#, with: "", options: .regularExpression)
                        .replacingOccurrences(of: "{", with: "")
                        .replacingOccurrences(of: "}", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    if !cleaned.isEmpty {
                        rawEntities.append(RawEntity(type: entityType, layer: layer, aci: aci, textLabel: cleaned, points: [(x, y, z)], isClosed: false))
                    }
                }

            case "INSERT":
                if let ix = dbl(group, 10), let iy = dbl(group, 20) {
                    let iz = dbl(group, 30) ?? 0.0
                    let sx = dbl(group, 41) ?? 1.0
                    let sy = dbl(group, 42) ?? 1.0
                    let sz = dbl(group, 43) ?? 1.0
                    let rotRad = (dbl(group, 50) ?? 0.0) * .pi / 180.0
                    let blockName = group.first(where: { $0.0 == 2 })?.1 ?? ""
                    if depth < 4, let bDef = blocks[blockName], !bDef.entities.isEmpty {
                        let cosR = cos(rotRad); let sinR = sin(rotRad)
                        for be in bDef.entities {
                            let xPts = be.points.map { (px, py, pz) -> (Double, Double, Double?) in
                                let lx = (px - bDef.baseX) * sx
                                let ly = (py - bDef.baseY) * sy
                                let wx = ix + lx * cosR - ly * sinR
                                let wy = iy + lx * sinR + ly * cosR
                                let wz = pz.map { iz + ($0 - bDef.baseZ) * sz }
                                return (wx, wy, wz)
                            }
                            rawEntities.append(RawEntity(
                                type: be.type,
                                layer: be.layer == "0" ? layer : be.layer,
                                aci: be.aci == 0 ? aci : be.aci,
                                textLabel: be.textLabel,
                                points: xPts,
                                isClosed: be.isClosed
                            ))
                        }
                    } else {
                        rawEntities.append(RawEntity(type: "BLOCK", layer: layer, aci: aci, textLabel: blockName, points: [(ix, iy, dbl(group, 30))], isClosed: false))
                    }
                }

            default:
                break
            }
        }
        return rawEntities
    }

    private static func expandBulgeVertices(
        _ verts: [(Double, Double, Double)],
        closed: Bool,
        elev: Double?
    ) -> [(Double, Double, Double?)] {
        var pts: [(Double, Double, Double?)] = []
        let segCount = closed ? verts.count : verts.count - 1
        for i in 0..<segCount {
            let (x1, y1, bulge) = verts[i]
            let (x2, y2, _) = verts[(i + 1) % verts.count]
            pts.append((x1, y1, elev))
            if abs(bulge) > 1e-4 {
                let dx = x2 - x1; let dy = y2 - y1
                let chord = hypot(dx, dy)
                if chord > 1e-6 {
                    let theta = 4.0 * atan(bulge)
                    let radius = abs(chord / (2.0 * sin(theta / 2.0)))
                    let sagitta = bulge * chord / 2.0
                    let nx = -dy / chord; let ny = dx / chord
                    let mx = (x1 + x2) * 0.5; let my = (y1 + y2) * 0.5
                    let distC = radius - abs(sagitta)
                    let sign = bulge > 0 ? 1.0 : -1.0
                    let flip = abs(theta) > .pi ? -1.0 : 1.0
                    let cx = mx + sign * flip * distC * nx
                    let cy = my + sign * flip * distC * ny
                    let a1 = atan2(y1 - cy, x1 - cx)
                    let steps = min(max(Int(abs(theta * 180.0 / .pi) / 18.0), 3), 16)
                    for k in 1..<steps {
                        let a = a1 + theta * Double(k) / Double(steps)
                        pts.append((cx + radius * cos(a), cy + radius * sin(a), elev))
                    }
                }
            }
        }
        if !closed, let last = verts.last {
            pts.append((last.0, last.1, elev))
        }
        return pts
    }

    private static func parseNum(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return nil }
        return Double(t) ?? Double(t.replacingOccurrences(of: ",", with: "."))
    }

    private static func dbl(_ group: [(Int, String)], _ code: Int) -> Double? {
        group.first(where: { $0.0 == code }).flatMap { parseNum($0.1) }
    }

    private static func aciToArgb(_ aci: Int) -> UInt32 {
        switch aci {
        case 1: return 0xFFEF4444
        case 2: return 0xFFEAB308
        case 3: return 0xFF22C55E
        case 4: return 0xFF06B6D4
        case 5: return 0xFF2563EB
        case 6: return 0xFFD946EF
        case 7: return 0xFF0F172A
        case 8: return 0xFF64748B
        case 9: return 0xFF94A3B8
        case 10...29: return 0xFFDC2626
        case 30...49: return 0xFFF97316
        case 50...69: return 0xFFCA8A04
        case 70...119: return 0xFF15803D
        case 120...149: return 0xFF0284C7
        case 150...189: return 0xFF1D4ED8
        case 190...229: return 0xFF9333EA
        case 230...249: return 0xFFDB2777
        default: return 0xFF0EA5E9
        }
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
