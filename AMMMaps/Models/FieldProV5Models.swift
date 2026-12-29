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
        case .gradeControl: return "Grade Control (Ore)"
        case .geoteknik: return "Geoteknik & Lereng"
        case .safetyHse: return "Safety / HSE Hazard"
        case .pitSurvey: return "Pit Survey & Patok"
        }
    }

    var shortLabel: String {
        switch self {
        case .gradeControl: return "Grade"
        case .geoteknik: return "Geoteknik"
        case .safetyHse: return "Safety HSE"
        case .pitSurvey: return "Pit Survey"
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

// MARK: - 2. Track Recording & Elevation Profile

struct TrackPoint: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    let latitude: Double
    let longitude: Double
    let altitude: Double?
    let accuracyMeters: Double?
    let speedMps: Double?
    let timestamp: Date
}

struct TrackSession: Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String = {
        let df = DateFormatter()
        df.dateFormat = "ddMM_HHmm"
        return "Track_\(df.string(from: Date()))"
    }()
    var isRecording: Bool = false
    var isPaused: Bool = false
    var autoPauseEnabled: Bool = true
    var isAutoPausedNow: Bool = false
    var startedAt: Date = Date()
    var points: [TrackPoint] = []

    var totalDistanceMeters: Double {
        guard points.count >= 2 else { return 0 }
        var total = 0.0
        for i in 1..<points.count {
            total += GeoMath.distanceMeters(
                GeoPoint(latitude: points[i - 1].latitude, longitude: points[i - 1].longitude),
                GeoPoint(latitude: points[i].latitude, longitude: points[i].longitude)
            )
        }
        return total
    }

    var elevationGainMeters: Double {
        var gain = 0.0
        var prev: Double? = nil
        for p in points {
            guard let a = p.altitude else { continue }
            if let pr = prev, a - pr > 0.6 { gain += (a - pr) }
            prev = a
        }
        return gain
    }

    var elevationLossMeters: Double {
        var loss = 0.0
        var prev: Double? = nil
        for p in points {
            guard let a = p.altitude else { continue }
            if let pr = prev, pr - a > 0.6 { loss += (pr - a) }
            prev = a
        }
        return loss
    }

    var minElevation: Double? { points.compactMap(\.altitude).min() }
    var maxElevation: Double? { points.compactMap(\.altitude).max() }
}

enum TrackExporter {
    static func exportGpx(session: TrackSession, to url: URL) throws {
        let iso = ISO8601DateFormatter()
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        xml += "<gpx version=\"1.1\" creator=\"AMM Maps v5.0.0 - PT Antareja Mahada Makmur\" xmlns=\"http://www.topografix.com/GPX/1/1\">\n"
        xml += "  <metadata><name>\(escapeXml(session.name))</name><time>\(iso.string(from: session.startedAt))</time></metadata>\n"
        xml += "  <trk>\n    <name>\(escapeXml(session.name))</name>\n    <trkseg>\n"
        for p in session.points {
            xml += String(format: "      <trkpt lat=\"%.7f\" lon=\"%.7f\">", p.latitude, p.longitude)
            if let a = p.altitude { xml += String(format: "<ele>%.2f</ele>", a) }
            xml += "<time>\(iso.string(from: p.timestamp))</time></trkpt>\n"
        }
        xml += "    </trkseg>\n  </trk>\n</gpx>\n"
        try xml.write(to: url, atomically: true, encoding: .utf8)
    }

    static func exportKml(session: TrackSession, to url: URL) throws {
        var xml = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n"
        xml += "<kml xmlns=\"http://www.opengis.net/kml/2.2\"><Document>\n"
        xml += "  <name>\(escapeXml(session.name))</name>\n"
        xml += "  <Style id=\"ammTrack\"><LineStyle><color>ff16a34a</color><width>4</width></LineStyle></Style>\n"
        xml += "  <Placemark><name>\(escapeXml(session.name))</name><styleUrl>#ammTrack</styleUrl>\n"
        xml += "    <LineString><tessellate>1</tessellate><coordinates>\n"
        for p in session.points {
            xml += String(format: "      %.7f,%.7f,%.2f\n", p.longitude, p.latitude, p.altitude ?? 0.0)
        }
        xml += "    </coordinates></LineString></Placemark>\n</Document></kml>\n"
        try xml.write(to: url, atomically: true, encoding: .utf8)
    }

    private static func escapeXml(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: - 3. Geofencing & Blasting / Hazard Zone Engine

enum HazardZoneKind: String, CaseIterable, Identifiable, Codable {
    case blasting = "Radius Blasting"
    case iupBoundary = "Batas IUP / Terlarang"
    case criticalSlope = "Lereng Kritis / Longsor"

    var id: String { rawValue }
    var label: String { rawValue }
}

struct HazardZone: Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var kind: HazardZoneKind = .blasting
    var isEnabled: Bool = true
    var center: GeoPoint? = nil
    var radiusMeters: Double = 300.0
    var sourceLayerId: String? = nil
    var bufferWarningMeters: Double = 35.0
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

struct OfflineCacheProgress: Equatable {
    var isRunning: Bool = false
    var done: Int = 0
    var total: Int = 0
}
