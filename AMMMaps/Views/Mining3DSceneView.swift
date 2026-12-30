import SceneKit
import SwiftUI
import UIKit

enum Mining3DRenderStyle: String, CaseIterable {
    case solidWire = "Solid + Grid"
    case solid = "Solid"
    case wireframe = "Wireframe"
}

enum Mining3DCameraPreset: String, CaseIterable {
    case isometric = "Isometrik"
    case topPlan = "Atas (Plan)"
    case frontNorth = "Depan"
    case sideEast = "Samping"
}

enum Mining3DColorRamp: String, CaseIterable, Identifiable {
    case rainbow = "Pelangi"
    case topography = "Topografi"
    case inferno = "Inferno"
    case viridis = "Viridis"
    case emeraldBlue = "Biru-Hijau"
    case custom = "Kustom"

    var id: String { rawValue }

    func previewColors(customLow: Color, customHigh: Color) -> [Color] {
        switch self {
        case .rainbow:
            return [Color(hex: 0x1A59E6), Color(hex: 0x1AD9E6), Color(hex: 0x4DD940), Color(hex: 0xF2D91A), Color(hex: 0xF26014)]
        case .topography:
            return [Color(hex: 0x14532D), Color(hex: 0x22C55E), Color(hex: 0xEAB308), Color(hex: 0x92400E), Color(hex: 0xF8FAFC)]
        case .inferno:
            return [Color(hex: 0x1B0C41), Color(hex: 0x781C6D), Color(hex: 0xED6925), Color(hex: 0xFCFFA4)]
        case .viridis:
            return [Color(hex: 0x440154), Color(hex: 0x31688E), Color(hex: 0x35B779), Color(hex: 0xFDE725)]
        case .emeraldBlue:
            return [Color(hex: 0x0F172A), Color(hex: 0x0284C7), Color(hex: 0x10B981), Color(hex: 0xA7F3D0)]
        case .custom:
            return [customLow, customHigh]
        }
    }
}

/// Hardware-accelerated SceneKit + Metal 3D Mining Viewer for iPad.
/// Displays Maptek Vulcan (.00t, .bmf) and GEOVIA Surpac (.str, .dtm, .mdl) in full interactive 3D
/// with 360° touch orbit, working camera presets, customizable elevation color palette, RL slice, and cut-off filter.
struct Mining3DViewerSheet: View {
    let model: Mining3DModel
    let isDark: Bool

    @Environment(\.dismiss) private var dismiss

    @State private var renderStyle: Mining3DRenderStyle = .solidWire
    @State private var verticalExaggeration: Double = 1.5
    @State private var cameraPreset: Mining3DCameraPreset = .isometric
    @State private var cameraPresetNonce: Int = 0

    // Elevation / Variable Color Legend customization (Presets + Custom Min/Max ColorPickers)
    @State private var colorRamp: Mining3DColorRamp = .rainbow
    @State private var customLowColor: Color = Color(hex: 0x1D4ED8)
    @State private var customHighColor: Color = Color(hex: 0xEF4444)
    @State private var showColorRampPopover: Bool = false

    // Block Model interactive controls
    @State private var selectedVariableName: String = ""
    @State private var cutoffRatio: Double = 0.0
    @State private var rlSliceMinRatio: Double = 0.0
    @State private var rlSliceMaxRatio: Double = 1.0

    // v5.3.0 3D Distance & Slope Measurement (tap 2 points on 3D surface)
    @State private var measure3DMode: Bool = false
    @State private var measure3DResetNonce: Int = 0
    @State private var measure3DResult: Mining3DMeasureResult? = nil

    @State private var showControlsPanel: Bool = true

    var body: some View {
        NavigationStack {
            ZStack {
                Mining3DSceneContainer(
                    model: model,
                    isDark: isDark,
                    renderStyle: renderStyle,
                    verticalExaggeration: verticalExaggeration,
                    selectedVariableName: selectedVariableName,
                    cutoffRatio: cutoffRatio,
                    rlSliceMinRatio: rlSliceMinRatio,
                    rlSliceMaxRatio: rlSliceMaxRatio,
                    colorRamp: colorRamp,
                    customLowColor: UIColor(customLowColor),
                    customHighColor: UIColor(customHighColor),
                    cameraPreset: cameraPreset,
                    cameraPresetNonce: cameraPresetNonce,
                    measure3DMode: measure3DMode,
                    measure3DResetNonce: measure3DResetNonce,
                    onMeasureResult: { res in
                        measure3DResult = res
                    }
                )
                .ignoresSafeArea(edges: .bottom)

                // Top-left camera preset pills & interactive color legend
                VStack {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 8) {
                            cameraPresetBar
                            if measure3DMode {
                                HStack(spacing: 10) {
                                    Image(systemName: "ruler.fill")
                                        .foregroundColor(Color(hex: 0xFBBF24))
                                    if let r = measure3DResult {
                                        Text(String(format: "3D: %.2fm • Datar: %.2fm • ΔRL: %+.2fm • Slope: %.1f° (%.1f%%)",
                                                    r.dist3D, r.distHoriz, r.deltaRL, r.slopeDeg, r.slopePct))
                                            .font(.caption.monospaced().weight(.bold))
                                            .foregroundColor(.white)
                                    } else {
                                        Text("Ketuk 2 titik pada model 3D untuk mengukur jarak & kemiringan")
                                            .font(.caption.weight(.semibold))
                                            .foregroundColor(.white)
                                    }
                                    if measure3DResult != nil {
                                        Button {
                                            measure3DResult = nil
                                            measure3DResetNonce += 1
                                        } label: {
                                            Image(systemName: "trash.circle.fill")
                                                .foregroundColor(Color(hex: 0xFCA5A5))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .ammLiquidGlass(cornerRadius: 12, isDark: true, tint: Color.black)
                            }
                        }
                        Spacer()
                        colorRampLegendCard
                    }
                    .padding(12)

                    Spacer()

                    if showControlsPanel {
                        bottomControlDock
                            .padding(.horizontal, 14)
                            .padding(.bottom, 12)
                    }
                }
            }
            .navigationTitle(model.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Text(model.subtitle)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Button {
                        measure3DMode.toggle()
                        if !measure3DMode {
                            measure3DResult = nil
                            measure3DResetNonce += 1
                        }
                    } label: {
                        Label(measure3DMode ? "Selesai Ukur" : "Ukur 3D", systemImage: "ruler")
                    }
                    .tint(measure3DMode ? .orange : .primary)

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showControlsPanel.toggle() }
                    } label: {
                        Label("Kontrol 3D", systemImage: showControlsPanel ? "slider.horizontal.below.rectangle" : "slider.horizontal.3")
                    }
                    Button("Tutup") { dismiss() }
                        .fontWeight(.bold)
                }
            }
            .onAppear {
                if case .blockModel(_, _, let bm) = model, selectedVariableName.isEmpty {
                    selectedVariableName = bm.defaultVariableName
                }
            }
        }
    }

    // MARK: - Subviews

    private var cameraPresetBar: some View {
        HStack(spacing: 6) {
            ForEach(Mining3DCameraPreset.allCases, id: \.self) { preset in
                Button {
                    cameraPreset = preset
                    cameraPresetNonce += 1
                } label: {
                    Text(preset.rawValue)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(cameraPreset == preset ? AMMTheme.fabPrimary(isDark: isDark) : Color.black.opacity(0.62))
                        .foregroundColor(.white)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var colorRampLegendCard: some View {
        let rangeInfo = legendMinMaxLabels()
        return Button {
            showColorRampPopover.toggle()
        } label: {
            VStack(alignment: .trailing, spacing: 4) {
                HStack(spacing: 5) {
                    Text(rangeInfo.title)
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.white)
                    Image(systemName: "paintpalette.fill")
                        .font(.system(size: 11))
                        .foregroundColor(Color(hex: 0x34D399))
                }
                HStack(spacing: 6) {
                    Text(rangeInfo.minLabel)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.white.opacity(0.9))
                    LinearGradient(
                        colors: colorRamp.previewColors(customLow: customLowColor, customHigh: customHighColor),
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(width: 96, height: 10)
                    .clipShape(Capsule())
                    Text(rangeInfo.maxLabel)
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundColor(.white.opacity(0.9))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(Color.black.opacity(0.72))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.22), lineWidth: 1))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $showColorRampPopover) {
            VStack(alignment: .leading, spacing: 12) {
                Text("Warna Legenda Elevasi")
                    .font(.subheadline.weight(.bold))

                ForEach(Mining3DColorRamp.allCases) { ramp in
                    Button {
                        colorRamp = ramp
                    } label: {
                        HStack(spacing: 10) {
                            LinearGradient(
                                colors: ramp.previewColors(customLow: customLowColor, customHigh: customHighColor),
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: 68, height: 12)
                            .clipShape(Capsule())
                            Text(ramp.rawValue)
                                .font(.caption.weight(colorRamp == ramp ? .bold : .regular))
                                .foregroundColor(.primary)
                            Spacer()
                            if colorRamp == ramp {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(Color(hex: 0x059669))
                            }
                        }
                        .padding(.vertical, 3)
                    }
                    .buttonStyle(.plain)
                }

                Divider()
                Text("Warna Kustom (Terendah → Tertinggi)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                ColorPicker("Elevasi Terendah", selection: $customLowColor, supportsOpacity: false)
                    .font(.caption)
                    .onChange(of: customLowColor) { _ in colorRamp = .custom }
                ColorPicker("Elevasi Tertinggi", selection: $customHighColor, supportsOpacity: false)
                    .font(.caption)
                    .onChange(of: customHighColor) { _ in colorRamp = .custom }
            }
            .padding(16)
            .frame(width: 270)
        }
    }

    private var bottomControlDock: some View {
        VStack(spacing: 10) {
            switch model {
            case .mesh(_, _, let mesh):
                meshControls(mesh)
            case .blockModel(_, _, let bm):
                blockModelControls(bm)
            }
        }
        .padding(14)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 8, y: 3)
    }

    private func meshControls(_ mesh: Mining3DMesh) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 12) {
                Picker("Mode", selection: $renderStyle) {
                    ForEach(Mining3DRenderStyle.allCases, id: \.self) { st in
                        Text(st.rawValue).tag(st)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 300)

                Spacer()

                HStack(spacing: 8) {
                    Text("Skala Z: \(String(format: "%.1fx", verticalExaggeration))")
                        .font(.caption.weight(.bold))
                        .frame(width: 82, alignment: .leading)
                    Slider(value: $verticalExaggeration, in: 1.0...5.0, step: 0.25)
                        .frame(width: 160)
                }
            }

            HStack(spacing: 14) {
                Label("RL \(String(format: "%.1f – %.1f m", mesh.minBound.z, mesh.maxBound.z))", systemImage: "mountain.2.fill")
                if mesh.surfaceArea3D > 0 {
                    Label(String(format: "Luas 3D: %.2f Ha", mesh.surfaceArea3D / 10_000.0), systemImage: "square.dashed")
                }
                Spacer()
                Text("1 jari: Putar 360° • 2 jari: Geser/Zoom")
                    .foregroundColor(.secondary)
            }
            .font(.caption2.weight(.semibold))
        }
    }

    private func blockModelControls(_ bm: Mining3DBlockModel) -> some View {
        let activeVar = bm.variables.first(where: { $0.name == selectedVariableName }) ?? bm.variables.first
        let zSpan = max(bm.maxBound.z - bm.minBound.z, 1.0)
        let sliceMinZ = bm.minBound.z + zSpan * rlSliceMinRatio
        let sliceMaxZ = bm.minBound.z + zSpan * rlSliceMaxRatio

        return VStack(spacing: 8) {
            HStack(spacing: 12) {
                if !bm.variables.isEmpty {
                    HStack(spacing: 6) {
                        Text("Variabel:")
                            .font(.caption.weight(.bold))
                        Picker("Variabel", selection: $selectedVariableName) {
                            ForEach(bm.variables) { v in
                                Text(v.name).tag(v.name)
                            }
                        }
                        .pickerStyle(.menu)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(AMMTheme.surfaceVariant(isDark: isDark))
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    }
                }

                if let v = activeVar, !v.isCategorical, v.maxVal > v.minVal {
                    let cutoffVal = v.minVal + (v.maxVal - v.minVal) * cutoffRatio
                    HStack(spacing: 6) {
                        Text("Cut-Off ≥ \(String(format: "%.2f", cutoffVal))")
                            .font(.caption.weight(.bold))
                            .frame(width: 112, alignment: .leading)
                        Slider(value: $cutoffRatio, in: 0.0...0.95)
                            .frame(width: 140)
                    }
                }

                Spacer()

                HStack(spacing: 6) {
                    Text("Skala Z: \(String(format: "%.1fx", verticalExaggeration))")
                        .font(.caption.weight(.bold))
                        .frame(width: 78, alignment: .leading)
                    Slider(value: $verticalExaggeration, in: 1.0...4.0, step: 0.25)
                        .frame(width: 120)
                }
            }

            HStack(spacing: 12) {
                Text("Irisan RL Min: \(String(format: "%.0fm", sliceMinZ))")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 108, alignment: .leading)
                Slider(value: $rlSliceMinRatio, in: 0.0...max(0.05, rlSliceMaxRatio - 0.02))
                Text("RL Max: \(String(format: "%.0fm", sliceMaxZ))")
                    .font(.caption2.weight(.semibold))
                    .frame(width: 82, alignment: .leading)
                Slider(value: $rlSliceMaxRatio, in: min(0.95, rlSliceMinRatio + 0.02)...1.0)
            }
        }
    }

    private func legendMinMaxLabels() -> (title: String, minLabel: String, maxLabel: String) {
        switch model {
        case .mesh(_, _, let m):
            return ("Elevasi (RL)", String(format: "%.1fm", m.minBound.z), String(format: "%.1fm", m.maxBound.z))
        case .blockModel(_, _, let bm):
            if let v = bm.variables.first(where: { $0.name == selectedVariableName }) ?? bm.variables.first {
                if v.isCategorical {
                    return ("Variabel: \(v.name)", v.distinctCategories.first ?? "-", v.distinctCategories.last ?? "-")
                }
                return ("Variabel: \(v.name)", String(format: "%.2f", v.minVal), String(format: "%.2f", v.maxVal))
            }
            return ("Elevasi (RL)", String(format: "%.1fm", bm.minBound.z), String(format: "%.1fm", bm.maxBound.z))
        }
    }
}

// MARK: - SceneKit UIViewRepresentable Bridge (Metal GPU Accelerated)

struct Mining3DMeasureResult: Equatable {
    let dist3D: Double
    let distHoriz: Double
    let deltaRL: Double
    let slopeDeg: Double
    let slopePct: Double
}

private struct Mining3DSceneContainer: UIViewRepresentable {
    let model: Mining3DModel
    let isDark: Bool
    let renderStyle: Mining3DRenderStyle
    let verticalExaggeration: Double
    let selectedVariableName: String
    let cutoffRatio: Double
    let rlSliceMinRatio: Double
    let rlSliceMaxRatio: Double
    let colorRamp: Mining3DColorRamp
    let customLowColor: UIColor
    let customHighColor: UIColor
    let cameraPreset: Mining3DCameraPreset
    let cameraPresetNonce: Int
    var measure3DMode: Bool = false
    var measure3DResetNonce: Int = 0
    var onMeasureResult: ((Mining3DMeasureResult?) -> Void)? = nil

    final class Coordinator: NSObject {
        var lastSignature: String = ""
        var lastPresetNonce: Int = -1
        var lastMeasureResetNonce: Int = -1
        var contentNode: SCNNode = SCNNode()
        var cameraNode: SCNNode = SCNNode()
        var measureOverlayNode: SCNNode = SCNNode()
        var measure3DMode: Bool = false
        var pickedPoints: [SCNVector3] = []
        var activeScaleXY: Double = 1.0
        var activeScaleZ: Double = 1.0
        var onMeasureResult: ((Mining3DMeasureResult?) -> Void)? = nil

        @objc func handleTap(_ gr: UITapGestureRecognizer) {
            guard measure3DMode, let view = gr.view as? SCNView else { return }
            let loc = gr.location(in: view)
            let hits = view.hitTest(loc, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            guard let hit = hits.first(where: { $0.node !== measureOverlayNode && !($0.node.name ?? "").hasPrefix("measure3D_") }) else {
                return
            }
            if pickedPoints.count >= 2 {
                pickedPoints.removeAll()
                measureOverlayNode.childNodes.forEach { $0.removeFromParentNode() }
            }
            pickedPoints.append(hit.worldCoordinates)
            drawMeasureNodes()

            if pickedPoints.count == 2 {
                let p1 = pickedPoints[0]
                let p2 = pickedPoints[1]
                let dx = Double(p2.x - p1.x) / max(activeScaleXY, 1e-6)
                let dz = Double(p2.z - p1.z) / max(activeScaleXY, 1e-6)
                let dHoriz = hypot(dx, dz)
                let dRL = Double(p2.y - p1.y) / max(activeScaleZ, 1e-6)
                let d3D = hypot(dHoriz, dRL)
                let slopeDeg = atan2(abs(dRL), max(dHoriz, 1e-6)) * 180.0 / .pi
                let slopePct = (abs(dRL) / max(dHoriz, 1e-6)) * 100.0
                onMeasureResult?(Mining3DMeasureResult(dist3D: d3D, distHoriz: dHoriz, deltaRL: dRL, slopeDeg: slopeDeg, slopePct: slopePct))
            } else {
                onMeasureResult?(nil)
            }
        }

        func clearMeasurement() {
            pickedPoints.removeAll()
            measureOverlayNode.childNodes.forEach { $0.removeFromParentNode() }
        }

        private func drawMeasureNodes() {
            measureOverlayNode.childNodes.forEach { $0.removeFromParentNode() }
            for pt in pickedPoints {
                let sphere = SCNSphere(radius: 0.16)
                let m = SCNMaterial()
                m.diffuse.contents = UIColor(red: 0.98, green: 0.75, blue: 0.14, alpha: 1.0)
                m.emission.contents = UIColor(red: 0.98, green: 0.75, blue: 0.14, alpha: 0.85)
                sphere.materials = [m]
                let n = SCNNode(geometry: sphere)
                n.name = "measure3D_pt"
                n.position = pt
                measureOverlayNode.addChildNode(n)
            }
            if pickedPoints.count == 2 {
                let a = SIMD3<Float>(pickedPoints[0].x, pickedPoints[0].y, pickedPoints[0].z)
                let b = SIMD3<Float>(pickedPoints[1].x, pickedPoints[1].y, pickedPoints[1].z)
                let diff = b - a
                let len = simd_length(diff)
                if len > 0.01 {
                    let cyl = SCNCylinder(radius: 0.06, height: CGFloat(len))
                    let cm = SCNMaterial()
                    cm.diffuse.contents = UIColor(red: 0.16, green: 0.92, blue: 0.56, alpha: 1.0)
                    cm.emission.contents = UIColor(red: 0.16, green: 0.92, blue: 0.56, alpha: 0.75)
                    cyl.materials = [cm]
                    let lineNode = SCNNode(geometry: cyl)
                    lineNode.name = "measure3D_line"
                    lineNode.position = SCNVector3((a.x + b.x) * 0.5, (a.y + b.y) * 0.5, (a.z + b.z) * 0.5)
                    lineNode.simdOrientation = simd_quatf(from: SIMD3<Float>(0, 1, 0), to: simd_normalize(diff))
                    measureOverlayNode.addChildNode(lineNode)
                }
            }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        let scene = SCNScene()
        view.scene = scene
        view.allowsCameraControl = true
        view.autoenablesDefaultLighting = false
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = isDark ? UIColor(red: 0.06, green: 0.09, blue: 0.14, alpha: 1) : UIColor(red: 0.92, green: 0.95, blue: 0.98, alpha: 1)

        // Studio lights (ambient + 2 directional key/fill lights)
        let amb = SCNNode()
        amb.light = SCNLight()
        amb.light?.type = .ambient
        amb.light?.intensity = 650
        amb.light?.color = UIColor(white: 0.85, alpha: 1)
        scene.rootNode.addChildNode(amb)

        let key = SCNNode()
        key.light = SCNLight()
        key.light?.type = .directional
        key.light?.intensity = 900
        key.eulerAngles = SCNVector3(-Float.pi / 3, Float.pi / 4, 0)
        scene.rootNode.addChildNode(key)

        let fill = SCNNode()
        fill.light = SCNLight()
        fill.light?.type = .directional
        fill.light?.intensity = 450
        fill.eulerAngles = SCNVector3(-Float.pi / 6, -3 * Float.pi / 4, 0)
        scene.rootNode.addChildNode(fill)

        // Camera
        let camNode = context.coordinator.cameraNode
        camNode.camera = SCNCamera()
        camNode.camera?.zNear = 0.05
        camNode.camera?.zFar = 500
        camNode.camera?.fieldOfView = 45
        scene.rootNode.addChildNode(camNode)
        view.pointOfView = camNode

        // Subtle reference grid floor (10x10 normalized units)
        scene.rootNode.addChildNode(buildReferenceGridNode(isDark: isDark))
        scene.rootNode.addChildNode(context.coordinator.contentNode)
        scene.rootNode.addChildNode(context.coordinator.measureOverlayNode)

        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handleTap(_:)))
        view.addGestureRecognizer(tap)

        context.coordinator.measure3DMode = measure3DMode
        context.coordinator.onMeasureResult = onMeasureResult
        updateCoordinatorScale(context.coordinator)
        rebuildGeometry(in: context.coordinator)
        applyCameraPreset(cameraPreset, to: view, coordinator: context.coordinator, animated: false)
        return view
    }

    func updateUIView(_ uiView: SCNView, context: Context) {
        uiView.backgroundColor = isDark ? UIColor(red: 0.06, green: 0.09, blue: 0.14, alpha: 1) : UIColor(red: 0.92, green: 0.95, blue: 0.98, alpha: 1)
        context.coordinator.measure3DMode = measure3DMode
        context.coordinator.onMeasureResult = onMeasureResult
        updateCoordinatorScale(context.coordinator)

        if context.coordinator.lastMeasureResetNonce != measure3DResetNonce {
            context.coordinator.lastMeasureResetNonce = measure3DResetNonce
            context.coordinator.clearMeasurement()
        }

        let lowSig = colorComponentsSignature(customLowColor)
        let highSig = colorComponentsSignature(customHighColor)
        let sig = "\(model.id)|\(renderStyle.rawValue)|\(String(format: "%.2f", verticalExaggeration))|\(selectedVariableName)|\(String(format: "%.2f", cutoffRatio))|\(String(format: "%.2f", rlSliceMinRatio))|\(String(format: "%.2f", rlSliceMaxRatio))|\(colorRamp.rawValue)|\(lowSig)|\(highSig)"
        if context.coordinator.lastSignature != sig {
            context.coordinator.lastSignature = sig
            rebuildGeometry(in: context.coordinator)
        }
        if context.coordinator.lastPresetNonce != cameraPresetNonce {
            context.coordinator.lastPresetNonce = cameraPresetNonce
            applyCameraPreset(cameraPreset, to: uiView, coordinator: context.coordinator, animated: true)
        }
    }

    private func updateCoordinatorScale(_ coordinator: Coordinator) {
        switch model {
        case .mesh(_, _, let mesh):
            let spanXY = max(mesh.maxBound.x - mesh.minBound.x, mesh.maxBound.y - mesh.minBound.y, 1.0)
            coordinator.activeScaleXY = 10.0 / spanXY
            coordinator.activeScaleZ = coordinator.activeScaleXY * verticalExaggeration
        case .blockModel(_, _, let bm):
            let spanXY = max(bm.maxBound.x - bm.minBound.x, bm.maxBound.y - bm.minBound.y, 1.0)
            coordinator.activeScaleXY = 10.0 / spanXY
            coordinator.activeScaleZ = coordinator.activeScaleXY * verticalExaggeration
        }
    }

    private func colorComponentsSignature(_ c: UIColor) -> String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "%.2f,%.2f,%.2f", r, g, b)
    }

    /// Reliably snaps SceneKit camera even after user touch orbit (resets defaultCameraController's free camera).
    private func applyCameraPreset(_ preset: Mining3DCameraPreset, to view: SCNView, coordinator: Coordinator, animated: Bool) {
        view.defaultCameraController.stopInertia()
        let cam = coordinator.cameraNode
        // Always ensure pointOfView is bound back to our cameraNode (allowsCameraControl swaps it on touch!)
        if view.pointOfView !== cam {
            if let activePov = view.pointOfView {
                cam.transform = activePov.worldTransform
            }
            view.pointOfView = cam
        }
        view.defaultCameraController.pointOfView = cam
        view.defaultCameraController.target = SCNVector3(0, 0, 0)

        let targetPos: SCNVector3
        let upVec: SCNVector3
        switch preset {
        case .isometric:
            targetPos = SCNVector3(9.5, 8.0, 9.5)
            upVec = SCNVector3(0, 1, 0)
        case .topPlan:
            targetPos = SCNVector3(0.0, 16.0, 0.05)
            upVec = SCNVector3(0, 0, -1)
        case .frontNorth:
            targetPos = SCNVector3(0.0, 2.2, 13.5)
            upVec = SCNVector3(0, 1, 0)
        case .sideEast:
            targetPos = SCNVector3(13.5, 2.2, 0.0)
            upVec = SCNVector3(0, 1, 0)
        }

        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.42 : 0.0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        cam.position = targetPos
        cam.look(at: SCNVector3(0, 0, 0), up: upVec, localFront: SCNVector3(0, 0, -1))
        view.defaultCameraController.target = SCNVector3(0, 0, 0)
        SCNTransaction.commit()
    }

    private func rebuildGeometry(in coordinator: Coordinator) {
        let root = coordinator.contentNode
        root.childNodes.forEach { $0.removeFromParentNode() }

        switch model {
        case .mesh(_, _, let mesh):
            buildMeshNodes(mesh: mesh, parent: root)
        case .blockModel(_, _, let bm):
            buildBlockModelNode(bm: bm, parent: root)
        }
    }

    // MARK: - Build 3D Triangulation / String Geometry

    private func buildMeshNodes(mesh: Mining3DMesh, parent: SCNNode) {
        let cx = 0.5 * (mesh.minBound.x + mesh.maxBound.x)
        let cy = 0.5 * (mesh.minBound.y + mesh.maxBound.y)
        let cz = 0.5 * (mesh.minBound.z + mesh.maxBound.z)
        let spanXY = max(mesh.maxBound.x - mesh.minBound.x, mesh.maxBound.y - mesh.minBound.y, 1.0)
        let scale = 10.0 / spanXY
        let zScale = scale * verticalExaggeration
        let minZ = mesh.minBound.z
        let maxZ = mesh.maxBound.z

        // Map UTM (X East, Y North, Z RL) -> SceneKit (X right, Y up, -Z North)
        if !mesh.triangles.isEmpty && !mesh.vertices.isEmpty {
            var positions: [SCNVector3] = []
            var colors: [Float] = []
            positions.reserveCapacity(mesh.vertices.count)
            colors.reserveCapacity(mesh.vertices.count * 4)

            for v in mesh.vertices {
                let sx = Float((v.x - cx) * scale)
                let sy = Float((v.z - cz) * zScale)
                let sz = Float(-(v.y - cy) * scale)
                positions.append(SCNVector3(sx, sy, sz))
                let rgb = hypsometricRGB(z: v.z, minZ: minZ, maxZ: maxZ)
                colors.append(contentsOf: [rgb.0, rgb.1, rgb.2, 1.0])
            }

            var indices: [Int32] = []
            indices.reserveCapacity(mesh.triangles.count * 3)
            for t in mesh.triangles {
                indices.append(Int32(t.a))
                indices.append(Int32(t.b))
                indices.append(Int32(t.c))
            }

            let posSource = SCNGeometrySource(vertices: positions)
            let colData = colors.withUnsafeBufferPointer { Data(buffer: $0) }
            let colSource = SCNGeometrySource(
                data: colData,
                semantic: .color,
                vectorCount: positions.count,
                usesFloatComponents: true,
                componentsPerVector: 4,
                bytesPerComponent: MemoryLayout<Float>.size,
                dataOffset: 0,
                dataStride: MemoryLayout<Float>.size * 4
            )
            let idxData = indices.withUnsafeBufferPointer { Data(buffer: $0) }
            let element = SCNGeometryElement(
                data: idxData,
                primitiveType: .triangles,
                primitiveCount: mesh.triangles.count,
                bytesPerIndex: MemoryLayout<Int32>.size
            )

            if renderStyle == .solid || renderStyle == .solidWire {
                let solidGeom = SCNGeometry(sources: [posSource, colSource], elements: [element])
                let mat = SCNMaterial()
                mat.isDoubleSided = true
                mat.lightingModel = .lambert
                mat.diffuse.contents = UIColor.white
                solidGeom.materials = [mat]
                parent.addChildNode(SCNNode(geometry: solidGeom))
            }

            if renderStyle == .wireframe || renderStyle == .solidWire {
                let wireGeom = SCNGeometry(sources: [posSource, colSource], elements: [element])
                let wMat = SCNMaterial()
                wMat.isDoubleSided = true
                wMat.fillMode = .lines
                wMat.lightingModel = .constant
                wMat.diffuse.contents = (renderStyle == .solidWire)
                    ? UIColor.black.withAlphaComponent(0.32)
                    : UIColor.white
                wireGeom.materials = [wMat]
                let wireNode = SCNNode(geometry: wireGeom)
                wireNode.position = SCNVector3(0, 0.004, 0)
                parent.addChildNode(wireNode)
            }
        }

        // Render 3D polylines (Surpac .str)
        if !mesh.polylines.isEmpty {
            var lineVerts: [SCNVector3] = []
            var lineCols: [Float] = []
            var lineIndices: [Int32] = []

            for pl in mesh.polylines where pl.points.count >= 2 {
                let baseIdx = Int32(lineVerts.count)
                for (pi, v) in pl.points.enumerated() {
                    let sx = Float((v.x - cx) * scale)
                    let sy = Float((v.z - cz) * zScale)
                    let sz = Float(-(v.y - cy) * scale)
                    lineVerts.append(SCNVector3(sx, sy, sz))
                    let rgb = hypsometricRGB(z: v.z, minZ: minZ, maxZ: maxZ)
                    lineCols.append(contentsOf: [rgb.0, rgb.1, rgb.2, 1.0])
                    if pi > 0 {
                        lineIndices.append(baseIdx + Int32(pi - 1))
                        lineIndices.append(baseIdx + Int32(pi))
                    }
                }
            }

            if !lineIndices.isEmpty {
                let vSrc = SCNGeometrySource(vertices: lineVerts)
                let cData = lineCols.withUnsafeBufferPointer { Data(buffer: $0) }
                let cSrc = SCNGeometrySource(
                    data: cData, semantic: .color, vectorCount: lineVerts.count,
                    usesFloatComponents: true, componentsPerVector: 4,
                    bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0, dataStride: MemoryLayout<Float>.size * 4
                )
                let iData = lineIndices.withUnsafeBufferPointer { Data(buffer: $0) }
                let elem = SCNGeometryElement(data: iData, primitiveType: .line, primitiveCount: lineIndices.count / 2, bytesPerIndex: MemoryLayout<Int32>.size)
                let geom = SCNGeometry(sources: [vSrc, cSrc], elements: [elem])
                let mat = SCNMaterial()
                mat.lightingModel = .constant
                mat.diffuse.contents = UIColor.white
                geom.materials = [mat]
                parent.addChildNode(SCNNode(geometry: geom))
            }
        }
    }

    // MARK: - Build Single-Draw-Call Batched 3D Block Model Geometry (60fps Metal)

    private func buildBlockModelNode(bm: Mining3DBlockModel, parent: SCNNode) {
        let cx = 0.5 * (bm.minBound.x + bm.maxBound.x)
        let cy = 0.5 * (bm.minBound.y + bm.maxBound.y)
        let cz = 0.5 * (bm.minBound.z + bm.maxBound.z)
        let spanXY = max(bm.maxBound.x - bm.minBound.x, bm.maxBound.y - bm.minBound.y, 1.0)
        let scale = 10.0 / spanXY
        let zScale = scale * verticalExaggeration

        let zSpan = max(bm.maxBound.z - bm.minBound.z, 0.001)
        let minSliceZ = bm.minBound.z + zSpan * rlSliceMinRatio - 0.01
        let maxSliceZ = bm.minBound.z + zSpan * rlSliceMaxRatio + 0.01

        let activeVar = bm.variables.first(where: { $0.name == selectedVariableName }) ?? bm.variables.first
        let cutoffVal: Double
        if let v = activeVar, !v.isCategorical, v.maxVal > v.minVal {
            cutoffVal = v.minVal + (v.maxVal - v.minVal) * cutoffRatio
        } else {
            cutoffVal = -Double.greatestFiniteMagnitude
        }

        // Filter visible blocks first
        var visibleIdx: [Int] = []
        visibleIdx.reserveCapacity(bm.blocks.count)
        for (i, b) in bm.blocks.enumerated() {
            if b.cz < minSliceZ || b.cz > maxSliceZ { continue }
            if let v = activeVar, !v.isCategorical, i < v.numericValues.count {
                let val = v.numericValues[i]
                if cutoffRatio > 0.001 && (!val.isFinite || val < cutoffVal) { continue }
            }
            visibleIdx.append(i)
        }

        // Cap batched voxel geometry to 16,000 cubes (16,000 * 8 = 128k verts) for silky-smooth 60fps on any iPad
        let strideStep = max(1, visibleIdx.count / 16_000)
        let drawCount = (visibleIdx.count + strideStep - 1) / strideStep
        guard drawCount > 0 else { return }

        var positions: [SCNVector3] = []
        var colors: [Float] = []
        var indices: [Int32] = []
        positions.reserveCapacity(drawCount * 8)
        colors.reserveCapacity(drawCount * 8 * 4)
        indices.reserveCapacity(drawCount * 36)

        // 12 triangles (36 indices) per box
        let boxTris: [Int32] = [
            0, 1, 2, 0, 2, 3, // bottom
            4, 6, 5, 4, 7, 6, // top
            0, 4, 5, 0, 5, 1, // south
            2, 6, 7, 2, 7, 3, // north
            1, 5, 6, 1, 6, 2, // east
            3, 7, 4, 3, 4, 0  // west
        ]

        for k in stride(from: 0, to: visibleIdx.count, by: strideStep) {
            let idx = visibleIdx[k]
            let b = bm.blocks[idx]
            let bx = Float((b.cx - cx) * scale)
            let by = Float((b.cz - cz) * zScale)
            let bz = Float(-(b.cy - cy) * scale)
            let hx = Float(b.dx * scale * 0.48)
            let hy = Float(b.dz * zScale * 0.48)
            let hz = Float(b.dy * scale * 0.48)

            let rgb: (Float, Float, Float)
            if let v = activeVar, idx < v.numericValues.count {
                if v.isCategorical {
                    let s = idx < v.stringValues.count ? v.stringValues[idx] : ""
                    rgb = categoryRGB(s)
                } else {
                    rgb = hypsometricRGB(z: v.numericValues[idx], minZ: v.minVal, maxZ: v.maxVal)
                }
            } else {
                rgb = hypsometricRGB(z: b.cz, minZ: bm.minBound.z, maxZ: bm.maxBound.z)
            }

            let base = Int32(positions.count)
            positions.append(SCNVector3(bx - hx, by - hy, bz + hz)) // 0
            positions.append(SCNVector3(bx + hx, by - hy, bz + hz)) // 1
            positions.append(SCNVector3(bx + hx, by - hy, bz - hz)) // 2
            positions.append(SCNVector3(bx - hx, by - hy, bz - hz)) // 3
            positions.append(SCNVector3(bx - hx, by + hy, bz + hz)) // 4
            positions.append(SCNVector3(bx + hx, by + hy, bz + hz)) // 5
            positions.append(SCNVector3(bx + hx, by + hy, bz - hz)) // 6
            positions.append(SCNVector3(bx - hx, by + hy, bz - hz)) // 7

            for _ in 0..<8 {
                colors.append(contentsOf: [rgb.0, rgb.1, rgb.2, 1.0])
            }
            for ti in boxTris {
                indices.append(base + ti)
            }
        }

        let posSrc = SCNGeometrySource(vertices: positions)
        let colData = colors.withUnsafeBufferPointer { Data(buffer: $0) }
        let colSrc = SCNGeometrySource(
            data: colData, semantic: .color, vectorCount: positions.count,
            usesFloatComponents: true, componentsPerVector: 4,
            bytesPerComponent: MemoryLayout<Float>.size, dataOffset: 0, dataStride: MemoryLayout<Float>.size * 4
        )
        let idxData = indices.withUnsafeBufferPointer { Data(buffer: $0) }
        let elem = SCNGeometryElement(data: idxData, primitiveType: .triangles, primitiveCount: indices.count / 3, bytesPerIndex: MemoryLayout<Int32>.size)

        let geom = SCNGeometry(sources: [posSrc, colSrc], elements: [elem])
        let mat = SCNMaterial()
        mat.lightingModel = .lambert
        mat.diffuse.contents = UIColor.white
        geom.materials = [mat]
        parent.addChildNode(SCNNode(geometry: geom))
    }

    private func buildReferenceGridNode(isDark: Bool) -> SCNNode {
        var verts: [SCNVector3] = []
        var idx: [Int32] = []
        let half: Float = 6.0
        for i in -6...6 {
            let f = Float(i)
            let b0 = Int32(verts.count)
            verts.append(SCNVector3(f, -2.2, -half))
            verts.append(SCNVector3(f, -2.2, half))
            idx.append(b0); idx.append(b0 + 1)

            let b1 = Int32(verts.count)
            verts.append(SCNVector3(-half, -2.2, f))
            verts.append(SCNVector3(half, -2.2, f))
            idx.append(b1); idx.append(b1 + 1)
        }
        let vSrc = SCNGeometrySource(vertices: verts)
        let iData = idx.withUnsafeBufferPointer { Data(buffer: $0) }
        let elem = SCNGeometryElement(data: iData, primitiveType: .line, primitiveCount: idx.count / 2, bytesPerIndex: MemoryLayout<Int32>.size)
        let geom = SCNGeometry(sources: [vSrc], elements: [elem])
        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = isDark ? UIColor.white.withAlphaComponent(0.14) : UIColor.black.withAlphaComponent(0.14)
        geom.materials = [mat]
        return SCNNode(geometry: geom)
    }

    private func hypsometricRGB(z: Double, minZ: Double, maxZ: Double) -> (Float, Float, Float) {
        let span = max(maxZ - minZ, 0.001)
        let t = Float(min(max((z - minZ) / span, 0.0), 1.0))

        switch colorRamp {
        case .rainbow:
            let argb = QgisGeometryMath.elevationRampArgb(z: z, minZ: minZ, maxZ: maxZ, alpha: 0xFF)
            return (Float((argb >> 16) & 0xFF) / 255.0, Float((argb >> 8) & 0xFF) / 255.0, Float(argb & 0xFF) / 255.0)
        case .topography:
            return multiStopRGB(t: t, stops: [
                (0.08, 0.33, 0.18), (0.13, 0.77, 0.37), (0.92, 0.70, 0.03), (0.57, 0.25, 0.05), (0.97, 0.98, 0.99)
            ])
        case .inferno:
            return multiStopRGB(t: t, stops: [
                (0.11, 0.05, 0.25), (0.47, 0.11, 0.43), (0.93, 0.41, 0.15), (0.99, 1.00, 0.64)
            ])
        case .viridis:
            return multiStopRGB(t: t, stops: [
                (0.27, 0.00, 0.33), (0.19, 0.41, 0.56), (0.21, 0.72, 0.47), (0.99, 0.91, 0.15)
            ])
        case .emeraldBlue:
            return multiStopRGB(t: t, stops: [
                (0.06, 0.09, 0.16), (0.01, 0.52, 0.78), (0.06, 0.73, 0.51), (0.65, 0.95, 0.82)
            ])
        case .custom:
            var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
            var r2: CGFloat = 1, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
            customLowColor.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
            customHighColor.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
            return (
                Float(r1) + (Float(r2) - Float(r1)) * t,
                Float(g1) + (Float(g2) - Float(g1)) * t,
                Float(b1) + (Float(b2) - Float(b1)) * t
            )
        }
    }

    private func multiStopRGB(t: Float, stops: [(Float, Float, Float)]) -> (Float, Float, Float) {
        guard stops.count >= 2 else { return stops.first ?? (0.5, 0.5, 0.5) }
        let scaled = t * Float(stops.count - 1)
        let idx = min(Int(scaled), stops.count - 2)
        let frac = scaled - Float(idx)
        let c0 = stops[idx]
        let c1 = stops[idx + 1]
        return (
            c0.0 + (c1.0 - c0.0) * frac,
            c0.1 + (c1.1 - c0.1) * frac,
            c0.2 + (c1.2 - c0.2) * frac
        )
    }

    private func categoryRGB(_ label: String) -> (Float, Float, Float) {
        let palette: [(Float, Float, Float)] = [
            (0.92, 0.35, 0.05), (0.05, 0.59, 0.41), (0.15, 0.39, 0.92),
            (0.86, 0.15, 0.15), (0.58, 0.20, 0.92), (0.85, 0.58, 0.04),
            (0.03, 0.57, 0.70), (0.86, 0.15, 0.47)
        ]
        var h = 5381
        for u in label.utf8 { h = ((h << 5) &+ h) &+ Int(u) }
        return palette[abs(h) % palette.count]
    }
}
