import Combine
import Foundation
import PDFKit
import SwiftUI
import UIKit

enum ExportDestination: Equatable {
    case saveToDevice
    case airDrop
    case whatsApp
    case otherPlatforms
}

struct PendingExportPayload: Identifiable, Equatable {
    let id = UUID()
    let url: URL
    let destination: ExportDestination
}

struct PendingSurpacDtmCompanion: Identifiable, Equatable {
    let id = UUID()
    let layerId: String
    let displayName: String
    let stagedDtmURL: URL
    let suggestedStrName: String
    let utmZone: IndonesiaUtmZone
}

/// Main application ViewModel (Universal iPhone Android-parity + iPad Pro QGIS & 3D Mining Studio v4.1.0).
@MainActor
final class MapViewModel: ObservableObject {
    // MARK: - Library & Active Map State
    @Published var maps: [PdfMapRecord] = []
    @Published var activeMap: PdfMapRecord? = nil
    @Published var placemarks: [UserPlacemark] = []
    @Published var kmlLayers: [KmlLayerRecord] = []
    @Published var digitizedFeatures: [DigitizedFeature] = []
    @Published var showDigitizedFeatures: Bool = true
    @Published var showMapLabels: Bool = true
    @Published var rasterOpacity: Double = 1.0
    @Published var currentZoomLevel: Double = 1.0

    // MARK: - 3D Mining Studio, GeoTIFF Terrain Analysis & QGIS Project State (iPad Pro)
    @Published var active3DModel: Mining3DModel? = nil
    @Published var activeHillshadeImage: UIImage? = nil
    @Published var showHillshade: Bool = false
    @Published var hillshadeOpacity: Double = 0.55
    @Published var activeQgisProjectSession: QgisProjectSession? = nil
    @Published var pendingSurpacDtmCompanion: PendingSurpacDtmCompanion? = nil

    // MARK: - Tool, Format, Theme & Basemap Preferences
    @Published var toolMode: MapToolMode = .normal
    @Published var coordFormat: CoordFormat = .utm
    @Published var selectedUtmZone: IndonesiaUtmZone = IndonesiaUtmCatalog.auto
    @Published var themeMode: AppThemeMode = .system
    @Published var osmBasemapStyle: OsmBasemapStyle = .osmStandard

    // MARK: - Live Location, Crosshair, Measurement, Calibration & QGIS Digitizing
    @Published var gpsState = GpsLocationState()
    @Published var crosshairGeo: GeoPoint? = nil
    @Published var measurePoints: [GeoPoint] = []
    @Published var digitizeDraftVertices: [GeoPoint] = []
    @Published var editingDigitizedDraft: DigitizedFeatureDraft? = nil
    @Published var selectedDigitizedFeature: DigitizedFeature? = nil
    @Published var calibrationDraft = CalibrationDraft()
    @Published var pendingCalibrationGeoPrompt: Bool = false

    // MARK: - Selection, Dialogs & Stakeout
    @Published var selectedPlacemark: UserPlacemark? = nil
    @Published var selectedKmlFeature: KmlFeature? = nil
    @Published var editingDraft: PlacemarkDraft? = nil
    @Published var pendingDxfImport: PendingDxfImport? = nil
    @Published var pendingProGisUtmImport: PendingUtmGisImport? = nil
    @Published var stakeoutTarget: StakeoutTarget? = nil

    // MARK: - Camera Jump Triggers
    @Published var cameraJump: CameraJumpRequest? = nil
    @Published var osmJump: OsmJumpRequest? = nil

    // MARK: - UI Feedback & Continuity Handoff
    @Published var busyMessage: String? = nil
    @Published var toastMessage: String? = nil
    @Published var pendingExport: PendingExportPayload? = nil
    @Published var handoffBannerMessage: String? = nil

    // v5.1.0 Field & iPad Analysis State
    @Published var autoWatermarkEnabled: Bool = true
    @Published var hazardZones: [HazardZone] = []
    @Published var geofenceAlert: GeofenceAlertState? = nil
    @Published var unsafeRadiusMuted: Bool = false
    @Published var vertexSnappingEnabled: Bool = true
    @Published var freehandSketchEnabled: Bool = false

    // v5.3.0 Field Upgrades (iPhone & iPad)
    @Published var isTouchLocked: Bool = false
    @Published var showBingSatelliteUnderlay: Bool = false
    @Published var outOfBoundsGpsBanner: Bool = false
    @Published var stakeoutQueue: [StakeoutTarget] = []
    @Published var stakeoutQueueIndex: Int = 0
    @Published var completedStakeoutLabels: Set<String> = []
    private var stakeoutArrivedSince: Date? = nil

    // v7.2.0 Real-Time Online Shift Grade Control Collaboration
    @Published var collabConfig: CollabConfig = CollabConfig.load()
    @Published var collabStatus: CollabStatus = CollabStatus()

    let locationManager = LocationElevationManager()
    let handoffManager = HandoffManager.shared
    let collabManager = LiveCollabSyncManager()
    private let repo = MapRepository.shared
    private var cancellables = Set<AnyCancellable>()
    private var toastTask: Task<Void, Never>?
    private var handoffThrottleTask: Task<Void, Never>?
    private var unsafeRadiusAlertTask: Task<Void, Never>?

    private enum PrefKeys {
        static let utmZoneId = "amm_maps_utm_zone_id"
        static let themeMode = "amm_maps_theme_mode"
        static let osmStyle = "amm_maps_osm_style"
        static let coordFormat = "amm_maps_coord_format"
        static let showMapLabels = "amm_maps_show_labels"
        static let autoWatermark = "amm_maps_auto_watermark"
        static let lastOpenedMapId = "amm_maps_last_open_map_id"
    }

    @Published var isFollowingGps: Bool = false

    init() {
        let defaults = UserDefaults.standard
        selectedUtmZone = IndonesiaUtmCatalog.byId(defaults.string(forKey: PrefKeys.utmZoneId))
        if defaults.object(forKey: PrefKeys.showMapLabels) != nil {
            showMapLabels = defaults.bool(forKey: PrefKeys.showMapLabels)
        }
        if defaults.object(forKey: PrefKeys.autoWatermark) != nil {
            autoWatermarkEnabled = defaults.bool(forKey: PrefKeys.autoWatermark)
        }
        if let rawTheme = defaults.string(forKey: PrefKeys.themeMode),
           let parsedTheme = AppThemeMode(rawValue: rawTheme) {
            themeMode = parsedTheme
        }
        if let rawOsm = defaults.string(forKey: PrefKeys.osmStyle),
           let parsedOsm = OsmBasemapStyle(rawValue: rawOsm) {
            osmBasemapStyle = parsedOsm
        }
        if let rawFmt = defaults.string(forKey: PrefKeys.coordFormat),
           let parsedFmt = CoordFormat(rawValue: rawFmt) {
            coordFormat = parsedFmt
        }

        locationManager.$state
            .receive(on: DispatchQueue.main)
            .sink { [weak self] newState in
                guard let self else { return }
                self.gpsState = newState
                self.handleLiveGpsUpdateV5(newState)
            }
            .store(in: &cancellables)

        refreshMaps()
        // Instant Resume: reopen last active map automatically on app relaunch
        if let lastId = defaults.string(forKey: PrefKeys.lastOpenedMapId),
           let lastMap = maps.first(where: { $0.id == lastId }) {
            openMap(lastMap)
        }
        startUnsafeRadiusRepeatingLoop()
        setupWatchConnectivitySync()
        setupLiveCollabSync()
    }

    private func setupLiveCollabSync() {
        collabManager.onRemoteSnapshot = { [weak self] points, deletedIds in
            self?.applyRemoteCollabSnapshot(points: points, deletedIds: deletedIds)
        }
        collabManager.onRemotePointUpserted = { [weak self] point, event in
            self?.applyRemoteCollabUpsert(point: point, event: event)
        }
        collabManager.onRemotePointDeleted = { [weak self] pointId, event in
            self?.applyRemoteCollabDelete(pointId: pointId, event: event)
        }
        collabManager.$status
            .receive(on: DispatchQueue.main)
            .sink { [weak self] st in
                self?.collabStatus = st
            }
            .store(in: &cancellables)
    }

    private func setupWatchConnectivitySync() {
        WatchConnectivitySyncService.shared.attach(viewModel: self)

        Publishers.MergeMany(
            $activeMap.map { _ in () }.eraseToAnyPublisher(),
            $placemarks.map { _ in () }.eraseToAnyPublisher(),
            $stakeoutTarget.map { _ in () }.eraseToAnyPublisher(),
            $selectedUtmZone.map { _ in () }.eraseToAnyPublisher()
        )
        .debounce(for: .milliseconds(250), scheduler: RunLoop.main)
        .sink { [weak self] _ in
            guard let self else { return }
            WatchConnectivitySyncService.shared.pushMapState(from: self, includeMapImage: false)
        }
        .store(in: &cancellables)

        $geofenceAlert
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { alert in
                WatchConnectivitySyncService.shared.pushGeofenceAlert(alert)
            }
            .store(in: &cancellables)
    }

    // MARK: - Computed Helpers

    var totalMeasureDistanceMeters: Double {
        guard measurePoints.count >= 2 else { return 0 }
        var total = 0.0
        for i in 0..<(measurePoints.count - 1) {
            total += GeoMath.distanceMeters(measurePoints[i], measurePoints[i + 1])
        }
        return total
    }

    /// Computes elevation difference (ΔRL in meters), slope percentage (%), and slope angle (°)
    /// between first & last measure points by using explicit point altitude or snapping to nearest pin within 25m.
    var measureElevationAndSlope: (deltaRL: Double, slopePct: Double, slopeDeg: Double)? {
        guard measurePoints.count >= 2,
              let first = measurePoints.first,
              let last = measurePoints.last else { return nil }
        let horiz = totalMeasureDistanceMeters
        guard horiz > 0.1 else { return nil }

        func resolveElev(_ g: GeoPoint) -> Double? {
            if let alt = g.altitude { return alt }
            var bestD = 25.0
            var bestZ: Double? = nil
            for pm in placemarks {
                guard let z = pm.altitude else { continue }
                let d = GeoMath.distanceMeters(g, GeoPoint(latitude: pm.latitude, longitude: pm.longitude))
                if d < bestD {
                    bestD = d
                    bestZ = z
                }
            }
            return bestZ
        }

        guard let z1 = resolveElev(first), let z2 = resolveElev(last) else { return nil }
        let dRL = z2 - z1
        let pct = (abs(dRL) / horiz) * 100.0
        let deg = atan2(abs(dRL), horiz) * 180.0 / .pi
        return (dRL, pct, deg)
    }

    func effectiveUtmZone(for point: GeoPoint?) -> IndonesiaUtmZone {
        if selectedUtmZone.zone != nil { return selectedUtmZone }
        if let p = point ?? crosshairGeo ?? gpsState.geoPoint ?? activeMap?.transform.centerGeo() {
            let utm = ProjectionMath.wgs84ToUtm(latDeg: p.latitude, lonDeg: p.longitude)
            return IndonesiaUtmCatalog.fromZoneAndHemisphere(zone: utm.zone, isSouthern: utm.isSouthern)
        }
        return IndonesiaUtmCatalog.byId("51S")
    }

    // MARK: - Library Operations

    func refreshMaps() {
        maps = repo.listMaps()
        if let active = activeMap, let updated = maps.first(where: { $0.id == active.id }) {
            activeMap = updated
        }
    }

    func openMap(_ map: PdfMapRecord) {
        UserDefaults.standard.set(map.id, forKey: PrefKeys.lastOpenedMapId)
        repo.markMapOpened(map.id)
        activeMap = map
        isFollowingGps = false
        toolMode = .normal
        measurePoints = []
        digitizeDraftVertices = []
        selectedPlacemark = nil
        selectedKmlFeature = nil
        selectedDigitizedFeature = nil
        stakeoutTarget = nil
        rasterOpacity = 1.0
        activeHillshadeImage = nil
        showHillshade = false
        crosshairGeo = map.transform.centerGeo() ?? gpsState.geoPoint
        locationManager.requestPermissionAndStart()
        loadActiveMapData(mapId: map.id)
        refreshMaps()
        scheduleHandoffBroadcast()
    }

    func closeActiveMap() {
        UserDefaults.standard.removeObject(forKey: PrefKeys.lastOpenedMapId)
        activeMap = nil
        isFollowingGps = false
        placemarks = []
        kmlLayers = []
        digitizedFeatures = []
        toolMode = .normal
        measurePoints = []
        digitizeDraftVertices = []
        selectedPlacemark = nil
        selectedKmlFeature = nil
        selectedDigitizedFeature = nil
        stakeoutTarget = nil
        activeHillshadeImage = nil
        showHillshade = false
        handoffManager.stopHandoff()
        refreshMaps()
    }

    func loadActiveMapData(mapId: String) {
        Task.detached(priority: .userInitiated) { [repo] in
            let pms = repo.listPlacemarks(for: mapId)
            let layers = repo.loadLayers(for: mapId)
            let digitized = repo.listDigitizedFeatures(for: mapId)
            await MainActor.run { [weak self] in
                guard let self, self.activeMap?.id == mapId else { return }
                self.placemarks = pms
                self.kmlLayers = layers
                self.digitizedFeatures = digitized
                self.scheduleHandoffBroadcast()
            }
        }
    }

    var isIPadDevice: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    func importGeoPdf(from url: URL) {
        let ext = url.pathExtension.lowercased()
        if ext == "tif" || ext == "tiff" {
            importGeoTiff(from: url)
            return
        }
        if ext == "ecw" {
            importEcwAutoConvert(from: url)
            return
        }
        if ext == "qgs" || ext == "qgz" {
            openQgisProject(from: url)
            return
        }
        busyMessage = "Mengimpor GeoPDF..."
        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let record = try repo.importGeoPdf(from: url)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.busyMessage = nil
                    self.refreshMaps()
                    let status = record.transform.isGeoreferenced
                        ? "Tergeoreferensi (\(record.transform.standard))"
                        : "Belum tergeoreferensi — gunakan Kalibrasi 2-Titik"
                    self.showToast("Peta '\(record.name)' berhasil diimpor • \(status)")
                    self.openMap(record)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal impor PDF: \(error.localizedDescription)")
                }
            }
        }
    }

    func importGeoTiff(from url: URL) {
        guard isIPadDevice else {
            showToast("Format GeoTIFF (.tif/.tiff) hanya didukung pada AMM Maps versi iPad.")
            return
        }
        busyMessage = "Mengimpor Raster GeoTIFF..."
        let zone = effectiveUtmZone(for: nil)
        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let record = try repo.importGeoTiff(from: url, utmZone: zone)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.busyMessage = nil
                    self.refreshMaps()
                    let status = record.transform.isGeoreferenced
                        ? "Tergeoreferensi (\(record.transform.crsName))"
                        : "Non-Georef — gunakan Kalibrasi 2-Titik"
                    self.showToast("GeoTIFF '\(record.name)' dimuat • \(status)")
                    self.openMap(record)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal impor TIFF: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Automatically decodes an ERDAS `.ecw` raster directly into a georeferenced GeoTIFF on iPad (zero QGIS required!).
    func importEcwAutoConvert(from url: URL) {
        guard isIPadDevice else {
            showToast("Format ECW (.ecw) hanya didukung pada AMM Maps versi iPad.")
            return
        }
        busyMessage = "Mengonversi ECW → GeoTIFF otomatis (Wavelet)..."
        let zone = effectiveUtmZone(for: nil)
        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let res = try repo.importEcwAsGeoTiff(from: url, utmZone: zone)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.busyMessage = nil
                    self.refreshMaps()
                    self.showToast("ECW otomatis dikonversi ke GeoTIFF (\(res.decodedWidth)×\(res.decodedHeight) px dari \(res.origWidth)×\(res.origHeight))!")
                    self.openMap(res.record)
                }
            } catch {
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.busyMessage = nil
                    self.showToast("Konversi otomatis ECW gagal (\(error.localizedDescription)) — memuat sebagai footprint ECW...")
                    if let active = self.activeMap {
                        self.importEcwAsFootprintLayer(from: url, into: active)
                    }
                }
            }
        }
    }

    private func importEcwAsFootprintLayer(from url: URL, into map: PdfMapRecord) {
        let zone = effectiveUtmZone(for: nil)
        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let staged = try repo.stageFileForLayerImport(from: url)
                let res = try repo.finalizeProGisLayerImport(
                    map: map, layerId: staged.layerId, displayName: staged.displayName,
                    stagedURL: staged.stagedURL, format: .ecw, utmZone: zone
                )
                await MainActor.run { [weak self] in
                    self?.loadActiveMapData(mapId: map.id)
                    self?.refreshMaps()
                    self?.focusOnFirstFeature(of: res.layer)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.showToast("Gagal muat ECW: \(error.localizedDescription)")
                }
            }
        }
    }

    func createOsmMap(name: String) {
        let gps = gpsState.geoPoint
        let record = repo.createOsmMap(name: name, centerLat: gps?.latitude, centerLon: gps?.longitude)
        refreshMaps()
        showToast("Peta OSM '\(record.name)' berhasil dibuat")
        openMap(record)
    }

    func deleteMap(_ map: PdfMapRecord) {
        if activeMap?.id == map.id {
            closeActiveMap()
        }
        repo.deleteMap(map)
        refreshMaps()
        showToast("Peta '\(map.name)' dihapus")
    }

    // MARK: - Pro GIS & Mining Import (iPhone: KMZ/KML/DXF | iPad Pro: + GPKG/SHP/CSV/00T/BMF/STR/DTM/MDL/ECW/QGS/QGZ/TIFF)

    private static let iPadOnlyProExtensions: Set<String> = [
        "tif", "tiff", "gpkg", "shp", "zip", "csv", "tsv", "txt",
        "00t", "bmf", "str", "dtm", "mdl", "ecw", "geojson", "json", "qgs", "qgz"
    ]

    func importVectorFile(from url: URL) {
        let ext = url.pathExtension.lowercased()
        if !isIPadDevice && Self.iPadOnlyProExtensions.contains(ext) {
            showToast("Format .\(ext.uppercased()) khusus AMM Maps versi iPad. Di iPhone mendukung GeoPDF, OSM, KMZ/KML, & DXF.")
            return
        }
        if ext == "tif" || ext == "tiff" {
            importGeoTiff(from: url)
            return
        }
        if ext == "ecw" {
            importEcwAutoConvert(from: url)
            return
        }
        if ext == "qgs" || ext == "qgz" {
            openQgisProject(from: url)
            return
        }
        if ext == "pdf" {
            importGeoPdf(from: url)
            return
        }
        if ext == "ammproj" {
            importHandoffSessionPackage(from: url)
            return
        }

        guard let map = activeMap else {
            if isIPadDevice {
                let osm = repo.createOsmMap(name: "Proyek GIS (\(url.deletingPathExtension().lastPathComponent))", centerLat: gpsState.geoPoint?.latitude, centerLon: gpsState.geoPoint?.longitude)
                refreshMaps()
                openMap(osm)
                importVectorFile(from: url)
            } else {
                showToast("Buka peta GeoPDF atau OSM terlebih dahulu untuk mengimpor KMZ/KML/DXF.")
            }
            return
        }

        busyMessage = "Mengimpor \(ext.uppercased())..."
        let currentZone = selectedUtmZone

        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let staged = try repo.stageFileForLayerImport(from: url)
                let stagedExt = staged.stagedURL.pathExtension.lowercased()

                if stagedExt == "dxf" {
                    do {
                        let result = try repo.finalizeDxfImport(
                            map: map, layerId: staged.layerId, displayName: staged.displayName,
                            stagedURL: staged.stagedURL, utmZone: currentZone
                        )
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            self.busyMessage = nil
                            self.loadActiveMapData(mapId: map.id)
                            self.refreshMaps()
                            self.showToast("DXF '\(staged.displayName)' dimuat (\(result.vectorFeatureCount) entitas)")
                            self.focusOnFirstFeature(of: result.layer)
                        }
                    } catch DxfParseError.needsUtmZone {
                        await MainActor.run { [weak self] in
                            self?.busyMessage = nil
                            self?.pendingDxfImport = PendingDxfImport(
                                layerId: staged.layerId, displayName: staged.displayName, stagedURL: staged.stagedURL
                            )
                        }
                    }
                } else if stagedExt == "gpkg" {
                    let result = try repo.finalizeProGisLayerImport(
                        map: map, layerId: staged.layerId, displayName: staged.displayName,
                        stagedURL: staged.stagedURL, format: .gpkg, utmZone: currentZone
                    )
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.busyMessage = nil
                        self.loadActiveMapData(mapId: map.id)
                        self.refreshMaps()
                        self.showToast("GeoPackage '\(staged.displayName)' dimuat (\(result.vectorFeatureCount) fitur)")
                        self.focusOnFirstFeature(of: result.layer)
                    }
                } else if stagedExt == "shp" || stagedExt == "zip" {
                    if currentZone.zone == nil && ShapefileParser.needsUtmZoneSelection(at: staged.stagedURL) {
                        await MainActor.run { [weak self] in
                            self?.busyMessage = nil
                            self?.pendingProGisUtmImport = PendingUtmGisImport(
                                layerId: staged.layerId, displayName: staged.displayName, stagedURL: staged.stagedURL,
                                format: .shp, reasonHint: "Shapefile menggunakan koordinat meter UTM tanpa file .prj. Pilih Zona UTM Indonesia:"
                            )
                        }
                    } else {
                        let result = try repo.finalizeProGisLayerImport(
                            map: map, layerId: staged.layerId, displayName: staged.displayName,
                            stagedURL: staged.stagedURL, format: .shp, utmZone: currentZone
                        )
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            self.busyMessage = nil
                            self.loadActiveMapData(mapId: map.id)
                            self.refreshMaps()
                            self.showToast("Shapefile '\(staged.displayName)' dimuat (\(result.vectorFeatureCount) fitur)")
                            self.focusOnFirstFeature(of: result.layer)
                        }
                    }
                } else if stagedExt == "csv" || stagedExt == "tsv" || stagedExt == "txt" {
                    if currentZone.zone == nil && CsvPointsParser.needsUtmZoneSelection(at: staged.stagedURL) {
                        await MainActor.run { [weak self] in
                            self?.busyMessage = nil
                            self?.pendingProGisUtmImport = PendingUtmGisImport(
                                layerId: staged.layerId, displayName: staged.displayName, stagedURL: staged.stagedURL,
                                format: .csv, reasonHint: "CSV menggunakan koordinat Easting/Northing (UTM). Pilih Zona UTM Indonesia:"
                            )
                        }
                    } else {
                        let result = try repo.finalizeProGisLayerImport(
                            map: map, layerId: staged.layerId, displayName: staged.displayName,
                            stagedURL: staged.stagedURL, format: .csv, utmZone: currentZone
                        )
                        await MainActor.run { [weak self] in
                            guard let self else { return }
                            self.busyMessage = nil
                            self.loadActiveMapData(mapId: map.id)
                            self.refreshMaps()
                            self.showToast("CSV Points '\(staged.displayName)' dimuat (\(result.vectorFeatureCount) titik)")
                            self.focusOnFirstFeature(of: result.layer)
                        }
                    }
                } else if ["00t", "bmf", "str", "dtm", "mdl"].contains(stagedExt) {
                    let fmt = GisLayerFormat.detect(from: staged.stagedURL)
                    if currentZone.zone == nil {
                        let hint: String
                        switch fmt {
                        case .vulcan00t: hint = "Triangulasi 3D Maptek Vulcan (.00t) menggunakan koordinat tambang UTM. Pilih Zona UTM Indonesia:"
                        case .vulcanBmf: hint = "Block Model Maptek Vulcan (.bmf) menggunakan koordinat tambang UTM. Pilih Zona UTM Indonesia:"
                        case .surpacStr: hint = "String GEOVIA Surpac (.str) menggunakan koordinat tambang UTM. Pilih Zona UTM Indonesia:"
                        case .surpacDtm: hint = "Wireframe 3D Surpac (.dtm) menggunakan koordinat tambang UTM. Pilih Zona UTM Indonesia:"
                        default: hint = "Block Model GEOVIA Surpac (.mdl) menggunakan koordinat tambang UTM. Pilih Zona UTM Indonesia:"
                        }
                        await MainActor.run { [weak self] in
                            self?.busyMessage = nil
                            self?.pendingProGisUtmImport = PendingUtmGisImport(
                                layerId: staged.layerId, displayName: staged.displayName,
                                stagedURL: staged.stagedURL, format: fmt, reasonHint: hint
                            )
                        }
                    } else {
                        do {
                            let result = try repo.finalizeProGisLayerImport(
                                map: map, layerId: staged.layerId, displayName: staged.displayName,
                                stagedURL: staged.stagedURL, format: fmt, utmZone: currentZone
                            )
                            await MainActor.run { [weak self] in
                                guard let self else { return }
                                self.busyMessage = nil
                                self.loadActiveMapData(mapId: map.id)
                                self.refreshMaps()
                                self.showToast("\(fmt.rawValue) '\(staged.displayName)' dimuat! Ketuk ikon 3D untuk putar model 3D.")
                                self.focusOnFirstFeature(of: result.layer)
                                if let m3d = Mining3DLayerStore.shared.model(forLayerId: result.layer.id) {
                                    self.active3DModel = m3d
                                }
                            }
                        } catch SurpacParser.SurpacError.missingCompanionStr(let suggestedName) {
                            await MainActor.run { [weak self] in
                                self?.busyMessage = nil
                                self?.pendingSurpacDtmCompanion = PendingSurpacDtmCompanion(
                                    layerId: staged.layerId,
                                    displayName: staged.displayName,
                                    stagedDtmURL: staged.stagedURL,
                                    suggestedStrName: suggestedName,
                                    utmZone: currentZone
                                )
                            }
                        }
                    }
                } else if stagedExt == "geojson" || stagedExt == "json" {
                    let result = try repo.finalizeProGisLayerImport(
                        map: map, layerId: staged.layerId, displayName: staged.displayName,
                        stagedURL: staged.stagedURL, format: .geoJson, utmZone: currentZone
                    )
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.busyMessage = nil
                        self.loadActiveMapData(mapId: map.id)
                        self.refreshMaps()
                        self.showToast("GeoJSON '\(staged.displayName)' dimuat (\(result.vectorFeatureCount) fitur)")
                        self.focusOnFirstFeature(of: result.layer)
                    }
                } else {
                    let result = repo.finalizeKmlOrKmzImport(
                        map: map, layerId: staged.layerId, displayName: staged.displayName, stagedURL: staged.stagedURL
                    )
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.busyMessage = nil
                        self.loadActiveMapData(mapId: map.id)
                        self.refreshMaps()
                        self.showToast("Impor '\(staged.displayName)': \(result.importedPoints) titik & \(result.vectorFeatureCount) vektor")
                        if let firstGeo = result.layer.document?.features.first?.primaryGeoPoint() {
                            self.focusOnGeoPoint(firstGeo)
                        }
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal impor: \(error.localizedDescription)")
                }
            }
        }
    }

    func confirmPendingDxfWithUtmZone(_ zone: IndonesiaUtmZone) {
        guard let pending = pendingDxfImport, let map = activeMap else { return }
        pendingDxfImport = nil
        setUtmZone(zone)
        busyMessage = "Mengonversi DXF (UTM \(zone.shortCode))..."

        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let result = try repo.finalizeDxfImport(
                    map: map, layerId: pending.layerId, displayName: pending.displayName,
                    stagedURL: pending.stagedURL, utmZone: zone
                )
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.busyMessage = nil
                    self.loadActiveMapData(mapId: map.id)
                    self.refreshMaps()
                    self.showToast("DXF '\(pending.displayName)' dimuat (\(result.vectorFeatureCount) entitas, UTM \(zone.shortCode))")
                    self.focusOnFirstFeature(of: result.layer)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal baca DXF: \(error.localizedDescription)")
                }
            }
        }
    }

    func cancelPendingDxfImport() {
        if let pending = pendingDxfImport {
            try? FileManager.default.removeItem(at: pending.stagedURL)
        }
        pendingDxfImport = nil
    }

    // MARK: - QGIS Layer Tree Controls

    func toggleLayerVisibility(_ layer: KmlLayerRecord) {
        let next = !layer.isVisible
        repo.toggleLayerVisibility(layerId: layer.id, isVisible: next)
        if let idx = kmlLayers.firstIndex(where: { $0.id == layer.id }) {
            kmlLayers[idx].isVisible = next
        }
    }

    func setLayerOpacity(_ layer: KmlLayerRecord, opacity: Double) {
        let clamped = min(max(opacity, 0.05), 1.0)
        repo.updateLayerOpacity(layerId: layer.id, opacity: clamped)
        if let idx = kmlLayers.firstIndex(where: { $0.id == layer.id }) {
            kmlLayers[idx].opacity = clamped
        }
    }

    func toggleLayerLabels(_ layer: KmlLayerRecord) {
        let next = !layer.showLabels
        repo.updateLayerShowLabels(layerId: layer.id, showLabels: next)
        if let idx = kmlLayers.firstIndex(where: { $0.id == layer.id }) {
            kmlLayers[idx].showLabels = next
        }
    }

    func moveLayerUp(_ layer: KmlLayerRecord) {
        guard let map = activeMap,
              let idx = kmlLayers.firstIndex(where: { $0.id == layer.id }),
              idx > 0 else { return }
        kmlLayers.swapAt(idx, idx - 1)
        repo.reorderLayers(mapId: map.id, orderedIds: kmlLayers.map(\.id))
    }

    func moveLayerDown(_ layer: KmlLayerRecord) {
        guard let map = activeMap,
              let idx = kmlLayers.firstIndex(where: { $0.id == layer.id }),
              idx < kmlLayers.count - 1 else { return }
        kmlLayers.swapAt(idx, idx + 1)
        repo.reorderLayers(mapId: map.id, orderedIds: kmlLayers.map(\.id))
    }

    func open3DViewer(for layer: KmlLayerRecord) {
        if let cached = Mining3DLayerStore.shared.model(forLayerId: layer.id) {
            active3DModel = cached
            return
        }
        // Re-parse on demand if not yet cached
        busyMessage = "Menyiapkan model 3D..."
        let zone = effectiveUtmZone(for: nil)
        let url = URL(fileURLWithPath: layer.filePath)
        Task.detached(priority: .userInitiated) {
            do {
                switch layer.format {
                case .vulcan00t:
                    _ = try VulcanTriangulationParser.parseFile(at: url, utmZone: zone, fallbackName: layer.name, layerId: layer.id)
                case .vulcanBmf:
                    _ = try VulcanBlockModelParser.parseFile(at: url, utmZone: zone, fallbackName: layer.name, layerId: layer.id)
                case .surpacStr:
                    _ = try SurpacParser.parseStrFile(at: url, utmZone: zone, fallbackName: layer.name, layerId: layer.id)
                case .surpacDtm:
                    let comp = url.deletingPathExtension().appendingPathExtension("str")
                    let strU = FileManager.default.fileExists(atPath: comp.path) ? comp : nil
                    _ = try SurpacParser.parseDtmFile(at: url, companionStrURL: strU, utmZone: zone, fallbackName: layer.name, layerId: layer.id)
                case .surpacMdl:
                    _ = try SurpacParser.parseMdlFile(at: url, utmZone: zone, fallbackName: layer.name, layerId: layer.id)
                default: break
                }
                let model = Mining3DLayerStore.shared.model(forLayerId: layer.id)
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    if let m = model {
                        self?.active3DModel = m
                    } else {
                        self?.showToast("Layer ini tidak memiliki geometri 3D.")
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal membuka 3D: \(error.localizedDescription)")
                }
            }
        }
    }

    func deleteLayer(_ layer: KmlLayerRecord) {
        repo.deleteLayer(layer)
        if let map = activeMap {
            loadActiveMapData(mapId: map.id)
        }
        refreshMaps()
        showToast("Layer '\(layer.name)' dihapus")
    }

    // MARK: - Placemark CRUD

    func beginNewPlacemark(at geo: GeoPoint?, pagePoint: PagePoint? = nil) {
        guard let map = activeMap else { return }
        let targetGeo = geo ?? crosshairGeo ?? gpsState.geoPoint ?? map.transform.centerGeo() ?? GeoPoint(latitude: -2.5489, longitude: 118.0149)
        let resolvedPage = pagePoint ?? (map.isOsmMap ? nil : map.transform.geoToPage(lat: targetGeo.latitude, lon: targetGeo.longitude))
        let defaultNum = placemarks.count + 1
        editingDraft = PlacemarkDraft(
            existingId: nil,
            title: "Titik \(defaultNum)",
            description: "",
            category: "Titik Survei",
            colorHex: AvenzaSymbolCatalog.defaultSymbol.fallbackColorHex,
            symbolId: AvenzaSymbolCatalog.defaultSymbol.id,
            latitude: targetGeo.latitude,
            longitude: targetGeo.longitude,
            altitude: targetGeo.altitude ?? gpsState.altitudeMeters,
            pageX: resolvedPage?.x,
            pageY: resolvedPage?.y,
            gpsAccuracyMeters: gpsState.accuracyMeters,
            photoPath: nil
        )
        toolMode = .normal
    }

    func beginEditPlacemark(_ pm: UserPlacemark) {
        selectedPlacemark = nil
        editingDraft = PlacemarkDraft(
            existingId: pm.id,
            title: pm.title,
            description: pm.description,
            category: pm.category,
            colorHex: pm.colorHex,
            symbolId: pm.symbolId,
            sourceLayerId: pm.sourceLayerId,
            folderPath: pm.folderPath,
            oreGrade: pm.oreGrade,
            miningMethod: pm.miningMethod,
            assayValue: pm.assayValue,
            attributes: pm.attributes,
            latitude: pm.latitude,
            longitude: pm.longitude,
            altitude: pm.altitude,
            pageX: pm.pageX,
            pageY: pm.pageY,
            gpsAccuracyMeters: pm.gpsAccuracyMeters,
            photoPath: pm.photoPath,
            createdAt: pm.createdAt
        )
    }

    func savePlacemarkDraft(_ draft: PlacemarkDraft) {
        guard let map = activeMap else { return }
        let now = Date().timeIntervalSince1970
        let sym = AvenzaSymbolCatalog.byId(draft.symbolId)
        let pagePt = map.isOsmMap ? nil : map.transform.geoToPage(lat: draft.latitude, lon: draft.longitude)

        let baseRecord = UserPlacemark(
            id: draft.existingId ?? UUID().uuidString,
            mapId: map.id,
            title: draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Titik Tanpa Nama" : draft.title.trimmingCharacters(in: .whitespacesAndNewlines),
            description: draft.description,
            category: draft.category,
            colorHex: sym.fallbackColorHex,
            symbolId: sym.id,
            sourceLayerId: draft.sourceLayerId,
            folderPath: draft.folderPath,
            oreGrade: draft.oreGrade,
            miningMethod: draft.miningMethod,
            assayValue: draft.assayValue,
            attributes: draft.attributes,
            latitude: draft.latitude,
            longitude: draft.longitude,
            altitude: draft.altitude,
            pageX: pagePt?.x ?? draft.pageX,
            pageY: pagePt?.y ?? draft.pageY,
            gpsAccuracyMeters: draft.gpsAccuracyMeters,
            photoPath: draft.photoPath,
            createdAt: draft.existingId != nil ? draft.createdAt : now,
            updatedAt: now
        )
        let record = collabStatus.isActive
            ? baseRecord.withCollabAuthor(
                userName: collabStatus.userName,
                areaName: collabStatus.areaName,
                roomCode: collabStatus.roomCode,
                isNew: draft.existingId == nil
            )
            : baseRecord
        repo.upsertPlacemark(record)
        if collabStatus.isActive {
            collabManager.pushUpsert(record)
        }
        placemarks = repo.listPlacemarks(for: map.id)
        refreshMaps()
        editingDraft = nil
        showToast(draft.existingId != nil ? "Titik '\(record.title)' diperbarui" : "Titik '\(record.title)' disimpan")
    }

    func deletePlacemark(_ pm: UserPlacemark) {
        repo.deletePlacemark(pm)
        if collabStatus.isActive {
            collabManager.pushDelete(pointId: pm.id)
        }
        if let map = activeMap {
            placemarks = repo.listPlacemarks(for: map.id)
        }
        selectedPlacemark = nil
        refreshMaps()
        showToast("Titik '\(pm.title)' dihapus")
    }

    func savePhotoForDraft(_ image: UIImage, for draftOverride: PlacemarkDraft? = nil) -> String? {
        let finalImg: UIImage
        if autoWatermarkEnabled, let d = draftOverride ?? editingDraft {
            let tpl = FieldFormTemplate.fromId(d.attributes["_template"])
            let extra = d.attributes
                .filter { !$0.key.hasPrefix("_") }
                .prefix(3)
                .map { "\($0.key): \($0.value)" }
                .joined(separator: " • ")
            let info = PhotoWatermarkInfo(
                title: d.title,
                templateLabel: tpl.shortLabel,
                latitude: d.latitude,
                longitude: d.longitude,
                altitudeMeters: d.altitude ?? gpsState.altitudeMeters,
                utmZone: effectiveUtmZone(for: GeoPoint(latitude: d.latitude, longitude: d.longitude)),
                azimuthDeg: gpsState.bearing,
                oreGrade: d.oreGrade,
                miningMethod: d.miningMethod,
                assayValue: d.assayValue,
                extraSummary: extra,
                timestamp: Date()
            )
            finalImg = PhotoWatermarkService.stampSurveyWatermark(on: image, info: info)
        } else {
            finalImg = image
        }
        return repo.savePhotoImage(finalImg)
    }

    // MARK: - Stakeout XY & Multi-Point Sequential Stakeout (v5.3.0)

    func startStakeout(_ target: StakeoutTarget, preserveQueue: Bool = false) {
        stakeoutTarget = target
        if !preserveQueue {
            stakeoutQueue = []
            stakeoutQueueIndex = 0
        }
        stakeoutArrivedSince = nil
        selectedPlacemark = nil
        toolMode = .normal
        locationManager.requestPermissionAndStart()
        syncBackgroundLocationMode()
        focusOnGeoPoint(target.geoPoint, zoom: activeMap?.isOsmMap == true ? 17.5 : 4.0)
        showToast("Stakeout aktif ke '\(target.label)'")
    }

    func startMultiPointStakeout(_ list: [UserPlacemark]) {
        guard !list.isEmpty else {
            showToast("Pilih minimal 1 titik untuk Multi-Stakeout")
            return
        }
        let queue: [StakeoutTarget] = list.map { pm in
            let geo = GeoPoint(latitude: pm.latitude, longitude: pm.longitude, altitude: pm.altitude)
            let zone = effectiveUtmZone(for: geo)
            let summary = GeoMath.formatCoordinate(geo, format: .utm, utmZonePref: zone)
            return StakeoutTarget(label: pm.title, geoPoint: geo, inputSummary: summary, utmZone: zone)
        }
        stakeoutQueue = queue
        stakeoutQueueIndex = 0
        completedStakeoutLabels = []
        if let first = queue.first {
            startStakeout(first, preserveQueue: true)
            showToast("Multi-Stakeout dimulai: \(queue.count) patok berurutan")
        }
    }

    func advanceStakeoutQueue(markCurrentDone: Bool = true) {
        if markCurrentDone, let cur = stakeoutTarget {
            completedStakeoutLabels.insert(cur.label)
        }
        let nextIdx = stakeoutQueueIndex + 1
        if nextIdx < stakeoutQueue.count {
            stakeoutQueueIndex = nextIdx
            let nextTarget = stakeoutQueue[nextIdx]
            startStakeout(nextTarget, preserveQueue: true)
            showToast("Patok \(nextIdx + 1)/\(stakeoutQueue.count): \(nextTarget.label)")
        } else {
            let total = stakeoutQueue.count
            stakeoutTarget = nil
            stakeoutQueue = []
            stakeoutQueueIndex = 0
            stakeoutArrivedSince = nil
            LiveActivityBannerService.shared.clearStakeoutBanner()
            syncBackgroundLocationMode()
            showToast("Semua \(total) patok selesai di-stakeout!")
        }
    }

    func startStakeoutToPlacemark(_ pm: UserPlacemark) {
        let geo = GeoPoint(latitude: pm.latitude, longitude: pm.longitude, altitude: pm.altitude)
        let zone = effectiveUtmZone(for: geo)
        let summary = GeoMath.formatCoordinate(geo, format: .utm, utmZonePref: zone)
        startStakeout(StakeoutTarget(label: pm.title, geoPoint: geo, inputSummary: summary, utmZone: zone))
    }

    func focusOnStakeoutTarget() {
        guard let target = stakeoutTarget else { return }
        focusOnGeoPoint(target.geoPoint, zoom: activeMap?.isOsmMap == true ? 17.5 : 4.5)
    }

    func saveStakeoutAsPlacemark() {
        guard let target = stakeoutTarget else { return }
        beginNewPlacemark(at: target.geoPoint)
        if var draft = editingDraft {
            draft.title = target.label
            draft.description = "Titik Stakeout (\(target.inputSummary))"
            draft.symbolId = "orange_pin"
            draft.colorHex = "#FB8C00"
            editingDraft = draft
        }
    }

    func clearStakeout() {
        stakeoutTarget = nil
        stakeoutQueue = []
        stakeoutQueueIndex = 0
        stakeoutArrivedSince = nil
        LiveActivityBannerService.shared.clearStakeoutBanner()
        syncBackgroundLocationMode()
        showToast("Stakeout selesai")
    }

    // MARK: - Manual 2-Point Calibration

    func beginManualCalibration() {
        calibrationDraft = CalibrationDraft()
        toolMode = .calibratePoint1
        showToast("Ketuk Titik Referensi #1 pada peta PDF")
    }

    func recordCalibrationPagePoint(_ pagePoint: PagePoint) {
        if toolMode == .calibratePoint1 {
            calibrationDraft.p1Page = pagePoint
            pendingCalibrationGeoPrompt = true
        } else if toolMode == .calibratePoint2 {
            calibrationDraft.p2Page = pagePoint
            pendingCalibrationGeoPrompt = true
        }
    }

    func submitCalibrationGeoPoint(_ geo: GeoPoint) {
        pendingCalibrationGeoPrompt = false
        if toolMode == .calibratePoint1 {
            calibrationDraft.p1Geo = geo
            toolMode = .calibratePoint2
            showToast("Titik #1 tersimpan. Ketuk Titik Referensi #2 di sisi berlawanan.")
        } else if toolMode == .calibratePoint2 {
            guard let map = activeMap,
                  let p1Page = calibrationDraft.p1Page,
                  let p1Geo = calibrationDraft.p1Geo,
                  let p2Page = calibrationDraft.p2Page else {
                toolMode = .normal
                return
            }
            if let transform = GeoPdfTransform.fromTwoPointCalibration(
                p1Page: p1Page, p1Geo: p1Geo,
                p2Page: p2Page, p2Geo: geo,
                pageWidthPt: map.transform.pageWidthPt,
                pageHeightPt: map.transform.pageHeightPt
            ) {
                if let updated = repo.updateMapTransform(mapId: map.id, transform: transform) {
                    activeMap = updated
                }
                toolMode = .normal
                calibrationDraft = CalibrationDraft()
                refreshMaps()
                showToast("Kalibrasi 2-Titik berhasil diterapkan!")
            } else {
                showToast("Jarak kedua titik terlalu dekat. Pilih titik #2 yang lebih jauh.")
            }
        }
    }

    func cancelCalibration() {
        pendingCalibrationGeoPrompt = false
        calibrationDraft = CalibrationDraft()
        toolMode = .normal
    }

    // MARK: - Navigation & Camera Focus

    func focusOnGps() {
        locationManager.requestPermissionAndStart()
        guard let geo = gpsState.geoPoint else {
            isFollowingGps = true
            showToast("Menunggu sinyal GPS (mode Ikuti aktif)...")
            return
        }
        guard let map = activeMap else { return }
        if map.isOsmMap {
            outOfBoundsGpsBanner = false
            isFollowingGps = true
            osmJump = OsmJumpRequest(targetGeo: geo, targetZoom: nil)
            return
        }
        guard map.transform.isGeoreferenced,
              let pagePt = map.transform.geoToPage(lat: geo.latitude, lon: geo.longitude),
              pagePt.x >= -0.05 && pagePt.x <= 1.05 && pagePt.y >= -0.05 && pagePt.y <= 1.05 else {
            outOfBoundsGpsBanner = true
            showToast("Peta di luar lokasi GPS")
            return
        }
        outOfBoundsGpsBanner = false
        isFollowingGps = true
        cameraJump = CameraJumpRequest(targetPagePoint: pagePt, targetZoom: nil)
    }

    func focusOnGeoPoint(_ geo: GeoPoint, zoom: Double? = nil) {
        guard let map = activeMap else { return }
        if map.isOsmMap {
            osmJump = OsmJumpRequest(targetGeo: geo, targetZoom: zoom)
        } else if let pagePt = map.transform.geoToPage(lat: geo.latitude, lon: geo.longitude),
                  pagePt.x >= -0.15 && pagePt.x <= 1.15 && pagePt.y >= -0.15 && pagePt.y <= 1.15 {
            cameraJump = CameraJumpRequest(
                targetPagePoint: pagePt,
                targetZoom: zoom.map { CGFloat($0) }
            )
        } else {
            showToast("Peta di luar lokasi GPS / koordinat target")
        }
    }

    func toggleTouchLock() {
        isTouchLocked.toggle()
        showToast(isTouchLocked ? "Layar peta dikunci (Mode Hujan / Sarung Tangan)" : "Kunci layar dibuka")
    }

    func toggleBingSatelliteUnderlay() {
        showBingSatelliteUnderlay.toggle()
        if showBingSatelliteUnderlay && rasterOpacity > 0.92 {
            rasterOpacity = 0.72
        } else if !showBingSatelliteUnderlay {
            rasterOpacity = 1.0
        }
        showToast(showBingSatelliteUnderlay ? "Underlay Satelit Bing aktif" : "Underlay Satelit Bing dimatikan")
    }

    func exportPlacemarksCsv(destination: ExportDestination = .otherPlatforms) {
        guard let map = activeMap else { return }
        guard !placemarks.isEmpty else {
            showToast("Belum ada titik untuk diekspor ke CSV")
            return
        }
        let pms = placemarks
        let zone = effectiveUtmZone(for: nil)
        busyMessage = "Mengekspor CSV (Excel)..."
        Task.detached(priority: .userInitiated) {
            let df = DateFormatter()
            df.dateFormat = "yyyy-MM-dd HH:mm:ss"
            var lines: [String] = ["\u{FEFF}No,Nama,Zona_UTM,Easting_X,Northing_Y,Latitude,Longitude,Elevasi_RL,Grade,Selektivitas,Assay,Kategori,Simbol,Keterangan,Waktu"]
            func esc(_ s: String) -> String {
                (s.contains(",") || s.contains("\"") || s.contains("\n")) ? "\"\(s.replacingOccurrences(of: "\"", with: "\"\""))\"" : s
            }
            for (idx, pm) in pms.enumerated() {
                let utm = ProjectionMath.wgs84ToUtm(latDeg: pm.latitude, lonDeg: pm.longitude, forcedZone: zone.zone, forcedSouthern: zone.isSouthern)
                let hemi = utm.isSouthern ? "S" : "N"
                let cols: [String] = [
                    "\(idx + 1)",
                    pm.title,
                    "\(utm.zone)\(hemi)",
                    String(format: "%.2f", utm.easting),
                    String(format: "%.2f", utm.northing),
                    String(format: "%.6f", pm.latitude),
                    String(format: "%.6f", pm.longitude),
                    pm.altitude.map { String(format: "%.2f", $0) } ?? "",
                    pm.oreGrade,
                    pm.miningMethod,
                    pm.assayValue,
                    pm.category,
                    pm.symbolId,
                    pm.description,
                    df.string(from: Date(timeIntervalSince1970: pm.createdAt))
                ]
                lines.append(cols.map(esc).joined(separator: ","))
            }
            let safeName = map.name.replacingOccurrences(of: " ", with: "_").prefix(36)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safeName)_AMM_Points.csv")
            do {
                try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.pendingExport = PendingExportPayload(url: url, destination: destination)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal ekspor CSV: \(error.localizedDescription)")
                }
            }
        }
    }

    func syncBackgroundLocationMode() {
        let needsBg = (stakeoutTarget != nil) || hazardZones.contains(where: \.isEnabled)
        locationManager.setBackgroundTrackingEnabled(needsBg)
    }

    func focusOnPlacemark(_ pm: UserPlacemark) {
        let geo = GeoPoint(latitude: pm.latitude, longitude: pm.longitude, altitude: pm.altitude)
        focusOnGeoPoint(geo, zoom: activeMap?.isOsmMap == true ? 17.0 : 4.5)
    }

    private func focusOnFirstFeature(of layer: KmlLayerRecord) {
        if let first = layer.document?.features.first?.primaryGeoPoint() {
            focusOnGeoPoint(first, zoom: activeMap?.isOsmMap == true ? 15.5 : 3.0)
        }
    }

    // MARK: - Preferences

    func cycleCoordFormat() {
        coordFormat = coordFormat.next
        UserDefaults.standard.set(coordFormat.rawValue, forKey: PrefKeys.coordFormat)
    }

    func setUtmZone(_ zone: IndonesiaUtmZone) {
        selectedUtmZone = zone
        UserDefaults.standard.set(zone.id, forKey: PrefKeys.utmZoneId)
    }

    func setThemeMode(_ mode: AppThemeMode) {
        themeMode = mode
        UserDefaults.standard.set(mode.rawValue, forKey: PrefKeys.themeMode)
    }

    func toggleNightMode(currentIsDark: Bool) {
        setThemeMode(currentIsDark ? .light : .dark)
    }

    func cycleOsmBasemapStyle() {
        osmBasemapStyle = osmBasemapStyle.next
        UserDefaults.standard.set(osmBasemapStyle.rawValue, forKey: PrefKeys.osmStyle)
        showToast("Basemap: \(osmBasemapStyle.label)")
    }

    func setOsmBasemapStyle(_ style: OsmBasemapStyle) {
        osmBasemapStyle = style
        UserDefaults.standard.set(style.rawValue, forKey: PrefKeys.osmStyle)
    }

    func toggleMapLabels() {
        setShowMapLabels(!showMapLabels)
    }

    func setShowMapLabels(_ show: Bool) {
        showMapLabels = show
        UserDefaults.standard.set(show, forKey: PrefKeys.showMapLabels)
        showToast(show ? "Label nama peta ditampilkan" : "Label nama peta disembunyikan")
    }

    // MARK: - Elevation Calibration

    func calibrateElevationToBenchmark(_ meters: Double) {
        locationManager.calibrateElevationToBenchmark(meters)
        showToast(String(format: "Elevasi dikalibrasi ke BM %.1f mdpl", meters))
    }

    func resetManualElevationCalibration() {
        locationManager.resetManualElevationCalibration()
        showToast("Kalibrasi BM direset ke auto GPS+Barometer")
    }

    // MARK: - Export KMZ / KML

    func exportKmz(destination: ExportDestination = .otherPlatforms) {
        guard let map = activeMap else { return }
        busyMessage = "Menyiapkan ekspor KMZ..."
        let pms = placemarks
        let layers = kmlLayers
        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let url = try repo.exportKmz(map: map, placemarks: pms, layers: layers)
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.pendingExport = PendingExportPayload(url: url, destination: destination)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal ekspor KMZ: \(error.localizedDescription)")
                }
            }
        }
    }

    func exportKml(destination: ExportDestination = .otherPlatforms) {
        guard let map = activeMap else { return }
        busyMessage = "Menyiapkan ekspor KML..."
        let pms = placemarks
        let layers = kmlLayers
        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let url = try repo.exportKml(map: map, placemarks: pms, layers: layers)
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.pendingExport = PendingExportPayload(url: url, destination: destination)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal ekspor KML: \(error.localizedDescription)")
                }
            }
        }
    }

    func shareActivePdfMap() {
        guard let map = activeMap else { return }
        guard !map.isOsmMap else {
            showToast("Peta OSM tidak memiliki file PDF/TIFF")
            return
        }
        let url = URL(fileURLWithPath: map.filePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            showToast("File peta tidak ditemukan di perangkat")
            return
        }
        pendingExport = PendingExportPayload(url: url, destination: .otherPlatforms)
    }

    // MARK: - Pro GIS UTM Confirmation & Exports (GeoJSON / CSV)

    func confirmPendingProGisUtmZone(_ zone: IndonesiaUtmZone) {
        guard let pending = pendingProGisUtmImport, let map = activeMap else { return }
        pendingProGisUtmImport = nil
        setUtmZone(zone)
        busyMessage = "Memuat \(pending.format.rawValue) (UTM \(zone.shortCode))..."

        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let result = try repo.finalizeProGisLayerImport(
                    map: map,
                    layerId: pending.layerId,
                    displayName: pending.displayName,
                    stagedURL: pending.stagedURL,
                    format: pending.format,
                    utmZone: zone
                )
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.busyMessage = nil
                    self.loadActiveMapData(mapId: map.id)
                    self.refreshMaps()
                    self.showToast("\(pending.format.rawValue) '\(pending.displayName)' dimuat (\(result.vectorFeatureCount) fitur, UTM \(zone.shortCode))")
                    self.focusOnFirstFeature(of: result.layer)
                    if let m3d = Mining3DLayerStore.shared.model(forLayerId: result.layer.id) {
                        self.active3DModel = m3d
                    }
                }
            } catch SurpacParser.SurpacError.missingCompanionStr(let suggestedName) {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.pendingSurpacDtmCompanion = PendingSurpacDtmCompanion(
                        layerId: pending.layerId,
                        displayName: pending.displayName,
                        stagedDtmURL: pending.stagedURL,
                        suggestedStrName: suggestedName,
                        utmZone: zone
                    )
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal muat \(pending.format.rawValue): \(error.localizedDescription)")
                }
            }
        }
    }

    func cancelPendingProGisUtmImport() {
        if let pending = pendingProGisUtmImport {
            try? FileManager.default.removeItem(at: pending.stagedURL)
        }
        pendingProGisUtmImport = nil
    }

    // MARK: - Surpac DTM Companion .str Pairing

    func attachSurpacCompanionStr(from strSourceURL: URL) {
        guard let pending = pendingSurpacDtmCompanion, let map = activeMap else { return }
        pendingSurpacDtmCompanion = nil
        busyMessage = "Memasangkan .dtm + .str Surpac..."

        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let compURL = try repo.attachCompanionStrFile(from: strSourceURL, toStagedDtmURL: pending.stagedDtmURL)
                let result = try repo.finalizeProGisLayerImport(
                    map: map,
                    layerId: pending.layerId,
                    displayName: pending.displayName,
                    stagedURL: pending.stagedDtmURL,
                    format: .surpacDtm,
                    utmZone: pending.utmZone,
                    companionStrURL: compURL
                )
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.busyMessage = nil
                    self.loadActiveMapData(mapId: map.id)
                    self.refreshMaps()
                    self.showToast("Surpac DTM '\(pending.displayName)' berhasil dimuat!")
                    self.focusOnFirstFeature(of: result.layer)
                    if let m3d = Mining3DLayerStore.shared.model(forLayerId: result.layer.id) {
                        self.active3DModel = m3d
                    }
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal memasangkan .str Surpac: \(error.localizedDescription)")
                }
            }
        }
    }

    func cancelPendingSurpacDtmCompanion() {
        if let pending = pendingSurpacDtmCompanion {
            try? FileManager.default.removeItem(at: pending.stagedDtmURL)
        }
        pendingSurpacDtmCompanion = nil
    }

    // MARK: - QGIS Raster Terrain Analysis (GeoTIFF Hillshade & Marching Squares Contours)

    func generateGeoTiffHillshade(azimuth: Double = 315.0, altitude: Double = 45.0, zFactor: Double = 1.5) {
        guard isIPadDevice, let map = activeMap, map.isRasterTiff else {
            showToast("Analisis Hillshade hanya tersedia pada peta GeoTIFF (.tif/.tiff) di iPad Pro.")
            return
        }
        busyMessage = "Menghitung Hillshade (Azimuth \(Int(azimuth))°, Alt \(Int(altitude))°)..."
        Task.detached(priority: .userInitiated) {
            do {
                let grid = try GeoTiffTerrainAnalyzer.loadElevationGrid(from: map, maxGridDim: 380)
                guard let img = GeoTiffTerrainAnalyzer.generateHillshade(from: grid, azimuthDeg: azimuth, altitudeDeg: altitude, zFactor: zFactor) else {
                    throw GeoTiffTerrainAnalyzer.TerrainError.cannotReadRaster("Gagal merender gambar Hillshade.")
                }
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.activeHillshadeImage = img
                    self?.showHillshade = true
                    self?.showToast(String(format: "Hillshade aktif (RL %.1f–%.1f m)", grid.minZ, grid.maxZ))
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal membuat Hillshade: \(error.localizedDescription)")
                }
            }
        }
    }

    func clearHillshade() {
        activeHillshadeImage = nil
        showHillshade = false
        showToast("Overlay Hillshade dimatikan")
    }

    func generateGeoTiffContours(intervalMeters: Double) {
        guard isIPadDevice, let map = activeMap, map.isRasterTiff else {
            showToast("Ekstraksi Kontur hanya tersedia pada peta GeoTIFF (.tif/.tiff) di iPad Pro.")
            return
        }
        guard map.transform.isGeoreferenced else {
            showToast("GeoTIFF belum tergeoreferensi. Lakukan Kalibrasi 2-Titik terlebih dahulu.")
            return
        }
        busyMessage = "Membuat garis kontur interval \(String(format: "%.1f", intervalMeters))m..."
        let title = "Kontur \(String(format: "%.0f", intervalMeters))m (\(map.name))"
        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let grid = try GeoTiffTerrainAnalyzer.loadElevationGrid(from: map, maxGridDim: 300)
                let res = GeoTiffTerrainAnalyzer.generateContours(
                    from: grid,
                    transform: map.transform,
                    intervalMeters: intervalMeters,
                    layerTitle: title
                )
                guard res.lineCount > 0 else {
                    throw GeoTiffTerrainAnalyzer.TerrainError.cannotReadRaster("Tidak ada kontur terbentuk pada interval \(intervalMeters)m (rentang data \(String(format: "%.1f–%.1f", grid.minZ, grid.maxZ))).")
                }
                _ = try repo.saveGeneratedContourLayer(map: map, document: res.document, title: title)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.busyMessage = nil
                    self.loadActiveMapData(mapId: map.id)
                    self.refreshMaps()
                    self.showToast("Berhasil membuat \(res.lineCount) garis kontur (\(String(format: "%.0f–%.0f", res.minLevel, res.maxLevel))m)!")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal membuat Kontur: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - QGIS Project (.qgs / .qgz) Reader & Interactive Layer Relinker

    func openQgisProject(from url: URL) {
        guard isIPadDevice else {
            showToast("Proyek QGIS (.qgs/.qgz) hanya didukung pada AMM Maps versi iPad.")
            return
        }
        busyMessage = "Membaca proyek QGIS..."
        Task.detached(priority: .userInitiated) {
            do {
                let session = try QgisProjectParser.parseProject(at: url)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.busyMessage = nil
                    if let epsg = session.projectEpsg,
                       let matched = IndonesiaUtmCatalog.allZones.first(where: { $0.epsg == epsg }) {
                        self.setUtmZone(matched)
                    }
                    self.activeQgisProjectSession = session
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal membuka proyek QGIS: \(error.localizedDescription)")
                }
            }
        }
    }

    func linkQgisProjectLayer(layerId: String, fileURL: URL) {
        guard var session = activeQgisProjectSession,
              let idx = session.layers.firstIndex(where: { $0.id == layerId }) else { return }
        // Copy picked security-scoped file into a safe temp staging URL so it stays readable when user taps "Muat Semua"
        let accessed = fileURL.startAccessingSecurityScopedResource()
        defer { if accessed { fileURL.stopAccessingSecurityScopedResource() } }
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("qgis_relink", isDirectory: true)
        try? FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let stagedCopy = tempDir.appendingPathComponent("\(UUID().uuidString)_\(fileURL.lastPathComponent)")
        try? FileManager.default.removeItem(at: stagedCopy)
        if (try? FileManager.default.copyItem(at: fileURL, to: stagedCopy)) != nil {
            session.layers[idx].linkedFileURL = stagedCopy
        } else {
            session.layers[idx].linkedFileURL = fileURL
        }
        activeQgisProjectSession = session
    }

    func commitQgisProjectSession() {
        guard let session = activeQgisProjectSession else { return }
        let linkedLayers = session.localFileLayers.filter { $0.linkedFileURL != nil }
        guard !linkedLayers.isEmpty else {
            showToast("Pilih minimal 1 file layer asli terlebih dahulu.")
            return
        }
        activeQgisProjectSession = nil
        busyMessage = "Memuat \(linkedLayers.count) layer proyek QGIS '\(session.projectTitle)'..."
        let zone = effectiveUtmZone(for: nil)

        Task.detached(priority: .userInitiated) { [repo] in
            do {
                // If project has a raster layer (.tif/.ecw/.pdf), open the first raster as base map; otherwise create OSM project canvas
                let rasterLayer = linkedLayers.first {
                    let e = $0.linkedFileURL?.pathExtension.lowercased() ?? ""
                    return e == "tif" || e == "tiff" || e == "ecw" || e == "pdf"
                }

                let baseMap: PdfMapRecord
                if let rLayer = rasterLayer, let rURL = rLayer.linkedFileURL {
                    let ext = rURL.pathExtension.lowercased()
                    if ext == "ecw" {
                        baseMap = try repo.importEcwAsGeoTiff(from: rURL, utmZone: zone).record
                    } else if ext == "tif" || ext == "tiff" {
                        baseMap = try repo.importGeoTiff(from: rURL, utmZone: zone)
                    } else {
                        baseMap = try repo.importGeoPdf(from: rURL)
                    }
                } else {
                    baseMap = repo.createOsmMap(name: "QGIS: \(session.projectTitle)", centerLat: nil, centerLon: nil)
                }

                var loadedVectorCount = 0
                for layerSpec in linkedLayers {
                    guard let fileURL = layerSpec.linkedFileURL else { continue }
                    if layerSpec.id == rasterLayer?.id { continue }
                    let ext = fileURL.pathExtension.lowercased()
                    if ext == "tif" || ext == "tiff" || ext == "ecw" || ext == "pdf" { continue }

                    if let staged = try? repo.stageFileForLayerImport(from: fileURL) {
                        let fmt = GisLayerFormat.detect(from: staged.stagedURL)
                        if fmt == .kml || fmt == .kmz {
                            _ = repo.finalizeKmlOrKmzImport(map: baseMap, layerId: staged.layerId, displayName: layerSpec.name, stagedURL: staged.stagedURL)
                            repo.updateLayerOpacity(layerId: staged.layerId, opacity: layerSpec.opacity)
                            repo.toggleLayerVisibility(layerId: staged.layerId, isVisible: layerSpec.isVisible)
                            loadedVectorCount += 1
                        } else if (try? repo.finalizeProGisLayerImport(
                            map: baseMap,
                            layerId: staged.layerId,
                            displayName: layerSpec.name,
                            stagedURL: staged.stagedURL,
                            format: fmt,
                            utmZone: zone,
                            initialOpacity: layerSpec.opacity,
                            initialVisible: layerSpec.isVisible
                        )) != nil {
                            loadedVectorCount += 1
                        }
                    }
                }

                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.busyMessage = nil
                    self.refreshMaps()
                    self.openMap(baseMap)
                    self.showToast("Proyek QGIS '\(session.projectTitle)' dimuat (\(loadedVectorCount) layer vektor + base map)!")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal memuat proyek QGIS: \(error.localizedDescription)")
                }
            }
        }
    }

    func exportGeoJson(destination: ExportDestination = .otherPlatforms) {
        guard let map = activeMap else { return }
        busyMessage = "Menyiapkan ekspor GeoJSON (QGIS)..."
        let pms = placemarks
        let digs = digitizedFeatures
        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let url = try repo.exportGeoJson(map: map, placemarks: pms, digitizedFeatures: digs)
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.pendingExport = PendingExportPayload(url: url, destination: destination)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal ekspor GeoJSON: \(error.localizedDescription)")
                }
            }
        }
    }

    func exportCsvPoints(destination: ExportDestination = .otherPlatforms) {
        guard let map = activeMap else { return }
        busyMessage = "Menyiapkan ekspor CSV (UTM + WGS84)..."
        let pms = placemarks
        let digs = digitizedFeatures
        let zone = selectedUtmZone
        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let url = try repo.exportCsvPoints(map: map, placemarks: pms, digitizedFeatures: digs, utmZonePref: zone)
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.pendingExport = PendingExportPayload(url: url, destination: destination)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal ekspor CSV: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - QGIS Digitizing Engine (Point / Polyline / Polygon)

    func startDigitize(_ type: DigitizeGeometryType) {
        digitizeDraftVertices = []
        selectedPlacemark = nil
        selectedKmlFeature = nil
        selectedDigitizedFeature = nil
        switch type {
        case .point:
            toolMode = .digitizePoint
            showToast("Mode Digitasi Titik aktif — ketuk peta untuk menaruh titik")
        case .polyline:
            toolMode = .digitizeLine
            showToast("Mode Digitasi Garis aktif — ketuk peta untuk menambah vertex, lalu Simpan")
        case .polygon:
            toolMode = .digitizePolygon
            showToast("Mode Digitasi Poligon aktif — ketuk minimal 3 titik area, lalu Simpan")
        }
        scheduleHandoffBroadcast()
    }

    func appendDigitizeVertex(_ geo: GeoPoint, fromMouse: Bool = false) {
        let resolved = fromMouse ? snapToNearestVertexIfEnabled(geo) : geo
        if toolMode == .digitizePoint {
            digitizeDraftVertices = [resolved]
            finishDigitizingToEditor()
            return
        }
        digitizeDraftVertices.append(resolved)
        scheduleHandoffBroadcast()
    }

    func appendMeasurePoint(_ geo: GeoPoint, fromMouse: Bool = false) {
        let resolved = fromMouse ? snapToNearestVertexIfEnabled(geo) : geo
        measurePoints.append(resolved)
    }

    func undoMeasurePoint() {
        guard !measurePoints.isEmpty else { return }
        measurePoints.removeLast()
    }

    /// Finds the nearest snap candidate (placemark, digitized vertex, or draft vertex) for Mouse Snapping preview & click.
    func nearestSnapTarget(for raw: GeoPoint, thresholdMeters: Double = 14.0) -> GeoPoint? {
        guard isIPadDevice && vertexSnappingEnabled else { return nil }
        var best: GeoPoint? = nil
        var bestDist = thresholdMeters
        for pm in placemarks {
            let p = GeoPoint(latitude: pm.latitude, longitude: pm.longitude, altitude: pm.altitude)
            let d = GeoMath.distanceMeters(raw, p)
            if d < bestDist { bestDist = d; best = p }
        }
        for df in digitizedFeatures {
            for p in df.coordinates {
                let d = GeoMath.distanceMeters(raw, p)
                if d < bestDist { bestDist = d; best = p }
            }
        }
        for p in digitizeDraftVertices {
            let d = GeoMath.distanceMeters(raw, p)
            if d < bestDist { bestDist = d; best = p }
        }
        return best
    }

    func snapToNearestVertexIfEnabled(_ raw: GeoPoint, thresholdMeters: Double = 14.0) -> GeoPoint {
        if let snapped = nearestSnapTarget(for: raw, thresholdMeters: thresholdMeters) {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            return snapped
        }
        return raw
    }

    /// Converts a completed Apple Pencil-only freehand stroke into a digitized polyline or polygon.
    func completePencilFreehandStroke(_ geoPoints: [GeoPoint]) {
        guard isIPadDevice && freehandSketchEnabled && geoPoints.count >= 2 else { return }
        if toolMode != .digitizeLine && toolMode != .digitizePolygon {
            toolMode = geoPoints.count >= 4 ? .digitizePolygon : .digitizeLine
        }
        // Simplify dense Pencil vertices to keep geometry clean
        var simplified: [GeoPoint] = [geoPoints[0]]
        for pt in geoPoints.dropFirst() {
            if let last = simplified.last, GeoMath.distanceMeters(last, pt) >= 0.4 {
                simplified.append(pt)
            }
        }
        if simplified.count < 2, let last = geoPoints.last {
            simplified.append(last)
        }
        digitizeDraftVertices = simplified
        if toolMode == .digitizePolygon && simplified.count < 3 {
            toolMode = .digitizeLine
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        finishDigitizingToEditor()
    }

    func undoDigitizeVertex() {
        guard !digitizeDraftVertices.isEmpty else { return }
        digitizeDraftVertices.removeLast()
        scheduleHandoffBroadcast()
    }

    func cancelDigitizing() {
        digitizeDraftVertices = []
        toolMode = .normal
        scheduleHandoffBroadcast()
    }

    func finishDigitizingToEditor() {
        let gType: DigitizeGeometryType
        switch toolMode {
        case .digitizePoint: gType = .point
        case .digitizeLine: gType = .polyline
        case .digitizePolygon: gType = .polygon
        default: return
        }

        let minNeeded = gType == .point ? 1 : (gType == .polyline ? 2 : 3)
        guard digitizeDraftVertices.count >= minNeeded else {
            showToast("Minimal \(minNeeded) vertex diperlukan untuk \(gType.label)")
            return
        }

        let num = digitizedFeatures.count + 1
        let defaultColor = gType == .polygon ? "#F59E0B" : (gType == .polyline ? "#38BDF8" : "#10B981")
        editingDigitizedDraft = DigitizedFeatureDraft(
            existingId: nil,
            layerName: gType == .polygon ? "Poligon Pit / Blok" : (gType == .polyline ? "Garis / Haul Road" : "Titik Digitasi"),
            title: "\(gType == .polygon ? "Area" : (gType == .polyline ? "Garis" : "Titik")) \(num)",
            description: "",
            geometryType: gType,
            coordinates: digitizeDraftVertices,
            strokeColorHex: defaultColor,
            fillColorHex: defaultColor,
            fillOpacity: 0.25,
            lineWidth: 3.0
        )
    }

    func beginEditDigitizedFeature(_ feature: DigitizedFeature) {
        selectedDigitizedFeature = nil
        editingDigitizedDraft = DigitizedFeatureDraft(
            existingId: feature.id,
            layerName: feature.layerName,
            title: feature.title,
            description: feature.description,
            geometryType: feature.geometryType,
            coordinates: feature.coordinates,
            strokeColorHex: feature.strokeColorHex,
            fillColorHex: feature.fillColorHex,
            fillOpacity: feature.fillOpacity,
            lineWidth: feature.lineWidth,
            oreGrade: feature.oreGrade,
            miningMethod: feature.miningMethod,
            assayValue: feature.assayValue,
            attributes: feature.attributes,
            createdAt: feature.createdAt
        )
    }

    func saveDigitizedDraft(_ draft: DigitizedFeatureDraft) {
        guard let map = activeMap else { return }
        let now = Date().timeIntervalSince1970
        let cleanTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = DigitizedFeature(
            id: draft.existingId ?? UUID().uuidString,
            mapId: map.id,
            layerName: draft.layerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Digitasi Lapangan" : draft.layerName,
            title: cleanTitle.isEmpty ? "Fitur Digitasi" : cleanTitle,
            description: draft.description,
            geometryType: draft.geometryType,
            coordinates: draft.coordinates,
            strokeColorHex: draft.strokeColorHex,
            fillColorHex: draft.fillColorHex,
            fillOpacity: draft.fillOpacity,
            lineWidth: draft.lineWidth,
            oreGrade: draft.oreGrade,
            miningMethod: draft.miningMethod,
            assayValue: draft.assayValue,
            attributes: draft.attributes,
            createdAt: draft.existingId != nil ? draft.createdAt : now,
            updatedAt: now
        )
        repo.upsertDigitizedFeature(record)
        digitizedFeatures = repo.listDigitizedFeatures(for: map.id)
        editingDigitizedDraft = nil
        digitizeDraftVertices = []
        toolMode = .normal
        showToast("Fitur '\(record.title)' disimpan • \(record.metricsSummary())")
        scheduleHandoffBroadcast()
    }

    func deleteDigitizedFeature(_ feature: DigitizedFeature) {
        repo.deleteDigitizedFeature(feature)
        if let map = activeMap {
            digitizedFeatures = repo.listDigitizedFeatures(for: map.id)
        }
        selectedDigitizedFeature = nil
        showToast("Fitur '\(feature.title)' dihapus")
        scheduleHandoffBroadcast()
    }

    func focusOnDigitizedFeature(_ feature: DigitizedFeature) {
        if let pt = feature.primaryGeoPoint {
            focusOnGeoPoint(pt, zoom: activeMap?.isOsmMap == true ? 17.0 : 4.0)
        }
    }

    // MARK: - Apple Continuity Handoff (iPhone <-> iPad Seamless Resume)

    func buildHandoffPayload() -> HandoffSessionPayload? {
        guard let map = activeMap else { return nil }
        let center = crosshairGeo ?? gpsState.geoPoint ?? map.transform.centerGeo() ?? GeoPoint(latitude: -2.5489, longitude: 118.0149)
        let activeDigType: String?
        switch toolMode {
        case .digitizePoint: activeDigType = DigitizeGeometryType.point.rawValue
        case .digitizeLine: activeDigType = DigitizeGeometryType.polyline.rawValue
        case .digitizePolygon: activeDigType = DigitizeGeometryType.polygon.rawValue
        default: activeDigType = nil
        }

        return HandoffSessionPayload(
            mapId: map.id,
            mapName: map.name,
            isOsmMap: map.isOsmMap,
            osmBasemapStyleRaw: osmBasemapStyle.rawValue,
            transform: map.transform,
            centerLat: center.latitude,
            centerLon: center.longitude,
            zoomLevel: currentZoomLevel,
            coordFormatRaw: coordFormat.rawValue,
            utmZoneId: selectedUtmZone.id,
            stakeoutTarget: stakeoutTarget,
            placemarks: placemarks,
            digitizedFeatures: digitizedFeatures,
            draftVertices: digitizeDraftVertices,
            activeDigitizeTypeRaw: activeDigType,
            sourceDeviceName: UIDevice.current.name,
            timestamp: Date().timeIntervalSince1970
        )
    }

    func scheduleHandoffBroadcast() {
        guard activeMap != nil else { return }
        handoffThrottleTask?.cancel()
        handoffThrottleTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled, let self, let payload = self.buildHandoffPayload() else { return }
            self.handoffManager.updateHandoff(payload: payload)
        }
    }

    func restoreFromHandoffActivity(_ activity: NSUserActivity) {
        guard let payload = handoffManager.decodeIncomingActivity(activity) else { return }
        restoreFromHandoffPayload(payload)
    }

    func restoreFromHandoffPayload(_ payload: HandoffSessionPayload) {
        refreshMaps()
        // 1. Find existing map by ID or Name; otherwise create synced OSM canvas with same transform & name
        let targetMap: PdfMapRecord
        if let exact = maps.first(where: { $0.id == payload.mapId }) {
            targetMap = exact
        } else if let byName = maps.first(where: { $0.name.caseInsensitiveCompare(payload.mapName) == .orderedSame }) {
            targetMap = byName
        } else {
            let created = repo.createOsmMap(
                name: "\(payload.mapName) (Handoff)",
                centerLat: payload.centerLat,
                centerLon: payload.centerLon
            )
            refreshMaps()
            targetMap = created
        }

        // 2. Restore user preferences & Basemap
        if let fmt = CoordFormat(rawValue: payload.coordFormatRaw) {
            coordFormat = fmt
        }
        setUtmZone(IndonesiaUtmCatalog.byId(payload.utmZoneId))
        if let style = OsmBasemapStyle(rawValue: payload.osmBasemapStyleRaw) {
            setOsmBasemapStyle(style)
        }

        // 3. Merge incoming placemarks & digitized features so zero progress is lost!
        for var pm in payload.placemarks {
            pm.mapId = targetMap.id
            repo.upsertPlacemark(pm)
        }
        for var df in payload.digitizedFeatures {
            df.mapId = targetMap.id
            repo.upsertDigitizedFeature(df)
        }

        // 4. Open map and restore exact viewport, stakeout, and (on iPad) in-progress digitizing vertices
        openMap(targetMap)
        stakeoutTarget = payload.stakeoutTarget
        if isIPadDevice {
            digitizeDraftVertices = payload.draftVertices
            if let rawDig = payload.activeDigitizeTypeRaw, let digType = DigitizeGeometryType(rawValue: rawDig) {
                switch digType {
                case .point: toolMode = .digitizePoint
                case .polyline: toolMode = .digitizeLine
                case .polygon: toolMode = .digitizePolygon
                }
            }
        }

        let targetGeo = GeoPoint(latitude: payload.centerLat, longitude: payload.centerLon)
        crosshairGeo = targetGeo
        let restoredZoom = payload.zoomLevel > 1.0 ? payload.zoomLevel : (targetMap.isOsmMap ? 16.0 : 2.5)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            self?.focusOnGeoPoint(targetGeo, zoom: restoredZoom)
        }

        let msg = "Melanjutkan sesi dari \(payload.sourceDeviceName): '\(payload.mapName)' (\(payload.placemarks.count) titik)"
        handoffBannerMessage = msg
        showToast(msg)
    }

    func exportHandoffSessionPackage(destination: ExportDestination = .airDrop) {
        guard let payload = buildHandoffPayload() else {
            showToast("Buka peta terlebih dahulu untuk mengirim sesi Handoff")
            return
        }
        do {
            let url = try handoffManager.exportSessionFile(payload: payload, in: repo.exportsDirectoryURL)
            pendingExport = PendingExportPayload(url: url, destination: destination)
        } catch {
            showToast("Gagal membuat paket sesi: \(error.localizedDescription)")
        }
    }

    func importHandoffSessionPackage(from url: URL) {
        do {
            let payload = try handoffManager.importSessionFile(from: url)
            restoreFromHandoffPayload(payload)
        } catch {
            showToast("Gagal membuka sesi .ammproj: \(error.localizedDescription)")
        }
    }

    // MARK: - Open-In / Share Sheet File Handler

    func handleIncomingFileURL(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        if !isIPadDevice && Self.iPadOnlyProExtensions.contains(ext) {
            showToast("Format .\(ext.uppercased()) khusus AMM Maps versi iPad. Di iPhone mendukung GeoPDF, OSM, KMZ/KML, & DXF.")
            return
        }
        switch ext {
        case "pdf":
            importGeoPdf(from: url)
        case "tif", "tiff":
            importGeoTiff(from: url)
        case "ecw":
            importEcwAutoConvert(from: url)
        case "qgs", "qgz":
            openQgisProject(from: url)
        case "ammproj":
            importHandoffSessionPackage(from: url)
        case "kml", "kmz", "dxf", "gpkg", "shp", "zip", "csv", "tsv", "txt", "00t", "bmf", "str", "dtm", "mdl", "geojson", "json":
            if activeMap != nil {
                importVectorFile(from: url)
            } else if let firstMap = maps.first {
                openMap(firstMap)
                importVectorFile(from: url)
            } else {
                let osm = repo.createOsmMap(name: "Proyek GIS (\(url.deletingPathExtension().lastPathComponent))", centerLat: nil, centerLon: nil)
                refreshMaps()
                openMap(osm)
                importVectorFile(from: url)
            }
        default:
            showToast(isIPadDevice
                      ? "Format .\(ext) tidak didukung. Gunakan GeoPDF, TIFF, ECW, QGIS (.qgs/.qgz), GPKG, SHP, CSV, Vulcan (.00t/.bmf), Surpac (.str/.dtm/.mdl), DXF, KMZ, KML, atau GeoJSON."
                      : "Format .\(ext) tidak didukung di iPhone. Gunakan GeoPDF (.pdf), KMZ, KML, DXF, atau sesi .ammproj.")
        }
    }

    // MARK: - v5.1.0 Field & iPad Analysis Actions

    func setAutoWatermarkEnabled(_ enabled: Bool) {
        autoWatermarkEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: PrefKeys.autoWatermark)
    }

    func toggleVertexSnapping() {
        vertexSnappingEnabled.toggle()
        showToast(vertexSnappingEnabled ? "Snapping (Mouse): Aktif" : "Snapping (Mouse): Nonaktif")
    }

    func toggleFreehandSketch() {
        freehandSketchEnabled.toggle()
        if freehandSketchEnabled && toolMode == .normal {
            toolMode = .digitizePolygon
        }
        showToast(freehandSketchEnabled ? "Sketsa Freehand (Apple Pencil): Aktif" : "Sketsa Freehand: Nonaktif")
    }

    func toggleUnsafeRadiusMute() {
        unsafeRadiusMuted.toggle()
        if unsafeRadiusMuted {
            LiveActivityBannerService.shared.stopUnsafeRadiusSpeech()
        }
    }

    private func startUnsafeRadiusRepeatingLoop() {
        unsafeRadiusAlertTask?.cancel()
        unsafeRadiusAlertTask = Task { [weak self] in
            var tick = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_150_000_000)
                tick += 1
                await MainActor.run {
                    guard let self else { return }
                    let hasEnabled = self.hazardZones.contains(where: \.isEnabled)
                    if hasEnabled, let alert = self.geofenceAlert, alert.isInside, !self.unsafeRadiusMuted {
                        if tick % 4 == 0 {
                            LiveActivityBannerService.shared.triggerUnsafeRadiusAlert()
                        } else {
                            LiveActivityBannerService.shared.triggerPanicVibrationBurst()
                        }
                    }
                }
            }
        }
    }

    private func handleLiveGpsUpdateV5(_ gps: GpsLocationState) {
        guard gps.hasFix, let lat = gps.latitude, let lon = gps.longitude else { return }
        let userGeo = GeoPoint(latitude: lat, longitude: lon, altitude: gps.altitudeMeters)

        // Auto-dismiss out-of-bounds banner once GPS enters map area
        if let map = activeMap, !map.isOsmMap, map.transform.isGeoreferenced, outOfBoundsGpsBanner {
            if let pt = map.transform.geoToPage(lat: lat, lon: lon),
               pt.x >= -0.05 && pt.x <= 1.05 && pt.y >= -0.05 && pt.y <= 1.05 {
                outOfBoundsGpsBanner = false
            }
        }

        // 1. Live Dynamic Island & Lock Screen Banner for active Stakeout + Auto-Next <= 20cm
        if let st = stakeoutTarget {
            let dist = GeoMath.distanceMeters(userGeo, st.geoPoint)
            let brg = GeoMath.bearingDegrees(userGeo, st.geoPoint)
            let qProg = stakeoutQueue.count > 1 ? "\(stakeoutQueueIndex + 1)/\(stakeoutQueue.count)" : ""

            // Only show stakeout on Dynamic Island if not overridden by an urgent Unsafe Radius alert
            if geofenceAlert?.isInside != true {
                LiveActivityBannerService.shared.updateStakeoutBanner(
                    label: st.label,
                    distanceMeters: dist,
                    bearingDeg: brg,
                    queueProgress: qProg
                )
            }

            if stakeoutQueue.count > 1 && dist <= 0.20 {
                if let since = stakeoutArrivedSince {
                    if Date().timeIntervalSince(since) >= 2.0 {
                        stakeoutArrivedSince = nil
                        advanceStakeoutQueue(markCurrentDone: true)
                    }
                } else {
                    stakeoutArrivedSince = Date()
                }
            } else {
                stakeoutArrivedSince = nil
            }
        }

        // 2. Instant Unsafe Radius evaluation
        reEvaluateHazardZonesNow(gps: gps)
    }

    func reEvaluateHazardZonesNow(gps: GpsLocationState? = nil) {
        let g = gps ?? gpsState
        let activeZones = hazardZones.filter(\.isEnabled)
        syncBackgroundLocationMode()
        if g.hasFix, let lat = g.latitude, let lon = g.longitude, !activeZones.isEmpty {
            let userGeo = GeoPoint(latitude: lat, longitude: lon, altitude: g.altitudeMeters)
            let prev = geofenceAlert
            let alert = GeofenceHazardEngine.evaluate(userGeo: userGeo, zones: activeZones, layers: kmlLayers)
            if alert != prev {
                if prev?.isInside == true && alert?.isInside != true {
                    unsafeRadiusMuted = false
                    LiveActivityBannerService.shared.stopUnsafeRadiusSpeech()
                    if stakeoutTarget == nil {
                        LiveActivityBannerService.shared.clearUnsafeRadiusBanner()
                    }
                }
                geofenceAlert = alert
                if let a = alert, a.isInside, prev?.isInside != true, !unsafeRadiusMuted {
                    LiveActivityBannerService.shared.triggerUnsafeRadiusAlert()
                }
            }
            if let a = alert {
                LiveActivityBannerService.shared.updateUnsafeRadiusIsland(
                    zoneName: a.zoneName,
                    isInside: a.isInside,
                    distanceMeters: a.distanceToEdgeMeters
                )
            } else if stakeoutTarget == nil {
                LiveActivityBannerService.shared.clearUnsafeRadiusBanner()
            }
        } else {
            if geofenceAlert != nil || unsafeRadiusMuted {
                geofenceAlert = nil
                unsafeRadiusMuted = false
            }
            LiveActivityBannerService.shared.stopUnsafeRadiusSpeech()
            if stakeoutTarget == nil {
                LiveActivityBannerService.shared.clearUnsafeRadiusBanner()
            }
        }
    }

    // Long-Press Drag-to-Move Pin (Auto-save immediately)
    func movePlacemarkOnPdf(_ pm: UserPlacemark, to newPage: PagePoint) {
        guard let map = activeMap else { return }
        var updated = pm
        updated.pageX = newPage.x
        updated.pageY = newPage.y
        if map.transform.isGeoreferenced, let geo = map.transform.pageToGeo(x: newPage.x, y: newPage.y) {
            updated.latitude = geo.latitude
            updated.longitude = geo.longitude
        }
        persistMovedPlacemark(updated)
    }

    func movePlacemarkOnOsm(_ pm: UserPlacemark, to newGeo: GeoPoint) {
        var updated = pm
        updated.latitude = newGeo.latitude
        updated.longitude = newGeo.longitude
        persistMovedPlacemark(updated)
    }

    private func persistMovedPlacemark(_ updated: UserPlacemark) {
        var moved = updated
        moved.updatedAt = Date().timeIntervalSince1970
        let finalPm = collabStatus.isActive
            ? moved.withCollabAuthor(
                userName: collabStatus.userName,
                areaName: collabStatus.areaName,
                roomCode: collabStatus.roomCode,
                isNew: false
            )
            : moved
        repo.upsertPlacemark(finalPm)
        if collabStatus.isActive {
            collabManager.pushUpsert(finalPm)
        }
        placemarks = repo.listPlacemarks(for: finalPm.mapId)
        if selectedPlacemark?.id == finalPm.id {
            selectedPlacemark = finalPm
        }
        scheduleHandoffBroadcast()
        showToast("Posisi pin diperbarui")
    }

    // MARK: - v7.2.0 Real-Time Online Shift Grade Control Collaboration

    func joinCollabRoom(_ config: CollabConfig) {
        let cleanUser = config.userName.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanRoom = config.cleanRoomCode
        guard !cleanUser.isEmpty, !cleanRoom.isEmpty else {
            showToast("Isi Nama User dan Kode Room terlebih dahulu")
            return
        }
        var normalized = config
        normalized.userName = cleanUser
        normalized.roomCode = cleanRoom
        normalized.areaName = config.areaName.trimmingCharacters(in: .whitespacesAndNewlines)
        if normalized.areaName.isEmpty { normalized.areaName = "Barat" }
        collabConfig = normalized

        let localPoints: [UserPlacemark] = normalized.autoSyncLocalOnJoin
            ? placemarks.map { pm in
                pm.collabUpdatedBy.isEmpty
                    ? pm.withCollabAuthor(userName: cleanUser, areaName: normalized.areaName, roomCode: cleanRoom, isNew: true)
                    : pm
            }
            : []

        collabManager.joinRoom(config: normalized, localMapPoints: localPoints)
        showToast("Menghubungkan ke Room \(cleanRoom) (\(normalized.areaName))...")
    }

    func leaveCollabRoom() {
        collabManager.leaveRoom(clearPending: true)
        showToast("Keluar dari Room Kolaborasi")
    }

    func syncCollabBatchNow() {
        guard collabStatus.isActive else { return }
        let pts = placemarks.map { pm in
            pm.collabUpdatedBy.isEmpty
                ? pm.withCollabAuthor(userName: collabStatus.userName, areaName: collabStatus.areaName, roomCode: collabStatus.roomCode, isNew: true)
                : pm
        }
        collabManager.pushManualBatchSync(localPoints: pts)
        showToast("Sinkronisasi \(pts.count) titik ke Room \(collabStatus.roomCode)...")
    }

    private func remoteTimestampSeconds(_ rawMs: Int64, fallback: Double) -> Double {
        guard rawMs > 0 else { return fallback }
        // Accept both milliseconds (>= 1e12) and seconds defensively
        return rawMs > 1_000_000_000_000 ? (Double(rawMs) / 1000.0) : Double(rawMs)
    }

    private func remoteToLocalPlacemark(
        _ remote: CollabRemotePoint,
        map: PdfMapRecord,
        roomCode: String,
        existing: UserPlacemark?
    ) -> UserPlacemark {
        let computedPage = map.isOsmMap ? nil : map.transform.geoToPage(lat: remote.latitude, lon: remote.longitude)
        let sym = AvenzaSymbolCatalog.byId(remote.symbolId)
        var attrs = remote.attributes
        if !remote.createdBy.isEmpty { attrs["collab_created_by"] = remote.createdBy }
        if !remote.updatedBy.isEmpty { attrs["collab_updated_by"] = remote.updatedBy }
        if !remote.updatedByArea.isEmpty { attrs["collab_updated_by_area"] = remote.updatedByArea }
        if !roomCode.isEmpty { attrs["collab_room_code"] = roomCode }

        let nowSec = Date().timeIntervalSince1970
        let createdSec = remoteTimestampSeconds(remote.createdAtMs, fallback: existing?.createdAt ?? nowSec)
        let updatedSec = remoteTimestampSeconds(remote.updatedAtMs, fallback: nowSec)

        return UserPlacemark(
            id: remote.id,
            mapId: map.id,
            title: remote.title.isEmpty ? "Titik GC" : remote.title,
            description: remote.description,
            category: remote.category.isEmpty ? "Grade Control" : remote.category,
            colorHex: remote.colorHex.isEmpty ? sym.fallbackColorHex : remote.colorHex,
            symbolId: sym.id,
            sourceLayerId: existing?.sourceLayerId,
            folderPath: remote.folderPath,
            oreGrade: remote.oreGrade,
            miningMethod: remote.miningMethod,
            assayValue: remote.assayValue,
            attributes: attrs,
            latitude: remote.latitude,
            longitude: remote.longitude,
            altitude: remote.altitude,
            pageX: computedPage?.x ?? existing?.pageX,
            pageY: computedPage?.y ?? existing?.pageY,
            gpsAccuracyMeters: remote.gpsAccuracyMeters,
            photoPath: existing?.photoPath,
            createdAt: createdSec,
            updatedAt: updatedSec
        )
    }

    private func applyRemoteCollabSnapshot(points: [CollabRemotePoint], deletedIds: Set<String>) {
        guard let map = activeMap else { return }
        let roomCode = collabStatus.roomCode
        let existingList = repo.listPlacemarks(for: map.id)
        let existingById = Dictionary(uniqueKeysWithValues: existingList.map { ($0.id, $0) })
        var changed = 0

        for delId in deletedIds {
            if let ex = existingById[delId] {
                repo.deletePlacemark(ex)
                changed += 1
            }
        }
        for pt in points {
            let ex = existingById[pt.id]
            let remoteUpdatedSec = remoteTimestampSeconds(pt.updatedAtMs, fallback: Date().timeIntervalSince1970)
            if ex == nil || remoteUpdatedSec >= (ex?.updatedAt ?? 0) {
                let mapped = remoteToLocalPlacemark(pt, map: map, roomCode: roomCode, existing: ex)
                repo.upsertPlacemark(mapped)
                changed += 1
            }
        }
        if changed > 0 {
            let refreshed = repo.listPlacemarks(for: map.id)
            placemarks = refreshed
            if let selId = selectedPlacemark?.id {
                selectedPlacemark = refreshed.first(where: { $0.id == selId })
            }
            refreshMaps()
        }
    }

    private func applyRemoteCollabUpsert(point: CollabRemotePoint, event: CollabActivityItem?) {
        guard let map = activeMap else { return }
        let roomCode = collabStatus.roomCode
        let existing = placemarks.first(where: { $0.id == point.id })
        let remoteUpdatedSec = remoteTimestampSeconds(point.updatedAtMs, fallback: Date().timeIntervalSince1970)
        if let ex = existing, ex.updatedAt > remoteUpdatedSec + 0.001 {
            return
        }
        let mapped = remoteToLocalPlacemark(point, map: map, roomCode: roomCode, existing: existing)
        repo.upsertPlacemark(mapped)
        let refreshed = repo.listPlacemarks(for: map.id)
        placemarks = refreshed
        if selectedPlacemark?.id == mapped.id {
            selectedPlacemark = mapped
        }
        refreshMaps()
        if let ev = event {
            showToast("Live: \(ev.formattedHeadline())")
        }
    }

    private func applyRemoteCollabDelete(pointId: String, event: CollabActivityItem?) {
        guard let map = activeMap else { return }
        if let ex = placemarks.first(where: { $0.id == pointId }) {
            repo.deletePlacemark(ex)
            placemarks = repo.listPlacemarks(for: map.id)
            if selectedPlacemark?.id == pointId {
                selectedPlacemark = nil
            }
            refreshMaps()
        }
        if let ev = event {
            showToast("Live: \(ev.formattedHeadline())")
        }
    }

    // Radius Tidak Aman Controls (instant re-evaluation & clear on delete/toggle)
    func addCircularHazardZoneAtCurrentFocus(name: String, kind: HazardZoneKind, radiusMeters: Double) {
        let center = gpsState.geoPoint ?? crosshairGeo ?? activeMap?.transform.centerGeo() ?? GeoPoint(latitude: -2.55, longitude: 118.0)
        hazardZones.append(HazardZone(name: name, kind: kind, center: center, radiusMeters: radiusMeters))
        reEvaluateHazardZonesNow()
        let rTxt = radiusMeters < 1.0 ? String(format: "%.0f cm", radiusMeters * 100.0) : "\(Int(radiusMeters)) m"
        showToast("Radius tidak aman '\(name)' (\(rTxt)) aktif")
    }

    func addLayerHazardZone(layer: KmlLayerRecord, kind: HazardZoneKind) {
        hazardZones.append(HazardZone(name: layer.name, kind: kind, sourceLayerId: layer.id))
        reEvaluateHazardZonesNow()
        showToast("Layer '\(layer.name)' ditandai tidak aman")
    }

    func toggleHazardZone(id: String) {
        guard let i = hazardZones.firstIndex(where: { $0.id == id }) else { return }
        hazardZones[i].isEnabled.toggle()
        reEvaluateHazardZonesNow()
    }

    func deleteHazardZone(id: String) {
        hazardZones.removeAll { $0.id == id }
        reEvaluateHazardZonesNow()
    }

    // LiDAR Result -> Placemark
    func openAddPlacemarkWithLidarSummary(_ summary: String) {
        let geo = gpsState.geoPoint ?? crosshairGeo ?? activeMap?.transform.centerGeo() ?? GeoPoint(latitude: -2.55, longitude: 118.0)
        editingDraft = PlacemarkDraft(
            existingId: nil,
            title: "Scan LiDAR #\(placemarks.count + 1)",
            description: summary,
            category: "Pit Survey",
            colorHex: "#0284C7",
            symbolId: "blue_pin",
            attributes: ["_template": FieldFormTemplate.pitSurvey.rawValue, "LiDAR": summary],
            latitude: geo.latitude,
            longitude: geo.longitude,
            altitude: gpsState.altitudeMeters,
            pageX: nil,
            pageY: nil,
            gpsAccuracyMeters: gpsState.accuracyMeters,
            photoPath: nil
        )
    }

    // iPad Pro Cross-Section & Cut/Fill Helpers
    func currentCrosshairOrCenterGeo() -> GeoPoint {
        crosshairGeo ?? gpsState.geoPoint ?? activeMap?.transform.centerGeo() ?? GeoPoint(latitude: -2.55, longitude: 118.0)
    }

    func currentSectionLineEndpoints() -> (GeoPoint, GeoPoint)? {
        if measurePoints.count >= 2, let a = measurePoints.first, let b = measurePoints.last {
            return (a, b)
        }
        if digitizeDraftVertices.count >= 2, let a = digitizeDraftVertices.first, let b = digitizeDraftVertices.last {
            return (a, b)
        }
        return nil
    }

    func loadedMining3DModelsForActiveMap() -> [(name: String, model: Mining3DModel)] {
        var out: [(String, Mining3DModel)] = []
        for layer in kmlLayers where layer.isVisible {
            if let m = Mining3DLayerStore.shared.model(forLayerId: layer.id) {
                out.append((layer.name, m))
            }
        }
        return out
    }

    // iPad Pro 3D Drillhole CSV Importer
    func importDrillholeDataset(collarURL: URL, surveyURL: URL?, assayURL: URL?, gradeHint: String) {
        guard isIPadDevice, let map = activeMap else {
            showToast("3D Drillhole Viewer khusus AMM Maps iPad.")
            return
        }
        busyMessage = "Memproses Drillhole 3D (Collar/Survey/Assay)..."
        let zone = effectiveUtmZone(for: nil)
        let layerId = UUID().uuidString
        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let res = try DrillholeParser.parseDrillholes(
                    collarURL: collarURL,
                    surveyURL: surveyURL,
                    assayURL: assayURL,
                    utmZone: zone,
                    gradeColumnHint: gradeHint.isEmpty ? nil : gradeHint,
                    layerId: layerId
                )
                _ = try repo.saveGeneratedContourLayer(map: map, document: res.document, title: "Drillholes (\(res.holeCount) BH)")
                let model3d = Mining3DModel.mesh(id: UUID().uuidString, layerId: layerId, mesh: res.mesh3D)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.busyMessage = nil
                    self.loadActiveMapData(mapId: map.id)
                    self.refreshMaps()
                    self.active3DModel = model3d
                    self.showToast("Berhasil impor \(res.holeCount) lubang bor (\(res.intervalCount) interval)!")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal impor Drillhole CSV: \(error.localizedDescription)")
                }
            }
        }
    }

    // iPad Pro QGIS-Style Print-Ready PDF Map Report Composer
    func generatePrintPdfReport(options: PrintReportOptions) {
        guard isIPadDevice, let map = activeMap else { return }
        busyMessage = "Menyusun Laporan Peta PDF PT AMM..."
        let pms = placemarks
        let layers = kmlLayers
        let digs = digitizedFeatures
        let zone = effectiveUtmZone(for: nil)
        Task.detached(priority: .userInitiated) {
            do {
                var snapImg: UIImage? = nil
                if !map.isOsmMap {
                    let fileURL = URL(fileURLWithPath: map.filePath)
                    if map.isRasterTiff {
                        snapImg = UIImage(contentsOfFile: fileURL.path)
                    } else if let doc = PDFDocument(url: fileURL), let page = doc.page(at: 0) {
                        let bounds = page.bounds(for: .mediaBox)
                        let scale = min(1600.0 / max(1, bounds.width), 1600.0 / max(1, bounds.height))
                        let sz = CGSize(width: bounds.width * scale, height: bounds.height * scale)
                        snapImg = page.thumbnail(of: sz, for: .mediaBox)
                    }
                }
                let outURL = FileManager.default.temporaryDirectory
                    .appendingPathComponent("Laporan_AMM_\(Int(Date().timeIntervalSince1970)).pdf")
                let pdfURL = try PdfMapReportComposer.composePdfReport(
                    map: map,
                    mapImage: snapImg,
                    placemarks: pms,
                    layers: layers,
                    digitized: digs,
                    utmZone: zone,
                    options: options,
                    outputURL: outURL
                )
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.pendingExport = PendingExportPayload(url: pdfURL, destination: .otherPlatforms)
                    self?.showToast("Laporan PDF PT AMM siap dicetak / dibagikan!")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal membuat Laporan PDF: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - iPad v6.0 Super GIS / Mining CAD Helpers

    /// Returns all usable polygons from BOTH Digitized Features AND visible imported layers (DXF, SHP, KMZ, GPKG, GeoJSON).
    func allAvailablePolygons() -> [DigitizedFeature] {
        var out = digitizedFeatures.filter { $0.geometryType == .polygon && $0.coordinates.count >= 3 }
        let mapId = activeMap?.id ?? ""
        for layer in kmlLayers where layer.isVisible {
            guard let doc = layer.document else { continue }
            for (fi, feat) in doc.features.enumerated() {
                for (gi, geom) in feat.geometries.enumerated() {
                    if case .polygon(let outer, _) = geom, outer.count >= 3 {
                        let clean = (outer.count >= 4 && outer.first == outer.last) ? Array(outer.dropLast()) : outer
                        if clean.count >= 3 {
                            let label = feat.name.isEmpty ? "\(layer.name) #\(fi + 1)" : "\(feat.name) [\(layer.name)]"
                            out.append(DigitizedFeature(
                                id: "lyr_poly_\(layer.id)_\(fi)_\(gi)",
                                mapId: mapId,
                                layerName: layer.name,
                                title: label,
                                description: feat.description,
                                geometryType: .polygon,
                                coordinates: clean,
                                attributes: feat.attributes
                            ))
                        }
                    }
                }
            }
        }
        return out
    }

    /// Returns all usable polylines from BOTH Digitized Features AND visible imported layers (DXF, SHP, KMZ, GPKG, GeoJSON).
    func allAvailablePolylines() -> [DigitizedFeature] {
        var out = digitizedFeatures.filter { $0.geometryType == .polyline && $0.coordinates.count >= 2 }
        let mapId = activeMap?.id ?? ""
        for layer in kmlLayers where layer.isVisible {
            guard let doc = layer.document else { continue }
            for (fi, feat) in doc.features.enumerated() {
                for (gi, geom) in feat.geometries.enumerated() {
                    if case .lineString(let pts) = geom, pts.count >= 2 {
                        let label = feat.name.isEmpty ? "\(layer.name) Line #\(fi + 1)" : "\(feat.name) [\(layer.name)]"
                        out.append(DigitizedFeature(
                            id: "lyr_line_\(layer.id)_\(fi)_\(gi)",
                            mapId: mapId,
                            layerName: layer.name,
                            title: label,
                            description: feat.description,
                            geometryType: .polyline,
                            coordinates: pts,
                            attributes: feat.attributes
                        ))
                    }
                }
            }
        }
        return out
    }

    /// Unified list of all vector features (digitized + visible imported layers) for CAD/QGIS plugins & AI Copilot.
    func allAvailableVectorFeatures() -> [DigitizedFeature] {
        let mapId = activeMap?.id ?? ""
        var out = digitizedFeatures
        var seen = Set(out.map(\.id))
        for p in allAvailablePolygons() where seen.insert(p.id).inserted { out.append(p) }
        for l in allAvailablePolylines() where seen.insert(l.id).inserted { out.append(l) }
        for layer in kmlLayers where layer.isVisible {
            guard let doc = layer.document else { continue }
            for (fi, feat) in doc.features.prefix(200).enumerated() {
                for (gi, geom) in feat.geometries.enumerated() {
                    if case .point(let pt) = geom {
                        let fid = "lyr_pt_\(layer.id)_\(fi)_\(gi)"
                        if seen.insert(fid).inserted {
                            out.append(DigitizedFeature(
                                id: fid,
                                mapId: mapId,
                                layerName: layer.name,
                                title: feat.name.isEmpty ? "\(layer.name) Pt #\(fi + 1)" : feat.name,
                                description: feat.description,
                                geometryType: .point,
                                coordinates: [pt],
                                attributes: feat.attributes
                            ))
                        }
                    }
                }
            }
        }
        return out
    }

    /// Unified elevation points from placemarks, digitized vertices, and visible imported layers (for TIN/Contours/IDW).
    func allAvailableElevationPoints(utmZone: IndonesiaUtmZone? = nil) -> [Vec3D] {
        let zObj = utmZone ?? effectiveUtmZone(for: nil)
        let zn = zObj.zone ?? 51
        let south = zObj.isSouthern ?? true
        let fallbackAlt = gpsState.altitudeMeters ?? 100.0
        var raw: [Vec3D] = []

        for pm in placemarks {
            let u = ProjectionMath.wgs84ToUtm(latDeg: pm.latitude, lonDeg: pm.longitude, forcedZone: zn, forcedSouthern: south)
            raw.append(Vec3D(x: u.easting, y: u.northing, z: pm.altitude ?? fallbackAlt))
        }
        for df in digitizedFeatures {
            for c in df.coordinates {
                if let alt = c.altitude {
                    let u = ProjectionMath.wgs84ToUtm(latDeg: c.latitude, lonDeg: c.longitude, forcedZone: zn, forcedSouthern: south)
                    raw.append(Vec3D(x: u.easting, y: u.northing, z: alt))
                }
            }
        }
        if raw.count < 3 {
            for layer in kmlLayers where layer.isVisible {
                guard let doc = layer.document else { continue }
                for feat in doc.features.prefix(400) {
                    for geom in feat.geometries {
                        let pts: [GeoPoint]
                        switch geom {
                        case .point(let p): pts = [p]
                        case .lineString(let arr): pts = arr
                        case .polygon(let outer, _): pts = outer
                        }
                        for c in pts {
                            let u = ProjectionMath.wgs84ToUtm(latDeg: c.latitude, lonDeg: c.longitude, forcedZone: zn, forcedSouthern: south)
                            raw.append(Vec3D(x: u.easting, y: u.northing, z: c.altitude ?? fallbackAlt))
                            if raw.count >= 1200 { break }
                        }
                        if raw.count >= 1200 { break }
                    }
                    if raw.count >= 1200 { break }
                }
            }
        }
        // Deduplicate near-identical XY coordinates (< 0.05m) to prevent Delaunay collinearity issues
        var dedup: [Vec3D] = []
        var seen = Set<String>()
        for v in raw {
            let key = "\(Int((v.x * 20).rounded()))_\(Int((v.y * 20).rounded()))"
            if seen.insert(key).inserted { dedup.append(v) }
        }
        return dedup
    }

    func jumpToGeo(_ geo: GeoPoint) {
        focusOnGeoPoint(geo, zoom: activeMap?.isOsmMap == true ? 17.5 : 4.5)
    }

    func saveGeneratedLayerToActiveMap(_ doc: KmlDocument, title: String) {
        guard let map = activeMap else {
            showToast("Buka peta terlebih dahulu.")
            return
        }
        busyMessage = "Menyimpan layer '\(title)'..."
        Task.detached(priority: .userInitiated) { [repo] in
            do {
                let layer = try repo.saveGeneratedContourLayer(map: map, document: doc, title: title)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.busyMessage = nil
                    self.loadActiveMapData(mapId: map.id)
                    self.refreshMaps()
                    self.showToast("Layer '\(title)' berhasil ditambahkan (\(layer.featureCount) fitur)")
                    self.focusOnFirstFeature(of: layer)
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal menyimpan layer: \(error.localizedDescription)")
                }
            }
        }
    }

    func addBatchPlacemarks(_ items: [(title: String, geo: GeoPoint, category: String)]) {
        guard let map = activeMap, !items.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        let sym = AvenzaSymbolCatalog.byId("orange_pin")
        for (idx, item) in items.enumerated() {
            let pagePt = map.isOsmMap ? nil : map.transform.geoToPage(lat: item.geo.latitude, lon: item.geo.longitude)
            let pm = UserPlacemark(
                id: UUID().uuidString,
                mapId: map.id,
                title: item.title,
                description: "Generated by AMM Maps iPad v6.0",
                category: item.category,
                colorHex: sym.fallbackColorHex,
                symbolId: sym.id,
                latitude: item.geo.latitude,
                longitude: item.geo.longitude,
                altitude: item.geo.altitude,
                pageX: pagePt?.x,
                pageY: pagePt?.y,
                createdAt: now + Double(idx) * 0.001,
                updatedAt: now
            )
            repo.upsertPlacemark(pm)
        }
        placemarks = repo.listPlacemarks(for: map.id)
        refreshMaps()
        showToast("\(items.count) titik '\(items.first?.category ?? "Grid")' berhasil ditambahkan!")
    }

    func addDigitizedFeatureDirect(
        title: String,
        type: DigitizeGeometryType,
        coords: [GeoPoint],
        colorHex: String
    ) {
        guard let map = activeMap, !coords.isEmpty else { return }
        let now = Date().timeIntervalSince1970
        let feat = DigitizedFeature(
            id: UUID().uuidString,
            mapId: map.id,
            layerName: "CAD / GIS v6.0",
            title: title,
            description: "Generated via AMM Maps CAD/GIS Toolbox",
            geometryType: type,
            coordinates: coords,
            strokeColorHex: colorHex,
            fillColorHex: colorHex,
            fillOpacity: type == .polygon ? 0.28 : 0.0,
            lineWidth: 2.8,
            createdAt: now,
            updatedAt: now
        )
        repo.upsertDigitizedFeature(feat)
        digitizedFeatures = repo.listDigitizedFeatures(for: map.id)
        refreshMaps()
        showToast("Fitur '\(title)' tersimpan di peta")
    }

    func applyBulkDigitizeSymbology(byGrade: Bool, lineWidth: Double, fillOpacity: Double) {
        guard let map = activeMap else { return }
        let now = Date().timeIntervalSince1970
        for var feat in digitizedFeatures {
            feat.lineWidth = lineWidth
            feat.fillOpacity = fillOpacity
            if byGrade {
                let g = feat.oreGrade.uppercased()
                let hex: String
                if g.contains("SAP 1") || g.contains("HG") { hex = "#EF4444" }
                else if g.contains("SAP 2") || g.contains("MG") { hex = "#F59E0B" }
                else if g.contains("SAP 3") { hex = "#22C55E" }
                else if g.contains("LOW") || g.contains("LG") { hex = "#38BDF8" }
                else { hex = feat.strokeColorHex }
                feat.strokeColorHex = hex
                feat.fillColorHex = hex
            }
            feat.updatedAt = now
            repo.upsertDigitizedFeature(feat)
        }
        digitizedFeatures = repo.listDigitizedFeatures(for: map.id)
        showToast("Simbologi QGIS diterapkan ke \(digitizedFeatures.count) fitur digitasi")
    }

    func exportActiveMapToDxf(tinMesh: Mining3DMesh? = nil, destination: ExportDestination = .otherPlatforms) {
        guard let map = activeMap else { return }
        busyMessage = "Menyusun file AutoCAD DXF (UTM)..."
        let pms = placemarks
        let digs = digitizedFeatures
        let layers = kmlLayers
        let zone = effectiveUtmZone(for: nil)
        Task.detached(priority: .userInitiated) {
            do {
                let safe = map.name.replacingOccurrences(of: " ", with: "_").prefix(36)
                let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe)_UTM.dxf")
                let url = try DxfExporter.exportToDxf(
                    mapName: map.name,
                    placemarks: pms,
                    digitized: digs,
                    kmlLayers: layers,
                    tinMesh: tinMesh,
                    utmZone: zone,
                    outputURL: outURL
                )
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.pendingExport = PendingExportPayload(url: url, destination: destination)
                    self?.showToast("File DXF (UTM \(zone.shortCode)) siap dibagikan!")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal ekspor DXF: \(error.localizedDescription)")
                }
            }
        }
    }

    func exportActiveMapToShapefileZip(destination: ExportDestination = .otherPlatforms) {
        guard let map = activeMap else { return }
        busyMessage = "Menyusun ESRI Shapefile (.shp.zip)..."
        let pms = placemarks
        let digs = digitizedFeatures
        Task.detached(priority: .userInitiated) {
            do {
                let safe = map.name.replacingOccurrences(of: " ", with: "_").prefix(32)
                let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe)_Shapefile.zip")
                let url = try ShapefileExporter.exportToShapefileZip(
                    baseName: String(safe),
                    placemarks: pms,
                    digitized: digs,
                    outputZipURL: outURL
                )
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.pendingExport = PendingExportPayload(url: url, destination: destination)
                    self?.showToast("ESRI Shapefile (.zip) siap dibuka di QGIS / ArcGIS!")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal ekspor Shapefile: \(error.localizedDescription)")
                }
            }
        }
    }

    func exportMeshToSurpacDtm(_ mesh: Mining3DMesh, destination: ExportDestination = .otherPlatforms) {
        busyMessage = "Mengekspor Surpac (.dtm + .str)..."
        Task.detached(priority: .userInitiated) {
            do {
                let safe = mesh.title.replacingOccurrences(of: " ", with: "_").prefix(32)
                let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe)_Surpac_DTM.zip")
                let url = try DelaunayTinEngine.exportSurpacDtmZip(mesh: mesh, baseName: String(safe), outputZipURL: outURL)
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.pendingExport = PendingExportPayload(url: url, destination: destination)
                    self?.showToast("Surpac .DTM + .STR siap diekspor!")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal ekspor Surpac DTM: \(error.localizedDescription)")
                }
            }
        }
    }

    func exportActiveMapToAmmPack(destination: ExportDestination = .otherPlatforms) {
        guard let map = activeMap else { return }
        busyMessage = "Mengemas paket proyek .ammpack..."
        let pms = placemarks
        let digs = digitizedFeatures
        let zones = hazardZones
        Task.detached(priority: .userInitiated) {
            do {
                let safe = map.name.replacingOccurrences(of: " ", with: "_").prefix(32)
                let outURL = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe)_Project.ammpack")
                let url = try AmmProjectPackageCodec.exportPackage(
                    map: map,
                    placemarks: pms,
                    digitized: digs,
                    hazardZones: zones,
                    outputURL: outURL
                )
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.pendingExport = PendingExportPayload(url: url, destination: destination)
                    self?.showToast("Paket proyek .ammpack siap dibagikan lintas perangkat!")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal ekspor .ammpack: \(error.localizedDescription)")
                }
            }
        }
    }

    func importAmmProjectPackage(from url: URL) {
        guard let map = activeMap else {
            showToast("Buka peta tujuan terlebih dahulu.")
            return
        }
        busyMessage = "Membuka paket proyek .ammpack..."
        Task.detached(priority: .userInitiated) { [repo] in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let manifest = try AmmProjectPackageCodec.importPackage(from: url)
                let now = Date().timeIntervalSince1970
                for var pm in manifest.placemarks {
                    pm.id = UUID().uuidString
                    pm.mapId = map.id
                    pm.updatedAt = now
                    repo.upsertPlacemark(pm)
                }
                for var feat in manifest.digitizedFeatures {
                    feat.id = UUID().uuidString
                    feat.mapId = map.id
                    feat.updatedAt = now
                    repo.upsertDigitizedFeature(feat)
                }
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.busyMessage = nil
                    for hz in manifest.hazardZones {
                        if !self.hazardZones.contains(where: { $0.name == hz.name }) {
                            self.hazardZones.append(hz)
                        }
                    }
                    self.loadActiveMapData(mapId: map.id)
                    self.refreshMaps()
                    self.reEvaluateHazardZonesNow()
                    self.showToast("Impor .ammpack berhasil: \(manifest.placemarks.count) titik, \(manifest.digitizedFeatures.count) digitasi!")
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal impor .ammpack: \(error.localizedDescription)")
                }
            }
        }
    }

    func importDronePointCloud(from url: URL) {
        guard let map = activeMap else {
            showToast("Buka peta terlebih dahulu.")
            return
        }
        busyMessage = "Memproses Point Cloud Drone (.LAS/.XYZ/.ASC)..."
        let zone = effectiveUtmZone(for: nil)
        let layerId = UUID().uuidString
        Task.detached(priority: .userInitiated) { [repo] in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let res = try DronePointCloudParser.parseFile(at: url, utmZone: zone)
                let title = "PointCloud \(url.deletingPathExtension().lastPathComponent)"
                _ = try repo.saveGeneratedContourLayer(map: map, document: res.document, title: title)
                let model3d = Mining3DModel.mesh(id: UUID().uuidString, layerId: layerId, mesh: res.mesh3D)
                await MainActor.run { [weak self] in
                    guard let self else { return }
                    self.busyMessage = nil
                    self.loadActiveMapData(mapId: map.id)
                    self.refreshMaps()
                    self.active3DModel = model3d
                    self.showToast(String(format: "Point Cloud dimuat: %d titik (RL %.1f–%.1f m)", res.pointCount, res.minZ, res.maxZ))
                }
            } catch {
                await MainActor.run { [weak self] in
                    self?.busyMessage = nil
                    self?.showToast("Gagal baca Point Cloud: \(error.localizedDescription)")
                }
            }
        }
    }

    // MARK: - Toast

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_200_000_000)
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }
}
