import CoreGraphics
import Foundation
import PDFKit
import UIKit

private struct StoreSnapshot: Codable {
    var maps: [PdfMapRecord]
    var placemarks: [UserPlacemark]
    var layers: [KmlLayerRecord]
    var digitizedFeatures: [DigitizedFeature]? = nil
}

enum MapRepositoryError: LocalizedError {
    case invalidFile
    case pdfRenderFailed
    case layerParseFailed(String)

    var errorDescription: String? {
        switch self {
        case .invalidFile: return "File tidak dapat dibaca atau format tidak didukung."
        case .pdfRenderFailed: return "Gagal merender halaman PDF/TIFF."
        case .layerParseFailed(let msg): return msg
        }
    }
}

/// Local storage, file management, sharp vector GeoPDF / GeoTIFF rendering,
/// digitized QGIS features, and GPKG/SHP/CSV/00T/ECW/DXF/KMZ/KML persistence.
final class MapRepository {
    static let shared = MapRepository()

    private let fm = FileManager.default
    private let rootDir: URL
    private let mapsDir: URL
    private let thumbsDir: URL
    private let layersDir: URL
    private let photosDir: URL
    private let exportsDir: URL
    private let storeFile: URL
    private let lock = NSLock()
    private var snapshot: StoreSnapshot

    private init() {
        let docs = fm.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? fm.temporaryDirectory
        rootDir = docs.appendingPathComponent("AMMMapsData", isDirectory: true)
        mapsDir = rootDir.appendingPathComponent("maps", isDirectory: true)
        thumbsDir = rootDir.appendingPathComponent("thumbs", isDirectory: true)
        layersDir = rootDir.appendingPathComponent("layers", isDirectory: true)
        photosDir = rootDir.appendingPathComponent("photos", isDirectory: true)
        exportsDir = rootDir.appendingPathComponent("exports", isDirectory: true)
        storeFile = rootDir.appendingPathComponent("store.json")

        for dir in [rootDir, mapsDir, thumbsDir, layersDir, photosDir, exportsDir] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        if let data = try? Data(contentsOf: storeFile),
           let decoded = try? JSONDecoder().decode(StoreSnapshot.self, from: data) {
            snapshot = decoded
        } else {
            snapshot = StoreSnapshot(maps: [], placemarks: [], layers: [], digitizedFeatures: [])
        }
    }

    var exportsDirectoryURL: URL { exportsDir }

    // MARK: - Persistence Helpers

    private func saveLocked() {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(snapshot) {
            try? data.write(to: storeFile, options: .atomic)
        }
    }

    private func updateMapCountsLocked(mapId: String) {
        guard let idx = snapshot.maps.firstIndex(where: { $0.id == mapId }) else { return }
        snapshot.maps[idx].placemarkCount = snapshot.placemarks.filter { $0.mapId == mapId }.count
        snapshot.maps[idx].layerCount = snapshot.layers.filter { $0.mapId == mapId }.count
    }

    // MARK: - Maps CRUD

    func listMaps() -> [PdfMapRecord] {
        lock.lock()
        defer { lock.unlock() }
        return snapshot.maps
            .map { map in
                var m = map
                m.placemarkCount = snapshot.placemarks.filter { $0.mapId == map.id }.count
                m.layerCount = snapshot.layers.filter { $0.mapId == map.id }.count
                return m
            }
            .sorted { $0.lastOpenedAt > $1.lastOpenedAt }
    }

    func markMapOpened(_ mapId: String) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = snapshot.maps.firstIndex(where: { $0.id == mapId }) {
            snapshot.maps[idx].lastOpenedAt = Date().timeIntervalSince1970
            saveLocked()
        }
    }

    func updateMapTransform(mapId: String, transform: GeoPdfTransform) -> PdfMapRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard let idx = snapshot.maps.firstIndex(where: { $0.id == mapId }) else { return nil }
        snapshot.maps[idx].transform = transform
        saveLocked()
        return snapshot.maps[idx]
    }

    func deleteMap(_ map: PdfMapRecord) {
        lock.lock()
        defer { lock.unlock() }
        if !map.isOsmMap {
            try? fm.removeItem(atPath: map.filePath)
        }
        if let thumb = map.thumbnailPath {
            try? fm.removeItem(atPath: thumb)
        }
        let mapLayers = snapshot.layers.filter { $0.mapId == map.id }
        for layer in mapLayers {
            try? fm.removeItem(atPath: layer.filePath)
            try? fm.removeItem(atPath: layer.filePath + ".utm")
        }
        let mapPms = snapshot.placemarks.filter { $0.mapId == map.id }
        for pm in mapPms {
            if let p = pm.photoPath { try? fm.removeItem(atPath: p) }
        }
        snapshot.maps.removeAll { $0.id == map.id }
        snapshot.layers.removeAll { $0.mapId == map.id }
        snapshot.placemarks.removeAll { $0.mapId == map.id }
        snapshot.digitizedFeatures?.removeAll { $0.mapId == map.id }
        saveLocked()
    }

    func importGeoPdf(from sourceURL: URL) throws -> PdfMapRecord {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let id = UUID().uuidString
        let rawName = sourceURL.deletingPathExtension().lastPathComponent
        let cleanName = rawName.isEmpty ? "Peta GeoPDF" : rawName
        let destURL = mapsDir.appendingPathComponent("\(id).pdf")

        if fm.fileExists(atPath: destURL.path) {
            try fm.removeItem(at: destURL)
        }
        try fm.copyItem(at: sourceURL, to: destURL)

        let parsed = GeoPdfParser.parse(url: destURL)
        let thumbURL = thumbsDir.appendingPathComponent("\(id).png")
        let thumbPath: String?
        if let thumbImg = Self.renderPdfBaseImage(pdfPath: destURL.path, maxDimension: 420),
           let pngData = thumbImg.pngData() {
            try? pngData.write(to: thumbURL, options: .atomic)
            thumbPath = thumbURL.path
        } else {
            thumbPath = nil
        }

        let now = Date().timeIntervalSince1970
        let record = PdfMapRecord(
            id: id,
            name: cleanName,
            filePath: destURL.path,
            thumbnailPath: thumbPath,
            transform: parsed.transform,
            pageCount: parsed.pageCount,
            createdAt: now,
            lastOpenedAt: now,
            placemarkCount: 0,
            layerCount: 0
        )

        lock.lock()
        snapshot.maps.insert(record, at: 0)
        saveLocked()
        lock.unlock()
        return record
    }

    func importGeoTiff(from sourceURL: URL, utmZone: IndonesiaUtmZone) throws -> PdfMapRecord {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let id = UUID().uuidString
        let rawName = sourceURL.deletingPathExtension().lastPathComponent
        let cleanName = rawName.isEmpty ? "Raster GeoTIFF" : rawName
        let ext = sourceURL.pathExtension.lowercased() == "tiff" ? "tiff" : "tif"
        let destURL = mapsDir.appendingPathComponent("\(id).\(ext)")

        if fm.fileExists(atPath: destURL.path) {
            try fm.removeItem(at: destURL)
        }
        try fm.copyItem(at: sourceURL, to: destURL)

        // Copy optional companion world file if readable in same folder
        for wfExt in ["tfw", "tifw", "wld"] {
            let wfSrc = sourceURL.deletingPathExtension().appendingPathExtension(wfExt)
            if fm.fileExists(atPath: wfSrc.path) {
                let wfDest = destURL.deletingPathExtension().appendingPathExtension(wfExt)
                try? fm.copyItem(at: wfSrc, to: wfDest)
            }
        }

        let parsed = GeoTiffParser.parse(url: destURL, fallbackUtmZone: utmZone)
        let thumbURL = thumbsDir.appendingPathComponent("\(id).png")
        let thumbPath: String?
        if let thumbImg = GeoTiffParser.renderImage(atPath: destURL.path, maxDimension: 420),
           let pngData = thumbImg.pngData() {
            try? pngData.write(to: thumbURL, options: .atomic)
            thumbPath = thumbURL.path
        } else {
            thumbPath = nil
        }

        let now = Date().timeIntervalSince1970
        let record = PdfMapRecord(
            id: id,
            name: cleanName,
            filePath: destURL.path,
            thumbnailPath: thumbPath,
            transform: parsed.transform,
            pageCount: 1,
            createdAt: now,
            lastOpenedAt: now,
            placemarkCount: 0,
            layerCount: 0
        )

        lock.lock()
        snapshot.maps.insert(record, at: 0)
        saveLocked()
        lock.unlock()
        return record
    }

    /// Automatically decodes an ERDAS `.ecw` (v1/v2/v3) file into a georeferenced GeoTIFF (`.tif`)
    /// directly on iPad using the built-in pure-Swift wavelet decoder — zero QGIS required!
    func importEcwAsGeoTiff(from sourceURL: URL, utmZone: IndonesiaUtmZone) throws -> (record: PdfMapRecord, decodedWidth: Int, decodedHeight: Int, origWidth: Int, origHeight: Int) {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let id = UUID().uuidString
        let rawName = sourceURL.deletingPathExtension().lastPathComponent
        let cleanName = rawName.isEmpty ? "Citra ECW" : rawName
        let destTiffURL = mapsDir.appendingPathComponent("\(id).tif")

        let decoded = try EcwWaveletDecoder.convertEcwToGeoTiff(
            ecwURL: sourceURL,
            outputTiffURL: destTiffURL,
            fallbackUtmZone: utmZone,
            maxDimension: 2400
        )

        var parsed = GeoTiffParser.parse(url: destTiffURL, fallbackUtmZone: utmZone)
        if !parsed.transform.isGeoreferenced {
            // Check companion .eww / .ers if ECW header itself was RAW
            let base = sourceURL.deletingPathExtension()
            for wfExt in ["eww", "tfw", "wld"] {
                let wfSrc = base.appendingPathExtension(wfExt)
                if fm.fileExists(atPath: wfSrc.path) {
                    let wfDest = destTiffURL.deletingPathExtension().appendingPathExtension("tfw")
                    try? fm.copyItem(at: wfSrc, to: wfDest)
                    parsed = GeoTiffParser.parse(url: destTiffURL, fallbackUtmZone: utmZone)
                    break
                }
            }
        }

        let thumbURL = thumbsDir.appendingPathComponent("\(id).png")
        let thumbPath: String?
        if let thumbImg = GeoTiffParser.renderImage(atPath: destTiffURL.path, maxDimension: 420),
           let pngData = thumbImg.pngData() {
            try? pngData.write(to: thumbURL, options: .atomic)
            thumbPath = thumbURL.path
        } else {
            thumbPath = nil
        }

        let now = Date().timeIntervalSince1970
        var transform = parsed.transform
        transform.standard = "ECW v\(decoded.header.version) → GeoTIFF (Otomatis)"
        let record = PdfMapRecord(
            id: id,
            name: "\(cleanName) (ECW)",
            filePath: destTiffURL.path,
            thumbnailPath: thumbPath,
            transform: transform,
            pageCount: 1,
            createdAt: now,
            lastOpenedAt: now,
            placemarkCount: 0,
            layerCount: 0
        )

        lock.lock()
        snapshot.maps.insert(record, at: 0)
        saveLocked()
        lock.unlock()
        return (record, decoded.width, decoded.height, decoded.header.width, decoded.header.height)
    }

    func createOsmMap(name: String, centerLat: Double?, centerLon: Double?) -> PdfMapRecord {
        let id = UUID().uuidString
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmed.isEmpty ? "Peta OSM Indonesia" : trimmed
        let lat = centerLat ?? -2.5489
        let lon = centerLon ?? 118.0149
        let delta = (centerLat != nil) ? 0.08 : 12.0

        var transform = GeoPdfTransform.osmDefault()
        transform.minLat = lat - delta
        transform.maxLat = lat + delta
        transform.minLon = lon - delta
        transform.maxLon = lon + delta

        let thumbURL = thumbsDir.appendingPathComponent("\(id).png")
        let thumbPath: String?
        if let thumbImg = Self.generateOsmThumbnailImage(),
           let pngData = thumbImg.pngData() {
            try? pngData.write(to: thumbURL, options: .atomic)
            thumbPath = thumbURL.path
        } else {
            thumbPath = nil
        }

        let now = Date().timeIntervalSince1970
        let record = PdfMapRecord(
            id: id,
            name: finalName,
            filePath: "osm://\(id)",
            thumbnailPath: thumbPath,
            transform: transform,
            pageCount: 1,
            createdAt: now,
            lastOpenedAt: now,
            placemarkCount: 0,
            layerCount: 0
        )

        lock.lock()
        snapshot.maps.insert(record, at: 0)
        saveLocked()
        lock.unlock()
        return record
    }

    // MARK: - Placemarks CRUD

    func listPlacemarks(for mapId: String) -> [UserPlacemark] {
        lock.lock()
        defer { lock.unlock() }
        return snapshot.placemarks
            .filter { $0.mapId == mapId }
            .sorted { $0.createdAt > $1.createdAt }
    }

    func upsertPlacemark(_ placemark: UserPlacemark) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = snapshot.placemarks.firstIndex(where: { $0.id == placemark.id }) {
            snapshot.placemarks[idx] = placemark
        } else {
            snapshot.placemarks.insert(placemark, at: 0)
        }
        updateMapCountsLocked(mapId: placemark.mapId)
        saveLocked()
    }

    func deletePlacemark(_ placemark: UserPlacemark) {
        lock.lock()
        defer { lock.unlock() }
        if let p = placemark.photoPath {
            try? fm.removeItem(atPath: p)
        }
        snapshot.placemarks.removeAll { $0.id == placemark.id }
        updateMapCountsLocked(mapId: placemark.mapId)
        saveLocked()
    }

    // MARK: - Digitized GIS Features CRUD (QGIS Digitizing)

    func listDigitizedFeatures(for mapId: String) -> [DigitizedFeature] {
        lock.lock()
        defer { lock.unlock() }
        return (snapshot.digitizedFeatures ?? [])
            .filter { $0.mapId == mapId }
            .sorted { $0.updatedAt > $1.updatedAt }
    }

    func upsertDigitizedFeature(_ feature: DigitizedFeature) {
        lock.lock()
        defer { lock.unlock() }
        var list = snapshot.digitizedFeatures ?? []
        if let idx = list.firstIndex(where: { $0.id == feature.id }) {
            list[idx] = feature
        } else {
            list.insert(feature, at: 0)
        }
        snapshot.digitizedFeatures = list
        saveLocked()
    }

    func deleteDigitizedFeature(_ feature: DigitizedFeature) {
        lock.lock()
        defer { lock.unlock() }
        snapshot.digitizedFeatures?.removeAll { $0.id == feature.id }
        saveLocked()
    }

    // MARK: - Pro GIS & Mining Layers (GPKG / SHP / CSV / 00T / BMF / STR / DTM / MDL / ECW / GeoJSON / DXF / KMZ / KML)

    func loadLayers(for mapId: String) -> [KmlLayerRecord] {
        lock.lock()
        let rawLayers = snapshot.layers
            .filter { $0.mapId == mapId }
            .sorted {
                if $0.zOrder != $1.zOrder { return $0.zOrder < $1.zOrder }
                return $0.createdAt > $1.createdAt
            }
        let ownedPlacemarkLayerIds = Set(
            snapshot.placemarks.filter { $0.mapId == mapId }.compactMap { $0.sourceLayerId }
        )
        lock.unlock()

        return rawLayers.map { layer in
            var copy = layer
            let url = URL(fileURLWithPath: layer.filePath)
            let ext = url.pathExtension.lowercased()
            let utmSidecar = readDxfUtmSidecar(for: url) ?? IndonesiaUtmCatalog.auto
            switch ext {
            case "dxf":
                copy.document = try? DxfParser.parseFile(at: url, utmZone: utmSidecar, fallbackName: layer.name)
            case "gpkg":
                copy.document = try? GeoPackageParser.parseFile(at: url, fallbackUtmZone: utmSidecar, fallbackName: layer.name)
            case "shp", "zip":
                copy.document = try? ShapefileParser.parseFile(at: url, utmZone: utmSidecar, fallbackName: layer.name)
            case "csv", "tsv", "txt":
                copy.document = try? CsvPointsParser.parseFile(at: url, utmZone: utmSidecar, fallbackName: layer.name)
            case "00t":
                copy.document = try? VulcanTriangulationParser.parseFile(at: url, utmZone: utmSidecar, fallbackName: layer.name, layerId: layer.id)
            case "bmf":
                copy.document = try? VulcanBlockModelParser.parseFile(at: url, utmZone: utmSidecar, fallbackName: layer.name, layerId: layer.id)
            case "str":
                copy.document = (try? SurpacParser.parseStrFile(at: url, utmZone: utmSidecar, fallbackName: layer.name, layerId: layer.id))?.document
            case "dtm":
                let compStr = url.deletingPathExtension().appendingPathExtension("str")
                let strURL = fm.fileExists(atPath: compStr.path) ? compStr : nil
                copy.document = (try? SurpacParser.parseDtmFile(at: url, companionStrURL: strURL, utmZone: utmSidecar, fallbackName: layer.name, layerId: layer.id))?.document
            case "mdl":
                copy.document = (try? SurpacParser.parseMdlFile(at: url, utmZone: utmSidecar, fallbackName: layer.name, layerId: layer.id))?.document
            case "ecw":
                copy.document = (try? EcwRasterParser.parseFile(at: url, utmZone: utmSidecar, fallbackName: layer.name))?.document
            case "geojson", "json":
                copy.document = try? GeoJsonAndCsvIO.parseGeoJson(at: url, fallbackName: layer.name)
            default:
                let mediaDir = layersDir.appendingPathComponent("media_\(layer.id)", isDirectory: true)
                let parsed = KmlParser.parseFile(at: url, extractMediaDir: mediaDir)
                // Deduplicate pure-point KML/KMZ features already owned by UserPlacemark records (fixes doubled labels!)
                if ownedPlacemarkLayerIds.contains(layer.id) {
                    let nonPointFeatures = parsed.features.filter { !$0.isPurePoint }
                    copy.document = KmlDocument(name: parsed.name, features: nonPointFeatures)
                } else {
                    copy.document = parsed
                }
            }
            return copy
        }
    }

    func stageFileForLayerImport(from sourceURL: URL) throws -> (layerId: String, displayName: String, stagedURL: URL) {
        let accessed = sourceURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceURL.stopAccessingSecurityScopedResource() } }

        let layerId = UUID().uuidString
        let ext = sourceURL.pathExtension.lowercased()
        let supported = [
            "kml", "kmz", "dxf", "gpkg", "shp", "zip", "csv", "tsv", "txt",
            "00t", "bmf", "str", "dtm", "mdl", "ecw", "geojson", "json"
        ]
        let safeExt = supported.contains(ext) ? ext : "kml"
        let displayName = sourceURL.deletingPathExtension().lastPathComponent
        let destURL = layersDir.appendingPathComponent("\(layerId).\(safeExt)")
        if fm.fileExists(atPath: destURL.path) {
            try fm.removeItem(at: destURL)
        }
        try fm.copyItem(at: sourceURL, to: destURL)

        // Copy sidecar files if accessible alongside SHP, ECW, or Surpac DTM
        if safeExt == "shp" {
            for sideExt in ["dbf", "prj", "shx"] {
                let srcSide = sourceURL.deletingPathExtension().appendingPathExtension(sideExt)
                if fm.fileExists(atPath: srcSide.path) {
                    try? fm.copyItem(at: srcSide, to: destURL.deletingPathExtension().appendingPathExtension(sideExt))
                }
            }
        } else if safeExt == "ecw" {
            for sideExt in ["eww", "ers"] {
                let srcSide = sourceURL.deletingPathExtension().appendingPathExtension(sideExt)
                if fm.fileExists(atPath: srcSide.path) {
                    try? fm.copyItem(at: srcSide, to: destURL.deletingPathExtension().appendingPathExtension(sideExt))
                }
            }
        } else if safeExt == "dtm" {
            let srcStr = sourceURL.deletingPathExtension().appendingPathExtension("str")
            if fm.fileExists(atPath: srcStr.path) {
                try? fm.copyItem(at: srcStr, to: destURL.deletingPathExtension().appendingPathExtension("str"))
            }
        }
        return (layerId, displayName.isEmpty ? "Layer GIS" : displayName, destURL)
    }

    func attachCompanionStrFile(from sourceStrURL: URL, toStagedDtmURL dtmURL: URL) throws -> URL {
        let accessed = sourceStrURL.startAccessingSecurityScopedResource()
        defer { if accessed { sourceStrURL.stopAccessingSecurityScopedResource() } }
        let destStr = dtmURL.deletingPathExtension().appendingPathExtension("str")
        if fm.fileExists(atPath: destStr.path) {
            try fm.removeItem(at: destStr)
        }
        try fm.copyItem(at: sourceStrURL, to: destStr)
        return destStr
    }

    func finalizeKmlOrKmzImport(
        map: PdfMapRecord,
        layerId: String,
        displayName: String,
        stagedURL: URL
    ) -> (layer: KmlLayerRecord, importedPoints: Int, vectorFeatureCount: Int) {
        let mediaDir = layersDir.appendingPathComponent("media_\(layerId)", isDirectory: true)
        try? fm.createDirectory(at: mediaDir, withIntermediateDirectories: true)

        let doc = KmlParser.parseFile(at: stagedURL, extractMediaDir: mediaDir)
        let now = Date().timeIntervalSince1970

        var importedPoints = 0
        var remainingFeatures: [KmlFeature] = []

        for feat in doc.features {
            if feat.isPurePoint, case let .point(geo) = feat.geometries.first {
                let sym = AvenzaSymbolCatalog.resolveFromIconHref(
                    feat.style.iconHref,
                    fallbackColorArgb: feat.style.iconColorArgb
                )
                let pagePt = map.isOsmMap ? nil : map.transform.geoToPage(lat: geo.latitude, lon: geo.longitude)

                // Copy extracted KMZ photo into photos/ if present
                var copiedPhotoPath: String?
                if let rel = feat.photoRelativePath {
                    let candidate = mediaDir.appendingPathComponent(rel)
                    let fallbackCandidate = mediaDir.appendingPathComponent((rel as NSString).lastPathComponent)
                    let actual = fm.fileExists(atPath: candidate.path) ? candidate : fallbackCandidate
                    if fm.fileExists(atPath: actual.path) {
                        let destPhoto = photosDir.appendingPathComponent("\(UUID().uuidString).jpg")
                        try? fm.copyItem(at: actual, to: destPhoto)
                        copiedPhotoPath = destPhoto.path
                    }
                }

                let attrs = feat.attributes
                let grade = attrs["Grade"] ?? attrs["grade"] ?? attrs["ORE_GRADE"] ?? ""
                let method = attrs["Selektivitas"] ?? attrs["selektivitas"] ?? attrs["Metode"] ?? ""
                let assay = attrs["Assay"] ?? attrs["assay"] ?? ""
                let cat = attrs["kategori"] ?? attrs["Kategori"] ?? (feat.folderPath.isEmpty ? "Impor KMZ" : feat.folderPath)
                let elevAttr = attrs["Elevasi"] ?? attrs["elevasi"] ?? attrs["Elevation"]
                let elev = geo.altitude ?? elevAttr.flatMap { StakeoutCoordinateParser.parseDouble($0) }

                let pm = UserPlacemark(
                    id: UUID().uuidString,
                    mapId: map.id,
                    title: feat.name.isEmpty ? "Titik \(importedPoints + 1)" : feat.name,
                    description: feat.description,
                    category: cat,
                    colorHex: sym.fallbackColorHex,
                    symbolId: sym.id,
                    sourceLayerId: layerId,
                    folderPath: feat.folderPath,
                    oreGrade: grade,
                    miningMethod: method,
                    assayValue: assay,
                    attributes: attrs,
                    latitude: geo.latitude,
                    longitude: geo.longitude,
                    altitude: elev,
                    pageX: pagePt?.x,
                    pageY: pagePt?.y,
                    gpsAccuracyMeters: nil,
                    photoPath: copiedPhotoPath,
                    createdAt: (feat.timestampMs ?? (now * 1000.0)) / 1000.0,
                    updatedAt: now
                )
                upsertPlacemark(pm)
                importedPoints += 1
            } else {
                remainingFeatures.append(feat)
            }
        }

        let vectorDoc = KmlDocument(name: doc.name.isEmpty ? displayName : doc.name, features: remainingFeatures)
        let record = KmlLayerRecord(
            id: layerId,
            mapId: map.id,
            name: displayName,
            filePath: stagedURL.path,
            isVisible: true,
            featureCount: doc.features.count,
            createdAt: now,
            opacity: 1.0,
            zOrder: 0,
            showLabels: true,
            document: vectorDoc
        )

        lock.lock()
        snapshot.layers.insert(record, at: 0)
        normalizeLayerOrderLocked(mapId: map.id)
        updateMapCountsLocked(mapId: map.id)
        saveLocked()
        lock.unlock()

        return (record, importedPoints, remainingFeatures.count)
    }

    func finalizeDxfImport(
        map: PdfMapRecord,
        layerId: String,
        displayName: String,
        stagedURL: URL,
        utmZone: IndonesiaUtmZone
    ) throws -> (layer: KmlLayerRecord, importedPoints: Int, vectorFeatureCount: Int) {
        try finalizeProGisLayerImport(
            map: map,
            layerId: layerId,
            displayName: displayName,
            stagedURL: stagedURL,
            format: .dxf,
            utmZone: utmZone
        )
    }

    func finalizeProGisLayerImport(
        map: PdfMapRecord,
        layerId: String,
        displayName: String,
        stagedURL: URL,
        format: GisLayerFormat,
        utmZone: IndonesiaUtmZone,
        companionStrURL: URL? = nil,
        initialOpacity: Double = 1.0,
        initialVisible: Bool = true
    ) throws -> (layer: KmlLayerRecord, importedPoints: Int, vectorFeatureCount: Int) {
        let doc: KmlDocument
        switch format {
        case .dxf:
            doc = try DxfParser.parseFile(at: stagedURL, utmZone: utmZone, fallbackName: displayName)
        case .gpkg:
            doc = try GeoPackageParser.parseFile(at: stagedURL, fallbackUtmZone: utmZone, fallbackName: displayName)
        case .shp:
            doc = try ShapefileParser.parseFile(at: stagedURL, utmZone: utmZone, fallbackName: displayName)
        case .csv:
            doc = try CsvPointsParser.parseFile(at: stagedURL, utmZone: utmZone, fallbackName: displayName)
        case .vulcan00t:
            doc = try VulcanTriangulationParser.parseFile(at: stagedURL, utmZone: utmZone, fallbackName: displayName, layerId: layerId)
        case .vulcanBmf:
            doc = try VulcanBlockModelParser.parseFile(at: stagedURL, utmZone: utmZone, fallbackName: displayName, layerId: layerId)
        case .surpacStr:
            doc = try SurpacParser.parseStrFile(at: stagedURL, utmZone: utmZone, fallbackName: displayName, layerId: layerId).document
        case .surpacDtm:
            doc = try SurpacParser.parseDtmFile(at: stagedURL, companionStrURL: companionStrURL, utmZone: utmZone, fallbackName: displayName, layerId: layerId).document
        case .surpacMdl:
            doc = try SurpacParser.parseMdlFile(at: stagedURL, utmZone: utmZone, fallbackName: displayName, layerId: layerId).document
        case .ecw:
            doc = try EcwRasterParser.parseFile(at: stagedURL, utmZone: utmZone, fallbackName: displayName).document
        case .geoJson, .contour:
            doc = try GeoJsonAndCsvIO.parseGeoJson(at: stagedURL, fallbackName: displayName)
        default:
            let mediaDir = layersDir.appendingPathComponent("media_\(layerId)", isDirectory: true)
            doc = KmlParser.parseFile(at: stagedURL, extractMediaDir: mediaDir)
        }
        saveDxfUtmSidecar(utmZone, for: stagedURL)

        let now = Date().timeIntervalSince1970
        let record = KmlLayerRecord(
            id: layerId,
            mapId: map.id,
            name: displayName,
            filePath: stagedURL.path,
            isVisible: initialVisible,
            featureCount: doc.features.count,
            createdAt: now,
            opacity: initialOpacity,
            zOrder: 0,
            showLabels: true,
            document: doc
        )

        lock.lock()
        snapshot.layers.insert(record, at: 0)
        normalizeLayerOrderLocked(mapId: map.id)
        updateMapCountsLocked(mapId: map.id)
        saveLocked()
        lock.unlock()

        return (record, 0, doc.features.count)
    }

    /// Saves a generated GeoTIFF DEM Contour layer cleanly as GeoJSON so it persists across restarts.
    func saveGeneratedContourLayer(
        map: PdfMapRecord,
        document: KmlDocument,
        title: String
    ) throws -> KmlLayerRecord {
        let layerId = UUID().uuidString
        let destURL = layersDir.appendingPathComponent("\(layerId)_contour.geojson")

        var fcFeatures: [[String: Any]] = []
        for feat in document.features {
            for geom in feat.geometries {
                if case .lineString(let coords) = geom, coords.count >= 2 {
                    var props: [String: Any] = [
                        "name": feat.name,
                        "description": feat.description
                    ]
                    for (k, v) in feat.attributes { props[k] = v }
                    let ring = coords.map { [$0.longitude, $0.latitude, $0.altitude ?? 0] }
                    fcFeatures.append([
                        "type": "Feature",
                        "properties": props,
                        "geometry": [
                            "type": "LineString",
                            "coordinates": ring
                        ]
                    ])
                }
            }
        }
        let fc: [String: Any] = [
            "type": "FeatureCollection",
            "name": title,
            "features": fcFeatures
        ]
        let jsonData = try JSONSerialization.data(withJSONObject: fc, options: [])
        try jsonData.write(to: destURL, options: .atomic)

        let now = Date().timeIntervalSince1970
        let record = KmlLayerRecord(
            id: layerId,
            mapId: map.id,
            name: title,
            filePath: destURL.path,
            isVisible: true,
            featureCount: document.features.count,
            createdAt: now,
            opacity: 0.92,
            zOrder: 0,
            showLabels: true,
            document: document
        )

        lock.lock()
        snapshot.layers.insert(record, at: 0)
        normalizeLayerOrderLocked(mapId: map.id)
        updateMapCountsLocked(mapId: map.id)
        saveLocked()
        lock.unlock()
        return record
    }

    func toggleLayerVisibility(layerId: String, isVisible: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = snapshot.layers.firstIndex(where: { $0.id == layerId }) {
            snapshot.layers[idx].isVisible = isVisible
            saveLocked()
        }
    }

    func updateLayerOpacity(layerId: String, opacity: Double) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = snapshot.layers.firstIndex(where: { $0.id == layerId }) {
            snapshot.layers[idx].opacity = min(max(opacity, 0.05), 1.0)
            saveLocked()
        }
    }

    func updateLayerShowLabels(layerId: String, showLabels: Bool) {
        lock.lock()
        defer { lock.unlock() }
        if let idx = snapshot.layers.firstIndex(where: { $0.id == layerId }) {
            snapshot.layers[idx].showLabels = showLabels
            saveLocked()
        }
    }

    func reorderLayers(mapId: String, orderedIds: [String]) {
        lock.lock()
        defer { lock.unlock() }
        let orderMap = Dictionary(uniqueKeysWithValues: orderedIds.enumerated().map { ($0.element, $0.offset) })
        for i in 0..<snapshot.layers.count where snapshot.layers[i].mapId == mapId {
            if let ord = orderMap[snapshot.layers[i].id] {
                snapshot.layers[i].zOrder = ord
            }
        }
        saveLocked()
    }

    private func normalizeLayerOrderLocked(mapId: String) {
        var idx = 0
        for i in 0..<snapshot.layers.count where snapshot.layers[i].mapId == mapId {
            snapshot.layers[i].zOrder = idx
            idx += 1
        }
    }

    func deleteLayer(_ layer: KmlLayerRecord) {
        lock.lock()
        defer { lock.unlock() }
        try? fm.removeItem(atPath: layer.filePath)
        try? fm.removeItem(atPath: layer.filePath + ".utm")
        let mediaDir = layersDir.appendingPathComponent("media_\(layer.id)", isDirectory: true)
        try? fm.removeItem(at: mediaDir)
        Mining3DLayerStore.shared.remove(forLayerId: layer.id)

        snapshot.layers.removeAll { $0.id == layer.id }
        let linked = snapshot.placemarks.filter { $0.sourceLayerId == layer.id }
        for pm in linked {
            if let p = pm.photoPath { try? fm.removeItem(atPath: p) }
        }
        snapshot.placemarks.removeAll { $0.sourceLayerId == layer.id }
        updateMapCountsLocked(mapId: layer.mapId)
        saveLocked()
    }

    private func saveDxfUtmSidecar(_ zone: IndonesiaUtmZone, for fileURL: URL) {
        let sidecar = URL(fileURLWithPath: fileURL.path + ".utm")
        try? zone.id.write(to: sidecar, atomically: true, encoding: .utf8)
    }

    private func readDxfUtmSidecar(for fileURL: URL) -> IndonesiaUtmZone? {
        let sidecar = URL(fileURLWithPath: fileURL.path + ".utm")
        guard let raw = try? String(contentsOf: sidecar, encoding: .utf8) else { return nil }
        return IndonesiaUtmCatalog.byId(raw)
    }

    // MARK: - Photos & Exports

    func savePhotoImage(_ image: UIImage) -> String? {
        let dest = photosDir.appendingPathComponent("\(UUID().uuidString).jpg")
        // Downscale giant photos gently to keep KMZ export snappy while crisp
        let maxSide: CGFloat = 1600
        let size = image.size
        let scale = min(1.0, maxSide / max(size.width, size.height, 1))
        let outImg: UIImage
        if scale < 1.0 {
            let targetSize = CGSize(width: size.width * scale, height: size.height * scale)
            let renderer = UIGraphicsImageRenderer(size: targetSize)
            outImg = renderer.image { _ in
                image.draw(in: CGRect(origin: .zero, size: targetSize))
            }
        } else {
            outImg = image
        }
        guard let jpeg = outImg.jpegData(compressionQuality: 0.84) else { return nil }
        do {
            try jpeg.write(to: dest, options: .atomic)
            return dest.path
        } catch {
            return nil
        }
    }

    func exportKmz(map: PdfMapRecord, placemarks: [UserPlacemark], layers: [KmlLayerRecord]) throws -> URL {
        let safe = sanitizeFilename(map.name)
        let outURL = exportsDir.appendingPathComponent("\(safe)_AMM_Maps.kmz")
        return try KmlExporter.exportKmzFile(to: outURL, documentName: map.name, placemarks: placemarks, vectorLayers: layers)
    }

    func exportKml(map: PdfMapRecord, placemarks: [UserPlacemark], layers: [KmlLayerRecord]) throws -> URL {
        let safe = sanitizeFilename(map.name)
        let outURL = exportsDir.appendingPathComponent("\(safe)_AMM_Maps.kml")
        return try KmlExporter.exportKmlFile(to: outURL, documentName: map.name, placemarks: placemarks, vectorLayers: layers)
    }

    func exportGeoJson(
        map: PdfMapRecord,
        placemarks: [UserPlacemark],
        digitizedFeatures: [DigitizedFeature]
    ) throws -> URL {
        let safe = sanitizeFilename(map.name)
        let outURL = exportsDir.appendingPathComponent("\(safe)_QGIS.geojson")
        try GeoJsonAndCsvIO.exportGeoJson(
            mapName: map.name,
            placemarks: placemarks,
            digitizedFeatures: digitizedFeatures,
            to: outURL
        )
        return outURL
    }

    func exportCsvPoints(
        map: PdfMapRecord,
        placemarks: [UserPlacemark],
        digitizedFeatures: [DigitizedFeature],
        utmZonePref: IndonesiaUtmZone
    ) throws -> URL {
        let safe = sanitizeFilename(map.name)
        let outURL = exportsDir.appendingPathComponent("\(safe)_Points_UTM.csv")
        try GeoJsonAndCsvIO.exportCsvPoints(
            placemarks: placemarks,
            digitizedFeatures: digitizedFeatures,
            utmZonePref: utmZonePref,
            to: outURL
        )
        return outURL
    }

    private func sanitizeFilename(_ name: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "_-"))
        let cleaned = name.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" }
        let str = String(cleaned)
        return str.isEmpty ? "AMM_Maps_Export" : str
    }

    // MARK: - Sharp Vector GeoPDF & GeoTIFF Raster Rendering (Anti-Blur up to 25x Zoom)

    static func renderPdfBaseImage(pdfPath: String, maxDimension: CGFloat = 2048) -> UIImage? {
        let lower = pdfPath.lowercased()
        if lower.hasSuffix(".tif") || lower.hasSuffix(".tiff") {
            return GeoTiffParser.renderImage(atPath: pdfPath, maxDimension: maxDimension)
        }
        let url = URL(fileURLWithPath: pdfPath)
        guard let doc = CGPDFDocument(url as CFURL), let page = doc.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox).isEmpty ? page.getBoxRect(.mediaBox) : page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0 else { return nil }

        let scale = maxDimension / max(box.width, box.height)
        let width = max(Int(round(box.width * scale)), 1)
        let height = max(Int(round(box.height * scale)), 1)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: width, height: height))
            cg.interpolationQuality = .high
            cg.setAllowsAntialiasing(true)
            cg.setShouldAntialias(true)

            // Flip Y for CoreGraphics PDF coordinate space
            cg.translateBy(x: 0, y: CGFloat(height))
            cg.scaleBy(x: scale, y: -scale)
            cg.translateBy(x: -box.origin.x, y: -box.origin.y)
            cg.drawPDFPage(page)
        }
    }

    /// Renders a cropped high-resolution vector tile from page 1 of a GeoPDF or full-res GeoTIFF crop.
    /// `cropNormRect` uses top-left normalized page coordinates in `[0, 1] x [0, 1]`.
    static func renderPdfViewportTile(
        pdfPath: String,
        cropNormRect: CGRect,
        outputPixelSize: CGSize
    ) -> UIImage? {
        let lower = pdfPath.lowercased()
        if lower.hasSuffix(".tif") || lower.hasSuffix(".tiff") {
            guard let fullImg = GeoTiffParser.renderImage(atPath: pdfPath, maxDimension: 6000),
                  let cgFull = fullImg.cgImage else { return nil }
            let pw = CGFloat(cgFull.width)
            let ph = CGFloat(cgFull.height)
            let cropPx = CGRect(
                x: max(0, cropNormRect.minX * pw),
                y: max(0, cropNormRect.minY * ph),
                width: min(pw, cropNormRect.width * pw),
                height: min(ph, cropNormRect.height * ph)
            ).integral
            guard cropPx.width >= 4, cropPx.height >= 4,
                  let cropped = cgFull.cropping(to: cropPx) else { return nil }
            return UIImage(cgImage: cropped)
        }
        let url = URL(fileURLWithPath: pdfPath)
        guard let doc = CGPDFDocument(url as CFURL), let page = doc.page(at: 1) else { return nil }
        let box = page.getBoxRect(.cropBox).isEmpty ? page.getBoxRect(.mediaBox) : page.getBoxRect(.cropBox)
        guard box.width > 0, box.height > 0,
              cropNormRect.width > 1e-6, cropNormRect.height > 1e-6 else { return nil }

        let outW = max(Int(min(outputPixelSize.width, 2048)), 64)
        let outH = max(Int(min(outputPixelSize.height, 2048)), 64)

        let scaleX = CGFloat(outW) / (cropNormRect.width * box.width)
        let scaleY = CGFloat(outH) / (cropNormRect.height * box.height)

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        format.opaque = true

        let renderer = UIGraphicsImageRenderer(size: CGSize(width: outW, height: outH), format: format)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setFillColor(UIColor.white.cgColor)
            cg.fill(CGRect(x: 0, y: 0, width: outW, height: outH))
            cg.interpolationQuality = .high
            cg.setAllowsAntialiasing(true)
            cg.setShouldAntialias(true)

            // Map normalized crop rect (top-left origin) -> PDF space (bottom-left origin)
            let pdfLeft = box.origin.x + cropNormRect.minX * box.width
            let pdfBottom = box.origin.y + (1.0 - cropNormRect.maxY) * box.height

            cg.translateBy(x: 0, y: CGFloat(outH))
            cg.scaleBy(x: scaleX, y: -scaleY)
            cg.translateBy(x: -pdfLeft, y: -pdfBottom)
            cg.drawPDFPage(page)
        }
    }

    /// Generates a crisp OSM-style grid & badge thumbnail for OSM virtual maps (matches Android).
    static func generateOsmThumbnailImage() -> UIImage? {
        let size = CGSize(width: 240, height: 240)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            // Soft topographic green-blue land/water background
            UIColor(red: 0.89, green: 0.95, blue: 0.91, alpha: 1.0).setFill()
            cg.fill(CGRect(origin: .zero, size: size))

            // Grid lines
            UIColor(red: 0.72, green: 0.86, blue: 0.78, alpha: 1.0).setStroke()
            cg.setLineWidth(1.5)
            for step in stride(from: CGFloat(30), to: 240, by: 30) {
                cg.move(to: CGPoint(x: step, y: 0))
                cg.addLine(to: CGPoint(x: step, y: 240))
                cg.move(to: CGPoint(x: 0, y: step))
                cg.addLine(to: CGPoint(x: 240, y: step))
            }
            cg.strokePath()

            // Simulated roads
            UIColor(red: 0.96, green: 0.76, blue: 0.30, alpha: 0.95).setStroke()
            cg.setLineWidth(7)
            cg.move(to: CGPoint(x: 0, y: 170))
            cg.addCurve(to: CGPoint(x: 240, y: 65), control1: CGPoint(x: 80, y: 145), control2: CGPoint(x: 155, y: 100))
            cg.strokePath()

            // Forest green badge
            let badgeRect = CGRect(x: 56, y: 92, width: 128, height: 56)
            let path = UIBezierPath(roundedRect: badgeRect, cornerRadius: 14)
            UIColor(red: 0.059, green: 0.318, blue: 0.196, alpha: 0.94).setFill()
            path.fill()

            let attrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 28),
                .foregroundColor: UIColor.white
            ]
            let title = "OSM" as NSString
            let textSize = title.size(withAttributes: attrs)
            title.draw(
                at: CGPoint(
                    x: badgeRect.midX - textSize.width / 2,
                    y: badgeRect.midY - textSize.height / 2
                ),
                withAttributes: attrs
            )
        }
    }
}
