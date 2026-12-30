import ARKit
import SwiftUI
import UIKit

/// Automatic short app version formatter (e.g. "5.1.0" -> "5.1").
enum AMMAppVersion {
    static var full: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "5.2.0"
    }

    static var short: String {
        let parts = full.split(separator: ".")
        if parts.count >= 3 && parts.last == "0" {
            return parts.dropLast().joined(separator: ".")
        }
        return full
    }
}

/// Apple Liquid Glass surface modifier for iPhone UI.
/// Uses native iOS 26 `.glassEffect(...)` when compiled/running on iOS 26+, and a specular
/// translucent ultraThinMaterial Liquid Glass refraction surface on iOS 16–18.
struct AMMLiquidGlassModifier: ViewModifier {
    var cornerRadius: CGFloat = 16
    var isDark: Bool = false
    var tintColor: Color? = nil

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    tintColor != nil ? .regular.tint(tintColor!).interactive() : .regular.interactive(),
                    in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                )
        } else {
            legacyLiquidGlass(content)
        }
        #else
        legacyLiquidGlass(content)
        #endif
    }

    @ViewBuilder
    private func legacyLiquidGlass(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        content
            .background(
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tintColor {
                        shape.fill(tintColor.opacity(isDark ? 0.34 : 0.24))
                    } else {
                        shape.fill(isDark ? Color(hex: 0x0B151D, alpha: 0.36) : Color.white.opacity(0.32))
                    }
                    shape.fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isDark ? 0.18 : 0.45),
                                Color.white.opacity(0.02)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            )
            .clipShape(shape)
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(isDark ? 0.34 : 0.68),
                            Color.white.opacity(isDark ? 0.08 : 0.16)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.9
                )
            )
            .shadow(color: .black.opacity(isDark ? 0.34 : 0.14), radius: 10, x: 0, y: 4)
    }
}

struct AMMLiquidGlassCircleModifier: ViewModifier {
    var isDark: Bool = false
    var tintColor: Color? = nil

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    tintColor != nil ? .regular.tint(tintColor!).interactive() : .regular.interactive(),
                    in: Circle()
                )
        } else {
            legacyCircle(content)
        }
        #else
        legacyCircle(content)
        #endif
    }

    @ViewBuilder
    private func legacyCircle(_ content: Content) -> some View {
        content
            .background(
                ZStack {
                    Circle().fill(.ultraThinMaterial)
                    if let tintColor {
                        Circle().fill(tintColor.opacity(isDark ? 0.45 : 0.32))
                    } else {
                        Circle().fill(isDark ? Color(hex: 0x0F172A, alpha: 0.45) : Color.white.opacity(0.38))
                    }
                    Circle().fill(
                        LinearGradient(
                            colors: [Color.white.opacity(isDark ? 0.22 : 0.52), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                }
            )
            .clipShape(Circle())
            .overlay(
                Circle().strokeBorder(Color.white.opacity(isDark ? 0.30 : 0.62), lineWidth: 0.85)
            )
            .shadow(color: .black.opacity(isDark ? 0.36 : 0.16), radius: 8, x: 0, y: 3)
    }
}

extension View {
    func ammLiquidGlass(cornerRadius: CGFloat = 16, isDark: Bool = false, tint: Color? = nil) -> some View {
        modifier(AMMLiquidGlassModifier(cornerRadius: cornerRadius, isDark: isDark, tintColor: tint))
    }

    func ammLiquidGlassCircle(isDark: Bool = false, tint: Color? = nil) -> some View {
        modifier(AMMLiquidGlassCircleModifier(isDark: isDark, tintColor: tint))
    }
}

// MARK: - Fullscreen Pinch-to-Zoom Photo Viewer + Save to Photos Gallery

struct FullscreenPhotoZoomSheet: View {
    let image: UIImage
    let title: String
    @Environment(\.dismiss) private var dismiss

    @State private var scale: CGFloat = 1.0
    @State private var lastScale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var savedBanner: String? = nil
    @State private var showShareSheet = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            Image(uiImage: image)
                .resizable()
                .scaledToFit()
                .scaleEffect(scale)
                .offset(offset)
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            scale = min(max(lastScale * value, 1.0), 6.0)
                        }
                        .onEnded { _ in
                            lastScale = scale
                            if scale <= 1.02 {
                                withAnimation(.spring()) {
                                    scale = 1.0
                                    lastScale = 1.0
                                    offset = .zero
                                    lastOffset = .zero
                                }
                            }
                        }
                )
                .simultaneousGesture(
                    DragGesture()
                        .onChanged { v in
                            if scale > 1.02 {
                                offset = CGSize(
                                    width: lastOffset.width + v.translation.width,
                                    height: lastOffset.height + v.translation.height
                                )
                            }
                        }
                        .onEnded { _ in
                            lastOffset = offset
                        }
                )
                .onTapGesture(count: 2) {
                    withAnimation(.spring()) {
                        if scale > 1.2 {
                            scale = 1.0
                            lastScale = 1.0
                            offset = .zero
                            lastOffset = .zero
                        } else {
                            scale = 2.6
                            lastScale = 2.6
                        }
                    }
                }

            VStack {
                HStack {
                    Text(title.isEmpty ? "Foto" : title)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Spacer()
                    Button { dismiss() } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.62))

                Spacer()

                if let savedBanner {
                    Text(savedBanner)
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Color(hex: 0x059669))
                        .clipShape(Capsule())
                        .padding(.bottom, 8)
                }

                HStack(spacing: 12) {
                    Button {
                        PhotoLibrarySaver.save(image) { ok in
                            savedBanner = ok ? "Foto tersimpan ke Galeri" : "Gagal menyimpan (cek izin Foto)"
                            DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                                savedBanner = nil
                            }
                        }
                    } label: {
                        Label("Simpan Foto", systemImage: "square.and.arrow.down")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0x0F766E))

                    Button {
                        showShareSheet = true
                    } label: {
                        Label("Bagikan", systemImage: "square.and.arrow.up")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                    }
                    .buttonStyle(.bordered)
                    .tint(.white)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .background(Color.black.opacity(0.72))
            }
        }
        .sheet(isPresented: $showShareSheet) {
            ShareActivitySheet(items: [image])
        }
    }
}

final class PhotoLibrarySaver: NSObject {
    private static var active: [PhotoLibrarySaver] = []
    private let completion: (Bool) -> Void

    private init(completion: @escaping (Bool) -> Void) {
        self.completion = completion
    }

    static func save(_ image: UIImage, completion: @escaping (Bool) -> Void) {
        let saver = PhotoLibrarySaver(completion: completion)
        active.append(saver)
        UIImageWriteToSavedPhotosAlbum(image, saver, #selector(saveCompleted(_:didFinishSavingWithError:contextInfo:)), nil)
    }

    @objc private func saveCompleted(_ image: UIImage, didFinishSavingWithError error: Error?, contextInfo: UnsafeRawPointer) {
        DispatchQueue.main.async {
            self.completion(error == nil)
            PhotoLibrarySaver.active.removeAll { $0 === self }
        }
    }
}

// MARK: - Device Capabilities (LiDAR Detection for iPhone & iPad)

enum AMMDeviceCapabilities {
    static let supportsLidar: Bool = {
        #if targetEnvironment(simulator)
        return false
        #else
        return ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh)
        #endif
    }()
}

// MARK: - Cartographic Ratio Scale (`1 : 1.000`) & Graphic Scale Bar (iPhone & iPad)

struct CartographicScaleBarView: View {
    let metersPerPoint: Double
    var isDark: Bool = true

    private var computed: (ratioText: String, barLabel: String, barPoints: CGFloat) {
        guard metersPerPoint > 0 && metersPerPoint.isFinite else {
            return ("1 : —", "—", 60)
        }
        // Standard iOS/iPadOS physical density: ~132–163 pt per inch (approx 5,600 pt per real meter)
        let ptPerMeter: Double = UIDevice.current.userInterfaceIdiom == .pad ? 5197.0 : 6299.0
        let rawDenom = max(10.0, metersPerPoint * ptPerMeter)
        let niceDenom: Int
        if rawDenom < 100 {
            niceDenom = max(10, Int((rawDenom / 10.0).rounded()) * 10)
        } else if rawDenom < 1_000 {
            niceDenom = Int((rawDenom / 50.0).rounded()) * 50
        } else if rawDenom < 10_000 {
            niceDenom = Int((rawDenom / 250.0).rounded()) * 250
        } else if rawDenom < 100_000 {
            niceDenom = Int((rawDenom / 1_000.0).rounded()) * 1_000
        } else {
            niceDenom = Int((rawDenom / 10_000.0).rounded()) * 10_000
        }

        let nf = NumberFormatter()
        nf.locale = Locale(identifier: "id_ID")
        nf.numberStyle = .decimal
        let denomStr = nf.string(from: NSNumber(value: niceDenom)) ?? "\(niceDenom)"

        let targetMeters = metersPerPoint * 74.0
        let steps: [Double] = [
            0.5, 1, 2, 5, 10, 20, 25, 50, 100, 200, 250, 500,
            1_000, 2_000, 5_000, 10_000, 20_000, 50_000, 100_000, 200_000, 500_000
        ]
        let chosen = steps.min(by: { abs($0 - targetMeters) < abs($1 - targetMeters) }) ?? 100.0
        let widthPt = CGFloat(min(max(chosen / metersPerPoint, 36.0), 124.0))
        let label: String
        if chosen < 1.0 {
            label = "\(Int(chosen * 100)) cm"
        } else if chosen >= 1000.0 {
            label = "\(Int(chosen / 1000.0)) km"
        } else {
            label = "\(Int(chosen)) m"
        }
        return ("1 : \(denomStr)", label, widthPt)
    }

    var body: some View {
        let info = computed
        HStack(spacing: 10) {
            Text(info.ratioText)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundColor(Color(hex: 0xA7F3D0))

            VStack(spacing: 2) {
                Text(info.barLabel)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundColor(.white)
                Canvas { ctx, sz in
                    var p = Path()
                    p.move(to: CGPoint(x: 0, y: 0))
                    p.addLine(to: CGPoint(x: 0, y: sz.height))
                    p.addLine(to: CGPoint(x: sz.width, y: sz.height))
                    p.addLine(to: CGPoint(x: sz.width, y: 0))
                    ctx.stroke(p, with: .color(.white), lineWidth: 1.8)
                    var mid = Path()
                    mid.move(to: CGPoint(x: sz.width * 0.5, y: sz.height * 0.35))
                    mid.addLine(to: CGPoint(x: sz.width * 0.5, y: sz.height))
                    ctx.stroke(mid, with: .color(Color(hex: 0x34D399)), lineWidth: 1.5)
                }
                .frame(width: info.barPoints, height: 6)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(Color(hex: 0x0F172A, alpha: 0.84))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.white.opacity(0.18), lineWidth: 0.8)
        )
    }
}

// MARK: - iPad Apple Pencil-Only Freehand Sketch Overlay (Strict Palm Rejection — Ignores Finger & Palm!)

struct ApplePencilFreehandOverlay: UIViewRepresentable {
    let isEnabled: Bool
    let onStrokeCompleted: ([CGPoint]) -> Void

    func makeUIView(context: Context) -> PencilOnlyStrokeView {
        let v = PencilOnlyStrokeView()
        v.isEnabled = isEnabled
        v.onStrokeCompleted = onStrokeCompleted
        return v
    }

    func updateUIView(_ uiView: PencilOnlyStrokeView, context: Context) {
        uiView.isEnabled = isEnabled
        uiView.onStrokeCompleted = onStrokeCompleted
        uiView.isUserInteractionEnabled = isEnabled
    }
}

final class PencilOnlyStrokeView: UIView {
    var isEnabled: Bool = false
    var onStrokeCompleted: (([CGPoint]) -> Void)?
    private var activePoints: [CGPoint] = []
    private let strokeLayer = CAShapeLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        isMultipleTouchEnabled = false
        strokeLayer.strokeColor = UIColor(red: 0.06, green: 0.73, blue: 0.51, alpha: 0.95).cgColor
        strokeLayer.fillColor = UIColor(red: 0.06, green: 0.73, blue: 0.51, alpha: 0.16).cgColor
        strokeLayer.lineWidth = 3.0
        strokeLayer.lineCap = .round
        strokeLayer.lineJoin = .round
        layer.addSublayer(strokeLayer)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Strict Palm & Finger Rejection: only `.pencil` touches are accepted; finger/palm passes straight through!
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard isEnabled else { return false }
        if let touches = event?.allTouches, !touches.isEmpty {
            return touches.contains { $0.type == .pencil }
        }
        return true
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isEnabled, let pencil = touches.first(where: { $0.type == .pencil }) else { return }
        activePoints = [pencil.location(in: self)]
        updatePath()
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isEnabled, let pencil = touches.first(where: { $0.type == .pencil }) else { return }
        let pt = pencil.location(in: self)
        if let last = activePoints.last {
            if hypot(pt.x - last.x, pt.y - last.y) >= 5.0 {
                activePoints.append(pt)
                updatePath()
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isEnabled, touches.contains(where: { $0.type == .pencil }) else { return }
        let pts = activePoints
        activePoints = []
        strokeLayer.path = nil
        if pts.count >= 2 {
            onStrokeCompleted?(pts)
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        activePoints = []
        strokeLayer.path = nil
    }

    private func updatePath() {
        guard activePoints.count >= 2 else {
            strokeLayer.path = nil
            return
        }
        let path = UIBezierPath()
        path.move(to: activePoints[0])
        for p in activePoints.dropFirst() { path.addLine(to: p) }
        strokeLayer.path = path.cgPath
    }
}

// MARK: - iPad Mouse-Only Snapping Detector (Tracks Indirect Pointer / Mouse Hover & Clicks Only)

struct MousePointerInputTracker: UIViewRepresentable {
    let isActive: Bool
    let onMouseHover: (CGPoint?) -> Void
    let onMouseClick: (CGPoint) -> Void

    func makeUIView(context: Context) -> MouseTrackerView {
        let v = MouseTrackerView()
        v.onMouseHover = onMouseHover
        v.onMouseClick = onMouseClick
        v.isActive = isActive
        return v
    }

    func updateUIView(_ uiView: MouseTrackerView, context: Context) {
        uiView.isActive = isActive
        uiView.onMouseHover = onMouseHover
        uiView.onMouseClick = onMouseClick
    }
}

final class MouseTrackerView: UIView {
    var isActive: Bool = false
    var onMouseHover: ((CGPoint?) -> Void)?
    var onMouseClick: ((CGPoint) -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .clear
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(handleHover(_:)))
        addGestureRecognizer(hover)
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Only intercepts `.indirectPointer` (Mouse/Trackpad); finger & Pencil pass straight through untouched!
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard isActive else { return false }
        if let touches = event?.allTouches, !touches.isEmpty {
            return touches.contains { $0.type == .indirectPointer }
        }
        return false
    }

    @objc private func handleHover(_ gr: UIHoverGestureRecognizer) {
        guard isActive else {
            onMouseHover?(nil)
            return
        }
        switch gr.state {
        case .began, .changed:
            onMouseHover?(gr.location(in: self))
        default:
            onMouseHover?(nil)
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard isActive, let mouse = touches.first(where: { $0.type == .indirectPointer }) else { return }
        onMouseClick?(mouse.location(in: self))
    }
}

