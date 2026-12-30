import Combine
import CoreMotion
import Foundation
import UIKit

// MARK: - 1. Grid Sampling & Blast Hole Pattern Generator

enum GridBlastPatternEngine {
    /// Generates UTM-aligned grid/blast points clipped inside a polygon boundary.
    static func generatePoints(
        polygon: [GeoPoint],
        burdenMeters: Double,
        spacingMeters: Double,
        azimuthDeg: Double,
        prefix: String,
        utmZone: IndonesiaUtmZone
    ) -> [(label: String, geo: GeoPoint, easting: Double, northing: Double)] {
        guard polygon.count >= 3 else { return [] }
        let bStep = max(0.5, burdenMeters)
        let sStep = max(0.5, spacingMeters)
        let zn = utmZone.zone ?? 51
        let south = utmZone.isSouthern ?? true

        let utmPoly = polygon.map {
            let u = ProjectionMath.wgs84ToUtm(latDeg: $0.latitude, lonDeg: $0.longitude, forcedZone: zn, forcedSouthern: south)
            return (u.easting, u.northing)
        }
        let cx = utmPoly.reduce(0.0) { $0 + $1.0 } / Double(utmPoly.count)
        let cy = utmPoly.reduce(0.0) { $0 + $1.1 } / Double(utmPoly.count)

        let rad = azimuthDeg * .pi / 180.0
        let cosA = cos(rad), sinA = sin(rad)

        // Rotate polygon into local grid space to find tight bounding box
        let rotPoly = utmPoly.map { p -> (Double, Double) in
            let dx = p.0 - cx, dy = p.1 - cy
            return (dx * cosA + dy * sinA, -dx * sinA + dy * cosA)
        }
        let minU = rotPoly.map { $0.0 }.min() ?? 0
        let maxU = rotPoly.map { $0.0 }.max() ?? 0
        let minV = rotPoly.map { $0.1 }.min() ?? 0
        let maxV = rotPoly.map { $0.1 }.max() ?? 0

        var results: [(String, GeoPoint, Double, Double)] = []
        var row = 0
        var v = minV + bStep * 0.5
        while v <= maxV && results.count < 1500 {
            row += 1
            var col = 0
            var u = minU + sStep * 0.5
            while u <= maxU && results.count < 1500 {
                col += 1
                // Inverse rotate back to UTM
                let e = cx + u * cosA - v * sinA
                let n = cy + u * sinA + v * cosA
                if pointInPolygon(e, n, poly: utmPoly) {
                    let g = ProjectionMath.utmToWgs84(easting: e, northing: n, zone: zn, isSouthern: south)
                    let lbl = String(format: "%@R%02d-%02d", prefix.isEmpty ? "BH-" : prefix, row, col)
                    results.append((lbl, GeoPoint(latitude: g.latitude, longitude: g.longitude), e, n))
                }
                u += sStep
            }
            v += bStep
        }
        return results
    }

    static func pointInPolygon(_ x: Double, _ y: Double, poly: [(Double, Double)]) -> Bool {
        var inside = false
        var j = poly.count - 1
        for i in 0..<poly.count {
            let xi = poly[i].0, yi = poly[i].1
            let xj = poly[j].0, yj = poly[j].1
            if ((yi > y) != (yj > y)) && (x < (xj - xi) * (y - yi) / ((yj - yi) == 0 ? 1e-12 : (yj - yi)) + xi) {
                inside.toggle()
            }
            j = i
        }
        return inside
    }
}

// MARK: - 2. Haul Road Grade Checker & Fleet Cycle Time Simulator

struct HaulRoadSegmentReport: Identifiable {
    let id = UUID()
    let index: Int
    let startDistM: Double
    let endDistM: Double
    let lengthM: Double
    let startRL: Double
    let endRL: Double
    let gradePct: Double
    let severity: String // "AMAN", "WASPADA", "CURAM"
    let startGeo: GeoPoint
    let endGeo: GeoPoint
}

struct FleetCycleResult {
    let flatDistM: Double
    let slopeDistM: Double
    let avgGradePct: Double
    let maxGradePct: Double
    let haulMinutes: Double
    let returnMinutes: Double
    let cycleMinutes: Double
    let tripsPerHour: Double
    let prodBcmPerHourPerTruck: Double
    let recommendedTrucksPerExca: Int
}

enum HaulRoadAndFleetEngine {
    static func analyzeRoad(
        coords: [GeoPoint],
        segmentStepM: Double = 25.0,
        elevLookup: ((GeoPoint) -> Double?)? = nil
    ) -> [HaulRoadSegmentReport] {
        guard coords.count >= 2 else { return [] }
        let step = max(5.0, segmentStepM)
        var sampled: [(GeoPoint, Double)] = [] // point + cumulative dist
        var cum = 0.0
        sampled.append((coords[0], 0.0))

        for i in 1..<coords.count {
            let a = coords[i - 1], b = coords[i]
            let segLen = GeoMath.distanceMeters(a, b)
            guard segLen > 0.1 else { continue }
            let subSteps = max(1, Int(ceil(segLen / step)))
            for s in 1...subSteps {
                let t = Double(s) / Double(subSteps)
                let lat = a.latitude + t * (b.latitude - a.latitude)
                let lon = a.longitude + t * (b.longitude - a.longitude)
                let alt: Double?
                if let za = a.altitude, let zb = b.altitude { alt = za + t * (zb - za) }
                else { alt = elevLookup?(GeoPoint(latitude: lat, longitude: lon)) }
                cum += segLen / Double(subSteps)
                sampled.append((GeoPoint(latitude: lat, longitude: lon, altitude: alt), cum))
            }
        }

        var reports: [HaulRoadSegmentReport] = []
        for i in 1..<sampled.count {
            let (p0, d0) = sampled[i - 1]
            let (p1, d1) = sampled[i]
            let len = max(0.1, d1 - d0)
            let z0 = p0.altitude ?? elevLookup?(p0) ?? 0.0
            let z1 = p1.altitude ?? elevLookup?(p1) ?? z0
            let grade = (abs(z1 - z0) / len) * 100.0
            let sev = grade > 10.0 ? "CURAM" : (grade >= 8.0 ? "WASPADA" : "AMAN")
            reports.append(HaulRoadSegmentReport(
                index: i, startDistM: d0, endDistM: d1, lengthM: len,
                startRL: z0, endRL: z1, gradePct: grade, severity: sev,
                startGeo: p0, endGeo: p1
            ))
        }
        return reports
    }

    static func buildGradedKmlLayer(name: String, segments: [HaulRoadSegmentReport]) -> KmlDocument {
        let feats = segments.map { seg -> KmlFeature in
            let argb: UInt32 = seg.severity == "CURAM" ? 0xFFEF4444 : (seg.severity == "WASPADA" ? 0xFFF59E0B : 0xFF22C55E)
            return KmlFeature(
                name: String(format: "Seg #%d • %.1f%% (%@)", seg.index, seg.gradePct, seg.severity),
                description: String(format: "STA %.0f–%.0fm • RL %.1f→%.1fm • Grade %.1f%%", seg.startDistM, seg.endDistM, seg.startRL, seg.endRL, seg.gradePct),
                folderPath: "Haul Grade",
                style: KmlStyle(lineColorArgb: argb, lineWidth: 4.5, polyColorArgb: 0x00000000, polyFill: false, polyOutline: false, iconColorArgb: argb),
                attributes: ["Grade_Pct": String(format: "%.2f", seg.gradePct), "Status": seg.severity],
                geometries: [.lineString([seg.startGeo, seg.endGeo])]
            )
        }
        return KmlDocument(name: name, features: feats)
    }

    static func simulateFleet(
        segments: [HaulRoadSegmentReport],
        loadedSpeedKmh: Double,
        emptySpeedKmh: Double,
        loadDumpWaitMin: Double,
        truckCapacityBcm: Double,
        excaTargetBcmPerHr: Double
    ) -> FleetCycleResult {
        let flatM = segments.reduce(0.0) { $0 + $1.lengthM }
        let slopeM = segments.reduce(0.0) { $0 + hypot($1.lengthM, $1.endRL - $1.startRL) }
        let maxG = segments.map { $0.gradePct }.max() ?? 0
        let avgG = flatM > 0 ? segments.reduce(0.0) { $0 + $1.gradePct * $1.lengthM } / flatM : 0
        // Grade speed penalty for loaded trucks
        let effLoadedKmh = max(6.0, loadedSpeedKmh * max(0.45, 1.0 - max(0.0, avgG - 4.0) * 0.045))
        let effEmptyKmh = max(10.0, emptySpeedKmh)
        let haulMin = (slopeM / 1000.0) / effLoadedKmh * 60.0
        let retMin = (slopeM / 1000.0) / effEmptyKmh * 60.0
        let cycle = haulMin + retMin + max(1.0, loadDumpWaitMin)
        let tripsHr = cycle > 0 ? (60.0 / cycle) : 0
        let prodTruck = tripsHr * max(1.0, truckCapacityBcm)
        let trucksNeeded = prodTruck > 0 ? max(1, Int(ceil(excaTargetBcmPerHr / prodTruck))) : 1
        return FleetCycleResult(
            flatDistM: flatM, slopeDistM: slopeM, avgGradePct: avgG, maxGradePct: maxG,
            haulMinutes: haulMin, returnMinutes: retMin, cycleMinutes: cycle,
            tripsPerHour: tripsHr, prodBcmPerHourPerTruck: prodTruck,
            recommendedTrucksPerExca: trucksNeeded
        )
    }
}

// MARK: - 3. Ore Block Grade Summary (Feature 4)

struct OreBlockGradeReport {
    let blockTitle: String
    let areaM2: Double
    let sampleCount: Int
    let meanAssay: Double?
    let minAssay: Double?
    let maxAssay: Double?
    let sap1Count: Int
    let sap2Count: Int
    let sap3Count: Int
    let lowGradeCount: Int
    let volumeBcm: Double
    let tonnageMt: Double
}

enum OreBlockSummaryEngine {
    static func analyzeBlock(
        feature: DigitizedFeature,
        placemarks: [UserPlacemark],
        thicknessM: Double,
        sg: Double
    ) -> OreBlockGradeReport {
        let polyXY = feature.coordinates.map { ($0.longitude, $0.latitude) }
        let inside = placemarks.filter { GridBlastPatternEngine.pointInPolygon($0.longitude, $0.latitude, poly: polyXY) }
        var assays: [Double] = []
        var s1 = 0, s2 = 0, s3 = 0, lg = 0
        for pm in inside {
            let g = pm.oreGrade.lowercased()
            if g.contains("sap 1") { s1 += 1 }
            else if g.contains("sap 2") { s2 += 1 }
            else if g.contains("sap 3") { s3 += 1 }
            else if g.contains("low") { lg += 1 }
            if let num = extractFirstNumber(pm.assayValue) { assays.append(num) }
        }
        let area = feature.areaSquareMeters
        let vol = area * max(0, thicknessM)
        let tons = vol * max(0, sg)
        return OreBlockGradeReport(
            blockTitle: feature.title,
            areaM2: area,
            sampleCount: inside.count,
            meanAssay: assays.isEmpty ? nil : (assays.reduce(0, +) / Double(assays.count)),
            minAssay: assays.min(),
            maxAssay: assays.max(),
            sap1Count: s1, sap2Count: s2, sap3Count: s3, lowGradeCount: lg,
            volumeBcm: vol, tonnageMt: tons
        )
    }

    private static func extractFirstNumber(_ s: String) -> Double? {
        let cleaned = s.replacingOccurrences(of: ",", with: ".")
        guard let r = cleaned.range(of: #"-?\d+(?:\.\d+)?"#, options: .regularExpression) else { return nil }
        return Double(cleaned[r])
    }
}

// MARK: - 4. CAD Offset Line, Buffer, Pit Bench Shell Projector & Mini CAD Geometry Ops (Features 5, 20, 23)

enum CadMiningGeometryEngine {
    /// Creates a parallel offset polyline (left = +meters, right = -meters) in UTM meters.
    static func offsetPolyline(coords: [GeoPoint], offsetMeters: Double, utmZone: IndonesiaUtmZone) -> [GeoPoint] {
        guard coords.count >= 2 else { return coords }
        let zn = utmZone.zone ?? 51
        let south = utmZone.isSouthern ?? true
        let pts = coords.map {
            let u = ProjectionMath.wgs84ToUtm(latDeg: $0.latitude, lonDeg: $0.longitude, forcedZone: zn, forcedSouthern: south)
            return (u.easting, u.northing, $0.altitude)
        }
        var out: [GeoPoint] = []
        for i in 0..<pts.count {
            let pPrev = pts[max(0, i - 1)]
            let pNext = pts[min(pts.count - 1, i + 1)]
            let dx = pNext.0 - pPrev.0, dy = pNext.1 - pPrev.1
            let len = max(1e-6, hypot(dx, dy))
            let nx = -dy / len, ny = dx / len
            let oe = pts[i].0 + nx * offsetMeters
            let on = pts[i].1 + ny * offsetMeters
            let g = ProjectionMath.utmToWgs84(easting: oe, northing: on, zone: zn, isSouthern: south)
            out.append(GeoPoint(latitude: g.latitude, longitude: g.longitude, altitude: pts[i].2))
        }
        return out
    }

    /// Creates a buffered polygon ring around a point, polyline, or polygon in UTM meters.
    static func bufferGeometry(coords: [GeoPoint], radiusMeters: Double, utmZone: IndonesiaUtmZone) -> [GeoPoint] {
        guard !coords.isEmpty, radiusMeters > 0.05 else { return coords }
        let zn = utmZone.zone ?? 51
        let south = utmZone.isSouthern ?? true
        let utmPts = coords.map {
            let u = ProjectionMath.wgs84ToUtm(latDeg: $0.latitude, lonDeg: $0.longitude, forcedZone: zn, forcedSouthern: south)
            return (u.easting, u.northing)
        }
        if utmPts.count == 1 {
            let c = utmPts[0]
            return (0..<32).map { k in
                let a = Double(k) * 2.0 * .pi / 32.0
                let g = ProjectionMath.utmToWgs84(easting: c.0 + radiusMeters * cos(a), northing: c.1 + radiusMeters * sin(a), zone: zn, isSouthern: south)
                return GeoPoint(latitude: g.latitude, longitude: g.longitude)
            }
        }
        // Generate radial offset cloud around every vertex and compute convex/expanded perimeter
        var ring: [(Double, Double)] = []
        for p in utmPts {
            for k in 0..<12 {
                let a = Double(k) * 2.0 * .pi / 12.0
                ring.append((p.0 + radiusMeters * cos(a), p.1 + radiusMeters * sin(a)))
            }
        }
        let hull = convexHull(ring)
        return hull.map { p in
            let g = ProjectionMath.utmToWgs84(easting: p.0, northing: p.1, zone: zn, isSouthern: south)
            return GeoPoint(latitude: g.latitude, longitude: g.longitude)
        }
    }

    /// Projects a pit bench shell upward (or downward) for N benches, returning 2D KML rings + 3D Mining3DMesh + excavation volume (BCM).
    static func projectPitBenchShell(
        basePolygon: [GeoPoint],
        baseRL: Double,
        benchHeight: Double,
        faceAngleDeg: Double,
        bermWidth: Double,
        benchCount: Int,
        projectUpward: Bool,
        utmZone: IndonesiaUtmZone
    ) -> (document: KmlDocument, mesh3D: Mining3DMesh, estimatedVolumeBcm: Double) {
        let zn = utmZone.zone ?? 51
        let south = utmZone.isSouthern ?? true
        let cleanBase = (basePolygon.count >= 4 && basePolygon.first == basePolygon.last) ? Array(basePolygon.dropLast()) : basePolygon
        let baseUtm = cleanBase.map {
            let u = ProjectionMath.wgs84ToUtm(latDeg: $0.latitude, lonDeg: $0.longitude, forcedZone: zn, forcedSouthern: south)
            return (u.easting, u.northing)
        }
        let cx = baseUtm.reduce(0.0) { $0 + $1.0 } / Double(max(1, baseUtm.count))
        let cy = baseUtm.reduce(0.0) { $0 + $1.1 } / Double(max(1, baseUtm.count))

        func expandRing(_ ring: [(Double, Double)], by deltaM: Double) -> [(Double, Double)] {
            ring.map { p in
                let dx = p.0 - cx, dy = p.1 - cy
                let r = max(1e-3, hypot(dx, dy))
                let nr = max(1.0, r + deltaM)
                return (cx + dx * (nr / r), cy + dy * (nr / r))
            }
        }

        let faceRun = benchHeight / max(0.1, tan(faceAngleDeg * .pi / 180.0))
        let dirSign = projectUpward ? 1.0 : -1.0

        var features: [KmlFeature] = []
        var vertices: [Vec3D] = []
        var triangles: [TriIndex] = []
        var totalVolBcm = 0.0

        var curRing = baseUtm
        var curRL = baseRL
        var prevRingStartIdx = 0

        func addRingVertices(_ ring: [(Double, Double)], rl: Double) -> Int {
            let start = vertices.count
            for p in ring { vertices.append(Vec3D(x: p.0, y: p.1, z: rl)) }
            return start
        }

        func stitchRings(startA: Int, startB: Int, count: Int) {
            for i in 0..<count {
                let next = (i + 1) % count
                triangles.append(TriIndex(a: startA + i, b: startA + next, c: startB + next))
                triangles.append(TriIndex(a: startA + i, b: startB + next, c: startB + i))
            }
        }

        prevRingStartIdx = addRingVertices(curRing, rl: curRL)

        for b in 1...max(1, min(15, benchCount)) {
            let areaBottom = polygonAreaUtm(curRing)
            let faceRing = expandRing(curRing, by: dirSign * faceRun)
            let nextRL = curRL + dirSign * benchHeight
            let areaTop = polygonAreaUtm(faceRing)
            totalVolBcm += (benchHeight / 3.0) * (areaBottom + areaTop + sqrt(max(0, areaBottom * areaTop)))

            let faceIdx = addRingVertices(faceRing, rl: nextRL)
            stitchRings(startA: prevRingStartIdx, startB: faceIdx, count: curRing.count)

            let faceGeos = faceRing.map { p -> GeoPoint in
                let g = ProjectionMath.utmToWgs84(easting: p.0, northing: p.1, zone: zn, isSouthern: south)
                return GeoPoint(latitude: g.latitude, longitude: g.longitude, altitude: nextRL)
            }
            features.append(KmlFeature(
                name: String(format: "Bench %d %@ (RL %.1f)", b, projectUpward ? "Crest" : "Toe", nextRL),
                description: "Pit Shell • Face \(Int(faceAngleDeg))° • Berm \(bermWidth)m",
                folderPath: "Pit Shell",
                style: KmlStyle(lineColorArgb: 0xFFEF4444, lineWidth: 2.2, polyColorArgb: 0x11EF4444, polyFill: false, polyOutline: true, iconColorArgb: 0xFFEF4444),
                attributes: ["Bench": "\(b)", "RL": String(format: "%.1f", nextRL)],
                geometries: [.polygon(outer: faceGeos + [faceGeos[0]], inner: [])]
            ))

            let bermRing = expandRing(faceRing, by: dirSign * bermWidth)
            let bermIdx = addRingVertices(bermRing, rl: nextRL)
            stitchRings(startA: faceIdx, startB: bermIdx, count: curRing.count)

            let bermGeos = bermRing.map { p -> GeoPoint in
                let g = ProjectionMath.utmToWgs84(easting: p.0, northing: p.1, zone: zn, isSouthern: south)
                return GeoPoint(latitude: g.latitude, longitude: g.longitude, altitude: nextRL)
            }
            features.append(KmlFeature(
                name: String(format: "Bench %d Berm (RL %.1f)", b, nextRL),
                description: "Lebar Berm \(bermWidth) m",
                folderPath: "Pit Shell",
                style: KmlStyle(lineColorArgb: 0xFF38BDF8, lineWidth: 1.6, polyColorArgb: 0x00000000, polyFill: false, polyOutline: true, iconColorArgb: 0xFF38BDF8),
                attributes: ["Bench": "\(b)", "RL": String(format: "%.1f", nextRL)],
                geometries: [.polygon(outer: bermGeos + [bermGeos[0]], inner: [])]
            ))

            curRing = bermRing
            curRL = nextRL
            prevRingStartIdx = bermIdx
        }

        let xs = vertices.map { $0.x }, ys = vertices.map { $0.y }, zs = vertices.map { $0.z }
        let mesh = Mining3DMesh(
            title: "Pit_Shell_\(benchCount)Bench",
            sourceFormat: "PIT_SHELL",
            vertices: vertices,
            triangles: triangles,
            polylines: [],
            minBound: Vec3D(x: xs.min() ?? 0, y: ys.min() ?? 0, z: zs.min() ?? 0),
            maxBound: Vec3D(x: xs.max() ?? 0, y: ys.max() ?? 0, z: zs.max() ?? 0),
            surfaceArea3D: DelaunayTinEngine.computeSurfaceArea(vertices: vertices, triangles: triangles),
            metadata: ["Benches": "\(benchCount)", "Volume_BCM": String(format: "%.1f", totalVolBcm)]
        )
        return (KmlDocument(name: "Pit Shell (\(benchCount) Jenjang)", features: features), mesh, totalVolBcm)
    }

    /// Splits a polygon into 2 halves along its centroid axis (horizontal or vertical) for quick block subdivision.
    static func splitPolygon(_ coords: [GeoPoint], verticalCut: Bool) -> ([GeoPoint], [GeoPoint]) {
        guard coords.count >= 3 else { return (coords, []) }
        let cLat = coords.reduce(0.0) { $0 + $1.latitude } / Double(coords.count)
        let cLon = coords.reduce(0.0) { $0 + $1.longitude } / Double(coords.count)

        func side(_ p: GeoPoint) -> Double {
            verticalCut ? (p.longitude - cLon) : (p.latitude - cLat)
        }
        var left: [GeoPoint] = []
        var right: [GeoPoint] = []
        for i in 0..<coords.count {
            let a = coords[i]
            let b = coords[(i + 1) % coords.count]
            let sa = side(a), sb = side(b)
            if sa <= 0 { left.append(a) }
            if sa >= 0 { right.append(a) }
            if (sa < 0 && sb > 0) || (sa > 0 && sb < 0) {
                let t = abs(sa) / (abs(sa) + abs(sb))
                let mid = GeoPoint(latitude: a.latitude + t * (b.latitude - a.latitude), longitude: a.longitude + t * (b.longitude - a.longitude))
                left.append(mid)
                right.append(mid)
            }
        }
        return (left, right)
    }

    /// Merges 2 polygons into their combined outer boundary (convex union).
    static func mergePolygons(_ a: [GeoPoint], _ b: [GeoPoint]) -> [GeoPoint] {
        let all = (a + b).map { ($0.longitude, $0.latitude) }
        return convexHull(all).map { GeoPoint(latitude: $0.1, longitude: $0.0) }
    }

    /// Douglas-Peucker polyline simplification in degrees/meters.
    static func simplifyPolyline(_ pts: [GeoPoint], toleranceMeters: Double) -> [GeoPoint] {
        guard pts.count > 2 else { return pts }
        let tolDeg = toleranceMeters / 111_320.0
        func perpDist(_ p: GeoPoint, _ a: GeoPoint, _ b: GeoPoint) -> Double {
            let dx = b.longitude - a.longitude, dy = b.latitude - a.latitude
            let len2 = dx * dx + dy * dy
            if len2 < 1e-18 { return hypot(p.longitude - a.longitude, p.latitude - a.latitude) }
            let t = max(0, min(1, ((p.longitude - a.longitude) * dx + (p.latitude - a.latitude) * dy) / len2))
            return hypot(p.longitude - (a.longitude + t * dx), p.latitude - (a.latitude + t * dy))
        }
        func dp(_ slice: [GeoPoint]) -> [GeoPoint] {
            guard slice.count > 2 else { return slice }
            var maxD = 0.0, idx = 0
            for i in 1..<(slice.count - 1) {
                let d = perpDist(slice[i], slice[0], slice[slice.count - 1])
                if d > maxD { maxD = d; idx = i }
            }
            if maxD > tolDeg {
                let l = dp(Array(slice[0...idx]))
                let r = dp(Array(slice[idx..<slice.count]))
                return Array(l.dropLast()) + r
            }
            return [slice[0], slice[slice.count - 1]]
        }
        return dp(pts)
    }

    static func convexHull(_ pts: [(Double, Double)]) -> [(Double, Double)] {
        let sorted = pts.sorted { $0.0 == $1.0 ? $0.1 < $1.1 : $0.0 < $1.0 }
        guard sorted.count >= 3 else { return sorted }
        func cross(_ o: (Double, Double), _ a: (Double, Double), _ b: (Double, Double)) -> Double {
            (a.0 - o.0) * (b.1 - o.1) - (a.1 - o.1) * (b.0 - o.0)
        }
        var lower: [(Double, Double)] = []
        for p in sorted {
            while lower.count >= 2 && cross(lower[lower.count - 2], lower[lower.count - 1], p) <= 0 { lower.removeLast() }
            lower.append(p)
        }
        var upper: [(Double, Double)] = []
        for p in sorted.reversed() {
            while upper.count >= 2 && cross(upper[upper.count - 2], upper[upper.count - 1], p) <= 0 { upper.removeLast() }
            upper.append(p)
        }
        return Array(lower.dropLast()) + Array(upper.dropLast())
    }

    private static func polygonAreaUtm(_ ring: [(Double, Double)]) -> Double {
        guard ring.count >= 3 else { return 0 }
        var s = 0.0
        for i in 0..<ring.count {
            let j = (i + 1) % ring.count
            s += ring[i].0 * ring[j].1 - ring[j].0 * ring[i].1
        }
        return abs(s) * 0.5
    }
}

// MARK: - 5. Digital Borehole Logger, Slope Displacement Tracker, & Brunton Structural Models (Features 18, 19, 22)

struct BoreholeLithologyInterval: Identifiable, Codable {
    var id = UUID().uuidString
    var holeId: String
    var fromDepthM: Double
    var toDepthM: Double
    var lithology: String // Limonite, Saprolite, Bedrock, Coal, Overburden, Topsoil
    var rqdPct: Double
    var recoveryPct: Double
    var assayNiPct: Double
    var notes: String
}

struct StructuralMeasurement: Identifiable, Codable {
    var id = UUID().uuidString
    var label: String
    var strikeDeg: Double
    var dipDeg: Double
    var dipDirectionDeg: Double
    var featureType: String // Bedding, Joint, Fault, Foliation
    var timestamp: Double = Date().timeIntervalSince1970
}

struct SlopePrismEpoch: Identifiable, Codable {
    var id = UUID().uuidString
    var prismName: String
    var dateLabel: String
    var easting: Double
    var northing: Double
    var rl: Double
    var timestamp: Double = Date().timeIntervalSince1970
}

struct SlopeDisplacementAnalysis {
    let prismName: String
    let deltaEMm: Double
    let deltaNMm: Double
    let deltaZMm: Double
    let totalDispMm: Double
    let velocityMmPerDay: Double
    let alertStatus: String // "AMAN", "WASPADA", "EVAKUASI"
}

enum SlopeMonitoringEngine {
    static func analyze(epochs: [SlopePrismEpoch], prismName: String) -> SlopeDisplacementAnalysis? {
        let sorted = epochs.filter { $0.prismName == prismName }.sorted { $0.timestamp < $1.timestamp }
        guard sorted.count >= 2, let first = sorted.first, let last = sorted.last else { return nil }
        let dE = (last.easting - first.easting) * 1000.0
        let dN = (last.northing - first.northing) * 1000.0
        let dZ = (last.rl - first.rl) * 1000.0
        let total = sqrt(dE * dE + dN * dN + dZ * dZ)
        let days = max(0.05, (last.timestamp - first.timestamp) / 86_400.0)
        let vel = total / days
        let status = (vel >= 15.0 || total >= 100.0) ? "EVAKUASI" : ((vel >= 5.0 || total >= 40.0) ? "WASPADA" : "AMAN")
        return SlopeDisplacementAnalysis(
            prismName: prismName,
            deltaEMm: dE, deltaNMm: dN, deltaZMm: dZ,
            totalDispMm: total, velocityMmPerDay: vel, alertStatus: status
        )
    }
}

/// Live CMMotionManager Brunton geological compass reading plane Strike / Dip / Dip Direction.
final class BruntonMotionController: ObservableObject {
    @Published var liveStrikeDeg: Double = 0
    @Published var liveDipDeg: Double = 0
    @Published var liveDipDirectionDeg: Double = 90
    @Published var isActive = false

    private let manager = CMMotionManager()

    func start() {
        guard manager.isDeviceMotionAvailable else { return }
        manager.deviceMotionUpdateInterval = 0.08
        isActive = true
        manager.startDeviceMotionUpdates(using: .xMagneticNorthZVertical, to: .main) { [weak self] motion, _ in
            guard let self, let m = motion else { return }
            let g = m.gravity
            // Dip = angle between device Z normal and vertical
            let dipRad = acos(min(1.0, max(-1.0, abs(g.z))))
            let dipDeg = dipRad * 180.0 / .pi
            // Heading of downward slope (Dip Direction)
            let yawDeg = (m.attitude.yaw * 180.0 / .pi)
            let dipDir = (((-yawDeg + 90.0).truncatingRemainder(dividingBy: 360.0)) + 360.0).truncatingRemainder(dividingBy: 360.0)
            let strike = ((dipDir - 90.0) + 360.0).truncatingRemainder(dividingBy: 360.0)
            self.liveDipDeg = dipDeg
            self.liveDipDirectionDeg = dipDir
            self.liveStrikeDeg = strike
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
        isActive = false
    }
}

// MARK: - 6. Smart Coordinate Paste Parser (Feature 10)

enum SmartCoordinatePasteParser {
    /// Automatically detects Lat/Lon DD, DMS, or Indonesia UTM Easting/Northing from free-form WhatsApp/SMS text.
    static func parse(_ raw: String, defaultZone: IndonesiaUtmZone) -> (geo: GeoPoint, summary: String)? {
        let cleaned = raw.replacingOccurrences(of: ",", with: " ")
        let regex = try? NSRegularExpression(pattern: #"-?\d+(?:\.\d+)?"#)
        let ns = cleaned as NSString
        let matches = regex?.matches(in: cleaned, range: NSRange(location: 0, length: ns.length)) ?? []
        let nums = matches.compactMap { Double(ns.substring(with: $0.range)) }
        guard nums.count >= 2 else { return nil }

        let a = nums[0], b = nums[1]
        let zOpt = nums.count >= 3 ? nums[2] : nil

        // Detect DD Lat/Lon (Indonesia Lat -12..7, Lon 94..142)
        if abs(a) <= 90 && abs(b) <= 180 && (abs(a) < 20 || abs(b) > 90) {
            let (lat, lon) = abs(a) <= 90 && abs(b) > 90 ? (a, b) : (abs(b) <= 90 && abs(a) > 90 ? (b, a) : (a, b))
            return (GeoPoint(latitude: lat, longitude: lon, altitude: zOpt), String(format: "WGS84 %.6f, %.6f", lat, lon))
        }
        // Detect UTM Easting/Northing
        if (100_000.0...900_000.0).contains(a) || (100_000.0...900_000.0).contains(b) {
            let (e, n) = (a > 1_000_000 && b < 1_000_000) ? (b, a) : (a, b)
            // Try to extract zone like "51S" or "50N" from text
            var zn = defaultZone.zone ?? 51
            var south = defaultZone.isSouthern ?? true
            if let zm = raw.range(of: #"\b(4[6-9]|5[0-4])\s*([NSns])\b"#, options: .regularExpression) {
                let token = String(raw[zm]).uppercased().replacingOccurrences(of: " ", with: "")
                if let zNum = Int(token.dropLast()) {
                    zn = zNum
                    south = token.hasSuffix("S")
                }
            }
            let g = ProjectionMath.utmToWgs84(easting: e, northing: n, zone: zn, isSouthern: south)
            return (GeoPoint(latitude: g.latitude, longitude: g.longitude, altitude: zOpt),
                    String(format: "UTM %d%@ E:%.1f N:%.1f", zn, south ? "S" : "N", e, n))
        }
        return nil
    }
}
