import Foundation

// MARK: - 1. Departmental Field Form Templates

enum FieldFormTemplate: String, CaseIterable, Identifiable, Codable {
    case gradeControl = "GRADE_CONTROL"
    case geoteknik = "GEOTEKNIK"
    case safetyHse = "SAFETY_HSE"
    case pitSurvey = "PIT_SURVEY"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .gradeControl: return "Grade Control"
        case .geoteknik: return "Geoteknik"
        case .safetyHse: return "Safety HSE"
        case .pitSurvey: return "Pit Survey"
        }
    }

    var shortLabel: String {
        switch self {
        case .gradeControl: return "Grade"
        case .geoteknik: return "Geoteknik"
        case .safetyHse: return "Safety"
        case .pitSurvey: return "Survey"
        }
    }

    var defaultSymbolId: String {
        switch self {
        case .gradeControl: return "red_pin"
        case .geoteknik: return "yellow_pin"
        case .safetyHse: return "Alert"
        case .pitSurvey: return "blue_pin"
        }
    }

    static func fromId(_ raw: String?) -> FieldFormTemplate {
        guard let raw else { return .gradeControl }
        return allCases.first { $0.rawValue.caseInsensitiveCompare(raw) == .orderedSame } ?? .gradeControl
    }
}

enum FieldTemplateCatalog {
    static let rockTypes = ["Limonit", "Saprolit", "Bedrock / Peridotit", "Overburden", "Batubara", "Clay / Lumpur"]
    static let waterConditions = ["Kering", "Lembab", "Rembesan", "Mengalir / Genangan"]
    static let riskLevels = ["Rendah", "Sedang", "Tinggi", "Kritis"]
    static let hazardCategories = ["Retakan Lereng", "Batu Jatuh", "Jalan Licin / Sempit", "Area Blasting", "Genangan / Lumpur", "Listrik / Kabel", "Lainnya"]
    static let surveyPointTypes = ["Crest", "Toe", "Ramp / Jalan", "Bench RL", "Patok IUP", "Original Ground", "Progress Pit"]
}

// MARK: - 2. Radius Tidak Aman Engine

enum HazardZoneKind: String, CaseIterable, Identifiable, Codable {
    case crackedSlope = "Lereng Retak"
    case blasting = "Zona Blasting"
    case iupBoundary = "Batas Terlarang"

    var id: String { rawValue }
    var label: String { rawValue }
}

struct HazardZone: Identifiable, Equatable, Codable {
    var id: String = UUID().uuidString
    var name: String
    var kind: HazardZoneKind = .crackedSlope
    var isEnabled: Bool = true
    var center: GeoPoint? = nil
    var radiusMeters: Double = 300.0
    var sourceLayerId: String? = nil
    var bufferWarningMeters: Double = 25.0
}

struct GeofenceAlertState: Equatable {
    let zoneId: String
    let zoneName: String
    let kind: HazardZoneKind
    let isInside: Bool
    let distanceToEdgeMeters: Double
}

enum GeofenceHazardEngine {
    static func evaluate(
        userGeo: GeoPoint,
        zones: [HazardZone],
        layers: [KmlLayerRecord]
    ) -> GeofenceAlertState? {
        var worst: GeofenceAlertState? = nil
        let layerMap = Dictionary(uniqueKeysWithValues: layers.map { ($0.id, $0) })

        for z in zones where z.isEnabled {
            if let center = z.center {
                let dCenter = GeoMath.distanceMeters(userGeo, center)
                let edgeDist = dCenter - z.radiusMeters
                let inside = edgeDist <= 0
                if inside || edgeDist <= z.bufferWarningMeters {
                    let cand = GeofenceAlertState(
                        zoneId: z.id,
                        zoneName: z.name,
                        kind: z.kind,
                        isInside: inside,
                        distanceToEdgeMeters: inside ? 0 : edgeDist
                    )
                    worst = pickMoreUrgent(worst, cand)
                }
            } else if let lid = z.sourceLayerId, let doc = layerMap[lid]?.document {
                var insideAny = false
                var minDist = Double.greatestFiniteMagnitude
                for f in doc.features {
                    for g in f.geometries {
                        switch g {
                        case .polygon(let outer, _):
                            if pointInPolygon(userGeo, outer) {
                                insideAny = true
                                minDist = 0
                            } else {
                                minDist = min(minDist, distanceToRingMeters(userGeo, outer))
                            }
                        case .lineString(let pts):
                            minDist = min(minDist, distanceToRingMeters(userGeo, pts))
                        case .point:
                            break
                        }
                    }
                }
                if insideAny || minDist <= z.bufferWarningMeters {
                    let cand = GeofenceAlertState(
                        zoneId: z.id,
                        zoneName: z.name,
                        kind: z.kind,
                        isInside: insideAny,
                        distanceToEdgeMeters: insideAny ? 0 : minDist
                    )
                    worst = pickMoreUrgent(worst, cand)
                }
            }
        }
        return worst
    }

    private static func pickMoreUrgent(_ a: GeofenceAlertState?, _ b: GeofenceAlertState) -> GeofenceAlertState {
        guard let a else { return b }
        if a.isInside && !b.isInside { return a }
        if b.isInside && !a.isInside { return b }
        return b.distanceToEdgeMeters < a.distanceToEdgeMeters ? b : a
    }

    static func pointInPolygon(_ pt: GeoPoint, _ ring: [GeoPoint]) -> Bool {
        guard ring.count >= 3 else { return false }
        var inside = false
        var j = ring.count - 1
        for i in 0..<ring.count {
            let xi = ring[i].longitude, yi = ring[i].latitude
            let xj = ring[j].longitude, yj = ring[j].latitude
            let denom = abs(yj - yi) > 1e-12 ? (yj - yi) : 1e-12
            if ((yi > pt.latitude) != (yj > pt.latitude)) &&
                (pt.longitude < (xj - xi) * (pt.latitude - yi) / denom + xi) {
                inside.toggle()
            }
            j = i
        }
        return inside
    }

    private static func distanceToRingMeters(_ pt: GeoPoint, _ ring: [GeoPoint]) -> Double {
        guard !ring.isEmpty else { return .greatestFiniteMagnitude }
        var minD = Double.greatestFiniteMagnitude
        let cosLat = max(0.1, cos(pt.latitude * .pi / 180.0))
        let mLat = 111320.0
        let mLon = 111320.0 * cosLat
        for i in 0..<ring.count {
            let a = ring[i]
            let b = ring[(i + 1) % ring.count]
            let ax = (a.longitude - pt.longitude) * mLon
            let ay = (a.latitude - pt.latitude) * mLat
            let bx = (b.longitude - pt.longitude) * mLon
            let by = (b.latitude - pt.latitude) * mLat
            let dx = bx - ax, dy = by - ay
            let len2 = dx * dx + dy * dy
            let t = len2 > 1e-9 ? min(1.0, max(0.0, -(ax * dx + ay * dy) / len2)) : 0.0
            let px = ax + t * dx, py = ay + t * dy
            minD = min(minD, hypot(px, py))
        }
        return minD
    }
}
