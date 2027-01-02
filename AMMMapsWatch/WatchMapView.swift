import SwiftUI
import UIKit

/// Interactive GeoPDF + OpenStreetMap viewer directly on Apple Watch:
/// - Digital Crown smooth Zoom In & Zoom Out
/// - Drag panning & tap-to-inspect pins
/// - On-demand razor-sharp high-res GeoPDF vector detail tile streamed from iPhone on zoom >= 1.8x
/// - Dedicated Fit Full Map (zoom out), +/- buttons, Center GPS (preserves zoom!), and 1-tap Drop Pin
struct WatchMapView: View {
    @ObservedObject var viewModel: WatchViewModel

    @State private var pdfZoom: Double = 1.25
    @State private var pdfPanX: CGFloat = 0
    @State private var pdfPanY: CGFloat = 0

    @State private var osmCenterLat: Double = -2.5489
    @State private var osmCenterLon: Double = 118.0149
    @State private var osmZoom: Double = 14.5

    @State private var crownValue: Double = 1.25
    @State private var lastDrag: CGSize = .zero
    @State private var selectedPoint: WatchSyncedPoint? = nil
    @State private var canvasSize: CGSize = CGSize(width: 180, height: 220)
    @State private var tileTick: Int = 0
    @State private var detailRequestTask: Task<Void, Never>?
    @State private var isFollowingGps: Bool = false

    private let pdfMinZoom = 0.9
    private let pdfMaxZoom = 14.0
    private let osmMinZoom = 3.5
    private let osmMaxZoom = 18.5

    private var hasGeoPdf: Bool { viewModel.hasActiveGeoPdfImage }
    private var useGeoPdf: Bool { hasGeoPdf && !viewModel.preferOsmOnWatch }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                Color.black.ignoresSafeArea()

                // Interactive Map Canvas
                Canvas { ctx, size in
                    let _ = tileTick
                    guard size.width > 1, size.height > 1 else { return }

                    if useGeoPdf, let baseImg = viewModel.mapImage?.image {
                        drawGeoPdfScene(ctx: &ctx, size: size, baseImg: baseImg)
                    } else {
                        drawOsmScene(ctx: &ctx, size: size)
                    }

                    // Center Crosshair
                    let cx = size.width / 2
                    let cy = size.height / 2
                    var ch = Path()
                    ch.move(to: CGPoint(x: cx - 7, y: cy))
                    ch.addLine(to: CGPoint(x: cx + 7, y: cy))
                    ch.move(to: CGPoint(x: cx, y: cy - 7))
                    ch.addLine(to: CGPoint(x: cx, y: cy + 7))
                    ctx.stroke(ch, with: .color(.white.opacity(0.4)), lineWidth: 1.5)
                }
                .gesture(
                    DragGesture(minimumDistance: 2)
                        .onChanged { value in
                            if isFollowingGps { isFollowingGps = false }
                            let dx = value.translation.width - lastDrag.width
                            let dy = value.translation.height - lastDrag.height
                            lastDrag = value.translation
                            applyPan(dx: dx, dy: dy)
                        }
                        .onEnded { _ in
                            lastDrag = .zero
                            persistViewport()
                            scheduleHighResDetailTile()
                        }
                )
                .simultaneousGesture(
                    SpatialTapGesture()
                        .onEnded { val in
                            handleTap(at: val.location, in: geo.size)
                        }
                )

                // TOP BAR: Back + Map Name + PDF/OSM badge + Zoom/Elevation telemetry
                VStack(spacing: 2) {
                    HStack(spacing: 4) {
                        Button {
                            persistViewport()
                            viewModel.goBack()
                        } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 20, height: 20)
                        }
                        .buttonStyle(.plain)

                        Text(viewModel.mapState.hasMap ? viewModel.mapState.mapName : "Peta OSM")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)

                        Button {
                            if hasGeoPdf {
                                viewModel.toggleWatchMapMode()
                                syncCrownToCurrentMode()
                            } else {
                                viewModel.showBanner("Buka GeoPDF di iPhone lalu Sinkron")
                            }
                        } label: {
                            Text(useGeoPdf ? "PDF" : "OSM")
                                .font(.system(size: 8.5, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1.5)
                                .background(useGeoPdf ? WatchPalette.accentOrange : WatchPalette.accentBlue)
                                .clipShape(RoundedRectangle(cornerRadius: 5))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Color(watchHex: 0x0F172A, alpha: 0.82))
                    .clipShape(Capsule())

                    let zoomStr = useGeoPdf ? String(format: "%.1fx", pdfZoom) : "Z\(Int(osmZoom.rounded()))"
                    let alt = viewModel.elevation.elevationMeters ?? viewModel.gpsFix?.altitude
                    let tele = alt.map { String(format: "%@ • ▲%.0fm", zoomStr, $0) } ?? zoomStr
                    Text(tele)
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(alt != nil ? WatchPalette.accentGreen : WatchPalette.accentCyan)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(Color(watchHex: 0x0F172A, alpha: 0.82))
                        .clipShape(Capsule())

                    Spacer()
                }
                .padding(.top, 14)
                .padding(.horizontal, 12)

                // LEFT EDGE: Fit Full Map (Zoom Out) button
                HStack {
                    Button {
                        fitFullMap()
                    } label: {
                        Image(systemName: "arrow.down.left.and.arrow.up.right")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundColor(WatchPalette.accentGreen)
                            .frame(width: 26, height: 26)
                            .background(Color(watchHex: 0x1E293B, alpha: 0.88))
                            .clipShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 4)

                    Spacer()

                    // RIGHT EDGE: + / - Zoom Controls
                    VStack(spacing: 6) {
                        Button {
                            applyZoomFactor(1.4)
                        } label: {
                            Text("+")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 26, height: 26)
                                .background(Color(watchHex: 0x1E293B, alpha: 0.88))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)

                        Button {
                            applyZoomFactor(1.0 / 1.4)
                        } label: {
                            Text("−")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 26, height: 26)
                                .background(Color(watchHex: 0x1E293B, alpha: 0.88))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.trailing, 4)
                }

                // BOTTOM OVERLAY: Selected Marker Card OR GPS + Drop Pin buttons
                VStack {
                    Spacer()
                    if let sel = selectedPoint {
                        selectedMarkerCard(sel)
                    } else {
                        HStack(spacing: 10) {
                            Button {
                                isFollowingGps = true
                                centerOnGpsPreservingZoom(silent: false)
                            } label: {
                                Image(systemName: isFollowingGps ? "location.north.line.fill" : "location.fill")
                                    .font(.system(size: 12, weight: .bold))
                                    .foregroundColor(isFollowingGps ? .white : WatchPalette.accentCyan)
                                    .frame(width: 30, height: 30)
                                    .background(isFollowingGps ? Color(watchHex: 0x2563EB) : Color(watchHex: 0x1E293B, alpha: 0.9))
                                    .clipShape(Circle())
                            }
                            .buttonStyle(.plain)

                            Button {
                                dropPinAtCenter()
                            } label: {
                                HStack(spacing: 3) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 10, weight: .heavy))
                                    Text("Pin")
                                        .font(.system(size: 10.5, weight: .bold))
                                }
                                .foregroundColor(.white)
                                .padding(.horizontal, 11)
                                .padding(.vertical, 6)
                                .background(WatchPalette.accentOrange)
                                .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(.bottom, 8)
                .padding(.horizontal, 10)
            }
            .onAppear {
                canvasSize = geo.size
                initializeViewport()
            }
            .onDisappear {
                persistViewport()
            }
            .onChange(of: geo.size) { newSize in
                canvasSize = newSize
            }
            .onChange(of: viewModel.gpsFix) { _ in
                if isFollowingGps {
                    centerOnGpsPreservingZoom(silent: true)
                }
            }
        }
        .ignoresSafeArea()
        .focusable(true)
        .digitalCrownRotation(
            $crownValue,
            from: 0.0,
            through: 100.0,
            by: 1.0,
            sensitivity: .medium,
            isContinuous: false,
            isHapticFeedbackEnabled: true
        )
        .onChange(of: crownValue) { newVal in
            applyCrownZoom(newVal)
        }
    }

    // MARK: - Selected Marker Bottom Card

    @ViewBuilder
    private func selectedMarkerCard(_ pt: WatchSyncedPoint) -> some View {
        let distStr: String? = viewModel.gpsFix.map { g in
            WatchGeoMath.formatDistance(
                WatchGeoMath.distanceMeters(lat1: g.latitude, lon1: g.longitude, lat2: pt.latitude, lon2: pt.longitude)
            )
        }
        let info = [distStr, pt.altitude.map { String(format: "▲%.0fm", $0) }, pt.miningBadge.isEmpty ? nil : pt.miningBadge]
            .compactMap { $0 }
            .joined(separator: " • ")

        VStack(spacing: 3) {
            HStack {
                Text(pt.title.isEmpty ? "Titik" : pt.title)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Spacer(minLength: 2)
                Button { selectedPoint = nil } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 11))
                        .foregroundColor(WatchPalette.textMuted)
                }
                .buttonStyle(.plain)
            }
            if !info.isEmpty {
                Text(info)
                    .font(.system(size: 8.5))
                    .foregroundColor(WatchPalette.accentCyan)
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                Button {
                    viewModel.openCompassNav(pt)
                } label: {
                    Label("Kompas", systemImage: "safari.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(.black)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(WatchPalette.accentGreen)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    viewModel.focusPointOnPhone(pt)
                } label: {
                    Label("iPhone", systemImage: "iphone")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(WatchPalette.accentOrange)
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(Color(watchHex: 0x0F172A, alpha: 0.92))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    // MARK: - Canvas Rendering: GeoPDF

    private func drawGeoPdfScene(ctx: inout GraphicsContext, size: CGSize, baseImg: UIImage) {
        let imgW = max(1, baseImg.size.width)
        let imgH = max(1, baseImg.size.height)
        let baseScale = min(size.width / imgW, size.height / imgH)
        let drawnW = imgW * baseScale * pdfZoom
        let drawnH = imgH * baseScale * pdfZoom
        let left = (size.width - drawnW) / 2 + pdfPanX
        let top = (size.height - drawnH) / 2 + pdfPanY

        // 1. Base GeoPDF image
        ctx.draw(Image(uiImage: baseImg), in: CGRect(x: left, y: top, width: drawnW, height: drawnH))

        // 2. Crisp high-res on-demand vector detail tile overlay when zoomed in
        if pdfZoom >= 1.7,
           let tile = viewModel.detailTile,
           tile.mapId == viewModel.mapState.mapId {
            let tRect = CGRect(
                x: left + tile.left * drawnW,
                y: top + tile.top * drawnH,
                width: (tile.right - tile.left) * drawnW,
                height: (tile.bottom - tile.top) * drawnH
            )
            ctx.draw(Image(uiImage: tile.image), in: tRect)
        }

        // 3. Synced placemarks
        for pm in viewModel.mapState.points {
            guard let norm = resolvePointOnPdf(pm) else { continue }
            let sx = left + norm.x * drawnW
            let sy = top + norm.y * drawnH
            if sx >= -20, sx <= size.width + 20, sy >= -20, sy <= size.height + 20 {
                drawPin(ctx: &ctx, at: CGPoint(x: sx, y: sy), color: Color.fromWatchHexString(pm.colorHex), isSelected: selectedPoint?.id == pm.id)
            }
        }

        // 4. Synced Stakeout target + dashed guide line
        if let st = viewModel.mapState.stakeoutTarget, let norm = resolvePointOnPdf(st) {
            let sx = left + norm.x * drawnW
            let sy = top + norm.y * drawnH
            if let gps = viewModel.gpsFix, let aff = viewModel.mapState.geoPdfAffine,
               let gp = aff.geoToPage(lat: gps.latitude, lon: gps.longitude) {
                let gx = left + gp.x * drawnW
                let gy = top + gp.y * drawnH
                var line = Path()
                line.move(to: CGPoint(x: gx, y: gy))
                line.addLine(to: CGPoint(x: sx, y: sy))
                ctx.stroke(line, with: .color(WatchPalette.accentCyan.opacity(0.85)), style: StrokeStyle(lineWidth: 2.5, dash: [7, 5]))
            }
            drawStakeoutReticle(ctx: &ctx, at: CGPoint(x: sx, y: sy))
        }

        // 5. Live Watch GPS Blue Dot
        if let gps = viewModel.gpsFix, let aff = viewModel.mapState.geoPdfAffine,
           let gp = aff.geoToPage(lat: gps.latitude, lon: gps.longitude) {
            let gx = left + gp.x * drawnW
            let gy = top + gp.y * drawnH
            if gx >= -30, gx <= size.width + 30, gy >= -30, gy <= size.height + 30 {
                drawGpsBlueDot(ctx: &ctx, at: CGPoint(x: gx, y: gy), headingDeg: viewModel.azimuthDeg)
            }
        }
    }

    // MARK: - Canvas Rendering: OpenStreetMap Slippy Tiles

    private func drawOsmScene(ctx: inout GraphicsContext, size: CGSize) {
        let tileZ = max(3, min(18, Int(floor(osmZoom))))
        let scaleFactor = pow(2.0, osmZoom - Double(tileZ))
        let tileScreenPx = max(64.0, min(520.0, WatchMercator.tileSize * scaleFactor))

        let centerWorld = WatchMercator.latLonToWorldPx(lat: osmCenterLat, lon: osmCenterLon, zoom: Double(tileZ))
        let minTx = Int(floor((centerWorld.x - (size.width / 2.0) / scaleFactor) / WatchMercator.tileSize))
        let maxTx = Int(ceil((centerWorld.x + (size.width / 2.0) / scaleFactor) / WatchMercator.tileSize))
        let minTy = Int(floor((centerWorld.y - (size.height / 2.0) / scaleFactor) / WatchMercator.tileSize))
        let maxTy = Int(ceil((centerWorld.y + (size.height / 2.0) / scaleFactor) / WatchMercator.tileSize))
        let maxIdx = 1 << tileZ

        for tx in minTx...maxTx {
            let wx = ((tx % maxIdx) + maxIdx) % maxIdx
            for ty in minTy...maxTy where ty >= 0 && ty < maxIdx {
                let sx = size.width / 2.0 + (Double(tx) * WatchMercator.tileSize - centerWorld.x) * scaleFactor
                let sy = size.height / 2.0 + (Double(ty) * WatchMercator.tileSize - centerWorld.y) * scaleFactor
                let rect = CGRect(x: sx, y: sy, width: tileScreenPx + 1, height: tileScreenPx + 1)

                if let img = viewModel.osmTileStore.memoryCached(z: tileZ, x: wx, y: ty) {
                    ctx.draw(Image(uiImage: img), in: rect)
                } else {
                    ctx.fill(Path(rect), with: .color(Color(watchHex: 0x131D2E)))
                    ctx.stroke(Path(rect), with: .color(Color(watchHex: 0x1E2D45)), lineWidth: 0.7)
                    viewModel.osmTileStore.loadTile(z: tileZ, x: wx, y: ty) {
                        tileTick &+= 1
                    }
                }
            }
        }

        let cWorld = WatchMercator.latLonToWorldPx(lat: osmCenterLat, lon: osmCenterLon, zoom: osmZoom)

        // Synced placemarks
        for pm in viewModel.mapState.points {
            let pw = WatchMercator.latLonToWorldPx(lat: pm.latitude, lon: pm.longitude, zoom: osmZoom)
            let sx = size.width / 2 + (pw.x - cWorld.x)
            let sy = size.height / 2 + (pw.y - cWorld.y)
            if sx >= -20, sx <= size.width + 20, sy >= -20, sy <= size.height + 20 {
                drawPin(ctx: &ctx, at: CGPoint(x: sx, y: sy), color: Color.fromWatchHexString(pm.colorHex), isSelected: selectedPoint?.id == pm.id)
            }
        }

        // Stakeout target + guide line
        if let st = viewModel.mapState.stakeoutTarget {
            let pw = WatchMercator.latLonToWorldPx(lat: st.latitude, lon: st.longitude, zoom: osmZoom)
            let sx = size.width / 2 + (pw.x - cWorld.x)
            let sy = size.height / 2 + (pw.y - cWorld.y)
            if let gps = viewModel.gpsFix {
                let gw = WatchMercator.latLonToWorldPx(lat: gps.latitude, lon: gps.longitude, zoom: osmZoom)
                let gx = size.width / 2 + (gw.x - cWorld.x)
                let gy = size.height / 2 + (gw.y - cWorld.y)
                var line = Path()
                line.move(to: CGPoint(x: gx, y: gy))
                line.addLine(to: CGPoint(x: sx, y: sy))
                ctx.stroke(line, with: .color(WatchPalette.accentCyan.opacity(0.85)), style: StrokeStyle(lineWidth: 2.5, dash: [7, 5]))
            }
            drawStakeoutReticle(ctx: &ctx, at: CGPoint(x: sx, y: sy))
        }

        // Live GPS Blue Dot
        if let gps = viewModel.gpsFix {
            let gw = WatchMercator.latLonToWorldPx(lat: gps.latitude, lon: gps.longitude, zoom: osmZoom)
            let gx = size.width / 2 + (gw.x - cWorld.x)
            let gy = size.height / 2 + (gw.y - cWorld.y)
            if gx >= -30, gx <= size.width + 30, gy >= -30, gy <= size.height + 30 {
                drawGpsBlueDot(ctx: &ctx, at: CGPoint(x: gx, y: gy), headingDeg: viewModel.azimuthDeg)
            }
        }
    }

    // MARK: - Vector Marker Drawing Helpers

    private func drawPin(ctx: inout GraphicsContext, at pt: CGPoint, color: Color, isSelected: Bool) {
        let r: CGFloat = isSelected ? 7.5 : 5.5
        if isSelected {
            let halo = CGRect(x: pt.x - 12, y: pt.y - 12, width: 24, height: 24)
            ctx.fill(Path(ellipseIn: halo), with: .color(color.opacity(0.32)))
        }
        let outer = CGRect(x: pt.x - r - 1.5, y: pt.y - r - 1.5, width: (r + 1.5) * 2, height: (r + 1.5) * 2)
        ctx.fill(Path(ellipseIn: outer), with: .color(.white))
        let inner = CGRect(x: pt.x - r, y: pt.y - r, width: r * 2, height: r * 2)
        ctx.fill(Path(ellipseIn: inner), with: .color(color))
    }

    private func drawStakeoutReticle(ctx: inout GraphicsContext, at pt: CGPoint) {
        ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 13, y: pt.y - 13, width: 26, height: 26)), with: .color(WatchPalette.accentOrange.opacity(0.28)))
        ctx.stroke(Path(ellipseIn: CGRect(x: pt.x - 9, y: pt.y - 9, width: 18, height: 18)), with: .color(WatchPalette.accentOrange), lineWidth: 2)
        ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 3.5, y: pt.y - 3.5, width: 7, height: 7)), with: .color(WatchPalette.accentCyan))
    }

    private func drawGpsBlueDot(ctx: inout GraphicsContext, at pt: CGPoint, headingDeg: Double?) {
        if let h = headingDeg {
            let rad = (h - 90.0) * .pi / 180.0
            let outerSpread = 32.0 * .pi / 180.0
            let outerLen: CGFloat = 34.0
            var outerBeam = Path()
            outerBeam.move(to: pt)
            outerBeam.addArc(
                center: pt,
                radius: outerLen,
                startAngle: .radians(rad - outerSpread),
                endAngle: .radians(rad + outerSpread),
                clockwise: false
            )
            outerBeam.closeSubpath()
            ctx.fill(
                outerBeam,
                with: .radialGradient(
                    Gradient(colors: [
                        Color(watchHex: 0x38BDF8, alpha: 0.72),
                        Color(watchHex: 0x2563EB, alpha: 0.36),
                        Color(watchHex: 0x38BDF8, alpha: 0.0)
                    ]),
                    center: pt,
                    startRadius: 3.0,
                    endRadius: outerLen
                )
            )

            let innerSpread = 16.0 * .pi / 180.0
            let innerLen: CGFloat = 24.0
            var innerBeam = Path()
            innerBeam.move(to: pt)
            innerBeam.addArc(
                center: pt,
                radius: innerLen,
                startAngle: .radians(rad - innerSpread),
                endAngle: .radians(rad + innerSpread),
                clockwise: false
            )
            innerBeam.closeSubpath()
            ctx.fill(
                innerBeam,
                with: .radialGradient(
                    Gradient(colors: [
                        Color.white.opacity(0.62),
                        Color(watchHex: 0x38BDF8, alpha: 0.25),
                        Color(watchHex: 0x38BDF8, alpha: 0.0)
                    ]),
                    center: pt,
                    startRadius: 2.0,
                    endRadius: innerLen
                )
            )
        }
        ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 10, y: pt.y - 10, width: 20, height: 20)), with: .color(Color(watchHex: 0x3B82F6, alpha: 0.25)))
        ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 6, y: pt.y - 6, width: 12, height: 12)), with: .color(.white))
        ctx.fill(Path(ellipseIn: CGRect(x: pt.x - 4.5, y: pt.y - 4.5, width: 9, height: 9)), with: .color(Color(watchHex: 0x3B82F6)))
    }

    // MARK: - Viewport, Zoom, Pan & Tile Helpers

    private var viewportKeyPrefix: String {
        let mid = viewModel.mapState.mapId.isEmpty ? "default_osm" : viewModel.mapState.mapId
        return "amm_watch_vp_\(mid)_"
    }

    private func persistViewport() {
        let d = UserDefaults.standard
        let p = viewportKeyPrefix
        d.set(true, forKey: p + "saved")
        d.set(pdfZoom, forKey: p + "pdfZoom")
        d.set(Double(pdfPanX), forKey: p + "pdfPanX")
        d.set(Double(pdfPanY), forKey: p + "pdfPanY")
        d.set(osmCenterLat, forKey: p + "osmLat")
        d.set(osmCenterLon, forKey: p + "osmLon")
        d.set(osmZoom, forKey: p + "osmZoom")
    }

    private func restoreViewportIfSaved() -> Bool {
        let d = UserDefaults.standard
        let p = viewportKeyPrefix
        guard d.bool(forKey: p + "saved") else { return false }
        let savedPdfZ = d.double(forKey: p + "pdfZoom")
        if savedPdfZ >= pdfMinZoom && savedPdfZ <= pdfMaxZoom {
            pdfZoom = savedPdfZ
            pdfPanX = CGFloat(d.double(forKey: p + "pdfPanX"))
            pdfPanY = CGFloat(d.double(forKey: p + "pdfPanY"))
        }
        let savedOsmZ = d.double(forKey: p + "osmZoom")
        let savedLat = d.double(forKey: p + "osmLat")
        let savedLon = d.double(forKey: p + "osmLon")
        if savedOsmZ >= osmMinZoom && savedOsmZ <= osmMaxZoom && abs(savedLat) <= 85 && abs(savedLon) <= 180 {
            osmZoom = savedOsmZ
            osmCenterLat = savedLat
            osmCenterLon = savedLon
        }
        return true
    }

    private func initializeViewport() {
        selectedPoint = viewModel.focusedMapPoint
        if let fp = viewModel.focusedMapPoint {
            osmCenterLat = fp.latitude
            osmCenterLon = fp.longitude
            osmZoom = 16.0
            if useGeoPdf, let norm = resolvePointOnPdf(fp), let img = viewModel.mapImage?.image {
                let targetZ = 2.8
                let baseScale = min(canvasSize.width / max(1, img.size.width), canvasSize.height / max(1, img.size.height))
                pdfZoom = targetZ
                let drawnW = img.size.width * baseScale * targetZ
                let drawnH = img.size.height * baseScale * targetZ
                clampAndSetPdfPan(rawX: (0.5 - norm.x) * drawnW, rawY: (0.5 - norm.y) * drawnH)
            }
        } else if restoreViewportIfSaved() {
            // Instantly restored last zoom scale & position!
        } else if let gps = viewModel.gpsFix {
            osmCenterLat = gps.latitude
            osmCenterLon = gps.longitude
            osmZoom = 15.5
        } else if let cLat = viewModel.mapState.centerLat, let cLon = viewModel.mapState.centerLon {
            osmCenterLat = cLat
            osmCenterLon = cLon
            osmZoom = 14.5
        } else if let first = viewModel.mapState.points.first {
            osmCenterLat = first.latitude
            osmCenterLon = first.longitude
            osmZoom = 15.0
        }
        syncCrownToCurrentMode()
        scheduleHighResDetailTile()
    }

    private func syncCrownToCurrentMode() {
        if useGeoPdf {
            let norm = (log(pdfZoom / pdfMinZoom) / log(pdfMaxZoom / pdfMinZoom)) * 100.0
            crownValue = max(0, min(100, norm))
        } else {
            let norm = ((osmZoom - osmMinZoom) / (osmMaxZoom - osmMinZoom)) * 100.0
            crownValue = max(0, min(100, norm))
        }
    }

    private func applyCrownZoom(_ val: Double) {
        let clamped = max(0.0, min(100.0, val)) / 100.0
        if useGeoPdf {
            let nextZoom = pdfMinZoom * pow(pdfMaxZoom / pdfMinZoom, clamped)
            let factor = pdfZoom > 0 ? nextZoom / pdfZoom : 1.0
            pdfZoom = nextZoom
            clampAndSetPdfPan(rawX: pdfPanX * factor, rawY: pdfPanY * factor)
            scheduleHighResDetailTile()
        } else {
            osmZoom = osmMinZoom + (osmMaxZoom - osmMinZoom) * clamped
        }
        persistViewport()
    }

    private func applyZoomFactor(_ factor: Double) {
        guard factor.isFinite, factor > 0 else { return }
        if useGeoPdf {
            let next = max(pdfMinZoom, min(pdfMaxZoom, pdfZoom * factor))
            let actual = pdfZoom > 0 ? next / pdfZoom : 1.0
            pdfZoom = next
            clampAndSetPdfPan(rawX: pdfPanX * actual, rawY: pdfPanY * actual)
            scheduleHighResDetailTile()
        } else {
            let dz = log2(factor)
            osmZoom = max(osmMinZoom, min(osmMaxZoom, osmZoom + dz))
        }
        syncCrownToCurrentMode()
        persistViewport()
    }

    private func applyPan(dx: CGFloat, dy: CGFloat) {
        if useGeoPdf {
            clampAndSetPdfPan(rawX: pdfPanX + dx, rawY: pdfPanY + dy)
        } else {
            let c = WatchMercator.latLonToWorldPx(lat: osmCenterLat, lon: osmCenterLon, zoom: osmZoom)
            let next = WatchMercator.worldPxToLatLon(wx: c.x - dx, wy: c.y - dy, zoom: osmZoom)
            osmCenterLat = next.lat
            osmCenterLon = next.lon
        }
    }

    private func clampAndSetPdfPan(rawX: CGFloat, rawY: CGFloat) {
        guard let img = viewModel.mapImage?.image, canvasSize.width > 1, canvasSize.height > 1 else {
            pdfPanX = 0; pdfPanY = 0; return
        }
        let baseScale = min(canvasSize.width / max(1, img.size.width), canvasSize.height / max(1, img.size.height))
        let drawnW = img.size.width * baseScale * pdfZoom
        let drawnH = img.size.height * baseScale * pdfZoom
        let maxX = max(drawnW * 0.55, canvasSize.width * 0.4)
        let maxY = max(drawnH * 0.55, canvasSize.height * 0.4)
        pdfPanX = max(-maxX, min(maxX, rawX.isFinite ? rawX : 0))
        pdfPanY = max(-maxY, min(maxY, rawY.isFinite ? rawY : 0))
    }

    private func fitFullMap() {
        isFollowingGps = false
        if useGeoPdf {
            pdfZoom = 1.0
            pdfPanX = 0
            pdfPanY = 0
            viewModel.clearHighResTile()
        } else {
            let pts = viewModel.mapState.points
            if pts.count >= 2 {
                let minLat = pts.map(\.latitude).min() ?? -2.5
                let maxLat = pts.map(\.latitude).max() ?? -2.5
                let minLon = pts.map(\.longitude).min() ?? 118.0
                let maxLon = pts.map(\.longitude).max() ?? 118.0
                osmCenterLat = (minLat + maxLat) / 2
                osmCenterLon = (minLon + maxLon) / 2
                let span = max(max(maxLat - minLat, maxLon - minLon), 0.005)
                osmZoom = max(4.5, min(14.0, floor(log2(360.0 / (span * 2.5)))))
            } else if let first = pts.first {
                osmCenterLat = first.latitude
                osmCenterLon = first.longitude
                osmZoom = 12.5
            } else if let gps = viewModel.gpsFix {
                osmCenterLat = gps.latitude
                osmCenterLon = gps.longitude
                osmZoom = 12.0
            } else {
                osmCenterLat = -2.5489
                osmCenterLon = 118.0149
                osmZoom = 5.0
            }
        }
        syncCrownToCurrentMode()
        persistViewport()
        viewModel.showBanner("Tampilan seluruh peta")
    }

    /// Centers map on live Watch GPS while PRESERVING the user's chosen zoom scale!
    private func centerOnGpsPreservingZoom(silent: Bool = false) {
        guard let gps = viewModel.gpsFix else {
            if !silent { viewModel.showBanner("Menunggu GPS jam...") }
            return
        }
        if useGeoPdf {
            guard let aff = viewModel.mapState.geoPdfAffine,
                  let gp = aff.geoToPage(lat: gps.latitude, lon: gps.longitude),
                  let img = viewModel.mapImage?.image else {
                if !silent { viewModel.showBanner("GPS di luar area peta PDF") }
                return
            }
            let baseScale = min(canvasSize.width / max(1, img.size.width), canvasSize.height / max(1, img.size.height))
            let drawnW = img.size.width * baseScale * pdfZoom
            let drawnH = img.size.height * baseScale * pdfZoom
            clampAndSetPdfPan(rawX: (0.5 - gp.x) * drawnW, rawY: (0.5 - gp.y) * drawnH)
            scheduleHighResDetailTile()
        } else {
            osmCenterLat = gps.latitude
            osmCenterLon = gps.longitude
        }
        persistViewport()
    }

    private func dropPinAtCenter() {
        if useGeoPdf {
            if let aff = viewModel.mapState.geoPdfAffine, let img = viewModel.mapImage?.image {
                let baseScale = min(canvasSize.width / max(1, img.size.width), canvasSize.height / max(1, img.size.height))
                let drawnW = img.size.width * baseScale * pdfZoom
                let drawnH = img.size.height * baseScale * pdfZoom
                let left = (canvasSize.width - drawnW) / 2 + pdfPanX
                let top = (canvasSize.height - drawnH) / 2 + pdfPanY
                let normX = Double((canvasSize.width / 2 - left) / max(1, drawnW))
                let normY = Double((canvasSize.height / 2 - top) / max(1, drawnH))
                if let geo = aff.pageToGeo(x: normX, y: normY) {
                    viewModel.quickMarkFromMap(lat: geo.lat, lon: geo.lon)
                    return
                }
            }
            viewModel.quickMarkCurrentGps()
        } else {
            viewModel.quickMarkFromMap(lat: osmCenterLat, lon: osmCenterLon)
        }
    }

    private func handleTap(at loc: CGPoint, in size: CGSize) {
        var candidates: [(WatchSyncedPoint, CGPoint)] = []
        if useGeoPdf, let img = viewModel.mapImage?.image {
            let baseScale = min(size.width / max(1, img.size.width), size.height / max(1, img.size.height))
            let drawnW = img.size.width * baseScale * pdfZoom
            let drawnH = img.size.height * baseScale * pdfZoom
            let left = (size.width - drawnW) / 2 + pdfPanX
            let top = (size.height - drawnH) / 2 + pdfPanY
            for pm in viewModel.mapState.points {
                if let norm = resolvePointOnPdf(pm) {
                    candidates.append((pm, CGPoint(x: left + norm.x * drawnW, y: top + norm.y * drawnH)))
                }
            }
            if let st = viewModel.mapState.stakeoutTarget, let norm = resolvePointOnPdf(st) {
                candidates.append((st, CGPoint(x: left + norm.x * drawnW, y: top + norm.y * drawnH)))
            }
        } else {
            let cWorld = WatchMercator.latLonToWorldPx(lat: osmCenterLat, lon: osmCenterLon, zoom: osmZoom)
            for pm in viewModel.mapState.points {
                let pw = WatchMercator.latLonToWorldPx(lat: pm.latitude, lon: pm.longitude, zoom: osmZoom)
                candidates.append((pm, CGPoint(x: size.width / 2 + (pw.x - cWorld.x), y: size.height / 2 + (pw.y - cWorld.y))))
            }
            if let st = viewModel.mapState.stakeoutTarget {
                let pw = WatchMercator.latLonToWorldPx(lat: st.latitude, lon: st.longitude, zoom: osmZoom)
                candidates.append((st, CGPoint(x: size.width / 2 + (pw.x - cWorld.x), y: size.height / 2 + (pw.y - cWorld.y))))
            }
        }

        var best: WatchSyncedPoint? = nil
        var bestDist: CGFloat = 28
        for (pt, pos) in candidates {
            let d = hypot(loc.x - pos.x, loc.y - pos.y)
            if d < bestDist {
                bestDist = d
                best = pt
            }
        }
        selectedPoint = best
    }

    private func scheduleHighResDetailTile() {
        detailRequestTask?.cancel()
        guard useGeoPdf, let img = viewModel.mapImage?.image, !viewModel.mapState.mapId.isEmpty else { return }
        if pdfZoom < 1.8 {
            viewModel.clearHighResTile()
            return
        }
        guard viewModel.isPhoneReachable, canvasSize.width > 10, canvasSize.height > 10 else { return }

        let mapId = viewModel.mapState.mapId
        let imgW = max(1, img.size.width)
        let imgH = max(1, img.size.height)
        let baseScale = min(canvasSize.width / imgW, canvasSize.height / imgH)
        let drawnW = imgW * baseScale * pdfZoom
        let drawnH = imgH * baseScale * pdfZoom
        let leftPx = (canvasSize.width - drawnW) / 2 + pdfPanX
        let topPx = (canvasSize.height - drawnH) / 2 + pdfPanY

        let visL = max(0.0, min(0.98, Double(-leftPx / drawnW)))
        let visT = max(0.0, min(0.98, Double(-topPx / drawnH)))
        let visR = max(visL + 0.02, min(1.0, Double((canvasSize.width - leftPx) / drawnW)))
        let visB = max(visT + 0.02, min(1.0, Double((canvasSize.height - topPx) / drawnH)))
        let padW = (visR - visL) * 0.08
        let padH = (visB - visT) * 0.08
        let reqL = max(0.0, min(0.98, visL - padW))
        let reqT = max(0.0, min(0.98, visT - padH))
        let reqR = max(reqL + 0.02, min(1.0, visR + padW))
        let reqB = max(reqT + 0.02, min(1.0, visB + padH))

        detailRequestTask = Task {
            try? await Task.sleep(nanoseconds: 380_000_000)
            guard !Task.isCancelled else { return }
            viewModel.requestHighResMapTile(mapId: mapId, left: reqL, top: reqT, right: reqR, bottom: reqB)
        }
    }

    private func resolvePointOnPdf(_ pt: WatchSyncedPoint) -> (x: Double, y: Double)? {
        if let px = pt.pageX, let py = pt.pageY, px.isFinite, py.isFinite {
            return (px, py)
        }
        return viewModel.mapState.geoPdfAffine?.geoToPage(lat: pt.latitude, lon: pt.longitude)
    }
}
