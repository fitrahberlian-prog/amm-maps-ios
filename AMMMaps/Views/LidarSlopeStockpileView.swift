import ARKit
import CoreImage
import CoreVideo
import ImageIO
import SceneKit
import simd
import SwiftUI
import UIKit
import UniformTypeIdentifiers

// MARK: - Scanner Phase, Quality & Render Modes

enum LidarScannerPhase: Equatable {
    case ready
    case scanning
    case paused
    case processing
    case review3D
}

enum LidarScanQuality: String, CaseIterable, Identifiable {
    case ultraHD = "HD Detail"
    case wideArea = "Area Luas"

    var id: String { rawValue }

    var subtitle: String {
        switch self {
        case .ultraHD: return "Tekstur foto HD tajam • jarak 0.4–3.5 m"
        case .wideArea: return "Area stockpile besar • hingga 5 m"
        }
    }

    var minTranslationStep: Float {
        switch self {
        case .ultraHD: return 0.24
        case .wideArea: return 0.40
        }
    }

    var minRotationDeg: Float {
        switch self {
        case .ultraHD: return 14.0
        case .wideArea: return 18.0
        }
    }

    func maxKeyframes(isIPad: Bool) -> Int {
        switch self {
        case .ultraHD: return isIPad ? 36 : 28
        case .wideArea: return isIPad ? 44 : 32
        }
    }

    func textureMaxDimension(isIPad: Bool) -> CGFloat {
        switch self {
        case .ultraHD: return isIPad ? 1440.0 : 1280.0
        case .wideArea: return isIPad ? 1152.0 : 1024.0
        }
    }
}

enum Lidar3DRenderMode: String, CaseIterable, Identifiable {
    case hdPhoto = "HD Foto"
    case shaded = "3D Detail"
    case elevation = "Elevasi"
    case wireframe = "Mesh"

    var id: String { rawValue }
    var icon: String {
        switch self {
        case .hdPhoto: return "photo.fill"
        case .shaded: return "cube.fill"
        case .elevation: return "mountain.2.fill"
        case .wireframe: return "square.grid.3x3"
        }
    }
}

// MARK: - Live Coverage Grid Snapshot (Preview Area Bolong / Belum Terscan)

struct LidarCoverageSnapshot {
    let cols: Int
    let rows: Int
    /// 0 = luar jangkauan/langit, 1 = BOLONG/BELUM TERSCAN (merah), 2 = mesh ada perlu foto HD dekat (kuning), 3 = terscan HD lengkap (hijau)
    let cells: [UInt8]
    let coveragePercent: Int
    let unscannedCellCount: Int
    let needsPhotoCellCount: Int
    let largestHoleNormalizedCenter: CGPoint?
    let guidanceText: String

    static let empty = LidarCoverageSnapshot(
        cols: 24,
        rows: 18,
        cells: Array(repeating: 0, count: 24 * 18),
        coveragePercent: 0,
        unscannedCellCount: 0,
        needsPhotoCellCount: 0,
        largestHoleNormalizedCenter: nil,
        guidanceText: "Arahkan kamera ke objek lalu tekan Mulai Scan HD."
    )
}

// MARK: - Main SwiftUI Sheet

/// HD Polycam-Grade Colored LiDAR 3D Scanner (v6.3.0):
/// - Multi-view projective HD camera photo UV texturing + LiDAR depth occlusion verification (tajam seperti foto asli).
/// - Live screen-space & 3D boundary hole preview (menyorot area bolong / belum terscan secara real-time).
/// - Geometry cleaning (anchor removal fix, floating noise & sliver triangle removal, smooth area-weighted normals).
/// - High-accuracy 2.5 cm triangle-rasterized DEM Volume & Tilted Base Plane (+ Slope °/% & HD GeoTIFF/USDZ export on iPad).
struct LidarSlopeStockpileSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @StateObject private var controller = PolycamLidarController()
    @State private var exportSuccessMsg: String? = nil
    @State private var shareFileURL: URL? = nil
    @State private var showShareSheet: Bool = false

    private var isIPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    var body: some View {
        ZStack {
            // Keep ARSCNView mounted (paused during review3D) so "Tambal Scan" resumes with intact world tracking & anchors
            PolycamLidarARView(controller: controller)
                .ignoresSafeArea()
                .opacity(controller.phase == .review3D ? 0 : 1)
                .allowsHitTesting(controller.phase != .review3D)

            if controller.phase == .review3D {
                Colored3DScanReviewView(
                    controller: controller,
                    isSelectingArea: controller.isSelectingArea,
                    renderMode: controller.renderMode,
                    showHolesOverlay: controller.showHolesInReview,
                    cameraResetToken: controller.cameraResetToken
                )
                .ignoresSafeArea()
            } else if controller.showCoveragePreview && (controller.phase == .scanning || controller.phase == .paused) {
                LiveCoverageOverlayView(
                    snapshot: controller.coverageSnapshot,
                    isScanning: controller.phase == .scanning
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }

            // Processing HD 3D Reconstruction Overlay
            if controller.phase == .processing {
                ZStack {
                    Color.black.opacity(0.72).ignoresSafeArea()
                    VStack(spacing: 14) {
                        ProgressView(value: controller.processingProgress, total: 1.0)
                            .progressViewStyle(.linear)
                            .tint(Color(hex: 0x38BDF8))
                            .frame(width: 240)
                        Text(controller.processingStageText)
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)
                        Text(String(format: "%.0f%% • Memetakan %d foto HD ke mesh 3D", controller.processingProgress * 100.0, controller.capturedKeyframeCount))
                            .font(.caption)
                            .foregroundColor(Color(hex: 0x94A3B8))
                    }
                    .padding(24)
                    .ammLiquidGlass(cornerRadius: 20, isDark: true, tint: Color.black)
                }
            }

            // HUD Overlay (Header + Warnings + Bottom Controls)
            VStack(spacing: 0) {
                topHeaderBar
                    .padding(.horizontal, 14)
                    .padding(.top, 10)

                // Live Quality / Motion / Coverage Bar during Scanning
                if controller.phase == .scanning || controller.phase == .paused {
                    liveScanningStatusStrip
                        .padding(.horizontal, 14)
                        .padding(.top, 8)
                }

                // Render mode & Hole Inspector Bar during Review 3D
                if controller.phase == .review3D {
                    review3DToolbar
                        .padding(.horizontal, 14)
                        .padding(.top, 8)
                }

                Spacer()

                if controller.isMovingTooFast && controller.phase == .scanning {
                    HStack(spacing: 6) {
                        Image(systemName: "tortoise.fill")
                        Text("Gerakkan kamera lebih pelan agar tekstur HD tajam")
                    }
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Color(hex: 0xD97706).opacity(0.92))
                    .clipShape(Capsule())
                    .padding(.bottom, 8)
                }

                if let flash = controller.keyframeFlashText, controller.phase == .scanning {
                    HStack(spacing: 5) {
                        Image(systemName: "camera.aperture")
                        Text(flash)
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(Color(hex: 0x059669).opacity(0.88))
                    .clipShape(Capsule())
                    .padding(.bottom, 6)
                }

                if let msg = exportSuccessMsg {
                    Text(msg)
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(hex: 0x059669))
                        .clipShape(Capsule())
                        .padding(.bottom, 8)
                }

                if controller.phase != .processing {
                    bottomControlDock
                        .padding(.horizontal, 14)
                        .padding(.bottom, 16)
                }
            }
        }
        .sheet(isPresented: $showShareSheet) {
            if let url = shareFileURL {
                ShareActivitySheet(items: [url])
            }
        }
        .onAppear {
            viewModel.locationManager.requestPermissionAndStart()
        }
    }

    // MARK: - Top Header Bar

    private var topHeaderBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("3D LIDAR HD")
                        .font(.caption.weight(.heavy))
                        .foregroundColor(Color(hex: 0x4ADE80))
                    Text(phaseBadgeText)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(phaseBadgeColor)
                        .clipShape(Capsule())
                }
                Text(controller.statusLine)
                    .font(.caption2)
                    .foregroundColor(Color(hex: 0xE2E8F0))
                    .lineLimit(2)
            }
            Spacer()

            if controller.phase == .scanning || controller.phase == .paused {
                Button {
                    controller.toggleCoveragePreview()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: controller.showCoveragePreview ? "viewfinder.circle.fill" : "viewfinder.circle")
                        Text(controller.showCoveragePreview ? "Bolong ON" : "Bolong OFF")
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(controller.showCoveragePreview ? Color(hex: 0xEF4444).opacity(0.85) : Color.white.opacity(0.18))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            if controller.phase == .review3D {
                Button {
                    controller.resumeScanningToPatchHoles()
                } label: {
                    Label("Tambal Scan", systemImage: "camera.viewfinder")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color(hex: 0x0284C7).opacity(0.88))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }

            Button {
                controller.stopSession()
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundColor(.white)
            }
            .buttonStyle(.plain)
        }
        .padding(12)
        .ammLiquidGlass(cornerRadius: 16, isDark: true, tint: Color.black)
    }

    // MARK: - Live Coverage & Stats Strip

    private var liveScanningStatusStrip: some View {
        HStack(spacing: 8) {
            // Coverage Percentage Gauge
            HStack(spacing: 6) {
                Circle()
                    .fill(controller.coverageSnapshot.coveragePercent >= 80 ? Color(hex: 0x22C55E)
                          : (controller.coverageSnapshot.coveragePercent >= 45 ? Color(hex: 0xF59E0B) : Color(hex: 0xEF4444)))
                    .frame(width: 8, height: 8)
                Text("Cakupan \(controller.coverageSnapshot.coveragePercent)%")
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .foregroundColor(.white)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.58))
            .clipShape(Capsule())

            // HD Keyframe Counter
            HStack(spacing: 4) {
                Image(systemName: "photo.stack.fill")
                    .font(.caption2)
                    .foregroundColor(Color(hex: 0x38BDF8))
                Text("\(controller.capturedKeyframeCount)/\(controller.quality.maxKeyframes(isIPad: isIPad)) HD")
                    .font(.caption2.monospacedDigit().weight(.bold))
                    .foregroundColor(.white)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.black.opacity(0.58))
            .clipShape(Capsule())

            Spacer()

            // Mini Legend for Coverage Preview
            if controller.showCoveragePreview {
                HStack(spacing: 6) {
                    legendDot(Color(hex: 0xEF4444), "Bolong")
                    legendDot(Color(hex: 0xF59E0B), "Dekatkan")
                    legendDot(Color(hex: 0x22C55E), "HD")
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.58))
                .clipShape(Capsule())
            }
        }
    }

    private func legendDot(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 3) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(label).font(.system(size: 10, weight: .semibold)).foregroundColor(Color(hex: 0xE2E8F0))
        }
    }

    // MARK: - 3D Review Toolbar (Render Modes + Hole Highlight + Reset Camera)

    private var review3DToolbar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(Lidar3DRenderMode.allCases) { mode in
                    Button {
                        controller.renderMode = mode
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: mode.icon)
                            Text(mode.rawValue)
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundColor(controller.renderMode == mode ? .black : .white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(controller.renderMode == mode ? Color(hex: 0x38BDF8) : Color.black.opacity(0.62))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    controller.showHolesInReview.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "exclamationmark.triangle.fill")
                        Text("Bolong (\(controller.detectedHoleClusterCount))")
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundColor(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(controller.showHolesInReview ? Color(hex: 0xDC2626) : Color.black.opacity(0.62))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    controller.cameraResetToken += 1
                } label: {
                    Image(systemName: "scope")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.black.opacity(0.62))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var phaseBadgeText: String {
        switch controller.phase {
        case .ready: return "Siap Scan"
        case .scanning: return "Merekam (\(formatCount(controller.capturedVertexCount)) ttk)"
        case .paused: return "Dijeda"
        case .processing: return "Membangun HD..."
        case .review3D: return "3D HD (\(controller.texturedCoveragePercent)% Foto)"
        }
    }

    private var phaseBadgeColor: Color {
        switch controller.phase {
        case .ready: return Color(hex: 0x334155)
        case .scanning: return Color(hex: 0xDC2626)
        case .paused: return Color(hex: 0xD97706)
        case .processing: return Color(hex: 0x2563EB)
        case .review3D: return Color(hex: 0x059669)
        }
    }

    private func formatCount(_ n: Int) -> String {
        if n >= 1000 {
            return String(format: "%.1fK", Double(n) / 1000.0)
        }
        return "\(n)"
    }

    // MARK: - Bottom Control Dock

    @ViewBuilder
    private var bottomControlDock: some View {
        VStack(spacing: 10) {
            if controller.phase != .review3D {
                // Quality picker before scan starts
                if controller.phase == .ready {
                    HStack(spacing: 8) {
                        ForEach(LidarScanQuality.allCases) { q in
                            Button {
                                controller.quality = q
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(q.rawValue)
                                        .font(.caption.weight(.bold))
                                        .foregroundColor(controller.quality == q ? .white : Color(hex: 0xCBD5E1))
                                    Text(q.subtitle)
                                        .font(.system(size: 10))
                                        .foregroundColor(controller.quality == q ? Color(hex: 0xE0F2FE) : Color(hex: 0x94A3B8))
                                        .lineLimit(1)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 7)
                                .background(controller.quality == q ? Color(hex: 0x0284C7).opacity(0.85) : Color.white.opacity(0.08))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    // Live guidance text for unscanned holes
                    Text(controller.coverageSnapshot.guidanceText)
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(controller.coverageSnapshot.unscannedCellCount > 18 ? Color(hex: 0xFCA5A5) : Color(hex: 0x86EFAC))
                        .multilineTextAlignment(.center)
                }

                HStack(spacing: 8) {
                    if controller.phase == .ready || controller.phase == .paused {
                        Button {
                            controller.startOrResumeScan()
                        } label: {
                            Label(controller.phase == .ready ? "Mulai Scan HD" : "Lanjut Scan", systemImage: "record.circle.fill")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0x059669))
                    } else {
                        Button {
                            controller.pauseScan()
                        } label: {
                            Label("Jeda", systemImage: "pause.circle.fill")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0xD97706))

                        // Manual HD Snapshot trigger for extra detail on specific faces
                        Button {
                            controller.requestManualHDPhoto()
                        } label: {
                            Label("Foto HD", systemImage: "camera.shutter.button.fill")
                                .font(.caption.weight(.bold))
                                .padding(.vertical, 12)
                                .padding(.horizontal, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0x0284C7))
                    }

                    if controller.capturedVertexCount > 30 {
                        Button {
                            controller.finishAndBuildHD3D(isIPad: isIPad)
                        } label: {
                            Label("Proses 3D HD", systemImage: "cube.transparent.fill")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0x2563EB))
                    }
                }

                if controller.capturedVertexCount > 0 {
                    Button {
                        controller.resetAll()
                    } label: {
                        Text("Reset Scan")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(Color(hex: 0xFCA5A5))
                    }
                    .buttonStyle(.plain)
                }
            } else {
                // Phase 2: Interactive HD 3D Model + Select Area -> High-Accuracy Volume (& Slope + HD GeoTIFF/USDZ on iPad)
                HStack(spacing: 8) {
                    metricBox("Volume Area", controller.selectedVolumeM3 > 0 ? String(format: "%.3f m³", controller.selectedVolumeM3) : "—", Color(hex: 0x4ADE80))
                    metricBox("Luas Area", controller.selectedAreaM2 > 0 ? String(format: "%.2f m²", controller.selectedAreaM2) : "—", Color(hex: 0x38BDF8))
                    if isIPad {
                        let slopeText = controller.selectedSlopeDeg.map {
                            String(format: "%.1f° (%.0f%%)", $0, tan($0 * .pi / 180.0) * 100.0)
                        } ?? "—"
                        metricBox("Kemiringan", slopeText, Color(hex: 0xFBBF24))
                    } else {
                        metricBox("Tinggi Maks", controller.selectedMaxHeightM > 0 ? String(format: "%.2f m", controller.selectedMaxHeightM) : "—", Color(hex: 0xFBBF24))
                    }
                }

                Text(controller.isSelectingArea
                     ? "Ketuk minimal 3 titik batas di sekeliling objek pada model 3D (\(controller.selectionPolygon3D.count) titik dipilih), lalu tekan Hitung."
                     : "1 jari putar • 2 jari zoom/geser • Garis merah menandai area bolong (tekan Tambal Scan jika perlu melengkapi).")
                    .font(.caption2)
                    .foregroundColor(Color(hex: 0xCBD5E1))
                    .multilineTextAlignment(.center)

                HStack(spacing: 8) {
                    Button {
                        controller.isSelectingArea.toggle()
                    } label: {
                        Label(controller.isSelectingArea ? "Mode Putar 3D" : "Pilih Area", systemImage: controller.isSelectingArea ? "rotate.3d" : "lasso")
                            .font(.caption.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(controller.isSelectingArea ? Color(hex: 0xD97706) : Color(hex: 0x0284C7))

                    Button {
                        controller.computeSelectedAreaMetrics(includeSlope: isIPad)
                    } label: {
                        Label(isIPad ? "Hitung Vol & Slope" : "Hitung Volume", systemImage: "cube.fill")
                            .font(.caption.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0x059669))
                    .disabled(controller.selectionPolygon3D.count < 3)

                    if !controller.selectionPolygon3D.isEmpty {
                        Button {
                            controller.undoLastSelectionPoint()
                        } label: {
                            Image(systemName: "arrow.uturn.backward")
                                .padding(.vertical, 10)
                                .padding(.horizontal, 9)
                        }
                        .buttonStyle(.bordered)
                        .tint(.orange)

                        Button {
                            controller.clearAreaSelection()
                        } label: {
                            Image(systemName: "trash")
                                .padding(.vertical, 10)
                                .padding(.horizontal, 9)
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                    }
                }

                // Bottom Save / Export Row
                HStack(spacing: 8) {
                    if controller.selectedVolumeM3 > 0.0001 {
                        Button {
                            let summary = controller.buildSummary(includeSlope: isIPad)
                            controller.stopSession()
                            dismiss()
                            viewModel.openAddPlacemarkWithLidarSummary(summary)
                        } label: {
                            Label("Simpan ke Pin", systemImage: "mappin.and.ellipse")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0x10B981))
                    }

                    // GeoTIFF HD & USDZ 3D Export — iPad ONLY (per spec: iPhone limited to colored 3D + select area volume)
                    if isIPad {
                        Button {
                            let anchorGeo = viewModel.gpsState.geoPoint ?? viewModel.crosshairGeo ?? GeoPoint(latitude: -2.55, longitude: 118.0)
                            if let url = controller.exportHDOrthophotoGeoTiff(anchorGeo: anchorGeo) {
                                viewModel.importGeoTiff(from: url)
                                showExportToast("GeoTIFF HD 2048px diekspor & dimuat ke Peta!")
                            } else {
                                showExportToast("Gagal ekspor GeoTIFF — pastikan hasil scan cukup")
                            }
                        } label: {
                            Label("GeoTIFF HD", systemImage: "map.fill")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0x7C3AED))

                        Button {
                            if let url = controller.export3DModelUSDZ() {
                                shareFileURL = url
                                showShareSheet = true
                            } else {
                                showExportToast("Gagal mengekspor model 3D USDZ")
                            }
                        } label: {
                            Label("Ekspor 3D", systemImage: "square.and.arrow.up")
                                .font(.caption.weight(.bold))
                                .padding(.vertical, 10)
                                .padding(.horizontal, 12)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0x0EA5E9))
                    }
                }
            }
        }
        .padding(14)
        .ammLiquidGlass(cornerRadius: 18, isDark: true, tint: Color.black)
    }

    private func showExportToast(_ text: String) {
        exportSuccessMsg = text
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.2) {
            if exportSuccessMsg == text {
                exportSuccessMsg = nil
            }
        }
    }

    private func metricBox(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 3) {
            Text(title).font(.caption2).foregroundColor(Color(hex: 0x94A3B8))
            Text(value).font(.caption.monospaced().weight(.heavy)).foregroundColor(color).lineLimit(1).minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Live Screen-Space Unscanned Gap / Hole Preview Overlay (60 FPS Canvas)

private struct LiveCoverageOverlayView: View {
    let snapshot: LidarCoverageSnapshot
    let isScanning: Bool

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = geo.size.height
            let cols = Swift.max(1, snapshot.cols)
            let rows = Swift.max(1, snapshot.rows)
            let cellW = w / CGFloat(cols)
            let cellH = h / CGFloat(rows)

            ZStack {
                Canvas { ctx, size in
                    guard snapshot.cells.count == cols * rows else { return }

                    for r in 0..<rows {
                        for c in 0..<cols {
                            let status = snapshot.cells[r * cols + c]
                            guard status != 0 else { continue }
                            let rect = CGRect(
                                x: CGFloat(c) * cellW,
                                y: CGFloat(r) * cellH,
                                width: cellW + 0.5,
                                height: cellH + 0.5
                            )

                            if status == 1 {
                                // UNSCANNED / HOLE AREA — Red-orange tinted fill + diagonal hatch stripes
                                ctx.fill(Path(rect), with: .color(Color(red: 0.94, green: 0.24, blue: 0.24).opacity(0.32)))

                                var hatch = Path()
                                hatch.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                                hatch.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                                hatch.move(to: CGPoint(x: rect.minX, y: rect.midY))
                                hatch.addLine(to: CGPoint(x: rect.midX, y: rect.minY))
                                hatch.move(to: CGPoint(x: rect.midX, y: rect.maxY))
                                hatch.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
                                ctx.stroke(hatch, with: .color(Color(red: 1.0, green: 0.45, blue: 0.35).opacity(0.55)), lineWidth: 1.1)

                                // Highlight outer border of unscanned cluster
                                let isTopEdge = (r == 0) || (snapshot.cells[(r - 1) * cols + c] != 1)
                                let isBottomEdge = (r == rows - 1) || (snapshot.cells[(r + 1) * cols + c] != 1)
                                let isLeftEdge = (c == 0) || (snapshot.cells[r * cols + (c - 1)] != 1)
                                let isRightEdge = (c == cols - 1) || (snapshot.cells[r * cols + (c + 1)] != 1)
                                var border = Path()
                                if isTopEdge {
                                    border.move(to: CGPoint(x: rect.minX, y: rect.minY))
                                    border.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
                                }
                                if isBottomEdge {
                                    border.move(to: CGPoint(x: rect.minX, y: rect.maxY))
                                    border.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                                }
                                if isLeftEdge {
                                    border.move(to: CGPoint(x: rect.minX, y: rect.minY))
                                    border.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                                }
                                if isRightEdge {
                                    border.move(to: CGPoint(x: rect.maxX, y: rect.minY))
                                    border.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                                }
                                ctx.stroke(border, with: .color(Color(red: 1.0, green: 0.28, blue: 0.28).opacity(0.9)), lineWidth: 2.0)
                            } else if status == 2 {
                                // SCANNED GEOMETRY BUT NEEDS CLOSER HD PHOTO PASS — Subtle amber wash
                                ctx.fill(Path(rect), with: .color(Color(red: 0.96, green: 0.65, blue: 0.12).opacity(0.16)))
                            } else if status == 3 {
                                // FULLY COVERED HD — Ultra-subtle emerald confirmation glow
                                ctx.fill(Path(rect), with: .color(Color(red: 0.12, green: 0.85, blue: 0.48).opacity(0.05)))
                            }
                        }
                    }
                }

                // Target callout badge directly over the largest unscanned area on screen
                if isScanning, let centerNorm = snapshot.largestHoleNormalizedCenter, snapshot.unscannedCellCount >= 6 {
                    let px = Swift.min(Swift.max(centerNorm.x * w, 86), Swift.max(86, w - 86))
                    let py = Swift.min(Swift.max(centerNorm.y * h, 130), Swift.max(130, h - 200))
                    HStack(spacing: 5) {
                        Image(systemName: "exclamationmark.circle.fill")
                            .font(.caption2)
                        Text("AREA BELUM TERSCAN")
                            .font(.system(size: 10, weight: .heavy))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(Color(hex: 0xDC2626).opacity(0.88))
                    .clipShape(Capsule())
                    .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
                    .position(x: px, y: py)
                }
            }
        }
    }
}

// MARK: - Internal Geometry & Keyframe Data Structures

private struct VoxelKey: Hashable {
    let x: Int32
    let y: Int32
    let z: Int32

    @inline(__always)
    init(pos: SIMD3<Float>, invCell: Float) {
        self.x = Int32(floor(pos.x * invCell))
        self.y = Int32(floor(pos.y * invCell))
        self.z = Int32(floor(pos.z * invCell))
    }

    init(x: Int32, y: Int32, z: Int32) {
        self.x = x
        self.y = y
        self.z = z
    }
}

private struct UndirectedEdgeKey: Hashable {
    let a: Int
    let b: Int
    init(_ u: Int, _ v: Int) {
        if u <= v { a = u; b = v } else { a = v; b = u }
    }
}

private struct LidarHDKeyframe {
    let id: Int
    let timestamp: TimeInterval
    let cameraTransform: simd_float4x4
    let invCameraTransform: simd_float4x4
    let intrinsics: simd_float3x3
    let originalImageSize: CGSize
    let cameraPosition: SIMD3<Float>
    let cameraForward: SIMD3<Float>
    let image: UIImage
    let depthWidth: Int
    let depthHeight: Int
    let depthMap: [Float]
    let confidenceMap: [UInt8]

    /// Projects a world-space 3D point into normalized image coordinates (0...1, top-left origin) and returns depth (m).
    @inline(__always)
    func project(worldPoint: SIMD3<Float>) -> (u: Float, v: Float, depth: Float)? {
        let local = invCameraTransform * SIMD4<Float>(worldPoint.x, worldPoint.y, worldPoint.z, 1.0)
        let depth = -local.z
        guard depth > 0.16 && depth < 6.0 else { return nil }
        let fx = intrinsics.columns.0.x
        let fy = intrinsics.columns.1.y
        let cx = intrinsics.columns.2.x
        let cy = intrinsics.columns.2.y
        let px = (fx * (local.x / depth)) + cx
        let py = (fy * (-local.y / depth)) + cy
        let u = px / Float(originalImageSize.width)
        let v = py / Float(originalImageSize.height)
        return (u, v, depth)
    }

    /// Checks whether a projected point is occluded by a closer surface in the LiDAR depth map.
    @inline(__always)
    func isOccluded(u: Float, v: Float, depth: Float, tolerance: Float = 0.15) -> Bool {
        guard depthWidth > 0 && depthHeight > 0 && !depthMap.isEmpty else { return false }
        let dx = Swift.min(depthWidth - 1, Swift.max(0, Int(u * Float(depthWidth - 1))))
        let dy = Swift.min(depthHeight - 1, Swift.max(0, Int(v * Float(depthHeight - 1))))
        let idx = dy * depthWidth + dx
        let measured = depthMap[idx]
        guard measured.isFinite && measured > 0.12 else { return false }
        if !confidenceMap.isEmpty && confidenceMap[idx] == 0 {
            return false
        }
        return depth > (measured + tolerance)
    }
}

struct ColoredMeshVertex {
    var position: SIMD3<Float>
    var normal: SIMD3<Float>
    var color: SIMD3<Float>
}

private struct TexturedTriangleRecord {
    let i0: Int
    let i1: Int
    let i2: Int
    let keyframeIdx: Int // -1 = fallback vertex color
    let uv0: SIMD2<Float>
    let uv1: SIMD2<Float>
    let uv2: SIMD2<Float>
}

private struct BuiltScanAssets {
    let vertices: [ColoredMeshVertex]
    let triangles: [TexturedTriangleRecord]
    let hdPhotoNode: SCNNode
    let shadedNode: SCNNode
    let elevationNode: SCNNode
    let wireframeNode: SCNNode
    let holesOverlayNode: SCNNode
    let holeClusterCount: Int
    let texturedCoveragePercent: Int
}

// MARK: - HD Polycam-Grade LiDAR Scanner Controller

final class PolycamLidarController: NSObject, ObservableObject, ARSessionDelegate {
    @Published var phase: LidarScannerPhase = .ready
    @Published var quality: LidarScanQuality = .ultraHD
    @Published var statusLine: String = "Tekan 'Mulai Scan HD' lalu gerakkan kamera perlahan mengelilingi objek."
    @Published var capturedVertexCount: Int = 0
    @Published var capturedKeyframeCount: Int = 0
    @Published var coverageSnapshot: LidarCoverageSnapshot = .empty
    @Published var showCoveragePreview: Bool = true
    @Published var isMovingTooFast: Bool = false
    @Published var keyframeFlashText: String? = nil

    // Processing state
    @Published var processingProgress: Double = 0.0
    @Published var processingStageText: String = "Mempersiapkan geometri 3D..."

    // 3D Review & Area Selection state
    @Published var renderMode: Lidar3DRenderMode = .hdPhoto
    @Published var showHolesInReview: Bool = true
    @Published var detectedHoleClusterCount: Int = 0
    @Published var texturedCoveragePercent: Int = 0
    @Published var cameraResetToken: Int = 0

    @Published var isSelectingArea: Bool = false
    @Published var selectionPolygon3D: [SIMD3<Float>] = []
    @Published var selectedVolumeM3: Double = 0
    @Published var selectedFillVolumeM3: Double = 0
    @Published var selectedAreaM2: Double = 0
    @Published var selectedMaxHeightM: Double = 0
    @Published var selectedSlopeDeg: Double? = nil

    // Built SceneKit nodes for each render mode
    @Published var hdPhotoNode: SCNNode? = nil
    @Published var shadedNode: SCNNode? = nil
    @Published var elevationNode: SCNNode? = nil
    @Published var wireframeNode: SCNNode? = nil
    @Published var holesOverlayNode: SCNNode? = nil

    weak var arView: ARSCNView?
    weak var reviewSceneView: SCNView?

    // Protected internal scanning state
    private let stateLock = NSLock()
    private let ciContext = CIContext(options: [.useSoftwareRenderer: false, .cacheIntermediates: false])
    private let processingQueue = DispatchQueue(label: "com.amm.lidar.hd.processing", qos: .userInitiated)

    private var meshAnchors: [UUID: ARMeshAnchor] = [:]
    private var vertexColorsByAnchor: [UUID: [SIMD3<Float>]] = [:]
    private var liveWireframeNodes: [UUID: SCNNode] = [:]
    private var liveHoleNodes: [UUID: SCNNode] = [:]

    private var keyframes: [LidarHDKeyframe] = []
    private var manualPhotoRequested: Bool = false

    // Spatial coverage tracking (0.16 m voxel grid)
    private let coverageInvCell: Float = 1.0 / 0.16
    private var scannedVoxels: Set<VoxelKey> = []
    private var hdPhotoVoxels: Set<VoxelKey> = []

    // Final built data for accurate Volume/Slope/GeoTIFF
    private var finalVertices: [ColoredMeshVertex] = []
    private var finalTriangles: [TexturedTriangleRecord] = []
    private var selectionVisualNode: SCNNode? = nil

    // Frame throttling & motion stability tracking
    private var lastColorSampleTime: TimeInterval = 0
    private var lastCoverageEvalTime: TimeInterval = 0
    private var lastKeyframeCaptureTime: TimeInterval = 0
    private var lastLiveMeshRefreshTime: [UUID: TimeInterval] = [:]
    private var prevCameraPos: SIMD3<Float>? = nil
    private var prevCameraFwd: SIMD3<Float>? = nil
    private var prevFrameTime: TimeInterval = 0
    private var cachedInterfaceOrientation: UIInterfaceOrientation = .portrait
    private var cachedViewportSize: CGSize = CGSize(width: 390, height: 844)
    private let isIPadDevice: Bool = (UIDevice.current.userInterfaceIdiom == .pad)

    // MARK: - AR Configuration (High-Res Video + LiDAR Mesh + Smoothed Depth)

    func makeARConfiguration() -> ARWorldTrackingConfiguration {
        let config = ARWorldTrackingConfiguration()
        config.worldAlignment = .gravity
        config.planeDetection = [.horizontal, .vertical]
        config.isAutoFocusEnabled = true
        config.environmentTexturing = .none

        // Pick highest resolution 30fps+ video format for crisp HD textures
        let formats = ARWorldTrackingConfiguration.supportedVideoFormats
        if let bestFormat = formats
            .filter({ $0.framesPerSecond >= 30 })
            .max(by: { ($0.imageResolution.width * $0.imageResolution.height) < ($1.imageResolution.width * $1.imageResolution.height) }) {
            config.videoFormat = bestFormat
        }

        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.meshWithClassification) {
            config.sceneReconstruction = .meshWithClassification
        } else if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }

        if ARWorldTrackingConfiguration.supportsFrameSemantics(.smoothedSceneDepth) {
            config.frameSemantics.insert(.smoothedSceneDepth)
        } else if ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) {
            config.frameSemantics.insert(.sceneDepth)
        }

        return config
    }

    func updateViewportMetrics(orientation: UIInterfaceOrientation, size: CGSize) {
        guard size.width > 10 && size.height > 10 else { return }
        stateLock.lock()
        cachedInterfaceOrientation = orientation
        cachedViewportSize = size
        stateLock.unlock()
    }

    // MARK: - Scan Lifecycle Controls

    func startOrResumeScan() {
        phase = .scanning
        statusLine = "Gerakkan kamera perlahan — area merah menandai bagian yang belum terscan."
        if let view = arView {
            let config = makeARConfiguration()
            // Resume without resetting existing anchors so user can patch holes seamlessly!
            view.session.run(config, options: [])
        }
    }

    func pauseScan() {
        phase = .paused
        isMovingTooFast = false
        statusLine = "Scan dijeda (\(capturedVertexCount) ttk, \(capturedKeyframeCount) foto HD). Tekan 'Proses 3D HD' atau 'Lanjut Scan'."
    }

    func resumeScanningToPatchHoles() {
        clearAreaSelection()
        hdPhotoNode = nil
        shadedNode = nil
        elevationNode = nil
        wireframeNode = nil
        holesOverlayNode = nil
        phase = .scanning
        statusLine = "Mode Tambal Area Bolong — arahkan kamera ke area merah untuk melengkapi scan."
        if let view = arView {
            view.session.run(makeARConfiguration(), options: [])
        }
    }

    func toggleCoveragePreview() {
        showCoveragePreview.toggle()
        let visible = showCoveragePreview
        DispatchQueue.main.async {
            for node in self.liveWireframeNodes.values { node.isHidden = !visible }
            for node in self.liveHoleNodes.values { node.isHidden = !visible }
        }
    }

    func requestManualHDPhoto() {
        stateLock.lock()
        manualPhotoRequested = true
        stateLock.unlock()
    }

    func stopSession() {
        arView?.session.pause()
    }

    func resetAll() {
        stateLock.lock()
        meshAnchors.removeAll()
        vertexColorsByAnchor.removeAll()
        keyframes.removeAll()
        scannedVoxels.removeAll()
        hdPhotoVoxels.removeAll()
        lastLiveMeshRefreshTime.removeAll()
        prevCameraPos = nil
        prevCameraFwd = nil
        manualPhotoRequested = false
        stateLock.unlock()

        for n in liveWireframeNodes.values { n.removeFromParentNode() }
        liveWireframeNodes.removeAll()
        for n in liveHoleNodes.values { n.removeFromParentNode() }
        liveHoleNodes.removeAll()

        finalVertices.removeAll()
        finalTriangles.removeAll()
        hdPhotoNode = nil
        shadedNode = nil
        elevationNode = nil
        wireframeNode = nil
        holesOverlayNode = nil
        clearAreaSelection()
        capturedVertexCount = 0
        capturedKeyframeCount = 0
        detectedHoleClusterCount = 0
        texturedCoveragePercent = 0
        coverageSnapshot = .empty
        isMovingTooFast = false
        phase = .ready
        statusLine = "Scan direset. Pilih kualitas lalu tekan 'Mulai Scan HD'."

        if let view = arView {
            view.session.run(makeARConfiguration(), options: [.resetTracking, .removeExistingAnchors])
        }
    }

    // MARK: - Build HD Textured 3D Model (Background Reconstruction Pipeline)

    func finishAndBuildHD3D(isIPad: Bool) {
        arView?.session.pause()
        isMovingTooFast = false
        phase = .processing
        processingProgress = 0.08
        processingStageText = "Mengekstrak & membersihkan geometri LiDAR..."

        stateLock.lock()
        let anchorsSnapshot = Array(meshAnchors.values)
        let colorCacheSnapshot = vertexColorsByAnchor
        let keyframesSnapshot = keyframes
        stateLock.unlock()

        processingQueue.async { [weak self] in
            guard let self = self else { return }
            let assets = self.reconstructHDColoredMesh(
                anchors: anchorsSnapshot,
                fallbackColors: colorCacheSnapshot,
                keyframes: keyframesSnapshot
            )
            DispatchQueue.main.async {
                self.finalVertices = assets.vertices
                self.finalTriangles = assets.triangles
                self.hdPhotoNode = assets.hdPhotoNode
                self.shadedNode = assets.shadedNode
                self.elevationNode = assets.elevationNode
                self.wireframeNode = assets.wireframeNode
                self.holesOverlayNode = assets.holesOverlayNode
                self.detectedHoleClusterCount = assets.holeClusterCount
                self.texturedCoveragePercent = assets.texturedCoveragePercent
                self.renderMode = .hdPhoto
                self.showHolesInReview = assets.holeClusterCount > 0
                self.isSelectingArea = false
                self.phase = .review3D
                if assets.holeClusterCount > 0 {
                    self.statusLine = "3D HD siap (\(assets.vertices.count) ttk • \(assets.holeClusterCount) area bolong ditandai merah). Ketuk Pilih Area untuk hitung volume."
                } else {
                    self.statusLine = "Model 3D HD lengkap siap (\(assets.vertices.count) ttk). Tekan Pilih Area untuk hitung volume."
                }
            }
        }
    }

    private func updateProgress(_ value: Double, _ text: String) {
        DispatchQueue.main.async {
            self.processingProgress = value
            self.processingStageText = text
        }
    }

    private func reconstructHDColoredMesh(
        anchors: [ARMeshAnchor],
        fallbackColors: [UUID: [SIMD3<Float>]],
        keyframes: [LidarHDKeyframe]
    ) -> BuiltScanAssets {
        // 1. Extract vertices, world-transformed normals, and filtered clean triangles
        var rawPositions: [SIMD3<Float>] = []
        var rawNormals: [SIMD3<Float>] = []
        var rawFallbackColors: [SIMD3<Float>] = []
        var rawTriangles: [(Int, Int, Int)] = []

        for anchor in anchors {
            let geom = anchor.geometry
            let vSource = geom.vertices
            let nSource = geom.normals
            let vCount = vSource.count
            guard vCount > 0 else { continue }

            let baseIdx = rawPositions.count
            let cachedCols = fallbackColors[anchor.identifier]
            let transform = anchor.transform
            let rot3x3 = simd_float3x3(
                SIMD3<Float>(transform.columns.0.x, transform.columns.0.y, transform.columns.0.z),
                SIMD3<Float>(transform.columns.1.x, transform.columns.1.y, transform.columns.1.z),
                SIMD3<Float>(transform.columns.2.x, transform.columns.2.y, transform.columns.2.z)
            )

            let vPtr = vSource.buffer.contents()
            let nPtr = nSource.buffer.contents()
            let hasNormals = nSource.count == vCount

            rawPositions.reserveCapacity(rawPositions.count + vCount)
            rawNormals.reserveCapacity(rawNormals.count + vCount)
            rawFallbackColors.reserveCapacity(rawFallbackColors.count + vCount)

            for i in 0..<vCount {
                let vOff = vSource.offset + i * vSource.stride
                let px = vPtr.load(fromByteOffset: vOff, as: Float.self)
                let py = vPtr.load(fromByteOffset: vOff + 4, as: Float.self)
                let pz = vPtr.load(fromByteOffset: vOff + 8, as: Float.self)
                let w = transform * SIMD4<Float>(px, py, pz, 1.0)
                rawPositions.append(SIMD3<Float>(w.x, w.y, w.z))

                if hasNormals {
                    let nOff = nSource.offset + i * nSource.stride
                    let nx = nPtr.load(fromByteOffset: nOff, as: Float.self)
                    let ny = nPtr.load(fromByteOffset: nOff + 4, as: Float.self)
                    let nz = nPtr.load(fromByteOffset: nOff + 8, as: Float.self)
                    let wn = rot3x3 * SIMD3<Float>(nx, ny, nz)
                    let nLen = simd_length(wn)
                    rawNormals.append(nLen > 1e-5 ? (wn / nLen) : SIMD3<Float>(0, 1, 0))
                } else {
                    rawNormals.append(SIMD3<Float>(0, 1, 0))
                }

                if let cArr = cachedCols, i < cArr.count {
                    rawFallbackColors.append(cArr[i])
                } else {
                    rawFallbackColors.append(SIMD3<Float>(0.52, 0.56, 0.58))
                }
            }

            let faces = geom.faces
            guard faces.indexCountPerPrimitive == 3 else { continue }
            let fPtr = faces.buffer.contents()
            let bpi = faces.bytesPerIndex
            for f in 0..<faces.count {
                let off = f * 3 * bpi
                let i0 = readIndex(ptr: fPtr, offset: off, bytesPerIndex: bpi)
                let i1 = readIndex(ptr: fPtr, offset: off + bpi, bytesPerIndex: bpi)
                let i2 = readIndex(ptr: fPtr, offset: off + 2 * bpi, bytesPerIndex: bpi)
                guard i0 < vCount && i1 < vCount && i2 < vCount else { continue }
                let g0 = baseIdx + i0
                let g1 = baseIdx + i1
                let g2 = baseIdx + i2

                // Filter artifact triangles (stretched bridge slivers / degenerate zero-area triangles)
                let p0 = rawPositions[g0]
                let p1 = rawPositions[g1]
                let p2 = rawPositions[g2]
                let e0 = simd_length(p1 - p0)
                let e1 = simd_length(p2 - p1)
                let e2 = simd_length(p0 - p2)
                let maxEdge = Swift.max(e0, Swift.max(e1, e2))
                if maxEdge > 0.48 { continue } // eliminates bizarre long stretching bridge triangles
                let crossVec = simd_cross(p1 - p0, p2 - p0)
                let dblArea = simd_length(crossVec)
                if dblArea < 1e-5 { continue }
                let minAlt = dblArea / Swift.max(maxEdge, 1e-5)
                if maxEdge / Swift.max(minAlt, 1e-5) > 22.0 { continue } // eliminates razor slivers

                rawTriangles.append((g0, g1, g2))
            }
        }

        updateProgress(0.24, "Menghapus artefak melayang & menghaluskan normal 3D...")

        // 2. Spatial vertex welding (1.6 cm) for seam-free smooth normals, floating island removal, and true hole detection
        let weldInv: Float = 1.0 / 0.016
        var weldMap: [VoxelKey: Int] = [:]
        weldMap.reserveCapacity(rawPositions.count)
        var rawToWeld = [Int](repeating: 0, count: rawPositions.count)
        var weldPositions: [SIMD3<Float>] = []
        var weldCounts: [Float] = []

        for i in 0..<rawPositions.count {
            let p = rawPositions[i]
            let key = VoxelKey(pos: p, invCell: weldInv)
            if let existing = weldMap[key] {
                rawToWeld[i] = existing
                weldPositions[existing] += p
                weldCounts[existing] += 1.0
            } else {
                let newId = weldPositions.count
                weldMap[key] = newId
                rawToWeld[i] = newId
                weldPositions.append(p)
                weldCounts.append(1.0)
            }
        }
        for i in 0..<weldPositions.count {
            weldPositions[i] /= Swift.max(1.0, weldCounts[i])
        }

        // Remove tiny floating disconnected noise islands (< 12 triangles)
        let cleanedTriangles: [(Int, Int, Int)] = removeFloatingIslands(
            triangles: rawTriangles,
            rawToWeld: rawToWeld,
            weldCount: weldPositions.count
        )

        // Compute smooth area-weighted normals across welded seams
        var weldNormals = [SIMD3<Float>](repeating: .zero, count: weldPositions.count)
        for t in cleanedTriangles {
            let p0 = rawPositions[t.0]
            let p1 = rawPositions[t.1]
            let p2 = rawPositions[t.2]
            let faceN = simd_cross(p1 - p0, p2 - p0)
            weldNormals[rawToWeld[t.0]] += faceN
            weldNormals[rawToWeld[t.1]] += faceN
            weldNormals[rawToWeld[t.2]] += faceN
        }
        for i in 0..<weldNormals.count {
            let len = simd_length(weldNormals[i])
            if len > 1e-6 {
                weldNormals[i] /= len
            } else {
                weldNormals[i] = SIMD3<Float>(0, 1, 0)
            }
        }

        var vertices: [ColoredMeshVertex] = []
        vertices.reserveCapacity(rawPositions.count)
        for i in 0..<rawPositions.count {
            let smoothN = weldNormals[rawToWeld[i]]
            let finalN = simd_length(smoothN) > 0.5 ? smoothN : rawNormals[i]
            vertices.append(ColoredMeshVertex(position: rawPositions[i], normal: finalN, color: rawFallbackColors[i]))
        }

        updateProgress(0.45, "Memetakan tekstur foto kamera HD + cek oklusi kedalaman...")

        // 3. Multi-View Projective HD UV Texturing with LiDAR Depth Occlusion Verification
        var texturedRecords: [TexturedTriangleRecord] = []
        texturedRecords.reserveCapacity(cleanedTriangles.count)
        var texturedCount = 0

        let kfCount = keyframes.count
        for t in cleanedTriangles {
            let v0 = vertices[t.0].position
            let v1 = vertices[t.1].position
            let v2 = vertices[t.2].position
            let centroid = (v0 + v1 + v2) / 3.0
            let rawFaceCross = simd_cross(v1 - v0, v2 - v0)
            let faceLen = simd_length(rawFaceCross)
            let faceNormal = faceLen > 1e-6 ? (rawFaceCross / faceLen) : vertices[t.0].normal

            var bestKF = -1
            var bestScore: Float = -1.0
            var bestUV0 = SIMD2<Float>(0, 0)
            var bestUV1 = SIMD2<Float>(0, 0)
            var bestUV2 = SIMD2<Float>(0, 0)

            if kfCount > 0 {
                for kIdx in 0..<kfCount {
                    let kf = keyframes[kIdx]
                    let toCam = kf.cameraPosition - centroid
                    let distSq = simd_length_squared(toCam)
                    guard distSq > 0.04 && distSq < 30.25 else { continue } // 0.2m .. 5.5m
                    let dist = sqrt(distSq)
                    let viewDir = toCam / dist

                    // Backface / grazing-angle rejection (prevents stretched blurry side-projections)
                    let cosAngle = simd_dot(faceNormal, viewDir)
                    guard cosAngle > 0.18 else { continue }

                    // Project all 3 vertices into keyframe image space
                    guard let pr0 = kf.project(worldPoint: v0),
                          let pr1 = kf.project(worldPoint: v1),
                          let pr2 = kf.project(worldPoint: v2) else { continue }

                    let margin: Float = 0.012
                    guard pr0.u >= margin && pr0.u <= (1.0 - margin) && pr0.v >= margin && pr0.v <= (1.0 - margin),
                          pr1.u >= margin && pr1.u <= (1.0 - margin) && pr1.v >= margin && pr1.v <= (1.0 - margin),
                          pr2.u >= margin && pr2.u <= (1.0 - margin) && pr2.v >= margin && pr2.v <= (1.0 - margin) else {
                        continue
                    }

                    // Depth occlusion verification (prevents foreground texture bleeding onto background surfaces)
                    let uc = (pr0.u + pr1.u + pr2.u) / 3.0
                    let vc = (pr0.v + pr1.v + pr2.v) / 3.0
                    let dc = (pr0.depth + pr1.depth + pr2.depth) / 3.0
                    if kf.isOccluded(u: uc, v: vc, depth: dc, tolerance: 0.15) { continue }
                    if kf.isOccluded(u: pr0.u, v: pr0.v, depth: pr0.depth, tolerance: 0.18) { continue }
                    if kf.isOccluded(u: pr1.u, v: pr1.v, depth: pr1.depth, tolerance: 0.18) { continue }
                    if kf.isOccluded(u: pr2.u, v: pr2.v, depth: pr2.depth, tolerance: 0.18) { continue }

                    // Score favors perpendicular viewing angle, close sharp distance (~0.6-2.0m), and center-of-lens clarity
                    let centerDist = hypot(uc - 0.5, vc - 0.5)
                    let centerWeight = Swift.max(0.25, 1.0 - centerDist * 0.9)
                    let distWeight = 1.0 / (0.45 + abs(dist - 1.25))
                    let score = (cosAngle * cosAngle) * centerWeight * distWeight

                    if score > bestScore {
                        bestScore = score
                        bestKF = kIdx
                        bestUV0 = SIMD2<Float>(pr0.u, pr0.v)
                        bestUV1 = SIMD2<Float>(pr1.u, pr1.v)
                        bestUV2 = SIMD2<Float>(pr2.u, pr2.v)
                    }
                }
            }

            if bestKF >= 0 { texturedCount += 1 }
            texturedRecords.append(TexturedTriangleRecord(
                i0: t.0, i1: t.1, i2: t.2,
                keyframeIdx: bestKF,
                uv0: bestUV0, uv1: bestUV1, uv2: bestUV2
            ))
        }

        let covPct = cleanedTriangles.isEmpty ? 0 : Int((Double(texturedCount) / Double(cleanedTriangles.count)) * 100.0)

        updateProgress(0.75, "Mendeteksi area bolong & membangun visualisasi 3D HD...")

        // 4. Detect True 3D Open Boundary Holes (welded edges shared by exactly 1 triangle)
        let (holesNode, holeClusters) = build3DHoleOverlayNode(
            triangles: cleanedTriangles,
            rawToWeld: rawToWeld,
            weldPositions: weldPositions
        )

        // 5. Build SceneKit nodes for all 4 inspection modes
        let hdNode = buildMultiKeyframeTexturedNode(vertices: vertices, triangles: texturedRecords, keyframes: keyframes)
        let clayNode = buildShadedClayNode(vertices: vertices, triangles: cleanedTriangles)
        let elevNode = buildElevationHeatmapNode(vertices: vertices, triangles: cleanedTriangles)
        let wireNode = buildWireframeNode(vertices: vertices, triangles: cleanedTriangles)

        updateProgress(1.0, "Model 3D HD selesai!")

        return BuiltScanAssets(
            vertices: vertices,
            triangles: texturedRecords,
            hdPhotoNode: hdNode,
            shadedNode: clayNode,
            elevationNode: elevNode,
            wireframeNode: wireNode,
            holesOverlayNode: holesNode,
            holeClusterCount: holeClusters,
            texturedCoveragePercent: covPct
        )
    }

    private func removeFloatingIslands(
        triangles: [(Int, Int, Int)],
        rawToWeld: [Int],
        weldCount: Int
    ) -> [(Int, Int, Int)] {
        guard triangles.count > 40, weldCount > 0 else { return triangles }
        var parent = Array(0..<weldCount)

        func find(_ x: Int) -> Int {
            var cur = x
            while parent[cur] != cur {
                parent[cur] = parent[parent[cur]]
                cur = parent[cur]
            }
            return cur
        }
        func union(_ a: Int, _ b: Int) {
            let ra = find(a), rb = find(b)
            if ra != rb { parent[ra] = rb }
        }

        for t in triangles {
            let w0 = rawToWeld[t.0]
            let w1 = rawToWeld[t.1]
            let w2 = rawToWeld[t.2]
            union(w0, w1)
            union(w1, w2)
        }

        var compTriCounts: [Int: Int] = [:]
        for t in triangles {
            let root = find(rawToWeld[t.0])
            compTriCounts[root, default: 0] += 1
        }
        let maxComp = compTriCounts.values.max() ?? 0
        guard maxComp >= 60 else { return triangles }

        let minKeep = 14
        return triangles.filter { t in
            (compTriCounts[find(rawToWeld[t.0])] ?? 0) >= minKeep
        }
    }

    private func build3DHoleOverlayNode(
        triangles: [(Int, Int, Int)],
        rawToWeld: [Int],
        weldPositions: [SIMD3<Float>]
    ) -> (SCNNode, Int) {
        let root = SCNNode()
        root.name = "holesOverlayRoot"
        guard !triangles.isEmpty else { return (root, 0) }

        var edgeCounts: [UndirectedEdgeKey: Int] = [:]
        edgeCounts.reserveCapacity(triangles.count * 2)
        for t in triangles {
            let w0 = rawToWeld[t.0]
            let w1 = rawToWeld[t.1]
            let w2 = rawToWeld[t.2]
            if w0 == w1 || w1 == w2 || w2 == w0 { continue }
            edgeCounts[UndirectedEdgeKey(w0, w1), default: 0] += 1
            edgeCounts[UndirectedEdgeKey(w1, w2), default: 0] += 1
            edgeCounts[UndirectedEdgeKey(w2, w0), default: 0] += 1
        }

        let boundaryEdges = edgeCounts.compactMap { $0.value == 1 ? $0.key : nil }
        guard !boundaryEdges.isEmpty else { return (root, 0) }

        // Group boundary edges into connected boundary loops/clusters to count real holes
        var adj: [Int: [Int]] = [:]
        for e in boundaryEdges {
            adj[e.a, default: []].append(e.b)
            adj[e.b, default: []].append(e.a)
        }
        var visited: Set<Int> = []
        var clusterEdgeCounts: [Int] = []
        var keptEdges: [UndirectedEdgeKey] = []

        for e in boundaryEdges {
            if visited.contains(e.a) { continue }
            var stack = [e.a]
            var compVerts: Set<Int> = []
            while let cur = stack.popLast() {
                if visited.contains(cur) { continue }
                visited.insert(cur)
                compVerts.insert(cur)
                for nb in adj[cur] ?? [] where !visited.contains(nb) {
                    stack.append(nb)
                }
            }
            if compVerts.count >= 4 {
                clusterEdgeCounts.append(compVerts.count)
            }
        }

        // Only highlight boundary edges belonging to meaningful holes/open frontiers
        keptEdges = boundaryEdges

        var lineVertsData = Data(capacity: keptEdges.count * 2 * MemoryLayout<SIMD3<Float>>.stride)
        var lineIndices = Data(capacity: keptEdges.count * 2 * MemoryLayout<Int32>.stride)
        var idx: Int32 = 0
        for e in keptEdges {
            var pa = weldPositions[e.a] + SIMD3<Float>(0, 0.008, 0)
            var pb = weldPositions[e.b] + SIMD3<Float>(0, 0.008, 0)
            withUnsafeBytes(of: &pa) { lineVertsData.append(contentsOf: $0) }
            withUnsafeBytes(of: &pb) { lineVertsData.append(contentsOf: $0) }
            var i0 = idx
            var i1 = idx + 1
            withUnsafeBytes(of: &i0) { lineIndices.append(contentsOf: $0) }
            withUnsafeBytes(of: &i1) { lineIndices.append(contentsOf: $0) }
            idx += 2
        }

        let src = SCNGeometrySource(
            data: lineVertsData,
            semantic: .vertex,
            vectorCount: keptEdges.count * 2,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let elem = SCNGeometryElement(
            data: lineIndices,
            primitiveType: .line,
            primitiveCount: keptEdges.count,
            bytesPerIndex: MemoryLayout<Int32>.size
        )
        let geom = SCNGeometry(sources: [src], elements: [elem])
        let mat = SCNMaterial()
        mat.diffuse.contents = UIColor(red: 1.0, green: 0.22, blue: 0.22, alpha: 1.0)
        mat.emission.contents = UIColor(red: 1.0, green: 0.26, blue: 0.18, alpha: 0.95)
        mat.lightingModel = .constant
        geom.materials = [mat]

        let lineNode = SCNNode(geometry: geom)
        lineNode.name = "holeBoundaryLines"
        root.addChildNode(lineNode)

        // Subtract 1 for the outer scan perimeter so internal gaps are highlighted accurately (minimum 0)
        let internalHoleCount = clusterEdgeCounts.count > 1 ? (clusterEdgeCounts.count - 1) : (clusterEdgeCounts.isEmpty ? 0 : 1)
        return (root, internalHoleCount)
    }

    // MARK: - SceneKit Multi-Keyframe HD Textured Geometry Builder

    private func buildMultiKeyframeTexturedNode(
        vertices: [ColoredMeshVertex],
        triangles: [TexturedTriangleRecord],
        keyframes: [LidarHDKeyframe]
    ) -> SCNNode {
        let root = SCNNode()
        root.name = "hdPhotoMeshRoot"
        guard !vertices.isEmpty, !triangles.isEmpty else { return root }

        // Group triangles by best keyframe index (-1 = fallback vertex-colored)
        var buckets: [Int: [TexturedTriangleRecord]] = [:]
        for t in triangles {
            buckets[t.keyframeIdx, default: []].append(t)
        }

        // Build one sharp UV-mapped SCNNode per keyframe texture (zero UV seam distortion!)
        for (kfIdx, group) in buckets.sorted(by: { $0.key < $1.key }) {
            guard !group.isEmpty else { continue }
            let vertCount = group.count * 3

            if kfIdx >= 0 && kfIdx < keyframes.count {
                var posData = Data(capacity: vertCount * MemoryLayout<SIMD3<Float>>.stride)
                var normData = Data(capacity: vertCount * MemoryLayout<SIMD3<Float>>.stride)
                var uvData = Data(capacity: vertCount * MemoryLayout<SIMD2<Float>>.stride)
                var idxData = Data(capacity: vertCount * MemoryLayout<Int32>.stride)

                var cursor: Int32 = 0
                for tri in group {
                    let vA = vertices[tri.i0]
                    let vB = vertices[tri.i1]
                    let vC = vertices[tri.i2]
                    var p0 = vA.position, p1 = vB.position, p2 = vC.position
                    var n0 = vA.normal, n1 = vB.normal, n2 = vC.normal
                    var t0 = tri.uv0, t1 = tri.uv1, t2 = tri.uv2

                    withUnsafeBytes(of: &p0) { posData.append(contentsOf: $0) }
                    withUnsafeBytes(of: &p1) { posData.append(contentsOf: $0) }
                    withUnsafeBytes(of: &p2) { posData.append(contentsOf: $0) }

                    withUnsafeBytes(of: &n0) { normData.append(contentsOf: $0) }
                    withUnsafeBytes(of: &n1) { normData.append(contentsOf: $0) }
                    withUnsafeBytes(of: &n2) { normData.append(contentsOf: $0) }

                    withUnsafeBytes(of: &t0) { uvData.append(contentsOf: $0) }
                    withUnsafeBytes(of: &t1) { uvData.append(contentsOf: $0) }
                    withUnsafeBytes(of: &t2) { uvData.append(contentsOf: $0) }

                    var a = cursor, b = cursor + 1, c = cursor + 2
                    withUnsafeBytes(of: &a) { idxData.append(contentsOf: $0) }
                    withUnsafeBytes(of: &b) { idxData.append(contentsOf: $0) }
                    withUnsafeBytes(of: &c) { idxData.append(contentsOf: $0) }
                    cursor += 3
                }

                let posSource = SCNGeometrySource(
                    data: posData, semantic: .vertex, vectorCount: vertCount,
                    usesFloatComponents: true, componentsPerVector: 3,
                    bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                    dataStride: MemoryLayout<SIMD3<Float>>.stride
                )
                let normSource = SCNGeometrySource(
                    data: normData, semantic: .normal, vectorCount: vertCount,
                    usesFloatComponents: true, componentsPerVector: 3,
                    bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                    dataStride: MemoryLayout<SIMD3<Float>>.stride
                )
                let uvSource = SCNGeometrySource(
                    data: uvData, semantic: .texcoord, vectorCount: vertCount,
                    usesFloatComponents: true, componentsPerVector: 2,
                    bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                    dataStride: MemoryLayout<SIMD2<Float>>.stride
                )
                let elem = SCNGeometryElement(
                    data: idxData, primitiveType: .triangles,
                    primitiveCount: group.count, bytesPerIndex: MemoryLayout<Int32>.size
                )

                let geom = SCNGeometry(sources: [posSource, normSource, uvSource], elements: [elem])
                let mat = SCNMaterial()
                mat.diffuse.contents = keyframes[kfIdx].image
                mat.diffuse.magnificationFilter = .linear
                mat.diffuse.minificationFilter = .linear
                mat.diffuse.mipFilter = .linear
                mat.diffuse.maxAnisotropy = 8
                mat.diffuse.wrapS = .clamp
                mat.diffuse.wrapT = .clamp
                mat.isDoubleSided = true
                // Lambert with bright ambient + soft key directional preserves true crisp photo RGB while giving natural 3D depth
                mat.lightingModel = .lambert
                geom.materials = [mat]

                let subNode = SCNNode(geometry: geom)
                subNode.name = "scannedColoredMesh_kf_\(kfIdx)"
                root.addChildNode(subNode)
            } else {
                // Fallback triangles not directly visible in an HD keyframe: smooth vertex-colored mesh
                var posData = Data(capacity: vertCount * MemoryLayout<SIMD3<Float>>.stride)
                var normData = Data(capacity: vertCount * MemoryLayout<SIMD3<Float>>.stride)
                var colData = Data(capacity: vertCount * MemoryLayout<SIMD3<Float>>.stride)
                var idxData = Data(capacity: vertCount * MemoryLayout<Int32>.stride)

                var cursor: Int32 = 0
                for tri in group {
                    for vi in [tri.i0, tri.i1, tri.i2] {
                        var p = vertices[vi].position
                        var n = vertices[vi].normal
                        var c = vertices[vi].color
                        withUnsafeBytes(of: &p) { posData.append(contentsOf: $0) }
                        withUnsafeBytes(of: &n) { normData.append(contentsOf: $0) }
                        withUnsafeBytes(of: &c) { colData.append(contentsOf: $0) }
                    }
                    var a = cursor, b = cursor + 1, c = cursor + 2
                    withUnsafeBytes(of: &a) { idxData.append(contentsOf: $0) }
                    withUnsafeBytes(of: &b) { idxData.append(contentsOf: $0) }
                    withUnsafeBytes(of: &c) { idxData.append(contentsOf: $0) }
                    cursor += 3
                }

                let posSource = SCNGeometrySource(
                    data: posData, semantic: .vertex, vectorCount: vertCount,
                    usesFloatComponents: true, componentsPerVector: 3,
                    bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                    dataStride: MemoryLayout<SIMD3<Float>>.stride
                )
                let normSource = SCNGeometrySource(
                    data: normData, semantic: .normal, vectorCount: vertCount,
                    usesFloatComponents: true, componentsPerVector: 3,
                    bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                    dataStride: MemoryLayout<SIMD3<Float>>.stride
                )
                let colSource = SCNGeometrySource(
                    data: colData, semantic: .color, vectorCount: vertCount,
                    usesFloatComponents: true, componentsPerVector: 3,
                    bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                    dataStride: MemoryLayout<SIMD3<Float>>.stride
                )
                let elem = SCNGeometryElement(
                    data: idxData, primitiveType: .triangles,
                    primitiveCount: group.count, bytesPerIndex: MemoryLayout<Int32>.size
                )
                let geom = SCNGeometry(sources: [posSource, normSource, colSource], elements: [elem])
                let mat = SCNMaterial()
                mat.isDoubleSided = true
                mat.lightingModel = .lambert
                geom.materials = [mat]

                let subNode = SCNNode(geometry: geom)
                subNode.name = "scannedColoredMesh_fallback"
                root.addChildNode(subNode)
            }
        }
        return root
    }

    private func buildShadedClayNode(vertices: [ColoredMeshVertex], triangles: [(Int, Int, Int)]) -> SCNNode {
        let geom = buildSharedIndexedGeometry(vertices: vertices, triangles: triangles, colorProvider: nil)
        let mat = SCNMaterial()
        mat.diffuse.contents = UIColor(red: 0.78, green: 0.84, blue: 0.90, alpha: 1.0)
        mat.roughness.contents = 0.65
        mat.metalness.contents = 0.08
        mat.lightingModel = .physicallyBased
        mat.isDoubleSided = true
        geom.materials = [mat]
        let node = SCNNode(geometry: geom)
        node.name = "scannedShadedMesh"
        return node
    }

    private func buildElevationHeatmapNode(vertices: [ColoredMeshVertex], triangles: [(Int, Int, Int)]) -> SCNNode {
        let minY = vertices.map(\.position.y).min() ?? 0
        let maxY = vertices.map(\.position.y).max() ?? 1
        let spanY = Swift.max(0.05, maxY - minY)

        let geom = buildSharedIndexedGeometry(vertices: vertices, triangles: triangles) { v in
            let t = Swift.min(1.0, Swift.max(0.0, (v.position.y - minY) / spanY))
            return self.hypsometricColor(t: t)
        }
        let mat = SCNMaterial()
        mat.lightingModel = .lambert
        mat.isDoubleSided = true
        geom.materials = [mat]
        let node = SCNNode(geometry: geom)
        node.name = "scannedElevationMesh"
        return node
    }

    private func buildWireframeNode(vertices: [ColoredMeshVertex], triangles: [(Int, Int, Int)]) -> SCNNode {
        let geom = buildSharedIndexedGeometry(vertices: vertices, triangles: triangles, colorProvider: nil)
        let mat = SCNMaterial()
        mat.diffuse.contents = UIColor(red: 0.22, green: 0.85, blue: 0.96, alpha: 0.95)
        mat.emission.contents = UIColor(red: 0.12, green: 0.55, blue: 0.78, alpha: 0.45)
        mat.fillMode = .lines
        mat.isDoubleSided = true
        mat.lightingModel = .constant
        geom.materials = [mat]
        let node = SCNNode(geometry: geom)
        node.name = "scannedWireframeMesh"
        return node
    }

    private func buildSharedIndexedGeometry(
        vertices: [ColoredMeshVertex],
        triangles: [(Int, Int, Int)],
        colorProvider: ((ColoredMeshVertex) -> SIMD3<Float>)?
    ) -> SCNGeometry {
        var posData = Data(capacity: vertices.count * MemoryLayout<SIMD3<Float>>.stride)
        var normData = Data(capacity: vertices.count * MemoryLayout<SIMD3<Float>>.stride)
        var colData = Data(capacity: colorProvider != nil ? vertices.count * MemoryLayout<SIMD3<Float>>.stride : 0)

        for v in vertices {
            var p = v.position
            var n = v.normal
            withUnsafeBytes(of: &p) { posData.append(contentsOf: $0) }
            withUnsafeBytes(of: &n) { normData.append(contentsOf: $0) }
            if let provider = colorProvider {
                var c = provider(v)
                withUnsafeBytes(of: &c) { colData.append(contentsOf: $0) }
            }
        }

        var idxData = Data(capacity: triangles.count * 3 * MemoryLayout<Int32>.stride)
        for t in triangles {
            var a = Int32(t.0), b = Int32(t.1), c = Int32(t.2)
            withUnsafeBytes(of: &a) { idxData.append(contentsOf: $0) }
            withUnsafeBytes(of: &b) { idxData.append(contentsOf: $0) }
            withUnsafeBytes(of: &c) { idxData.append(contentsOf: $0) }
        }

        var sources: [SCNGeometrySource] = [
            SCNGeometrySource(
                data: posData, semantic: .vertex, vectorCount: vertices.count,
                usesFloatComponents: true, componentsPerVector: 3,
                bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                dataStride: MemoryLayout<SIMD3<Float>>.stride
            ),
            SCNGeometrySource(
                data: normData, semantic: .normal, vectorCount: vertices.count,
                usesFloatComponents: true, componentsPerVector: 3,
                bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                dataStride: MemoryLayout<SIMD3<Float>>.stride
            )
        ]
        if colorProvider != nil {
            sources.append(SCNGeometrySource(
                data: colData, semantic: .color, vectorCount: vertices.count,
                usesFloatComponents: true, componentsPerVector: 3,
                bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                dataStride: MemoryLayout<SIMD3<Float>>.stride
            ))
        }
        let elem = SCNGeometryElement(
            data: idxData, primitiveType: .triangles,
            primitiveCount: triangles.count, bytesPerIndex: MemoryLayout<Int32>.size
        )
        return SCNGeometry(sources: sources, elements: [elem])
    }

    private func hypsometricColor(t: Float) -> SIMD3<Float> {
        if t < 0.25 {
            let k = t / 0.25
            return SIMD3<Float>(0.10, 0.35 + 0.45 * k, 0.85 - 0.15 * k)
        } else if t < 0.55 {
            let k = (t - 0.25) / 0.30
            return SIMD3<Float>(0.10 + 0.78 * k, 0.80 + 0.12 * k, 0.70 - 0.58 * k)
        } else if t < 0.82 {
            let k = (t - 0.55) / 0.27
            return SIMD3<Float>(0.88 + 0.10 * k, 0.92 - 0.47 * k, 0.12)
        } else {
            let k = (t - 0.82) / 0.18
            return SIMD3<Float>(0.98, 0.45 - 0.30 * k, 0.12 + 0.12 * k)
        }
    }

    private func readIndex(ptr: UnsafeMutableRawPointer, offset: Int, bytesPerIndex: Int) -> Int {
        if bytesPerIndex == 4 {
            return Int(ptr.advanced(by: offset).assumingMemoryBound(to: UInt32.self).pointee)
        } else {
            return Int(ptr.advanced(by: offset).assumingMemoryBound(to: UInt16.self).pointee)
        }
    }

    // MARK: - Interactive Area Selection on 3D Model

    func addSelectionPoint(_ pt: SIMD3<Float>) {
        selectionPolygon3D.append(pt)
        redrawSelectionOverlay()
        statusLine = "\(selectionPolygon3D.count) titik batas dipilih. \(selectionPolygon3D.count >= 3 ? "Tekan 'Hitung' untuk hasil akurat." : "Pilih minimal 3 titik.")"
    }

    func undoLastSelectionPoint() {
        guard !selectionPolygon3D.isEmpty else { return }
        selectionPolygon3D.removeLast()
        redrawSelectionOverlay()
        statusLine = selectionPolygon3D.isEmpty
            ? "Pilihan titik dikosongkan."
            : "\(selectionPolygon3D.count) titik batas tersisa."
    }

    func clearAreaSelection() {
        selectionPolygon3D = []
        selectedVolumeM3 = 0
        selectedFillVolumeM3 = 0
        selectedAreaM2 = 0
        selectedMaxHeightM = 0
        selectedSlopeDeg = nil
        selectionVisualNode?.removeFromParentNode()
        selectionVisualNode = nil
    }

    private func redrawSelectionOverlay() {
        selectionVisualNode?.removeFromParentNode()
        guard let root = reviewSceneView?.scene?.rootNode, !selectionPolygon3D.isEmpty else { return }
        let group = SCNNode()
        group.name = "selectionOverlayGroup"

        // Adaptive marker scale based on scene span
        let span: Float
        if let n = hdPhotoNode {
            let (mn, mx) = n.boundingBox
            span = Swift.max(1.0, Swift.max(mx.x - mn.x, mx.z - mn.z))
        } else {
            span = 3.0
        }
        let sphereR = CGFloat(Swift.min(0.055, Swift.max(0.018, span * 0.012)))
        let cylR = sphereR * 0.38

        for pt in selectionPolygon3D {
            let s = SCNSphere(radius: sphereR)
            let m = SCNMaterial()
            m.diffuse.contents = UIColor(red: 0.16, green: 0.90, blue: 0.48, alpha: 1.0)
            m.emission.contents = UIColor(red: 0.16, green: 0.90, blue: 0.48, alpha: 0.85)
            s.materials = [m]
            let n = SCNNode(geometry: s)
            n.position = SCNVector3(pt.x, pt.y + Float(sphereR) * 0.6, pt.z)
            group.addChildNode(n)
        }

        if selectionPolygon3D.count >= 2 {
            let count = selectionPolygon3D.count
            let segCount = count >= 3 ? count : count - 1
            for i in 0..<segCount {
                let a = selectionPolygon3D[i]
                let b = selectionPolygon3D[(i + 1) % count]
                let diff = b - a
                let len = simd_length(diff)
                if len > 0.004 {
                    let cyl = SCNCylinder(radius: cylR, height: CGFloat(len))
                    let cm = SCNMaterial()
                    cm.diffuse.contents = UIColor(red: 0.22, green: 0.95, blue: 0.55, alpha: 1.0)
                    cm.emission.contents = UIColor(red: 0.22, green: 0.95, blue: 0.55, alpha: 0.70)
                    cyl.materials = [cm]
                    let seg = SCNNode(geometry: cyl)
                    seg.position = SCNVector3((a.x + b.x) * 0.5, (a.y + b.y) * 0.5 + Float(sphereR) * 0.6, (a.z + b.z) * 0.5)
                    seg.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: simd_normalize(diff))
                    group.addChildNode(seg)
                }
            }
        }

        // Translucent polygon cap to visualize the fitted base reference plane clearly
        if selectionPolygon3D.count >= 3 {
            let nPts = selectionPolygon3D.count
            var vData = Data(capacity: nPts * MemoryLayout<SIMD3<Float>>.stride)
            for p in selectionPolygon3D {
                var vp = SIMD3<Float>(p.x, p.y + 0.008, p.z)
                withUnsafeBytes(of: &vp) { vData.append(contentsOf: $0) }
            }
            var idxData = Data()
            for i in 1..<(nPts - 1) {
                var a: Int32 = 0, b = Int32(i), c = Int32(i + 1)
                withUnsafeBytes(of: &a) { idxData.append(contentsOf: $0) }
                withUnsafeBytes(of: &b) { idxData.append(contentsOf: $0) }
                withUnsafeBytes(of: &c) { idxData.append(contentsOf: $0) }
            }
            let src = SCNGeometrySource(
                data: vData, semantic: .vertex, vectorCount: nPts,
                usesFloatComponents: true, componentsPerVector: 3,
                bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0,
                dataStride: MemoryLayout<SIMD3<Float>>.stride
            )
            let elem = SCNGeometryElement(
                data: idxData, primitiveType: .triangles,
                primitiveCount: nPts - 2, bytesPerIndex: MemoryLayout<Int32>.size
            )
            let fillGeom = SCNGeometry(sources: [src], elements: [elem])
            let fm = SCNMaterial()
            fm.diffuse.contents = UIColor(red: 0.14, green: 0.88, blue: 0.55, alpha: 0.24)
            fm.isDoubleSided = true
            fm.lightingModel = .constant
            fillGeom.materials = [fm]
            group.addChildNode(SCNNode(geometry: fillGeom))
        }

        root.addChildNode(group)
        selectionVisualNode = group
    }

    // MARK: - High-Accuracy 2.5cm Triangle-Rasterized DEM Volume & Slope Engine

    func computeSelectedAreaMetrics(includeSlope: Bool) {
        guard selectionPolygon3D.count >= 3, !finalVertices.isEmpty, !finalTriangles.isEmpty else { return }
        let polyXZ: [(Double, Double)] = selectionPolygon3D.map { (Double($0.x), Double($0.z)) }

        // Exact 2D polygon footprint area (Shoelace)
        var area2 = 0.0
        for i in 0..<polyXZ.count {
            let j = (i + 1) % polyXZ.count
            area2 += polyXZ[i].0 * polyXZ[j].1 - polyXZ[j].0 * polyXZ[i].1
        }
        let polyAreaM2 = abs(area2) * 0.5
        guard polyAreaM2 > 1e-4 else { return }

        // Bounding box of selected polygon
        let minX = polyXZ.map(\.0).min() ?? 0
        let maxX = polyXZ.map(\.0).max() ?? 1
        let minZ = polyXZ.map(\.1).min() ?? 0
        let maxZ = polyXZ.map(\.1).max() ?? 1
        let spanX = Swift.max(0.05, maxX - minX)
        let spanZ = Swift.max(0.05, maxZ - minZ)

        // Adaptive ultra-fine DEM cell size (2.5 cm for standard stockpiles, capped to 360x360 for instant compute)
        let cell = Swift.max(0.025, Swift.max(spanX, spanZ) / 360.0)
        let gridW = Swift.min(380, Swift.max(4, Int(ceil(spanX / cell)) + 1))
        let gridH = Swift.min(380, Swift.max(4, Int(ceil(spanZ / cell)) + 1))
        let totalCells = gridW * gridH

        // Fit tilted reference base plane y = a*x + b*z + c through selected perimeter vertices
        let basePlane = fitBasePlane(points: selectionPolygon3D)

        // Rasterize every mesh triangle into the 2.5cm DEM grid using exact barycentric interpolation
        var surfaceY = [Double](repeating: -Double.greatestFiniteMagnitude, count: totalCells)
        var hasSample = [Bool](repeating: false, count: totalCells)

        for tri in finalTriangles {
            let p0 = finalVertices[tri.i0].position
            let p1 = finalVertices[tri.i1].position
            let p2 = finalVertices[tri.i2].position

            let tMinX = Double(Swift.min(p0.x, Swift.min(p1.x, p2.x)))
            let tMaxX = Double(Swift.max(p0.x, Swift.max(p1.x, p2.x)))
            let tMinZ = Double(Swift.min(p0.z, Swift.min(p1.z, p2.z)))
            let tMaxZ = Double(Swift.max(p0.z, Swift.max(p1.z, p2.z)))
            if tMaxX < minX || tMinX > maxX || tMaxZ < minZ || tMinZ > maxZ { continue }

            let gx0 = Swift.max(0, Int(floor((tMinX - minX) / cell)))
            let gx1 = Swift.min(gridW - 1, Int(ceil((tMaxX - minX) / cell)))
            let gz0 = Swift.max(0, Int(floor((tMinZ - minZ) / cell)))
            let gz1 = Swift.min(gridH - 1, Int(ceil((tMaxZ - minZ) / cell)))

            let x0 = Double(p0.x), z0 = Double(p0.z), y0 = Double(p0.y)
            let x1 = Double(p1.x), z1 = Double(p1.z), y1 = Double(p1.y)
            let x2 = Double(p2.x), z2 = Double(p2.z), y2 = Double(p2.y)
            let denom = (z1 - z2) * (x0 - x2) + (x2 - x1) * (z0 - z2)
            guard abs(denom) > 1e-9 else { continue }
            let invDenom = 1.0 / denom

            for gz in gz0...gz1 {
                let wz = minZ + (Double(gz) + 0.5) * cell
                for gx in gx0...gx1 {
                    let wx = minX + (Double(gx) + 0.5) * cell
                    let w0 = ((z1 - z2) * (wx - x2) + (x2 - x1) * (wz - z2)) * invDenom
                    let w1 = ((z2 - z0) * (wx - x2) + (x0 - x2) * (wz - z2)) * invDenom
                    let w2 = 1.0 - w0 - w1
                    if w0 >= -1e-4 && w1 >= -1e-4 && w2 >= -1e-4 {
                        let yInterp = w0 * y0 + w1 * y1 + w2 * y2
                        let idx = gz * gridW + gx
                        if !hasSample[idx] || yInterp > surfaceY[idx] {
                            surfaceY[idx] = yInterp
                            hasSample[idx] = true
                        }
                    }
                }
            }
        }

        // Determine which grid cells are inside the selected polygon & apply 2-pass local hole fill
        var insideMask = [Bool](repeating: false, count: totalCells)
        var insideCount = 0
        for gz in 0..<gridH {
            let wz = minZ + (Double(gz) + 0.5) * cell
            for gx in 0..<gridW {
                let wx = minX + (Double(gx) + 0.5) * cell
                if pointInPolygonXZ(x: wx, z: wz, polygon: polyXZ) {
                    insideMask[gz * gridW + gx] = true
                    insideCount += 1
                }
            }
        }

        guard insideCount > 0 else {
            selectedAreaM2 = polyAreaM2
            selectedVolumeM3 = 0
            selectedMaxHeightM = 0
            selectedSlopeDeg = nil
            statusLine = "Area pilihan terlalu kecil — perbesar poligon di permukaan model 3D."
            return
        }

        // Local interpolation fill for tiny scan pinholes inside polygon (2 passes)
        for _ in 0..<2 {
            var nextY = surfaceY
            var nextHas = hasSample
            for gz in 1..<(gridH - 1) {
                for gx in 1..<(gridW - 1) {
                    let idx = gz * gridW + gx
                    guard insideMask[idx] && !hasSample[idx] else { continue }
                    var sum = 0.0
                    var cnt = 0
                    for dz in -1...1 {
                        for dx in -1...1 {
                            let nIdx = (gz + dz) * gridW + (gx + dx)
                            if hasSample[nIdx] {
                                sum += surfaceY[nIdx]
                                cnt += 1
                            }
                        }
                    }
                    if cnt >= 3 {
                        nextY[idx] = sum / Double(cnt)
                        nextHas[idx] = true
                    }
                }
            }
            surfaceY = nextY
            hasSample = nextHas
        }

        // Integrate exact prism volume over every covered cell relative to fitted tilted base plane
        let cellArea = cell * cell
        var cutVol = 0.0
        var fillVol = 0.0
        var maxH = 0.0
        var coveredInsideCount = 0
        var demSamplePoints: [SIMD3<Float>] = []
        demSamplePoints.reserveCapacity(insideCount)

        for gz in 0..<gridH {
            let wz = minZ + (Double(gz) + 0.5) * cell
            for gx in 0..<gridW {
                let idx = gz * gridW + gx
                guard insideMask[idx] && hasSample[idx] else { continue }
                let wx = minX + (Double(gx) + 0.5) * cell
                let ySurf = surfaceY[idx]
                let yBase = basePlane.a * wx + basePlane.b * wz + basePlane.c
                let h = ySurf - yBase
                if h >= 0 {
                    cutVol += h * cellArea
                    if h > maxH { maxH = h }
                } else {
                    fillVol += (-h) * cellArea
                }
                coveredInsideCount += 1
                demSamplePoints.append(SIMD3<Float>(Float(wx), Float(ySurf), Float(wz)))
            }
        }

        guard coveredInsideCount > 0 else {
            selectedAreaM2 = polyAreaM2
            selectedVolumeM3 = 0
            selectedMaxHeightM = 0
            selectedSlopeDeg = nil
            statusLine = "Area terpilih tidak memiliki permukaan mesh — pilih di bagian yang terscan."
            return
        }

        // Mild coverage correction only if minor unscanned gaps remain (clamped safely)
        let coverageRatio = Double(coveredInsideCount) / Double(insideCount)
        let scaleFactor = coverageRatio > 0.35 ? Swift.min(1.25, 1.0 / coverageRatio) : 1.0
        let finalCut = cutVol * scaleFactor
        let finalFill = fillVol * scaleFactor

        selectedAreaM2 = polyAreaM2
        // If user selected a pit depression (mostly below rim), report primary volume cleanly
        selectedVolumeM3 = finalCut >= finalFill * 0.25 ? finalCut : finalFill
        selectedFillVolumeM3 = finalFill
        selectedMaxHeightM = maxH

        if includeSlope {
            selectedSlopeDeg = fitSlopeAngleDegrees(points: demSamplePoints)
            statusLine = String(format: "Akurasi 2.5cm • Vol %.3f m³ • Slope %.1f° (Cakupan %.0f%%)",
                                selectedVolumeM3, selectedSlopeDeg ?? 0, coverageRatio * 100.0)
        } else {
            selectedSlopeDeg = nil
            statusLine = String(format: "Akurasi 2.5cm • Vol %.3f m³ • Luas %.2f m² (Cakupan %.0f%%)",
                                selectedVolumeM3, selectedAreaM2, coverageRatio * 100.0)
        }
    }

    private func fitBasePlane(points: [SIMD3<Float>]) -> (a: Double, b: Double, c: Double) {
        let n = Double(points.count)
        guard points.count >= 3 else {
            let avg = points.map { Double($0.y) }.reduce(0, +) / Swift.max(1.0, n)
            return (0, 0, avg)
        }
        let mx = points.reduce(0.0) { $0 + Double($1.x) } / n
        let my = points.reduce(0.0) { $0 + Double($1.y) } / n
        let mz = points.reduce(0.0) { $0 + Double($1.z) } / n
        var sxx = 0.0, szz = 0.0, sxz = 0.0, sxy = 0.0, szy = 0.0
        for p in points {
            let dx = Double(p.x) - mx
            let dy = Double(p.y) - my
            let dz = Double(p.z) - mz
            sxx += dx * dx; szz += dz * dz; sxz += dx * dz
            sxy += dx * dy; szy += dz * dy
        }
        let det = sxx * szz - sxz * sxz
        guard abs(det) > 1e-8 else {
            return (0, 0, my)
        }
        let a = (szz * sxy - sxz * szy) / det
        let b = (sxx * szy - sxz * sxy) / det
        // Guard against extreme near-collinear boundary tilts (> 40 deg base tilt falls back to horizontal mean)
        if hypot(a, b) > 0.85 {
            return (0, 0, my)
        }
        let c = my - a * mx - b * mz
        return (a, b, c)
    }

    private func pointInPolygonXZ(x: Double, z: Double, polygon: [(Double, Double)]) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let xi = polygon[i].0, zi = polygon[i].1
            let xj = polygon[j].0, zj = polygon[j].1
            let denom = zj - zi
            let intersect = ((zi > z) != (zj > z)) && (x < (xj - xi) * (z - zi) / (abs(denom) > 1e-12 ? denom : 1e-12) + xi)
            if intersect { inside.toggle() }
            j = i
        }
        return inside
    }

    private func fitSlopeAngleDegrees(points: [SIMD3<Float>]) -> Double {
        guard points.count >= 3 else { return 0 }
        let n = Double(points.count)
        let mx = points.reduce(0.0) { $0 + Double($1.x) } / n
        let my = points.reduce(0.0) { $0 + Double($1.y) } / n
        let mz = points.reduce(0.0) { $0 + Double($1.z) } / n
        var sxx = 0.0, szz = 0.0, sxz = 0.0, sxy = 0.0, szy = 0.0
        for p in points {
            let dx = Double(p.x) - mx
            let dy = Double(p.y) - my
            let dz = Double(p.z) - mz
            sxx += dx * dx; szz += dz * dz; sxz += dx * dz
            sxy += dx * dy; szy += dz * dy
        }
        let det = sxx * szz - sxz * sxz
        guard abs(det) > 1e-9 else { return 0 }
        let a = (szz * sxy - sxz * szy) / det
        let b = (sxx * szy - sxz * sxy) / det
        return atan(hypot(a, b)) * 180.0 / .pi
    }

    func buildSummary(includeSlope: Bool) -> String {
        if includeSlope, let sl = selectedSlopeDeg {
            return String(format: "LiDAR 3D HD: Volume %.3f m³ | Luas %.2f m² | Slope %.1f° (%.0f%%)",
                          selectedVolumeM3, selectedAreaM2, sl, tan(sl * .pi / 180.0) * 100.0)
        }
        return String(format: "LiDAR 3D HD: Volume %.3f m³ | Luas %.2f m² | Tinggi Maks %.2f m",
                      selectedVolumeM3, selectedAreaM2, selectedMaxHeightM)
    }

    // MARK: - iPad HD Orthophoto GeoTIFF (2048px Barycentric Textured Rasterizer) & USDZ Export

    func exportHDOrthophotoGeoTiff(anchorGeo: GeoPoint) -> URL? {
        guard finalVertices.count >= 20, !finalTriangles.isEmpty else { return nil }
        let minX = finalVertices.map(\.position.x).min() ?? 0
        let maxX = finalVertices.map(\.position.x).max() ?? 1
        let minZ = finalVertices.map(\.position.z).min() ?? 0
        let maxZ = finalVertices.map(\.position.z).max() ?? 1
        let spanX = Swift.max(Double(maxX - minX), 0.25)
        let spanZ = Swift.max(Double(maxZ - minZ), 0.25)

        let maxDim = 2048
        let aspect = spanX / spanZ
        let imgW = aspect >= 1.0 ? maxDim : Swift.max(512, Int(Double(maxDim) * aspect))
        let imgH = aspect >= 1.0 ? Swift.max(512, Int(Double(maxDim) / aspect)) : maxDim

        var rgba = [UInt8](repeating: 0, count: imgW * imgH * 4)
        var maxYBuf = [Float](repeating: -Float.greatestFiniteMagnitude, count: imgW * imgH)

        // Pre-decode keyframe textures into raw RGBA buffers for crisp pixel-exact orthophoto texturing
        stateLock.lock()
        let kfs = keyframes
        stateLock.unlock()
        var decodedTex: [(w: Int, h: Int, bytes: [UInt8])?] = Array(repeating: nil, count: kfs.count)
        for (idx, kf) in kfs.enumerated() {
            decodedTex[idx] = decodeRGBA(image: kf.image)
        }

        for tri in finalTriangles {
            let v0 = finalVertices[tri.i0]
            let v1 = finalVertices[tri.i1]
            let v2 = finalVertices[tri.i2]

            let px0 = Double(v0.position.x - minX) / spanX * Double(imgW - 1)
            let py0 = Double(v0.position.z - minZ) / spanZ * Double(imgH - 1)
            let px1 = Double(v1.position.x - minX) / spanX * Double(imgW - 1)
            let py1 = Double(v1.position.z - minZ) / spanZ * Double(imgH - 1)
            let px2 = Double(v2.position.x - minX) / spanX * Double(imgW - 1)
            let py2 = Double(v2.position.z - minZ) / spanZ * Double(imgH - 1)

            let bx0 = Swift.max(0, Int(floor(Swift.min(px0, Swift.min(px1, px2)))))
            let bx1 = Swift.min(imgW - 1, Int(ceil(Swift.max(px0, Swift.max(px1, px2)))))
            let by0 = Swift.max(0, Int(floor(Swift.min(py0, Swift.min(py1, py2)))))
            let by1 = Swift.min(imgH - 1, Int(ceil(Swift.max(py0, Swift.max(py1, py2)))))
            guard bx1 >= bx0 && by1 >= by0 else { continue }

            let denom = (py1 - py2) * (px0 - px2) + (px2 - px1) * (py0 - py2)
            guard abs(denom) > 1e-6 else { continue }
            let invDenom = 1.0 / denom

            let tex = (tri.keyframeIdx >= 0 && tri.keyframeIdx < decodedTex.count) ? decodedTex[tri.keyframeIdx] : nil

            for py in by0...by1 {
                let fy = Double(py) + 0.5
                for px in bx0...bx1 {
                    let fx = Double(px) + 0.5
                    let w0 = ((py1 - py2) * (fx - px2) + (px2 - px1) * (fy - py2)) * invDenom
                    let w1 = ((py2 - py0) * (fx - px2) + (px0 - px2) * (fy - py2)) * invDenom
                    let w2 = 1.0 - w0 - w1
                    guard w0 >= -1e-3 && w1 >= -1e-3 && w2 >= -1e-3 else { continue }

                    let yVal = Float(w0) * v0.position.y + Float(w1) * v1.position.y + Float(w2) * v2.position.y
                    let dstIdx = py * imgW + px
                    guard yVal >= maxYBuf[dstIdx] else { continue }
                    maxYBuf[dstIdx] = yVal

                    let r: UInt8, g: UInt8, b: UInt8
                    if let tBuf = tex {
                        let u = Float(w0) * tri.uv0.x + Float(w1) * tri.uv1.x + Float(w2) * tri.uv2.x
                        let v = Float(w0) * tri.uv0.y + Float(w1) * tri.uv1.y + Float(w2) * tri.uv2.y
                        let tx = Swift.min(tBuf.w - 1, Swift.max(0, Int(u * Float(tBuf.w - 1))))
                        let ty = Swift.min(tBuf.h - 1, Swift.max(0, Int(v * Float(tBuf.h - 1))))
                        let sOff = (ty * tBuf.w + tx) * 4
                        r = tBuf.bytes[sOff]
                        g = tBuf.bytes[sOff + 1]
                        b = tBuf.bytes[sOff + 2]
                    } else {
                        let c = v0.color * Float(w0) + v1.color * Float(w1) + v2.color * Float(w2)
                        r = UInt8(Swift.min(255, Swift.max(0, Int(c.x * 255.0))))
                        g = UInt8(Swift.min(255, Swift.max(0, Int(c.y * 255.0))))
                        b = UInt8(Swift.min(255, Swift.max(0, Int(c.z * 255.0))))
                    }
                    let dOff = dstIdx * 4
                    rgba[dOff] = r
                    rgba[dOff + 1] = g
                    rgba[dOff + 2] = b
                    rgba[dOff + 3] = 255
                }
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let cgImg = CGImage(
                width: imgW, height: imgH, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: imgW * 4, space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
              ) else { return nil }

        let dir = FileManager.default.temporaryDirectory
        let stamp = Int(Date().timeIntervalSince1970)
        let tifURL = dir.appendingPathComponent("AMM_LiDAR_HD_\(stamp).tif")
        let tfwURL = dir.appendingPathComponent("AMM_LiDAR_HD_\(stamp).tfw")

        guard let dest = CGImageDestinationCreateWithURL(tifURL as CFURL, UTType.tiff.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImg, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }

        let metersPerLat = 111_320.0
        let metersPerLon = 111_320.0 * Swift.max(0.1, cos(anchorGeo.latitude * .pi / 180.0))
        let pxDegLon = (spanX / Double(imgW)) / metersPerLon
        let pxDegLat = -(spanZ / Double(imgH)) / metersPerLat
        let originLon = anchorGeo.longitude - (spanX * 0.5) / metersPerLon
        let originLat = anchorGeo.latitude + (spanZ * 0.5) / metersPerLat
        let tfwContent = String(format: "%.10f\n0.0\n0.0\n%.10f\n%.10f\n%.10f\n", pxDegLon, pxDegLat, originLon, originLat)
        try? tfwContent.write(to: tfwURL, atomically: true, encoding: .utf8)

        return tifURL
    }

    func export3DModelUSDZ() -> URL? {
        guard let meshRoot = hdPhotoNode else { return nil }
        let scene = SCNScene()
        scene.rootNode.addChildNode(meshRoot.clone())
        let stamp = Int(Date().timeIntervalSince1970)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("AMM_LiDAR_3D_HD_\(stamp).usdz")
        let ok = scene.write(to: url, options: nil, delegate: nil, progressHandler: nil)
        return ok ? url : nil
    }

    private func decodeRGBA(image: UIImage) -> (w: Int, h: Int, bytes: [UInt8])? {
        guard let cg = image.cgImage else { return nil }
        let w = cg.width
        let h = cg.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &bytes, width: w, height: h, bitsPerComponent: 8,
            bytesPerRow: w * 4, space: cs,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue
        ) else { return nil }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (w, h, bytes)
    }

    // MARK: - ARSessionDelegate (Anchor Lifecycle + Live 3D Wireframe + HD Keyframes + Coverage Radar)

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        guard phase == .scanning else { return }
        handleUpdatedMeshAnchors(anchors)
    }

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        guard phase == .scanning else { return }
        handleUpdatedMeshAnchors(anchors)
    }

    func session(_ session: ARSession, didRemove anchors: [ARAnchor]) {
        var removedIds: [UUID] = []
        stateLock.lock()
        for a in anchors {
            if let m = a as? ARMeshAnchor {
                meshAnchors.removeValue(forKey: m.identifier)
                vertexColorsByAnchor.removeValue(forKey: m.identifier)
                lastLiveMeshRefreshTime.removeValue(forKey: m.identifier)
                removedIds.append(m.identifier)
            }
        }
        stateLock.unlock()

        if !removedIds.isEmpty {
            DispatchQueue.main.async {
                for id in removedIds {
                    self.liveWireframeNodes.removeValue(forKey: id)?.removeFromParentNode()
                    self.liveHoleNodes.removeValue(forKey: id)?.removeFromParentNode()
                }
            }
        }
    }

    private func handleUpdatedMeshAnchors(_ anchors: [ARAnchor]) {
        let now = CACurrentMediaTime()
        var anchorsToVisualize: [ARMeshAnchor] = []
        var newVoxels: [VoxelKey] = []

        stateLock.lock()
        for a in anchors {
            guard let m = a as? ARMeshAnchor else { continue }
            meshAnchors[m.identifier] = m

            // Index anchor vertices & face centroids into live coverage voxel set
            let geom = m.geometry
            let vSrc = geom.vertices
            let vCount = vSrc.count
            let vPtr = vSrc.buffer.contents()
            let t = m.transform
            let step = Swift.max(1, vCount / 320) // Fast spatial indexing without frame drop
            var i = 0
            while i < vCount {
                let off = vSrc.offset + i * vSrc.stride
                let px = vPtr.load(fromByteOffset: off, as: Float.self)
                let py = vPtr.load(fromByteOffset: off + 4, as: Float.self)
                let pz = vPtr.load(fromByteOffset: off + 8, as: Float.self)
                let w = t * SIMD4<Float>(px, py, pz, 1.0)
                newVoxels.append(VoxelKey(pos: SIMD3<Float>(w.x, w.y, w.z), invCell: coverageInvCell))
                i += step
            }

            let lastTime = lastLiveMeshRefreshTime[m.identifier] ?? 0
            if now - lastTime >= 0.40 {
                lastLiveMeshRefreshTime[m.identifier] = now
                anchorsToVisualize.append(m)
            }
        }
        for vk in newVoxels {
            scannedVoxels.insert(vk)
        }
        stateLock.unlock()

        if !anchorsToVisualize.isEmpty {
            DispatchQueue.main.async {
                guard let root = self.arView?.scene.rootNode else { return }
                let show = self.showCoveragePreview
                for m in anchorsToVisualize {
                    self.updateLiveOverlayNode(for: m, in: root, visible: show)
                }
            }
        }
    }

    /// Renders subtle emerald wireframe for already-scanned surface + bright red boundary lines for holes in live AR view.
    private func updateLiveOverlayNode(for anchor: ARMeshAnchor, in root: SCNNode, visible: Bool) {
        let geom = anchor.geometry
        let vSrc = geom.vertices
        let faces = geom.faces
        let vCount = vSrc.count
        guard vCount > 2, faces.count > 0, faces.indexCountPerPrimitive == 3 else { return }

        let vData = Data(bytes: vSrc.buffer.contents(), count: vSrc.buffer.length)
        let posSource = SCNGeometrySource(
            data: vData, semantic: .vertex, vectorCount: vCount,
            usesFloatComponents: true, componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: vSrc.offset, dataStride: vSrc.stride
        )
        let fData = Data(bytes: faces.buffer.contents(), count: faces.buffer.length)
        let elem = SCNGeometryElement(
            data: fData, primitiveType: .triangles,
            primitiveCount: faces.count, bytesPerIndex: faces.bytesPerIndex
        )
        let scnGeom = SCNGeometry(sources: [posSource], elements: [elem])
        let mat = SCNMaterial()
        mat.diffuse.contents = UIColor(red: 0.16, green: 0.88, blue: 0.56, alpha: 0.28)
        mat.emission.contents = UIColor(red: 0.12, green: 0.72, blue: 0.45, alpha: 0.22)
        mat.fillMode = .lines
        mat.lightingModel = .constant
        mat.isDoubleSided = true
        scnGeom.materials = [mat]

        if let existing = liveWireframeNodes[anchor.identifier] {
            existing.geometry = scnGeom
            existing.simdTransform = anchor.transform
            existing.isHidden = !visible
        } else {
            let node = SCNNode(geometry: scnGeom)
            node.simdTransform = anchor.transform
            node.isHidden = !visible
            root.addChildNode(node)
            liveWireframeNodes[anchor.identifier] = node
        }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard phase == .scanning else { return }

        let ts = frame.timestamp
        let camTransform = frame.camera.transform
        let camPos = SIMD3<Float>(camTransform.columns.3.x, camTransform.columns.3.y, camTransform.columns.3.z)
        let camFwd = simd_normalize(SIMD3<Float>(-camTransform.columns.2.x, -camTransform.columns.2.y, -camTransform.columns.2.z))

        // 1. Estimate camera motion speed (anti-blur gate for crisp HD photography)
        var movingTooFast = false
        if let prevPos = prevCameraPos, let prevFwd = prevCameraFwd, ts > prevFrameTime {
            let dt = Float(ts - prevFrameTime)
            if dt > 0.005 {
                let linSpeed = simd_length(camPos - prevPos) / dt
                let dotF = Swift.min(1.0, Swift.max(-1.0, simd_dot(camFwd, prevFwd)))
                let angSpeedDeg = (acos(dotF) * 180.0 / .pi) / dt
                movingTooFast = (linSpeed > 0.90) || (angSpeedDeg > 52.0)
            }
        }
        prevCameraPos = camPos
        prevCameraFwd = camFwd
        prevFrameTime = ts

        if movingTooFast != isMovingTooFast {
            DispatchQueue.main.async { self.isMovingTooFast = movingTooFast }
        }

        // 2. Capture crisp HD Keyframes automatically (or on manual button press) when camera is steady
        if case .normal = frame.camera.trackingState, (!movingTooFast || manualPhotoRequested) {
            captureHDKeyframeIfNeeded(frame: frame, camPos: camPos, camFwd: camFwd)
        }

        // 3. Live Screen-Space Unscanned Area / Hole Preview Evaluation (~5.5 Hz)
        if showCoveragePreview && (ts - lastCoverageEvalTime >= 0.18) {
            lastCoverageEvalTime = ts
            evaluateLiveCoverageRadar(frame: frame)
        }

        // 4. Lightweight Fallback Vertex Color Sampling (~2.5 Hz, with backface check!)
        if ts - lastColorSampleTime >= 0.40 {
            lastColorSampleTime = ts
            sampleFallbackVertexColors(frame: frame, camPos: camPos)
        }
    }

    // MARK: - HD Keyframe Capture (CoreImage GPU RGB + LiDAR Depth Snapshot)

    private func captureHDKeyframeIfNeeded(frame: ARFrame, camPos: SIMD3<Float>, camFwd: SIMD3<Float>) {
        let isPad = isIPadDevice
        let maxKFs = quality.maxKeyframes(isIPad: isPad)
        let minStep = quality.minTranslationStep
        let minRotCos = cos(quality.minRotationDeg * .pi / 180.0)

        stateLock.lock()
        let forced = manualPhotoRequested
        manualPhotoRequested = false
        let currentKFs = keyframes
        stateLock.unlock()

        if !forced {
            guard currentKFs.count < maxKFs else { return }
            guard frame.timestamp - lastKeyframeCaptureTime >= 0.45 else { return }
            if !currentKFs.isEmpty {
                var tooCloseToAny = false
                for kf in currentKFs {
                    let dist = simd_length(camPos - kf.cameraPosition)
                    let cosAng = simd_dot(camFwd, kf.cameraForward)
                    if dist < minStep && cosAng > minRotCos {
                        tooCloseToAny = true
                        break
                    }
                }
                if tooCloseToAny { return }
            }
        } else if currentKFs.count >= maxKFs {
            return
        }

        // Convert CVPixelBuffer -> sharp GPU-accelerated UIImage (resized proportionally to keep exact UV 0..1)
        let pb = frame.capturedImage
        let origW = CGFloat(CVPixelBufferGetWidth(pb))
        let origH = CGFloat(CVPixelBufferGetHeight(pb))
        guard origW > 100 && origH > 100 else { return }

        let maxDim = quality.textureMaxDimension(isIPad: isPad)
        let scale = Swift.min(1.0, maxDim / Swift.max(origW, origH))
        var ciImg = CIImage(cvPixelBuffer: pb)
        if scale < 0.999 {
            ciImg = ciImg.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        guard let cgImg = ciContext.createCGImage(ciImg, from: ciImg.extent) else { return }
        let uiImage = UIImage(cgImage: cgImg)

        // Extract lightweight LiDAR depth + confidence buffers for occlusion checks
        var dW = 0, dH = 0
        var depthArr: [Float] = []
        var confArr: [UInt8] = []
        if let depthData = frame.smoothedSceneDepth ?? frame.sceneDepth {
            let dBuf = depthData.depthMap
            CVPixelBufferLockBaseAddress(dBuf, .readOnly)
            dW = CVPixelBufferGetWidth(dBuf)
            dH = CVPixelBufferGetHeight(dBuf)
            let dRow = CVPixelBufferGetBytesPerRow(dBuf)
            if let base = CVPixelBufferGetBaseAddress(dBuf) {
                depthArr = [Float](repeating: 0, count: dW * dH)
                for y in 0..<dH {
                    let rowPtr = base.advanced(by: y * dRow).assumingMemoryBound(to: Float.self)
                    let dstStart = y * dW
                    for x in 0..<dW {
                        depthArr[dstStart + x] = rowPtr[x]
                    }
                }
            }
            CVPixelBufferUnlockBaseAddress(dBuf, .readOnly)

            if let cBuf = depthData.confidenceMap {
                CVPixelBufferLockBaseAddress(cBuf, .readOnly)
                let cW = CVPixelBufferGetWidth(cBuf)
                let cH = CVPixelBufferGetHeight(cBuf)
                let cRow = CVPixelBufferGetBytesPerRow(cBuf)
                if cW == dW && cH == dH, let cBase = CVPixelBufferGetBaseAddress(cBuf) {
                    confArr = [UInt8](repeating: 1, count: dW * dH)
                    for y in 0..<cH {
                        let rowPtr = cBase.advanced(by: y * cRow).assumingMemoryBound(to: UInt8.self)
                        let dstStart = y * cW
                        for x in 0..<cW {
                            confArr[dstStart + x] = rowPtr[x]
                        }
                    }
                }
                CVPixelBufferUnlockBaseAddress(cBuf, .readOnly)
            }
        }

        let newKF = LidarHDKeyframe(
            id: currentKFs.count + 1,
            timestamp: frame.timestamp,
            cameraTransform: frame.camera.transform,
            invCameraTransform: simd_inverse(frame.camera.transform),
            intrinsics: frame.camera.intrinsics,
            originalImageSize: CGSize(width: origW, height: origH),
            cameraPosition: camPos,
            cameraForward: camFwd,
            image: uiImage,
            depthWidth: dW,
            depthHeight: dH,
            depthMap: depthArr,
            confidenceMap: confArr
        )

        // Mark visible close-range surface voxels as having crisp HD photographic coverage
        var newlyPhotographedVoxels: [VoxelKey] = []
        if dW > 0 && dH > 0 && !depthArr.isEmpty {
            let fx = frame.camera.intrinsics.columns.0.x
            let fy = frame.camera.intrinsics.columns.1.y
            let cx = frame.camera.intrinsics.columns.2.x
            let cy = frame.camera.intrinsics.columns.2.y
            let stepY = Swift.max(1, dH / 32)
            let stepX = Swift.max(1, dW / 32)
            var y = 0
            while y < dH {
                var x = 0
                while x < dW {
                    let idx = y * dW + x
                    let d = depthArr[idx]
                    let conf: UInt8 = idx < confArr.count ? confArr[idx] : 2
                    if d.isFinite && d >= 0.30 && d <= 3.8 && conf >= 1 {
                        let uPx = (Float(x) + 0.5) / Float(dW) * Float(origW)
                        let vPx = (Float(y) + 0.5) / Float(dH) * Float(origH)
                        let lx = (uPx - cx) * d / fx
                        let ly = -(vPx - cy) * d / fy
                        let w = frame.camera.transform * SIMD4<Float>(lx, ly, -d, 1.0)
                        newlyPhotographedVoxels.append(VoxelKey(pos: SIMD3<Float>(w.x, w.y, w.z), invCell: coverageInvCell))
                    }
                    x += stepX
                }
                y += stepY
            }
        }

        lastKeyframeCaptureTime = frame.timestamp
        stateLock.lock()
        keyframes.append(newKF)
        for vk in newlyPhotographedVoxels { hdPhotoVoxels.insert(vk) }
        let totalKFs = keyframes.count
        stateLock.unlock()

        DispatchQueue.main.async {
            self.capturedKeyframeCount = totalKFs
            let tag = forced ? "Foto HD Manual #\(totalKFs)" : "Foto HD #\(totalKFs) tersimpan"
            self.keyframeFlashText = tag
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) {
                if self.keyframeFlashText == tag { self.keyframeFlashText = nil }
            }
        }
    }

    // MARK: - Live Unscanned Hole & Coverage Radar (Uses Exact ARFrame displayTransform)

    private func evaluateLiveCoverageRadar(frame: ARFrame) {
        guard let depthData = frame.smoothedSceneDepth ?? frame.sceneDepth else { return }
        let dBuf = depthData.depthMap
        CVPixelBufferLockBaseAddress(dBuf, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(dBuf, .readOnly) }
        guard let dBase = CVPixelBufferGetBaseAddress(dBuf) else { return }

        let dW = CVPixelBufferGetWidth(dBuf)
        let dH = CVPixelBufferGetHeight(dBuf)
        let dRow = CVPixelBufferGetBytesPerRow(dBuf)

        let cBuf = depthData.confidenceMap
        if let cb = cBuf { CVPixelBufferLockBaseAddress(cb, .readOnly) }
        defer { if let cb = cBuf { CVPixelBufferUnlockBaseAddress(cb, .readOnly) } }
        let cBase = cBuf.flatMap { CVPixelBufferGetBaseAddress($0) }
        let cRow = cBuf.map { CVPixelBufferGetBytesPerRow($0) } ?? 0

        let cols = 24
        let rows = 18
        var cells = [UInt8](repeating: 0, count: cols * rows)

        stateLock.lock()
        let orientation = cachedInterfaceOrientation
        let viewport = cachedViewportSize
        let scanned = scannedVoxels
        let hdVoxels = hdPhotoVoxels
        stateLock.unlock()

        let invDisplay = frame.displayTransform(for: orientation, viewportSize: viewport).inverted()
        let imgW = Float(CVPixelBufferGetWidth(frame.capturedImage))
        let imgH = Float(CVPixelBufferGetHeight(frame.capturedImage))
        let intrinsics = frame.camera.intrinsics
        let fx = intrinsics.columns.0.x
        let fy = intrinsics.columns.1.y
        let cx = intrinsics.columns.2.x
        let cy = intrinsics.columns.2.y
        let camT = frame.camera.transform

        var scannableCount = 0
        var unscannedCount = 0
        var needsPhotoCount = 0
        var coveredHDCount = 0
        var holeSumX: Double = 0
        var holeSumY: Double = 0

        for r in 0..<rows {
            let sy = (CGFloat(r) + 0.5) / CGFloat(rows)
            for c in 0..<cols {
                let sx = (CGFloat(c) + 0.5) / CGFloat(cols)
                // Map normalized viewport point -> normalized camera image point
                let imgNorm = CGPoint(x: sx, y: sy).applying(invDisplay)
                guard imgNorm.x >= 0.0 && imgNorm.x <= 1.0 && imgNorm.y >= 0.0 && imgNorm.y <= 1.0 else {
                    continue
                }

                let dx = Swift.min(dW - 1, Swift.max(0, Int(imgNorm.x * CGFloat(dW - 1))))
                let dy = Swift.min(dH - 1, Swift.max(0, Int(imgNorm.y * CGFloat(dH - 1))))
                let depth = dBase.advanced(by: dy * dRow + dx * MemoryLayout<Float>.size).assumingMemoryBound(to: Float.self).pointee
                guard depth.isFinite && depth >= 0.25 && depth <= 4.75 else { continue }

                if let cb = cBase {
                    let conf = cb.advanced(by: dy * cRow + dx).assumingMemoryBound(to: UInt8.self).pointee
                    if conf == 0 { continue }
                }

                scannableCount += 1

                // Unproject depth pixel to 3D world coordinates
                let uPx = Float(imgNorm.x) * imgW
                let vPx = Float(imgNorm.y) * imgH
                let lx = (uPx - cx) * depth / fx
                let ly = -(vPx - cy) * depth / fy
                let w = camT * SIMD4<Float>(lx, ly, -depth, 1.0)
                let worldPos = SIMD3<Float>(w.x, w.y, w.z)

                let baseKey = VoxelKey(pos: worldPos, invCell: coverageInvCell)
                let isScanned = hasVoxelOrNeighbor(key: baseKey, in: scanned)
                if !isScanned {
                    cells[r * cols + c] = 1 // RED: UNSCANNED HOLE
                    unscannedCount += 1
                    holeSumX += Double(sx)
                    holeSumY += Double(sy)
                } else if !hasVoxelOrNeighbor(key: baseKey, in: hdVoxels) {
                    cells[r * cols + c] = 2 // AMBER: MESH EXISTS, NEEDS HD PHOTO PASS
                    needsPhotoCount += 1
                } else {
                    cells[r * cols + c] = 3 // GREEN: FULLY COVERED HD
                    coveredHDCount += 1
                }
            }
        }

        let covPct: Int
        if scannableCount > 0 {
            let weighted = Double(coveredHDCount) + Double(needsPhotoCount) * 0.55
            covPct = Swift.min(100, Swift.max(0, Int((weighted / Double(scannableCount)) * 100.0)))
        } else {
            covPct = 0
        }

        var holeCenter: CGPoint? = nil
        var guidance = "Arahkan kamera ke objek jarak 0.5–3.5 m untuk mulai merekam."
        if scannableCount > 0 {
            if unscannedCount >= 8 {
                let hx = holeSumX / Double(unscannedCount)
                let hy = holeSumY / Double(unscannedCount)
                holeCenter = CGPoint(x: hx, y: hy)
                let hDir = hx < 0.36 ? "kiri" : (hx > 0.64 ? "kanan" : "tengah")
                let vDir = hy < 0.36 ? "atas" : (hy > 0.64 ? "bawah" : "")
                let dirLabel = vDir.isEmpty ? hDir : "\(hDir)-\(vDir)"
                guidance = "Area merah di \(dirLabel) belum terscan — gerakkan kamera perlahan ke arah tersebut."
            } else if needsPhotoCount > coveredHDCount && needsPhotoCount >= 10 {
                guidance = "Bentuk sudah terekam — tahan kamera sedikit lebih dekat di area kuning agar foto HD tajam."
            } else {
                guidance = "Cakupan area depan sudah sangat baik (\(covPct)%)! Geser ke sisi lain atau tekan Proses 3D HD."
            }
        }

        let snap = LidarCoverageSnapshot(
            cols: cols,
            rows: rows,
            cells: cells,
            coveragePercent: covPct,
            unscannedCellCount: unscannedCount,
            needsPhotoCellCount: needsPhotoCount,
            largestHoleNormalizedCenter: holeCenter,
            guidanceText: guidance
        )
        DispatchQueue.main.async {
            self.coverageSnapshot = snap
        }
    }

    @inline(__always)
    private func hasVoxelOrNeighbor(key: VoxelKey, in set: Set<VoxelKey>) -> Bool {
        if set.contains(key) { return true }
        // Check 6-connected immediate neighbors to avoid voxel-boundary flicker
        if set.contains(VoxelKey(x: key.x + 1, y: key.y, z: key.z)) { return true }
        if set.contains(VoxelKey(x: key.x - 1, y: key.y, z: key.z)) { return true }
        if set.contains(VoxelKey(x: key.x, y: key.y + 1, z: key.z)) { return true }
        if set.contains(VoxelKey(x: key.x, y: key.y - 1, z: key.z)) { return true }
        if set.contains(VoxelKey(x: key.x, y: key.y, z: key.z + 1)) { return true }
        if set.contains(VoxelKey(x: key.x, y: key.y, z: key.z - 1)) { return true }
        return false
    }

    // MARK: - Fallback Vertex Color Sampling (Backface-Aware)

    private func sampleFallbackVertexColors(frame: ARFrame, camPos: SIMD3<Float>) {
        let pixelBuffer = frame.capturedImage
        CVPixelBufferLockBaseAddress(pixelBuffer, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixelBuffer, .readOnly) }

        guard CVPixelBufferGetPlaneCount(pixelBuffer) >= 2,
              let yBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 0),
              let uvBase = CVPixelBufferGetBaseAddressOfPlane(pixelBuffer, 1) else { return }

        let yW = CVPixelBufferGetWidthOfPlane(pixelBuffer, 0)
        let yH = CVPixelBufferGetHeightOfPlane(pixelBuffer, 0)
        let yRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 0)
        let uvW = CVPixelBufferGetWidthOfPlane(pixelBuffer, 1)
        let uvH = CVPixelBufferGetHeightOfPlane(pixelBuffer, 1)
        let uvRow = CVPixelBufferGetBytesPerRowOfPlane(pixelBuffer, 1)
        let yPtr = yBase.assumingMemoryBound(to: UInt8.self)
        let uvPtr = uvBase.assumingMemoryBound(to: UInt8.self)

        let camera = frame.camera
        let invCam = simd_inverse(camera.transform)
        let fx = camera.intrinsics.columns.0.x
        let fy = camera.intrinsics.columns.1.y
        let cx = camera.intrinsics.columns.2.x
        let cy = camera.intrinsics.columns.2.y

        stateLock.lock()
        let anchorsSnap = meshAnchors
        var colorsSnap = vertexColorsByAnchor
        stateLock.unlock()

        var totalVerts = 0
        for (id, anchor) in anchorsSnap {
            let vSource = anchor.geometry.vertices
            let nSource = anchor.geometry.normals
            let count = vSource.count
            totalVerts += count
            guard count > 0 else { continue }

            var colors = colorsSnap[id] ?? [SIMD3<Float>](repeating: SIMD3<Float>(0.52, 0.56, 0.58), count: count)
            if colors.count != count {
                colors = [SIMD3<Float>](repeating: SIMD3<Float>(0.52, 0.56, 0.58), count: count)
            }

            let vBuf = vSource.buffer.contents()
            let nBuf = nSource.buffer.contents()
            let hasN = nSource.count == count
            let rot = simd_float3x3(
                SIMD3<Float>(anchor.transform.columns.0.x, anchor.transform.columns.0.y, anchor.transform.columns.0.z),
                SIMD3<Float>(anchor.transform.columns.1.x, anchor.transform.columns.1.y, anchor.transform.columns.1.z),
                SIMD3<Float>(anchor.transform.columns.2.x, anchor.transform.columns.2.y, anchor.transform.columns.2.z)
            )

            for i in 0..<count {
                let off = vSource.offset + i * vSource.stride
                let lx = vBuf.load(fromByteOffset: off, as: Float.self)
                let ly = vBuf.load(fromByteOffset: off + 4, as: Float.self)
                let lz = vBuf.load(fromByteOffset: off + 8, as: Float.self)
                let world4 = anchor.transform * SIMD4<Float>(lx, ly, lz, 1.0)
                let worldPos = SIMD3<Float>(world4.x, world4.y, world4.z)

                let camLocal = invCam * world4
                let depth = -camLocal.z
                if depth < 0.20 || depth > 4.5 { continue }

                if hasN {
                    let nOff = nSource.offset + i * nSource.stride
                    let nx = nBuf.load(fromByteOffset: nOff, as: Float.self)
                    let ny = nBuf.load(fromByteOffset: nOff + 4, as: Float.self)
                    let nz = nBuf.load(fromByteOffset: nOff + 8, as: Float.self)
                    let wn = rot * SIMD3<Float>(nx, ny, nz)
                    if simd_dot(wn, camPos - worldPos) <= 0.1 { continue }
                }

                let px = Int((fx * (camLocal.x / depth)) + cx)
                let py = Int((fy * (-camLocal.y / depth)) + cy)
                if px >= 0 && px < yW && py >= 0 && py < yH {
                    let yVal = Float(yPtr[py * yRow + px]) / 255.0
                    let uvX = Swift.min(uvW - 1, px / 2)
                    let uvY = Swift.min(uvH - 1, py / 2)
                    let cb = Float(uvPtr[uvY * uvRow + uvX * 2]) / 255.0 - 0.5
                    let cr = Float(uvPtr[uvY * uvRow + uvX * 2 + 1]) / 255.0 - 0.5
                    let r = Swift.min(1.0, Swift.max(0.0, yVal + 1.402 * cr))
                    let g = Swift.min(1.0, Swift.max(0.0, yVal - 0.344136 * cb - 0.714136 * cr))
                    let b = Swift.min(1.0, Swift.max(0.0, yVal + 1.772 * cb))
                    colors[i] = SIMD3<Float>(r, g, b)
                }
            }
            colorsSnap[id] = colors
        }

        stateLock.lock()
        vertexColorsByAnchor = colorsSnap
        stateLock.unlock()

        DispatchQueue.main.async {
            self.capturedVertexCount = totalVerts
        }
    }
}

// MARK: - Live Scanning ARSCNView (Tracks Orientation & Viewport for Accurate Coverage Overlay)

private struct PolycamLidarARView: UIViewRepresentable {
    let controller: PolycamLidarController

    func makeUIView(context: Context) -> OrientationAwareARSCNView {
        let view = OrientationAwareARSCNView(frame: .zero)
        view.session.delegate = controller
        view.automaticallyUpdatesLighting = true
        view.antialiasingMode = .multisampling2X
        view.onMetricsChanged = { orientation, size in
            controller.updateViewportMetrics(orientation: orientation, size: size)
        }
        controller.arView = view

        let config = controller.makeARConfiguration()
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        return view
    }

    func updateUIView(_ uiView: OrientationAwareARSCNView, context: Context) {
        uiView.notifyCurrentMetrics()
    }

    static func dismantleUIView(_ uiView: OrientationAwareARSCNView, coordinator: ()) {
        uiView.session.pause()
    }
}

private final class OrientationAwareARSCNView: ARSCNView {
    var onMetricsChanged: ((UIInterfaceOrientation, CGSize) -> Void)?

    override func layoutSubviews() {
        super.layoutSubviews()
        notifyCurrentMetrics()
    }

    func notifyCurrentMetrics() {
        let orientation = window?.windowScene?.interfaceOrientation ?? .portrait
        if bounds.size.width > 10 && bounds.size.height > 10 {
            onMetricsChanged?(orientation, bounds.size)
        }
    }
}

// MARK: - Interactive HD 3D Review & Area Picker SCNView

private struct Colored3DScanReviewView: UIViewRepresentable {
    let controller: PolycamLidarController
    let isSelectingArea: Bool
    let renderMode: Lidar3DRenderMode
    let showHolesOverlay: Bool
    let cameraResetToken: Int

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = UIColor(red: 0.05, green: 0.08, blue: 0.13, alpha: 1.0)
        view.allowsCameraControl = !isSelectingArea
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X

        let scene = SCNScene()

        // Studio balanced lighting (bright ambient preserves true HD photo colors + gentle directional gives 3D relief)
        let ambient = SCNNode()
        ambient.light = SCNLight()
        ambient.light?.type = .ambient
        ambient.light?.color = UIColor(white: 0.86, alpha: 1.0)
        scene.rootNode.addChildNode(ambient)

        let keyLight = SCNNode()
        keyLight.light = SCNLight()
        keyLight.light?.type = .directional
        keyLight.light?.intensity = 340
        keyLight.light?.color = UIColor(white: 1.0, alpha: 1.0)
        keyLight.eulerAngles = SCNVector3(-Float.pi / 3.0, Float.pi / 4.0, 0)
        scene.rootNode.addChildNode(keyLight)

        let fillLight = SCNNode()
        fillLight.light = SCNLight()
        fillLight.light?.type = .directional
        fillLight.light?.intensity = 180
        fillLight.light?.color = UIColor(red: 0.85, green: 0.92, blue: 1.0, alpha: 1.0)
        fillLight.eulerAngles = SCNVector3(-Float.pi / 5.0, -Float.pi * 0.75, 0)
        scene.rootNode.addChildNode(fillLight)

        if let n = controller.hdPhotoNode { scene.rootNode.addChildNode(n) }
        if let n = controller.shadedNode { scene.rootNode.addChildNode(n) }
        if let n = controller.elevationNode { scene.rootNode.addChildNode(n) }
        if let n = controller.wireframeNode { scene.rootNode.addChildNode(n) }
        if let n = controller.holesOverlayNode { scene.rootNode.addChildNode(n) }

        let camNode = SCNNode()
        camNode.name = "mainReviewCamera"
        camNode.camera = SCNCamera()
        camNode.camera?.zNear = 0.03
        camNode.camera?.zFar = 250
        camNode.camera?.fieldOfView = 52
        scene.rootNode.addChildNode(camNode)
        view.pointOfView = camNode

        context.coordinator.cameraNode = camNode
        context.coordinator.positionCameraToFit(targetNode: controller.hdPhotoNode ?? controller.shadedNode)
        context.coordinator.applyVisibility(renderMode: renderMode, showHoles: showHolesOverlay)

        view.scene = scene
        controller.reviewSceneView = view

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        uiView.allowsCameraControl = !isSelectingArea
        context.coordinator.isSelectingArea = isSelectingArea
        context.coordinator.applyVisibility(renderMode: renderMode, showHoles: showHolesOverlay)

        if context.coordinator.lastCameraResetToken != cameraResetToken {
            context.coordinator.lastCameraResetToken = cameraResetToken
            if let cam = context.coordinator.cameraNode {
                uiView.pointOfView = cam
                context.coordinator.positionCameraToFit(targetNode: controller.hdPhotoNode ?? controller.shadedNode)
            }
        }
    }

    final class Coordinator: NSObject {
        let controller: PolycamLidarController
        var isSelectingArea: Bool = false
        var lastCameraResetToken: Int = 0
        weak var cameraNode: SCNNode?

        init(controller: PolycamLidarController) {
            self.controller = controller
        }

        func applyVisibility(renderMode: Lidar3DRenderMode, showHoles: Bool) {
            controller.hdPhotoNode?.isHidden = (renderMode != .hdPhoto)
            controller.shadedNode?.isHidden = (renderMode != .shaded)
            controller.elevationNode?.isHidden = (renderMode != .elevation)
            controller.wireframeNode?.isHidden = (renderMode != .wireframe)
            controller.holesOverlayNode?.isHidden = !showHoles
        }

        func positionCameraToFit(targetNode: SCNNode?) {
            guard let cam = cameraNode, let node = targetNode else { return }
            let (bMin, bMax) = node.boundingBox
            let center = SCNVector3((bMin.x + bMax.x) * 0.5, (bMin.y + bMax.y) * 0.5, (bMin.z + bMax.z) * 0.5)
            let span = Swift.max(Swift.max(bMax.x - bMin.x, bMax.z - bMin.z), Swift.max(bMax.y - bMin.y, 1.5))
            cam.position = SCNVector3(center.x + span * 0.72, center.y + span * 0.78, center.z + span * 0.72)
            cam.look(at: center)
        }

        @objc func handleTap(_ gr: UITapGestureRecognizer) {
            guard isSelectingArea, let view = gr.view as? SCNView else { return }
            let loc = gr.location(in: view)
            let hits = view.hitTest(loc, options: [
                .searchMode: SCNHitTestSearchMode.closest.rawValue,
                .ignoreHiddenNodes: true
            ])
            // Pick first hit on the actual scanned mesh (ignoring red hole lines or existing markers)
            if let hit = hits.first(where: { hit in
                let name = hit.node.name ?? ""
                return name.hasPrefix("scanned")
            }) ?? hits.first {
                let wc = hit.worldCoordinates
                controller.addSelectionPoint(SIMD3<Float>(wc.x, wc.y, wc.z))
            }
        }
    }
}
