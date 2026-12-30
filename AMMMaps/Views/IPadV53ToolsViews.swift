import SwiftUI
import UIKit

// MARK: - 1. iPad 2D Area & Stockpile / Ore Block Tonnage Calculator

struct AreaTonnageCalculatorSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var selectedFeatureId: String = ""
    @State private var manualAreaM2Text: String = "2500"
    @State private var thicknessMText: String = "3.5"
    @State private var densityText: String = "1.75"
    @State private var selectedMaterial: String = "Saprolit (1.75)"

    private let materialPresets: [(String, Double)] = [
        ("Saprolit (1.75)", 1.75),
        ("Limonit (1.65)", 1.65),
        ("Overburden (1.90)", 1.90),
        ("Batubara (1.30)", 1.30),
        ("Bedrock (2.65)", 2.65)
    ]

    private var polygonFeatures: [DigitizedFeature] {
        viewModel.digitizedFeatures.filter { $0.geometryType == .polygon && $0.coordinates.count >= 3 }
    }

    private var activeAreaM2: Double {
        if let feat = polygonFeatures.first(where: { $0.id == selectedFeatureId }) {
            return computePolygonAreaM2(feat.coordinates)
        }
        return Double(manualAreaM2Text.replacingOccurrences(of: ",", with: ".")) ?? 0
    }

    private var thicknessM: Double {
        max(0, Double(thicknessMText.replacingOccurrences(of: ",", with: ".")) ?? 0)
    }

    private var sgDensity: Double {
        max(0, Double(densityText.replacingOccurrences(of: ",", with: ".")) ?? 0)
    }

    private var volumeBcm: Double { activeAreaM2 * thicknessM }
    private var tonnageMt: Double { volumeBcm * sgDensity }

    var body: some View {
        NavigationStack {
            Form {
                Section("Sumber Luas Poligon 2D") {
                    if !polygonFeatures.isEmpty {
                        Picker("Pilih Poligon Peta", selection: $selectedFeatureId) {
                            Text("Input Luas Manual").tag("")
                            ForEach(polygonFeatures) { f in
                                let label = "\(f.title) (\(String(format: "%.1f m²", f.areaSquareMeters)))"
                                Text(label).tag(f.id)
                            }
                        }
                    } else {
                        Text("Belum ada poligon digitasi pada peta — masukkan luas manual atau digitasi poligon terlebih dahulu.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }

                    if selectedFeatureId.isEmpty {
                        HStack {
                            Text("Luas Area (m²)")
                            Spacer()
                            TextField("2500", text: $manualAreaM2Text)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 130)
                        }
                    }
                }

                Section("Parameter Ore / Stockpile") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(materialPresets, id: \.0) { preset in
                                Button {
                                    selectedMaterial = preset.0
                                    densityText = String(format: "%.2f", preset.1)
                                } label: {
                                    Text(preset.0)
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 6)
                                        .background(selectedMaterial == preset.0 ? Color(hex: 0x059669) : Color.secondary.opacity(0.16))
                                        .foregroundColor(selectedMaterial == preset.0 ? .white : .primary)
                                        .clipShape(Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 4)
                    }

                    HStack {
                        Text("Ketebalan Rata-rata (m)")
                        Spacer()
                        TextField("3.5", text: $thicknessMText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 110)
                    }

                    HStack {
                        Text("Specific Gravity / SG (t/m³)")
                        Spacer()
                        TextField("1.75", text: $densityText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 110)
                    }
                }

                Section("Hasil Kalkulasi") {
                    HStack {
                        metricTile("Luas", String(format: "%.1f m²", activeAreaM2), String(format: "%.3f Ha", activeAreaM2 / 10_000.0), Color(hex: 0x0284C7))
                        metricTile("Volume", String(format: "%.1f BCM", volumeBcm), "m³ Insitu", Color(hex: 0x059669))
                        metricTile("Tonase", String(format: "%.1f MT", tonnageMt), "Metrik Ton", Color(hex: 0xD97706))
                    }
                    .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))

                    Button {
                        let summary = String(
                            format: "Kalkulasi Ore: Luas %.1f m² (%.3f Ha) | Tebal %.2f m | SG %.2f | Vol %.1f BCM | Tonase %.1f MT",
                            activeAreaM2, activeAreaM2 / 10_000.0, thicknessM, sgDensity, volumeBcm, tonnageMt
                        )
                        dismiss()
                        viewModel.openAddPlacemarkWithLidarSummary(summary)
                    } label: {
                        Label("Simpan Ringkasan ke Pin Peta", systemImage: "mappin.and.ellipse")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0x059669))
                }
            }
            .navigationTitle("Kalkulator Luas & Tonase")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
            .onAppear {
                if let first = polygonFeatures.first {
                    selectedFeatureId = first.id
                }
            }
        }
    }

    private func metricTile(_ title: String, _ mainVal: String, _ subVal: String, _ color: Color) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption2.weight(.semibold)).foregroundColor(.secondary)
            Text(mainVal).font(.subheadline.monospaced().weight(.heavy)).foregroundColor(color).lineLimit(1).minimumScaleFactor(0.75)
            Text(subVal).font(.caption2).foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(color.opacity(0.10))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func computePolygonAreaM2(_ coords: [GeoPoint]) -> Double {
        guard coords.count >= 3 else { return 0 }
        let refLat = coords[0].latitude
        let refLon = coords[0].longitude
        let mPerLat = 111_320.0
        let mPerLon = 111_320.0 * max(0.1, cos(refLat * .pi / 180.0))
        var area2 = 0.0
        for i in 0..<coords.count {
            let j = (i + 1) % coords.count
            let xi = (coords[i].longitude - refLon) * mPerLon
            let yi = (coords[i].latitude - refLat) * mPerLat
            let xj = (coords[j].longitude - refLon) * mPerLon
            let yj = (coords[j].latitude - refLat) * mPerLat
            area2 += (xi * yj - xj * yi)
        }
        return abs(area2) * 0.5
    }
}

// MARK: - 2. iPad Split-Screen Before / After Map Comparison Slider

struct SplitMapComparisonSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var leftMapId: String = ""
    @State private var rightMapId: String = ""
    @State private var leftImage: UIImage? = nil
    @State private var rightImage: UIImage? = nil
    @State private var splitRatio: CGFloat = 0.5
    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero

    private var rasterMaps: [PdfMapRecord] {
        viewModel.maps.filter { !$0.isOsmMap }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                // Map Picker Ribbon
                HStack(spacing: 12) {
                    HStack(spacing: 6) {
                        Text("Kiri (Before):").font(.caption.weight(.bold)).foregroundColor(Color(hex: 0x38BDF8))
                        Picker("Peta Kiri", selection: $leftMapId) {
                            ForEach(rasterMaps) { m in
                                Text(m.name).tag(m.id)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                    Spacer()
                    HStack(spacing: 6) {
                        Text("Kanan (After):").font(.caption.weight(.bold)).foregroundColor(Color(hex: 0x4ADE80))
                        Picker("Peta Kanan", selection: $rightMapId) {
                            ForEach(rasterMaps) { m in
                                Text(m.name).tag(m.id)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(AMMTheme.surface(isDark: isDark))

                Divider()

                if rasterMaps.count < 2 {
                    VStack(spacing: 12) {
                        Image(systemName: "rectangle.split.2x1")
                            .font(.system(size: 44))
                            .foregroundColor(.secondary)
                        Text("Tambahkan minimal 2 peta GeoPDF / GeoTIFF untuk menggunakan Split-Screen Perbandingan.")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 40)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    GeometryReader { geo in
                        let dividerX = geo.size.width * splitRatio
                        ZStack {
                            Color.black

                            // Right (After) Full Layer
                            if let rImg = rightImage {
                                Image(uiImage: rImg)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .scaleEffect(scale)
                                    .offset(panOffset)
                            }

                            // Left (Before) Clipped Layer
                            if let lImg = leftImage {
                                Image(uiImage: lImg)
                                    .resizable()
                                    .scaledToFit()
                                    .frame(width: geo.size.width, height: geo.size.height)
                                    .scaleEffect(scale)
                                    .offset(panOffset)
                                    .mask(
                                        HStack(spacing: 0) {
                                            Rectangle().frame(width: max(0, dividerX))
                                            Spacer(minLength: 0)
                                        }
                                    )
                            }

                            // Vertical Draggable Divider Handle
                            ZStack {
                                Rectangle()
                                    .fill(Color.white)
                                    .frame(width: 3, height: geo.size.height)
                                    .shadow(color: .black.opacity(0.6), radius: 4)
                                Circle()
                                    .fill(Color(hex: 0x059669))
                                    .frame(width: 40, height: 40)
                                    .overlay(
                                        Image(systemName: "arrow.left.and.right")
                                            .font(.subheadline.weight(.bold))
                                            .foregroundColor(.white)
                                    )
                                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                                    .shadow(radius: 6)
                            }
                            .position(x: dividerX, y: geo.size.height * 0.5)
                            .gesture(
                                DragGesture()
                                    .onChanged { v in
                                        let nx = min(max(v.location.x / max(geo.size.width, 1), 0.05), 0.95)
                                        splitRatio = nx
                                    }
                            )

                            // Corner Badges
                            VStack {
                                HStack {
                                    Text("BEFORE")
                                        .font(.caption2.weight(.heavy))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color(hex: 0x0284C7, alpha: 0.85))
                                        .clipShape(Capsule())
                                    Spacer()
                                    Text("AFTER")
                                        .font(.caption2.weight(.heavy))
                                        .foregroundColor(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color(hex: 0x059669, alpha: 0.85))
                                        .clipShape(Capsule())
                                }
                                .padding(14)
                                Spacer()
                            }
                            .allowsHitTesting(false)
                        }
                        .clipped()
                        .gesture(
                            MagnificationGesture()
                                .onChanged { m in
                                    scale = min(max(lastScale * m, 1.0), 8.0)
                                }
                                .onEnded { _ in lastScale = scale }
                        )
                        .simultaneousGesture(
                            DragGesture()
                                .onChanged { v in
                                    guard scale > 1.02 else { return }
                                    panOffset = CGSize(
                                        width: lastPanOffset.width + v.translation.width,
                                        height: lastPanOffset.height + v.translation.height
                                    )
                                }
                                .onEnded { _ in lastPanOffset = panOffset }
                        )
                    }
                }
            }
            .navigationTitle("Perbandingan 2 Peta (Split-Screen)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button("Reset Zoom") {
                        scale = 1.0; lastScale = 1.0
                        panOffset = .zero; lastPanOffset = .zero
                        splitRatio = 0.5
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
            .onAppear {
                if leftMapId.isEmpty, let active = viewModel.activeMap, !active.isOsmMap {
                    leftMapId = active.id
                } else if leftMapId.isEmpty, let first = rasterMaps.first {
                    leftMapId = first.id
                }
                if rightMapId.isEmpty, let second = rasterMaps.first(where: { $0.id != leftMapId }) ?? rasterMaps.first {
                    rightMapId = second.id
                }
                loadImages()
            }
            .onChange(of: leftMapId) { _ in loadImages() }
            .onChange(of: rightMapId) { _ in loadImages() }
        }
    }

    private func loadImages() {
        let lPath = rasterMaps.first(where: { $0.id == leftMapId })?.filePath
        let rPath = rasterMaps.first(where: { $0.id == rightMapId })?.filePath
        Task.detached(priority: .userInitiated) {
            let lImg = lPath.flatMap { MapRepository.renderPdfBaseImage(pdfPath: $0, maxDimension: 1800) }
            let rImg = rPath.flatMap { MapRepository.renderPdfBaseImage(pdfPath: $0, maxDimension: 1800) }
            await MainActor.run {
                leftImage = lImg
                rightImage = rImg
            }
        }
    }
}
