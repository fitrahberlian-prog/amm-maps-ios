import ARKit
import SceneKit
import SwiftUI
import UIKit

enum LidarScanMode: String, CaseIterable, Identifiable {
    case benchSlope = "Kemiringan Bench"
    case stockpileVolume = "Volume Stockpile"
    var id: String { rawValue }
}

/// LiDAR Quick Stockpile Volume & Bench Slope Scanner (iPhone Pro / iPad Pro LiDAR + ARKit Raycast fallback).
struct LidarSlopeStockpileSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @StateObject private var controller = LidarScannerController()
    @State private var mode: LidarScanMode = .benchSlope

    var body: some View {
        ZStack {
            LidarARViewRepresentable(controller: controller)
                .ignoresSafeArea()

            // Center aiming reticle
            VStack {
                Spacer()
                ZStack {
                    Circle().stroke(Color(hex: 0x4ADE80), lineWidth: 2).frame(width: 28, height: 28)
                    Circle().fill(Color(hex: 0x4ADE80)).frame(width: 5, height: 5)
                }
                Spacer()
            }
            .allowsHitTesting(false)

            VStack(spacing: 10) {
                // Top Bar
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("LIDAR SCANNER")
                                .font(.caption.weight(.heavy))
                                .foregroundColor(Color(hex: 0x4ADE80))
                            Text(controller.hasLidar ? "LiDAR Mesh Aktif" : "ARKit Raycast")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(controller.hasLidar ? Color(hex: 0x15803D) : Color(hex: 0xD97706))
                                .clipShape(Capsule())
                        }
                        Text(controller.statusLine)
                            .font(.caption2)
                            .foregroundColor(Color(hex: 0xE2E8F0))
                    }
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                    }
                }
                .padding(12)
                .background(Color.black.opacity(0.68))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 14)
                .padding(.top, 10)

                Picker("Mode", selection: $mode) {
                    ForEach(LidarScanMode.allCases) { m in
                        Text(m.rawValue).tag(m)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                Spacer()

                // Results & Actions Card
                VStack(spacing: 10) {
                    if mode == .benchSlope {
                        HStack(spacing: 10) {
                            metricBox("Slope (°)", controller.slopeAngleDeg.map { String(format: "%.1f°", $0) } ?? "—", Color(hex: 0xFBBF24))
                            metricBox("Tinggi Bench", controller.benchHeightM.map { String(format: "%.2f m", $0) } ?? "—", Color(hex: 0x38BDF8))
                            metricBox("Jarak Datar", controller.benchRunM.map { String(format: "%.2f m", $0) } ?? "—", Color(hex: 0x4ADE80))
                        }

                        HStack(spacing: 8) {
                            Button {
                                controller.markSlopePoint(isToe: true)
                            } label: {
                                Text(controller.toePoint == nil ? "1. Tandai Toe" : "✓ Toe OK")
                                    .font(.caption.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(hex: 0x0284C7))

                            Button {
                                controller.markSlopePoint(isToe: false)
                            } label: {
                                Text(controller.crestPoint == nil ? "2. Tandai Crest" : "✓ Crest OK")
                                    .font(.caption.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(hex: 0xD97706))

                            Button {
                                controller.resetMeasurements()
                            } label: {
                                Image(systemName: "arrow.counterclockwise")
                                    .padding(.vertical, 10)
                                    .padding(.horizontal, 10)
                            }
                            .buttonStyle(.bordered)
                        }
                    } else {
                        HStack(spacing: 10) {
                            metricBox("Est. Volume", String(format: "%.2f m³", controller.stockpileVolumeM3), Color(hex: 0x4ADE80))
                            metricBox("Luas Dasar", String(format: "%.1f m²", controller.stockpileAreaM2), Color(hex: 0x38BDF8))
                            metricBox("Tinggi Maks", String(format: "%.2f m", controller.stockpileMaxHeightM), Color(hex: 0xFBBF24))
                        }
                        Text("Sapukan kamera perlahan mengelilingi tumpukan ore/stockpile agar sensor LiDAR merekonstruksi mesh 3D (\(controller.scannedVertexCount) titik mesh).")
                            .font(.caption2)
                            .foregroundColor(Color(hex: 0xCBD5E1))
                            .multilineTextAlignment(.center)

                        HStack(spacing: 8) {
                            Button {
                                controller.recomputeStockpileVolume()
                            } label: {
                                Label("Hitung Volume", systemImage: "cube.fill")
                                    .font(.caption.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(hex: 0x15803D))

                            Button {
                                controller.resetMeasurements()
                            } label: {
                                Text("Reset")
                                    .font(.caption.weight(.semibold))
                                    .padding(.vertical, 10)
                                    .padding(.horizontal, 14)
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    // Save result to map as a placemark
                    if controller.hasSaveableResult(mode: mode) {
                        Button {
                            let summary = controller.buildSummary(mode: mode)
                            dismiss()
                            viewModel.openAddPlacemarkWithLidarSummary(summary)
                        } label: {
                            Label("Simpan Hasil ke Titik Peta", systemImage: "mappin.and.ellipse")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0x10B981))
                    }
                }
                .padding(14)
                .background(Color.black.opacity(0.76))
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
            }
        }
    }

    private func metricBox(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 3) {
            Text(title).font(.caption2).foregroundColor(Color(hex: 0x94A3B8))
            Text(value).font(.subheadline.monospaced().weight(.heavy)).foregroundColor(color)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

final class LidarScannerController: NSObject, ObservableObject, ARSessionDelegate {
    @Published var hasLidar: Bool = ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
    @Published var statusLine: String = "Arahkan kamera ke lereng atau stockpile..."
    @Published var toePoint: SIMD3<Float>? = nil
    @Published var crestPoint: SIMD3<Float>? = nil
    @Published var slopeAngleDeg: Double? = nil
    @Published var benchHeightM: Double? = nil
    @Published var benchRunM: Double? = nil
    @Published var stockpileVolumeM3: Double = 0
    @Published var stockpileAreaM2: Double = 0
    @Published var stockpileMaxHeightM: Double = 0
    @Published var scannedVertexCount: Int = 0

    weak var arView: ARSCNView?
    private var meshAnchors: [UUID: ARMeshAnchor] = [:]

    func markSlopePoint(isToe: Bool) {
        guard let view = arView else { return }
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        guard let query = view.raycastQuery(from: center, allowing: .estimatedPlane, alignment: .any),
              let hit = view.session.raycast(query).first else {
            statusLine = "Permukaan belum terdeteksi — gerak perlahan mendekat"
            return
        }
        let col = hit.worldTransform.columns.3
        let pt = SIMD3<Float>(col.x, col.y, col.z)
        if isToe {
            toePoint = pt
            statusLine = "Toe terkunci! Sekarang bidik Crest (puncak jenjang)"
        } else {
            crestPoint = pt
            statusLine = "Crest terkunci!"
        }
        updateSlopeMetrics()
    }

    private func updateSlopeMetrics() {
        guard let a = toePoint, let b = crestPoint else { return }
        let dx = Double(b.x - a.x)
        let dz = Double(b.z - a.z)
        let dy = abs(Double(b.y - a.y))
        let run = hypot(dx, dz)
        benchHeightM = dy
        benchRunM = run
        slopeAngleDeg = run > 0.01 ? atan2(dy, run) * 180.0 / .pi : 90.0
        statusLine = String(format: "Slope %.1f° • Tinggi %.2f m", slopeAngleDeg ?? 0, dy)
    }

    func recomputeStockpileVolume() {
        var worldPts: [SIMD3<Float>] = []
        for anchor in meshAnchors.values {
            let geom = anchor.geometry
            let vSource = geom.vertices
            let stride = vSource.stride
            let offset = vSource.offset
            let count = vSource.count
            let ptr = vSource.buffer.contents()
            let step = max(1, count / 400)
            for i in Swift.stride(from: 0, to: count, by: step) {
                let vPtr = ptr.advanced(by: offset + i * stride).assumingMemoryBound(to: SIMD3<Float>.self)
                let local = vPtr.pointee
                let w = anchor.transform * SIMD4<Float>(local.x, local.y, local.z, 1)
                worldPts.append(SIMD3<Float>(w.x, w.y, w.z))
            }
        }
        scannedVertexCount = worldPts.count
        guard worldPts.count >= 20 else {
            statusLine = hasLidar ? "Mesh belum cukup — sapukan kamera di sekitar tumpukan" : "Perangkat ini tanpa LiDAR — gunakan mode Kemiringan Bench"
            return
        }

        // Grid-based integration above base plane (10th percentile Y = ground floor)
        let sortedY = worldPts.map(\.y).sorted()
        let baseY = sortedY[max(0, sortedY.count / 10)]
        let maxY = sortedY.last ?? baseY
        let cell: Float = 0.20 // 20 cm voxel cell
        var cellMaxH: [Int64: Float] = [:]
        for p in worldPts {
            let h = p.y - baseY
            if h <= 0.08 { continue }
            let gx = Int64(floor(p.x / cell))
            let gz = Int64(floor(p.z / cell))
            let key = (gx << 32) ^ (gz & 0xFFFFFFFF)
            if let prev = cellMaxH[key] {
                if h > prev { cellMaxH[key] = h }
            } else {
                cellMaxH[key] = h
            }
        }
        let cellArea = Double(cell * cell)
        var vol = 0.0
        for h in cellMaxH.values { vol += Double(h) * cellArea }
        stockpileAreaM2 = Double(cellMaxH.count) * cellArea
        stockpileMaxHeightM = Double(max(0, maxY - baseY))
        stockpileVolumeM3 = vol
        statusLine = String(format: "Estimasi Stockpile: %.2f m³ (Luas %.1f m²)", vol, stockpileAreaM2)
    }

    func resetMeasurements() {
        toePoint = nil
        crestPoint = nil
        slopeAngleDeg = nil
        benchHeightM = nil
        benchRunM = nil
        stockpileVolumeM3 = 0
        stockpileAreaM2 = 0
        stockpileMaxHeightM = 0
        statusLine = "Pengukuran direset"
    }

    func hasSaveableResult(mode: LidarScanMode) -> Bool {
        mode == .benchSlope ? (slopeAngleDeg != nil) : (stockpileVolumeM3 > 0.01)
    }

    func buildSummary(mode: LidarScanMode) -> String {
        if mode == .benchSlope {
            return String(format: "LiDAR Bench Slope: %.1f° | Tinggi: %.2f m | Jarak Datar: %.2f m",
                          slopeAngleDeg ?? 0, benchHeightM ?? 0, benchRunM ?? 0)
        } else {
            return String(format: "LiDAR Stockpile: Est. Volume %.2f m³ | Luas %.1f m² | Tinggi Maks %.2f m",
                          stockpileVolumeM3, stockpileAreaM2, stockpileMaxHeightM)
        }
    }

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        for a in anchors {
            if let m = a as? ARMeshAnchor { meshAnchors[m.identifier] = m }
        }
        DispatchQueue.main.async {
            self.scannedVertexCount = self.meshAnchors.values.reduce(0) { $0 + $1.geometry.vertices.count }
        }
    }

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        for a in anchors {
            if let m = a as? ARMeshAnchor { meshAnchors[m.identifier] = m }
        }
    }
}

private struct LidarARViewRepresentable: UIViewRepresentable {
    let controller: LidarScannerController

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.session.delegate = controller
        view.automaticallyUpdatesLighting = true
        controller.arView = view

        let config = ARWorldTrackingConfiguration()
        config.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
            view.debugOptions = [.showFeaturePoints]
        }
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {}

    static func dismantleUIView(_ uiView: ARSCNView, coordinator: ()) {
        uiView.session.pause()
    }
}
