import AVFoundation
import CoreMotion
import SwiftUI
import UIKit

/// Augmented Reality Stakeout & Field Pin Camera Overlay (iPhone & iPad).
/// Uses live AVCaptureSession + CoreMotion pitch + CoreLocation true heading to project
/// active Stakeout target & nearby placemarks directly onto the real-world camera feed.
struct ARStakeoutOverlaySheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @StateObject private var motion = ARPitchTracker()

    var body: some View {
        ZStack {
            ARCameraPreviewView()
                .ignoresSafeArea()

            // AR Pin Projection Layer
            GeometryReader { geo in
                let userGeo = activeUserGeo
                let heading = normalizedHeading(rawHeading: viewModel.gpsState.bearing ?? 0.0, isLandscape: geo.size.width > geo.size.height)
                let fovH: Double = geo.size.width > geo.size.height ? 68.0 : 54.0
                let fovV: Double = geo.size.width > geo.size.height ? 44.0 : 62.0

                ZStack {
                    // Horizon line
                    let horizonY = geo.size.height * 0.5 + CGFloat(motion.pitchDeg / fovV) * geo.size.height
                    Path { p in
                        p.move(to: CGPoint(x: 0, y: horizonY))
                        p.addLine(to: CGPoint(x: geo.size.width, y: horizonY))
                    }
                    .stroke(Color.white.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [6, 6]))

                    // Project nearby placemarks (closest 12 within 1.5 km)
                    if let uGeo = userGeo {
                        let nearby = viewModel.placemarks
                            .map { pm -> (UserPlacemark, Double, Double) in
                                let gp = GeoPoint(latitude: pm.latitude, longitude: pm.longitude, altitude: pm.altitude)
                                let d = GeoMath.distanceMeters(uGeo, gp)
                                let b = GeoMath.bearingDegrees(uGeo, gp)
                                return (pm, d, b)
                            }
                            .filter { $0.1 <= 1500.0 }
                            .sorted { $0.1 < $1.1 }
                            .prefix(12)

                        ForEach(Array(nearby.enumerated()), id: \.element.0.id) { _, item in
                            let (pm, dist, bearing) = item
                            let relAz = normalizeAngle(bearing - heading)
                            if abs(relAz) <= fovH * 0.65 {
                                let x = geo.size.width * (0.5 + CGFloat(relAz / fovH))
                                let elevAngle: Double = {
                                    guard let ua = uGeo.altitude, let pa = pm.altitude, dist > 1.0 else { return 0 }
                                    return atan2(pa - ua, dist) * 180.0 / .pi
                                }()
                                let y = horizonY - CGFloat(elevAngle / fovV) * geo.size.height
                                arPinBubble(
                                    title: pm.title,
                                    subtitle: dist < 1000 ? String(format: "%.1f m", dist) : String(format: "%.2f km", dist / 1000),
                                    color: Color(hexString: pm.colorHex),
                                    isStakeout: false
                                )
                                .position(x: x, y: min(max(90, y), geo.size.height - 130))
                            }
                        }

                        // Project active Stakeout Target prominently
                        if let st = viewModel.stakeoutTarget {
                            let dist = GeoMath.distanceMeters(uGeo, st.geoPoint)
                            let bearing = GeoMath.bearingDegrees(uGeo, st.geoPoint)
                            let relAz = normalizeAngle(bearing - heading)
                            if abs(relAz) <= fovH * 0.65 {
                                let x = geo.size.width * (0.5 + CGFloat(relAz / fovH))
                                let elevAngle: Double = {
                                    guard let ua = uGeo.altitude, let ta = st.geoPoint.altitude, dist > 0.5 else { return 0 }
                                    return atan2(ta - ua, dist) * 180.0 / .pi
                                }()
                                let y = horizonY - CGFloat(elevAngle / fovV) * geo.size.height
                                arPinBubble(
                                    title: "🎯 \(st.label)",
                                    subtitle: dist < 1.0 ? String(format: "%.0f cm", dist * 100) : String(format: "%.1f m", dist),
                                    color: Color(hex: 0xF97316),
                                    isStakeout: true
                                )
                                .position(x: x, y: min(max(95, y), geo.size.height - 135))
                            } else {
                                // Off-screen directional edge arrow
                                HStack {
                                    if relAz < 0 {
                                        edgeTurnBadge(left: true, deg: Int(abs(relAz)), dist: dist, label: st.label)
                                        Spacer()
                                    } else {
                                        Spacer()
                                        edgeTurnBadge(left: false, deg: Int(abs(relAz)), dist: dist, label: st.label)
                                    }
                                }
                                .padding(.horizontal, 16)
                                .position(x: geo.size.width / 2, y: geo.size.height * 0.45)
                            }
                        }
                    }
                }
            }

            // Top HUD bar + Bottom telemetry
            VStack {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AR STAKEOUT")
                            .font(.caption.weight(.heavy))
                            .foregroundColor(Color(hex: 0x4ADE80))
                        Text(String(format: "Azimuth %.0f° (%@) • Pitch %+.0f°",
                                    viewModel.gpsState.bearing ?? 0,
                                    GeoMath.cardinalDirection(viewModel.gpsState.bearing ?? 0),
                                    motion.pitchDeg))
                            .font(.caption.monospaced())
                            .foregroundColor(.white)
                    }
                    Spacer()
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color.black.opacity(0.65))
                .clipShape(RoundedRectangle(cornerRadius: 16))
                .padding(.horizontal, 14)
                .padding(.top, 10)

                Spacer()

                HStack {
                    Image(systemName: "viewfinder")
                        .foregroundColor(Color(hex: 0x38BDF8))
                    Text(viewModel.stakeoutTarget != nil
                         ? "Arahkan kamera ke lapangan untuk melihat patok target AR"
                         : "Menampilkan titik terdekat dalam radius 1.5 km")
                        .font(.caption)
                        .foregroundColor(.white)
                    Spacer()
                }
                .padding(12)
                .background(Color.black.opacity(0.70))
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 14)
                .padding(.bottom, 16)
            }
        }
        .onAppear {
            viewModel.locationManager.requestPermissionAndStart()
            motion.start()
        }
        .onDisappear {
            motion.stop()
        }
    }

    private func normalizedHeading(rawHeading: Double, isLandscape: Bool) -> Double {
        guard isLandscape else { return rawHeading }
        let orient = Self.currentInterfaceOrientation()
        let offset: Double
        switch orient {
        case .landscapeLeft: offset = -90.0
        case .landscapeRight: offset = 90.0
        default: offset = 0.0
        }
        var h = (rawHeading + offset).truncatingRemainder(dividingBy: 360.0)
        if h < 0 { h += 360.0 }
        return h
    }

    static func currentInterfaceOrientation() -> UIInterfaceOrientation {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first(where: { $0.activationState == .foregroundActive })?.interfaceOrientation
            ?? scenes.first?.interfaceOrientation
            ?? .landscapeRight
    }

    private var activeUserGeo: GeoPoint? {
        guard let lat = viewModel.gpsState.latitude, let lon = viewModel.gpsState.longitude else { return nil }
        return GeoPoint(latitude: lat, longitude: lon, altitude: viewModel.gpsState.altitudeMeters)
    }

    private func normalizeAngle(_ a: Double) -> Double {
        var x = a.truncatingRemainder(dividingBy: 360.0)
        if x > 180 { x -= 360 }
        if x < -180 { x += 360 }
        return x
    }

    private func arPinBubble(title: String, subtitle: String, color: Color, isStakeout: Bool) -> some View {
        VStack(spacing: 4) {
            VStack(spacing: 2) {
                Text(title)
                    .font(isStakeout ? .subheadline.weight(.heavy) : .caption.weight(.bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption.monospaced().weight(.bold))
                    .foregroundColor(isStakeout ? Color(hex: 0xFDE047) : Color(hex: 0xE2E8F0))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(color.opacity(isStakeout ? 0.92 : 0.84))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white, lineWidth: isStakeout ? 2 : 1))

            Rectangle()
                .fill(Color.white)
                .frame(width: 2, height: isStakeout ? 24 : 14)
            Circle()
                .fill(color)
                .frame(width: isStakeout ? 14 : 10, height: isStakeout ? 14 : 10)
                .overlay(Circle().stroke(Color.white, lineWidth: 2))
        }
    }

    private func edgeTurnBadge(left: Bool, deg: Int, dist: Double, label: String) -> some View {
        HStack(spacing: 6) {
            if left { Image(systemName: "chevron.left.2").font(.headline.weight(.heavy)) }
            VStack(alignment: left ? .leading : .trailing, spacing: 2) {
                Text("🎯 \(label)").font(.caption.weight(.bold)).lineLimit(1)
                Text("Putar \(deg)° • \(String(format: "%.0fm", dist))").font(.caption2.monospaced())
            }
            if !left { Image(systemName: "chevron.right.2").font(.headline.weight(.heavy)) }
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(hex: 0xEA580C, alpha: 0.92))
        .clipShape(Capsule())
    }
}

private final class ARPitchTracker: ObservableObject {
    @Published var pitchDeg: Double = 0.0
    private let manager = CMMotionManager()

    func start() {
        guard manager.isDeviceMotionAvailable else { return }
        manager.deviceMotionUpdateInterval = 0.05
        manager.startDeviceMotionUpdates(to: .main) { [weak self] data, _ in
            guard let g = data?.gravity else { return }
            // Orientation-invariant camera pitch from gravity vector (works cleanly in Landscape Left/Right & Portrait!)
            let deg = asin(max(-1.0, min(1.0, -g.z))) * 180.0 / .pi
            self?.pitchDeg = max(-60, min(60, deg))
        }
    }

    func stop() {
        manager.stopDeviceMotionUpdates()
    }
}

private struct ARCameraPreviewView: UIViewRepresentable {
    func makeUIView(context: Context) -> CameraHostView {
        let v = CameraHostView()
        v.startCamera()
        return v
    }
    func updateUIView(_ uiView: CameraHostView, context: Context) {
        uiView.syncPreviewOrientation()
    }
    static func dismantleUIView(_ uiView: CameraHostView, coordinator: ()) {
        uiView.stopCamera()
    }
}

private final class CameraHostView: UIView {
    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var orientationObserver: NSObjectProtocol?

    func startCamera() {
        backgroundColor = .black
        guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else { return }
        session.beginConfiguration()
        session.sessionPreset = .high
        session.addInput(input)
        session.commitConfiguration()

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = bounds
        self.layer.addSublayer(layer)
        self.previewLayer = layer
        syncPreviewOrientation()

        orientationObserver = NotificationCenter.default.addObserver(
            forName: UIDevice.orientationDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.syncPreviewOrientation()
        }

        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.session.startRunning()
            DispatchQueue.main.async {
                self?.syncPreviewOrientation()
            }
        }
    }

    func stopCamera() {
        if let obs = orientationObserver {
            NotificationCenter.default.removeObserver(obs)
            orientationObserver = nil
        }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            self?.session.stopRunning()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        syncPreviewOrientation()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        previewLayer?.frame = bounds
        syncPreviewOrientation()
    }

    func syncPreviewOrientation() {
        guard let conn = previewLayer?.connection else { return }
        let io = window?.windowScene?.interfaceOrientation ?? ARStakeoutOverlaySheet.currentInterfaceOrientation()
        if #available(iOS 17.0, *) {
            let angle: CGFloat
            switch io {
            case .landscapeLeft: angle = 180
            case .landscapeRight: angle = 0
            case .portraitUpsideDown: angle = 270
            default: angle = 90
            }
            if conn.isVideoRotationAngleSupported(angle) {
                conn.videoRotationAngle = angle
            }
        } else if conn.isVideoOrientationSupported {
            switch io {
            case .landscapeLeft: conn.videoOrientation = .landscapeLeft
            case .landscapeRight: conn.videoOrientation = .landscapeRight
            case .portraitUpsideDown: conn.videoOrientation = .portraitUpsideDown
            default: conn.videoOrientation = .portrait
            }
        }
    }
}
