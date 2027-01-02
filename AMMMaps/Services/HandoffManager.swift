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

// MARK: - v7.2.0 Real-Time Online Shift Grade Control Collaboration (Android <-> iPhone <-> iPad)

let defaultCollabServerURL = "https://amm-maps-collab-8700482015.asia-southeast1.run.app"

struct CollabConfig: Codable, Equatable {
    var userName: String = ""
    var areaName: String = "Barat"
    var roomCode: String = ""
    var serverUrl: String = defaultCollabServerURL
    var autoSyncLocalOnJoin: Bool = true

    static let areaPresets: [String] = ["Barat", "Timur", "Selatan", "Utara", "Tengah"]
    private static let storageKey = "amm_live_collab_cfg_v72"

    var cleanRoomCode: String {
        let up = roomCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-")
        let filtered = String(up.unicodeScalars.filter { allowed.contains($0) })
        return String(filtered.prefix(32))
    }

    static func generateRoomCode() -> String {
        "GC-\(Int.random(in: 1000...9999))"
    }

    static func load() -> CollabConfig {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              var decoded = try? JSONDecoder().decode(CollabConfig.self, from: data) else {
            return CollabConfig()
        }
        if decoded.serverUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            decoded.serverUrl = defaultCollabServerURL
        }
        return decoded
    }

    static func save(_ cfg: CollabConfig) {
        if let data = try? JSONEncoder().encode(cfg) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }
}

struct CollabMember: Identifiable, Equatable {
    var id: String { clientId.isEmpty ? "\(user)_\(area)" : clientId }
    let clientId: String
    let user: String
    let area: String
    let device: String
    let lat: Double?
    let lon: Double?
}

struct CollabActivityItem: Identifiable, Equatable {
    let id: String
    let user: String
    let area: String
    let action: String // "add" | "edit" | "move" | "delete"
    let pointId: String
    let pointTitle: String
    let summary: String
    let timestampMs: Int64

    func actionVerbIndonesian() -> String {
        switch action {
        case "add": return "menambah"
        case "move": return "menggeser"
        case "delete": return "menghapus"
        default: return "mengubah"
        }
    }

    func formattedHeadline() -> String {
        let actor = area.isEmpty ? user : "\(user) (\(area))"
        let extra = summary.isEmpty ? "" : " • \(summary)"
        return "\(actor) \(actionVerbIndonesian()) \"\(pointTitle)\"\(extra)"
    }
}

struct CollabRemotePoint: Equatable {
    let id: String
    let title: String
    let description: String
    let category: String
    let colorHex: String
    let symbolId: String
    let folderPath: String
    let oreGrade: String
    let miningMethod: String
    let assayValue: String
    let attributes: [String: String]
    let latitude: Double
    let longitude: Double
    let altitude: Double?
    let gpsAccuracyMeters: Double?
    let createdAtMs: Int64
    let updatedAtMs: Int64
    let createdBy: String
    let updatedBy: String
    let updatedByArea: String
}

struct CollabStatus: Equatable {
    var isActive: Bool = false
    var isConnected: Bool = false
    var isConnecting: Bool = false
    var roomCode: String = ""
    var userName: String = ""
    var areaName: String = ""
    var members: [CollabMember] = []
    var activity: [CollabActivityItem] = []
    var pendingQueueCount: Int = 0
    var statusText: String = "Offline (belum gabung room)"
}

@MainActor
final class LiveCollabSyncManager: ObservableObject {
    @Published var status = CollabStatus()

    var onRemoteSnapshot: (([CollabRemotePoint], Set<String>) -> Void)?
    var onRemotePointUpserted: ((CollabRemotePoint, CollabActivityItem?) -> Void)?
    var onRemotePointDeleted: ((String, CollabActivityItem?) -> Void)?

    private let clientId: String
    private let deviceLabel: String
    private var activeConfig: CollabConfig?
    private var wsTask: URLSessionWebSocketTask?
    private var shouldStayConnected = false
    private var reconnectAttempt = 0
    private var reconnectTask: Task<Void, Never>?
    private var pingTask: Task<Void, Never>?

    // Offline-first mutation queues flushed automatically upon reconnect
    private var pendingUpserts: [String: [String: Any]] = [:]
    private var pendingDeletes: [String: Int64] = [:]
    private var pendingInitialLocalPoints: [UserPlacemark] = []

    init() {
        let isPad = UIDevice.current.userInterfaceIdiom == .pad
        self.deviceLabel = isPad ? "ipad" : "iphone"
        self.clientId = "\(isPad ? "ipad" : "ios")_\(UUID().uuidString.prefix(8).lowercased())"
    }

    func joinRoom(config: CollabConfig, localMapPoints: [UserPlacemark] = []) {
        let cleanRoom = config.cleanRoomCode
        let cleanUser = config.userName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanRoom.isEmpty, !cleanUser.isEmpty else { return }

        leaveRoom(clearPending: false)
        var saved = config
        saved.roomCode = cleanRoom
        saved.userName = cleanUser
        saved.areaName = config.areaName.trimmingCharacters(in: .whitespacesAndNewlines)
        CollabConfig.save(saved)

        activeConfig = saved
        shouldStayConnected = true
        reconnectAttempt = 0
        pendingInitialLocalPoints = saved.autoSyncLocalOnJoin ? localMapPoints : []

        status = CollabStatus(
            isActive: true,
            isConnected: false,
            isConnecting: true,
            roomCode: cleanRoom,
            userName: cleanUser,
            areaName: saved.areaName,
            pendingQueueCount: pendingUpserts.count + pendingDeletes.count,
            statusText: "Menghubungkan ke Room \(cleanRoom)..."
        )
        openWebSocket()
    }

    func leaveRoom(clearPending: Bool = true) {
        shouldStayConnected = false
        reconnectTask?.cancel()
        reconnectTask = nil
        pingTask?.cancel()
        pingTask = nil
        wsTask?.cancel(with: .normalClosure, reason: nil)
        wsTask = nil
        activeConfig = nil
        pendingInitialLocalPoints = []
        if clearPending {
            pendingUpserts.removeAll()
            pendingDeletes.removeAll()
        }
        status = CollabStatus(
            isActive: false,
            isConnected: false,
            isConnecting: false,
            statusText: "Offline (keluar dari room)"
        )
    }

    func pushUpsert(_ pm: UserPlacemark) {
        guard let cfg = activeConfig else { return }
        let ptDict = placemarkToDict(pm, cfg: cfg)
        let payload: [String: Any] = [
            "type": "upsert",
            "user": cfg.userName,
            "area": cfg.areaName,
            "point": ptDict
        ]
        if let ws = wsTask, status.isConnected, sendJsonDict(payload, over: ws) {
            pendingUpserts.removeValue(forKey: pm.id)
            pendingDeletes.removeValue(forKey: pm.id)
        } else {
            pendingDeletes.removeValue(forKey: pm.id)
            pendingUpserts[pm.id] = ptDict
        }
        updateQueueBadge()
    }

    func pushDelete(pointId: String) {
        guard let cfg = activeConfig else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        let payload: [String: Any] = [
            "type": "delete",
            "pointId": pointId,
            "user": cfg.userName,
            "area": cfg.areaName,
            "deletedAt": nowMs
        ]
        if let ws = wsTask, status.isConnected, sendJsonDict(payload, over: ws) {
            pendingUpserts.removeValue(forKey: pointId)
            pendingDeletes.removeValue(forKey: pointId)
        } else {
            pendingUpserts.removeValue(forKey: pointId)
            pendingDeletes[pointId] = nowMs
        }
        updateQueueBadge()
    }

    func pushManualBatchSync(localPoints: [UserPlacemark]) {
        guard let cfg = activeConfig, let ws = wsTask, status.isConnected else { return }
        sendSyncBatch(localPoints, cfg: cfg, over: ws)
    }

    private func openWebSocket() {
        guard let cfg = activeConfig, shouldStayConnected else { return }
        var base = cfg.serverUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        while base.hasSuffix("/") { base.removeLast() }
        if base.isEmpty { base = defaultCollabServerURL }

        let wsBase: String
        if base.hasPrefix("https://") {
            wsBase = "wss://" + base.dropFirst("https://".count)
        } else if base.hasPrefix("http://") {
            wsBase = "ws://" + base.dropFirst("http://".count)
        } else if base.hasPrefix("wss://") || base.hasPrefix("ws://") {
            wsBase = base
        } else {
            wsBase = "wss://\(base)"
        }

        guard var comps = URLComponents(string: "\(wsBase)/ws") else {
            scheduleReconnect("URL server tidak valid")
            return
        }
        comps.queryItems = [
            URLQueryItem(name: "room", value: cfg.cleanRoomCode),
            URLQueryItem(name: "user", value: cfg.userName),
            URLQueryItem(name: "area", value: cfg.areaName),
            URLQueryItem(name: "device", value: deviceLabel),
            URLQueryItem(name: "clientId", value: clientId)
        ]
        guard let url = comps.url else {
            scheduleReconnect("Gagal menyusun URL WebSocket")
            return
        }

        status.isActive = true
        status.isConnecting = true
        status.statusText = "Menghubungkan ke Room \(cfg.cleanRoomCode)..."

        let task = URLSession.shared.webSocketTask(with: url)
        wsTask = task
        task.resume()

        // Wait for first receive / ping to confirm live socket, then start receive loop
        receiveNextMessage(for: task)
        startPingLoop(for: task)
    }

    private func startPingLoop(for task: URLSessionWebSocketTask) {
        pingTask?.cancel()
        pingTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 25_000_000_000)
                guard let self, self.wsTask === task, self.shouldStayConnected else { break }
                task.sendPing { [weak self] error in
                    if error != nil {
                        Task { @MainActor [weak self] in
                            guard let self, self.wsTask === task else { return }
                            self.handleSocketDisconnected()
                        }
                    }
                }
            }
        }
    }

    private func receiveNextMessage(for task: URLSessionWebSocketTask) {
        task.receive { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.wsTask === task else { return }
                switch result {
                case .success(let message):
                    if !self.status.isConnected, let cfg = self.activeConfig {
                        self.reconnectAttempt = 0
                        self.status.isConnected = true
                        self.status.isConnecting = false
                        self.status.statusText = "LIVE • Room \(cfg.cleanRoomCode)"
                        self.flushPendingAndInitial(over: task, cfg: cfg)
                    }
                    switch message {
                    case .string(let text):
                        self.handleIncomingText(text)
                    case .data(let data):
                        if let text = String(data: data, encoding: .utf8) {
                            self.handleIncomingText(text)
                        }
                    @unknown default:
                        break
                    }
                    self.receiveNextMessage(for: task)

                case .failure:
                    self.handleSocketDisconnected()
                }
            }
        }
    }

    private func handleSocketDisconnected() {
        pingTask?.cancel()
        pingTask = nil
        wsTask = nil
        if shouldStayConnected {
            let queued = pendingUpserts.count + pendingDeletes.count
            let msg = queued > 0
                ? "Offline di lapangan — antre \(queued) perubahan"
                : "Koneksi terputus — menyambung ulang..."
            scheduleReconnect(msg)
        }
    }

    private func scheduleReconnect(_ reason: String) {
        guard shouldStayConnected else { return }
        status.isActive = true
        status.isConnected = false
        status.isConnecting = false
        status.pendingQueueCount = pendingUpserts.count + pendingDeletes.count
        status.statusText = reason

        reconnectTask?.cancel()
        reconnectAttempt += 1
        let delaySec = min(15.0, Double(reconnectAttempt) * 2.0)
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delaySec * 1_000_000_000))
            guard !Task.isCancelled, let self, self.shouldStayConnected else { return }
            self.openWebSocket()
        }
    }

    private func flushPendingAndInitial(over ws: URLSessionWebSocketTask, cfg: CollabConfig) {
        if !pendingInitialLocalPoints.isEmpty {
            let initial = pendingInitialLocalPoints
            pendingInitialLocalPoints = []
            sendSyncBatch(initial, cfg: cfg, over: ws)
        }
        if !pendingUpserts.isEmpty {
            let pts = Array(pendingUpserts.values)
            let payload: [String: Any] = [
                "type": "sync_batch",
                "user": cfg.userName,
                "area": cfg.areaName,
                "points": pts
            ]
            if sendJsonDict(payload, over: ws) {
                pendingUpserts.removeAll()
            }
        }
        if !pendingDeletes.isEmpty {
            let copy = pendingDeletes
            for (ptId, ts) in copy {
                let payload: [String: Any] = [
                    "type": "delete",
                    "pointId": ptId,
                    "user": cfg.userName,
                    "area": cfg.areaName,
                    "deletedAt": ts
                ]
                if sendJsonDict(payload, over: ws) {
                    pendingDeletes.removeValue(forKey: ptId)
                }
            }
        }
        updateQueueBadge()
    }

    private func sendSyncBatch(_ points: [UserPlacemark], cfg: CollabConfig, over ws: URLSessionWebSocketTask) {
        guard !points.isEmpty else { return }
        let arr = points.map { placemarkToDict($0, cfg: cfg) }
        let payload: [String: Any] = [
            "type": "sync_batch",
            "user": cfg.userName,
            "area": cfg.areaName,
            "points": arr
        ]
        _ = sendJsonDict(payload, over: ws)
    }

    @discardableResult
    private func sendJsonDict(_ dict: [String: Any], over ws: URLSessionWebSocketTask) -> Bool {
        guard let data = try? JSONSerialization.data(withJSONObject: dict),
              let text = String(data: data, encoding: .utf8) else { return false }
        ws.send(.string(text)) { _ in }
        return true
    }

    private func handleIncomingText(_ text: String) {
        guard let data = text.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let type = root["type"] as? String else { return }

        switch type {
        case "snapshot":
            let points = ((root["points"] as? [[String: Any]]) ?? []).compactMap(parseRemotePoint)
            let deletedIds = Set((root["deletedIds"] as? [String]) ?? [])
            let members = parseMembers(root["members"] as? [[String: Any]])
            let activity = parseActivityList(root["activity"] as? [[String: Any]])
            status.members = members
            status.activity = activity
            if let cfg = activeConfig {
                status.isConnected = true
                status.isConnecting = false
                status.statusText = "LIVE • Room \(cfg.cleanRoomCode)"
            }
            onRemoteSnapshot?(points, deletedIds)

        case "point_upserted":
            let senderId = (root["senderClientId"] as? String) ?? ""
            let event = (root["event"] as? [String: Any]).flatMap(parseSingleActivity)
            if let ev = event {
                prependActivity(ev)
            }
            if senderId != clientId, let ptObj = root["point"] as? [String: Any], let pt = parseRemotePoint(ptObj) {
                onRemotePointUpserted?(pt, event)
            }

        case "point_deleted":
            let senderId = (root["senderClientId"] as? String) ?? ""
            let ptId = (root["pointId"] as? String) ?? ""
            let event = (root["event"] as? [String: Any]).flatMap(parseSingleActivity)
            if let ev = event {
                prependActivity(ev)
            }
            if senderId != clientId, !ptId.isEmpty {
                onRemotePointDeleted?(ptId, event)
            }

        case "presence":
            status.members = parseMembers(root["members"] as? [[String: Any]])

        default:
            break
        }
    }

    private func prependActivity(_ item: CollabActivityItem) {
        var next = [item] + status.activity.filter { $0.id != item.id }
        if next.count > 40 { next = Array(next.prefix(40)) }
        status.activity = next
    }

    private func updateQueueBadge() {
        status.pendingQueueCount = pendingUpserts.count + pendingDeletes.count
    }

    private func placemarkToDict(_ pm: UserPlacemark, cfg: CollabConfig) -> [String: Any] {
        var attrs = pm.attributes
        let createdBy = pm.collabCreatedBy.isEmpty ? cfg.userName : pm.collabCreatedBy
        let updatedBy = pm.collabUpdatedBy.isEmpty ? cfg.userName : pm.collabUpdatedBy
        let area = pm.collabUpdatedByArea.isEmpty ? cfg.areaName : pm.collabUpdatedByArea
        attrs["collab_created_by"] = createdBy
        attrs["collab_updated_by"] = updatedBy
        attrs["collab_updated_by_area"] = area
        attrs["collab_room_code"] = cfg.cleanRoomCode

        var dict: [String: Any] = [
            "id": pm.id,
            "title": pm.title,
            "description": pm.description,
            "category": pm.category,
            "colorHex": pm.colorHex,
            "symbolId": pm.symbolId,
            "folderPath": pm.folderPath,
            "oreGrade": pm.oreGrade,
            "miningMethod": pm.miningMethod,
            "assayValue": pm.assayValue,
            "attributes": attrs,
            "latitude": pm.latitude,
            "longitude": pm.longitude,
            "createdAt": Int64(pm.createdAt * 1000.0),
            "updatedAt": Int64(pm.updatedAt * 1000.0),
            "createdBy": createdBy,
            "updatedBy": updatedBy,
            "updatedByArea": area
        ]
        if let alt = pm.altitude { dict["altitude"] = alt }
        if let acc = pm.gpsAccuracyMeters { dict["gpsAccuracyMeters"] = acc }
        return dict
    }

    private func parseRemotePoint(_ o: [String: Any]) -> CollabRemotePoint? {
        guard let id = o["id"] as? String, !id.isEmpty,
              let lat = (o["latitude"] as? NSNumber)?.doubleValue,
              let lon = (o["longitude"] as? NSNumber)?.doubleValue else { return nil }
        let rawAttrs = (o["attributes"] as? [String: Any]) ?? [:]
        var attrs: [String: String] = [:]
        for (k, v) in rawAttrs { attrs[k] = "\(v)" }

        let updatedBy = (o["updatedBy"] as? String) ?? attrs["collab_updated_by"] ?? ""
        let createdBy = (o["createdBy"] as? String) ?? attrs["collab_created_by"] ?? updatedBy
        let area = (o["updatedByArea"] as? String) ?? attrs["collab_updated_by_area"] ?? ""
        if !createdBy.isEmpty { attrs["collab_created_by"] = createdBy }
        if !updatedBy.isEmpty { attrs["collab_updated_by"] = updatedBy }
        if !area.isEmpty { attrs["collab_updated_by_area"] = area }

        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        return CollabRemotePoint(
            id: id,
            title: (o["title"] as? String) ?? "Titik GC",
            description: (o["description"] as? String) ?? "",
            category: (o["category"] as? String) ?? "Grade Control",
            colorHex: (o["colorHex"] as? String) ?? "#E53935",
            symbolId: (o["symbolId"] as? String) ?? "red_pin",
            folderPath: (o["folderPath"] as? String) ?? "",
            oreGrade: (o["oreGrade"] as? String) ?? "",
            miningMethod: (o["miningMethod"] as? String) ?? "",
            assayValue: (o["assayValue"] as? String) ?? "",
            attributes: attrs,
            latitude: lat,
            longitude: lon,
            altitude: (o["altitude"] as? NSNumber)?.doubleValue,
            gpsAccuracyMeters: (o["gpsAccuracyMeters"] as? NSNumber)?.doubleValue,
            createdAtMs: (o["createdAt"] as? NSNumber)?.int64Value ?? nowMs,
            updatedAtMs: (o["updatedAt"] as? NSNumber)?.int64Value ?? nowMs,
            createdBy: createdBy,
            updatedBy: updatedBy,
            updatedByArea: area
        )
    }

    private func parseMembers(_ arr: [[String: Any]]?) -> [CollabMember] {
        guard let arr else { return [] }
        return arr.map { o in
            CollabMember(
                clientId: (o["clientId"] as? String) ?? "",
                user: (o["user"] as? String) ?? "Tim",
                area: (o["area"] as? String) ?? "",
                device: (o["device"] as? String) ?? "mobile",
                lat: (o["lat"] as? NSNumber)?.doubleValue,
                lon: (o["lon"] as? NSNumber)?.doubleValue
            )
        }
    }

    private func parseActivityList(_ arr: [[String: Any]]?) -> [CollabActivityItem] {
        guard let arr else { return [] }
        return arr.compactMap(parseSingleActivity)
    }

    private func parseSingleActivity(_ o: [String: Any]) -> CollabActivityItem? {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000.0)
        return CollabActivityItem(
            id: (o["id"] as? String) ?? UUID().uuidString,
            user: (o["user"] as? String) ?? "Tim",
            area: (o["area"] as? String) ?? "",
            action: (o["action"] as? String) ?? "edit",
            pointId: (o["pointId"] as? String) ?? "",
            pointTitle: (o["pointTitle"] as? String) ?? "Titik",
            summary: (o["summary"] as? String) ?? "",
            timestampMs: (o["ts"] as? NSNumber)?.int64Value ?? nowMs
        )
    }
}

