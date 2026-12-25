import Foundation

enum DxfParseError: LocalizedError {
    case binaryNotSupported
    case needsUtmZone
    case emptyFile

    var errorDescription: String? {
        switch self {
        case .binaryNotSupported:
            return "File DXF berformat biner belum didukung. Simpan ulang di AutoCAD sebagai ASCII DXF (R2000–R2018)."
        case .needsUtmZone:
            return "File DXF menggunakan koordinat meter UTM. Pilih Zona WGS 1984 UTM Indonesia terlebih dahulu."
        case .emptyFile:
            return "Tidak ada geometri valid di dalam file DXF."
        }
    }
}

/// ASCII AutoCAD DXF parser supporting LINE, LWPOLYLINE, POLYLINE/VERTEX, CIRCLE, ARC,
/// SPLINE, 3DFACE/SOLID, POINT, TEXT, MTEXT, INSERT, AutoCAD ACI colors, and
/// automatic WGS84 degrees vs Indonesia WGS 1984 UTM meters conversion.
enum DxfParser {

    static func parseFile(
        at url: URL,
        utmZone: IndonesiaUtmZone,
        fallbackName: String? = nil
    ) throws -> KmlDocument {
        let data = try Data(contentsOf: url)
        if let prefix = String(data: data.prefix(22), encoding: .ascii),
           prefix.hasPrefix("AutoCAD Binary DXF") {
            throw DxfParseError.binaryNotSupported
        }
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            throw DxfParseError.emptyFile
        }
        let name = fallbackName ?? url.deletingPathExtension().lastPathComponent
        return try parseAscii(text: text, utmZone: utmZone, name: name)
    }

    static func parseAscii(text: String, utmZone: IndonesiaUtmZone, name: String) throws -> KmlDocument {
        let lines = text.components(separatedBy: .newlines)
        var pairs: [(Int, String)] = []
        pairs.reserveCapacity(lines.count / 2)
        var i = 0
        while i + 1 < lines.count {
            if let code = Int(lines[i].trimmingCharacters(in: .whitespacesAndNewlines)) {
                pairs.append((code, lines[i + 1].trimmingCharacters(in: .whitespacesAndNewlines)))
                i += 2
            } else {
                i += 1
            }
        }

        // First pass: layer ACI colors from TABLES -> LAYER
        var layerColors: [String: Int] = [:]
        var section = ""
        var inLayerTable = false
        var curLayerName = ""
        var curLayerAci = 7

        var idx = 0
        while idx < pairs.count {
            let (code, val) = pairs[idx]
            if code == 0 && val == "SECTION", idx + 1 < pairs.count, pairs[idx + 1].0 == 2 {
                section = pairs[idx + 1].1.uppercased()
                idx += 2
                continue
            }
            if code == 0 && val == "ENDSEC" {
                if inLayerTable && !curLayerName.isEmpty { layerColors[curLayerName] = abs(curLayerAci) }
                section = ""
                inLayerTable = false
                idx += 1
                continue
            }
            if section == "TABLES" {
                if code == 0 && val == "LAYER" {
                    if !curLayerName.isEmpty { layerColors[curLayerName] = abs(curLayerAci) }
                    inLayerTable = true
                    curLayerName = ""
                    curLayerAci = 7
                } else if inLayerTable {
                    if code == 2 { curLayerName = val }
                    else if code == 62, let aci = Int(val) { curLayerAci = abs(aci) }
                }
            }
            idx += 1
        }

        // Second pass: ENTITIES
        struct RawEntity {
            let type: String
            let layer: String
            let aci: Int
            let textLabel: String
            let points: [(Double, Double, Double?)]
            let isClosed: Bool
        }

        var rawEntities: [RawEntity] = []
        var sampleCoords: [(Double, Double)] = []

        func recordSample(_ x: Double, _ y: Double) {
            if sampleCoords.count < 32 && x.isFinite && y.isFinite {
                sampleCoords.append((x, y))
            }
        }

        idx = 0
        var inEntities = false
        while idx < pairs.count {
            let (code, val) = pairs[idx]
            if code == 0 && val == "SECTION", idx + 1 < pairs.count, pairs[idx + 1].0 == 2 {
                inEntities = pairs[idx + 1].1.uppercased() == "ENTITIES"
                idx += 2
                continue
            }
            if code == 0 && val == "ENDSEC" {
                inEntities = false
                idx += 1
                continue
            }
            guard inEntities && code == 0 else {
                idx += 1
                continue
            }

            let entityType = val.uppercased()
            idx += 1

            // Collect entity group codes until next code == 0
            var group: [(Int, String)] = []
            while idx < pairs.count && pairs[idx].0 != 0 {
                group.append(pairs[idx])
                idx += 1
            }

            let layer = group.first(where: { $0.0 == 8 })?.1 ?? "0"
            let explicitAci = group.first(where: { $0.0 == 62 }).flatMap { Int($0.1) }.map { abs($0) }
            let aci = explicitAci ?? layerColors[layer] ?? 7

            switch entityType {
            case "LINE":
                if let x1 = dbl(group, 10), let y1 = dbl(group, 20),
                   let x2 = dbl(group, 11), let y2 = dbl(group, 21) {
                    let z1 = dbl(group, 30); let z2 = dbl(group, 31)
                    recordSample(x1, y1); recordSample(x2, y2)
                    rawEntities.append(RawEntity(type: "LINE", layer: layer, aci: aci, textLabel: "", points: [(x1, y1, z1), (x2, y2, z2)], isClosed: false))
                }

            case "LWPOLYLINE":
                let flags = Int(group.first(where: { $0.0 == 70 })?.1 ?? "0") ?? 0
                let closed = (flags & 1) != 0
                let elev = dbl(group, 38)
                var pts: [(Double, Double, Double?)] = []
                var pendingX: Double?
                for (c, v) in group {
                    if c == 10, let x = Double(v) {
                        pendingX = x
                    } else if c == 20, let y = Double(v), let x = pendingX {
                        pts.append((x, y, elev))
                        recordSample(x, y)
                        pendingX = nil
                    }
                }
                if pts.count >= 2 {
                    rawEntities.append(RawEntity(type: "LWPOLYLINE", layer: layer, aci: aci, textLabel: "", points: pts, isClosed: closed))
                }

            case "POLYLINE":
                let flags = Int(group.first(where: { $0.0 == 70 })?.1 ?? "0") ?? 0
                let closed = (flags & 1) != 0
                var pts: [(Double, Double, Double?)] = []
                while idx < pairs.count {
                    if pairs[idx].0 == 0 {
                        let sub = pairs[idx].1.uppercased()
                        if sub == "SEQEND" { idx += 1; break }
                        if sub == "VERTEX" {
                            idx += 1
                            var vx: Double?; var vy: Double?; var vz: Double?
                            while idx < pairs.count && pairs[idx].0 != 0 {
                                if pairs[idx].0 == 10 { vx = Double(pairs[idx].1) }
                                else if pairs[idx].0 == 20 { vy = Double(pairs[idx].1) }
                                else if pairs[idx].0 == 30 { vz = Double(pairs[idx].1) }
                                idx += 1
                            }
                            if let vx, let vy {
                                pts.append((vx, vy, vz))
                                recordSample(vx, vy)
                            }
                            continue
                        }
                        break
                    }
                    idx += 1
                }
                if pts.count >= 2 {
                    rawEntities.append(RawEntity(type: "POLYLINE", layer: layer, aci: aci, textLabel: "", points: pts, isClosed: closed))
                }

            case "CIRCLE":
                if let cx = dbl(group, 10), let cy = dbl(group, 20), let r = dbl(group, 40), r > 0 {
                    let cz = dbl(group, 30)
                    recordSample(cx, cy)
                    let segs = 32
                    let pts = (0..<segs).map { k -> (Double, Double, Double?) in
                        let ang = Double(k) * 2.0 * .pi / Double(segs)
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
                    recordSample(cx, cy)
                    let steps = max(8, Int((endDeg - startDeg) / 10.0))
                    let pts = (0...steps).map { k -> (Double, Double, Double?) in
                        let deg = startDeg + (endDeg - startDeg) * Double(k) / Double(steps)
                        let rad = deg * .pi / 180.0
                        return (cx + r * cos(rad), cy + r * sin(rad), cz)
                    }
                    rawEntities.append(RawEntity(type: "ARC", layer: layer, aci: aci, textLabel: "", points: pts, isClosed: false))
                }

            case "SPLINE":
                var pts: [(Double, Double, Double?)] = []
                var px: Double?
                for (c, v) in group {
                    if c == 10 || c == 11, let x = Double(v) { px = x }
                    else if c == 20 || c == 21, let y = Double(v), let x = px {
                        pts.append((x, y, nil))
                        recordSample(x, y)
                        px = nil
                    }
                }
                if pts.count >= 2 {
                    rawEntities.append(RawEntity(type: "SPLINE", layer: layer, aci: aci, textLabel: "", points: pts, isClosed: false))
                }

            case "3DFACE", "SOLID":
                var pts: [(Double, Double, Double?)] = []
                for (xc, yc, zc) in [(10, 20, 30), (11, 21, 31), (12, 22, 32), (13, 23, 33)] {
                    if let x = dbl(group, xc), let y = dbl(group, yc) {
                        pts.append((x, y, dbl(group, zc)))
                        recordSample(x, y)
                    }
                }
                if pts.count >= 3 {
                    rawEntities.append(RawEntity(type: entityType, layer: layer, aci: aci, textLabel: "", points: pts, isClosed: true))
                }

            case "POINT", "TEXT", "MTEXT", "INSERT":
                if let x = dbl(group, 10), let y = dbl(group, 20) {
                    let z = dbl(group, 30)
                    recordSample(x, y)
                    let txt = group.first(where: { $0.0 == 1 })?.1 ?? group.first(where: { $0.0 == 2 })?.1 ?? ""
                    let cleaned = txt.replacingOccurrences(of: #"\\[A-Za-z][^;]*;"#, with: "", options: .regularExpression)
                        .replacingOccurrences(of: "{", with: "")
                        .replacingOccurrences(of: "}", with: "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    rawEntities.append(RawEntity(type: entityType, layer: layer, aci: aci, textLabel: cleaned, points: [(x, y, z)], isClosed: false))
                }

            default:
                break
            }
        }

        guard !rawEntities.isEmpty else { throw DxfParseError.emptyFile }

        // Determine geographic degrees vs UTM meters
        let looksGeographic = sampleCoords.allSatisfy { (-180.0...180.0).contains($0.0) && (-90.0...90.0).contains($0.1) }
        if !looksGeographic && (utmZone.zone == nil || utmZone.isSouthern == nil) {
            throw DxfParseError.needsUtmZone
        }

        func toGeo(_ x: Double, _ y: Double, _ z: Double?) -> GeoPoint? {
            if looksGeographic {
                guard (-180.0...180.0).contains(x), (-90.0...90.0).contains(y) else { return nil }
                return GeoPoint(latitude: y, longitude: x, altitude: z)
            } else {
                guard let zn = utmZone.zone, let south = utmZone.isSouthern else { return nil }
                let g = ProjectionMath.utmToWgs84(easting: x, northing: y, zone: zn, isSouthern: south)
                guard (-90.0...90.0).contains(g.latitude), (-180.0...180.0).contains(g.longitude) else { return nil }
                return GeoPoint(latitude: g.latitude, longitude: g.longitude, altitude: z)
            }
        }

        var features: [KmlFeature] = []
        features.reserveCapacity(rawEntities.count)

        for (nIdx, e) in rawEntities.enumerated() {
            let geos = e.points.compactMap { toGeo($0.0, $0.1, $0.2) }
            guard !geos.isEmpty else { continue }
            let argb = aciToArgb(e.aci)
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

    private static func dbl(_ group: [(Int, String)], _ code: Int) -> Double? {
        group.first(where: { $0.0 == code }).flatMap { Double($0.1) }
    }

    private static func aciToArgb(_ aci: Int) -> UInt32 {
        switch aci {
        case 1: return 0xFFEF4444 // Red
        case 2: return 0xFFEAB308 // Yellow
        case 3: return 0xFF22C55E // Green
        case 4: return 0xFF06B6D4 // Cyan
        case 5: return 0xFF2563EB // Blue
        case 6: return 0xFFD946EF // Magenta
        case 7: return 0xFF0F172A // Black/White default
        case 8: return 0xFF64748B // Dark Gray
        case 9: return 0xFF94A3B8 // Light Gray
        case 30: return 0xFFF97316 // Orange
        default: return 0xFF0EA5E9
        }
    }
}
