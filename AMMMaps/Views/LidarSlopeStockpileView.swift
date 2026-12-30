import ARKit
import CoreVideo
import ImageIO
import SceneKit
import simd
import SwiftUI
import UIKit
import UniformTypeIdentifiers

enum LidarScannerPhase {
    case ready      // Live camera ready, waiting for user to press "Mulai Scan"
    case scanning   // Actively capturing LiDAR mesh + real RGB camera colors
    case paused     // Scan paused, can resume or finish to 3D model
    case review3D   // Interactive colored 3D mesh viewer with Select Area -> Volume (& Slope/GeoTIFF on iPad)
}

/// Polycam-Style Colored LiDAR 3D Scanner:
/// - **iPad Pro (LiDAR):** Colored 3D scan from live camera overlay + Select Area on 3D model to compute Volume & Slope (°/%) + Export GeoTIFF (.tif).
/// - **iPhone Pro (LiDAR):** Colored 3D scan from live camera overlay + Select Area on 3D model to compute Volume only.
/// - Never auto-calculates volume prematurely; every control button is cleanly responsive.
struct LidarSlopeStockpileSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @StateObject private var controller = PolycamLidarController()
    @State private var exportSuccessMsg: String? = nil

    private var isIPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    var body: some View {
        ZStack {
            if controller.phase == .review3D {
                Colored3DScanReviewView(
                    controller: controller,
                    isSelectingArea: controller.isSelectingArea
                )
                .ignoresSafeArea()
            } else {
                PolycamLidarARView(controller: controller)
                    .ignoresSafeArea()
            }

            // Top HUD Bar + Bottom Controls (strictly outside AR view hit-testing conflicts)
            VStack(spacing: 0) {
                topHeaderBar
                    .padding(.horizontal, 14)
                    .padding(.top, 10)

                Spacer()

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

                bottomControlDock
                    .padding(.horizontal, 14)
                    .padding(.bottom, 16)
            }
        }
        .onAppear {
            viewModel.locationManager.requestPermissionAndStart()
        }
    }

    // MARK: - Header Bar

    private var topHeaderBar: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("3D LIDAR SCANNER")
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
            if controller.phase == .review3D {
                Button {
                    controller.resumeScanningFromReview()
                } label: {
                    Label("Scan Ulang", systemImage: "camera.viewfinder")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.white.opacity(0.18))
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

    private var phaseBadgeText: String {
        switch controller.phase {
        case .ready: return "Siap Scan"
        case .scanning: return "Merekam 3D (\(controller.capturedVertexCount) ttk)"
        case .paused: return "Dijeda"
        case .review3D: return "Model 3D Berwarna"
        }
    }

    private var phaseBadgeColor: Color {
        switch controller.phase {
        case .ready: return Color(hex: 0x334155)
        case .scanning: return Color(hex: 0xDC2626)
        case .paused: return Color(hex: 0xD97706)
        case .review3D: return Color(hex: 0x059669)
        }
    }

    // MARK: - Bottom Control Dock

    @ViewBuilder
    private var bottomControlDock: some View {
        VStack(spacing: 10) {
            if controller.phase != .review3D {
                // Phase 1: Capture Controls (Explicit Start / Pause / Finish — NEVER auto-computes volume!)
                HStack(spacing: 10) {
                    if controller.phase == .ready || controller.phase == .paused {
                        Button {
                            controller.startOrResumeScan()
                        } label: {
                            Label(controller.phase == .ready ? "Mulai Scan 3D" : "Lanjut Scan", systemImage: "record.circle.fill")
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
                    }

                    if controller.capturedVertexCount > 30 {
                        Button {
                            controller.finishAndBuildColored3D()
                        } label: {
                            Label("Lihat 3D", systemImage: "cube.transparent.fill")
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
                // Phase 2: Interactive Colored 3D Model + Select Area -> Volume (& Slope + GeoTIFF on iPad)
                HStack(spacing: 8) {
                    metricBox("Volume Area", controller.selectedVolumeM3 > 0 ? String(format: "%.2f m³", controller.selectedVolumeM3) : "—", Color(hex: 0x4ADE80))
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
                     ? "Ketuk minimal 3 titik batas pada permukaan model 3D (\(controller.selectionPolygon3D.count) titik dipilih), lalu tekan Hitung."
                     : "1 jari putar model 3D berwarna • Tekan Pilih Area untuk menghitung volume di area tertentu.")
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
                            controller.clearAreaSelection()
                        } label: {
                            Image(systemName: "trash")
                                .padding(.vertical, 10)
                                .padding(.horizontal, 10)
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                    }
                }

                // Bottom Save / Export Row
                HStack(spacing: 8) {
                    if controller.selectedVolumeM3 > 0.001 {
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

                    // GeoTIFF Export — iPad ONLY (per user spec: iPhone limited to colored 3D + select area volume)
                    if isIPad {
                        Button {
                            let anchorGeo = viewModel.gpsState.geoPoint ?? viewModel.crosshairGeo ?? GeoPoint(latitude: -2.55, longitude: 118.0)
                            if let url = controller.exportColoredScanAsGeoTiff(anchorGeo: anchorGeo) {
                                viewModel.importGeoTiff(from: url)
                                exportSuccessMsg = "GeoTIFF 3D berhasil diekspor & dimuat ke Peta!"
                                DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                                    exportSuccessMsg = nil
                                }
                            } else {
                                exportSuccessMsg = "Gagal mengekspor GeoTIFF — pastikan hasil scan cukup"
                            }
                        } label: {
                            Label("Ekspor GeoTIFF", systemImage: "square.and.arrow.up")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0x7C3AED))
                    }
                }
            }
        }
        .padding(14)
        .ammLiquidGlass(cornerRadius: 18, isDark: true, tint: Color.black)
    }

    private func metricBox(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(spacing: 3) {
            Text(title).font(.caption2).foregroundColor(Color(hex: 0x94A3B8))
            Text(value).font(.caption.monospaced().weight(.heavy)).foregroundColor(color).lineLimit(1).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(Color.white.opacity(0.08))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
}

// MARK: - Colored LiDAR Mesh Capture & Selection Controller

struct ColoredMeshVertex {
    var position: SIMD3<Float>
    var color: SIMD3<Float> // RGB 0...1 sampled from live camera frame
}

final class PolycamLidarController: NSObject, ObservableObject, ARSessionDelegate {
    @Published var phase: LidarScannerPhase = .ready
    @Published var statusLine: String = "Tekan 'Mulai Scan 3D' lalu gerakkan kamera perlahan mengelilingi objek."
    @Published var capturedVertexCount: Int = 0
    @Published var isSelectingArea: Bool = false
    @Published var selectionPolygon3D: [SIMD3<Float>] = []
    @Published var selectedVolumeM3: Double = 0
    @Published var selectedAreaM2: Double = 0
    @Published var selectedMaxHeightM: Double = 0
    @Published var selectedSlopeDeg: Double? = nil
    @Published var builtColoredNode: SCNNode? = nil

    weak var arView: ARSCNView?
    weak var reviewSceneView: SCNView?

    private var meshAnchors: [UUID: ARMeshAnchor] = [:]
    private var vertexColorsByAnchor: [UUID: [SIMD3<Float>]] = [:]
    private var liveOverlayNodes: [UUID: SCNNode] = [:]
    private var finalVertices: [ColoredMeshVertex] = []
    private var finalTriangles: [(Int, Int, Int)] = []
    private var lastSampleTimestamp: TimeInterval = 0
    private var selectionVisualNode: SCNNode? = nil

    func startOrResumeScan() {
        phase = .scanning
        statusLine = "Memindai mesh LiDAR + warna kamera secara langsung..."
    }

    func pauseScan() {
        phase = .paused
        statusLine = "Scan dijeda (\(capturedVertexCount) titik). Tekan 'Lihat 3D' atau 'Lanjut Scan'."
    }

    func resumeScanningFromReview() {
        clearAreaSelection()
        builtColoredNode = nil
        phase = .scanning
        statusLine = "Melanjutkan scan 3D..."
    }

    func stopSession() {
        arView?.session.pause()
    }

    func resetAll() {
        meshAnchors.removeAll()
        vertexColorsByAnchor.removeAll()
        for n in liveOverlayNodes.values { n.removeFromParentNode() }
        liveOverlayNodes.removeAll()
        finalVertices.removeAll()
        finalTriangles.removeAll()
        builtColoredNode = nil
        clearAreaSelection()
        capturedVertexCount = 0
        phase = .ready
        statusLine = "Scan direset. Tekan 'Mulai Scan 3D' untuk mulai."
        if let view = arView {
            let config = ARWorldTrackingConfiguration()
            config.planeDetection = [.horizontal, .vertical]
            if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
                config.sceneReconstruction = .mesh
            }
            view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        }
    }

    func finishAndBuildColored3D() {
        arView?.session.pause()
        var verts: [ColoredMeshVertex] = []
        var tris: [(Int, Int, Int)] = []

        for (id, anchor) in meshAnchors {
            let geom = anchor.geometry
            let vSource = geom.vertices
            let vCount = vSource.count
            guard vCount > 0 else { continue }
            let baseIdx = verts.count
            let cachedColors = vertexColorsByAnchor[id]

            let vPtr = vSource.buffer.contents()
            for i in 0..<vCount {
                let off = vSource.offset + i * vSource.stride
                let px = vPtr.load(fromByteOffset: off, as: Float.self)
                let py = vPtr.load(fromByteOffset: off + 4, as: Float.self)
                let pz = vPtr.load(fromByteOffset: off + 8, as: Float.self)
                let w = anchor.transform * SIMD4<Float>(px, py, pz, 1)
                let col: SIMD3<Float> = (cachedColors != nil && i < cachedColors!.count)
                    ? cachedColors![i]
                    : SIMD3<Float>(0.55, 0.62, 0.58)
                verts.append(ColoredMeshVertex(position: SIMD3<Float>(w.x, w.y, w.z), color: col))
            }

            let faces = geom.faces
            let fPtr = faces.buffer.contents()
            let idxPerPrim = faces.indexCountPerPrimitive
            guard idxPerPrim == 3 else { continue }
            let bpi = faces.bytesPerIndex
            for f in 0..<faces.count {
                let baseOff = f * 3 * bpi
                let i0 = readIndex(ptr: fPtr, offset: baseOff, bytesPerIndex: bpi)
                let i1 = readIndex(ptr: fPtr, offset: baseOff + bpi, bytesPerIndex: bpi)
                let i2 = readIndex(ptr: fPtr, offset: baseOff + 2 * bpi, bytesPerIndex: bpi)
                if i0 < vCount && i1 < vCount && i2 < vCount {
                    tris.append((baseIdx + i0, baseIdx + i1, baseIdx + i2))
                }
            }
        }

        finalVertices = verts
        finalTriangles = tris
        builtColoredNode = buildSceneKitColoredMeshNode(vertices: verts, triangles: tris)
        isSelectingArea = true
        phase = .review3D
        statusLine = "Model 3D berwarna siap (\(verts.count) vertex). Ketuk 3+ titik pada model untuk memilih area."
    }

    private func readIndex(ptr: UnsafeMutableRawPointer, offset: Int, bytesPerIndex: Int) -> Int {
        if bytesPerIndex == 4 {
            return Int(ptr.advanced(by: offset).assumingMemoryBound(to: UInt32.self).pointee)
        } else {
            return Int(ptr.advanced(by: offset).assumingMemoryBound(to: UInt16.self).pointee)
        }
    }

    private func buildSceneKitColoredMeshNode(vertices: [ColoredMeshVertex], triangles: [(Int, Int, Int)]) -> SCNNode {
        let root = SCNNode()
        guard !vertices.isEmpty, !triangles.isEmpty else { return root }

        var posData = Data(capacity: vertices.count * MemoryLayout<SIMD3<Float>>.stride)
        var colData = Data(capacity: vertices.count * MemoryLayout<SIMD3<Float>>.stride)
        for v in vertices {
            var p = v.position
            var c = v.color
            withUnsafeBytes(of: &p) { posData.append(contentsOf: $0) }
            withUnsafeBytes(of: &c) { colData.append(contentsOf: $0) }
        }

        var idxData = Data(capacity: triangles.count * 3 * MemoryLayout<Int32>.stride)
        for t in triangles {
            var a = Int32(t.0), b = Int32(t.1), c = Int32(t.2)
            withUnsafeBytes(of: &a) { idxData.append(contentsOf: $0) }
            withUnsafeBytes(of: &b) { idxData.append(contentsOf: $0) }
            withUnsafeBytes(of: &c) { idxData.append(contentsOf: $0) }
        }

        let posSource = SCNGeometrySource(
            data: posData,
            semantic: .vertex,
            vectorCount: vertices.count,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let colSource = SCNGeometrySource(
            data: colData,
            semantic: .color,
            vectorCount: vertices.count,
            usesFloatComponents: true,
            componentsPerVector: 3,
            bytesPerComponent: MemoryLayout<Float>.size,
            dataOffset: 0,
            dataStride: MemoryLayout<SIMD3<Float>>.stride
        )
        let elem = SCNGeometryElement(
            data: idxData,
            primitiveType: .triangles,
            primitiveCount: triangles.count,
            bytesPerIndex: MemoryLayout<Int32>.size
        )

        let geom = SCNGeometry(sources: [posSource, colSource], elements: [elem])
        let mat = SCNMaterial()
        mat.isDoubleSided = true
        mat.lightingModel = .constant // Show true captured camera RGB colors cleanly
        geom.materials = [mat]

        let meshNode = SCNNode(geometry: geom)
        meshNode.name = "scannedColoredMesh"
        root.addChildNode(meshNode)
        return root
    }

    // MARK: - Interactive Area Selection on Colored 3D Mesh

    func addSelectionPoint(_ pt: SIMD3<Float>) {
        selectionPolygon3D.append(pt)
        redrawSelectionOverlay()
        statusLine = "\(selectionPolygon3D.count) titik batas dipilih. \(selectionPolygon3D.count >= 3 ? "Tekan 'Hitung' untuk hasil." : "Pilih minimal 3 titik.")"
    }

    func clearAreaSelection() {
        selectionPolygon3D = []
        selectedVolumeM3 = 0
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

        // Glowing green corner spheres
        for pt in selectionPolygon3D {
            let s = SCNSphere(radius: 0.045)
            let m = SCNMaterial()
            m.diffuse.contents = UIColor(red: 0.16, green: 0.85, blue: 0.45, alpha: 1.0)
            m.emission.contents = UIColor(red: 0.16, green: 0.85, blue: 0.45, alpha: 0.8)
            s.materials = [m]
            let n = SCNNode(geometry: s)
            n.position = SCNVector3(pt.x, pt.y + 0.03, pt.z)
            group.addChildNode(n)
        }

        // Connecting perimeter cylinders
        if selectionPolygon3D.count >= 2 {
            let count = selectionPolygon3D.count
            let segCount = count >= 3 ? count : count - 1
            for i in 0..<segCount {
                let a = selectionPolygon3D[i]
                let b = selectionPolygon3D[(i + 1) % count]
                let diff = b - a
                let len = simd_length(diff)
                if len > 0.005 {
                    let cyl = SCNCylinder(radius: 0.018, height: CGFloat(len))
                    let cm = SCNMaterial()
                    cm.diffuse.contents = UIColor(red: 0.22, green: 0.92, blue: 0.52, alpha: 1.0)
                    cm.emission.contents = UIColor(red: 0.22, green: 0.92, blue: 0.52, alpha: 0.65)
                    cyl.materials = [cm]
                    let seg = SCNNode(geometry: cyl)
                    seg.position = SCNVector3((a.x + b.x) * 0.5, (a.y + b.y) * 0.5 + 0.03, (a.z + b.z) * 0.5)
                    seg.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: simd_normalize(diff))
                    group.addChildNode(seg)
                }
            }
        }
        root.addChildNode(group)
        selectionVisualNode = group
    }

    func computeSelectedAreaMetrics(includeSlope: Bool) {
        guard selectionPolygon3D.count >= 3 else { return }
        let polyXZ: [(Double, Double)] = selectionPolygon3D.map { (Double($0.x), Double($0.z)) }

        // Collect all scanned vertices inside selected XZ polygon
        let insidePts = finalVertices.map(\.position).filter { pt in
            pointInPolygonXZ(x: Double(pt.x), z: Double(pt.z), polygon: polyXZ)
        }

        // Exact 2D polygon base area (Shoelace formula)
        var area2 = 0.0
        for i in 0..<polyXZ.count {
            let j = (i + 1) % polyXZ.count
            area2 += polyXZ[i].0 * polyXZ[j].1 - polyXZ[j].0 * polyXZ[i].1
        }
        let polyAreaM2 = abs(area2) * 0.5

        // Base reference plane = average Y of selected perimeter boundary vertices
        let boundaryBaseY = selectionPolygon3D.map { Double($0.y) }.reduce(0, +) / Double(selectionPolygon3D.count)

        guard !insidePts.isEmpty else {
            selectedAreaM2 = polyAreaM2
            selectedVolumeM3 = 0
            selectedMaxHeightM = 0
            selectedSlopeDeg = nil
            statusLine = "Area terpilih tidak memiliki cukup titik mesh di dalamnya — perbesar area pilihan."
            return
        }

        // Grid voxel integration strictly inside selected area above boundary base plane
        let cell: Float = 0.12
        var cellHeights: [Int64: Double] = [:]
        var maxH = 0.0
        for p in insidePts {
            let h = Double(p.y) - boundaryBaseY
            if h > maxH { maxH = h }
            let gx = Int64(floor(p.x / cell))
            let gz = Int64(floor(p.z / cell))
            let key = (gx << 32) ^ (gz & 0xFFFFFFFF)
            let clampedH = max(0.0, h)
            if let prev = cellHeights[key] {
                cellHeights[key] = max(prev, clampedH)
            } else {
                cellHeights[key] = clampedH
            }
        }

        let cellArea = Double(cell * cell)
        let rawVol = cellHeights.values.reduce(0.0) { $0 + $1 * cellArea }
        // Scale slightly if sparse sampling vs polygon area
        let coveredArea = Double(cellHeights.count) * cellArea
        let finalVol = coveredArea > 0.05 ? rawVol * min(1.5, max(1.0, polyAreaM2 / max(coveredArea, 0.05))) : rawVol

        selectedAreaM2 = max(polyAreaM2, coveredArea)
        selectedVolumeM3 = finalVol
        selectedMaxHeightM = max(0.0, maxH)

        if includeSlope {
            // Fit plane y = a*x + b*z + c using least squares on insidePts to compute true surface slope angle
            selectedSlopeDeg = fitSlopeAngleDegrees(points: insidePts)
            statusLine = String(format: "Area terpilih: Vol %.2f m³ • Slope %.1f°", finalVol, selectedSlopeDeg ?? 0)
        } else {
            selectedSlopeDeg = nil
            statusLine = String(format: "Volume area terpilih: %.2f m³ (Luas %.2f m²)", finalVol, selectedAreaM2)
        }
    }

    private func pointInPolygonXZ(x: Double, z: Double, polygon: [(Double, Double)]) -> Bool {
        var inside = false
        var j = polygon.count - 1
        for i in 0..<polygon.count {
            let xi = polygon[i].0, zi = polygon[i].1
            let xj = polygon[j].0, zj = polygon[j].1
            let denom = (zj - zi)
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
        let grad = hypot(a, b)
        return atan(grad) * 180.0 / .pi
    }

    func buildSummary(includeSlope: Bool) -> String {
        if includeSlope, let sl = selectedSlopeDeg {
            return String(format: "LiDAR 3D Area: Volume %.2f m³ | Luas %.2f m² | Slope %.1f° (%.0f%%)",
                          selectedVolumeM3, selectedAreaM2, sl, tan(sl * .pi / 180.0) * 100.0)
        }
        return String(format: "LiDAR 3D Area: Volume %.2f m³ | Luas %.2f m² | Tinggi Maks %.2f m",
                      selectedVolumeM3, selectedAreaM2, selectedMaxHeightM)
    }

    // MARK: - iPad GeoTIFF Export (Colored Orthophoto TIFF + TFW World File)

    func exportColoredScanAsGeoTiff(anchorGeo: GeoPoint) -> URL? {
        guard finalVertices.count >= 20 else { return nil }
        let minX = finalVertices.map(\.position.x).min() ?? 0
        let maxX = finalVertices.map(\.position.x).max() ?? 1
        let minZ = finalVertices.map(\.position.z).min() ?? 0
        let maxZ = finalVertices.map(\.position.z).max() ?? 1
        let spanX = max(Double(maxX - minX), 0.5)
        let spanZ = max(Double(maxZ - minZ), 0.5)

        let imgW = 512
        let imgH = 512
        var rgba = [UInt8](repeating: 0, count: imgW * imgH * 4)
        var maxYBuf = [Float](repeating: -Float.greatestFiniteMagnitude, count: imgW * imgH)

        // Rasterize top-down colored orthophoto from captured 3D vertices (with 3x3 splat so no pinholes)
        for v in finalVertices {
            let u = Double(v.position.x - minX) / spanX
            let vCoord = Double(v.position.z - minZ) / spanZ
            let px = min(imgW - 1, max(0, Int(u * Double(imgW - 1))))
            let py = min(imgH - 1, max(0, Int(vCoord * Double(imgH - 1))))
            let r = UInt8(min(255, max(0, Int(v.color.x * 255))))
            let g = UInt8(min(255, max(0, Int(v.color.y * 255))))
            let b = UInt8(min(255, max(0, Int(v.color.z * 255))))

            for dy in -2...2 {
                let ny = py + dy
                guard ny >= 0 && ny < imgH else { continue }
                for dx in -2...2 {
                    let nx = px + dx
                    guard nx >= 0 && nx < imgW else { continue }
                    let idx = ny * imgW + nx
                    if v.position.y >= maxYBuf[idx] {
                        maxYBuf[idx] = v.position.y
                        rgba[idx * 4 + 0] = r
                        rgba[idx * 4 + 1] = g
                        rgba[idx * 4 + 2] = b
                        rgba[idx * 4 + 3] = 255
                    }
                }
            }
        }

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let cgImg = CGImage(
                width: imgW,
                height: imgH,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: imgW * 4,
                space: colorSpace,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else { return nil }

        let dir = FileManager.default.temporaryDirectory
        let stamp = Int(Date().timeIntervalSince1970)
        let tifURL = dir.appendingPathComponent("AMM_LiDAR_Scan_\(stamp).tif")
        let tfwURL = dir.appendingPathComponent("AMM_LiDAR_Scan_\(stamp).tfw")

        guard let dest = CGImageDestinationCreateWithURL(tifURL as CFURL, UTType.tiff.identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(dest, cgImg, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }

        // Write companion World File (.tfw) in WGS84 degrees anchored at live GPS position
        let metersPerLat = 111_320.0
        let metersPerLon = 111_320.0 * max(0.1, cos(anchorGeo.latitude * .pi / 180.0))
        let pxDegLon = (spanX / Double(imgW)) / metersPerLon
        let pxDegLat = -(spanZ / Double(imgH)) / metersPerLat
        let originLon = anchorGeo.longitude - (spanX * 0.5) / metersPerLon
        let originLat = anchorGeo.latitude + (spanZ * 0.5) / metersPerLat
        let tfwContent = String(format: "%.10f\n0.0\n0.0\n%.10f\n%.10f\n%.10f\n", pxDegLon, pxDegLat, originLon, originLat)
        try? tfwContent.write(to: tfwURL, atomically: true, encoding: .utf8)

        return tifURL
    }

    // MARK: - ARSessionDelegate (Live RGB Color Sampling onto LiDAR Mesh)

    func session(_ session: ARSession, didAdd anchors: [ARAnchor]) {
        guard phase == .scanning else { return }
        for a in anchors {
            if let m = a as? ARMeshAnchor { meshAnchors[m.identifier] = m }
        }
    }

    func session(_ session: ARSession, didUpdate anchors: [ARAnchor]) {
        guard phase == .scanning else { return }
        for a in anchors {
            if let m = a as? ARMeshAnchor { meshAnchors[m.identifier] = m }
        }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        guard phase == .scanning else { return }
        guard frame.timestamp - lastSampleTimestamp >= 0.25 else { return }
        lastSampleTimestamp = frame.timestamp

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

        let imgSize = CGSize(width: CGFloat(yW), height: CGFloat(yH))
        let camera = frame.camera

        for (id, anchor) in meshAnchors {
            let vSource = anchor.geometry.vertices
            let count = vSource.count
            guard count > 0 else { continue }
            var colors = vertexColorsByAnchor[id] ?? [SIMD3<Float>](repeating: SIMD3<Float>(0.55, 0.62, 0.58), count: count)
            if colors.count != count {
                colors = [SIMD3<Float>](repeating: SIMD3<Float>(0.55, 0.62, 0.58), count: count)
            }

            let vBuf = vSource.buffer.contents()
            for i in 0..<count {
                let off = vSource.offset + i * vSource.stride
                let lx = vBuf.load(fromByteOffset: off, as: Float.self)
                let ly = vBuf.load(fromByteOffset: off + 4, as: Float.self)
                let lz = vBuf.load(fromByteOffset: off + 8, as: Float.self)
                let world4 = anchor.transform * SIMD4<Float>(lx, ly, lz, 1)
                let worldPos = SIMD3<Float>(world4.x, world4.y, world4.z)
                // Only project points in front of camera
                let camLocal = simd_inverse(camera.transform) * world4
                if camLocal.z >= -0.15 { continue }

                let proj = camera.projectPoint(worldPos, orientation: .landscapeRight, viewportSize: imgSize)
                let px = Int(proj.x)
                let py = Int(proj.y)
                if px >= 0 && px < yW && py >= 0 && py < yH {
                    let yVal = Float(yPtr[py * yRow + px]) / 255.0
                    let uvX = min(uvW - 1, px / 2)
                    let uvY = min(uvH - 1, py / 2)
                    let cb = Float(uvPtr[uvY * uvRow + uvX * 2]) / 255.0 - 0.5
                    let cr = Float(uvPtr[uvY * uvRow + uvX * 2 + 1]) / 255.0 - 0.5
                    let r = min(1.0, max(0.0, yVal + 1.402 * cr))
                    let g = min(1.0, max(0.0, yVal - 0.344136 * cb - 0.714136 * cr))
                    let b = min(1.0, max(0.0, yVal + 1.772 * cb))
                    colors[i] = SIMD3<Float>(r, g, b)
                }
            }
            vertexColorsByAnchor[id] = colors
        }

        let totalVerts = meshAnchors.values.reduce(0) { $0 + $1.geometry.vertices.count }
        DispatchQueue.main.async {
            self.capturedVertexCount = totalVerts
        }
    }
}

// MARK: - Live Scanning ARSCNView

private struct PolycamLidarARView: UIViewRepresentable {
    let controller: PolycamLidarController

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

// MARK: - Interactive Colored 3D Review & Area Picker SCNView

private struct Colored3DScanReviewView: UIViewRepresentable {
    let controller: PolycamLidarController
    let isSelectingArea: Bool

    func makeCoordinator() -> Coordinator {
        Coordinator(controller: controller)
    }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = UIColor(red: 0.05, green: 0.08, blue: 0.13, alpha: 1.0)
        view.allowsCameraControl = !isSelectingArea
        view.autoenablesDefaultLighting = true
        view.antialiasingMode = .multisampling2X

        let scene = SCNScene()
        if let meshNode = controller.builtColoredNode {
            scene.rootNode.addChildNode(meshNode)
            let (bMin, bMax) = meshNode.boundingBox
            let center = SCNVector3((bMin.x + bMax.x) * 0.5, (bMin.y + bMax.y) * 0.5, (bMin.z + bMax.z) * 0.5)
            let span = max(max(bMax.x - bMin.x, bMax.z - bMin.z), 2.0)

            let camNode = SCNNode()
            camNode.camera = SCNCamera()
            camNode.camera?.zNear = 0.05
            camNode.camera?.zFar = 200
            camNode.position = SCNVector3(center.x + span * 0.7, center.y + span * 0.9, center.z + span * 0.7)
            camNode.look(at: center)
            scene.rootNode.addChildNode(camNode)
            view.pointOfView = camNode
        }
        view.scene = scene
        controller.reviewSceneView = view

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        uiView.allowsCameraControl = !isSelectingArea
        context.coordinator.isSelectingArea = isSelectingArea
    }

    final class Coordinator: NSObject {
        let controller: PolycamLidarController
        var isSelectingArea: Bool = false

        init(controller: PolycamLidarController) {
            self.controller = controller
        }

        @objc func handleTap(_ gr: UITapGestureRecognizer) {
            guard isSelectingArea, let view = gr.view as? SCNView else { return }
            let loc = gr.location(in: view)
            let hits = view.hitTest(loc, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            if let first = hits.first {
                let wc = first.worldCoordinates
                controller.addSelectionPoint(SIMD3<Float>(wc.x, wc.y, wc.z))
            }
        }
    }
}
