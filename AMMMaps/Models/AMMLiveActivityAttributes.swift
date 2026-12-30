import Foundation

#if canImport(ActivityKit)
import ActivityKit

/// Shared ActivityKit attributes for AMM Maps Dynamic Island & Lock Screen Live Activities
/// (Compiled into both `AMMMaps` main app target and `AMMMapsLiveActivity` Widget Extension target).
@available(iOS 16.1, *)
public struct AMMLiveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        /// "stakeout" or "unsafe"
        public var mode: String
        public var title: String
        public var subtitle: String
        public var metricPill: String
        public var azimuthDeg: Double
        public var isUrgent: Bool
        public var queueProgress: String

        public init(
            mode: String,
            title: String,
            subtitle: String,
            metricPill: String,
            azimuthDeg: Double,
            isUrgent: Bool,
            queueProgress: String = ""
        ) {
            self.mode = mode
            self.title = title
            self.subtitle = subtitle
            self.metricPill = metricPill
            self.azimuthDeg = azimuthDeg
            self.isUrgent = isUrgent
            self.queueProgress = queueProgress
        }
    }

    public var sessionId: String

    public init(sessionId: String = "amm_maps_live") {
        self.sessionId = sessionId
    }
}
#endif
