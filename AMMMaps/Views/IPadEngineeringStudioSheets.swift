import SwiftUI
import UIKit

// MARK: - 1. Cross-Section (Penampang Melintang) Sheet (iPad Pro)

struct CrossSectionSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var sectionLengthM: Double = 250
    @State private var orientation: Int = 0 // 0 = Garis Ukur Aktif, 1 = Barat-Timur (E-W), 2 = Selatan-Utara (S-N)
    @State private var result: CrossSectionResult? = nil
    @State private var isComputing = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    // Controls
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Sumber Garis Potong Penampang", systemImage: "scissors")
                            .font(.subheadline.weight(.bold))

                        Picker("Orientasi", selection: $orientation) {
                            Text("Barat ↔ Timur").tag(1)
                            Text("Selatan ↔ Utara").tag(2)
                            Text("Garis Ukur/Digitasi").tag(0)
                        }
                        .pickerStyle(.segmented)

                        if orientation != 0 {
                            HStack {
                                Text("Panjang Penampang: \(Int(sectionLengthM)) m")
                                    .font(.caption.weight(.semibold))
                                Spacer()
                                ForEach([100.0, 250.0, 500.0, 1000.0], id: \.self) { v in
                                    Button("\(Int(v))m") { sectionLengthM = v }
                                        .buttonStyle(.bordered)
                                        .tint(sectionLengthM == v ? AMMTheme.fabPrimary(isDark: isDark) : .secondary)
                                }
                            }
                        }

                        Button {
                            runCrossSection()
                        } label: {
                            Label(isComputing ? "Memotong Permukaan & Blok..." : "Hitung Penampang Melintang", systemImage: "waveform.path.ecg")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(AMMTheme.fabPrimary(isDark: isDark))
                        .disabled(isComputing)
                    }
                    .padding(14)
                    .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.65))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    if let res = result {
                        // Cross-Section Interactive Profile Chart
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(String(format: "Panjang %.1f m • Azimuth %.0f°", res.totalLengthMeters, res.azimuthDeg))
                                    .font(.caption.monospaced().weight(.bold))
                                    .foregroundColor(Color(hex: 0x38BDF8))
                                Spacer()
                                Text(String(format: "RL %.1f – %.1f m", res.minRL, res.maxRL))
                                    .font(.caption.monospaced())
                                    .foregroundColor(Color(hex: 0x94A3B8))
                            }

                            if res.curves.isEmpty && res.blockCells.isEmpty {
                                Text("Tidak ada GeoTIFF DEM, permukaan .00t/.dtm, atau block model .bmf/.mdl yang berpotongan dengan garis ini. Pastikan lokasi crosshair berada di atas area data tambang.")
                                    .font(.caption)
                                    .foregroundColor(Color(hex: 0xFDE68A))
                                    .padding(.vertical, 20)
                            } else {
                                Canvas { ctx, size in
                                    let padL: CGFloat = 44
                                    let padR: CGFloat = 14
                                    let padT: CGFloat = 14
                                    let padB: CGFloat = 24
                                    let plotW = max(10, size.width - padL - padR)
                                    let plotH = max(10, size.height - padT - padB)
                                    let rlSpan = max(1.0, res.maxRL - res.minRL)

                                    func sx(_ ch: Double) -> CGFloat {
                                        padL + CGFloat(ch / max(1.0, res.totalLengthMeters)) * plotW
                                    }
                                    func sy(_ rl: Double) -> CGFloat {
                                        padT + (1.0 - CGFloat((rl - res.minRL) / rlSpan)) * plotH
                                    }

                                    // Grid lines + RL labels
                                    for i in 0...4 {
                                        let frac = Double(i) / 4.0
                                        let rlVal = res.minRL + frac * rlSpan
                                        let y = sy(rlVal)
                                        var gl = Path()
                                        gl.move(to: CGPoint(x: padL, y: y))
                                        gl.addLine(to: CGPoint(x: padL + plotW, y: y))
                                        ctx.stroke(gl, with: .color(Color.white.opacity(0.14)), lineWidth: 1)
                                        ctx.draw(
                                            Text(String(format: "%.0fm", rlVal)).font(.system(size: 9, design: .monospaced)).foregroundColor(Color(hex: 0x94A3B8)),
                                            at: CGPoint(x: 20, y: y)
                                        )
                                    }

                                    // Draw intersected Block Model cells first
                                    for cell in res.blockCells {
                                        let x0 = sx(cell.chainageStart)
                                        let x1 = sx(cell.chainageEnd)
                                        let yTop = sy(cell.rlTop)
                                        let yBot = sy(cell.rlBottom)
                                        let rect = CGRect(x: x0, y: yTop, width: max(2, x1 - x0), height: max(2, yBot - yTop))
                                        ctx.fill(Path(rect), with: .color(Color(hex: cell.colorHex, alpha: 0.72)))
                                    }

                                    // Draw Terrain & Wireframe surface curves
                                    for curve in res.curves where curve.samples.count >= 2 {
                                        var p = Path()
                                        for (i, s) in curve.samples.enumerated() {
                                            let pt = CGPoint(x: sx(s.chainage), y: sy(s.rl))
                                            if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                                        }
                                        ctx.stroke(p, with: .color(Color(hex: curve.colorHex)), lineWidth: 2.8)
                                    }
                                }
                                .frame(height: 240)

                                // Legend
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(res.curves) { c in
                                        HStack(spacing: 6) {
                                            Capsule().fill(Color(hex: c.colorHex)).frame(width: 18, height: 4)
                                            Text(c.name).font(.caption2.weight(.semibold)).foregroundColor(.white)
                                        }
                                    }
                                    if !res.blockCells.isEmpty {
                                        Text("Block Model (\(res.blockVarName ?? "Grade")): \(res.blockCells.count) sel terpotong")
                                            .font(.caption2)
                                            .foregroundColor(Color(hex: 0xFDE68A))
                                    }
                                }
                            }
                        }
                        .padding(14)
                        .background(Color(hex: 0x0B111A))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                    }
                }
                .padding(16)
            }
            .navigationTitle("Cross-Section (Penampang Melintang)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
            .onAppear {
                if viewModel.currentSectionLineEndpoints() != nil {
                    orientation = 0
                } else {
                    orientation = 1
                }
                runCrossSection()
            }
        }
    }

    private func runCrossSection() {
        isComputing = true
        let zone = viewModel.effectiveUtmZone(for: viewModel.currentCrosshairOrCenterGeo())
        let activeMap = viewModel.activeMap
        let endpoints: (GeoPoint, GeoPoint)
        if orientation == 0, let custom = viewModel.currentSectionLineEndpoints() {
            endpoints = custom
        } else {
            let center = viewModel.currentCrosshairOrCenterGeo()
            let u = ProjectionMath.wgs84ToUtm(latDeg: center.latitude, lonDeg: center.longitude, forcedZone: zone.zone, forcedSouthern: zone.isSouthern)
            let half = sectionLengthM * 0.5
            let a = orientation == 1
                ? ProjectionMath.utmToWgs84(easting: u.easting - half, northing: u.northing, zone: u.zone, isSouthern: u.isSouthern)
                : ProjectionMath.utmToWgs84(easting: u.easting, northing: u.northing - half, zone: u.zone, isSouthern: u.isSouthern)
            let b = orientation == 1
                ? ProjectionMath.utmToWgs84(easting: u.easting + half, northing: u.northing, zone: u.zone, isSouthern: u.isSouthern)
                : ProjectionMath.utmToWgs84(easting: u.easting, northing: u.northing + half, zone: u.zone, isSouthern: u.isSouthern)
            endpoints = (a, b)
        }
        let models = viewModel.loadedMining3DModelsForActiveMap()
        Task.detached(priority: .userInitiated) {
            let computed = CrossSectionAnalyzer.generateSection(
                startGeo: endpoints.0,
                endGeo: endpoints.1,
                utmZone: zone,
                activeMap: activeMap,
                loadedModels: models
            )
            await MainActor.run {
                self.result = computed
                self.isComputing = false
            }
        }
    }
}

// MARK: - 2. Cut & Fill Volume Calculator Sheet (iPad Pro)

struct CutFillVolumeSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var baseIdx: Int = 0
    @State private var compareIdx: Int = 1
    @State private var gridSpacing: Double = 5.0
    @State private var result: CutFillResult? = nil
    @State private var isComputing = false

    private var meshes: [(name: String, mesh: Mining3DMesh)] {
        viewModel.loadedMining3DModelsForActiveMap().compactMap { item in
            if case .mesh(_, _, let m) = item.model, !m.triangles.isEmpty {
                return (item.name, m)
            }
            return nil
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    if meshes.count < 2 {
                        VStack(spacing: 10) {
                            Image(systemName: "cube.transparent")
                                .font(.system(size: 40))
                                .foregroundColor(Color(hex: 0xD97706))
                            Text("Dibutuhkan Minimal 2 Permukaan 3D")
                                .font(.headline.weight(.bold))
                            Text("Muat minimal 2 file permukaan tambang (.00t Vulcan atau .dtm Surpac) terlebih dahulu—misalnya Progress Bulan Lalu vs Bulan Ini atau Design Pit vs Actual—untuk menghitung Volume Cut & Fill.")
                                .font(.subheadline)
                                .foregroundColor(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .padding(24)
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            Picker("Permukaan Dasar (Original / Design)", selection: $baseIdx) {
                                ForEach(meshes.indices, id: \.self) { i in
                                    Text(meshes[i].name).tag(i)
                                }
                            }
                            Picker("Permukaan Pembanding (Actual / Progress)", selection: $compareIdx) {
                                ForEach(meshes.indices, id: \.self) { i in
                                    Text(meshes[i].name).tag(i)
                                }
                            }
                            HStack {
                                Text("Resolusi Grid:").font(.caption.weight(.semibold))
                                Spacer()
                                ForEach([2.0, 5.0, 10.0], id: \.self) { g in
                                    Button("\(Int(g))m") { gridSpacing = g }
                                        .buttonStyle(.bordered)
                                        .tint(gridSpacing == g ? AMMTheme.fabPrimary(isDark: isDark) : .secondary)
                                }
                            }

                            Button {
                                runCutFill()
                            } label: {
                                Label(isComputing ? "Menghitung Volume Cut & Fill..." : "Hitung Volume Cut & Fill", systemImage: "scalemass.fill")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 11)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(hex: 0xD97706))
                            .disabled(isComputing || baseIdx == compareIdx)
                        }
                        .padding(14)
                        .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.65))
                        .clipShape(RoundedRectangle(cornerRadius: 14))

                        if let res = result {
                            VStack(spacing: 12) {
                                HStack(spacing: 10) {
                                    volCard("VOLUME CUT (Galian)", formatVol(res.cutVolumeM3), Color(hex: 0xEF4444))
                                    volCard("VOLUME FILL (Timbunan)", formatVol(res.fillVolumeM3), Color(hex: 0x38BDF8))
                                }
                                HStack(spacing: 10) {
                                    volCard("NET VOLUME", formatVol(res.netVolumeM3), Color(hex: 0x4ADE80))
                                    volCard("LUAS AREA OVERLAP", String(format: "%.2f Ha", res.affectedAreaHa), Color(hex: 0xFBBF24))
                                }
                                Text(String(format: "Maks Cut: %.2f m • Maks Fill: %.2f m • Grid: %.1f m (%d sel)",
                                            res.maxCutDepthM, res.maxFillHeightM, res.gridSpacingMeters, res.sampledCellCount))
                                    .font(.caption.monospaced())
                                    .foregroundColor(.secondary)

                                if let img = res.heatmapImage {
                                    VStack(alignment: .leading, spacing: 6) {
                                        Text("Peta Selisih Elevasi (Merah = Cut / Galian, Biru = Fill / Timbunan)")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundColor(.secondary)
                                        Image(uiImage: img)
                                            .resizable()
                                            .interpolation(.none)
                                            .aspectRatio(contentMode: .fit)
                                            .frame(maxHeight: 220)
                                            .clipShape(RoundedRectangle(cornerRadius: 10))
                                    }
                                }

                                HStack(spacing: 10) {
                                    Button {
                                        exportEomPdf(res: res, baseName: meshes[min(baseIdx, meshes.count - 1)].name, compareName: meshes[min(compareIdx, meshes.count - 1)].name)
                                    } label: {
                                        Label("Berita Acara EOM (PDF)", systemImage: "doc.richtext.fill")
                                            .font(.caption.weight(.bold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 9)
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(Color(hex: 0xEA580C))

                                    Button {
                                        exportEomCsv(res: res, baseName: meshes[min(baseIdx, meshes.count - 1)].name, compareName: meshes[min(compareIdx, meshes.count - 1)].name)
                                    } label: {
                                        Label("Ekspor CSV", systemImage: "tablecells")
                                            .font(.caption.weight(.bold))
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 9)
                                    }
                                    .buttonStyle(.bordered)
                                }
                            }
                            .padding(14)
                            .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.5))
                            .clipShape(RoundedRectangle(cornerRadius: 14))
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Kalkulator Volume Cut & Fill")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
            .onAppear {
                if meshes.count >= 2 {
                    baseIdx = 0
                    compareIdx = 1
                }
            }
        }
    }

    private func runCutFill() {
        let list = meshes
        guard baseIdx < list.count && compareIdx < list.count && baseIdx != compareIdx else { return }
        let mA = list[baseIdx].mesh
        let mB = list[compareIdx].mesh
        let step = gridSpacing
        isComputing = true
        Task.detached(priority: .userInitiated) {
            let computed = CutFillVolumeCalculator.compute(baseMesh: mA, compareMesh: mB, gridSpacingMeters: step)
            await MainActor.run {
                self.result = computed
                self.isComputing = false
            }
        }
    }

    private func exportEomPdf(res: CutFillResult, baseName: String, compareName: String) {
        let pageRect = CGRect(x: 0, y: 0, width: 595, height: 842)
        let renderer = UIGraphicsPDFRenderer(bounds: pageRect)
        let df = DateFormatter(); df.dateFormat = "dd MMM yyyy HH:mm"
        let nowStr = df.string(from: Date())
        let data = renderer.pdfData { ctx in
            ctx.beginPage()
            let titleAttr: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 16), .foregroundColor: UIColor.black]
            let subAttr: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 11), .foregroundColor: UIColor.darkGray]
            let boldAttr: [NSAttributedString.Key: Any] = [.font: UIFont.boldSystemFont(ofSize: 12), .foregroundColor: UIColor.black]

            "BERITA ACARA PERHITUNGAN VOLUME EOM (CUT & FILL)".draw(at: CGPoint(x: 40, y: 40), withAttributes: titleAttr)
            "PT Antareja Mahada Makmur (PT AMM) • AMM Maps iPad v7.0".draw(at: CGPoint(x: 40, y: 64), withAttributes: subAttr)
            "Tanggal Cetak: \(nowStr)".draw(at: CGPoint(x: 40, y: 82), withAttributes: subAttr)
            "Surface Awal (Before): \(baseName)".draw(at: CGPoint(x: 40, y: 108), withAttributes: boldAttr)
            "Surface Akhir (After): \(compareName)".draw(at: CGPoint(x: 40, y: 126), withAttributes: boldAttr)

            let rows = [
                String(format: "Volume Cut (Galian)   : %.2f BCM", res.cutVolumeM3),
                String(format: "Volume Fill (Timbunan): %.2f BCM", res.fillVolumeM3),
                String(format: "Net Volume            : %.2f BCM", res.netVolumeM3),
                String(format: "Luas Area Overlap     : %.3f Ha", res.affectedAreaHa),
                String(format: "Maks Cut / Maks Fill  : %.2f m / %.2f m", res.maxCutDepthM, res.maxFillHeightM),
                String(format: "Grid Resolusi         : %.1f m (%d sel)", res.gridSpacingMeters, res.sampledCellCount)
            ]
            var y: CGFloat = 160
            for r in rows {
                r.draw(at: CGPoint(x: 44, y: y), withAttributes: boldAttr)
                y += 22
            }
            if let img = res.heatmapImage {
                img.draw(in: CGRect(x: 44, y: y + 12, width: 500, height: 260))
                y += 288
            }
            "Disiapkan Oleh (Surveyor)             Diperiksa Oleh (Mine Plan)            Disetujui Oleh (PJO / PM)".draw(at: CGPoint(x: 44, y: max(y + 40, 680)), withAttributes: subAttr)
            "( ____________________ )             ( ____________________ )            ( ____________________ )".draw(at: CGPoint(x: 44, y: max(y + 100, 740)), withAttributes: subAttr)
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Berita_Acara_EOM_\(Int(Date().timeIntervalSince1970)).pdf")
        if (try? data.write(to: url)) != nil {
            viewModel.pendingExport = PendingExportPayload(url: url, destination: .otherPlatforms)
        }
    }

    private func exportEomCsv(res: CutFillResult, baseName: String, compareName: String) {
        let csv = "\u{FEFF}Parameter,Nilai,Satuan\nSurface_Before,\"\(baseName)\",-\nSurface_After,\"\(compareName)\",-\nVolume_Cut,\(String(format: "%.2f", res.cutVolumeM3)),BCM\nVolume_Fill,\(String(format: "%.2f", res.fillVolumeM3)),BCM\nNet_Volume,\(String(format: "%.2f", res.netVolumeM3)),BCM\nArea_Overlap,\(String(format: "%.4f", res.affectedAreaHa)),Ha\nMax_Cut_Depth,\(String(format: "%.2f", res.maxCutDepthM)),m\nMax_Fill_Height,\(String(format: "%.2f", res.maxFillHeightM)),m\nGrid_Spacing,\(String(format: "%.2f", res.gridSpacingMeters)),m\n"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Volume_EOM_\(Int(Date().timeIntervalSince1970)).csv")
        if (try? csv.write(to: url, atomically: true, encoding: .utf8)) != nil {
            viewModel.pendingExport = PendingExportPayload(url: url, destination: .otherPlatforms)
        }
    }

    private func volCard(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption2.weight(.bold)).foregroundColor(.secondary)
            Text(value).font(.headline.monospaced().weight(.heavy)).foregroundColor(color)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 12)
        .background(Color(hex: 0x0F172A))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func formatVol(_ v: Double) -> String {
        if abs(v) >= 1_000_000 { return String(format: "%.2f Jt m³", v / 1_000_000.0) }
        return String(format: "%.1f m³", v)
    }
}

// MARK: - 3. 3D Drillhole Importer Sheet (Collar + Survey + Assay CSV, iPad Pro)

struct DrillholeImportSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var collarURL: URL? = nil
    @State private var surveyURL: URL? = nil
    @State private var assayURL: URL? = nil
    @State private var gradeColHint: String = "Ni"
    @State private var pickingSlot: Int? = nil // 1=collar, 2=survey, 3=assay

    var body: some View {
        NavigationStack {
            Form {
                Section("1. File Wajib: Collar CSV (HOLEID, X, Y, Z, MAXDEPTH)") {
                    Button {
                        pickingSlot = 1
                    } label: {
                        HStack {
                            Label(collarURL?.lastPathComponent ?? "Pilih collar.csv...", systemImage: "doc.text.fill")
                            Spacer()
                            if collarURL != nil {
                                Image(systemName: "checkmark.circle.fill").foregroundColor(Color(hex: 0x10B981))
                            }
                        }
                    }
                }

                Section("2. File Opsional: Survey & Assay CSV") {
                    Button {
                        pickingSlot = 2
                    } label: {
                        HStack {
                            Label(surveyURL?.lastPathComponent ?? "Pilih survey.csv (opsional, default -90°)...", systemImage: "arrow.down.right.circle")
                            Spacer()
                            if surveyURL != nil {
                                Image(systemName: "checkmark.circle.fill").foregroundColor(Color(hex: 0x10B981))
                            }
                        }
                    }

                    Button {
                        pickingSlot = 3
                    } label: {
                        HStack {
                            Label(assayURL?.lastPathComponent ?? "Pilih assay.csv (opsional, pewarnaan kadar)...", systemImage: "chart.bar.fill")
                            Spacer()
                            if assayURL != nil {
                                Image(systemName: "checkmark.circle.fill").foregroundColor(Color(hex: 0x10B981))
                            }
                        }
                    }

                    TextField("Kolom Kadar (mis. Ni, Fe, Au, CV)", text: $gradeColHint)
                }

                Section {
                    Button {
                        guard let cURL = collarURL else { return }
                        dismiss()
                        viewModel.importDrillholeDataset(
                            collarURL: cURL,
                            surveyURL: surveyURL,
                            assayURL: assayURL,
                            gradeHint: gradeColHint
                        )
                    } label: {
                        Label("Impor & Tampilkan Drillhole 3D", systemImage: "cube.fill")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0x0284C7))
                    .disabled(collarURL == nil)
                }
            }
            .navigationTitle("3D Drillhole Viewer (CSV)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }
                }
            }
            .sheet(isPresented: Binding(
                get: { pickingSlot != nil },
                set: { if !$0 { pickingSlot = nil } }
            )) {
                DocumentFilePicker(mode: .anyGisFile) { url in
                    switch pickingSlot {
                    case 1: collarURL = url
                    case 2: surveyURL = url
                    case 3: assayURL = url
                    default: break
                    }
                    pickingSlot = nil
                }
            }
        }
    }
}

// MARK: - 4. QGIS-Style Print-Ready PDF Map Report Composer Sheet (iPad Pro)

struct PrintReportComposerSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var options = PrintReportOptions()

    var body: some View {
        NavigationStack {
            Form {
                Section("Informasi Kop Laporan PT AMM") {
                    TextField("Judul Peta / Laporan", text: $options.reportTitle)
                    TextField("Nama Pit / Area Kerja", text: $options.pitAreaName)
                    TextField("Nama Surveyor / Geologist", text: $options.surveyorName)
                }

                Section("Tata Letak Halaman A4") {
                    Picker("Orientasi", selection: $options.isLandscape) {
                        Text("A4 Landscape").tag(true)
                        Text("A4 Portrait").tag(false)
                    }
                    .pickerStyle(.segmented)

                    Toggle("Sertakan Tabel Ringkasan Titik & Assay (Hal. 2)", isOn: $options.includePlacemarkTable)
                }

                Section {
                    Button {
                        dismiss()
                        viewModel.generatePrintPdfReport(options: options)
                    } label: {
                        Label("Buat & Bagikan Laporan PDF Siap Cetak", systemImage: "printer.fill")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(AMMTheme.fabPrimary(isDark: isDark))
                }
            }
            .navigationTitle("Layout Composer Laporan PDF")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }
                }
            }
        }
    }
}
