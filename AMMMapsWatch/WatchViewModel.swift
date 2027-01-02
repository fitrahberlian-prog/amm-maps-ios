import AVFoundation
import Combine
import Foundation
import SwiftUI
import WatchKit

// MARK: - Watch Screen Routes & Mining Field Presets (Exact Parity with Wear OS)

enum WatchRoute: Equatable {
    case dashboard
    case mapViewer
    case quickAdd
    case quickTap
    case pointList
    case compassNav
}

struct WatchSymbolChoice: Identifiable, Equatable {
    let id: String
    let label: String
    let colorHex: UInt32
}

enum WatchFieldChoices {
    static let symbols: [WatchSymbolChoice] = [
        WatchSymbolChoice(id: "red_pin", label: "Red Pin", colorHex: 0xE53935),
        WatchSymbolChoice(id: "green_pin", label: "Green Pin", colorHex: 0x2E7D32),
        WatchSymbolChoice(id: "yellow_pin", label: "Yellow Pin", colorHex: 0xFBC02D),
        WatchSymbolChoice(id: "blue_pin", label: "Blue Pin", colorHex: 0x2196F3),
        WatchSymbolChoice(id: "orange_pin", label: "Orange Pin", colorHex: 0xFB8C00),
        WatchSymbolChoice(id: "Alert", label: "Alert", colorHex: 0xF97316),
        WatchSymbolChoice(id: "Parking", label: "Parking", colorHex: 0x38BDF8)
    ]

    static let grades = ["", "SAP 1", "SAP 2", "SAP 3", "Low grade"]
    static let methods = ["", "Selective", "Non Selective"]
}

// MARK: - Watch ViewModel

@MainActor
final class WatchViewModel: ObservableObject {
    @Published var route: WatchRoute = .dashboard
    @Published var batterySaverEnabled: Bool
    @Published var showUtm: Bool = true
    @Published var preferOsmOnWatch: Bool = false
    @Published var focusedMapPoint: WatchSyncedPoint? = nil
    @Published var navTarget: WatchSyncedPoint? = nil
    @Published var isSyncing: Bool = false
    @Published var isSendingPoint: Bool = false
    @Published var statusBanner: String? = nil
    @Published var hapticRadarEnabled: Bool = true
    @Published var isManualAod: Bool = false

    // Quick Add draft fields
    @Published var draftSymbolIdx: Int = 0
    @Published var draftGradeIdx: Int = 0
    @Published var draftMethodIdx: Int = 0
    @Published var draftAssayCenti: Int? = nil

    // Mirrored live sensor & sync states
    @Published private(set) var hasLocationPermission: Bool = false
    @Published private(set) var gpsFix: WatchGpsFix? = nil
    @Published private(set) var elevation: WatchElevationSnapshot = WatchElevationSnapshot()
    @Published private(set) var azimuthDeg: Double? = nil
    @Published private(set) var isAcquiringSingleFix: Bool = false
    @Published private(set) var mapState: WatchSyncedMapState = WatchSyncedMapState()
    @Published private(set) var mapImage: WatchSyncedMapImage? = nil
    @Published private(set) var detailTile: WatchSyncedDetailTile? = nil
    @Published private(set) var isPhoneReachable: Bool = false
    @Published private(set) var geofenceAlert: WatchGeofenceAlert? = nil

    let locationManager = WatchLocationCompassManager()
    let syncManager = WatchSyncManager()
    let osmTileStore = WatchOsmTileStore()

    private let speechSynthesizer = AVSpeechSynthesizer()
    private var cancellables = Set<AnyCancellable>()
    private var bannerTask: Task<Void, Never>?
    private var panicLoopTask: Task<Void, Never>?
    private var lastRadarPulseTime: Date = .distantPast
    private var isForeground: Bool = true
    private var isLuminanceReduced: Bool = false

    private static let batterySaverKey = "amm_watch_battery_saver"
    private static let lastRouteMapKey = "amm_watch_last_route_map"

    var draftSymbol: WatchSymbolChoice {
        WatchFieldChoices.symbols[draftSymbolIdx % WatchFieldChoices.symbols.sizeSafe]
    }
    var draftGrade: String {
        WatchFieldChoices.grades[draftGradeIdx % WatchFieldChoices.grades.sizeSafe]
    }
    var draftMethod: String {
        WatchFieldChoices.methods[draftMethodIdx % WatchFieldChoices.methods.sizeSafe]
    }
    var draftAssayText: String {
        draftAssayCenti.map { String(format: "%.2f", Double($0) / 100.0) } ?? ""
    }

    var hasActiveGeoPdfImage: Bool {
        guard let img = mapImage else { return false }
        if mapState.hasMap && mapState.isOsm { return false }
        return mapState.mapId.isEmpty || img.mapId == mapState.mapId
    }

    init() {
        let savedEco = UserDefaults.standard.bool(forKey: Self.batterySaverKey)
        self.batterySaverEnabled = savedEco
        self.hasLocationPermission = locationManager.hasLocationPermission

        syncManager.activate()
        bindStreams()
        startUnsafeRadiusPanicLoop()

        if !savedEco && UserDefaults.standard.bool(forKey: Self.lastRouteMapKey) {
            self.route = .mapViewer
        }

        if !savedEco {
            refreshSync(silent: true)
        }
    }

    private func bindStreams() {
        locationManager.$authorizationStatus
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.hasLocationPermission = self.locationManager.hasLocationPermission
                self.applySmartPowerState()
            }
            .store(in: &cancellables)

        locationManager.$gpsFix
            .receive(on: DispatchQueue.main)
            .sink { [weak self] fix in
                guard let self else { return }
                self.gpsFix = fix
                if self.route == .compassNav, self.hapticRadarEnabled, !self.batterySaverEnabled,
                   let gps = fix, let tgt = self.navTarget {
                    let dist = WatchGeoMath.distanceMeters(
                        lat1: gps.latitude, lon1: gps.longitude,
                        lat2: tgt.latitude, lon2: tgt.longitude
                    )
                    self.maybePulseHapticRadar(distanceMeters: dist)
                }
            }
            .store(in: &cancellables)

        locationManager.$elevation
            .receive(on: DispatchQueue.main)
            .assign(to: &$elevation)

        locationManager.$azimuthDeg
            .receive(on: DispatchQueue.main)
            .assign(to: &$azimuthDeg)

        locationManager.$isAcquiringSingleFix
            .receive(on: DispatchQueue.main)
            .assign(to: &$isAcquiringSingleFix)

        syncManager.$mapState
            .receive(on: DispatchQueue.main)
            .sink { [weak self] st in
                guard let self else { return }
                self.mapState = st
                if let curNav = self.navTarget {
                    if curNav.id == "stakeout_active" {
                        self.navTarget = st.stakeoutTarget ?? curNav
                    } else if let updated = st.points.first(where: { $0.id == curNav.id }) {
                        self.navTarget = updated
                    }
                }
            }
            .store(in: &cancellables)

        syncManager.$mapImage
            .receive(on: DispatchQueue.main)
            .assign(to: &$mapImage)

        syncManager.$detailTile
            .receive(on: DispatchQueue.main)
            .assign(to: &$detailTile)

        syncManager.$isPhoneReachable
            .receive(on: DispatchQueue.main)
            .assign(to: &$isPhoneReachable)

        syncManager.$geofenceAlert
            .receive(on: DispatchQueue.main)
            .sink { [weak self] alert in
                guard let self else { return }
                let valid = (alert?.isInside == true) ? alert : nil
                self.geofenceAlert = valid
                if valid != nil {
                    self.triggerPanicHaptic()
                    self.speakUnsafeRadiusWarning()
                } else {
                    self.speechSynthesizer.stopSpeaking(at: .immediate)
                }
            }
            .store(in: &cancellables)
    }

    // MARK: - Scene Lifecycle, AOD & Battery Saver Power Management

    func onScenePhaseChanged(_ phase: ScenePhase) {
        isForeground = (phase == .active)
        if isForeground {
            if !batterySaverEnabled {
                refreshSync(silent: true)
            } else {
                locationManager.seedLastKnownLocation()
            }
        }
        applySmartPowerState()
    }

    func onLuminanceReducedChanged(_ reduced: Bool) {
        isLuminanceReduced = reduced
        applySmartPowerState()
    }

    func exitManualAod() {
        isManualAod = false
        applySmartPowerState()
    }

    func enterManualAod() {
        isManualAod = true
        applySmartPowerState()
    }

    func applySmartPowerState() {
        if !isForeground || batterySaverEnabled || isLuminanceReduced || isManualAod {
            locationManager.stopCompass()
            if !isAcquiringSingleFix {
                locationManager.stopGps()
                locationManager.stopBarometer()
            }
            return
        }

        let needsCompass = (route == .mapViewer || route == .compassNav)
        if needsCompass {
            locationManager.startCompass()
        } else {
            locationManager.stopCompass()
        }

        if hasLocationPermission {
            locationManager.startGps()
        } else {
            locationManager.startBarometer()
        }
    }

    func toggleBatterySaver() {
        let next = !batterySaverEnabled
        batterySaverEnabled = next
        UserDefaults.standard.set(next, forKey: Self.batterySaverKey)

        if next {
            isManualAod = false
            if route == .mapViewer || route == .compassNav || route == .pointList {
                route = .dashboard
                focusedMapPoint = nil
            }
            syncManager.clearDetailTile()
            locationManager.stopCompass()
            locationManager.stopGps()
            locationManager.stopBarometer()
            showBanner("Hemat Baterai AKTIF (GPS manual, peta & kompas nonaktif)")
        } else {
            applySmartPowerState()
            refreshSync(silent: true)
            showBanner("Mode Penuh aktif (Peta, Kompas & Live GPS)")
        }
    }

    func requestLocationPermission() {
        locationManager.requestPermission()
    }

    func requestOneShotGps() {
        guard hasLocationPermission else {
            locationManager.requestPermission()
            showBanner("Izinkan GPS jam terlebih dahulu")
            return
        }
        locationManager.requestSingleFix()
        showBanner("Mengambil posisi & elevasi GPS sekali...")
    }

    // MARK: - Navigation

    func navigateTo(_ target: WatchRoute) {
        if batterySaverEnabled && (target == .mapViewer || target == .compassNav || target == .pointList) {
            showBanner("Nonaktifkan Hemat Baterai dulu")
            return
        }
        route = target
        applySmartPowerState()
    }

    func openMapViewer(focusPoint: WatchSyncedPoint? = nil) {
        if batterySaverEnabled {
            showBanner("Peta nonaktif saat Hemat Baterai")
            return
        }
        focusedMapPoint = focusPoint
        if mapState.isOsm { preferOsmOnWatch = true }
        route = .mapViewer
        UserDefaults.standard.set(true, forKey: Self.lastRouteMapKey)
        applySmartPowerState()
        if !hasActiveGeoPdfImage && !mapState.isOsm {
            refreshSync(silent: true)
        }
    }

    func openCompassNav(_ point: WatchSyncedPoint) {
        if batterySaverEnabled {
            showBanner("Kompas nonaktif saat Hemat Baterai")
            return
        }
        navTarget = point
        route = .compassNav
        applySmartPowerState()
    }

    func goBack() {
        switch route {
        case .dashboard:
            break
        case .compassNav:
            route = .pointList
        case .mapViewer, .quickAdd, .quickTap, .pointList:
            if route == .mapViewer {
                UserDefaults.standard.set(false, forKey: Self.lastRouteMapKey)
            }
            syncManager.clearDetailTile()
            focusedMapPoint = nil
            route = .dashboard
        }
        applySmartPowerState()
    }

    // MARK: - Draft Controls

    func toggleCoordFormat() { showUtm.toggle() }
    func toggleWatchMapMode() { preferOsmOnWatch.toggle() }
    func toggleHapticRadar() { hapticRadarEnabled.toggle() }

    func cycleSymbol() { draftSymbolIdx = (draftSymbolIdx + 1) % WatchFieldChoices.symbols.count }
    func cycleGrade() { draftGradeIdx = (draftGradeIdx + 1) % WatchFieldChoices.grades.count }
    func cycleMethod() { draftMethodIdx = (draftMethodIdx + 1) % WatchFieldChoices.methods.count }

    func adjustAssay(_ deltaCenti: Int) {
        if let cur = draftAssayCenti {
            draftAssayCenti = max(50, min(350, cur + deltaCenti))
        } else {
            draftAssayCenti = deltaCenti > 0 ? 170 : 150
        }
    }

    func clearAssay() { draftAssayCenti = nil }

    // MARK: - Sync & Point Logging

    func refreshSync(silent: Bool = false) {
        isSyncing = true
        syncManager.requestSyncFromPhone { [weak self] ok in
            guard let self else { return }
            self.isSyncing = false
            if !silent {
                self.showBanner(ok ? "Sinkronisasi diminta ke iPhone" : (self.isPhoneReachable ? "iPhone terhubung" : "iPhone belum terjangkau"))
            }
        }
    }

    func requestHighResMapTile(mapId: String, left: Double, top: Double, right: Double, bottom: Double) {
        guard !batterySaverEnabled else { return }
        syncManager.requestHighResMapTile(mapId: mapId, left: left, top: top, right: right, bottom: bottom)
    }

    func clearHighResTile() {
        syncManager.clearDetailTile()
    }

    func quickMarkCurrentGps() {
        submitPoint(useDraftAttributes: false, overrideLatLon: nil)
    }

    func quickMarkFromMap(lat: Double, lon: Double) {
        submitPoint(useDraftAttributes: false, overrideLatLon: (lat, lon))
    }

    func submitDraftPoint() {
        submitPoint(useDraftAttributes: true, overrideLatLon: nil)
    }

    func quickTapTag(presetLabel: String, symbolId: String) {
        guard let gps = gpsFix else {
            if hasLocationPermission { requestOneShotGps() }
            showBanner("Mengunci GPS jam... coba lagi")
            return
        }
        let grade = (presetLabel == "Hazard") ? "" : presetLabel
        let title = "\(presetLabel) #\(mapState.totalPointCount + 1)"
        let payload = WatchPointPayload(
            mapId: mapState.mapId,
            title: title,
            description: "Quick Tap Apple Watch",
            symbolId: symbolId,
            oreGrade: grade,
            miningMethod: "",
            assayValue: "",
            latitude: gps.latitude,
            longitude: gps.longitude,
            altitude: elevation.elevationMeters ?? gps.altitude,
            accuracyMeters: gps.accuracyMeters > 0 ? gps.accuracyMeters : nil
        )
        isSendingPoint = true
        syncManager.sendPointToPhone(payload) { [weak self] res in
            guard let self else { return }
            self.isSendingPoint = false
            self.playConfirmHaptic()
            self.showBanner(res == .sentImmediately ? "\(title) tersimpan" : "\(title) antre kirim ke iPhone")
        }
    }

    private func submitPoint(useDraftAttributes: Bool, overrideLatLon: (Double, Double)?) {
        let targetLat: Double
        let targetLon: Double
        let targetAlt: Double?
        let targetAcc: Double?

        if let ov = overrideLatLon {
            targetLat = ov.0
            targetLon = ov.1
            targetAlt = elevation.elevationMeters ?? gpsFix?.altitude
            targetAcc = nil
        } else {
            guard let gps = gpsFix else {
                if batterySaverEnabled && hasLocationPermission {
                    requestOneShotGps()
                    showBanner("Mengambil GPS dulu... ketuk lagi")
                } else {
                    showBanner("Tunggu sinyal GPS jam terkunci")
                }
                return
            }
            targetLat = gps.latitude
            targetLon = gps.longitude
            targetAlt = elevation.elevationMeters ?? gps.altitude
            targetAcc = gps.accuracyMeters > 0 ? gps.accuracyMeters : nil
        }

        guard !isSendingPoint else { return }
        isSendingPoint = true

        let nextNum = mapState.totalPointCount + 1
        let symbolId = useDraftAttributes ? draftSymbol.id : "red_pin"
        let grade = useDraftAttributes ? draftGrade : ""
        let method = useDraftAttributes ? draftMethod : ""
        let assay = useDraftAttributes ? draftAssayText : ""

        let title: String = {
            if !grade.isEmpty {
                return assay.isEmpty ? grade : "\(grade) (\(assay))"
            }
            return "Watch #\(nextNum)"
        }()

        var desc = overrideLatLon != nil ? "Ditandai dari Peta Apple Watch" : "Dicatat via Apple Watch"
        if let alt = targetAlt {
            let src = elevation.source == .none ? "GPS" : elevation.source.shortLabel
            desc += String(format: " • Elev %.1fm (%@)", alt, src)
        }
        if let acc = targetAcc, acc > 0 {
            desc += " • ±\(Int(acc))m"
        }

        let payload = WatchPointPayload(
            mapId: mapState.mapId,
            title: title,
            description: desc,
            symbolId: symbolId,
            oreGrade: grade,
            miningMethod: method,
            assayValue: assay,
            latitude: targetLat,
            longitude: targetLon,
            altitude: targetAlt,
            accuracyMeters: targetAcc
        )

        syncManager.sendPointToPhone(payload) { [weak self] res in
            guard let self else { return }
            self.isSendingPoint = false
            switch res {
            case .sentImmediately:
                self.playConfirmHaptic()
                self.showBanner("Terkirim ke iPhone: \(title)")
                if useDraftAttributes {
                    self.route = .dashboard
                    self.applySmartPowerState()
                }
            case .queuedOffline:
                self.playConfirmHaptic()
                self.showBanner("Disimpan (antre kirim ke iPhone)")
                if useDraftAttributes {
                    self.route = .dashboard
                    self.applySmartPowerState()
                }
            case .failed:
                self.showBanner("Gagal mengirim titik")
            }
        }
    }

    func focusPointOnPhone(_ point: WatchSyncedPoint?) {
        guard let target = point ?? navTarget else { return }
        syncManager.sendFocusPointToPhone(mapId: mapState.mapId, pointId: target.id) { [weak self] ok in
            guard let self else { return }
            if ok {
                self.playConfirmHaptic()
                self.showBanner("Membuka titik di layar iPhone")
            } else {
                self.showBanner("iPhone belum terjangkau")
            }
        }
    }

    // MARK: - Unsafe Radius Panic Vibration & TTS + Haptic Radar

    func dismissGeofenceAlert() {
        speechSynthesizer.stopSpeaking(at: .immediate)
        syncManager.dismissGeofenceAlert()
        geofenceAlert = nil
    }

    private func startUnsafeRadiusPanicLoop() {
        panicLoopTask?.cancel()
        panicLoopTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_100_000_000)
                tick += 1
                guard let self else { return }
                if let alert = self.geofenceAlert, alert.isInside {
                    self.triggerPanicHaptic()
                    if tick % 4 == 0 {
                        self.speakUnsafeRadiusWarning()
                    }
                }
            }
        }
    }

    private func triggerPanicHaptic() {
        WKInterfaceDevice.current().play(.notification)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            WKInterfaceDevice.current().play(.failure)
        }
    }

    private func speakUnsafeRadiusWarning() {
        let utterance = AVSpeechUtterance(string: "Anda berada di zona tidak aman")
        utterance.voice = AVSpeechSynthesisVoice(language: "id-ID") ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = 0.52
        speechSynthesizer.stopSpeaking(at: .immediate)
        speechSynthesizer.speak(utterance)
    }

    private func maybePulseHapticRadar(distanceMeters: Double) {
        guard distanceMeters <= 25.0 else { return }
        let interval: TimeInterval
        if distanceMeters < 2.0 { interval = 0.7 }
        else if distanceMeters < 6.0 { interval = 1.2 }
        else if distanceMeters < 15.0 { interval = 2.0 }
        else { interval = 3.2 }

        let now = Date()
        guard now.timeIntervalSince(lastRadarPulseTime) >= interval else { return }
        lastRadarPulseTime = now
        WKInterfaceDevice.current().play(distanceMeters < 2.0 ? .success : .directionUp)
    }

    private func playConfirmHaptic() {
        guard !batterySaverEnabled else { return }
        WKInterfaceDevice.current().play(.success)
    }

    func showBanner(_ message: String) {
        statusBanner = message
        bannerTask?.cancel()
        bannerTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard let self, !Task.isCancelled else { return }
            if self.statusBanner == message {
                self.statusBanner = nil
            }
        }
    }
}

private extension Array {
    var sizeSafe: Int { Swift.max(1, count) }
}
