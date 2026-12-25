import Combine
import Foundation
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

/// Main application ViewModel matching Android AMM Maps v2.7.1 behavior 1:1.
@MainActor
final class MapViewModel: ObservableObject {
    // MARK: - Library & Active Map State
    @Published var maps: [PdfMapRecord] = []
    @Published var activeMap: PdfMapRecord? = nil
    @Published var placemarks: [UserPlacemark] = []
    @Published var kmlLayers: [KmlLayerRecord] = []

    // MARK: - Tool, Format, Theme & Basemap Preferences
    @Published var toolMode: MapToolMode = .normal
    @Published var coordFormat: CoordFormat = .utm
    @Published var selectedUtmZone: IndonesiaUtmZone = IndonesiaUtmCatalog.auto
    @Published var themeMode: AppThemeMode = .system
    @Published var osmBasemapStyle: OsmBasemapStyle = .osmStandard

    // MARK: - Live Location, Crosshair, Measurement, Calibration
    @Published var gpsState = GpsLocationState()
    @Published var crosshairGeo: GeoPoint? = nil
    @Published var measurePoints: [GeoPoint] = []
    @Published var calibrationDraft = CalibrationDraft()
    @Published var pendingCalibrationGeoPrompt: Bool = false

    // MARK: - Selection, Dialogs & Stakeout
    @Published var selectedPlacemark: UserPlacemark? = nil
    @Published var selectedKmlFeature: KmlFeature? = nil
    @Published var editingDraft: PlacemarkDraft? = nil
    @Published var pendingDxfImport: PendingDxfImport? = nil
    @Published var stakeoutTarget: StakeoutTarget? = nil

    // MARK: - Camera Jump Triggers
    @Published var cameraJump: CameraJumpRequest? = nil
    @Published var osmJump: OsmJumpRequest? = nil

    // MARK: - UI Feedback
    @Published var busyMessage: String? = nil
    @Published var toastMessage: String? = nil
    @Published var pendingExport: PendingExportPayload? = nil

    let locationManager = LocationElevationManager()
    private let repo = MapRepository.shared
    private var cancellables = Set<AnyCancellable>()
    private var toastTask: Task<Void, Never>?

    private enum PrefKeys {
        static let utmZoneId = "amm_maps_utm_zone_id"
        static let themeMode = "amm_maps_theme_mode"
        static let osmStyle = "amm_maps_osm_style"
        static let coordFormat = "amm_maps_coord_format"
    }

    init() {
        let defaults = UserDefaults.standard
        selectedUtmZone = IndonesiaUtmCatalog.byId(defaults.string(forKey: PrefKeys.utmZoneId))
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
                self?.gpsState = newState
            }
            .store(in: &cancellables)

        refreshMaps()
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
        repo.markMapOpened(map.id)
        activeMap = map
        toolMode = .normal
        measurePoints = []
        selectedPlacemark = nil
        selectedKmlFeature = nil
        stakeoutTarget = nil
        crosshairGeo = map.transform.centerGeo() ?? gpsState.geoPoint
        locationManager.requestPermissionAndStart()
        loadActiveMapData(mapId: map.id)
        refreshMaps()
    }

    func closeActiveMap() {
        activeMap = nil
        placemarks = []
        kmlLayers = []
        toolMode = .normal
        measurePoints = []
        selectedPlacemark = nil
        selectedKmlFeature = nil
        stakeoutTarget = nil
        refreshMaps()
    }

    func loadActiveMapData(mapId: String) {
        busyMessage = "Memuat layer peta..."
        Task.detached(priority: .userInitiated) { [repo] in
            let pms = repo.listPlacemarks(for: mapId)
            let layers = repo.loadLayers(for: mapId)
            await MainActor.run { [weak self] in
                guard let self, self.activeMap?.id == mapId else { return }
                self.placemarks = pms
                self.kmlLayers = layers
                self.busyMessage = nil
            }
        }
    }

    func importGeoPdf(from url: URL) {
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

    // MARK: - KML / KMZ / DXF Import

    func importVectorFile(from url: URL) {
        guard let map = activeMap else {
            showToast("Buka peta terlebih dahulu sebelum impor KMZ/KML/DXF")
            return
        }
        let ext = url.pathExtension.lowercased()
        busyMessage = "Mengimpor \(ext.uppercased())..."

        Task.detached(priority: .userInitiated) { [repo, selectedUtmZone] in
            do {
                let staged = try repo.stageFileForLayerImport(from: url)
                if ext == "dxf" {
                    let zoneToTry = selectedUtmZone
                    do {
                        let result = try repo.finalizeDxfImport(
                            map: map,
                            layerId: staged.layerId,
                            displayName: staged.displayName,
                            stagedURL: staged.stagedURL,
                            utmZone: zoneToTry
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
                            guard let self else { return }
                            self.busyMessage = nil
                            self.pendingDxfImport = PendingDxfImport(
                                layerId: staged.layerId,
                                displayName: staged.displayName,
                                stagedURL: staged.stagedURL
                            )
                        }
                    }
                } else {
                    let result = repo.finalizeKmlOrKmzImport(
                        map: map,
                        layerId: staged.layerId,
                        displayName: staged.displayName,
                        stagedURL: staged.stagedURL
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
                    map: map,
                    layerId: pending.layerId,
                    displayName: pending.displayName,
                    stagedURL: pending.stagedURL,
                    utmZone: zone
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

    func toggleLayerVisibility(_ layer: KmlLayerRecord) {
        let next = !layer.isVisible
        repo.toggleLayerVisibility(layerId: layer.id, isVisible: next)
        if let idx = kmlLayers.firstIndex(where: { $0.id == layer.id }) {
            kmlLayers[idx].isVisible = next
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

        let record = UserPlacemark(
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
        repo.upsertPlacemark(record)
        placemarks = repo.listPlacemarks(for: map.id)
        refreshMaps()
        editingDraft = nil
        showToast(draft.existingId != nil ? "Titik '\(record.title)' diperbarui" : "Titik '\(record.title)' disimpan")
    }

    func deletePlacemark(_ pm: UserPlacemark) {
        repo.deletePlacemark(pm)
        if let map = activeMap {
            placemarks = repo.listPlacemarks(for: map.id)
        }
        selectedPlacemark = nil
        refreshMaps()
        showToast("Titik '\(pm.title)' dihapus")
    }

    func savePhotoForDraft(_ image: UIImage) -> String? {
        repo.savePhotoImage(image)
    }

    // MARK: - Stakeout XY

    func startStakeout(_ target: StakeoutTarget) {
        stakeoutTarget = target
        selectedPlacemark = nil
        toolMode = .normal
        focusOnGeoPoint(target.geoPoint, zoom: activeMap?.isOsmMap == true ? 17.5 : 4.0)
        showToast("Stakeout aktif ke '\(target.label)'")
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
            showToast("Menunggu sinyal GPS...")
            return
        }
        // Pertahankan skala zoom saat ini (jangan zoom out saat klik lokasi GPS)
        focusOnGeoPoint(geo, zoom: nil)
    }

    func focusOnGeoPoint(_ geo: GeoPoint, zoom: Double? = nil) {
        guard let map = activeMap else { return }
        if map.isOsmMap {
            osmJump = OsmJumpRequest(targetGeo: geo, targetZoom: zoom)
        } else if let pagePt = map.transform.geoToPage(lat: geo.latitude, lon: geo.longitude) {
            cameraJump = CameraJumpRequest(
                targetPagePoint: pagePt,
                targetZoom: zoom.map { CGFloat($0) }
            )
        } else {
            showToast("Koordinat berada di luar area peta GeoPDF ini")
        }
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
            showToast("Peta OSM tidak memiliki file PDF")
            return
        }
        let url = URL(fileURLWithPath: map.filePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            showToast("File PDF tidak ditemukan di perangkat")
            return
        }
        pendingExport = PendingExportPayload(url: url, destination: .otherPlatforms)
    }

    // MARK: - Open-In / Share Sheet File Handler

    func handleIncomingFileURL(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        switch ext {
        case "pdf":
            importGeoPdf(from: url)
        case "kml", "kmz", "dxf":
            if activeMap != nil {
                importVectorFile(from: url)
            } else if let firstMap = maps.first {
                openMap(firstMap)
                importVectorFile(from: url)
            } else {
                let osm = repo.createOsmMap(name: "Peta OSM (\(url.deletingPathExtension().lastPathComponent))", centerLat: nil, centerLon: nil)
                refreshMaps()
                openMap(osm)
                importVectorFile(from: url)
            }
        default:
            showToast("Format .\(ext) tidak didukung. Gunakan PDF, KMZ, KML, atau DXF.")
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
