import Foundation

// MARK: - Shared iPhone <-> Apple Watch Sync Protocol & Models (Compiled in both iOS & watchOS targets)

enum WatchProtocolKeys {
    static let action = "action"
    static let actionRequestSync = "request_sync"
    static let actionAddPoint = "add_point"
    static let actionFocusPoint = "focus_point"
    static let actionRequestMapTile = "request_map_tile"
    static let actionGeofenceAlert = "geofence_alert"

    static let mapStateJson = "map_state_json"
    static let geofenceAlertJson = "geofence_alert_json"
    static let pointPayloadJson = "point_payload_json"
    static let tileRequestJson = "tile_request_json"
    static let tileResponseMetaJson = "tile_response_meta_json"
    static let tileResponseJpeg = "tile_response_jpeg"
    static let mapId = "map_id"
    static let pointId = "point_id"
    static let updatedAt = "updated_at"
    static let fileType = "file_type"
    static let fileTypeMapImage = "map_image"
}

struct WatchGeoPdfAffine: Codable, Equatable {
    var a0: Double
    var a1: Double
    var a2: Double
    var b0: Double
    var b1: Double
    var b2: Double

    func geoToPage(lat: Double, lon: Double) -> (x: Double, y: Double)? {
        let det = a1 * b2 - a2 * b1
        guard abs(det) > 1e-18 else { return nil }
        let dLat = lat - a0
        let dLon = lon - b0
        let x = (dLat * b2 - a2 * dLon) / det
        let y = (a1 * dLon - dLat * b1) / det
        guard x.isFinite, y.isFinite else { return nil }
        return (x, y)
    }

    func pageToGeo(x: Double, y: Double) -> (lat: Double, lon: Double)? {
        let lat = a0 + a1 * x + a2 * y
        let lon = b0 + b1 * x + b2 * y
        guard lat.isFinite, lon.isFinite, (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lon) else {
            return nil
        }
        return (lat, lon)
    }
}

struct WatchSyncedPoint: Identifiable, Codable, Equatable {
    var id: String
    var title: String
    var description: String
    var symbolId: String
    var colorHex: String
    var oreGrade: String
    var miningMethod: String
    var assayValue: String
    var latitude: Double
    var longitude: Double
    var altitude: Double?
    var pageX: Double?
    var pageY: Double?

    var miningBadge: String {
        var parts: [String] = []
        if !oreGrade.trimmingCharacters(in: .whitespaces).isEmpty { parts.append(oreGrade) }
        if !miningMethod.trimmingCharacters(in: .whitespaces).isEmpty { parts.append(miningMethod) }
        if !assayValue.trimmingCharacters(in: .whitespaces).isEmpty { parts.append("Assay \(assayValue)") }
        return parts.joined(separator: " • ")
    }
}

struct WatchSyncedMapState: Codable, Equatable {
    var hasMap: Bool = false
    var mapId: String = ""
    var mapName: String = "Belum sinkron"
    var isOsm: Bool = false
    var isGeoreferenced: Bool = false
    var centerLat: Double? = nil
    var centerLon: Double? = nil
    var geoPdfAffine: WatchGeoPdfAffine? = nil
    var utmZoneId: String = "AUTO"
    var utmZoneShort: String = "Auto"
    var totalPointCount: Int = 0
    var updatedAt: Double = 0
    var points: [WatchSyncedPoint] = []
    var stakeoutTarget: WatchSyncedPoint? = nil
}

struct WatchPointPayload: Codable, Equatable {
    var id: String = UUID().uuidString
    var mapId: String
    var title: String
    var description: String
    var symbolId: String
    var oreGrade: String
    var miningMethod: String
    var assayValue: String
    var latitude: Double
    var longitude: Double
    var altitude: Double?
    var accuracyMeters: Double?
}

struct WatchGeofenceAlert: Codable, Equatable {
    var zoneName: String
    var kind: String
    var isInside: Bool
    var distanceMeters: Double
    var timestampMs: Double
}

struct WatchTileRequest: Codable, Equatable {
    var mapId: String
    var left: Double
    var top: Double
    var right: Double
    var bottom: Double
    var sizePx: Int
}

struct WatchTileResponseMeta: Codable, Equatable {
    var mapId: String
    var left: Double
    var top: Double
    var right: Double
    var bottom: Double
}
