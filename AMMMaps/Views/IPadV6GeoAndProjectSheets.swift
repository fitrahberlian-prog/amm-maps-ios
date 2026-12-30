import SwiftUI
import UIKit
import UniformTypeIdentifiers

fileprivate func parseGeoDec(_ s: String, _ fallback: Double) -> Double {
    Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) ?? fallback
}

fileprivate enum V6FieldLogStorage {
    private static var dir: URL {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first!
        let d = docs.appendingPathComponent("AMMMaps/v6_field_logs", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }

    static func load<T: Decodable>(_ file: String, as type: T.Type) -> T? {
        let u = dir.appendingPathComponent(file)
        guard let d = try? Data(contentsOf: u) else { return nil }
        return try? JSONDecoder().decode(type, from: d)
    }

    static func save<T: Encodable>(_ value: T, to file: String) {
        let u = dir.appendingPathComponent(file)
        if let d = try? JSONEncoder().encode(value) {
            try? d.write(to: u)
        }
    }
}

// MARK: - 1. Ore Block Grade Summary & Block Model Bench Slicer Sheet (Features 4 & 17)

struct OreBlockAndBlockModelSlicerSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var tab: Int // 0 = Ore Block Summary, 1 = Block Model RL Slicer
    @State private var selectedPolyId = ""

    init(viewModel: MapViewModel, isDark: Bool, initialTab: Int = 0) {
        self.viewModel = viewModel
        self.isDark = isDark
        _tab = State(initialValue: initialTab)
    }
    @State private var thicknessText = "3.5"
    @State private var sgText = "1.75"
    @State private var blockReport: OreBlockGradeReport? = nil

    // Block Model Slicer
    @State private var sliceRL: Double = 100
    @State private var sliceToleranceM: Double = 3.0
    @State private var cutoffGrade: Double = 1.5
    @State private var selectedVarName: String = ""
    @State private var sliceSummary: String? = nil

    private var polygons: [DigitizedFeature] {
        viewModel.allAvailablePolygons()
    }

    private var firstBlockModel: Mining3DBlockModel? {
        for (_, m) in viewModel.loadedMining3DModelsForActiveMap() {
            if case .blockModel(_, _, let bm) = m { return bm }
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Picker("Mode", selection: $tab) {
                    Text("Rekap Grade Blok").tag(0)
                    Text("Block Model Slicer").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                if tab == 0 {
                    Form {
                        Section("Pilih Poligon Blok Ore (Digitasi / Layer DXF / SHP / KMZ)") {
                            if polygons.isEmpty {
                                Text("Digitasi atau impor poligon blok ore pada peta terlebih dahulu.").font(.caption).foregroundColor(.secondary)
                            } else {
                                Picker("Poligon Blok", selection: $selectedPolyId) {
                                    ForEach(polygons) { p in Text(p.title).tag(p.id) }
                                }
                            }
                            HStack { Text("Tebal Ore (m)"); Spacer(); TextField("3.5", text: $thicknessText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) }
                            HStack { Text("SG (t/m³)"); Spacer(); TextField("1.75", text: $sgText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) }
                            Button("Hitung Rekap Grade & Tonase Blok") {
                                guard let poly = polygons.first(where: { $0.id == selectedPolyId }) ?? polygons.first else { return }
                                blockReport = OreBlockSummaryEngine.analyzeBlock(
                                    feature: poly,
                                    placemarks: viewModel.placemarks,
                                    thicknessM: parseGeoDec(thicknessText, 3.5),
                                    sg: parseGeoDec(sgText, 1.75)
                                )
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(hex: 0xD97706))
                            .disabled(polygons.isEmpty)
                        }

                        if let r = blockReport {
                            Section("Hasil Analisis Blok '\(r.blockTitle)'") {
                                Text(String(format: "Luas: %.1f m² (%.3f Ha) • Sampel di Dalam: %d titik", r.areaM2, r.areaM2 / 10_000.0, r.sampleCount))
                                    .font(.caption.weight(.bold))
                                if let mean = r.meanAssay, let mn = r.minAssay, let mx = r.maxAssay {
                                    Text(String(format: "Assay Rata-rata: %.2f%% (Min %.2f%% • Max %.2f%%)", mean, mn, mx))
                                        .font(.subheadline.monospaced().weight(.heavy)).foregroundColor(Color(hex: 0x059669))
                                } else {
                                    Text("Belum ada nilai angka Assay pada titik di dalam blok.").font(.caption).foregroundColor(.secondary)
                                }
                                Text("SAP 1: \(r.sap1Count) • SAP 2: \(r.sap2Count) • SAP 3: \(r.sap3Count) • Low Grade: \(r.lowGradeCount)")
                                    .font(.caption.monospaced())
                                Text(String(format: "Estimasi Volume: %.1f BCM • Tonase: %.1f MT", r.volumeBcm, r.tonnageMt))
                                    .font(.caption.weight(.bold)).foregroundColor(Color(hex: 0x0284C7))
                            }
                        }
                    }
                } else {
                    Form {
                        if let bm = firstBlockModel {
                            Section("Block Model: \(bm.title) (\(bm.totalBlockCount) blok)") {
                                if !bm.variables.isEmpty {
                                    Picker("Variabel Kadar", selection: $selectedVarName) {
                                        ForEach(bm.variables) { v in
                                            Text(v.name).tag(v.name)
                                        }
                                    }
                                }
                                VStack(alignment: .leading) {
                                    Text(String(format: "Irisan Elevasi Bench RL: %.1f m (±%.1f m)", sliceRL, sliceToleranceM))
                                        .font(.caption.weight(.bold))
                                    Slider(value: $sliceRL, in: bm.minBound.z...max(bm.minBound.z + 1, bm.maxBound.z))
                                }
                                VStack(alignment: .leading) {
                                    Text(String(format: "Toleransi Tebal Irisan: ±%.1f m", sliceToleranceM))
                                        .font(.caption)
                                    Slider(value: $sliceToleranceM, in: 0.5...20.0, step: 0.5)
                                }
                                VStack(alignment: .leading) {
                                    Text(String(format: "Cutoff Grade Minimum: ≥ %.2f", cutoffGrade))
                                        .font(.caption.weight(.bold))
                                    Slider(value: $cutoffGrade, in: 0.0...5.0, step: 0.05)
                                }
                                Button("Hitung Irisan Bench & Cutoff Grade") {
                                    computeSlice(bm: bm, plotToMap: false)
                                }
                                .buttonStyle(.borderedProminent)
                                .tint(Color(hex: 0x9333EA))

                                Button("Tampilkan Blok Ore Irisan ke Peta 2D") {
                                    computeSlice(bm: bm, plotToMap: true)
                                }
                                .buttonStyle(.bordered)
                            }
                            if let s = sliceSummary {
                                Section("Hasil Irisan Bench Plan") { Text(s).font(.caption.monospaced()) }
                            }
                        } else {
                            Section {
                                Text("Belum ada file Block Model Vulcan (.bmf) atau Surpac (.mdl) yang dimuat pada peta aktif. Impor file .bmf / .mdl terlebih dahulu.")
                                    .font(.caption).foregroundColor(.secondary)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Ore Control & Block Slicer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tutup") { dismiss() } } }
            .onAppear {
                if selectedPolyId.isEmpty, let f = polygons.first { selectedPolyId = f.id }
                if let bm = firstBlockModel {
                    sliceRL = (bm.minBound.z + bm.maxBound.z) * 0.5
                    if selectedVarName.isEmpty { selectedVarName = bm.defaultVariableName }
                }
            }
        }
    }

    private func computeSlice(bm: Mining3DBlockModel, plotToMap: Bool) {
        let varObj = bm.variables.first(where: { $0.name == selectedVarName })
            ?? bm.variables.first(where: { $0.name == bm.defaultVariableName })
            ?? bm.variables.first
        let zn = bm.utmZone.zone ?? viewModel.effectiveUtmZone(for: nil).zone ?? 51
        let south = bm.utmZone.isSouthern ?? viewModel.effectiveUtmZone(for: nil).isSouthern ?? true
        var volSum = 0.0, gradeWeighted = 0.0, count = 0
        var feats: [KmlFeature] = []
        for (i, blk) in bm.blocks.enumerated() {
            guard abs(blk.cz - sliceRL) <= sliceToleranceM else { continue }
            let g = (varObj != nil && i < varObj!.numericValues.count) ? varObj!.numericValues[i] : 0
            if g.isFinite && g >= cutoffGrade {
                let v = blk.dx * blk.dy * blk.dz
                volSum += v
                gradeWeighted += v * g
                count += 1
                if plotToMap && feats.count < 350 {
                    let hx = blk.dx * 0.5, hy = blk.dy * 0.5
                    let ring = [
                        ProjectionMath.utmToWgs84(easting: blk.cx - hx, northing: blk.cy - hy, zone: zn, isSouthern: south),
                        ProjectionMath.utmToWgs84(easting: blk.cx + hx, northing: blk.cy - hy, zone: zn, isSouthern: south),
                        ProjectionMath.utmToWgs84(easting: blk.cx + hx, northing: blk.cy + hy, zone: zn, isSouthern: south),
                        ProjectionMath.utmToWgs84(easting: blk.cx - hx, northing: blk.cy + hy, zone: zn, isSouthern: south)
                    ]
                    let col: UInt32 = g >= cutoffGrade + 0.5 ? 0x88EF4444 : 0x88F59E0B
                    feats.append(KmlFeature(
                        name: String(format: "%.2f", g),
                        description: "RL \(Int(blk.cz))m • \(varObj?.name ?? "Grade"): \(String(format: "%.2f", g))",
                        folderPath: "Bench RL \(Int(sliceRL))",
                        style: KmlStyle(lineColorArgb: col | 0xFF000000, lineWidth: 1.0, polyColorArgb: col, polyFill: true, polyOutline: true, iconColorArgb: col | 0xFF000000),
                        attributes: ["RL": "\(Int(blk.cz))", "Grade": String(format: "%.2f", g)],
                        geometries: [.polygon(outer: ring + [ring[0]], inner: [])]
                    ))
                }
            }
        }
        let avgG = volSum > 0 ? gradeWeighted / volSum : 0
        let sg = parseGeoDec(sgText, 1.75)
        sliceSummary = String(format: "Bench RL %.1f m (Cutoff ≥ %.2f):\n• Blok memenuhi: %d blok\n• Volume Ore: %.1f BCM\n• Estimasi Tonase (SG %.2f): %.1f MT\n• Rata-rata Grade (%@): %.3f", sliceRL, cutoffGrade, count, volSum, sg, volSum * sg, varObj?.name ?? "Grade", avgG)
        if plotToMap && !feats.isEmpty {
            let doc = KmlDocument(name: "BM_Slice_RL\(Int(sliceRL))", features: feats)
            viewModel.saveGeneratedLayerToActiveMap(doc, title: "Block Slice RL \(Int(sliceRL))m")
        }
    }
}

// MARK: - 2. Digital Borehole Logger & Strip Log Sheet (Feature 18)

struct BoreholeLoggerAndStripLogSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var holeId = "DH-AMM-01"
    @State private var fromText = "0.0"
    @State private var toText = "4.0"
    @State private var lithology = "Limonite"
    @State private var rqdText = "75"
    @State private var recoveryText = "92"
    @State private var assayText = "1.35"
    @State private var notesText = ""
    @State private var intervals: [BoreholeLithologyInterval] = [
        BoreholeLithologyInterval(holeId: "DH-AMM-01", fromDepthM: 0, toDepthM: 2.5, lithology: "Topsoil / OB", rqdPct: 40, recoveryPct: 88, assayNiPct: 0.45, notes: "Lempung merah"),
        BoreholeLithologyInterval(holeId: "DH-AMM-01", fromDepthM: 2.5, toDepthM: 8.0, lithology: "Limonite", rqdPct: 60, recoveryPct: 94, assayNiPct: 1.28, notes: "Coklat kekuningan"),
        BoreholeLithologyInterval(holeId: "DH-AMM-01", fromDepthM: 8.0, toDepthM: 15.5, lithology: "Saprolite", rqdPct: 78, recoveryPct: 96, assayNiPct: 2.15, notes: "Garnierit kehijauan"),
        BoreholeLithologyInterval(holeId: "DH-AMM-01", fromDepthM: 15.5, toDepthM: 20.0, lithology: "Bedrock", rqdPct: 92, recoveryPct: 99, assayNiPct: 0.35, notes: "Peridotit segar")
    ]

    private let lithologies = ["Topsoil / OB", "Limonite", "Saprolite", "Bedrock", "Coal Seam", "Claystone"]

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                Form {
                    Section("Input Interval Log Bor") {
                        TextField("Hole ID", text: $holeId)
                        HStack {
                            TextField("From (m)", text: $fromText).keyboardType(.decimalPad)
                            Text("–")
                            TextField("To (m)", text: $toText).keyboardType(.decimalPad)
                        }
                        Picker("Litologi", selection: $lithology) {
                            ForEach(lithologies, id: \.self) { Text($0).tag($0) }
                        }
                        HStack {
                            Text("RQD %"); TextField("75", text: $rqdText).keyboardType(.decimalPad).frame(width: 55)
                            Text("Rec %"); TextField("92", text: $recoveryText).keyboardType(.decimalPad).frame(width: 55)
                            Text("Ni %"); TextField("1.35", text: $assayText).keyboardType(.decimalPad).frame(width: 55)
                        }
                        TextField("Catatan inti bor", text: $notesText)
                        Button("+ Tambah Interval") {
                            let f = parseGeoDec(fromText, 0)
                            let t = max(f + 0.5, parseGeoDec(toText, f + 2))
                            intervals.append(BoreholeLithologyInterval(
                                holeId: holeId, fromDepthM: f, toDepthM: t, lithology: lithology,
                                rqdPct: parseGeoDec(rqdText, 0), recoveryPct: parseGeoDec(recoveryText, 100),
                                assayNiPct: parseGeoDec(assayText, 0), notes: notesText
                            ))
                            V6FieldLogStorage.save(intervals, to: "boreholes.json")
                            fromText = String(format: "%.1f", t)
                            toText = String(format: "%.1f", t + 3.0)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0xEA580C))

                        if !intervals.isEmpty {
                            Button("Hapus Interval Terakhir", role: .destructive) {
                                intervals.removeLast()
                                V6FieldLogStorage.save(intervals, to: "boreholes.json")
                            }
                            .font(.caption)
                        }
                    }

                    Section("Ekspor ke Vulcan / Surpac / Micromine") {
                        Button {
                            exportBoreholeCsv()
                        } label: {
                            Label("Ekspor Tabel Lithology & Assay CSV", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0x059669))
                    }
                }
                .frame(maxWidth: .infinity)

                Divider()

                // Live Visual Strip Log Graphic Column
                VStack(alignment: .leading, spacing: 8) {
                    Text("STRIP LOG: \(holeId)")
                        .font(.caption.weight(.heavy))
                        .padding(.top, 12)
                    ScrollView {
                        VStack(spacing: 2) {
                            ForEach(intervals) { iv in
                                let h = max(28.0, CGFloat((iv.toDepthM - iv.fromDepthM) * 14.0))
                                HStack(spacing: 8) {
                                    Text(String(format: "%.1f–%.1fm", iv.fromDepthM, iv.toDepthM))
                                        .font(.system(size: 10, design: .monospaced))
                                        .frame(width: 64, alignment: .trailing)
                                    RoundedRectangle(cornerRadius: 4)
                                        .fill(lithoColor(iv.lithology))
                                        .frame(width: 36, height: h)
                                        .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.black.opacity(0.35), lineWidth: 1))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(iv.lithology).font(.caption.weight(.bold))
                                        Text(String(format: "Ni %.2f%% • RQD %.0f%%", iv.assayNiPct, iv.rqdPct))
                                            .font(.caption2.monospaced()).foregroundColor(.secondary)
                                    }
                                    Spacer()
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .frame(width: 300)
                .background(AMMTheme.surface(isDark: isDark))
            }
            .navigationTitle("Log Bor Digital & Strip Log")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tutup") { dismiss() } } }
            .onAppear {
                if let saved = V6FieldLogStorage.load("boreholes.json", as: [BoreholeLithologyInterval].self), !saved.isEmpty {
                    intervals = saved
                }
            }
        }
    }

    private func lithoColor(_ l: String) -> Color {
        switch l {
        case "Limonite": return Color(hex: 0xF59E0B)
        case "Saprolite": return Color(hex: 0x22C55E)
        case "Bedrock": return Color(hex: 0x64748B)
        case "Coal Seam": return Color(hex: 0x1E293B)
        default: return Color(hex: 0xB45309)
        }
    }

    private func exportBoreholeCsv() {
        var rows = ["\u{FEFF}HoleID,From_m,To_m,Lithology,RQD_Pct,Recovery_Pct,Assay_Ni_Pct,Notes"]
        for iv in intervals {
            rows.append("\(iv.holeId),\(iv.fromDepthM),\(iv.toDepthM),\(iv.lithology),\(iv.rqdPct),\(iv.recoveryPct),\(iv.assayNiPct),\"\(iv.notes)\"")
        }
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("LogBor_\(holeId)_\(Int(Date().timeIntervalSince1970)).csv")
        try? rows.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        viewModel.pendingExport = PendingExportPayload(url: url, destination: .otherPlatforms)
    }
}

// MARK: - 3. Brunton Geological Compass + Stereonet + Bench Slope & Prism Monitoring Sheet (Features 7, 19, 22)

struct BruntonAndSlopeMonitorSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @StateObject private var brunton = BruntonMotionController()
    @State private var tab: Int // 0 = Brunton & Stereonet, 1 = Prism Displacement, 2 = Bench Slope Checker

    init(viewModel: MapViewModel, isDark: Bool, initialTab: Int = 0) {
        self.viewModel = viewModel
        self.isDark = isDark
        _tab = State(initialValue: initialTab)
    }
    @State private var measurements: [StructuralMeasurement] = [
        StructuralMeasurement(label: "J-01", strikeDeg: 45, dipDeg: 62, dipDirectionDeg: 135, featureType: "Joint"),
        StructuralMeasurement(label: "B-01", strikeDeg: 120, dipDeg: 35, dipDirectionDeg: 210, featureType: "Bedding")
    ]
    @State private var structType = "Joint"

    // Slope Prism Monitoring
    @State private var prismName = "PR-01"
    @State private var prismEText = "421550.00"
    @State private var prismNText = "9723410.00"
    @State private var prismRLText = "124.50"
    @State private var epochs: [SlopePrismEpoch] = [
        SlopePrismEpoch(prismName: "PR-01", dateLabel: "H-2", easting: 421550.000, northing: 9723410.000, rl: 124.500, timestamp: Date().timeIntervalSince1970 - 172_800),
        SlopePrismEpoch(prismName: "PR-01", dateLabel: "Hari Ini", easting: 421550.014, northing: 9723410.009, rl: 124.492, timestamp: Date().timeIntervalSince1970)
    ]

    // Bench & Overall Slope Checker
    @State private var benchHText = "6.0"
    @State private var benchRunText = "3.5"
    @State private var bermWText = "4.0"
    @State private var numBenchText = "5"

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Picker("Mode", selection: $tab) {
                    Text("Brunton & Stereonet").tag(0)
                    Text("Monitor Prisma").tag(1)
                    Text("Sudut Bench").tag(2)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                if tab == 0 {
                    bruntonTab
                } else if tab == 1 {
                    prismTab
                } else {
                    benchSlopeTab
                }
            }
            .navigationTitle("Geoteknik & Geologi Struktur")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tutup") { brunton.stop(); dismiss() } } }
            .onAppear {
                if let sm = V6FieldLogStorage.load("brunton.json", as: [StructuralMeasurement].self), !sm.isEmpty { measurements = sm }
                if let ep = V6FieldLogStorage.load("prisms.json", as: [SlopePrismEpoch].self), !ep.isEmpty { epochs = ep }
                brunton.start()
            }
            .onDisappear { brunton.stop() }
        }
    }

    private var bruntonTab: some View {
        HStack(spacing: 12) {
            VStack(spacing: 12) {
                Text("Tempelkan iPad pada bidang batuan / kekar untuk membaca Strike & Dip langsung:")
                    .font(.caption).foregroundColor(.secondary).multilineTextAlignment(.center)
                HStack(spacing: 16) {
                    statPill("STRIKE", String(format: "N %.0f° E", brunton.liveStrikeDeg), Color(hex: 0x0284C7))
                    statPill("DIP", String(format: "%.1f°", brunton.liveDipDeg), Color(hex: 0xEF4444))
                    statPill("DIP DIR", String(format: "%.0f°", brunton.liveDipDirectionDeg), Color(hex: 0x059669))
                }
                Picker("Jenis Struktur", selection: $structType) {
                    ForEach(["Joint", "Bedding", "Fault", "Foliation"], id: \.self) { Text($0).tag($0) }
                }
                .pickerStyle(.segmented)
                HStack(spacing: 8) {
                    Button {
                        let lbl = "\(structType.prefix(1))-\(String(format: "%02d", measurements.count + 1))"
                        measurements.append(StructuralMeasurement(label: lbl, strikeDeg: brunton.liveStrikeDeg, dipDeg: brunton.liveDipDeg, dipDirectionDeg: brunton.liveDipDirectionDeg, featureType: structType))
                        V6FieldLogStorage.save(measurements, to: "brunton.json")
                    } label: {
                        Label("Rekam Struktur", systemImage: "plus.circle.fill").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0xDC2626))

                    Button("Ekspor CSV") {
                        var rows = ["\u{FEFF}Label,Type,Strike_deg,Dip_deg,DipDir_deg"]
                        for m in measurements {
                            rows.append(String(format: "%@,%@,%.1f,%.1f,%.1f", m.label, m.featureType, m.strikeDeg, m.dipDeg, m.dipDirectionDeg))
                        }
                        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Brunton_Struktur_\(Int(Date().timeIntervalSince1970)).csv")
                        if (try? rows.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)) != nil {
                            viewModel.pendingExport = PendingExportPayload(url: url, destination: .otherPlatforms)
                        }
                    }
                    .buttonStyle(.bordered)
                }

                List(measurements) { m in
                    HStack {
                        Text("\(m.label) (\(m.featureType))").font(.caption.weight(.bold))
                        Spacer()
                        Text(String(format: "N%.0f°E / %.0f° → %.0f°", m.strikeDeg, m.dipDeg, m.dipDirectionDeg))
                            .font(.caption2.monospaced()).foregroundColor(.secondary)
                    }
                }
            }
            .padding()

            // Live Schmidt Equal-Area Stereonet Plot
            VStack {
                Text("STEREONET (LOWER HEMISPHERE)").font(.caption2.weight(.heavy)).foregroundColor(.secondary)
                Canvas { ctx, sz in
                    let r = min(sz.width, sz.height) * 0.42
                    let c = CGPoint(x: sz.width * 0.5, y: sz.height * 0.5)
                    ctx.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)), with: .color(.primary), lineWidth: 2)
                    var ns = Path(); ns.move(to: CGPoint(x: c.x, y: c.y - r - 8)); ns.addLine(to: CGPoint(x: c.x, y: c.y + r + 8))
                    var ew = Path(); ew.move(to: CGPoint(x: c.x - r - 8, y: c.y)); ew.addLine(to: CGPoint(x: c.x + r + 8, y: c.y))
                    ctx.stroke(ns, with: .color(.secondary.opacity(0.4)), lineWidth: 1)
                    ctx.stroke(ew, with: .color(.secondary.opacity(0.4)), lineWidth: 1)
                    for m in measurements {
                        let poleTrend = ((m.dipDirectionDeg + 180.0).truncatingRemainder(dividingBy: 360.0)) * .pi / 180.0
                        let polePlunge = (90.0 - m.dipDeg) * .pi / 180.0
                        let distR = r * sqrt(2.0) * sin((.pi / 2.0 - polePlunge) / 2.0)
                        let px = c.x + CGFloat(distR * sin(poleTrend))
                        let py = c.y - CGFloat(distR * cos(poleTrend))
                        ctx.fill(Path(ellipseIn: CGRect(x: px - 5, y: py - 5, width: 10, height: 10)), with: .color(Color(hex: 0xEF4444)))
                    }
                }
                .frame(width: 260, height: 260)
            }
            .padding()
        }
    }

    private var prismTab: some View {
        Form {
            Section("Input Pengukuran Prisma / Patok Retakan") {
                HStack { Text("Nama Prisma"); Spacer(); TextField("PR-01", text: $prismName).multilineTextAlignment(.trailing).frame(width: 110) }
                HStack { Text("Easting (m)"); Spacer(); TextField("421550.00", text: $prismEText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 130) }
                HStack { Text("Northing (m)"); Spacer(); TextField("9723410.00", text: $prismNText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 130) }
                HStack { Text("Elevasi RL (m)"); Spacer(); TextField("124.50", text: $prismRLText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 130) }
                HStack {
                    Button("+ Tambah Epoch") {
                        epochs.append(SlopePrismEpoch(
                            prismName: prismName,
                            dateLabel: "Epoch #\(epochs.count + 1)",
                            easting: parseGeoDec(prismEText, 421550),
                            northing: parseGeoDec(prismNText, 9723410),
                            rl: parseGeoDec(prismRLText, 124.5)
                        ))
                        V6FieldLogStorage.save(epochs, to: "prisms.json")
                    }
                    .buttonStyle(.borderedProminent)
                    Spacer()
                    Button("Ekspor CSV") {
                        var rows = ["\u{FEFF}Prism,Epoch,Easting,Northing,RL"]
                        for e in epochs {
                            rows.append(String(format: "%@,\"%@\",%.3f,%.3f,%.3f", e.prismName, e.dateLabel, e.easting, e.northing, e.rl))
                        }
                        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Monitoring_Prisma_\(Int(Date().timeIntervalSince1970)).csv")
                        if (try? rows.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)) != nil {
                            viewModel.pendingExport = PendingExportPayload(url: url, destination: .otherPlatforms)
                        }
                    }
                    .buttonStyle(.bordered)
                }
            }
            if let ana = SlopeMonitoringEngine.analyze(epochs: epochs, prismName: prismName) {
                Section("Status Pergerakan Lereng (TARP)") {
                    HStack {
                        Text("Status TARP"); Spacer()
                        Text(ana.alertStatus)
                            .font(.subheadline.weight(.heavy))
                            .foregroundColor(.white)
                            .padding(.horizontal, 12).padding(.vertical, 4)
                            .background(ana.alertStatus == "EVAKUASI" ? Color.red : (ana.alertStatus == "WASPADA" ? Color.orange : Color.green))
                            .clipShape(Capsule())
                    }
                    Text(String(format: "ΔE: %+.1f mm | ΔN: %+.1f mm | ΔZ: %+.1f mm", ana.deltaEMm, ana.deltaNMm, ana.deltaZMm)).font(.caption.monospaced())
                    Text(String(format: "Total Geser 3D: %.1f mm • Kecepatan: %.2f mm/hari", ana.totalDispMm, ana.velocityMmPerDay)).font(.subheadline.monospaced().weight(.bold))
                }
            }
        }
    }

    private var benchSlopeTab: some View {
        let h = max(0.5, parseGeoDec(benchHText, 6.0))
        let run = max(0.2, parseGeoDec(benchRunText, 3.5))
        let berm = max(0.0, parseGeoDec(bermWText, 4.0))
        let n = max(1.0, parseGeoDec(numBenchText, 5.0))
        let singleDeg = atan2(h, run) * 180.0 / .pi
        let totalH = h * n
        let totalRun = run * n + berm * max(0, n - 1)
        let overallDeg = atan2(totalH, max(0.1, totalRun)) * 180.0 / .pi
        return Form {
            Section("Parameter Geometri Bench") {
                HStack { Text("Tinggi Single Bench (m)"); Spacer(); TextField("6.0", text: $benchHText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) }
                HStack { Text("Jarak Datar Toe–Crest (m)"); Spacer(); TextField("3.5", text: $benchRunText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) }
                HStack { Text("Lebar Berm (m)"); Spacer(); TextField("4.0", text: $bermWText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 90) }
                HStack { Text("Jumlah Jenjang"); Spacer(); TextField("5", text: $numBenchText).keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(width: 90) }
            }
            Section("Hasil Sudut Lereng Geoteknik") {
                Text(String(format: "Single Bench Angle: %.1f°", singleDeg)).font(.headline.monospaced()).foregroundColor(singleDeg > 70 ? .red : .green)
                Text(String(format: "Overall Slope Angle (%.0f Bench): %.1f° (Tinggi Total %.1f m)", n, overallDeg, totalH))
                    .font(.subheadline.monospaced().weight(.bold))
                    .foregroundColor(overallDeg > 48 ? .orange : Color(hex: 0x059669))
            }
        }
    }

    private func statPill(_ title: String, _ val: String, _ color: Color) -> some View {
        VStack(spacing: 2) {
            Text(title).font(.caption2.weight(.bold)).foregroundColor(.secondary)
            Text(val).font(.headline.monospaced().weight(.heavy)).foregroundColor(color)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(color.opacity(0.12)).clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - 4. Apple Pencil Photo Markup Sheet, Smart Coordinate Paste, Layer Symbology, Workspace Manager & EOM Berita Acara

struct PhotoMarkupEditorSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var strokes: [(color: Color, pts: [CGPoint])] = []
    @State private var currentPts: [CGPoint] = []
    @State private var brushColor: Color = .red
    @State private var noteText = "Retakan / Batas Ore"
    @State private var selectedPlacemarkId = ""
    @State private var savedBanner: String? = nil
    @State private var canvasSize: CGSize = CGSize(width: 700, height: 500)

    private var photoPlacemarks: [UserPlacemark] {
        viewModel.placemarks.filter { $0.photoPath != nil }
    }

    private var activeImage: UIImage? {
        if let pm = photoPlacemarks.first(where: { $0.id == selectedPlacemarkId }) ?? photoPlacemarks.first,
           let p = pm.photoPath {
            return UIImage(contentsOfFile: p)
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    if !photoPlacemarks.isEmpty {
                        Picker("Foto Pin", selection: $selectedPlacemarkId) {
                            ForEach(photoPlacemarks) { pm in Text(pm.title).tag(pm.id) }
                        }
                        .pickerStyle(.menu)
                    }
                    ForEach([Color.red, Color.yellow, Color.green, Color.cyan], id: \.self) { c in
                        Circle().fill(c).frame(width: 24, height: 24)
                            .overlay(Circle().stroke(Color.white, lineWidth: brushColor == c ? 3 : 0))
                            .onTapGesture { brushColor = c }
                    }
                    TextField("Catatan", text: $noteText).textFieldStyle(.roundedBorder).frame(width: 180)
                    Button("Hapus Coretan") { strokes.removeAll() }.buttonStyle(.bordered)
                    Spacer()
                    Button("Simpan Foto") { saveAnnotatedImage() }
                        .buttonStyle(.borderedProminent).tint(Color(hex: 0x059669))
                        .disabled(activeImage == nil)
                }
                .padding(.horizontal, 16)

                if let msg = savedBanner {
                    Text(msg).font(.caption.weight(.bold)).foregroundColor(Color(hex: 0x059669))
                }

                GeometryReader { geo in
                    ZStack {
                        Color.black
                        if let img = activeImage {
                            Image(uiImage: img).resizable().scaledToFit().frame(width: geo.size.width, height: geo.size.height)
                        } else {
                            Text("Belum ada foto pada titik pin di peta aktif. Ambil foto pada salah satu pin terlebih dahulu.")
                                .foregroundColor(.white.opacity(0.7)).padding()
                        }
                        Canvas { ctx, sz in
                            if sz.width > 10 && sz.height > 10 && sz != canvasSize {
                                DispatchQueue.main.async { canvasSize = sz }
                            }
                            for st in strokes {
                                var p = Path()
                                if let first = st.pts.first {
                                    p.move(to: first)
                                    for pt in st.pts.dropFirst() { p.addLine(to: pt) }
                                }
                                ctx.stroke(p, with: .color(st.color), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                            }
                            if let first = currentPts.first {
                                var p = Path(); p.move(to: first)
                                for pt in currentPts.dropFirst() { p.addLine(to: pt) }
                                ctx.stroke(p, with: .color(brushColor), style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                            }
                        }
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { v in
                                    canvasSize = geo.size
                                    currentPts.append(v.location)
                                }
                                .onEnded { _ in
                                    if currentPts.count >= 2 { strokes.append((brushColor, currentPts)) }
                                    currentPts = []
                                }
                        )
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, 16)
                .padding(.bottom, 12)
            }
            .navigationTitle("Anotasi Foto (Apple Pencil)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tutup") { dismiss() } } }
            .onAppear { if selectedPlacemarkId.isEmpty, let f = photoPlacemarks.first { selectedPlacemarkId = f.id } }
        }
    }

    private func saveAnnotatedImage() {
        guard let pm = photoPlacemarks.first(where: { $0.id == selectedPlacemarkId }) ?? photoPlacemarks.first,
              let path = pm.photoPath, let base = UIImage(contentsOfFile: path) else { return }

        // Exact aspect-fit mapping from live canvas coordinates to image pixels (zero drift!)
        let cw = max(1, canvasSize.width), ch = max(1, canvasSize.height)
        let iw = max(1, base.size.width), ih = max(1, base.size.height)
        let fitScale = min(cw / iw, ch / ih)
        let dispW = iw * fitScale, dispH = ih * fitScale
        let offX = (cw - dispW) * 0.5, offY = (ch - dispH) * 0.5

        func mapPoint(_ pt: CGPoint) -> CGPoint {
            CGPoint(x: (pt.x - offX) / fitScale, y: (pt.y - offY) / fitScale)
        }

        let renderer = UIGraphicsImageRenderer(size: base.size)
        let outImg = renderer.image { ctx in
            base.draw(in: CGRect(origin: .zero, size: base.size))
            let cg = ctx.cgContext
            let lw = max(4, 4.0 / fitScale)
            for st in strokes {
                cg.setStrokeColor(UIColor(st.color).cgColor)
                cg.setLineWidth(lw)
                cg.setLineCap(.round)
                cg.setLineJoin(.round)
                if let f = st.pts.first {
                    let p0 = mapPoint(f)
                    cg.move(to: p0)
                    for pt in st.pts.dropFirst() { cg.addLine(to: mapPoint(pt)) }
                    cg.strokePath()
                }
            }
            if !noteText.isEmpty {
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: UIFont.boldSystemFont(ofSize: max(24, base.size.width * 0.032)),
                    .foregroundColor: UIColor.yellow,
                    .backgroundColor: UIColor.black.withAlphaComponent(0.65)
                ]
                (noteText as NSString).draw(at: CGPoint(x: 24, y: 24), withAttributes: attrs)
            }
        }
        if let jpg = outImg.jpegData(compressionQuality: 0.9) {
            try? jpg.write(to: URL(fileURLWithPath: path))
            UIImageWriteToSavedPhotosAlbum(outImg, nil, nil, nil)
            savedBanner = "Foto anotasi akurat tersimpan ke pin '\(pm.title)' & Galeri!"
        }
    }
}

struct SmartCoordPasteSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var rawInput = ""
    @State private var parsed: (geo: GeoPoint, summary: String)? = nil

    var body: some View {
        NavigationStack {
            Form {
                Section("Tempel Teks Koordinat Bebas (Dari WhatsApp / Excel)") {
                    TextEditor(text: $rawInput).frame(height: 84)
                    HStack {
                        Button("Tempel dari Clipboard") {
                            rawInput = UIPasteboard.general.string ?? ""
                            parsed = SmartCoordinatePasteParser.parse(rawInput, defaultZone: viewModel.effectiveUtmZone(for: nil))
                        }
                        .buttonStyle(.bordered)
                        Spacer()
                        Button("Deteksi") {
                            parsed = SmartCoordinatePasteParser.parse(rawInput, defaultZone: viewModel.effectiveUtmZone(for: nil))
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                if let p = parsed {
                    Section("Koordinat Terdeteksi") {
                        Text(p.summary).font(.subheadline.monospaced().weight(.bold)).foregroundColor(Color(hex: 0x059669))
                        HStack {
                            Button("Fokus di Peta") {
                                viewModel.jumpToGeo(p.geo)
                                dismiss()
                            }.buttonStyle(.borderedProminent)
                            Button("Mulai Stakeout") {
                                let z = viewModel.effectiveUtmZone(for: p.geo)
                                viewModel.startStakeout(StakeoutTarget(label: "Paste WA", geoPoint: p.geo, inputSummary: p.summary, utmZone: z))
                                dismiss()
                            }.buttonStyle(.borderedProminent).tint(Color(hex: 0xEA580C))
                        }
                    }
                }
            }
            .navigationTitle("Smart Paste Koordinat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tutup") { dismiss() } } }
        }
    }
}

struct LayerSymbologyAndWorkspaceSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let mode: Int // 0 = Layer Symbology, 1 = Workspace Folder & Switcher, 2 = Project Package .ammpack
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var showAmmPackImport = false
    @State private var colorSchemeByGrade = true
    @State private var lineWidth: Double = 3.0
    @State private var fillOpacity: Double = 0.28

    // Folder Proyek grouping
    @State private var folderMap: [String: String] = [:]
    @State private var selectedFolderFilter = "Semua"
    @State private var searchMap = ""
    private let folderPresets = ["Umum", "Pit Utara", "Pit Selatan", "Disposal", "Haul Road", "EOM"]

    private var filteredMaps: [PdfMapRecord] {
        viewModel.maps.filter { m in
            let f = folderMap[m.id] ?? "Umum"
            let matchF = selectedFolderFilter == "Semua" || f == selectedFolderFilter
            let q = searchMap.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let matchQ = q.isEmpty || m.name.lowercased().contains(q)
            return matchF && matchQ
        }
    }

    var body: some View {
        NavigationStack {
            if mode == 0 {
                Form {
                    Section("Simbologi Otomatis Berbasis Atribut (Ala QGIS)") {
                        Toggle("Warnai otomatis berdasarkan Ore Grade (SAP 1/2/3/LG)", isOn: $colorSchemeByGrade)
                        VStack(alignment: .leading) {
                            Text("Ketebalan Garis Digitasi: \(String(format: "%.1f px", lineWidth))").font(.caption)
                            Slider(value: $lineWidth, in: 1.0...8.0)
                        }
                        VStack(alignment: .leading) {
                            Text("Transparansi Isi Poligon: \(Int(fillOpacity * 100))%").font(.caption)
                            Slider(value: $fillOpacity, in: 0.05...0.85)
                        }
                        Button("Terapkan Styling ke Semua Fitur Digitasi") {
                            viewModel.applyBulkDigitizeSymbology(byGrade: colorSchemeByGrade, lineWidth: lineWidth, fillOpacity: fillOpacity)
                            dismiss()
                        }
                        .buttonStyle(.borderedProminent).tint(Color(hex: 0x8B5CF6))
                    }
                }
                .navigationTitle("Simbologi Layer QGIS")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tutup") { dismiss() } } }
            } else if mode == 1 {
                VStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(["Semua"] + folderPresets, id: \.self) { f in
                                Button(f) { selectedFolderFilter = f }
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 12).padding(.vertical, 6)
                                    .background(selectedFolderFilter == f ? Color(hex: 0x2563EB) : Color.secondary.opacity(0.15))
                                    .foregroundColor(selectedFolderFilter == f ? .white : .primary)
                                    .clipShape(Capsule())
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    List {
                        Section("Pindah Peta Cepat (\(filteredMaps.count) peta)") {
                            ForEach(filteredMaps) { m in
                                HStack {
                                    Button {
                                        viewModel.openMap(m)
                                        dismiss()
                                    } label: {
                                        HStack {
                                            Image(systemName: m.isOsmMap ? "globe.asia.australia.fill" : (m.isRasterTiff ? "photo.fill" : "map.fill"))
                                                .foregroundColor(m.id == viewModel.activeMap?.id ? Color(hex: 0x059669) : .secondary)
                                            VStack(alignment: .leading) {
                                                Text(m.name).font(.subheadline.weight(.bold))
                                                Text("\(folderMap[m.id] ?? "Umum") • \(m.transform.crsName)").font(.caption2).foregroundColor(.secondary)
                                            }
                                            Spacer()
                                            if m.id == viewModel.activeMap?.id {
                                                Text("AKTIF").font(.caption2.weight(.heavy)).foregroundColor(Color(hex: 0x059669))
                                            }
                                        }
                                    }
                                    Menu {
                                        ForEach(folderPresets, id: \.self) { fp in
                                            Button(fp) {
                                                folderMap[m.id] = fp
                                                V6FieldLogStorage.save(folderMap, to: "workspace_folders.json")
                                            }
                                        }
                                    } label: {
                                        Image(systemName: "folder.badge.gearshape").foregroundColor(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                .searchable(text: $searchMap, prompt: "Cari nama peta...")
                .navigationTitle("Folder Proyek & Ganti Peta")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tutup") { dismiss() } } }
                .onAppear {
                    if let saved = V6FieldLogStorage.load("workspace_folders.json", as: [String: String].self) {
                        folderMap = saved
                    }
                }
            } else {
                Form {
                    Section("Paket Proyek Lintas OS (.ammpack — Android ↔ iPhone/iPad)") {
                        Text("Membungkus semua titik pin, foto lapangan, fitur digitasi, dan radius tidak aman ke dalam 1 file .ammpack yang bisa dikirim via WhatsApp/AirDrop.")
                            .font(.caption).foregroundColor(.secondary)
                        Button {
                            viewModel.exportActiveMapToAmmPack()
                        } label: {
                            Label("Kemas & Bagikan Paket (.ammpack)", systemImage: "shippingbox.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent).tint(Color(hex: 0x059669))

                        Button {
                            showAmmPackImport = true
                        } label: {
                            Label("Buka / Impor Paket (.ammpack)", systemImage: "tray.and.arrow.down.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .navigationTitle("Paket Proyek (.ammpack)")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Tutup") { dismiss() } } }
                .fileImporter(isPresented: $showAmmPackImport, allowedContentTypes: [.zip, .data]) { res in
                    if case .success(let url) = res {
                        viewModel.importAmmProjectPackage(from: url)
                        dismiss()
                    }
                }
            }
        }
    }
}
