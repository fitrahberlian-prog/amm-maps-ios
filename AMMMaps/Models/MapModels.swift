import CoreGraphics
import Foundation

enum MapToolMode: Equatable {
    case normal
    case dropPinCrosshair
    case measureDistance
    case calibratePoint1
    case calibratePoint2
    case digitizePoint
    case digitizeLine
    case digitizePolygon

    var isDigitizing: Bool {
        switch self {
        case .digitizePoint, .digitizeLine, .digitizePolygon: return true
        default: return false
        }
    }
}

enum AppThemeMode: String, CaseIterable, Codable {
    case system = "SYSTEM"
    case light = "LIGHT"
    case dark = "DARK"

    var label: String {
        switch self {
        case .system: return "Otomatis (Sistem)"
        case .light: return "Mode Siang (Terang)"
        case .dark: return "Mode Malam (Gelap)"
        }
    }
}

enum OsmBasemapStyle: String, CaseIterable, Codable {
    case osmStandard = "OSM_STANDARD"
    case openTopo = "OPEN_TOPO"
    case esriSatellite = "ESRI_SATELLITE"

    var label: String {
        switch self {
        case .osmStandard: return "OSM"
        case .openTopo: return "Topo"
        case .esriSatellite: return "Satelit Bing"
        }
    }

    var maxZoom: Int {
        switch self {
        case .osmStandard: return 19
        case .openTopo: return 17
        case .esriSatellite: return 19
        }
    }

    func tileURL(z: Int, x: Int, y: Int) -> URL? {
        switch self {
        case .osmStandard:
            return URL(string: "https://tile.openstreetmap.org/\(z)/\(x)/\(y).png")
        case .openTopo:
            let sub = ["a", "b", "c"][abs(x + y) % 3]
            return URL(string: "https://\(sub).tile.opentopomap.org/\(z)/\(x)/\(y).png")
        case .esriSatellite:
            let server = (x + y) & 3
            let qk = Self.bingQuadKey(z: z, x: x, y: y)
            return URL(string: "https://ecn.t\(server).tiles.virtualearth.net/tiles/a\(qk).jpeg?g=14880")
        }
    }

    static func bingQuadKey(z: Int, x: Int, y: Int) -> String {
        var key = ""
        if z <= 0 { return "0" }
        for i in stride(from: z, through: 1, by: -1) {
            var digit = 0
            let mask = 1 << (i - 1)
            if (x & mask) != 0 { digit += 1 }
            if (y & mask) != 0 { digit += 2 }
            key.append(String(digit))
        }
        return key
    }

    var next: OsmBasemapStyle {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }
}

struct PdfMapRecord: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var filePath: String
    var thumbnailPath: String?
    var transform: GeoPdfTransform
    var pageCount: Int
    var createdAt: Double
    var lastOpenedAt: Double
    var placemarkCount: Int = 0
    var layerCount: Int = 0

    var isOsmMap: Bool { filePath.hasPrefix("osm://") }
    var isRasterTiff: Bool {
        let lower = filePath.lowercased()
        return lower.hasSuffix(".tif") || lower.hasSuffix(".tiff")
    }
}

struct UserPlacemark: Identifiable, Codable, Equatable {
    var id: String
    var mapId: String
    var title: String
    var description: String
    var category: String
    var colorHex: String
    var symbolId: String = AvenzaSymbolCatalog.defaultSymbol.id
    var sourceLayerId: String? = nil
    var folderPath: String = ""
    var oreGrade: String = ""      // "", "SAP 1", "SAP 2", "SAP 3", "Low grade"
    var miningMethod: String = ""  // "", "Selective", "Non Selective"
    var assayValue: String = ""    // e.g. "1.85"
    var attributes: [String: String] = [:]
    var latitude: Double
    var longitude: Double
    var altitude: Double? = nil
    var pageX: Double? = nil
    var pageY: Double? = nil
    var gpsAccuracyMeters: Double? = nil
    var photoPath: String? = nil
    var createdAt: Double
    var updatedAt: Double

    var isImportedFromKmz: Bool { sourceLayerId != nil }

    func miningSummary() -> String {
        var parts: [String] = []
        if !oreGrade.trimmingCharacters(in: .whitespaces).isEmpty { parts.append("Grade: \(oreGrade)") }
        if !miningMethod.trimmingCharacters(in: .whitespaces).isEmpty { parts.append("Metode: \(miningMethod)") }
        if !assayValue.trimmingCharacters(in: .whitespaces).isEmpty { parts.append("Assay: \(assayValue)") }
        return parts.joined(separator: " | ")
    }

    var collabCreatedBy: String { attributes["collab_created_by"] ?? "" }
    var collabUpdatedBy: String { attributes["collab_updated_by"] ?? collabCreatedBy }
    var collabUpdatedByArea: String { attributes["collab_updated_by_area"] ?? "" }
    var collabRoomCode: String { attributes["collab_room_code"] ?? "" }

    func collabAuthorSummary() -> String {
        let user = collabUpdatedBy.trimmingCharacters(in: .whitespacesAndNewlines)
        if user.isEmpty { return "" }
        let area = collabUpdatedByArea.trimmingCharacters(in: .whitespacesAndNewlines)
        return area.isEmpty ? user : "\(user) (\(area))"
    }

    func withCollabAuthor(userName: String, areaName: String, roomCode: String, isNew: Bool) -> UserPlacemark {
        let cleanUser = userName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanArea = areaName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRoom = roomCode.trimmingCharacters(in: .whitespacesAndNewlines)
        var next = self
        var nextAttrs = attributes
        if isNew || (nextAttrs["collab_created_by"] ?? "").isEmpty {
            if !cleanUser.isEmpty { nextAttrs["collab_created_by"] = cleanUser }
        }
        if !cleanUser.isEmpty { nextAttrs["collab_updated_by"] = cleanUser }
        if !cleanArea.isEmpty { nextAttrs["collab_updated_by_area"] = cleanArea }
        if !cleanRoom.isEmpty { nextAttrs["collab_room_code"] = cleanRoom }
        next.attributes = nextAttrs
        return next
    }
}

struct KmlLayerRecord: Identifiable, Codable, Equatable {
    var id: String
    var mapId: String
    var name: String
    var filePath: String
    var isVisible: Bool
    var featureCount: Int
    var createdAt: Double
    var opacity: Double = 1.0
    var zOrder: Int = 0
    var showLabels: Bool = true
    var document: KmlDocument? = nil

    var format: GisLayerFormat {
        GisLayerFormat.detect(from: URL(fileURLWithPath: filePath))
    }

    var supports3DViewer: Bool {
        switch format {
        case .vulcan00t, .vulcanBmf, .surpacStr, .surpacDtm, .surpacMdl:
            return true
        default:
            return false
        }
    }

    enum CodingKeys: String, CodingKey {
        case id, mapId, name, filePath, isVisible, featureCount, createdAt, opacity, zOrder, showLabels
    }

    init(
        id: String,
        mapId: String,
        name: String,
        filePath: String,
        isVisible: Bool,
        featureCount: Int,
        createdAt: Double,
        opacity: Double = 1.0,
        zOrder: Int = 0,
        showLabels: Bool = true,
        document: KmlDocument? = nil
    ) {
        self.id = id
        self.mapId = mapId
        self.name = name
        self.filePath = filePath
        self.isVisible = isVisible
        self.featureCount = featureCount
        self.createdAt = createdAt
        self.opacity = opacity
        self.zOrder = zOrder
        self.showLabels = showLabels
        self.document = document
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        mapId = try c.decode(String.self, forKey: .mapId)
        name = try c.decode(String.self, forKey: .name)
        filePath = try c.decode(String.self, forKey: .filePath)
        isVisible = try c.decode(Bool.self, forKey: .isVisible)
        featureCount = try c.decode(Int.self, forKey: .featureCount)
        createdAt = try c.decode(Double.self, forKey: .createdAt)
        opacity = try c.decodeIfPresent(Double.self, forKey: .opacity) ?? 1.0
        zOrder = try c.decodeIfPresent(Int.self, forKey: .zOrder) ?? 0
        showLabels = try c.decodeIfPresent(Bool.self, forKey: .showLabels) ?? true
        document = nil
    }
}

struct PlacemarkDraft: Identifiable, Equatable {
    var id: String { existingId ?? "draft_\(Int(createdAt))" }
    var existingId: String? = nil
    var title: String = ""
    var description: String = ""
    var category: String = "Titik Survei"
    var colorHex: String = "#E53935"
    var symbolId: String = "red_pin"
    var sourceLayerId: String? = nil
    var folderPath: String = ""
    var oreGrade: String = ""
    var miningMethod: String = ""
    var assayValue: String = ""
    var attributes: [String: String] = [:]
    var latitude: Double = 0.0
    var longitude: Double = 0.0
    var altitude: Double? = nil
    var pageX: Double? = nil
    var pageY: Double? = nil
    var gpsAccuracyMeters: Double? = nil
    var photoPath: String? = nil
    var createdAt: Double = Date().timeIntervalSince1970
}

struct PendingDxfImport: Identifiable, Equatable {
    var id: String { layerId }
    var layerId: String
    var displayName: String
    var stagedURL: URL
}

struct CalibrationDraft: Equatable {
    var p1Page: PagePoint? = nil
    var p1Geo: GeoPoint? = nil
    var p2Page: PagePoint? = nil
}

struct CameraJumpRequest: Equatable {
    var targetPagePoint: PagePoint
    var targetZoom: CGFloat? = nil
    var nonce: UUID = UUID()
}

struct OsmJumpRequest: Equatable {
    var targetGeo: GeoPoint
    var targetZoom: Double? = nil
    var nonce: UUID = UUID()
}

enum PlacemarkPresets {
    static let oreGrades = ["SAP 1", "SAP 2", "SAP 3", "Low grade"]
    static let miningMethods = ["Selective", "Non Selective"]
    static let categories = [
        "Titik Survei",
        "Test Pit / Dome",
        "Patok / Batas",
        "Temuan Lapangan",
        "Bahaya / Alert",
        "Parkir / Akses",
        "Infrastruktur",
        "Umum"
    ]
}
