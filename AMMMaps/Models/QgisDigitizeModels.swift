import CoreGraphics
import Foundation

/// QGIS-grade digitized geometry types supported on iPad & iPhone.
enum DigitizeGeometryType: String, CaseIterable, Codable, Equatable {
    case point = "POINT"
    case polyline = "POLYLINE"
    case polygon = "POLYGON"

    var label: String {
        switch self {
        case .point: return "Titik (Point)"
        case .polyline: return "Garis (Polyline)"
        case .polygon: return "Poligon (Area)"
        }
    }

    var systemImage: String {
        switch self {
        case .point: return "mappin.and.ellipse"
        case .polyline: return "scribble.variable"
        case .polygon: return "hexagon"
        }
    }
}

/// Editable GIS vector feature created with the QGIS Digitizing toolbar.
struct DigitizedFeature: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var mapId: String
    var layerName: String = "Digitasi Lapangan"
    var title: String
    var description: String = ""
    var geometryType: DigitizeGeometryType
    var coordinates: [GeoPoint]
    var strokeColorHex: String = "#F59E0B"
    var fillColorHex: String = "#F59E0B"
    var fillOpacity: Double = 0.25
    var lineWidth: Double = 3.0
    var oreGrade: String = ""
    var miningMethod: String = ""
    var assayValue: String = ""
    var attributes: [String: String] = [:]
    var createdAt: Double = Date().timeIntervalSince1970
    var updatedAt: Double = Date().timeIntervalSince1970

    var primaryGeoPoint: GeoPoint? { coordinates.first }

    /// Geodesic length (meters) for polylines, or perimeter (meters) for polygons.
    var lengthMeters: Double {
        guard coordinates.count >= 2 else { return 0 }
        var total = 0.0
        for i in 1..<coordinates.count {
            total += GeoMath.distanceMeters(coordinates[i - 1], coordinates[i])
        }
        if geometryType == .polygon && coordinates.count >= 3 {
            total += GeoMath.distanceMeters(coordinates.last!, coordinates.first!)
        }
        return total
    }

    /// Geodesic area (m²) using local equirectangular/UTM projection Shoelace formula.
    var areaSquareMeters: Double {
        guard geometryType == .polygon, coordinates.count >= 3 else { return 0 }
        return QgisGeometryMath.polygonAreaSquareMeters(coordinates)
    }

    var areaHectares: Double { areaSquareMeters / 10_000.0 }

    func metricsSummary() -> String {
        switch geometryType {
        case .point:
            return "1 titik"
        case .polyline:
            return "Panjang: \(GeoMath.formatDistance(lengthMeters)) (\(coordinates.count) vertex)"
        case .polygon:
            let areaHa = areaHectares
            let areaText = areaHa >= 0.01
                ? String(format: "%.3f Ha (%.0f m²)", areaHa, areaSquareMeters)
                : String(format: "%.1f m²", areaSquareMeters)
            return "Luas: \(areaText) • Keliling: \(GeoMath.formatDistance(lengthMeters))"
        }
    }
}

/// Draft state for saving or editing a digitized GIS feature.
struct DigitizedFeatureDraft: Identifiable, Equatable {
    var id: String { existingId ?? "dig_draft_\(Int(createdAt))" }
    var existingId: String? = nil
    var layerName: String = "Digitasi Lapangan"
    var title: String = ""
    var description: String = ""
    var geometryType: DigitizeGeometryType = .polygon
    var coordinates: [GeoPoint] = []
    var strokeColorHex: String = "#F59E0B"
    var fillColorHex: String = "#F59E0B"
    var fillOpacity: Double = 0.25
    var lineWidth: Double = 3.0
    var oreGrade: String = ""
    var miningMethod: String = ""
    var assayValue: String = ""
    var attributes: [String: String] = [:]
    var createdAt: Double = Date().timeIntervalSince1970
}

/// Supported GIS & Mining file formats in AMM Maps Pro iPad & iPhone v4.1.
enum GisLayerFormat: String, Codable, Equatable {
    case kml = "KML"
    case kmz = "KMZ"
    case dxf = "DXF"
    case gpkg = "GPKG"
    case shp = "SHP"
    case csv = "CSV"
    case vulcan00t = "00T"
    case vulcanBmf = "BMF"
    case surpacStr = "STR"
    case surpacDtm = "DTM"
    case surpacMdl = "MDL"
    case ecw = "ECW"
    case geoJson = "GEOJSON"
    case geoTiff = "TIFF"
    case contour = "KONTUR"
    case qgisProject = "QGIS"

    static func detect(from url: URL) -> GisLayerFormat {
        let lower = url.lastPathComponent.lowercased()
        if lower.contains("_contour") && lower.hasSuffix(".geojson") {
            return .contour
        }
        switch url.pathExtension.lowercased() {
        case "gpkg": return .gpkg
        case "shp": return .shp
        case "csv", "tsv", "txt": return .csv
        case "00t": return .vulcan00t
        case "bmf": return .vulcanBmf
        case "str": return .surpacStr
        case "dtm": return .surpacDtm
        case "mdl": return .surpacMdl
        case "ecw": return .ecw
        case "geojson", "json": return .geoJson
        case "tif", "tiff": return .geoTiff
        case "qgs", "qgz": return .qgisProject
        case "dxf": return .dxf
        case "kmz": return .kmz
        default: return .kml
        }
    }

    var badgeColorHex: UInt32 {
        switch self {
        case .gpkg: return 0x059669
        case .shp: return 0x2563EB
        case .csv: return 0x0D9488
        case .vulcan00t: return 0xEA580C
        case .vulcanBmf: return 0xC2410C
        case .surpacStr: return 0x0891B2
        case .surpacDtm: return 0x0E7490
        case .surpacMdl: return 0x4F46E5
        case .ecw: return 0x7C3AED
        case .geoTiff: return 0x0284C7
        case .geoJson: return 0x16A34A
        case .contour: return 0xB45309
        case .qgisProject: return 0x15803D
        case .dxf: return 0xD97706
        case .kmz, .kml: return 0xDC2626
        }
    }

    var layerGroupTitle: String {
        switch self {
        case .vulcan00t, .vulcanBmf, .surpacStr, .surpacDtm, .surpacMdl:
            return "Model 3D & Tambang"
        case .contour, .ecw, .geoTiff:
            return "Terrain & Raster"
        case .gpkg, .shp, .csv, .geoJson, .dxf, .kml, .kmz, .qgisProject:
            return "Vektor & GIS"
        }
    }
}

/// Pending GIS import that requires an Indonesia WGS84 UTM Zone confirmation (DXF, CSV UTM, SHP without .prj, Vulcan .00t, ECW).
struct PendingUtmGisImport: Identifiable, Equatable {
    var id: String { layerId }
    var layerId: String
    var displayName: String
    var stagedURL: URL
    var format: GisLayerFormat
    var reasonHint: String
}

/// Geometry measurement helpers for QGIS digitizing & Vulcan 3D surface calculations.
enum QgisGeometryMath {
    static func polygonAreaSquareMeters(_ ring: [GeoPoint]) -> Double {
        guard ring.count >= 3 else { return 0 }
        let refLat = ring.map(\.latitude).reduce(0, +) / Double(ring.count)
        let refLon = ring.map(\.longitude).reduce(0, +) / Double(ring.count)
        let metersPerDegLat = 111_132.92 - 559.82 * cos(2 * refLat * .pi / 180.0)
        let metersPerDegLon = 111_412.84 * cos(refLat * .pi / 180.0)

        var sum = 0.0
        for i in 0..<ring.count {
            let p1 = ring[i]
            let p2 = ring[(i + 1) % ring.count]
            let x1 = (p1.longitude - refLon) * metersPerDegLon
            let y1 = (p1.latitude - refLat) * metersPerDegLat
            let x2 = (p2.longitude - refLon) * metersPerDegLon
            let y2 = (p2.latitude - refLat) * metersPerDegLat
            sum += (x1 * y2 - x2 * y1)
        }
        return abs(sum) * 0.5
    }

    static func polylineLengthMeters(_ pts: [GeoPoint], closed: Bool = false) -> Double {
        guard pts.count >= 2 else { return 0 }
        var total = 0.0
        for i in 1..<pts.count {
            total += GeoMath.distanceMeters(pts[i - 1], pts[i])
        }
        if closed && pts.count >= 3 {
            total += GeoMath.distanceMeters(pts.last!, pts.first!)
        }
        return total
    }

    /// Hypsometric elevation color ramp (Blue -> Cyan -> Green -> Yellow -> Orange -> Red).
    static func elevationRampArgb(z: Double, minZ: Double, maxZ: Double, alpha: UInt32 = 0x99) -> UInt32 {
        let span = max(maxZ - minZ, 0.001)
        let t = min(max((z - minZ) / span, 0.0), 1.0)
        let r: Double
        let g: Double
        let b: Double
        if t < 0.25 {
            let k = t / 0.25
            r = 0.10; g = 0.35 + 0.55 * k; b = 0.90
        } else if t < 0.50 {
            let k = (t - 0.25) / 0.25
            r = 0.10 + 0.20 * k; g = 0.85; b = 0.90 - 0.65 * k
        } else if t < 0.75 {
            let k = (t - 0.50) / 0.25
            r = 0.30 + 0.68 * k; g = 0.85 - 0.25 * k; b = 0.25 - 0.18 * k
        } else {
            let k = (t - 0.75) / 0.25
            r = 0.95; g = 0.60 - 0.45 * k; b = 0.08
        }
        let ri = UInt32(min(max(Int(r * 255), 0), 255))
        let gi = UInt32(min(max(Int(g * 255), 0), 255))
        let bi = UInt32(min(max(Int(b * 255), 0), 255))
        return (alpha << 24) | (ri << 16) | (gi << 8) | bi
    }

    static func parseColorHexToArgb(_ hex: String, alpha: UInt32 = 0xFF) -> UInt32 {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var rgb: UInt64 = 0xF59E0B
        Scanner(string: cleaned).scanHexInt64(&rgb)
        return (alpha << 24) | UInt32(rgb & 0xFFFFFF)
    }
}
