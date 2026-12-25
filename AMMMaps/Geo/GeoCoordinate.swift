import Foundation

struct GeoPoint: Codable, Equatable, Hashable {
    var latitude: Double
    var longitude: Double
    var altitude: Double? = nil
}

struct PagePoint: Codable, Equatable, Hashable {
    var x: Double
    var y: Double
}

struct NormalizedRect: Codable, Equatable {
    var left: Double
    var top: Double
    var right: Double
    var bottom: Double

    func contains(_ p: PagePoint, margin: Double = 0.02) -> Bool {
        p.x >= (left - margin) && p.x <= (right + margin) &&
        p.y >= (top - margin) && p.y <= (bottom + margin)
    }

    var width: Double { abs(right - left) }
    var height: Double { abs(bottom - top) }
    var area: Double { width * height }
}

enum CoordFormat: String, CaseIterable, Codable {
    case utm = "UTM"
    case decimal = "DD"
    case dms = "DMS"

    var label: String {
        switch self {
        case .utm: return "WGS 84 / UTM"
        case .decimal: return "DD (Desimal)"
        case .dms: return "DMS (Derajat)"
        }
    }

    var next: CoordFormat {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }
}

struct IndonesiaUtmZone: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let zone: Int?
    let isSouthern: Bool?
    let epsg: Int?
    let label: String
    let regionHint: String

    var shortCode: String {
        guard let zone, let isSouthern else { return "Auto" }
        return "\(zone)\(isSouthern ? "S" : "N")"
    }
}

enum IndonesiaUtmCatalog {
    static let auto = IndonesiaUtmZone(
        id: "AUTO",
        zone: nil,
        isSouthern: nil,
        epsg: nil,
        label: "Otomatis (Sesuai Lokasi)",
        regionHint: "Deteksi otomatis zona 46N–54S"
    )

    static let allZones: [IndonesiaUtmZone] = [
        auto,
        IndonesiaUtmZone(id: "46N", zone: 46, isSouthern: false, epsg: 32646, label: "WGS 1984 / UTM Zone 46N", regionHint: "Aceh, Sabang (EPSG:32646)"),
        IndonesiaUtmZone(id: "46S", zone: 46, isSouthern: true, epsg: 32746, label: "WGS 1984 / UTM Zone 46S", regionHint: "Mentawai Barat (EPSG:32746)"),
        IndonesiaUtmZone(id: "47N", zone: 47, isSouthern: false, epsg: 32647, label: "WGS 1984 / UTM Zone 47N", regionHint: "Sumut, Riau Utara, Aceh Timur (EPSG:32647)"),
        IndonesiaUtmZone(id: "47S", zone: 47, isSouthern: true, epsg: 32747, label: "WGS 1984 / UTM Zone 47S", regionHint: "Sumbar, Riau Selatan, Jambi, Bengkulu (EPSG:32747)"),
        IndonesiaUtmZone(id: "48N", zone: 48, isSouthern: false, epsg: 32648, label: "WGS 1984 / UTM Zone 48N", regionHint: "Kepri, Natuna, Kalbar Utara (EPSG:32648)"),
        IndonesiaUtmZone(id: "48S", zone: 48, isSouthern: true, epsg: 32748, label: "WGS 1984 / UTM Zone 48S", regionHint: "Sumsel, Lampung, Babel, Banten, Jakarta, Jabar (EPSG:32748)"),
        IndonesiaUtmZone(id: "49N", zone: 49, isSouthern: false, epsg: 32649, label: "WGS 1984 / UTM Zone 49N", regionHint: "Kalbar Timur, Kaltara Barat (EPSG:32649)"),
        IndonesiaUtmZone(id: "49S", zone: 49, isSouthern: true, epsg: 32749, label: "WGS 1984 / UTM Zone 49S", regionHint: "Jateng, DIY, Jatim, Kalteng, Kalsel (EPSG:32749)"),
        IndonesiaUtmZone(id: "50N", zone: 50, isSouthern: false, epsg: 32650, label: "WGS 1984 / UTM Zone 50N", regionHint: "Kaltara, Kaltim Utara, Berau (EPSG:32650)"),
        IndonesiaUtmZone(id: "50S", zone: 50, isSouthern: true, epsg: 32750, label: "WGS 1984 / UTM Zone 50S", regionHint: "Kaltim, Kalsel Timur, Bali, NTB, Sulsel Barat (EPSG:32750)"),
        IndonesiaUtmZone(id: "51N", zone: 51, isSouthern: false, epsg: 32651, label: "WGS 1984 / UTM Zone 51N", regionHint: "Sulut Barat, Gorontalo, Sulteng Utara (EPSG:32651)"),
        IndonesiaUtmZone(id: "51S", zone: 51, isSouthern: true, epsg: 32751, label: "WGS 1984 / UTM Zone 51S", regionHint: "Morowali, Bahodopi, Sulteng, Sultra, Sulsel, NTT (EPSG:32751)"),
        IndonesiaUtmZone(id: "52N", zone: 52, isSouthern: false, epsg: 32652, label: "WGS 1984 / UTM Zone 52N", regionHint: "Sulut, Halmahera, Maluku Utara (EPSG:32652)"),
        IndonesiaUtmZone(id: "52S", zone: 52, isSouthern: true, epsg: 32752, label: "WGS 1984 / UTM Zone 52S", regionHint: "Maluku, Halmahera Selatan, NTT Timur (EPSG:32752)"),
        IndonesiaUtmZone(id: "53N", zone: 53, isSouthern: false, epsg: 32653, label: "WGS 1984 / UTM Zone 53N", regionHint: "Raja Ampat Utara, Papua Barat Daya (EPSG:32653)"),
        IndonesiaUtmZone(id: "53S", zone: 53, isSouthern: true, epsg: 32753, label: "WGS 1984 / UTM Zone 53S", regionHint: "Papua Barat, Sorong, Manokwari, Maluku Timur (EPSG:32753)"),
        IndonesiaUtmZone(id: "54N", zone: 54, isSouthern: false, epsg: 32654, label: "WGS 1984 / UTM Zone 54N", regionHint: "Biak / Papua Utara (EPSG:32654)"),
        IndonesiaUtmZone(id: "54S", zone: 54, isSouthern: true, epsg: 32754, label: "WGS 1984 / UTM Zone 54S", regionHint: "Papua, Jayapura, Mimika, Merauke (EPSG:32754)")
    ]

    static let concreteZones: [IndonesiaUtmZone] = allZones.filter { $0.zone != nil }

    static func byId(_ id: String?) -> IndonesiaUtmZone {
        guard let raw = id?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return auto
        }
        return allZones.first { $0.id.caseInsensitiveCompare(raw) == .orderedSame } ?? auto
    }

    static func fromZoneAndHemisphere(zone: Int?, isSouthern: Bool?) -> IndonesiaUtmZone {
        guard let zone, let isSouthern else { return auto }
        return byId("\(zone)\(isSouthern ? "S" : "N")")
    }
}

struct UtmCoordinate: Equatable {
    let zone: Int
    let isSouthern: Bool
    let easting: Double
    let northing: Double
}

enum ProjectionMath {
    private static let a: Double = 6378137.0
    private static let f: Double = 1.0 / 298.257223563
    private static let k0: Double = 0.9996
    private static let e2: Double = 2.0 * f - f * f
    private static let ep2: Double = e2 / (1.0 - e2)

    static func wgs84ToUtm(
        latDeg: Double,
        lonDeg: Double,
        forcedZone: Int? = nil,
        forcedSouthern: Bool? = nil
    ) -> UtmCoordinate {
        let clampedLat = min(max(latDeg, -80.0), 84.0)
        let zone = forcedZone ?? (Int(floor((lonDeg + 180.0) / 6.0)) + 1)
        let clampedZone = min(max(zone, 1), 60)
        let isSouthern = forcedSouthern ?? (clampedLat < 0.0)

        let lat = clampedLat * .pi / 180.0
        let lon = lonDeg * .pi / 180.0
        let lonOrigin = Double((clampedZone - 1) * 6 - 180 + 3) * .pi / 180.0

        let sinLat = sin(lat)
        let cosLat = cos(lat)
        let tanLat = tan(lat)

        let n = a / sqrt(1.0 - e2 * sinLat * sinLat)
        let t = tanLat * tanLat
        let c = ep2 * cosLat * cosLat
        let aTerm = cosLat * (lon - lonOrigin)

        let e4 = e2 * e2
        let e6 = e4 * e2
        let m = a * (
            (1.0 - e2 / 4.0 - 3.0 * e4 / 64.0 - 5.0 * e6 / 256.0) * lat
            - (3.0 * e2 / 8.0 + 3.0 * e4 / 32.0 + 45.0 * e6 / 1024.0) * sin(2.0 * lat)
            + (15.0 * e4 / 256.0 + 45.0 * e6 / 1024.0) * sin(4.0 * lat)
            - (35.0 * e6 / 3072.0) * sin(6.0 * lat)
        )

        let easting = k0 * n * (
            aTerm
            + (1.0 - t + c) * pow(aTerm, 3) / 6.0
            + (5.0 - 18.0 * t + t * t + 72.0 * c - 58.0 * ep2) * pow(aTerm, 5) / 120.0
        ) + 500000.0

        var northing = k0 * (
            m + n * tanLat * (
                aTerm * aTerm / 2.0
                + (5.0 - t + 9.0 * c + 4.0 * c * c) * pow(aTerm, 4) / 24.0
                + (61.0 - 58.0 * t + t * t + 600.0 * c - 330.0 * ep2) * pow(aTerm, 6) / 720.0
            )
        )
        if isSouthern { northing += 10000000.0 }

        return UtmCoordinate(zone: clampedZone, isSouthern: isSouthern, easting: easting, northing: northing)
    }

    static func utmToWgs84(easting: Double, northing: Double, zone: Int, isSouthern: Bool) -> GeoPoint {
        let x = easting - 500000.0
        let y = isSouthern ? (northing - 10000000.0) : northing

        let e1 = (1.0 - sqrt(1.0 - e2)) / (1.0 + sqrt(1.0 - e2))
        let e4 = e2 * e2
        let e6 = e4 * e2

        let m = y / k0
        let mu = m / (a * (1.0 - e2 / 4.0 - 3.0 * e4 / 64.0 - 5.0 * e6 / 256.0))

        let phi1 = mu
            + (3.0 * e1 / 2.0 - 27.0 * pow(e1, 3) / 32.0) * sin(2.0 * mu)
            + (21.0 * e1 * e1 / 16.0 - 55.0 * pow(e1, 4) / 32.0) * sin(4.0 * mu)
            + (151.0 * pow(e1, 3) / 96.0) * sin(6.0 * mu)
            + (1097.0 * pow(e1, 4) / 512.0) * sin(8.0 * mu)

        let sinPhi1 = sin(phi1)
        let cosPhi1 = cos(phi1)
        let tanPhi1 = tan(phi1)

        let n1 = a / sqrt(1.0 - e2 * sinPhi1 * sinPhi1)
        let t1 = tanPhi1 * tanPhi1
        let c1 = ep2 * cosPhi1 * cosPhi1
        let r1 = a * (1.0 - e2) / pow(1.0 - e2 * sinPhi1 * sinPhi1, 1.5)
        let d = x / (n1 * k0)

        let latRad = phi1 - (n1 * tanPhi1 / r1) * (
            d * d / 2.0
            - (5.0 + 3.0 * t1 + 10.0 * c1 - 4.0 * c1 * c1 - 9.0 * ep2) * pow(d, 4) / 24.0
            + (61.0 + 90.0 * t1 + 298.0 * c1 + 45.0 * t1 * t1 - 252.0 * ep2 - 3.0 * c1 * c1) * pow(d, 6) / 720.0
        )

        let lonOriginDeg = Double((zone - 1) * 6 - 180 + 3)
        let lonRad = (
            d
            - (1.0 + 2.0 * t1 + c1) * pow(d, 3) / 6.0
            + (5.0 - 2.0 * c1 + 28.0 * t1 - 3.0 * c1 * c1 + 8.0 * ep2 + 24.0 * t1 * t1) * pow(d, 5) / 120.0
        ) / cosPhi1

        return GeoPoint(
            latitude: latRad * 180.0 / .pi,
            longitude: lonOriginDeg + lonRad * 180.0 / .pi
        )
    }

    static func webMercatorToWgs84(x: Double, y: Double) -> GeoPoint {
        let lon = (x / 20037508.34) * 180.0
        var lat = (y / 20037508.34) * 180.0
        lat = 180.0 / .pi * (2.0 * atan(exp(lat * .pi / 180.0)) - .pi / 2.0)
        return GeoPoint(latitude: lat, longitude: lon)
    }

    // Slippy OSM Web Mercator helpers
    static let tileSize: Double = 256.0

    static func latLonToWorldPixel(lat: Double, lon: Double, zoom: Double) -> (Double, Double) {
        let clampedLat = min(max(lat, -85.05112878), 85.05112878)
        let scale = tileSize * pow(2.0, zoom)
        let x = (lon + 180.0) / 360.0 * scale
        let sinLat = sin(clampedLat * .pi / 180.0)
        let y = (0.5 - log((1.0 + sinLat) / (1.0 - sinLat)) / (4.0 * .pi)) * scale
        return (x, y)
    }

    static func worldPixelToLatLon(worldX: Double, worldY: Double, zoom: Double) -> GeoPoint {
        let scale = tileSize * pow(2.0, zoom)
        let lon = (worldX / scale) * 360.0 - 180.0
        let n = .pi - 2.0 * .pi * (worldY / scale)
        let lat = 180.0 / .pi * atan(0.5 * (exp(n) - exp(-n)))
        return GeoPoint(latitude: min(max(lat, -85.05112878), 85.05112878), longitude: lon)
    }

    static func metersPerPixel(lat: Double, zoom: Double) -> Double {
        let cosLat = max(cos(lat * .pi / 180.0), 0.01)
        return 156543.03392 * cosLat / pow(2.0, zoom)
    }
}

enum GeoMath {
    private static let earthRadiusM = 6371008.8

    static func distanceMeters(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let lat1 = a.latitude * .pi / 180.0
        let lat2 = b.latitude * .pi / 180.0
        let dLat = (b.latitude - a.latitude) * .pi / 180.0
        let dLon = (b.longitude - a.longitude) * .pi / 180.0
        let sLat = sin(dLat / 2.0)
        let sLon = sin(dLon / 2.0)
        let h = sLat * sLat + cos(lat1) * cos(lat2) * sLon * sLon
        let c = 2.0 * atan2(sqrt(h), sqrt(max(1.0 - h, 0.0)))
        return earthRadiusM * c
    }

    static func bearingDegrees(_ a: GeoPoint, _ b: GeoPoint) -> Double {
        let lat1 = a.latitude * .pi / 180.0
        let lat2 = b.latitude * .pi / 180.0
        let dLon = (b.longitude - a.longitude) * .pi / 180.0
        let y = sin(dLon) * cos(lat2)
        let x = cos(lat1) * sin(lat2) - sin(lat1) * cos(lat2) * cos(dLon)
        return (atan2(y, x) * 180.0 / .pi + 360.0).truncatingRemainder(dividingBy: 360.0)
    }

    static func cardinalDirection(_ bearingDeg: Double) -> String {
        let dirs = ["U", "TL", "T", "TG", "S", "BD", "B", "BL"]
        let idx = Int(((bearingDeg + 22.5).truncatingRemainder(dividingBy: 360.0)) / 45.0) & 7
        return dirs[idx]
    }

    static func formatDistance(_ meters: Double) -> String {
        if meters < 1000.0 {
            return String(format: "%.1f m", meters)
        } else if meters < 10000.0 {
            return String(format: "%.2f km", meters / 1000.0)
        } else {
            return String(format: "%.1f km", meters / 1000.0)
        }
    }

    static func formatCoordinate(
        _ point: GeoPoint,
        format: CoordFormat,
        utmZonePref: IndonesiaUtmZone = IndonesiaUtmCatalog.auto
    ) -> String {
        switch format {
        case .decimal:
            return String(format: "%.6f, %.6f", point.latitude, point.longitude)
        case .dms:
            return "\(toDms(point.latitude, isLat: true))  \(toDms(point.longitude, isLat: false))"
        case .utm:
            let utm = ProjectionMath.wgs84ToUtm(
                latDeg: point.latitude,
                lonDeg: point.longitude,
                forcedZone: utmZonePref.zone,
                forcedSouthern: utmZonePref.isSouthern
            )
            let hemi = utm.isSouthern ? "S" : "N"
            return String(format: "UTM %d%@  %.1fE  %.1fN", utm.zone, hemi, utm.easting, utm.northing)
        }
    }

    static func toDms(_ value: Double, isLat: Bool) -> String {
        let hemi = isLat ? (value >= 0 ? "N" : "S") : (value >= 0 ? "E" : "W")
        let absVal = abs(value)
        let deg = Int(floor(absVal))
        let minFull = (absVal - Double(deg)) * 60.0
        let minVal = Int(floor(minFull))
        let sec = (minFull - Double(minVal)) * 60.0
        return String(format: "%d°%02d'%04.1f\"%@", deg, minVal, sec, hemi)
    }
}

struct StakeoutTarget: Equatable, Codable {
    var label: String
    var geoPoint: GeoPoint
    var inputSummary: String = ""
    var utmZone: IndonesiaUtmZone = IndonesiaUtmCatalog.auto
}

enum StakeoutCoordinateParser {
    static func parseUtm(
        eastingText: String,
        northingText: String,
        zone: IndonesiaUtmZone,
        elevationText: String = ""
    ) -> GeoPoint? {
        guard let e = parseDouble(eastingText),
              let n = parseDouble(northingText),
              let z = zone.zone,
              let s = zone.isSouthern else { return nil }
        guard (100_000.0...900_000.0).contains(e), (0.0...10_000_000.0).contains(n) else { return nil }
        let g = ProjectionMath.utmToWgs84(easting: e, northing: n, zone: z, isSouthern: s)
        guard g.latitude.isFinite, g.longitude.isFinite,
              (-90.0...90.0).contains(g.latitude), (-180.0...180.0).contains(g.longitude) else { return nil }
        return GeoPoint(latitude: g.latitude, longitude: g.longitude, altitude: parseDouble(elevationText))
    }

    static func parseDecimalDegrees(latText: String, lonText: String, elevationText: String = "") -> GeoPoint? {
        guard let lat = parseDouble(latText), let lon = parseDouble(lonText),
              (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lon) else { return nil }
        return GeoPoint(latitude: lat, longitude: lon, altitude: parseDouble(elevationText))
    }

    static func parseDmsComponents(
        latDeg: String, latMin: String, latSec: String, latSouth: Bool,
        lonDeg: String, lonMin: String, lonSec: String, lonWest: Bool,
        elevationText: String = ""
    ) -> GeoPoint? {
        guard let ld = parseDouble(latDeg), let od = parseDouble(lonDeg) else { return nil }
        let lm = parseDouble(latMin) ?? 0.0
        let ls = parseDouble(latSec) ?? 0.0
        let om = parseDouble(lonMin) ?? 0.0
        let os = parseDouble(lonSec) ?? 0.0
        guard (0.0...90.0).contains(ld), (0.0..<60.0).contains(lm), (0.0..<60.0).contains(ls),
              (0.0...180.0).contains(od), (0.0..<60.0).contains(om), (0.0..<60.0).contains(os) else { return nil }

        let latAbs = abs(ld) + lm / 60.0 + ls / 3600.0
        let lonAbs = abs(od) + om / 60.0 + os / 3600.0
        let lat = latSouth ? -latAbs : latAbs
        let lon = lonWest ? -lonAbs : lonAbs
        guard (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lon) else { return nil }
        return GeoPoint(latitude: lat, longitude: lon, altitude: parseDouble(elevationText))
    }

    static func computeUtmDeltaMeters(
        from: GeoPoint,
        to: GeoPoint,
        zonePref: IndonesiaUtmZone = IndonesiaUtmCatalog.auto
    ) -> (Double, Double) {
        let tUtm = ProjectionMath.wgs84ToUtm(
            latDeg: to.latitude, lonDeg: to.longitude,
            forcedZone: zonePref.zone, forcedSouthern: zonePref.isSouthern
        )
        let fUtm = ProjectionMath.wgs84ToUtm(
            latDeg: from.latitude, lonDeg: from.longitude,
            forcedZone: tUtm.zone, forcedSouthern: tUtm.isSouthern
        )
        return (tUtm.easting - fUtm.easting, tUtm.northing - fUtm.northing)
    }

    static func parseDouble(_ raw: String) -> Double? {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: ",", with: ".")
        guard !clean.isEmpty, let v = Double(clean), v.isFinite else { return nil }
        return v
    }
}
