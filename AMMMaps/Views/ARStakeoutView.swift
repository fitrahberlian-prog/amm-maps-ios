import ARKit
import CoreLocation
import SceneKit
import SwiftUI
import UIKit

/// Ground-Anchored Augmented Reality Stakeout & Field Pin Camera View (iPhone & iPad).
/// Uses ARKit World Tracking (`gravityAndHeading`) + horizontal/vertical plane detection & LiDAR mesh
/// so 3D stakeout poles & ground rings physically plant onto the real terrain surface instead of floating in mid-air.
struct ARStakeoutOverlaySheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @StateObject private var arController = ARGroundStakeoutController()

    var body: some View {
        ZStack {
            ARGroundSCNViewRepresentable(
                controller: arController,
                userGeo: activeUserGeo,
                stakeoutTarget: viewModel.stakeoutTarget,
                placemarks: viewModel.placemarks
            )
            .ignoresSafeArea()

            // Off-screen directional guidance badge if Stakeout Target is behind/beside camera
            if let turnInfo = arController.offscreenTurnHint {
                VStack {
                    Spacer()
                    HStack {
                        if turnInfo.isLeft {
                            edgeTurnBadge(left: true, deg: turnInfo.degrees, dist: turnInfo.distanceMeters, label: turnInfo.label)
                            Spacer()
                        } else {
                            Spacer()
                            edgeTurnBadge(left: false, deg: turnInfo.degrees, dist: turnInfo.distanceMeters, label: turnInfo.label)
                        }
                    }
                    .padding(.horizontal, 16)
                    Spacer()
                }
                .allowsHitTesting(false)
            }

            // Top HUD bar + Bottom status bar (Liquid Glass)
            VStack {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text("AR STAKEOUT")
                                .font(.caption.weight(.heavy))
                                .foregroundColor(Color(hex: 0x4ADE80))
                            Text(arController.groundLocked ? "Permukaan Terkunci" : "Mencari Permukaan...")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(arController.groundLocked ? Color(hex: 0x15803D) : Color(hex: 0xD97706))
                                .clipShape(Capsule())
                        }
                        Text(arController.telemetryLine)
                            .font(.caption.monospaced())
                            .foregroundColor(.white)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button {
                        arController.recalibrateGroundHeight()
                    } label: {
                        Image(systemName: "arrow.down.to.line.compact")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(.white)
                            .padding(8)
                            .background(Color.white.opacity(0.18))
                            .clipShape(Circle())
                    }
                    Button {
                        dismiss()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundColor(.white)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .ammLiquidGlass(cornerRadius: 16, isDark: true, tint: Color.black)
                .padding(.horizontal, 14)
                .padding(.top, 10)

                Spacer()

                HStack(spacing: 8) {
                    Image(systemName: "scope")
                        .foregroundColor(Color(hex: 0x38BDF8))
                    Text(viewModel.stakeoutTarget != nil
                         ? "Arahkan kamera ke tanah agar patok 3D menempel tepat di permukaan."
                         : "Menampilkan titik terdekat (≤ 500 m) menempel di permukaan tanah.")
                        .font(.caption)
                        .foregroundColor(.white)
                    Spacer()
                }
                .padding(12)
                .ammLiquidGlass(cornerRadius: 14, isDark: true, tint: Color.black)
                .padding(.horizontal, 14)
                .padding(.bottom, 14)
            }
        }
        .onAppear {
            viewModel.locationManager.requestPermissionAndStart()
        }
    }

    private var activeUserGeo: GeoPoint? {
        guard let lat = viewModel.gpsState.latitude, let lon = viewModel.gpsState.longitude else { return nil }
        return GeoPoint(latitude: lat, longitude: lon, altitude: viewModel.gpsState.altitudeMeters)
    }

    private func edgeTurnBadge(left: Bool, deg: Int, dist: Double, label: String) -> some View {
        HStack(spacing: 6) {
            if left { Image(systemName: "chevron.left.2").font(.headline.weight(.heavy)) }
            VStack(alignment: left ? .leading : .trailing, spacing: 2) {
                Text(label).font(.caption.weight(.bold)).lineLimit(1)
                let distStr = dist < 1.0 ? String(format: "%.0f cm", dist * 100) : String(format: "%.1f m", dist)
                Text("Putar \(deg)° • \(distStr)").font(.caption2.monospaced())
            }
            if !left { Image(systemName: "chevron.right.2").font(.headline.weight(.heavy)) }
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color(hex: 0xEA580C, alpha: 0.94))
        .clipShape(Capsule())
    }
}

struct AROffscreenTurnHint: Equatable {
    let isLeft: Bool
    let degrees: Int
    let distanceMeters: Double
    let label: String
}

final class ARGroundStakeoutController: NSObject, ObservableObject, ARSessionDelegate {
    @Published var groundLocked: Bool = false
    @Published var telemetryLine: String = "Menyiapkan ARKit Permukaan..."
    @Published var offscreenTurnHint: AROffscreenTurnHint? = nil

    weak var sceneView: ARSCNView?
    private var anchorNodes: [String: SCNNode] = [:]
    private var detectedGroundY: Float = -1.35 // default ~1.35m below eye level until plane/mesh locks
    private var latestUserGeo: GeoPoint? = nil
    private var latestTarget: StakeoutTarget? = nil
    private var latestPlacemarks: [UserPlacemark] = []
    private var lastUpdateTs: TimeInterval = 0

    func updateInputs(userGeo: GeoPoint?, target: StakeoutTarget?, placemarks: [UserPlacemark]) {
        latestUserGeo = userGeo
        latestTarget = target
        latestPlacemarks = placemarks
        refresh3DNodes()
    }

    func recalibrateGroundHeight() {
        guard let view = sceneView else { return }
        let center = CGPoint(x: view.bounds.midX, y: view.bounds.midY * 1.25)
        if let query = view.raycastQuery(from: center, allowing: .estimatedPlane, alignment: .horizontal),
           let hit = view.session.raycast(query).first {
            detectedGroundY = hit.worldTransform.columns.3.y
            groundLocked = true
            refresh3DNodes()
        }
    }

    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        let now = frame.timestamp
        guard now - lastUpdateTs >= 0.12 else { return }
        lastUpdateTs = now

        // Sample ground plane height under camera sightline or LiDAR mesh
        if let view = sceneView {
            let camPos = frame.camera.transform.columns.3
            // 1) Check horizontal plane anchors nearest camera horizontally
            var bestPlaneY: Float? = nil
            var bestPlaneDist: Float = 25.0
            for anchor in frame.anchors {
                if let plane = anchor as? ARPlaneAnchor, plane.alignment == .horizontal {
                    let p = plane.transform.columns.3
                    let d = hypot(p.x - camPos.x, p.z - camPos.z)
                    if d < bestPlaneDist && p.y < camPos.y - 0.3 {
                        bestPlaneDist = d
                        bestPlaneY = p.y
                    }
                }
            }
            if let py = bestPlaneY {
                detectedGroundY = detectedGroundY * 0.7 + py * 0.3
                if !groundLocked {
                    DispatchQueue.main.async { self.groundLocked = true }
                }
            } else {
                // Raycast lower-center screen onto estimated ground surface
                let samplePt = CGPoint(x: view.bounds.midX, y: view.bounds.height * 0.70)
                if let q = view.raycastQuery(from: samplePt, allowing: .estimatedPlane, alignment: .horizontal),
                   let hit = session.raycast(q).first {
                    let py = hit.worldTransform.columns.3.y
                    if py < camPos.y - 0.25 {
                        detectedGroundY = detectedGroundY * 0.75 + py * 0.25
                        if !groundLocked {
                            DispatchQueue.main.async { self.groundLocked = true }
                        }
                    }
                }
            }
        }

        // Update camera heading & off-screen turn hint for active Stakeout target
        let fwd = -SIMD3<Float>(frame.camera.transform.columns.2.x, 0, frame.camera.transform.columns.2.z)
        var camAzDeg = Double(atan2(fwd.x, -fwd.z)) * 180.0 / .pi
        if camAzDeg < 0 { camAzDeg += 360.0 }

        var newHint: AROffscreenTurnHint? = nil
        var tele = String(format: "Azimuth %.0f° (%@) • Tanah %.2fm", camAzDeg, GeoMath.cardinalDirection(camAzDeg), detectedGroundY)
        if let uGeo = latestUserGeo, let st = latestTarget {
            let d = GeoMath.distanceMeters(uGeo, st.geoPoint)
            let b = GeoMath.bearingDegrees(uGeo, st.geoPoint)
            let dStr = d < 1.0 ? String(format: "%.0f cm", d * 100) : String(format: "%.1f m", d)
            tele = String(format: "%@ • %@ • Az %.0f°", st.label, dStr, b)
            var rel = (b - camAzDeg).truncatingRemainder(dividingBy: 360.0)
            if rel > 180 { rel -= 360 }
            if rel < -180 { rel += 360 }
            if abs(rel) > 34.0 {
                newHint = AROffscreenTurnHint(isLeft: rel < 0, degrees: Int(abs(rel)), distanceMeters: d, label: st.label)
            }
        }

        DispatchQueue.main.async {
            self.telemetryLine = tele
            self.offscreenTurnHint = newHint
            self.refresh3DNodes()
        }
    }

    private func refresh3DNodes() {
        guard let view = sceneView, let uGeo = latestUserGeo else { return }
        let camTransform = view.session.currentFrame?.camera.transform ?? matrix_identity_float4x4
        let camX = camTransform.columns.3.x
        let camZ = camTransform.columns.3.z

        var wantedIds = Set<String>()

        func placeGroundPin(id: String, targetGeo: GeoPoint, title: String, color: UIColor, isStakeout: Bool) {
            let dist = GeoMath.distanceMeters(uGeo, targetGeo)
            let bearingRad = GeoMath.bearingDegrees(uGeo, targetGeo) * .pi / 180.0

            // Map geographic distance into visible 3D range (exact 1:1 up to 35m; compressed gently beyond 35m so far stakes stay visible on horizon ground)
            let visualDist: Float = dist <= 35.0
                ? Float(max(0.6, dist))
                : Float(35.0 + log10(max(1.0, dist - 34.0)) * 12.0)

            let worldX = camX + sin(Float(bearingRad)) * visualDist
            let worldZ = camZ - cos(Float(bearingRad)) * visualDist

            // Compute ground Y: start from detected ground plane, refined by real ΔRL if close (< 35m)
            var groundY = detectedGroundY
            if let uAlt = uGeo.altitude, let tAlt = targetGeo.altitude, dist <= 35.0 {
                let dAlt = Float(max(-6.0, min(6.0, tAlt - uAlt)))
                groundY = detectedGroundY + dAlt
            }

            // Refine groundY via live raycast from camera through this 3D point onto detected horizontal surface if visible
            let projected = view.projectPoint(SCNVector3(worldX, groundY, worldZ))
            if projected.z > 0 && projected.z < 1 {
                let screenPt = CGPoint(x: CGFloat(projected.x), y: CGFloat(projected.y))
                if view.bounds.contains(screenPt),
                   let q = view.raycastQuery(from: screenPt, allowing: .existingPlaneGeometry, alignment: .horizontal),
                   let hit = view.session.raycast(q).first {
                    let hitY = hit.worldTransform.columns.3.y
                    if abs(hitY - detectedGroundY) < 4.0 {
                        groundY = hitY
                    }
                }
            }

            wantedIds.insert(id)
            let distLabel = dist < 1.0 ? String(format: "%.0f cm", dist * 100) : String(format: "%.1f m", dist)
            let node: SCNNode
            if let existing = anchorNodes[id] {
                node = existing
                updateLabelSprite(on: node, title: title, subtitle: distLabel, color: color, isStakeout: isStakeout)
            } else {
                node = buildGroundStakeNode(title: title, subtitle: distLabel, color: color, isStakeout: isStakeout)
                view.scene.rootNode.addChildNode(node)
                anchorNodes[id] = node
            }

            // Smooth position interpolation so stakes stay rock-solid planted on ground
            let targetPos = SCNVector3(worldX, groundY, worldZ)
            let cur = node.position
            if hypot(cur.x - targetPos.x, cur.z - targetPos.z) > 12.0 || (cur.x == 0 && cur.y == 0 && cur.z == 0) {
                node.position = targetPos
            } else {
                node.position = SCNVector3(
                    cur.x * 0.72 + targetPos.x * 0.28,
                    cur.y * 0.72 + targetPos.y * 0.28,
                    cur.z * 0.72 + targetPos.z * 0.28
                )
            }

            // Gentle scale factor by distance so far stakes remain legible while still touching ground at y=0 local
            let scaleF = max(0.75, min(2.4, visualDist / 9.0))
            node.scale = SCNVector3(scaleF, scaleF, scaleF)
        }

        // 1. Active Stakeout Target (prominent orange ground stake)
        if let st = latestTarget {
            placeGroundPin(
                id: "__stakeout__",
                targetGeo: st.geoPoint,
                title: st.label,
                color: UIColor(red: 0.98, green: 0.45, blue: 0.09, alpha: 1.0),
                isStakeout: true
            )
        }

        // 2. Nearby placemarks (closest 10 within 500m)
        let nearby = latestPlacemarks
            .map { pm -> (UserPlacemark, Double) in
                let d = GeoMath.distanceMeters(uGeo, GeoPoint(latitude: pm.latitude, longitude: pm.longitude, altitude: pm.altitude))
                return (pm, d)
            }
            .filter { $0.1 <= 500.0 }
            .sorted { $0.1 < $1.1 }
            .prefix(10)

        for (pm, _) in nearby {
            placeGroundPin(
                id: pm.id,
                targetGeo: GeoPoint(latitude: pm.latitude, longitude: pm.longitude, altitude: pm.altitude),
                title: pm.title,
                color: UIColor(Color(hexString: pm.colorHex)),
                isStakeout: false
            )
        }

        // Remove stale nodes
        for (id, node) in anchorNodes where !wantedIds.contains(id) {
            node.removeFromParentNode()
            anchorNodes.removeValue(forKey: id)
        }
    }

    /// Builds a 3D stake planted cleanly on local y = 0 (ground surface):
    /// - Flat glowing target disc resting flush on the ground (y = 0.01)
    /// - Sharp cone tip piercing the ground at y = 0
    /// - Vertical survey pole rising from ground (height 1.3m for stakeout, 0.9m for normal pin)
    /// - Billboard info card at top of pole facing the camera
    private func buildGroundStakeNode(title: String, subtitle: String, color: UIColor, isStakeout: Bool) -> SCNNode {
        let root = SCNNode()
        let poleH: CGFloat = isStakeout ? 1.35 : 0.95

        // Ground contact ring (sits flat on terrain)
        let ringGeo = SCNTorus(ringRadius: isStakeout ? 0.24 : 0.16, pipeRadius: 0.022)
        let ringMat = SCNMaterial()
        ringMat.diffuse.contents = color
        ringMat.emission.contents = color.withAlphaComponent(0.6)
        ringGeo.materials = [ringMat]
        let ringNode = SCNNode(geometry: ringGeo)
        ringNode.position = SCNVector3(0, 0.02, 0)
        root.addChildNode(ringNode)

        // Ground contact disc shadow
        let discGeo = SCNCylinder(radius: isStakeout ? 0.16 : 0.11, height: 0.015)
        let discMat = SCNMaterial()
        discMat.diffuse.contents = color.withAlphaComponent(0.45)
        discGeo.materials = [discMat]
        let discNode = SCNNode(geometry: discGeo)
        discNode.position = SCNVector3(0, 0.008, 0)
        root.addChildNode(discNode)

        // Survey stake pole standing directly on y = 0
        let poleGeo = SCNCylinder(radius: isStakeout ? 0.026 : 0.018, height: poleH)
        let poleMat = SCNMaterial()
        poleMat.diffuse.contents = UIColor.white
        poleMat.emission.contents = color.withAlphaComponent(0.25)
        poleGeo.materials = [poleMat]
        let poleNode = SCNNode(geometry: poleGeo)
        poleNode.position = SCNVector3(0, Float(poleH * 0.5), 0)
        root.addChildNode(poleNode)

        // Top sphere beacon
        let tipGeo = SCNSphere(radius: isStakeout ? 0.07 : 0.05)
        let tipMat = SCNMaterial()
        tipMat.diffuse.contents = color
        tipMat.emission.contents = color.withAlphaComponent(0.75)
        tipGeo.materials = [tipMat]
        let tipNode = SCNNode(geometry: tipGeo)
        tipNode.position = SCNVector3(0, Float(poleH), 0)
        root.addChildNode(tipNode)

        // Billboard sign above pole
        let plane = SCNPlane(width: isStakeout ? 0.95 : 0.72, height: isStakeout ? 0.34 : 0.26)
        let labelNode = SCNNode(geometry: plane)
        labelNode.name = "labelPlane"
        labelNode.position = SCNVector3(0, Float(poleH) + 0.26, 0)
        let billboard = SCNBillboardConstraint()
        billboard.freeAxes = [.X, .Y]
        labelNode.constraints = [billboard]
        root.addChildNode(labelNode)

        updateLabelSprite(on: root, title: title, subtitle: subtitle, color: color, isStakeout: isStakeout)
        return root
    }

    private func updateLabelSprite(on root: SCNNode, title: String, subtitle: String, color: UIColor, isStakeout: Bool) {
        guard let labelNode = root.childNode(withName: "labelPlane", recursively: false),
              let plane = labelNode.geometry as? SCNPlane else { return }
        let key = "\(title)|\(subtitle)"
        if labelNode.value(forKey: "lastTextKey") as? String == key { return }
        labelNode.setValue(key, forKey: "lastTextKey")

        let sz = CGSize(width: 360, height: 128)
        let renderer = UIGraphicsImageRenderer(size: sz)
        let img = renderer.image { _ in
            let rect = CGRect(origin: .zero, size: sz).insetBy(dx: 4, dy: 4)
            let path = UIBezierPath(roundedRect: rect, cornerRadius: 24)
            color.withAlphaComponent(isStakeout ? 0.94 : 0.86).setFill()
            path.fill()
            UIColor.white.setStroke()
            path.lineWidth = isStakeout ? 5 : 3
            path.stroke()

            let tAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 32),
                .foregroundColor: UIColor.white
            ]
            let sAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 30, weight: .heavy),
                .foregroundColor: UIColor(red: 1.0, green: 0.92, blue: 0.35, alpha: 1.0)
            ]
            let tStr = (title.count > 16 ? String(title.prefix(15)) + "…" : title) as NSString
            let sStr = subtitle as NSString
            let tSz = tStr.size(withAttributes: tAttrs)
            let sSz = sStr.size(withAttributes: sAttrs)
            tStr.draw(at: CGPoint(x: (sz.width - tSz.width) * 0.5, y: 20), withAttributes: tAttrs)
            sStr.draw(at: CGPoint(x: (sz.width - sSz.width) * 0.5, y: 68), withAttributes: sAttrs)
        }
        let mat = SCNMaterial()
        mat.diffuse.contents = img
        mat.isDoubleSided = true
        mat.lightingModel = .constant
        plane.materials = [mat]
    }
}

private struct ARGroundSCNViewRepresentable: UIViewRepresentable {
    let controller: ARGroundStakeoutController
    let userGeo: GeoPoint?
    let stakeoutTarget: StakeoutTarget?
    let placemarks: [UserPlacemark]

    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView(frame: .zero)
        view.automaticallyUpdatesLighting = true
        view.antialiasingMode = .multisampling2X
        view.session.delegate = controller
        controller.sceneView = view

        let config = ARWorldTrackingConfiguration()
        config.worldAlignment = .gravityAndHeading
        config.planeDetection = [.horizontal, .vertical]
        if ARWorldTrackingConfiguration.supportsSceneReconstruction(.mesh) {
            config.sceneReconstruction = .mesh
        }
        view.session.run(config, options: [.resetTracking, .removeExistingAnchors])
        controller.updateInputs(userGeo: userGeo, target: stakeoutTarget, placemarks: placemarks)
        return view
    }

    func updateUIView(_ uiView: ARSCNView, context: Context) {
        controller.updateInputs(userGeo: userGeo, target: stakeoutTarget, placemarks: placemarks)
    }

    static func dismantleUIView(_ uiView: ARSCNView, coordinator: ()) {
        uiView.session.pause()
    }
}
