import AudioToolbox
import AVFoundation
import Foundation
import UIKit
import UserNotifications

/// Lock Screen live status banner for active Stakeout + Repeating Indonesian TTS & Long Vibration for Unsafe Radius.
final class LiveActivityBannerService {
    static let shared = LiveActivityBannerService()
    private let stakeoutNotifId = "com.geofield.maps.live.stakeout"
    private var lastUpdateAt: Date = .distantPast
    private var permissionRequested = false
    private let speechSynthesizer = AVSpeechSynthesizer()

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

    /// Triggers intense panic vibration burst + Indonesian TTS: "Anda berada di zona tidak aman".
    func triggerUnsafeRadiusAlert() {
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
