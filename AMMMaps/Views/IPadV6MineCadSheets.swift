import SwiftUI
import UIKit
import UniformTypeIdentifiers

fileprivate func parseDec(_ s: String, _ fallback: Double) -> Double {
    Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) ?? fallback
}

// MARK: - 1. QGIS Plugin Manager & JavaScriptCore Script Runner Sheet

struct QgisPluginManagerSheet: View {
    @ObservedObject var viewModel: MapViewModel
    @ObservedObject private var pluginMgr = QgisPluginManager.shared
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var selectedTab = 0 // 0 = Terinstal, 1 = Repositori QGIS, 2 = JS Script Runner

    init(viewModel: MapViewModel, isDark: Bool) {
        self.viewModel = viewModel
        self.isDark = isDark
    }
    @State private var searchText = ""
    @State private var paramMetersText = "25"
    @State private var jsCode: String = QgisPluginManager.defaultSampleJsPlugin
    @State private var lastResultMsg: String? = nil
    @State private var lastGeneratedPoints: [(String, GeoPoint)] = []
    @State private var lastCsvContent: String? = nil
    @State private var lastResultTitle: String = "QGIS_Output"
    @State private var showZipImporter = false

    private var filteredCatalog: [CatalogQgisPlugin] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return pluginMgr.onlineCatalog }
        return pluginMgr.onlineCatalog.filter {
            $0.name.lowercased().contains(q) || $0.description.lowercased().contains(q) || $0.category.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                Picker("Mode", selection: $selectedTab) {
                    Text("Terinstal (\(pluginMgr.installedPlugins.count))").tag(0)
                    Text("Repositori QGIS").tag(1)
                    Text("JS Script").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                if let msg = lastResultMsg ?? pluginMgr.statusMessage {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .top) {
                            Image(systemName: "checkmark.circle.fill").foregroundColor(Color(hex: 0x10B981))
                            Text(msg).font(.caption).fixedSize(horizontal: false, vertical: true)
                            Spacer()
                        }
                        if !lastGeneratedPoints.isEmpty || lastCsvContent != nil {
                            HStack(spacing: 8) {
                                if !lastGeneratedPoints.isEmpty {
                                    Button("Simpan \(lastGeneratedPoints.count) Titik ke Pin") {
                                        viewModel.addBatchPlacemarks(lastGeneratedPoints.map { ($0.0, $0.1, lastResultTitle) })
                                        lastGeneratedPoints = []
                                    }
                                    .font(.caption2.weight(.bold))
                                    .buttonStyle(.borderedProminent)
                                    .tint(Color(hex: 0x059669))
                                }
                                if let csv = lastCsvContent {
                                    Button("Ekspor Tabel CSV") {
                                        let safe = lastResultTitle.replacingOccurrences(of: " ", with: "_")
                                        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe)_\(Int(Date().timeIntervalSince1970)).csv")
                                        if (try? csv.write(to: url, atomically: true, encoding: .utf8)) != nil {
                                            viewModel.pendingExport = PendingExportPayload(url: url, destination: .otherPlatforms)
                                        }
                                    }
                                    .font(.caption2.weight(.bold))
                                    .buttonStyle(.bordered)
                                }
                            }
                        }
                    }
                    .padding(10)
                    .background(Color(hex: 0x10B981).opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                    .padding(.horizontal, 16)
                }

                if selectedTab == 0 {
                    installedPluginsList
                } else if selectedTab == 1 {
                    repositoryBrowserList
                } else {
                    jsScriptEditorView
                }
            }
            .navigationTitle("QGIS Plugin Manager")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showZipImporter = true
                    } label: {
                        Label("Instal .ZIP", systemImage: "doc.zipper")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
            .fileImporter(isPresented: $showZipImporter, allowedContentTypes: [.zip, .data]) { res in
                if case .success(let url) = res {
                    do {
                        let p = try pluginMgr.installFromZip(url: url)
                        lastResultMsg = "Berhasil instal '\(p.name)' v\(p.version) dari \(url.lastPathComponent)!"
                    } catch {
                        lastResultMsg = "Gagal instal ZIP: \(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private var installedPluginsList: some View {
        List {
            Section {
                HStack {
                    Text("Parameter Jarak / Interval / Toleransi (m)")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    TextField("25", text: $paramMetersText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 80)
                        .textFieldStyle(.roundedBorder)
                }
            }

            Section("Plugin Aktif (Mendukung Digitasi & Layer DXF/SHP/KMZ)") {
                ForEach(pluginMgr.installedPlugins) { plugin in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: plugin.iconName)
                                .foregroundColor(.white)
                                .frame(width: 30, height: 30)
                                .background(plugin.isEnabled ? Color(hex: 0x16A34A) : Color.gray)
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                            VStack(alignment: .leading, spacing: 1) {
                                Text("\(plugin.name) v\(plugin.version)")
                                    .font(.subheadline.weight(.bold))
                                Text("\(plugin.category) • \(plugin.author)")
                                    .font(.caption2).foregroundColor(.secondary)
                            }
                            Spacer()
                            Toggle("", isOn: Binding(
                                get: { plugin.isEnabled },
                                set: { _ in pluginMgr.toggleEnabled(plugin) }
                            ))
                            .labelsHidden()
                        }
                        Text(plugin.description)
                            .font(.caption2).foregroundColor(.secondary)
                        if plugin.isEnabled {
                            HStack(spacing: 8) {
                                Button {
                                    runPlugin(plugin)
                                } label: {
                                    Label("Jalankan", systemImage: "play.fill")
                                        .font(.caption.weight(.bold))
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Color(hex: 0x059669))

                                Spacer()
                                Button(role: .destructive) {
                                    pluginMgr.uninstall(plugin)
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.bordered)
                            }
                        }
                    }
                    .padding(.vertical, 4)
                }
            }
        }
    }

    private var repositoryBrowserList: some View {
        VStack(spacing: 8) {
            HStack {
                TextField("Cari plugin QGIS...", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                Button {
                    Task { await pluginMgr.fetchOfficialQgisRepository() }
                } label: {
                    if pluginMgr.isFetchingRepo {
                        ProgressView()
                    } else {
                        Label("Sync Online", systemImage: "arrow.clockwise")
                            .font(.caption.weight(.bold))
                    }
                }
                .buttonStyle(.bordered)
            }
            .padding(.horizontal, 16)

            List(filteredCatalog) { item in
                let isInst = pluginMgr.installedPlugins.contains(where: { $0.id == item.id || $0.name.caseInsensitiveCompare(item.name) == .orderedSame })
                HStack(spacing: 10) {
                    Image(systemName: item.iconName)
                        .foregroundColor(.white)
                        .frame(width: 32, height: 32)
                        .background(Color(hex: 0x0284C7))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(item.name) (\(item.version))").font(.subheadline.weight(.bold))
                        Text(item.description).font(.caption2).foregroundColor(.secondary).lineLimit(2)
                    }
                    Spacer()
                    Button(isInst ? "Terinstal" : "Instal") {
                        Task { await pluginMgr.downloadAndInstallRemote(item) }
                    }
                    .font(.caption.weight(.bold))
                    .buttonStyle(.borderedProminent)
                    .tint(isInst ? Color.gray : Color(hex: 0x16A34A))
                    .disabled(isInst)
                }
            }
        }
    }

    private var jsScriptEditorView: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Jalankan skrip GIS (JavaScriptCore) dengan akses `points`, `polygons`, `lines`, `utmZone`, & `distanceMeters()`:")
                .font(.caption).foregroundColor(.secondary)
            TextEditor(text: $jsCode)
                .font(.system(size: 12, design: .monospaced))
                .padding(8)
                .background(Color.secondary.opacity(0.12))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            Button {
                let res = pluginMgr.runJavaScriptPlugin(
                    code: jsCode,
                    placemarks: viewModel.placemarks,
                    vectorFeatures: viewModel.allAvailableVectorFeatures(),
                    utmZone: viewModel.effectiveUtmZone(for: nil)
                )
                applyAlgorithmResult(res)
            } label: {
                Label("Jalankan Skrip JS Sekarang", systemImage: "play.circle.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(hex: 0x7C3AED))
        }
        .padding(16)
    }

    private func runPlugin(_ plugin: InstalledQgisPlugin) {
        let param = parseDec(paramMetersText, 25.0)
        let algo = plugin.nativeAlgorithmId ?? QgisPluginManager.inferNativeAlgorithmId(name: plugin.name, description: plugin.description)
        let loadedMeshes: [Mining3DMesh] = viewModel.loadedMining3DModelsForActiveMap().compactMap { _, m in
            if case .mesh(_, _, let mesh) = m { return mesh }
            return nil
        }
        let res = pluginMgr.executeAlgorithm(
            algorithmId: algo,
            placemarks: viewModel.placemarks,
            vectorFeatures: viewModel.allAvailableVectorFeatures(),
            loadedMeshes: loadedMeshes,
            utmZone: viewModel.effectiveUtmZone(for: nil),
            paramMeters: param,
            customJsCode: plugin.jsSourceCode,
            currentBasemap: viewModel.osmBasemapStyle
        )
        applyAlgorithmResult(res)
    }

    private func applyAlgorithmResult(_ res: QgisAlgorithmResult) {
        lastResultMsg = res.summary
        lastResultTitle = res.title
        lastGeneratedPoints = res.generatedPoints
        lastCsvContent = res.tableCsv
        if let style = res.basemapSwitch {
            viewModel.setOsmBasemapStyle(style)
        }
        if let doc = res.generatedDocument {
            viewModel.saveGeneratedLayerToActiveMap(doc, title: res.title)
        }
    }
}

// MARK: - 2. Grid Sampling & Blast Hole Pattern Generator Sheet

struct GridBlastPatternSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPolyId = ""
    @State private var burdenText = "4.0"
    @State private var spacingText = "5.0"
    @State private var azimuthText = "0"
    @State private var prefixText = "BH-"
    @State private var generated: [(label: String, geo: GeoPoint, easting: Double, northing: Double)] = []

    private var polygons: [DigitizedFeature] {
        viewModel.allAvailablePolygons()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Poligon Blok Pit") {
                    if polygons.isEmpty {
                        Text("Digitasi minimal 1 Poligon blok terlebih dahulu, lalu buka alat ini.")
                            .font(.caption).foregroundColor(.secondary)
                    } else {
                        Picker("Pilih Poligon", selection: $selectedPolyId) {
                            ForEach(polygons) { p in
                                Text("\(p.title) (\(String(format: "%.0f m²", p.areaSquareMeters)))").tag(p.id)
                            }
                        }
                    }
                }

                Section("Parameter Pola (Burden × Spacing)") {
                    HStack {
                        Text("Burden (m)"); Spacer()
                        TextField("4.0", text: $burdenText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 100)
                    }
                    HStack {
                        Text("Spacing (m)"); Spacer()
                        TextField("5.0", text: $spacingText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 100)
                    }
                    HStack {
                        Text("Azimuth Pola (°)"); Spacer()
                        TextField("0", text: $azimuthText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 100)
                    }
                    HStack {
                        Text("Awalan Nama"); Spacer()
                        TextField("BH-", text: $prefixText).multilineTextAlignment(.trailing).frame(width: 100)
                    }
                    Button {
                        guard let poly = polygons.first(where: { $0.id == selectedPolyId }) ?? polygons.first else { return }
                        let b = Double(burdenText.replacingOccurrences(of: ",", with: ".")) ?? 4.0
                        let s = Double(spacingText.replacingOccurrences(of: ",", with: ".")) ?? 5.0
                        let az = Double(azimuthText.replacingOccurrences(of: ",", with: ".")) ?? 0.0
                        generated = GridBlastPatternEngine.generatePoints(
                            polygon: poly.coordinates,
                            burdenMeters: b,
                            spacingMeters: s,
                            azimuthDeg: az,
                            prefix: prefixText,
                            utmZone: viewModel.effectiveUtmZone(for: poly.coordinates.first)
                        )
                    } label: {
                        Label("Generate Titik Pola", systemImage: "circle.grid.3x3.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0xF59E0B))
                    .disabled(polygons.isEmpty)
                }

                if !generated.isEmpty {
                    Section("Hasil: \(generated.count) Titik Lubang / Sampel") {
                        Button {
                            viewModel.addBatchPlacemarks(generated.map { ($0.label, $0.geo, "Blast / Grid") })
                            dismiss()
                        } label: {
                            Label("Simpan \(generated.count) Titik ke Peta", systemImage: "mappin.and.ellipse")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0x059669))

                        ForEach(0..<min(15, generated.count), id: \.self) { idx in
                            let item = generated[idx]
                            HStack {
                                Text(item.label).font(.caption.weight(.bold))
                                Spacer()
                                Text(String(format: "E %.1f  N %.1f", item.easting, item.northing))
                                    .font(.caption2.monospaced()).foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Grid Sampling & Blast Pattern")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Tutup") { dismiss() } }
            }
            .onAppear { if selectedPolyId.isEmpty, let f = polygons.first { selectedPolyId = f.id } }
        }
    }
}

// MARK: - 3. Haul Road Grade Checker & Fleet Cycle Time Simulator Sheet

struct HaulRoadGradeAndFleetSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var selectedLineId = ""
    @State private var stepMetersText = "25"
    @State private var loadedSpeedText = "22"
    @State private var emptySpeedText = "35"
    @State private var loadWaitText = "4.5"
    @State private var truckCapText = "20"
    @State private var excaTargetText = "220"
    @State private var segments: [HaulRoadSegmentReport] = []
    @State private var fleetResult: FleetCycleResult? = nil

    private var lines: [DigitizedFeature] {
        viewModel.allAvailablePolylines()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Rute Jalan Tambang") {
                    if lines.isEmpty {
                        Text("Digitasi minimal 1 Garis jalan angkut terlebih dahulu (atau gunakan titik ukur).")
                            .font(.caption).foregroundColor(.secondary)
                    } else {
                        Picker("Pilih Garis Jalan", selection: $selectedLineId) {
                            ForEach(lines) { l in
                                Text("\(l.title) (\(GeoMath.formatDistance(l.lengthMeters)))").tag(l.id)
                            }
                        }
                    }
                    HStack {
                        Text("Panjang Segmen Evaluasi (m)"); Spacer()
                        TextField("25", text: $stepMetersText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90)
                    }
                }

                Section("Parameter Armada Hauling (HD / DT)") {
                    HStack { Text("Kecepatan Muatan (km/j)"); Spacer(); TextField("22", text: $loadedSpeedText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80) }
                    HStack { Text("Kecepatan Kosongan (km/j)"); Spacer(); TextField("35", text: $emptySpeedText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80) }
                    HStack { Text("Loading + Dumping + Antri (mnt)"); Spacer(); TextField("4.5", text: $loadWaitText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80) }
                    HStack { Text("Kapasitas Vessel (BCM)"); Spacer(); TextField("20", text: $truckCapText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80) }
                    HStack { Text("Target Produksi Exca (BCM/jam)"); Spacer(); TextField("220", text: $excaTargetText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80) }

                    Button {
                        runAnalysis()
                    } label: {
                        Label("Analisis Grade & Simulasi Cycle Time", systemImage: "road.lanes")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0x059669))
                    .disabled(lines.isEmpty && viewModel.measurePoints.count < 2)
                }

                if let fleet = fleetResult {
                    Section("Ringkasan Cycle Time & Kebutuhan Armada") {
                        HStack {
                            Text("Jarak Datar / Miring"); Spacer()
                            Text(String(format: "%.0f m / %.0f m", fleet.flatDistM, fleet.slopeDistM)).font(.caption.monospaced().weight(.bold))
                        }
                        HStack {
                            Text("Grade Rata-rata / Maks"); Spacer()
                            Text(String(format: "%.1f%% / %.1f%%", fleet.avgGradePct, fleet.maxGradePct))
                                .font(.caption.monospaced().weight(.bold))
                                .foregroundColor(fleet.maxGradePct > 10 ? .red : (fleet.maxGradePct >= 8 ? .orange : .green))
                        }
                        HStack {
                            Text("Total Cycle Time"); Spacer()
                            Text(String(format: "%.1f menit (%.1f rit/jam)", fleet.cycleMinutes, fleet.tripsPerHour)).font(.caption.monospaced().weight(.bold))
                        }
                        HStack {
                            Text("Rekomendasi DT per Excavator"); Spacer()
                            Text("\(fleet.recommendedTrucksPerExca) Unit DT (\(String(format: "%.0f BCM/j/unit", fleet.prodBcmPerHourPerTruck)))")
                                .font(.caption.weight(.heavy)).foregroundColor(Color(hex: 0x059669))
                        }
                        Button {
                            let doc = HaulRoadAndFleetEngine.buildGradedKmlLayer(name: "Haul_Grade_Map", segments: segments)
                            viewModel.saveGeneratedLayerToActiveMap(doc, title: "Grade Jalan Tambang")
                            dismiss()
                        } label: {
                            Label("Tampilkan Warna Grade (Hijau/Kuning/Merah) di Peta", systemImage: "map.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }

                    Section("Detail Segmen (\(segments.count))") {
                        ForEach(Array(segments.prefix(25))) { seg in
                            HStack {
                                Circle()
                                    .fill(seg.severity == "CURAM" ? Color.red : (seg.severity == "WASPADA" ? Color.orange : Color.green))
                                    .frame(width: 10, height: 10)
                                Text(String(format: "STA %.0f–%.0fm", seg.startDistM, seg.endDistM)).font(.caption.monospaced())
                                Spacer()
                                Text(String(format: "%.1f%% • %@", seg.gradePct, seg.severity))
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(seg.severity == "CURAM" ? .red : (seg.severity == "WASPADA" ? .orange : .green))
                            }
                        }
                    }
                }
            }
            .navigationTitle("Haul Road Grade & Fleet")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tutup") { dismiss() } } }
            .onAppear { if selectedLineId.isEmpty, let f = lines.first { selectedLineId = f.id } }
        }
    }

    private func runAnalysis() {
        let coords = lines.first(where: { $0.id == selectedLineId })?.coordinates ?? lines.first?.coordinates ?? viewModel.measurePoints
        let step = max(2.0, parseDec(stepMetersText, 25.0))
        let segs = HaulRoadAndFleetEngine.analyzeRoad(coords: coords, segmentStepM: step) { gp in
            var bestD = 150.0, bestZ: Double? = nil
            for pm in viewModel.placemarks where pm.altitude != nil {
                let d = GeoMath.distanceMeters(gp, GeoPoint(latitude: pm.latitude, longitude: pm.longitude))
                if d < bestD { bestD = d; bestZ = pm.altitude }
            }
            return bestZ
        }
        segments = segs
        fleetResult = HaulRoadAndFleetEngine.simulateFleet(
            segments: segs,
            loadedSpeedKmh: parseDec(loadedSpeedText, 22),
            emptySpeedKmh: parseDec(emptySpeedText, 35),
            loadDumpWaitMin: parseDec(loadWaitText, 4.5),
            truckCapacityBcm: parseDec(truckCapText, 20),
            excaTargetBcmPerHr: parseDec(excaTargetText, 220)
        )
    }
}

// MARK: - 4. Pit & Bench Shell Projector Sheet

struct PitBenchShellSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var selectedPolyId = ""
    @State private var baseRLText = "100"
    @State private var benchHeightText = "6"
    @State private var faceAngleText = "60"
    @State private var bermWidthText = "4"
    @State private var benchCountText = "4"
    @State private var projectUpward = true
    @State private var lastResult: (doc: KmlDocument, mesh: Mining3DMesh, vol: Double)? = nil

    private var polygons: [DigitizedFeature] {
        viewModel.allAvailablePolygons()
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Dasar Pit (Digitasi / Layer DXF / SHP / KMZ)") {
                    if polygons.isEmpty {
                        Text("Digitasi atau impor minimal 1 Poligon dasar pit terlebih dahulu.").font(.caption).foregroundColor(.secondary)
                    } else {
                        Picker("Poligon Dasar", selection: $selectedPolyId) {
                            ForEach(polygons) { p in Text(p.title).tag(p.id) }
                        }
                    }
                    Picker("Arah Proyeksi", selection: $projectUpward) {
                        Text("Ke Atas (Dari Toe Pit)").tag(true)
                        Text("Ke Bawah (Dari Crest Atas)").tag(false)
                    }
                    .pickerStyle(.segmented)
                }

                Section("Geometri Jenjang (Bench)") {
                    HStack { Text("Elevasi Dasar RL (m)"); Spacer(); TextField("100", text: $baseRLText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) }
                    HStack { Text("Tinggi Bench (m)"); Spacer(); TextField("6", text: $benchHeightText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) }
                    HStack { Text("Sudut Face Bench (°)"); Spacer(); TextField("60", text: $faceAngleText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) }
                    HStack { Text("Lebar Berm (m)"); Spacer(); TextField("4", text: $bermWidthText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) }
                    HStack { Text("Jumlah Jenjang (1–15)"); Spacer(); TextField("4", text: $benchCountText).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 90) }

                    Button {
                        guard let poly = polygons.first(where: { $0.id == selectedPolyId }) ?? polygons.first else { return }
                        let res = CadMiningGeometryEngine.projectPitBenchShell(
                            basePolygon: poly.coordinates,
                            baseRL: parseDec(baseRLText, 100),
                            benchHeight: max(1, parseDec(benchHeightText, 6)),
                            faceAngleDeg: min(85, max(15, parseDec(faceAngleText, 60))),
                            bermWidth: max(0.5, parseDec(bermWidthText, 4)),
                            benchCount: Int(benchCountText) ?? 4,
                            projectUpward: projectUpward,
                            utmZone: viewModel.effectiveUtmZone(for: poly.coordinates.first)
                        )
                        lastResult = (res.document, res.mesh3D, res.estimatedVolumeBcm)
                    } label: {
                        Label("Bangun Pit Shell (2D + 3D)", systemImage: "square.3.layers.3d.down.right")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0xEF4444))
                    .disabled(polygons.isEmpty)
                }

                if let res = lastResult {
                    Section("Hasil Desain Pit Shell") {
                        HStack {
                            Text("Estimasi Volume Galian"); Spacer()
                            Text(String(format: "%.1f BCM", res.vol)).font(.headline.monospaced()).foregroundColor(Color(hex: 0x059669))
                        }
                        Button("Simpan Garis Jenjang 2D ke Peta") {
                            viewModel.saveGeneratedLayerToActiveMap(res.doc, title: "Pit Shell 2D")
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Buka Pit Shell dalam 3D Viewer") {
                            let model = Mining3DModel.mesh(id: UUID().uuidString, layerId: UUID().uuidString, mesh: res.mesh)
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                                viewModel.active3DModel = model
                            }
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .navigationTitle("Pit & Bench Shell Projector")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tutup") { dismiss() } } }
            .onAppear { if selectedPolyId.isEmpty, let f = polygons.first { selectedPolyId = f.id } }
        }
    }
}

// MARK: - 5. Delaunay TIN 3D Surface Builder & Contour Generator Sheet

struct TinSurfaceAndContourSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var contourIntervalText = "2.0"
    @State private var builtMesh: Mining3DMesh? = nil
    @State private var statusMsg: String? = nil

    var body: some View {
        NavigationStack {
            Form {
                Section("Sumber Titik Elevasi (RL)") {
                    let elevCount = viewModel.placemarks.filter { $0.altitude != nil }.count
                    Text("Tersedia \(elevCount) titik pin dengan elevasi RL (atau semua titik dengan estimasi elevasi).")
                        .font(.caption).foregroundColor(.secondary)
                    HStack {
                        Text("Interval Kontur (m)"); Spacer()
                        TextField("2.0", text: $contourIntervalText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90)
                    }
                    Button {
                        buildTin()
                    } label: {
                        Label("Bangun Permukaan Delaunay TIN 3D", systemImage: "triangle.inset.filled")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0xD97706))
                }

                if let mesh = builtMesh {
                    Section("Statistik Permukaan TIN") {
                        Text("Vertex: \(mesh.vertices.count) • Segitiga: \(mesh.triangles.count)")
                            .font(.caption.monospaced())
                        Text(String(format: "Rentang RL: %.2f m – %.2f m • Luas 3D: %.1f m²", mesh.minBound.z, mesh.maxBound.z, mesh.surfaceArea3D))
                            .font(.caption.monospaced())
                        Button("Buka Permukaan TIN di 3D Viewer") {
                            let model = Mining3DModel.mesh(id: UUID().uuidString, layerId: UUID().uuidString, mesh: mesh)
                            dismiss()
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { viewModel.active3DModel = model }
                        }
                        .buttonStyle(.borderedProminent)
                        Button("Generate Garis Kontur ke Peta") {
                            let step = max(0.5, parseDec(contourIntervalText, 2.0))
                            let doc = DelaunayTinEngine.generateContours(mesh: mesh, intervalMeters: step, utmZone: viewModel.effectiveUtmZone(for: nil))
                            viewModel.saveGeneratedLayerToActiveMap(doc, title: "Kontur TIN \(step)m")
                            statusMsg = "Berhasil menambahkan \(doc.features.count) kontur ke peta!"
                        }
                        .buttonStyle(.bordered)
                        Button("Ekspor ke Surpac (.DTM + .STR ZIP)") {
                            viewModel.exportMeshToSurpacDtm(mesh)
                        }
                        .buttonStyle(.bordered)
                        Button("Ekspor ke AutoCAD DXF 3DFACE (UTM)") {
                            viewModel.exportActiveMapToDxf(tinMesh: mesh)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                if let msg = statusMsg {
                    Section { Text(msg).font(.caption).foregroundColor(Color(hex: 0x059669)) }
                }
            }
            .navigationTitle("Pembuat TIN 3D & Kontur")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tutup") { dismiss() } } }
        }
    }

    private func buildTin() {
        let verts = viewModel.allAvailableElevationPoints()
        guard verts.count >= 3 else {
            statusMsg = "Butuh minimal 3 titik pin, vertex digitasi, atau layer vektor untuk membuat TIN."
            return
        }
        let tris = DelaunayTinEngine.triangulate(vertices: verts)
        let xs = verts.map { $0.x }, ys = verts.map { $0.y }, zs = verts.map { $0.z }
        builtMesh = Mining3DMesh(
            title: "Survey_TIN",
            sourceFormat: "Delaunay TIN",
            vertices: verts,
            triangles: tris,
            polylines: [],
            minBound: Vec3D(x: xs.min() ?? 0, y: ys.min() ?? 0, z: zs.min() ?? 0),
            maxBound: Vec3D(x: xs.max() ?? 0, y: ys.max() ?? 0, z: zs.max() ?? 0),
            surfaceArea3D: DelaunayTinEngine.computeSurfaceArea(vertices: verts, triangles: tris),
            metadata: ["Points": "\(verts.count)"]
        )
        statusMsg = "Permukaan TIN berhasil dibangun (\(verts.count) titik, \(tris.count) segitiga)."
    }
}

// MARK: - 6. CAD Offset, Buffer & Mini CAD Editor Sheet (Split / Merge / Simplify)

struct OffsetBufferAndCadEditorSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var selectedId = ""
    @State private var secondPolyId = ""
    @State private var offsetMetersText = "5.0"
    @State private var bufferMetersText = "10.0"
    @State private var simplifyTolText = "1.5"
    @State private var statusMsg: String? = nil

    private var allFeatures: [DigitizedFeature] {
        viewModel.allAvailableVectorFeatures().filter { $0.geometryType != .point || !$0.coordinates.isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Pilih Fitur Vektor (Digitasi / Layer DXF / SHP / KMZ)") {
                    if allFeatures.isEmpty {
                        Text("Digitasi atau impor minimal 1 Garis atau Poligon di peta terlebih dahulu.").font(.caption).foregroundColor(.secondary)
                    } else {
                        Picker("Fitur Utama", selection: $selectedId) {
                            ForEach(allFeatures) { f in
                                Text("\(f.title) (\(f.geometryType.rawValue))").tag(f.id)
                            }
                        }
                    }
                }

                Section("Offset Garis & Buffer Zona") {
                    HStack { Text("Jarak Offset Sejajar (m, +/-)"); Spacer(); TextField("5.0", text: $offsetMetersText).keyboardType(.numbersAndPunctuation).multilineTextAlignment(.trailing).frame(width: 90) }
                    Button("Buat Garis Offset Kiri & Kanan") {
                        guard let feat = allFeatures.first(where: { $0.id == selectedId }) ?? allFeatures.first else { return }
                        let off = parseDec(offsetMetersText, 5.0)
                        let z = viewModel.effectiveUtmZone(for: feat.coordinates.first)
                        let left = CadMiningGeometryEngine.offsetPolyline(coords: feat.coordinates, offsetMeters: off, utmZone: z)
                        let right = CadMiningGeometryEngine.offsetPolyline(coords: feat.coordinates, offsetMeters: -off, utmZone: z)
                        viewModel.addDigitizedFeatureDirect(title: "\(feat.title) Offset +\(Int(off))m", type: .polyline, coords: left, colorHex: "#0EA5E9")
                        viewModel.addDigitizedFeatureDirect(title: "\(feat.title) Offset -\(Int(off))m", type: .polyline, coords: right, colorHex: "#38BDF8")
                        statusMsg = "Garis offset ±\(off)m berhasil ditambahkan!"
                    }
                    .disabled(allFeatures.isEmpty)

                    HStack { Text("Radius Buffer (m)"); Spacer(); TextField("10.0", text: $bufferMetersText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) }
                    Button("Buat Poligon Buffer") {
                        guard let feat = allFeatures.first(where: { $0.id == selectedId }) ?? allFeatures.first else { return }
                        let rad = max(0.5, parseDec(bufferMetersText, 10.0))
                        let buf = CadMiningGeometryEngine.bufferGeometry(coords: feat.coordinates, radiusMeters: rad, utmZone: viewModel.effectiveUtmZone(for: feat.coordinates.first))
                        viewModel.addDigitizedFeatureDirect(title: "\(feat.title) Buffer \(Int(rad))m", type: .polygon, coords: buf, colorHex: "#F97316")
                        statusMsg = "Poligon buffer \(rad)m berhasil dibuat!"
                    }
                    .disabled(allFeatures.isEmpty)
                }

                Section("CAD Editor: Belah, Gabung & Sederhanakan") {
                    HStack {
                        Button("Belah Vertikal (2 Blok)") { splitSelected(vertical: true) }.buttonStyle(.bordered)
                        Button("Belah Horizontal") { splitSelected(vertical: false) }.buttonStyle(.bordered)
                    }
                    let polys = viewModel.allAvailablePolygons()
                    if polys.count >= 2 {
                        Picker("Poligon #2 untuk Digabung", selection: $secondPolyId) {
                            ForEach(polys) { p in Text(p.title).tag(p.id) }
                        }
                        Button("Gabungkan 2 Poligon (Merge)") {
                            guard let a = polys.first(where: { $0.id == selectedId }) ?? polys.first,
                                  let b = polys.first(where: { $0.id == secondPolyId && $0.id != a.id }) ?? polys.last else { return }
                            let merged = CadMiningGeometryEngine.mergePolygons(a.coordinates, b.coordinates)
                            viewModel.addDigitizedFeatureDirect(title: "Merge \(a.title)+\(b.title)", type: .polygon, coords: merged, colorHex: "#8B5CF6")
                            statusMsg = "2 poligon berhasil digabungkan!"
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    HStack { Text("Toleransi Simplify (m)"); Spacer(); TextField("1.5", text: $simplifyTolText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 80) }
                    Button("Sederhanakan Vertex (Douglas-Peucker)") {
                        guard let feat = allFeatures.first(where: { $0.id == selectedId }) ?? allFeatures.first else { return }
                        let simp = CadMiningGeometryEngine.simplifyPolyline(feat.coordinates, toleranceMeters: max(0.2, parseDec(simplifyTolText, 1.5)))
                        viewModel.addDigitizedFeatureDirect(title: "\(feat.title) (Simp)", type: feat.geometryType, coords: simp, colorHex: "#22C55E")
                        statusMsg = "Disederhanakan: \(feat.coordinates.count) → \(simp.count) vertex."
                    }
                    .disabled(allFeatures.isEmpty)
                }

                if let msg = statusMsg {
                    Section { Text(msg).font(.caption).foregroundColor(Color(hex: 0x059669)) }
                }
            }
            .navigationTitle("Offset, Buffer & CAD Editor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tutup") { dismiss() } } }
            .onAppear {
                if selectedId.isEmpty, let f = allFeatures.first { selectedId = f.id }
                if secondPolyId.isEmpty, let s = viewModel.allAvailablePolygons().last { secondPolyId = s.id }
            }
        }
    }

    private func splitSelected(vertical: Bool) {
        guard let feat = viewModel.allAvailablePolygons().first(where: { $0.id == selectedId }) ?? viewModel.allAvailablePolygons().first else {
            statusMsg = "Pilih atau impor fitur bertipe Poligon untuk dibelah."
            return
        }
        let (a, b) = CadMiningGeometryEngine.splitPolygon(feat.coordinates, verticalCut: vertical)
        if a.count >= 3 { viewModel.addDigitizedFeatureDirect(title: "\(feat.title) - A", type: .polygon, coords: a, colorHex: "#38BDF8") }
        if b.count >= 3 { viewModel.addDigitizedFeatureDirect(title: "\(feat.title) - B", type: .polygon, coords: b, colorHex: "#22C55E") }
        statusMsg = "Poligon '\(feat.title)' berhasil dibelah menjadi 2 blok (A & B)!"
    }
}

// MARK: - 7. Survey Controller Importer (.GSI/.SDR/.CSV) + Site Localization (Helmert & TM-3°) Sheet

struct SurveyControllerAndSiteLocSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var tab: Int // 0 = Survey Controller, 1 = Site Localization, 2 = TM-3° DGN95
    @State private var showFileImporter = false

    init(viewModel: MapViewModel, isDark: Bool, initialTab: Int = 0) {
        self.viewModel = viewModel
        self.isDark = isDark
        _tab = State(initialValue: initialTab)
    }
    @State private var autoLinework = true
    @State private var statusMsg: String? = nil

    // Helmert Site Localization
    @State private var pairs: [ControlPointPair] = [
        ControlPointPair(label: "BM-01", localX: 1000, localY: 2000, localZ: 100, utmE: 421500, utmN: 9723400, utmZ: 102.5),
        ControlPointPair(label: "BM-02", localX: 1500, localY: 2000, localZ: 105, utmE: 422000, utmN: 9723400, utmZ: 107.5)
    ]
    @State private var solvedParams: Helmert2DParams? = nil
    @State private var testLocalX = "1250"
    @State private var testLocalY = "2150"
    @State private var testLocalZ = "102"
    @State private var convertedLocalSummary: String? = nil

    // TM-3° DGN95 Converter (Complete 18 Indonesia Zones 46.1 – 54.2)
    @State private var tm3ZoneIndex = 8
    @State private var tm3EText = "215000"
    @State private var tm3NText = "1220000"
    @State private var tm3Output: String? = nil
    private let tm3Zones: [(String, Double)] = [
        ("46.1 (91.5°E)", 91.5), ("46.2 (94.5°E)", 94.5),
        ("47.1 (97.5°E)", 97.5), ("47.2 (100.5°E)", 100.5),
        ("48.1 (103.5°E)", 103.5), ("48.2 (106.5°E)", 106.5),
        ("49.1 (109.5°E)", 109.5), ("49.2 (112.5°E)", 112.5),
        ("50.1 (115.5°E)", 115.5), ("50.2 (118.5°E)", 118.5),
        ("51.1 (121.5°E)", 121.5), ("51.2 (124.5°E)", 124.5),
        ("52.1 (127.5°E)", 127.5), ("52.2 (130.5°E)", 130.5),
        ("53.1 (133.5°E)", 133.5), ("53.2 (136.5°E)", 136.5),
        ("54.1 (139.5°E)", 139.5), ("54.2 (142.5°E)", 142.5)
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Picker("Mode", selection: $tab) {
                    Text("Alat Survey").tag(0)
                    Text("Local ↔ UTM").tag(1)
                    Text("TM-3° DGN95").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                if tab == 0 {
                    Form {
                        Section("Format Leica (.GSI), Sokkia (.SDR), Trimble/Stonex (.CSV/.DAT)") {
                            Toggle("Auto-Linework (CREST, TOE, ROAD, DRAIN)", isOn: $autoLinework)
                            Button {
                                showFileImporter = true
                            } label: {
                                Label("Impor File Controller Survey", systemImage: "doc.badge.plus")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(hex: 0x2563EB))
                        }
                        if let msg = statusMsg {
                            Section("Status") { Text(msg).font(.caption).foregroundColor(Color(hex: 0x059669)) }
                        }
                    }
                } else if tab == 1 {
                    Form {
                        Section("Titik Kontrol Benchmark (Local Grid ↔ UTM)") {
                            ForEach($pairs) { $p in
                                VStack(alignment: .leading, spacing: 4) {
                                    TextField("Nama BM", text: $p.label).font(.caption.weight(.bold))
                                    HStack {
                                        Text("Lokal:").font(.caption2)
                                        TextField("X", value: $p.localX, format: .number).textFieldStyle(.roundedBorder)
                                        TextField("Y", value: $p.localY, format: .number).textFieldStyle(.roundedBorder)
                                    }
                                    HStack {
                                        Text("UTM:").font(.caption2)
                                        TextField("E", value: $p.utmE, format: .number).textFieldStyle(.roundedBorder)
                                        TextField("N", value: $p.utmN, format: .number).textFieldStyle(.roundedBorder)
                                    }
                                }
                            }
                            Button("+ Tambah Titik BM") {
                                pairs.append(ControlPointPair(label: "BM-0\(pairs.count + 1)", localX: 1200, localY: 2400, localZ: 100, utmE: 421700, utmN: 9723800, utmZ: 102))
                            }
                            Button("Hitung Kalibrasi Helmert 2D/3D") {
                                solvedParams = SiteLocalizationEngine.solveHelmert(pairs: pairs)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        if let hp = solvedParams {
                            Section("Parameter Kalibrasi Site Localization") {
                                Text(String(format: "Shift ΔE: %+.3f m | ΔN: %+.3f m | ΔZ: %+.3f m", hp.shiftE, hp.shiftN, hp.shiftZ)).font(.caption.monospaced())
                                Text(String(format: "Rotasi: %+.5f° | Skala: %.7f | RMS: %.3f m", hp.rotationDeg, hp.scale, hp.rmsMeters)).font(.caption.monospaced()).foregroundColor(hp.rmsMeters < 0.15 ? .green : .orange)
                            }
                            Section("Uji Konversi Titik Lokal → Peta (UTM)") {
                                HStack {
                                    TextField("Local X", text: $testLocalX).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                                    TextField("Local Y", text: $testLocalY).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                                    TextField("Local Z", text: $testLocalZ).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                                }
                                Button("Konversi & Fokus Peta") {
                                    let lx = parseDec(testLocalX, 1250), ly = parseDec(testLocalY, 2150), lz = parseDec(testLocalZ, 102)
                                    let (ue, un, uz) = SiteLocalizationEngine.transformLocalToUtm(x: lx, y: ly, z: lz, params: hp)
                                    let z = viewModel.effectiveUtmZone(for: nil)
                                    let geo = ProjectionMath.utmToWgs84(easting: ue, northing: un, zone: z.zone ?? 51, isSouthern: z.isSouthern ?? true)
                                    let geoAlt = GeoPoint(latitude: geo.latitude, longitude: geo.longitude, altitude: uz)
                                    convertedLocalSummary = String(format: "UTM %@: E %.2f  N %.2f  RL %.2f", z.shortCode, ue, un, uz)
                                    viewModel.jumpToGeo(geoAlt)
                                }
                                .buttonStyle(.borderedProminent)
                                if let cs = convertedLocalSummary {
                                    Text(cs).font(.caption.monospaced()).foregroundColor(Color(hex: 0x059669))
                                }
                            }
                        }
                    }
                } else {
                    Form {
                        Section("Konversi TM-3° BPN / DGN95 → WGS84 UTM") {
                            Picker("Zona TM-3° Indonesia", selection: $tm3ZoneIndex) {
                                ForEach(0..<tm3Zones.count, id: \.self) { idx in
                                    Text("Zona \(tm3Zones[idx].0)").tag(idx)
                                }
                            }
                            HStack { Text("Easting TM-3° (m)"); Spacer(); TextField("215000", text: $tm3EText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 130) }
                            HStack { Text("Northing TM-3° (m)"); Spacer(); TextField("1220000", text: $tm3NText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 130) }
                            Button("Konversi & Fokus Peta") {
                                let e = parseDec(tm3EText, 200_000)
                                let n = parseDec(tm3NText, 1_500_000)
                                let geo = SiteLocalizationEngine.tm3ToWgs84(easting: e, northing: n, centralMeridianDeg: tm3Zones[tm3ZoneIndex].1)
                                let utmStr = GeoMath.formatCoordinate(geo, format: .utm, utmZonePref: viewModel.selectedUtmZone)
                                tm3Output = "WGS84: \(String(format: "%.6f, %.6f", geo.latitude, geo.longitude))\n\(utmStr)"
                                viewModel.jumpToGeo(geo)
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        if let out = tm3Output {
                            Section("Hasil Konversi") { Text(out).font(.caption.monospaced()) }
                        }
                    }
                }
            }
            .navigationTitle("Survey Controller & Site Loc")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tutup") { dismiss() } } }
            .fileImporter(isPresented: $showFileImporter, allowedContentTypes: [.data, .plainText, .commaSeparatedText]) { res in
                if case .success(let url) = res {
                    let accessed = url.startAccessingSecurityScopedResource()
                    defer { if accessed { url.stopAccessingSecurityScopedResource() } }
                    do {
                        let pts = try SurveyControllerCodec.parseControllerFile(at: url)
                        let doc = SurveyControllerCodec.buildAutoLineworkDocument(
                            name: url.deletingPathExtension().lastPathComponent,
                            points: pts,
                            utmZone: viewModel.effectiveUtmZone(for: nil),
                            autoConnectLinework: autoLinework
                        )
                        viewModel.saveGeneratedLayerToActiveMap(doc, title: doc.name)
                        statusMsg = "Berhasil impor \(pts.count) titik survey + Auto-Linework ke peta!"
                    } catch {
                        statusMsg = "Gagal membaca file survey: \(error.localizedDescription)"
                    }
                }
            }
        }
    }
}
