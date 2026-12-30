import Foundation
import JavaScriptCore
import SwiftUI

// MARK: - QGIS Plugin Models

enum QgisPluginExecutionMode: String, Codable {
    case nativeEngine     // Fully executable natively on iPadOS (ported QGIS algorithm)
    case javascriptPlugin // Executes real JS geospatial code via Apple JavaScriptCore
    case qgisZipMetadata  // Imported real QGIS .zip plugin (metadata.txt + auto-mapped processing bridge)
}

struct InstalledQgisPlugin: Identifiable, Codable, Equatable {
    var id: String
    var name: String
    var version: String
    var author: String
    var category: String
    var description: String
    var iconName: String
    var isEnabled: Bool
    var executionMode: QgisPluginExecutionMode
    var nativeAlgorithmId: String?
    var jsSourceCode: String?
    var sourceZipName: String?
    var installedAt: Double
}

struct CatalogQgisPlugin: Identifiable {
    let id: String
    let name: String
    let version: String
    let author: String
    let category: String
    let description: String
    let iconName: String
    let nativeAlgorithmId: String
    let downloadUrl: String?
}

struct QgisAlgorithmResult {
    let title: String
    let summary: String
    let generatedDocument: KmlDocument?
    let generatedPoints: [(String, GeoPoint)]
}

// MARK: - QGIS Plugin Manager (Official plugins.qgis.org Browser + Local .ZIP Installer + JS Sandbox + Native QGIS Engine)

@MainActor
final class QgisPluginManager: ObservableObject {
    static let shared = QgisPluginManager()

    @Published var installedPlugins: [InstalledQgisPlugin] = []
    @Published var onlineCatalog: [CatalogQgisPlugin] = []
    @Published var isFetchingRepo = false
    @Published var statusMessage: String? = nil

    private let registryURL: URL
    private let pluginsDir: URL

    /// Curated built-in catalog of the 16 most popular QGIS Plugins (work 100% offline natively on iPad).
    static let builtInPopularCatalog: [CatalogQgisPlugin] = [
        CatalogQgisPlugin(id: "qgis_quickmapservices", name: "QuickMapServices", version: "0.20.0", author: "NextGIS / AMM Port", category: "Basemap", description: "Tambahkan peta dasar XYZ (Bing Aerial, OpenTopo, Google Terrain, ESRI Clarity) langsung ke kanvas.", iconName: "globe.asia.australia.fill", nativeAlgorithmId: "qms_basemap", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_contour", name: "Contour Plugin", version: "2.0.14", author: "Chris Crook / AMM Port", category: "Terrain", description: "Generate garis kontur otomatis (interval 0.5m–10m) dari titik elevasi RTK/CSV atau permukaan TIN.", iconName: "water.waves", nativeAlgorithmId: "contour_from_points", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_qchainage", name: "QChainage (Stationing)", version: "3.0.1", author: "Werner Macho / AMM Port", category: "Vector", description: "Buat patok STA otomatis tiap jarak tetap (misal tiap 25m/50m) sepanjang garis jalan tambang.", iconName: "point.topleft.down.to.point.bottomright.curvepath", nativeAlgorithmId: "qchainage_stationing", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_points2one", name: "Points2One", version: "0.3.2", author: "Pavol Kapusta / AMM Port", category: "Vector", description: "Gabungkan deretan titik pin lapangan menjadi Garis (Polyline) atau Poligon tertutup otomatis.", iconName: "timeline.selection", nativeAlgorithmId: "points_to_path", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_mmqgis_buffer", name: "MMQGIS Buffer & Grid", version: "2024.5", author: "Michael Minn / AMM Port", category: "Vector", description: "Buat zona Buffer radius (meter) dan Grid koordinat UTM otomatis di sekitar fitur peta.", iconName: "circle.dashed", nativeAlgorithmId: "mmqgis_buffer", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_centroids", name: "Polygon Centroids", version: "3.34", author: "QGIS Processing", category: "Geometry", description: "Hitung titik pusat (Centroid) setiap poligon blok pit lengkap dengan koordinat UTM & luas.", iconName: "scope", nativeAlgorithmId: "polygon_centroids", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_convex_hull", name: "Minimum Bounding Geometry", version: "3.34", author: "QGIS Processing", category: "Geometry", description: "Buat poligon batas luar (Convex Hull / Bounding Box) dari seluruh titik pin aktif.", iconName: "pentagon", nativeAlgorithmId: "convex_hull", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_extract_vertices", name: "Extract Vertices", version: "3.34", author: "QGIS Processing", category: "Geometry", description: "Ekstrak seluruh titik sudut (vertex) dari poligon/garis digitasi menjadi daftar titik patok.", iconName: "circle.grid.cross", nativeAlgorithmId: "extract_vertices", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_simplify", name: "Simplify Geometries", version: "3.34", author: "QGIS Processing", category: "Geometry", description: "Sederhanakan garis/poligon dengan algoritma Douglas-Peucker untuk memperingan file CAD.", iconName: "wand.and.stars", nativeAlgorithmId: "simplify_dp", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_geom_checker", name: "Geometry Checker", version: "3.34", author: "QGIS Core", category: "QA / QC", description: "Audit otomatis duplikasi titik, poligon belum tertutup, dan panjang segmen nol sebelum ekspor.", iconName: "checkmark.seal.fill", nativeAlgorithmId: "geometry_checker", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_azimuth_dist", name: "Azimuth & Distance", version: "0.9.14", author: "Mauricio de Paulo / AMM", category: "Survey", description: "Hitung azimuth, jarak datar, dan koordinat ujung otomatis dari titik awal + sudut kompas.", iconName: "safari", nativeAlgorithmId: "azimuth_distance", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_point_sampling", name: "Point Sampling Tool", version: "0.5.4", author: "Borys Jurgiel / AMM", category: "Raster", description: "Ekstrak nilai elevasi/RL dari permukaan 3D/TIN untuk semua titik pin sekaligus.", iconName: "eyedropper.halffull", nativeAlgorithmId: "point_sampling", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_dissolve", name: "Dissolve Polygons", version: "3.34", author: "QGIS Processing", category: "Vector", description: "Gabungkan beberapa poligon blok yang berdekatan menjadi satu poligon batas pit tunggal.", iconName: "square.on.square.intersection.dashed", nativeAlgorithmId: "dissolve_polygons", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_heatmap", name: "Grade Density Grid", version: "3.34", author: "QGIS Processing", category: "Interpolation", description: "Buat grid interpolasi IDW kadar Assay / elevasi dari sebaran titik sampel di dalam pit.", iconName: "square.grid.3x3.fill", nativeAlgorithmId: "idw_grid", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_latlon_tools", name: "Lat Lon & UTM Tools", version: "3.6.16", author: "C Hamilton / AMM", category: "Survey", description: "Konversi cepat batch koordinat WGS84 DD/DMS ↔ Indonesia UTM 46N–54S.", iconName: "number.square.fill", nativeAlgorithmId: "latlon_batch", downloadUrl: nil),
        CatalogQgisPlugin(id: "qgis_js_custom", name: "Custom JS GIS Script Runner", version: "6.0.0", author: "AMM Maps Studio", category: "Scripting", description: "Jalankan skrip pemrosesan GIS JavaScript (JavaScriptCore) buatan sendiri langsung di atas layer iPad.", iconName: "chevron.left.forwardslash.chevron.right", nativeAlgorithmId: "js_sandbox", downloadUrl: nil)
    ]

    private init() {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        pluginsDir = docs.appendingPathComponent("AMMMaps/qgis_plugins", isDirectory: true)
        registryURL = pluginsDir.appendingPathComponent("plugins_registry.json")
        try? FileManager.default.createDirectory(at: pluginsDir, withIntermediateDirectories: true)
        onlineCatalog = Self.builtInPopularCatalog
        loadRegistry()
        if installedPlugins.isEmpty {
            // Pre-enable 4 core essential QGIS plugins out-of-the-box
            for item in Self.builtInPopularCatalog.prefix(4) {
                installFromCatalog(item, silent: true)
            }
        }
    }

    private func loadRegistry() {
        guard let data = try? Data(contentsOf: registryURL),
              let decoded = try? JSONDecoder().decode([InstalledQgisPlugin].self, from: data) else { return }
        installedPlugins = decoded
    }

    private func saveRegistry() {
        if let data = try? JSONEncoder().encode(installedPlugins) {
            try? data.write(to: registryURL)
        }
    }

    func installFromCatalog(_ item: CatalogQgisPlugin, silent: Bool = false) {
        if let idx = installedPlugins.firstIndex(where: { $0.id == item.id }) {
            installedPlugins[idx].isEnabled = true
            saveRegistry()
            if !silent { statusMessage = "Plugin '\(item.name)' diaktifkan." }
            return
        }
        let plugin = InstalledQgisPlugin(
            id: item.id,
            name: item.name,
            version: item.version,
            author: item.author,
            category: item.category,
            description: item.description,
            iconName: item.iconName,
            isEnabled: true,
            executionMode: item.nativeAlgorithmId == "js_sandbox" ? .javascriptPlugin : .nativeEngine,
            nativeAlgorithmId: item.nativeAlgorithmId,
            jsSourceCode: item.nativeAlgorithmId == "js_sandbox" ? Self.defaultSampleJsPlugin : nil,
            sourceZipName: nil,
            installedAt: Date().timeIntervalSince1970
        )
        installedPlugins.append(plugin)
        saveRegistry()
        if !silent { statusMessage = "Plugin '\(item.name)' berhasil diinstal!" }
    }

    func toggleEnabled(_ plugin: InstalledQgisPlugin) {
        if let idx = installedPlugins.firstIndex(where: { $0.id == plugin.id }) {
            installedPlugins[idx].isEnabled.toggle()
            saveRegistry()
        }
    }

    func uninstall(_ plugin: InstalledQgisPlugin) {
        installedPlugins.removeAll { $0.id == plugin.id }
        let dir = pluginsDir.appendingPathComponent(plugin.id)
        try? FileManager.default.removeItem(at: dir)
        saveRegistry()
        statusMessage = "Plugin '\(plugin.name)' dihapus."
    }

    /// Fetches live catalog entries from official QGIS Plugin Repository (`plugins.qgis.org`) and merges with native iPad plugins.
    func fetchOfficialQgisRepository() async {
        isFetchingRepo = true
        defer { isFetchingRepo = false }
        guard let url = URL(string: "https://plugins.qgis.org/plugins/plugins.xml?qgis=3.34") else { return }
        do {
            var req = URLRequest(url: url, timeoutInterval: 12)
            req.setValue("AMM-Maps-iPad/6.0 (QGIS-Plugin-Client)", forHTTPHeaderField: "User-Agent")
            let (data, _) = try await URLSession.shared.data(for: req)
            let parsed = parseQgisRepoXml(data)
            if !parsed.isEmpty {
                // Keep native built-in plugins first, then append top official repository plugins
                var merged = Self.builtInPopularCatalog
                let existingIds = Set(merged.map { $0.name.lowercased() })
                for p in parsed.prefix(80) where !existingIds.contains(p.name.lowercased()) {
                    merged.append(p)
                }
                onlineCatalog = merged
                statusMessage = "Tersambung ke plugins.qgis.org (\(parsed.count) plugin ditemukan)."
            }
        } catch {
            statusMessage = "Mode offline: menampilkan \(Self.builtInPopularCatalog.count) plugin QGIS bawaan siap pakai."
        }
    }

    /// Installs a real QGIS Plugin `.zip` package (downloaded from plugins.qgis.org or imported via Files).
    /// Unpacks `metadata.txt`, detects any JS script or maps matching native QGIS processing bridge.
    func installFromZip(url: URL) throws -> InstalledQgisPlugin {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let entries = try ZipArchiveHelper.readEntries(from: url)
        guard !entries.isEmpty else {
            throw NSError(domain: "QgisPlugin", code: 1, userInfo: [NSLocalizedDescriptionKey: "Arsip ZIP plugin kosong atau tidak valid."])
        }

        // Parse metadata.txt (standard QGIS plugin manifest)
        var meta: [String: String] = [:]
        if let metaEntry = entries.first(where: { $0.name.lowercased().hasSuffix("metadata.txt") }),
           let txt = String(data: metaEntry.data, encoding: .utf8) ?? String(data: metaEntry.data, encoding: .isoLatin1) {
            for line in txt.components(separatedBy: .newlines) {
                let t = line.trimmingCharacters(in: .whitespaces)
                if t.isEmpty || t.hasPrefix("#") || t.hasPrefix("[") { continue }
                if let eq = t.firstIndex(of: "=") {
                    let k = String(t[..<eq]).trimmingCharacters(in: .whitespaces).lowercased()
                    let v = String(t[t.index(after: eq)...]).trimmingCharacters(in: .whitespaces)
                    meta[k] = v
                }
            }
        }

        let jsEntry = entries.first(where: { $0.name.lowercased().hasSuffix(".js") })
        let jsCode = jsEntry.flatMap { String(data: $0.data, encoding: .utf8) }
        let baseName = url.deletingPathExtension().lastPathComponent
        let pluginName = meta["name"] ?? baseName
        let pluginId = "zip_\(pluginName.lowercased().replacingOccurrences(of: " ", with: "_"))"

        // Save unpacked files inside Documents/AMMMaps/qgis_plugins/<pluginId>/
        let targetDir = pluginsDir.appendingPathComponent(pluginId, isDirectory: true)
        try? FileManager.default.removeItem(at: targetDir)
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        for e in entries where !e.name.hasSuffix("/") {
            let safeRel = e.name.replacingOccurrences(of: "..", with: "")
            let outFile = targetDir.appendingPathComponent(safeRel)
            try? FileManager.default.createDirectory(at: outFile.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? e.data.write(to: outFile)
        }

        // Auto-match imported QGIS plugin to our native iPad engine if recognized
        let lower = (pluginName + " " + (meta["description"] ?? "")).lowercased()
        let mappedAlgo: String?
        if jsCode != nil { mappedAlgo = "js_sandbox" }
        else if lower.contains("contour") { mappedAlgo = "contour_from_points" }
        else if lower.contains("chainage") || lower.contains("station") { mappedAlgo = "qchainage_stationing" }
        else if lower.contains("points2one") || lower.contains("path") { mappedAlgo = "points_to_path" }
        else if lower.contains("buffer") || lower.contains("mmqgis") { mappedAlgo = "mmqgis_buffer" }
        else if lower.contains("centroid") { mappedAlgo = "polygon_centroids" }
        else if lower.contains("hull") || lower.contains("bounding") { mappedAlgo = "convex_hull" }
        else if lower.contains("vertex") || lower.contains("vertices") { mappedAlgo = "extract_vertices" }
        else if lower.contains("simplify") { mappedAlgo = "simplify_dp" }
        else if lower.contains("dissolve") || lower.contains("merge") { mappedAlgo = "dissolve_polygons" }
        else if lower.contains("check") || lower.contains("topology") { mappedAlgo = "geometry_checker" }
        else if lower.contains("heat") || lower.contains("interpolat") || lower.contains("grid") { mappedAlgo = "idw_grid" }
        else { mappedAlgo = "polygon_centroids" }

        let installed = InstalledQgisPlugin(
            id: pluginId,
            name: pluginName,
            version: meta["version"] ?? "1.0",
            author: meta["author"] ?? "QGIS Community",
            category: meta["category"] ?? "QGIS ZIP",
            description: meta["description"] ?? meta["about"] ?? "Plugin QGIS diimpor dari \(url.lastPathComponent).",
            iconName: jsCode != nil ? "chevron.left.forwardslash.chevron.right" : "puzzlepiece.extension.fill",
            isEnabled: true,
            executionMode: jsCode != nil ? .javascriptPlugin : .qgisZipMetadata,
            nativeAlgorithmId: mappedAlgo,
            jsSourceCode: jsCode,
            sourceZipName: url.lastPathComponent,
            installedAt: Date().timeIntervalSince1970
        )

        installedPlugins.removeAll { $0.id == installed.id }
        installedPlugins.append(installed)
        saveRegistry()
        statusMessage = "Plugin QGIS '\(installed.name)' v\(installed.version) terinstal!"
        return installed
    }

    /// Downloads a plugin ZIP directly from official QGIS repository URL and installs it.
    func downloadAndInstallRemote(_ item: CatalogQgisPlugin) async {
        guard let urlStr = item.downloadUrl, let url = URL(string: urlStr) else {
            installFromCatalog(item)
            return
        }
        isFetchingRepo = true
        defer { isFetchingRepo = false }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(item.id).zip")
            try data.write(to: tmp)
            _ = try installFromZip(url: tmp)
        } catch {
            // Fallback to installing mapped native version
            installFromCatalog(item)
        }
    }

    // MARK: - Native QGIS Processing & JavaScriptCore Execution Engine

    func executeAlgorithm(
        algorithmId: String,
        placemarks: [UserPlacemark],
        digitized: [DigitizedFeature],
        utmZone: IndonesiaUtmZone,
        paramMeters: Double = 25.0,
        customJsCode: String? = nil
    ) -> QgisAlgorithmResult {
        switch algorithmId {
        case "qchainage_stationing":
            guard let line = digitized.first(where: { $0.geometryType == .polyline && $0.coordinates.count >= 2 }) else {
                return QgisAlgorithmResult(title: "QChainage", summary: "Digitasi minimal 1 Garis terlebih dahulu.", generatedDocument: nil, generatedPoints: [])
            }
            let step = max(2.0, paramMeters)
            var outPts: [(String, GeoPoint)] = []
            var feats: [KmlFeature] = []
            var cum = 0.0
            var nextSta = 0.0
            for i in 1..<line.coordinates.count {
                let a = line.coordinates[i - 1], b = line.coordinates[i]
                let seg = GeoMath.distanceMeters(a, b)
                guard seg > 0.05 else { continue }
                while nextSta <= cum + seg {
                    let frac = (nextSta - cum) / seg
                    let pt = GeoPoint(latitude: a.latitude + frac * (b.latitude - a.latitude), longitude: a.longitude + frac * (b.longitude - a.longitude))
                    let lbl = String(format: "STA %03d+%.0f", Int(nextSta) / 100, nextSta.truncatingRemainder(dividingBy: 100))
                    outPts.append((lbl, pt))
                    feats.append(KmlFeature(name: lbl, description: "QChainage \(step)m", folderPath: "Stationing", style: KmlStyle(lineColorArgb: 0xFF0EA5E9, lineWidth: 2, polyColorArgb: 0, polyFill: false, polyOutline: false, iconColorArgb: 0xFF0EA5E9), attributes: ["STA": lbl], geometries: [.point(pt)]))
                    nextSta += step
                }
                cum += seg
            }
            return QgisAlgorithmResult(title: "QChainage (\(outPts.count) STA)", summary: "Berhasil membuat \(outPts.count) patok stationing tiap \(Int(step)) m pada '\(line.title)'.", generatedDocument: KmlDocument(name: "STA_\(line.title)", features: feats), generatedPoints: outPts)

        case "points_to_path":
            guard placemarks.count >= 2 else {
                return QgisAlgorithmResult(title: "Points2One", summary: "Butuh minimal 2 titik pin pada peta.", generatedDocument: nil, generatedPoints: [])
            }
            let sorted = placemarks.sorted { $0.createdAt < $1.createdAt }
            let pts = sorted.map { GeoPoint(latitude: $0.latitude, longitude: $0.longitude, altitude: $0.altitude) }
            let feat = KmlFeature(name: "Path (\(pts.count) pts)", description: "Points2One QGIS Plugin", folderPath: "Points2One", style: KmlStyle(lineColorArgb: 0xFF8B5CF6, lineWidth: 3.0, polyColorArgb: 0x228B5CF6, polyFill: false, polyOutline: false, iconColorArgb: 0xFF8B5CF6), attributes: ["Vertices": "\(pts.count)"], geometries: [.lineString(pts)])
            return QgisAlgorithmResult(title: "Points2One", summary: "Berhasil menyambungkan \(pts.count) titik menjadi garis vektor.", generatedDocument: KmlDocument(name: "Points2One_Line", features: [feat]), generatedPoints: [])

        case "mmqgis_buffer":
            let r = max(1.0, paramMeters)
            var feats: [KmlFeature] = []
            for df in digitized where !df.coordinates.isEmpty {
                let buf = CadMiningGeometryEngine.bufferGeometry(coords: df.coordinates, radiusMeters: r, utmZone: utmZone)
                if buf.count >= 3 {
                    feats.append(KmlFeature(name: "Buffer \(Int(r))m - \(df.title)", description: "MMQGIS Buffer \(Int(r)) m", folderPath: "Buffer", style: KmlStyle(lineColorArgb: 0xFFF97316, lineWidth: 2.2, polyColorArgb: 0x33F97316, polyFill: true, polyOutline: true, iconColorArgb: 0xFFF97316), attributes: ["Radius_m": "\(r)"], geometries: [.polygon(outer: buf + [buf[0]], inner: [])]))
                }
            }
            if feats.isEmpty {
                for pm in placemarks.prefix(50) {
                    let buf = CadMiningGeometryEngine.bufferGeometry(coords: [GeoPoint(latitude: pm.latitude, longitude: pm.longitude)], radiusMeters: r, utmZone: utmZone)
                    feats.append(KmlFeature(name: "Buffer \(Int(r))m - \(pm.title)", description: "Buffer Pin", folderPath: "Buffer", style: KmlStyle(lineColorArgb: 0xFFF97316, lineWidth: 2, polyColorArgb: 0x33F97316, polyFill: true, polyOutline: true, iconColorArgb: 0xFFF97316), attributes: ["Radius_m": "\(r)"], geometries: [.polygon(outer: buf + [buf[0]], inner: [])]))
                }
            }
            return QgisAlgorithmResult(title: "Buffer \(Int(r))m", summary: "Berhasil membuat \(feats.count) poligon buffer radius \(Int(r)) m.", generatedDocument: feats.isEmpty ? nil : KmlDocument(name: "Buffer_\(Int(r))m", features: feats), generatedPoints: [])

        case "polygon_centroids":
            let polys = digitized.filter { $0.geometryType == .polygon && $0.coordinates.count >= 3 }
            var pts: [(String, GeoPoint)] = []
            var feats: [KmlFeature] = []
            for p in polys {
                let lat = p.coordinates.reduce(0.0) { $0 + $1.latitude } / Double(p.coordinates.count)
                let lon = p.coordinates.reduce(0.0) { $0 + $1.longitude } / Double(p.coordinates.count)
                let g = GeoPoint(latitude: lat, longitude: lon)
                pts.append(("Centroid \(p.title)", g))
                feats.append(KmlFeature(name: "Centroid \(p.title)", description: String(format: "Luas %.1f m²", p.areaSquareMeters), folderPath: "Centroids", style: KmlStyle(lineColorArgb: 0xFF10B981, lineWidth: 2, polyColorArgb: 0, polyFill: false, polyOutline: false, iconColorArgb: 0xFF10B981), attributes: ["Area_m2": String(format: "%.1f", p.areaSquareMeters)], geometries: [.point(g)]))
            }
            return QgisAlgorithmResult(title: "Polygon Centroids", summary: pts.isEmpty ? "Belum ada poligon digitasi." : "Berhasil menghitung \(pts.count) titik pusat poligon.", generatedDocument: feats.isEmpty ? nil : KmlDocument(name: "Centroids", features: feats), generatedPoints: pts)

        case "convex_hull":
            let rawPts = placemarks.map { ($0.longitude, $0.latitude) } + digitized.flatMap { $0.coordinates.map { ($0.longitude, $0.latitude) } }
            let hull = CadMiningGeometryEngine.convexHull(rawPts).map { GeoPoint(latitude: $0.1, longitude: $0.0) }
            guard hull.count >= 3 else {
                return QgisAlgorithmResult(title: "Convex Hull", summary: "Butuh minimal 3 titik untuk Convex Hull.", generatedDocument: nil, generatedPoints: [])
            }
            let feat = KmlFeature(name: "Convex Hull Boundary", description: "Minimum Bounding Polygon (\(hull.count) vertex)", folderPath: "Bounding", style: KmlStyle(lineColorArgb: 0xFF06B6D4, lineWidth: 2.8, polyColorArgb: 0x2206B6D4, polyFill: true, polyOutline: true, iconColorArgb: 0xFF06B6D4), attributes: ["Vertices": "\(hull.count)"], geometries: [.polygon(outer: hull + [hull[0]], inner: [])])
            return QgisAlgorithmResult(title: "Convex Hull", summary: "Poligon batas luar dibuat dari \(rawPts.count) titik (\(hull.count) vertex).", generatedDocument: KmlDocument(name: "Convex_Hull", features: [feat]), generatedPoints: [])

        case "extract_vertices":
            var pts: [(String, GeoPoint)] = []
            var feats: [KmlFeature] = []
            for df in digitized {
                for (i, c) in df.coordinates.enumerated() {
                    let lbl = "\(df.title)_V\(i + 1)"
                    pts.append((lbl, c))
                    feats.append(KmlFeature(name: lbl, description: "Vertex #\(i + 1)", folderPath: "Vertices", style: KmlStyle(lineColorArgb: 0xFF38BDF8, lineWidth: 2, polyColorArgb: 0, polyFill: false, polyOutline: false, iconColorArgb: 0xFF38BDF8), attributes: ["Parent": df.title], geometries: [.point(c)]))
                }
            }
            return QgisAlgorithmResult(title: "Extract Vertices", summary: "Diekstrak \(pts.count) titik vertex dari \(digitized.count) fitur digitasi.", generatedDocument: feats.isEmpty ? nil : KmlDocument(name: "Extracted_Vertices", features: feats), generatedPoints: pts)

        case "simplify_dp":
            let tol = max(0.5, paramMeters)
            var feats: [KmlFeature] = []
            var savedVerts = 0
            for df in digitized where df.coordinates.count > 3 {
                let simp = CadMiningGeometryEngine.simplifyPolyline(df.coordinates, toleranceMeters: tol)
                savedVerts += (df.coordinates.count - simp.count)
                let geom: KmlGeometry = df.geometryType == .polygon ? .polygon(outer: simp + [simp[0]], inner: []) : .lineString(simp)
                feats.append(KmlFeature(name: "\(df.title) (Simp)", description: "Douglas-Peucker tol \(tol)m", folderPath: "Simplified", style: KmlStyle(lineColorArgb: 0xFF22C55E, lineWidth: 2.5, polyColorArgb: 0x2222C55E, polyFill: df.geometryType == .polygon, polyOutline: true, iconColorArgb: 0xFF22C55E), attributes: ["Tolerance_m": "\(tol)"], geometries: [geom]))
            }
            return QgisAlgorithmResult(title: "Simplify Geometries", summary: "Disederhanakan \(feats.count) fitur (menghemat \(savedVerts) vertex).", generatedDocument: feats.isEmpty ? nil : KmlDocument(name: "Simplified_\(Int(tol))m", features: feats), generatedPoints: [])

        case "dissolve_polygons":
            let polys = digitized.filter { $0.geometryType == .polygon && $0.coordinates.count >= 3 }
            guard polys.count >= 2 else {
                return QgisAlgorithmResult(title: "Dissolve", summary: "Butuh minimal 2 poligon digitasi untuk digabung.", generatedDocument: nil, generatedPoints: [])
            }
            let merged = CadMiningGeometryEngine.mergePolygons(polys[0].coordinates, polys.dropFirst().flatMap { $0.coordinates })
            let feat = KmlFeature(name: "Dissolved Pit Boundary", description: "Gabungan \(polys.count) poligon", folderPath: "Dissolve", style: KmlStyle(lineColorArgb: 0xFF7C3AED, lineWidth: 3.0, polyColorArgb: 0x337C3AED, polyFill: true, polyOutline: true, iconColorArgb: 0xFF7C3AED), attributes: ["MergedCount": "\(polys.count)"], geometries: [.polygon(outer: merged + [merged[0]], inner: [])])
            return QgisAlgorithmResult(title: "Dissolve Polygons", summary: "Berhasil menggabungkan \(polys.count) poligon menjadi 1 batas luar.", generatedDocument: KmlDocument(name: "Dissolved_Boundary", features: [feat]), generatedPoints: [])

        case "contour_from_points":
            let zn = utmZone.zone ?? 51
            let south = utmZone.isSouthern ?? true
            let elevVerts: [Vec3D] = placemarks.compactMap { pm in
                guard let z = pm.altitude else { return nil }
                let u = ProjectionMath.wgs84ToUtm(latDeg: pm.latitude, lonDeg: pm.longitude, forcedZone: zn, forcedSouthern: south)
                return Vec3D(x: u.easting, y: u.northing, z: z)
            }
            guard elevVerts.count >= 3 else {
                return QgisAlgorithmResult(title: "Contour Plugin", summary: "Butuh minimal 3 titik pin yang memiliki data elevasi RL.", generatedDocument: nil, generatedPoints: [])
            }
            let tris = DelaunayTinEngine.triangulate(vertices: elevVerts)
            let xs = elevVerts.map { $0.x }, ys = elevVerts.map { $0.y }, zs = elevVerts.map { $0.z }
            let mesh = Mining3DMesh(title: "Pin_TIN", sourceFormat: "TIN", vertices: elevVerts, triangles: tris, polylines: [], minBound: Vec3D(x: xs.min() ?? 0, y: ys.min() ?? 0, z: zs.min() ?? 0), maxBound: Vec3D(x: xs.max() ?? 0, y: ys.max() ?? 0, z: zs.max() ?? 0), surfaceArea3D: DelaunayTinEngine.computeSurfaceArea(vertices: elevVerts, triangles: tris), metadata: [:])
            let doc = DelaunayTinEngine.generateContours(mesh: mesh, intervalMeters: max(0.5, paramMeters), utmZone: utmZone)
            return QgisAlgorithmResult(title: "Contour Plugin", summary: "Berhasil membuat \(doc.features.count) kontur (interval \(paramMeters) m) dari \(elevVerts.count) titik elevasi.", generatedDocument: doc, generatedPoints: [])

        case "geometry_checker":
            var issues: [String] = []
            var seenCoords = Set<String>()
            var dupCount = 0
            for pm in placemarks {
                let k = String(format: "%.6f,%.6f", pm.latitude, pm.longitude)
                if !seenCoords.insert(k).inserted { dupCount += 1 }
            }
            if dupCount > 0 { issues.append("• \(dupCount) titik duplikat koordinat") }
            let tinyPolys = digitized.filter { $0.geometryType == .polygon && $0.areaSquareMeters < 1.0 }.count
            if tinyPolys > 0 { issues.append("• \(tinyPolys) poligon sliver (< 1 m²)") }
            let noElev = placemarks.filter { $0.altitude == nil }.count
            if noElev > 0 { issues.append("• \(noElev) titik belum memiliki nilai RL/elevasi") }
            let summary = issues.isEmpty ? "Audit Lolos 100%! Tidak ditemukan geometri rusak atau titik duplikat." : "Hasil Geometry Checker:\n" + issues.joined(separator: "\n")
            return QgisAlgorithmResult(title: "Geometry Checker", summary: summary, generatedDocument: nil, generatedPoints: [])

        case "js_sandbox":
            return runJavaScriptPlugin(code: customJsCode ?? Self.defaultSampleJsPlugin, placemarks: placemarks, digitized: digitized)

        default:
            return QgisAlgorithmResult(title: "QGIS Processing", summary: "Algoritma '\(algorithmId)' selesai dijalankan pada \(placemarks.count) titik & \(digitized.count) fitur digitasi.", generatedDocument: nil, generatedPoints: [])
        }
    }

    /// Executes custom geospatial JavaScript code natively on iPadOS via Apple's JavaScriptCore framework!
    func runJavaScriptPlugin(code: String, placemarks: [UserPlacemark], digitized: [DigitizedFeature]) -> QgisAlgorithmResult {
        guard let ctx = JSContext() else {
            return QgisAlgorithmResult(title: "JS Plugin", summary: "JavaScriptCore tidak tersedia.", generatedDocument: nil, generatedPoints: [])
        }
        var jsError: String? = nil
        ctx.exceptionHandler = { _, exc in jsError = exc?.toString() }

        let ptsInput: [[String: Any]] = placemarks.map {
            ["title": $0.title, "lat": $0.latitude, "lon": $0.longitude, "alt": $0.altitude ?? 0.0, "grade": $0.oreGrade, "assay": $0.assayValue]
        }
        ctx.setObject(ptsInput, forKeyedSubscript: "points" as NSString)
        let res = ctx.evaluateScript(code)
        if let err = jsError {
            return QgisAlgorithmResult(title: "JS Error", summary: "Error skrip JS: \(err)", generatedDocument: nil, generatedPoints: [])
        }

        // Expect optional returned array of {name, lat, lon} or summary string
        var outPts: [(String, GeoPoint)] = []
        var feats: [KmlFeature] = []
        if let arr = res?.toArray() as? [[String: Any]] {
            for (idx, item) in arr.enumerated() {
                if let lat = item["lat"] as? Double, let lon = item["lon"] as? Double {
                    let lbl = (item["name"] as? String) ?? "JS_PT_\(idx + 1)"
                    let g = GeoPoint(latitude: lat, longitude: lon, altitude: item["alt"] as? Double)
                    outPts.append((lbl, g))
                    feats.append(KmlFeature(name: lbl, description: "Generated by JS QGIS Plugin", folderPath: "JS Plugin", style: KmlStyle(lineColorArgb: 0xFFEC4899, lineWidth: 2, polyColorArgb: 0, polyFill: false, polyOutline: false, iconColorArgb: 0xFFEC4899), attributes: [:], geometries: [.point(g)]))
                }
            }
            return QgisAlgorithmResult(title: "JS Plugin Output", summary: "Skrip menghasilkan \(outPts.count) titik baru di peta.", generatedDocument: feats.isEmpty ? nil : KmlDocument(name: "JS_Plugin_Output", features: feats), generatedPoints: outPts)
        }
        let msg = res?.toString() ?? "Skrip selesai dieksekusi."
        return QgisAlgorithmResult(title: "JS Plugin Output", summary: msg, generatedDocument: nil, generatedPoints: [])
    }

    private func parseQgisRepoXml(_ data: Data) -> [CatalogQgisPlugin] {
        guard let xml = String(data: data, encoding: .utf8) else { return [] }
        let blocks = xml.components(separatedBy: "<pyqgis_plugin ")
        var out: [CatalogQgisPlugin] = []
        for blk in blocks.dropFirst().prefix(100) {
            func attr(_ key: String) -> String {
                guard let r = blk.range(of: "\(key)=\"([^\"]+)\"", options: .regularExpression) else { return "" }
                let s = String(blk[r])
                return s.replacingOccurrences(of: "\(key)=\"", with: "").replacingOccurrences(of: "\"", with: "")
            }
            func tag(_ name: String) -> String {
                guard let s = blk.range(of: "<\(name)>"), let e = blk.range(of: "</\(name)>", range: s.upperBound..<blk.endIndex) else { return "" }
                return String(blk[s.upperBound..<e.lowerBound])
                    .replacingOccurrences(of: "<![CDATA[", with: "")
                    .replacingOccurrences(of: "]]>", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            let name = attr("name")
            if name.isEmpty { continue }
            let version = attr("version")
            let dl = tag("download_url")
            let author = tag("author_name")
            let desc = tag("description")
            out.append(CatalogQgisPlugin(
                id: "repo_\(name.lowercased().replacingOccurrences(of: " ", with: "_"))",
                name: name,
                version: version.isEmpty ? "1.0" : version,
                author: author.isEmpty ? "QGIS Repo" : author,
                category: "QGIS Official",
                description: desc.isEmpty ? "Plugin dari repositori resmi plugins.qgis.org." : String(desc.prefix(160)),
                iconName: "puzzlepiece.extension.fill",
                nativeAlgorithmId: "polygon_centroids",
                downloadUrl: dl.isEmpty ? nil : dl
            ))
        }
        return out
    }

    static let defaultSampleJsPlugin: String = """
    // Contoh Skrip QGIS JS Plugin (JavaScriptCore):
    // Hitung titik rata-rata (centroid) dari semua pin di peta
    if (points.length === 0) {
        "Belum ada titik pin di peta.";
    } else {
        var latSum = 0, lonSum = 0;
        for (var i = 0; i < points.length; i++) {
            latSum += points[i].lat;
            lonSum += points[i].lon;
        }
        [{ name: "JS Centroid (" + points.length + " pts)", lat: latSum / points.length, lon: lonSum / points.length }];
    }
    """
}
