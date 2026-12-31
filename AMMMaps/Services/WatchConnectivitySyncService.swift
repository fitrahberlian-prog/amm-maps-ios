import Foundation
import PDFKit
import UIKit
import WatchConnectivity

/// iPhone <-> Apple Watch bidirectional WatchConnectivity bridge.
/// Automatically no-ops on iPad (where WCSession.isSupported() is false).
final class WatchConnectivitySyncService: NSObject, ObservableObject {
    static let shared = WatchConnectivitySyncService()

    @Published private(set) var isWatchPaired: Bool = false
    @Published private(set) var isWatchAppInstalled: Bool = false
    @Published private(set) var isWatchReachable: Bool = false

    private weak var viewModel: MapViewModel?
    private var lastTransferredMapId: String = ""
    private var lastContextMapJson: String = ""
    private var lastContextGeofenceJson: String = ""
    private let renderQueue = DispatchQueue(label: "com.amm.maps.watch.render", qos: .utility)

    private override init() {
        super.init()
    }

    func attach(viewModel: MapViewModel) {
        self.viewModel = viewModel
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        if session.delegate == nil {
            session.delegate = self
            session.activate()
        } else {
            refreshSessionFlags(session)
        }
    }

    func forceSyncNow() {
        guard WCSession.isSupported() else { return }
        lastTransferredMapId = ""
        Task { @MainActor [weak self] in
            guard let self, let vm = self.viewModel else { return }
            self.pushMapState(from: vm, includeMapImage: true)
        }
    }

    @MainActor
    func pushMapState(from vm: MapViewModel, includeMapImage: Bool = false) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }

        let state = buildSyncedMapState(from: vm)
        guard let data = try? JSONEncoder().encode(state),
              let jsonStr = String(data: data, encoding: .utf8) else { return }

        lastContextMapJson = jsonStr
        publishApplicationContext(session: session)

        if session.isReachable {
            session.sendMessage([WatchProtocolKeys.mapStateJson: jsonStr], replyHandler: nil, errorHandler: nil)
        }

        if let map = vm.activeMap, !map.isOsmMap {
            let shouldSendImg = includeMapImage || (lastTransferredMapId != map.id)
            if shouldSendImg {
                lastTransferredMapId = map.id
                let filePath = map.filePath
                let mapId = map.id
                let isTiff = map.isRasterTiff
                renderQueue.async { [weak self] in
                    self?.renderAndTransferBaseMapImage(filePath: filePath, mapId: mapId, isTiff: isTiff)
                }
            }
        }
    }

    @MainActor
    func pushGeofenceAlert(_ alert: GeofenceAlertState?) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }

        let wire = WatchGeofenceAlert(
            zoneName: alert?.zoneName ?? "",
            kind: alert?.kind.rawValue ?? "",
            isInside: alert?.isInside ?? false,
            distanceMeters: alert?.distanceToEdgeMeters ?? 9999.0,
            timestampMs: Date().timeIntervalSince1970 * 1000.0
        )
        guard let data = try? JSONEncoder().encode(wire),
              let jsonStr = String(data: data, encoding: .utf8) else { return }

        lastContextGeofenceJson = jsonStr
        publishApplicationContext(session: session)

        if session.isReachable {
            session.sendMessage([
                WatchProtocolKeys.action: WatchProtocolKeys.actionGeofenceAlert,
                WatchProtocolKeys.geofenceAlertJson: jsonStr
            ], replyHandler: nil, errorHandler: nil)
        }
    }

    private func publishApplicationContext(session: WCSession) {
        var ctx: [String: Any] = [
            WatchProtocolKeys.updatedAt: Date().timeIntervalSince1970
        ]
        if !lastContextMapJson.isEmpty {
            ctx[WatchProtocolKeys.mapStateJson] = lastContextMapJson
        }
        if !lastContextGeofenceJson.isEmpty {
            ctx[WatchProtocolKeys.geofenceAlertJson] = lastContextGeofenceJson
        }
        try? session.updateApplicationContext(ctx)
    }

    @MainActor
    private func buildSyncedMapState(from vm: MapViewModel) -> WatchSyncedMapState {
        let map = vm.activeMap
        let utmPref = vm.effectiveUtmZone(for: nil)

        var affine: WatchGeoPdfAffine? = nil
        if let m = map, !m.isOsmMap, m.transform.isGeoreferenced {
            let t = m.transform
            affine = WatchGeoPdfAffine(a0: t.a0, a1: t.a1, a2: t.a2, b0: t.b0, b1: t.b1, b2: t.b2)
        }

        let syncedPoints: [WatchSyncedPoint] = vm.placemarks.prefix(150).map { pm in
            WatchSyncedPoint(
                id: pm.id,
                title: pm.title,
                description: pm.description,
                symbolId: pm.symbolId,
                colorHex: pm.colorHex,
                oreGrade: pm.oreGrade,
                miningMethod: pm.miningMethod,
                assayValue: pm.assayValue,
                latitude: pm.latitude,
                longitude: pm.longitude,
                altitude: pm.altitude,
                pageX: pm.pageX,
                pageY: pm.pageY
            )
        }

        var stakeoutSynced: WatchSyncedPoint? = nil
        if let st = vm.stakeoutTarget {
            let pagePt = (map != nil && !(map?.isOsmMap ?? true))
                ? map?.transform.geoToPage(lat: st.geoPoint.latitude, lon: st.geoPoint.longitude)
                : nil
            stakeoutSynced = WatchSyncedPoint(
                id: "stakeout_active",
                title: st.label,
                description: st.inputSummary,
                symbolId: "orange_pin",
                colorHex: "#F97316",
                oreGrade: "",
                miningMethod: "",
                assayValue: "",
                latitude: st.geoPoint.latitude,
                longitude: st.geoPoint.longitude,
                altitude: st.geoPoint.altitude,
                pageX: pagePt?.x,
                pageY: pagePt?.y
            )
        }

        let center = map?.transform.centerGeo()
            ?? vm.crosshairGeo
            ?? vm.gpsState.geoPoint
            ?? vm.placemarks.first.map { GeoPoint(latitude: $0.latitude, longitude: $0.longitude) }

        return WatchSyncedMapState(
            hasMap: map != nil,
            mapId: map?.id ?? "",
            mapName: map?.name ?? "Belum ada peta",
            isOsm: map?.isOsmMap ?? true,
            isGeoreferenced: map?.transform.isGeoreferenced ?? false,
            centerLat: center?.latitude,
            centerLon: center?.longitude,
            geoPdfAffine: affine,
            utmZoneId: vm.selectedUtmZone.id,
            utmZoneShort: utmPref.shortCode,
            totalPointCount: vm.placemarks.count,
            updatedAt: Date().timeIntervalSince1970,
            points: syncedPoints,
            stakeoutTarget: stakeoutSynced
        )
    }

    // MARK: - GeoPDF / Raster Rendering for Apple Watch (Base + On-Demand High-Res Detail Tile)

    private func renderAndTransferBaseMapImage(filePath: String, mapId: String, isTiff: Bool) {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated, session.isPaired else { return }

        guard let jpegData = renderMapRegionJpeg(
            filePath: filePath,
            isTiff: isTiff,
            normRect: CGRect(x: 0, y: 0, width: 1, height: 1),
            maxEdgePx: 1100,
            jpegQuality: 0.72
        ) else { return }

        let tempUrl = FileManager.default.temporaryDirectory.appendingPathComponent("watch_map_\(mapId).jpg")
        do {
            try jpegData.write(to: tempUrl, options: .atomic)
            // Cancel stale pending map image transfers
            for transfer in session.outstandingFileTransfers {
                if (transfer.file.metadata?[WatchProtocolKeys.fileType] as? String) == WatchProtocolKeys.fileTypeMapImage {
                    transfer.cancel()
                }
            }
            session.transferFile(tempUrl, metadata: [
                WatchProtocolKeys.fileType: WatchProtocolKeys.fileTypeMapImage,
                WatchProtocolKeys.mapId: mapId,
                WatchProtocolKeys.updatedAt: Date().timeIntervalSince1970
            ])
        } catch {
            // Silently ignore transient transfer error
        }
    }

    private func renderMapRegionJpeg(
        filePath: String,
        isTiff: Bool,
        normRect: CGRect,
        maxEdgePx: Int,
        jpegQuality: CGFloat
    ) -> Data? {
        let url = URL(fileURLWithPath: filePath)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }

        let clampedLeft = max(0.0, min(0.98, normRect.minX))
        let clampedTop = max(0.0, min(0.98, normRect.minY))
        let clampedW = max(0.02, min(1.0 - clampedLeft, normRect.width))
        let clampedH = max(0.02, min(1.0 - clampedTop, normRect.height))

        if isTiff {
            guard let img = UIImage(contentsOfFile: url.path), let cgImg = img.cgImage else { return nil }
            let cropRect = CGRect(
                x: CGFloat(cgImg.width) * clampedLeft,
                y: CGFloat(cgImg.height) * clampedTop,
                width: CGFloat(cgImg.width) * clampedW,
                height: CGFloat(cgImg.height) * clampedH
            ).integral
            guard let cropped = cgImg.cropping(to: cropRect) else { return nil }
            let aspect = CGFloat(cropped.width) / max(1.0, CGFloat(cropped.height))
            let targetSize: CGSize = aspect >= 1.0
                ? CGSize(width: CGFloat(maxEdgePx), height: max(64, CGFloat(maxEdgePx) / aspect))
                : CGSize(width: max(64, CGFloat(maxEdgePx) * aspect), height: CGFloat(maxEdgePx))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            let renderer = UIGraphicsImageRenderer(size: targetSize, format: format)
            let out = renderer.image { _ in
                UIImage(cgImage: cropped).draw(in: CGRect(origin: .zero, size: targetSize))
            }
            return out.jpegData(compressionQuality: jpegQuality)
        } else {
            guard let doc = PDFDocument(url: url), let page = doc.page(at: 0) else { return nil }
            let box = page.bounds(for: .mediaBox)
            guard box.width > 1, box.height > 1 else { return nil }

            let regionW = box.width * clampedW
            let regionH = box.height * clampedH
            let scale = min(CGFloat(maxEdgePx) / max(1, regionW), CGFloat(maxEdgePx) / max(1, regionH))
            let outW = max(64, Int((regionW * scale).rounded()))
            let outH = max(64, Int((regionH * scale).rounded()))

            let format = UIGraphicsImageRendererFormat()
            format.scale = 1.0
            format.opaque = true
            let renderer = UIGraphicsImageRenderer(size: CGSize(width: outW, height: outH), format: format)
            let rendered = renderer.image { ctx in
                UIColor.white.setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: outW, height: outH))

                let cg = ctx.cgContext
                cg.saveGState()
                // Flip UIKit Y-down to PDF Y-up coordinate system
                cg.translateBy(x: 0, y: CGFloat(outH))
                cg.scaleBy(x: scale, y: -scale)

                let pdfCropMinX = box.minX + box.width * clampedLeft
                let pdfCropMaxY = box.maxY - box.height * clampedTop
                let pdfCropMinY = pdfCropMaxY - regionH
                cg.translateBy(x: -pdfCropMinX, y: -pdfCropMinY)

                page.draw(with: .mediaBox, to: cg)
                cg.restoreGState()
            }
            return rendered.jpegData(compressionQuality: jpegQuality)
        }
    }

    // MARK: - Incoming Watch Commands

    private func handleIncomingPointPayload(jsonStr: String) {
        guard let data = jsonStr.data(using: .utf8),
              let payload = try? JSONDecoder().decode(WatchPointPayload.self, from: data) else { return }

        Task { @MainActor [weak self] in
            guard let self, let vm = self.viewModel else { return }
            let targetMap = (vm.activeMap?.id == payload.mapId ? vm.activeMap : nil)
                ?? vm.maps.first(where: { $0.id == payload.mapId })
                ?? vm.activeMap
                ?? vm.maps.first

            guard let map = targetMap else {
                vm.showToast("Apple Watch mengirim titik, buat/buka peta dulu di iPhone.")
                return
            }

            let sym = AvenzaSymbolCatalog.byId(payload.symbolId)
            let pagePt = map.isOsmMap ? nil : map.transform.geoToPage(lat: payload.latitude, lon: payload.longitude)
            let now = Date().timeIntervalSince1970
            let record = UserPlacemark(
                id: payload.id,
                mapId: map.id,
                title: payload.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Watch Pin" : payload.title,
                description: payload.description,
                category: "Apple Watch",
                colorHex: sym.fallbackColorHex,
                symbolId: sym.id,
                sourceLayerId: nil,
                folderPath: "",
                oreGrade: payload.oreGrade,
                miningMethod: payload.miningMethod,
                assayValue: payload.assayValue,
                attributes: ["source": "Apple Watch"],
                latitude: payload.latitude,
                longitude: payload.longitude,
                altitude: payload.altitude,
                pageX: pagePt?.x,
                pageY: pagePt?.y,
                gpsAccuracyMeters: payload.accuracyMeters,
                photoPath: nil,
                createdAt: now,
                updatedAt: now
            )

            MapRepository.shared.upsertPlacemark(record)
            if vm.activeMap?.id == map.id {
                vm.placemarks = MapRepository.shared.listPlacemarks(for: map.id)
            }
            vm.refreshMaps()
            vm.showToast("Titik dari Apple Watch disimpan: \(record.title)")
            self.pushMapState(from: vm, includeMapImage: false)
        }
    }

    private func handleFocusPoint(mapId: String, pointId: String) {
        Task { @MainActor [weak self] in
            guard let self, let vm = self.viewModel else { return }
            if !mapId.isEmpty, vm.activeMap?.id != mapId,
               let m = vm.maps.first(where: { $0.id == mapId }) {
                vm.openMap(m)
            }
            if pointId == "stakeout_active", let st = vm.stakeoutTarget {
                vm.jumpToGeo(st.geoPoint)
                vm.showToast("Fokus Stakeout dari Apple Watch: \(st.label)")
                return
            }
            if let pm = vm.placemarks.first(where: { $0.id == pointId }) {
                vm.selectedPlacemark = pm
                vm.jumpToGeo(GeoPoint(latitude: pm.latitude, longitude: pm.longitude, altitude: pm.altitude))
                vm.showToast("Fokus dari Apple Watch: \(pm.title)")
            }
        }
    }

    private func handleTileRequest(jsonStr: String, replyHandler: @escaping ([String: Any]) -> Void) {
        guard let data = jsonStr.data(using: .utf8),
              let req = try? JSONDecoder().decode(WatchTileRequest.self, from: data) else {
            replyHandler([:])
            return
        }

        Task { @MainActor [weak self] in
            guard let self, let vm = self.viewModel else {
                replyHandler([:])
                return
            }
            let targetMap = (vm.activeMap?.id == req.mapId ? vm.activeMap : nil)
                ?? vm.maps.first(where: { $0.id == req.mapId })
            guard let map = targetMap, !map.isOsmMap else {
                replyHandler([:])
                return
            }

            let filePath = map.filePath
            let isTiff = map.isRasterTiff
            let rect = CGRect(
                x: req.left,
                y: req.top,
                width: max(0.02, req.right - req.left),
                height: max(0.02, req.bottom - req.top)
            )
            let sizePx = max(256, min(560, req.sizePx))

            self.renderQueue.async {
                guard let jpeg = self.renderMapRegionJpeg(
                    filePath: filePath,
                    isTiff: isTiff,
                    normRect: rect,
                    maxEdgePx: sizePx,
                    jpegQuality: 0.78
                ) else {
                    replyHandler([:])
                    return
                }
                let meta = WatchTileResponseMeta(
                    mapId: req.mapId,
                    left: req.left,
                    top: req.top,
                    right: req.right,
                    bottom: req.bottom
                )
                let metaStr = (try? JSONEncoder().encode(meta)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
                replyHandler([
                    WatchProtocolKeys.tileResponseMetaJson: metaStr,
                    WatchProtocolKeys.tileResponseJpeg: jpeg
                ])
            }
        }
    }

    private func refreshSessionFlags(_ session: WCSession) {
        DispatchQueue.main.async {
            self.isWatchPaired = session.isPaired
            self.isWatchAppInstalled = session.isWatchAppInstalled
            self.isWatchReachable = session.isReachable
        }
    }
}

extension WatchConnectivitySyncService: WCSessionDelegate {
    func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        refreshSessionFlags(session)
        if activationState == .activated {
            Task { @MainActor [weak self] in
                guard let self, let vm = self.viewModel else { return }
                self.pushMapState(from: vm, includeMapImage: true)
            }
        }
    }

    func sessionDidBecomeInactive(_ session: WCSession) {
        refreshSessionFlags(session)
    }

    func sessionDidDeactivate(_ session: WCSession) {
        refreshSessionFlags(session)
        session.activate()
    }

    func sessionReachabilityDidChange(_ session: WCSession) {
        refreshSessionFlags(session)
        if session.isReachable {
            Task { @MainActor [weak self] in
                guard let self, let vm = self.viewModel else { return }
                self.pushMapState(from: vm, includeMapImage: false)
            }
        }
    }

    func sessionWatchStateDidChange(_ session: WCSession) {
        refreshSessionFlags(session)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        processIncomingDictionary(message, replyHandler: nil)
    }

    func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        processIncomingDictionary(message, replyHandler: replyHandler)
    }

    func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        processIncomingDictionary(userInfo, replyHandler: nil)
    }

    private func processIncomingDictionary(_ dict: [String: Any], replyHandler: (([String: Any]) -> Void)?) {
        let action = (dict[WatchProtocolKeys.action] as? String) ?? ""
        switch action {
        case WatchProtocolKeys.actionRequestSync:
            Task { @MainActor [weak self] in
                guard let self, let vm = self.viewModel else { return }
                self.pushMapState(from: vm, includeMapImage: true)
                replyHandler?(["ok": true])
            }
        case WatchProtocolKeys.actionAddPoint:
            if let json = dict[WatchProtocolKeys.pointPayloadJson] as? String {
                handleIncomingPointPayload(jsonStr: json)
            }
            replyHandler?(["ok": true])
        case WatchProtocolKeys.actionFocusPoint:
            let mapId = (dict[WatchProtocolKeys.mapId] as? String) ?? ""
            let pointId = (dict[WatchProtocolKeys.pointId] as? String) ?? ""
            handleFocusPoint(mapId: mapId, pointId: pointId)
            replyHandler?(["ok": true])
        case WatchProtocolKeys.actionRequestMapTile:
            if let json = dict[WatchProtocolKeys.tileRequestJson] as? String, let reply = replyHandler {
                handleTileRequest(jsonStr: json, replyHandler: reply)
            } else {
                replyHandler?([:])
            }
        default:
            replyHandler?([:])
        }
    }
}
