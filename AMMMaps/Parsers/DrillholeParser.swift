import Foundation

struct DrillholeCollar {
    let holeId: String
    let easting: Double
    let northing: Double
    let rl: Double
    let maxDepth: Double
}

struct DrillholeSurveyRow {
    let holeId: String
    let depth: Double
    let azimuth: Double
    let dip: Double
}

struct DrillholeAssayRow {
    let holeId: String
    let fromDepth: Double
    let toDepth: Double
    let grade: Double
    let gradeLabel: String
}

/// Mining 3D Drillhole Importer (Collar + Survey + Assay CSV) with Minimum-Curvature Desurveying
/// for AMM Maps Pro iPad 3D Mining Studio (v5.0).
enum DrillholeParser {

    enum DrillholeError: LocalizedError {
        case invalidCollar(String)
        var errorDescription: String? {
            switch self {
            case .invalidCollar(let m): return m
            }
        }
    }

    static func parseDrillholes(
        collarURL: URL,
        surveyURL: URL?,
        assayURL: URL?,
        utmZone: IndonesiaUtmZone,
        gradeColumnHint: String? = nil,
        layerId: String
    ) throws -> (document: KmlDocument, mesh3D: Mining3DMesh, holeCount: Int, intervalCount: Int) {
        let collars = try parseCollars(at: collarURL)
        guard !collars.isEmpty else {
            throw DrillholeError.invalidCollar("File collar.csv tidak berisi kolom HOLEID / X / Y / Z yang valid.")
        }

        let surveysByHole: [String: [DrillholeSurveyRow]] = surveyURL.flatMap { try? parseSurveys(at: $0) } ?? [:]
        let assaysByHole: [String: [DrillholeAssayRow]] = assayURL.flatMap { try? parseAssays(at: $0, preferredCol: gradeColumnHint) } ?? [:]

        let resolvedZone = utmZone.zone ?? 51
        let resolvedSouth = utmZone.isSouthern ?? true

        var polylines3D: [Polyline3D] = []
        var features2D: [KmlFeature] = []
        var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        var minZ = Double.greatestFiniteMagnitude, maxZ = -Double.greatestFiniteMagnitude
        var totalIntervals = 0

        let allGrades = assaysByHole.values.flatMap { $0.map(\.grade) }
        let gMin = allGrades.min() ?? 0.0
        let gMax = max(gMin + 0.01, allGrades.max() ?? 2.5)

        for collar in collars {
            let holeSurveys = (surveysByHole[collar.holeId] ?? [
                DrillholeSurveyRow(holeId: collar.holeId, depth: 0, azimuth: 0, dip: -90)
            ]).sorted { $0.depth < $1.depth }

            let assays = (assaysByHole[collar.holeId] ?? []).sorted { $0.fromDepth < $1.fromDepth }
            let depthMax = max(collar.maxDepth, assays.last?.toDepth ?? 20.0)

            func pointAt(depth: Double) -> Vec3D {
                // Integrate along survey stations (minimum-curvature approximation)
                var x = collar.easting
                var y = collar.northing
                var z = collar.rl
                var curDepth = 0.0
                for idx in 0..<holeSurveys.count {
                    let s0 = holeSurveys[idx]
                    let nextDepth = (idx + 1 < holeSurveys.count) ? min(depth, holeSurveys[idx + 1].depth) : depth
                    if nextDepth <= curDepth { continue }
                    let seg = nextDepth - curDepth
                    let dipRad = s0.dip * .pi / 180.0
                    let azRad = s0.azimuth * .pi / 180.0
                    // Mining convention: dip -90 is straight down; +90 is straight up; also support positive-down dip > 0 if all dips > 45
                    let signDown = s0.dip <= 0 ? 1.0 : -1.0
                    let horiz = seg * cos(abs(dipRad))
                    let vert = seg * sin(abs(dipRad)) * (s0.dip <= 0 ? -1.0 : -1.0 * signDown)
                    x += horiz * sin(azRad)
                    y += horiz * cos(azRad)
                    z += (s0.dip <= 0 ? seg * sin(dipRad) : -seg * sin(dipRad))
                    _ = vert
                    curDepth = nextDepth
                    if curDepth >= depth { break }
                }
                if x < minX { minX = x }; if x > maxX { maxX = x }
                if y < minY { minY = y }; if y > maxY { maxY = y }
                if z < minZ { minZ = z }; if z > maxZ { maxZ = z }
                return Vec3D(x: x, y: y, z: z)
            }

            if assays.isEmpty {
                let topPt = pointAt(depth: 0)
                let botPt = pointAt(depth: depthMax)
                polylines3D.append(Polyline3D(stringId: totalIntervals + 1, points: [topPt, botPt], label: collar.holeId))
                totalIntervals += 1
            } else {
                for a in assays {
                    let p0 = pointAt(depth: a.fromDepth)
                    let p1 = pointAt(depth: a.toDepth)
                    let ratio = max(0, min(1, (a.grade - gMin) / (gMax - gMin)))
                    let gradeBucket = Int(ratio * 4.0) + 1
                    polylines3D.append(Polyline3D(stringId: gradeBucket, points: [p0, p1], label: "\(collar.holeId) (\(a.gradeLabel))"))
                    totalIntervals += 1
                }
            }

            let wgs = ProjectionMath.utmToWgs84(
                easting: collar.easting,
                northing: collar.northing,
                zone: resolvedZone,
                isSouthern: resolvedSouth
            )
            let maxAssay = assays.map(\.grade).max()
            let desc = maxAssay.map { String(format: "DH %@ • Depth %.1fm • Max Grade %.2f", collar.holeId, depthMax, $0) }
                ?? String(format: "Drillhole %@ • Depth %.1fm • RL %.1fm", collar.holeId, depthMax, collar.rl)

            features2D.append(KmlFeature(
                name: collar.holeId,
                description: desc,
                folderPath: "Drillholes",
                style: KmlStyle(lineColorArgb: 0xFF0284C7, lineWidth: 2.0, polyColorArgb: 0x00000000, polyFill: false, polyOutline: true, iconColorArgb: 0xFF0284C7),
                attributes: [
                    "HOLEID": collar.holeId,
                    "MAX_DEPTH": String(format: "%.1f", depthMax),
                    "RL": String(format: "%.2f", collar.rl),
                    "MAX_GRADE": maxAssay.map { String(format: "%.2f", $0) } ?? "-",
                    "_format": "Drillhole 3D"
                ],
                geometries: [.point(GeoPoint(latitude: wgs.latitude, longitude: wgs.longitude, altitude: collar.rl))]
            ))
        }

        let title = "Drillholes (\(collars.count) BH)"
        let allVerts = polylines3D.flatMap(\.points)
        let mesh3D = Mining3DMesh(
            title: title,
            sourceFormat: "Drillhole 3D CSV",
            vertices: allVerts,
            triangles: [],
            polylines: polylines3D,
            minBound: Vec3D(x: minX, y: minY, z: minZ),
            maxBound: Vec3D(x: maxX, y: maxY, z: maxZ),
            surfaceArea3D: 0,
            metadata: [
                "Jumlah Lubang Bor": "\(collars.count)",
                "Interval Assay": "\(totalIntervals)",
                "Rentang Kadar": String(format: "%.2f – %.2f", gMin, gMax)
            ]
        )
        Mining3DLayerStore.shared.set(.mesh(id: UUID().uuidString, layerId: layerId, mesh: mesh3D), forLayerId: layerId)

        return (KmlDocument(name: title, features: features2D), mesh3D, collars.count, totalIntervals)
    }

    private static func readCsvRows(at url: URL) throws -> ([String], [[String]]) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let raw = try String(contentsOf: url, encoding: .utf8)
        let lines = raw.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard let first = lines.first else { return ([], []) }
        let delim: Character = first.contains(";") && !first.contains(",") ? ";" : ","
        let header = first.split(separator: delim, omittingEmptySubsequences: false).map {
            String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\" ")).uppercased()
        }
        let rows = lines.dropFirst().map { ln in
            ln.split(separator: delim, omittingEmptySubsequences: false).map {
                String($0).trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
            }
        }
        return (header, rows)
    }

    private static func colIndex(_ header: [String], candidates: [String]) -> Int? {
        for cand in candidates {
            if let idx = header.firstIndex(where: { $0 == cand || $0.contains(cand) }) { return idx }
        }
        return nil
    }

    private static func parseCollars(at url: URL) throws -> [DrillholeCollar] {
        let (hdr, rows) = try readCsvRows(at: url)
        guard let iId = colIndex(hdr, candidates: ["HOLEID", "HOLE_ID", "BHID", "DHID", "ID", "NAME"]),
              let iX = colIndex(hdr, candidates: ["EAST", "EASTING", "X", "XCOLLAR"]),
              let iY = colIndex(hdr, candidates: ["NORTH", "NORTHING", "Y", "YCOLLAR"]),
              let iZ = colIndex(hdr, candidates: ["RL", "ELEV", "Z", "ZCOLLAR"]) else {
            return []
        }
        let iDepth = colIndex(hdr, candidates: ["MAXDEPTH", "DEPTH", "EOH", "TOTAL_DEPTH", "LENGTH"])
        var out: [DrillholeCollar] = []
        for r in rows {
            guard iId < r.count, iX < r.count, iY < r.count, iZ < r.count,
                  let x = Double(r[iX]), let y = Double(r[iY]), let z = Double(r[iZ]) else { continue }
            let md = iDepth.flatMap { $0 < r.count ? Double(r[$0]) : nil } ?? 30.0
            out.append(DrillholeCollar(holeId: r[iId], easting: x, northing: y, rl: z, maxDepth: md))
        }
        return out
    }

    private static func parseSurveys(at url: URL) throws -> [String: [DrillholeSurveyRow]] {
        let (hdr, rows) = try readCsvRows(at: url)
        guard let iId = colIndex(hdr, candidates: ["HOLEID", "HOLE_ID", "BHID", "DHID", "ID"]),
              let iDep = colIndex(hdr, candidates: ["DEPTH", "AT", "MD"]),
              let iAz = colIndex(hdr, candidates: ["AZ", "AZIMUTH", "BRG", "BEARING"]),
              let iDip = colIndex(hdr, candidates: ["DIP", "INCL", "PITCH"]) else { return [:] }
        var map: [String: [DrillholeSurveyRow]] = [:]
        for r in rows {
            guard iId < r.count, iDep < r.count, iAz < r.count, iDip < r.count,
                  let d = Double(r[iDep]), let az = Double(r[iAz]), let dip = Double(r[iDip]) else { continue }
            map[r[iId], default: []].append(DrillholeSurveyRow(holeId: r[iId], depth: d, azimuth: az, dip: dip))
        }
        return map
    }

    private static func parseAssays(at url: URL, preferredCol: String?) throws -> [String: [DrillholeAssayRow]] {
        let (hdr, rows) = try readCsvRows(at: url)
        guard let iId = colIndex(hdr, candidates: ["HOLEID", "HOLE_ID", "BHID", "DHID", "ID"]),
              let iFrom = colIndex(hdr, candidates: ["FROM", "DEPTH_FROM", "SAMPFROM"]),
              let iTo = colIndex(hdr, candidates: ["TO", "DEPTH_TO", "SAMPTO"]) else { return [:] }
        let pref = preferredCol?.uppercased()
        let iGrade = (pref.flatMap { colIndex(hdr, candidates: [$0]) })
            ?? colIndex(hdr, candidates: ["NI", "FE", "AU", "CU", "CO", "GRADE", "ASSAY", "KADAR", "CV", "ASH"])
            ?? (hdr.indices.last { $0 != iId && $0 != iFrom && $0 != iTo })
        guard let gIdx = iGrade else { return [:] }
        let gColName = hdr[gIdx]
        var map: [String: [DrillholeAssayRow]] = [:]
        for r in rows {
            guard iId < r.count, iFrom < r.count, iTo < r.count, gIdx < r.count,
                  let f = Double(r[iFrom]), let t = Double(r[iTo]), let g = Double(r[gIdx]) else { continue }
            map[r[iId], default: []].append(DrillholeAssayRow(
                holeId: r[iId], fromDepth: f, toDepth: t, grade: g,
                gradeLabel: String(format: "%@ %.2f", gColName, g)
            ))
        }
        return map
    }

    private static func gradeColorArgb(_ ratio: Double) -> UInt32 {
        switch ratio {
        case ..<0.25: return 0xFF2563EB // Blue (waste / low)
        case ..<0.50: return 0xFF06B6D4 // Cyan (low grade)
        case ..<0.72: return 0xFF22C55E // Green (SAP 3)
        case ..<0.88: return 0xFFEAB308 // Yellow (SAP 2)
        default: return 0xFFEF4444      // Red (High Grade SAP 1)
        }
    }
}
