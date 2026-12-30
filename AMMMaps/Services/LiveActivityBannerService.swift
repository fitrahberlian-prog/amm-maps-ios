import AudioToolbox
import AVFoundation
import Foundation
import UIKit
import UserNotifications
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Dynamic Island (ActivityKit) + Background Audio Session + Lock Screen Live Banner
/// for active Stakeout and Unsafe Radius panic vibration + Indonesian TTS alerts.
final class LiveActivityBannerService {
    static let shared = LiveActivityBannerService()
    private let stakeoutNotifId = "com.geofield.maps.live.stakeout"
    private let unsafeNotifId = "com.geofield.maps.live.unsafe"
    private var lastUpdateAt: Date = .distantPast
    private var permissionRequested = false
    private let speechSynthesizer = AVSpeechSynthesizer()

    #if canImport(ActivityKit)
    private var activeActivityAny: Any? = nil
    #endif

    private init() {
        configureBackgroundAudioSession()
    }

    func configureBackgroundAudioSession() {
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.playback, mode: .spokenAudio, options: [.mixWithOthers, .duckOthers])
            try session.setActive(true, options: [])
        } catch {
            // Ignore audio session error on unsupported hardware
        }
    }

    func requestPermissionIfNeeded() {
        guard !permissionRequested else { return }
        permissionRequested = true
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    // MARK: - Dynamic Island Live Activity Upsert / End

    func updateDynamicIsland(
        mode: String,
        title: String,
        subtitle: String,
        metricPill: String,
        azimuthDeg: Double = 0,
        isUrgent: Bool = false,
        queueProgress: String = ""
    ) {
        #if canImport(ActivityKit)
        if #available(iOS 16.1, *) {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
            let state = AMMLiveActivityAttributes.ContentState(
                mode: mode,
                title: title,
                subtitle: subtitle,
                metricPill: metricPill,
                azimuthDeg: azimuthDeg,
                isUrgent: isUrgent,
                queueProgress: queueProgress
            )
            if let existing = activeActivityAny as? Activity<AMMLiveActivityAttributes> {
                Task {
                    if #available(iOS 16.2, *) {
                        await existing.update(ActivityContent(state: state, staleDate: nil))
                    } else {
                        await existing.update(using: state)
                    }
                }
            } else {
                let attrs = AMMLiveActivityAttributes(sessionId: "amm_maps_live")
                do {
                    let act: Activity<AMMLiveActivityAttributes>
                    if #available(iOS 16.2, *) {
                        act = try Activity.request(
                            attributes: attrs,
                            content: ActivityContent(state: state, staleDate: nil),
                            pushType: nil
                        )
                    } else {
                        act = try Activity.request(attributes: attrs, contentState: state, pushType: nil)
                    }
                    activeActivityAny = act
                } catch {
                    // Gracefully fall back to Lock Screen notifications if Dynamic Island unavailable
                }
            }
        }
        #endif
    }

    func endDynamicIsland() {
        #if canImport(ActivityKit)
        if #available(iOS 16.1, *) {
            let current = activeActivityAny as? Activity<AMMLiveActivityAttributes>
            activeActivityAny = nil
            Task {
                if let current {
                    if #available(iOS 16.2, *) {
                        let emptyContent: ActivityContent<AMMLiveActivityAttributes.ContentState>? = nil
                        await current.end(emptyContent, dismissalPolicy: .immediate)
                    } else {
                        await current.end(dismissalPolicy: .immediate)
                    }
                }
                for act in Activity<AMMLiveActivityAttributes>.activities {
                    if #available(iOS 16.2, *) {
                        let emptyContent: ActivityContent<AMMLiveActivityAttributes.ContentState>? = nil
                        await act.end(emptyContent, dismissalPolicy: .immediate)
                    } else {
                        await act.end(dismissalPolicy: .immediate)
                    }
                }
            }
        }
        #endif
    }

    // MARK: - Stakeout Live Updates (Dynamic Island + Lock Screen)

    func updateStakeoutBanner(
        label: String,
        distanceMeters: Double,
        bearingDeg: Double,
        queueProgress: String = ""
    ) {
        let distStr: String
        if distanceMeters < 1.0 {
            distStr = String(format: "%.0f cm", distanceMeters * 100.0)
        } else if distanceMeters < 1000 {
            distStr = String(format: "%.1f m", distanceMeters)
        } else {
            distStr = String(format: "%.2f km", distanceMeters / 1000.0)
        }
        let dirStr = String(format: "Az %.0f° (%@)", bearingDeg, GeoMath.cardinalDirection(bearingDeg))

        // Always keep Dynamic Island updated smoothly (rate-limited to ~1.5s)
        let now = Date()
        guard now.timeIntervalSince(lastUpdateAt) >= 1.5 else { return }
        lastUpdateAt = now

        updateDynamicIsland(
            mode: "stakeout",
            title: label,
            subtitle: dirStr,
            metricPill: distStr,
            azimuthDeg: bearingDeg,
            isUrgent: false,
            queueProgress: queueProgress
        )

        requestPermissionIfNeeded()
        let content = UNMutableNotificationContent()
        content.title = queueProgress.isEmpty ? "Stakeout: \(label)" : "Stakeout [\(queueProgress)]: \(label)"
        content.body = "Jarak \(distStr) • \(dirStr)"
        content.interruptionLevel = .passive

        let req = UNNotificationRequest(identifier: stakeoutNotifId, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    func clearStakeoutBanner() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [stakeoutNotifId])
        endDynamicIsland()
    }

    // MARK: - Unsafe Radius Emergency Alert (Dynamic Island + Background TTS + Panic Vibration)

    func updateUnsafeRadiusIsland(zoneName: String, isInside: Bool, distanceMeters: Double) {
        let pill = isInside ? "BAHAYA" : "\(Int(distanceMeters))m"
        let sub = isInside ? "Anda berada di zona tidak aman!" : "Mendekati radius berbahaya (\(Int(distanceMeters)) m)"
        updateDynamicIsland(
            mode: "unsafe",
            title: zoneName,
            subtitle: sub,
            metricPill: pill,
            azimuthDeg: 0,
            isUrgent: true,
            queueProgress: ""
        )
        if isInside {
            requestPermissionIfNeeded()
            let content = UNMutableNotificationContent()
            content.title = "ZONA TIDAK AMAN: \(zoneName)"
            content.body = "Anda berada di zona tidak aman — segera menjauh!"
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            let req = UNNotificationRequest(identifier: unsafeNotifId, content: content, trigger: nil)
            UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
        }
    }

    func clearUnsafeRadiusBanner() {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [unsafeNotifId])
        endDynamicIsland()
    }

    /// Triggers intense panic vibration burst + Indonesian TTS: "Anda berada di zona tidak aman" (works in background).
    func triggerUnsafeRadiusAlert() {
        configureBackgroundAudioSession()
        triggerPanicVibrationBurst()
        DispatchQueue.main.async {
            if self.speechSynthesizer.isSpeaking {
                self.speechSynthesizer.stopSpeaking(at: .immediate)
            }
            let utterance = AVSpeechUtterance(string: "Anda berada di zona tidak aman")
            utterance.voice = AVSpeechSynthesisVoice(language: "id-ID")
            utterance.rate = 0.50
            utterance.volume = 1.0
            self.speechSynthesizer.speak(utterance)
        }
    }

    /// Rapid-fire triple-pulse panic vibration burst for Unsafe Radius warnings.
    func triggerPanicVibrationBurst() {
        DispatchQueue.main.async {
            AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            let heavy = UIImpactFeedbackGenerator(style: .heavy)
            heavy.prepare()
            heavy.impactOccurred(intensity: 1.0)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.30) {
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
                heavy.impactOccurred(intensity: 1.0)
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
            }
        }
    }

    func stopUnsafeRadiusSpeech() {
        DispatchQueue.main.async {
            if self.speechSynthesizer.isSpeaking {
                self.speechSynthesizer.stopSpeaking(at: .immediate)
            }
        }
    }
}
