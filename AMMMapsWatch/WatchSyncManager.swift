import Foundation
import UIKit
import WatchConnectivity

struct WatchSyncedMapImage {
    let mapId: String
    let image: UIImage
    let updatedAt: Double
}

struct WatchSyncedDetailTile {
    let mapId: String
    let left: Double
    let top: Double
    let right: Double
    let bottom: Double
    let image: UIImage
}

enum WatchPointSendResult {
    case sentImmediately
    case queuedOffline
    case failed
}

/// Watch-side WatchConnectivity client receiving map state, base GeoPDF image,
/// on-demand crisp high-res detail tiles, and Unsafe Radius alerts from paired iPhone.
final class WatchSyncManager: NSObject, ObservableObject {
    @Published private(set) var mapState = WatchSyncedMapState()
    @Published private(set) var mapImage: WatchSyncedMapImage? = nil
    @Published private(set) var detailTile: WatchSyncedDetailTile? = nil
    @Published private(set) var geofenceAlert: WatchGeofenceAlert? = nil
    @Published private(set) var isPhoneReachable: Bool = false
    @Published private(set) var isActivated: Bool = false

    private let mapImageCacheUrl: URL
    private let mapImageIdUrl: URL
    private let mapStateCacheUrl: URL

    override init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        mapImageCacheUrl = docs.appendingPathComponent("watch_cached_map.jpg")
        mapImageIdUrl = docs.appendingPathComponent("watch_cached_map_id.txt")
        mapStateCacheUrl = docs.appendingPathComponent("watch_cached_state.json")
        super.init()
        loadLocalCache()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func clearDetailTile() {
        DispatchQueue.main.async {
            self.detailTile = nil
        }
    }

    func dismissGeofenceAlert() {
        DispatchQueue.main.async {
            self.geofenceAlert = nil
        }
    }

    func requestSyncFromPhone(completion: @escaping (Bool) -> Void) {
        guard WCSession.isSupported() else {
            completion(false)
            return
        }
        let session = WCSession.default
        if !session.receivedApplicationContext.isEmpty {
            applyContextDictionary(session.receivedApplicationContext)
        }
        guard session.activationState == .activated, session.isReachable else {
            completion(false)
            return
        }
        session.sendMessage(
            [WatchProtocolKeys.action: WatchProtocolKeys.actionRequestSync],
            replyHandler: { _ in
                DispatchQueue.main.async { completion(true) }
            },
            errorHandler: { _ in
                DispatchQueue.main.async { completion(false) }
            }
        )
    }

    func sendPointToPhone(_ payload: WatchPointPayload, completion: @escaping (WatchPointSendResult) -> Void) {
        guard WCSession.isSupported(),
              let data = try? JSONEncoder().encode(payload),
              let jsonStr = String(data: data, encoding: .utf8) else {
            completion(.failed)
            return
        }
        let dict: [String: Any] = [
            WatchProtocolKeys.action: WatchProtocolKeys.actionAddPoint,
            WatchProtocolKeys.pointPayloadJson: jsonStr
        ]
        let session = WCSession.default
        guard session.activationState == .activated else {
            completion(.failed)
            return
        }
        if session.isReachable {
            session.sendMessage(dict, replyHandler: { _ in
                DispatchQueue.main.async { completion(.sentImmediately) }
            }, errorHandler: { _ in
                session.transferUserInfo(dict)
                DispatchQueue.main.async { completion(.queuedOffline) }
            })
        } else {
            session.transferUserInfo(dict)
            DispatchQueue.main.async { completion(.queuedOffline) }
        }
    }

    func sendFocusPointToPhone(mapId: String, pointId: String, completion: @escaping (Bool) -> Void) {
        guard WCSession.isSupported() else {
            completion(false)
            return
        }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else {
            completion(false)
            return
        }
        session.sendMessage([
            WatchProtocolKeys.action: WatchProtocolKeys.actionFocusPoint,
            WatchProtocolKeys.mapId: mapId,
            WatchProtocolKeys.pointId: pointId
        ], replyHandler: { _ in
            DispatchQueue.main.async { completion(true) }
        }, errorHandler: { _ in
            DispatchQueue.main.async { completion(false) }
        })
    }

    func requestHighResMapTile(mapId: String, left: Double, top: Double, right: Double, bottom: Double, sizePx: Int = 500) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isReachable else { return }

        let req = WatchTileRequest(
            mapId: mapId,
            left: max(0, min(0.98, left)),
            top: max(0, min(0.98, top)),
            right: max(left + 0.02, min(1.0, right)),
            bottom: max(top + 0.02, min(1.0, bottom)),
            sizePx: sizePx
        )
        guard let data = try? JSONEncoder().encode(req),
              let jsonStr = String(data: data, encoding: .utf8) else { return }

        session.sendMessage([
            WatchProtocolKeys.action: WatchProtocolKeys.actionRequestMapTile,
            WatchProtocolKeys.tileRequestJson: jsonStr
        ], replyHandler: { [weak self] reply in
            guard let self,
                  let metaStr = reply[WatchProtocolKeys.tileResponseMetaJson] as? String,
                  let metaData = metaStr.data(using: .utf8),
                  let meta = try? JSONDecoder().decode(WatchTileResponseMeta.self, from: metaData),
                  let jpeg = reply[WatchProtocolKeys.tileResponseJpeg] as? Data,
                  let img = UIImage(data: jpeg) else { return }
            DispatchQueue.main.async {
                self.detailTile = WatchSyncedDetailTile(
                    mapId: meta.mapId,
                    left: meta.left,
                    top: meta.top,
                    right: meta.right,
                    bottom: meta.bottom,
                    image: img
                )
            }
        }, errorHandler: nil)
    }

    // MARK: - Local Offline Cache

    private func loadLocalCache() {
        if let data = try? Data(contentsOf: mapStateCacheUrl),
           let decoded = try? JSONDecoder().decode(WatchSyncedMapState.self, from: data) {
            self.mapState = decoded
        }
        if let idStr = try? String(contentsOf: mapImageIdUrl, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           !idStr.isEmpty,
           let imgData = try? Data(contentsOf: mapImageCacheUrl),
           let img = UIImage(data: imgData) {
            self.mapImage = WatchSyncedMapImage(mapId: idStr, image: img, updatedAt: 0)
        }
    }

    private func applyContextDictionary(_ dict: [String: Any]) {
        if let stateJson = dict[WatchProtocolKeys.mapStateJson] as? String,
           let data = stateJson.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(WatchSyncedMapState.self, from: data) {
            try? data.write(to: mapStateCacheUrl, options: .atomic)
            DispatchQueue.main.async {
                self.mapState = decoded
            }
        }
        if let geoJson = dict[WatchProtocolKeys.geofenceAlertJson] as? String,
           let data = geoJson.data(using: .utf8),
           let alert = try? JSONDecoder().decode(WatchGeofenceAlert.self, from: data) {
            DispatchQueue.main.async {
                self.geofenceAlert = alert.isInside ? alert : nil
            }
        }
    }
}

extension WatchSyncManager: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        DispatchQueue.main.async {
            self.isActivated = (activationState == .activated)
            self.isPhoneReachable = session.isReachable
        }
        if activationState == .activated {
            if !session.receivedApplicationContext.isEmpty {
                applyContextDictionary(session.receivedApplicationContext)
            }
        }
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isPhoneReachable = session.isReachable
        }
    }

    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        applyContextDictionary(applicationContext)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        applyContextDictionary(message)
    }

    func session(_ session: WCSession, didReceive file: WCSessionFile) {
        let fType = (file.metadata?[WatchProtocolKeys.fileType] as? String) ?? ""
        guard fType == WatchProtocolKeys.fileTypeMapImage else { return }
        let mapId = (file.metadata?[WatchProtocolKeys.mapId] as? String) ?? ""
        let ts = (file.metadata?[WatchProtocolKeys.updatedAt] as? Double) ?? Date().timeIntervalSince1970
        guard !mapId.isEmpty, let data = try? Data(contentsOf: file.fileURL), let img = UIImage(data: data) else { return }

        try? data.write(to: mapImageCacheUrl, options: .atomic)
        try? mapId.write(to: mapImageIdUrl, atomically: true, encoding: .utf8)

        DispatchQueue.main.async {
            self.mapImage = WatchSyncedMapImage(mapId: mapId, image: img, updatedAt: ts)
            self.detailTile = nil
        }
    }
}
