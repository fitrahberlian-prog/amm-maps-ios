import Foundation
import UserNotifications

/// Unsigned-sideload-safe Lock Screen & Notification live status updater for active Stakeout & Track recording.
/// Uses local UNUserNotificationCenter silent-updating Lock Screen banners (zero Widget Extension signing overhead!).
final class LiveActivityBannerService {
    static let shared = LiveActivityBannerService()
    private let stakeoutNotifId = "com.geofield.maps.live.stakeout"
    private let trackNotifId = "com.geofield.maps.live.track"
    private var lastUpdateAt: Date = .distantPast
    private var permissionRequested = false

    private init() {}

    func requestPermissionIfNeeded() {
        guard !permissionRequested else { return }
        permissionRequested = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func updateStakeoutBanner(label: String, distanceMeters: Double, bearingDeg: Double) {
        let now = Date()
        guard now.timeIntervalSince(lastUpdateAt) >= 4.0 else { return }
        lastUpdateAt = now
        requestPermissionIfNeeded()

        let content = UNMutableNotificationContent()
        content.title = "🎯 Stakeout: \(label)"
        let distStr = distanceMeters < 1000
            ? String(format: "%.1f m", distanceMeters)
            : String(format: "%.2f km", distanceMeters / 1000.0)
        content.body = String(format: "Jarak %@ • Azimuth %.0f° (%@)", distStr, bearingDeg, GeoMath.cardinalDirection(bearingDeg))
        content.interruptionLevel = .passive

        let req = UNNotificationRequest(identifier: stakeoutNotifId, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    func clearStakeoutBanner() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [stakeoutNotifId])
    }

    func updateTrackBanner(pointCount: Int, distanceMeters: Double, elevGain: Double) {
        let now = Date()
        guard now.timeIntervalSince(lastUpdateAt) >= 6.0 else { return }
        lastUpdateAt = now
        requestPermissionIfNeeded()

        let content = UNMutableNotificationContent()
        content.title = "🛰️ AMM Maps — Merekam Jejak"
        let distStr = distanceMeters < 1000
            ? String(format: "%.0f m", distanceMeters)
            : String(format: "%.2f km", distanceMeters / 1000.0)
        content.body = String(format: "Jarak %@ • +%.0fm elev • %d titik", distStr, elevGain, pointCount)
        content.interruptionLevel = .passive

        let req = UNNotificationRequest(identifier: trackNotifId, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    func clearTrackBanner() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [trackNotifId])
    }
}
