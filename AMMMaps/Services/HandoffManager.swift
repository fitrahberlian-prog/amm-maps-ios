import Foundation
import UIKit

/// Apple Continuity Handoff activity identifiers registered in Info.plist (NSUserActivityTypes).
enum HandoffActivityType {
    static let viewMap = "com.geofield.maps.viewMap"
    static let digitize = "com.geofield.maps.digitize"
}

/// Complete serializable session snapshot transferred seamlessly via Apple Continuity Handoff
/// (iPhone <-> iPad) and also exportable as a `.ammproj` Continuity package via AirDrop/Files.
struct HandoffSessionPayload: Codable, Equatable {
    var version: Int = 1
    var mapId: String
    var mapName: String
    var isOsmMap: Bool
    var osmBasemapStyleRaw: String
    var transform: GeoPdfTransform
    var centerLat: Double
    var centerLon: Double
    var zoomLevel: Double
    var coordFormatRaw: String
    var utmZoneId: String
    var stakeoutTarget: StakeoutTarget?
    var placemarks: [UserPlacemark]
    var digitizedFeatures: [DigitizedFeature]
    var draftVertices: [GeoPoint]
    var activeDigitizeTypeRaw: String?
    var sourceDeviceName: String
    var timestamp: Double
}

/// Manages Apple Continuity Handoff (`NSUserActivity`) so work opened on iPhone
/// automatically appears in the iPad Dock / App Switcher and resumes at the exact map,
/// coordinates, zoom, placemarks, stakeout, and digitizing vertices without starting over.
@MainActor
final class HandoffManager: ObservableObject {
    static let shared = HandoffManager()

    @Published var isBroadcasting: Bool = false
    @Published var lastBroadcastTitle: String = ""
    @Published var lastReceivedDevice: String? = nil
    @Published var lastReceivedAt: Date? = nil

    private var currentActivity: NSUserActivity?

    private init() {}

    func updateHandoff(payload: HandoffSessionPayload) {
        let isDigitizing = !payload.draftVertices.isEmpty || payload.activeDigitizeTypeRaw != nil
        let activityType = isDigitizing ? HandoffActivityType.digitize : HandoffActivityType.viewMap

        // Compact payload to stay comfortably within Apple's Handoff userInfo limit (~64 KB)
        var compact = payload
        if compact.placemarks.count > 40 {
            compact.placemarks = Array(compact.placemarks.prefix(40))
        }
        if compact.digitizedFeatures.count > 25 {
            compact.digitizedFeatures = Array(compact.digitizedFeatures.prefix(25))
        }

        guard let encoded = try? JSONEncoder().encode(compact) else { return }

        let activity: NSUserActivity
        if let existing = currentActivity, existing.activityType == activityType {
            activity = existing
        } else {
            currentActivity?.invalidate()
            activity = NSUserActivity(activityType: activityType)
            currentActivity = activity
        }

        activity.title = isDigitizing
            ? "Digitasi: \(payload.mapName)"
            : "Peta: \(payload.mapName)"
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = false
        activity.isEligibleForPublicIndexing = false
        activity.userInfo = [
            "amm_session_json": encoded,
            "map_name": payload.mapName,
            "device_name": payload.sourceDeviceName
        ]
        activity.needsSave = true
        activity.becomeCurrent()

        isBroadcasting = true
        lastBroadcastTitle = activity.title ?? payload.mapName
    }

    func stopHandoff() {
        currentActivity?.invalidate()
        currentActivity = nil
        isBroadcasting = false
        lastBroadcastTitle = ""
    }

    func decodeIncomingActivity(_ activity: NSUserActivity) -> HandoffSessionPayload? {
        guard activity.activityType == HandoffActivityType.viewMap ||
              activity.activityType == HandoffActivityType.digitize else {
            return nil
        }
        guard let data = activity.userInfo?["amm_session_json"] as? Data,
              let payload = try? JSONDecoder().decode(HandoffSessionPayload.self, from: data) else {
            return nil
        }
        lastReceivedDevice = payload.sourceDeviceName
        lastReceivedAt = Date()
        return payload
    }

    func exportSessionFile(payload: HandoffSessionPayload, in directory: URL) throws -> URL {
        let safeName = payload.mapName
            .replacingOccurrences(of: "[^A-Za-z0-9_-]", with: "_", options: .regularExpression)
        let fileName = "AMM_Handoff_\(safeName.isEmpty ? "Session" : safeName).ammproj"
        let outURL = directory.appendingPathComponent(fileName)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(payload)
        try data.write(to: outURL, options: .atomic)
        return outURL
    }

    func importSessionFile(from url: URL) throws -> HandoffSessionPayload {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let payload = try JSONDecoder().decode(HandoffSessionPayload.self, from: data)
        lastReceivedDevice = payload.sourceDeviceName
        lastReceivedAt = Date()
        return payload
    }
}
