import SwiftUI
import UIKit

struct HighResPdfTile {
    let image: UIImage
    let normRect: CGRect
}

/// Interactive GeoPDF map canvas with sharp vector re-rendering up to 25x zoom,
/// KML/KMZ/DXF vector layers, 42 Avenza PNG symbols, GPS indicator, Stakeout reticle,
/// distance measurement ruler, and Night Mode anti-glare filter.
struct InteractiveGeoPdfCanvasView: View {
    let map: PdfMapRecord
    let placemarks: [UserPlacemark]
    let kmlLayers: [KmlLayerRecord]
    let gpsState: GpsLocationState
    let toolMode: MapToolMode
    let measurePoints: [GeoPoint]
    let selectedPlacemarkId: String?
    let stakeoutTarget: StakeoutTarget?
    let cameraJump: CameraJumpRequest?
    let zoomCommand: MapZoomCommand?
    let isDark: Bool

    var digitizedFeatures: [DigitizedFeature] = []
    var showDigitizedFeatures: Bool = true
    var digitizeDraftVertices: [GeoPoint] = []
    var rasterOpacity: Double = 1.0
    var showLabels: Bool = true
    var hillshadeOverlay: UIImage? = nil
    var hillshadeOpacity: Double = 0.55
    var hazardZones: [HazardZone] = []
    var mouseSnappingEnabled: Bool = false
    var pencilFreehandEnabled: Bool = false
    var showBingSatelliteUnderlay: Bool = false
    var isTouchLocked: Bool = false
    var isFollowingGps: Bool = false

    let onCrosshairChanged: (GeoPoint?, PagePoint) -> Void
    let onPlacemarkTapped: (UserPlacemark) -> Void
    let onKmlFeatureTapped: (KmlFeature) -> Void
    let onLongPressPoint: (GeoPoint?, PagePoint) -> Void
    let onMeasureTap: (GeoPoint) -> Void
    let onCalibrateTap: (PagePoint) -> Void
    var onDigitizeTapGeo: ((GeoPoint) -> Void)? = nil
    var onDigitizedFeatureTapped: ((DigitizedFeature) -> Void)? = nil
    var onZoomChanged: ((Double) -> Void)? = nil
    var onPlacemarkMoved: ((UserPlacemark, PagePoint) -> Void)? = nil
    var onMetersPerPointChanged: ((Double?) -> Void)? = nil
    var snapCandidateProvider: ((GeoPoint) -> GeoPoint?)? = nil
    var onMouseSnapTapGeo: ((GeoPoint) -> Void)? = nil
    var onPencilFreehandCompleted: (([GeoPoint]) -> Void)? = nil
    var onUserManualPan: (() -> Void)? = nil

    @ObservedObject private var bingTileManager = OsmTileManager.shared

    @State private var baseImage: UIImage? = nil
    @State private var highResTile: HighResPdfTile? = nil
    @State private var tileRenderTask: Task<Void, Never>? = nil

    @State private var scale: CGFloat = 1.0
    @State private var offset: CGSize = .zero
    @State private var dragStartOffset: CGSize? = nil
    @State private var pinchStartScale: CGFloat? = nil
    @State private var pinchStartOffset: CGSize? = nil
    @State private var isPinching: Bool = false
    @State private var canvasSize: CGSize = .zero
    @State private var draggingPlacemark: UserPlacemark? = nil
    @State private var dragPinScreenPos: CGPoint? = nil
    @State private var hoveredSnapScreenPt: CGPoint? = nil

    private let minScale: CGFloat = 0.8
    private let maxScale: CGFloat = 25.0

    private var isInteractiveDrawingMode: Bool {
        toolMode == .digitizePoint || toolMode == .digitizeLine || toolMode == .digitizePolygon || toolMode == .measureDistance
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                AMMTheme.mapCanvas(isDark: isDark)

                Canvas { context, size in
                    _ = bingTileManager.revision
                    drawMap(context: &context, size: size)
                }
                .contentShape(Rectangle())
                .gesture(dragGesture)
                .simultaneousGesture(magnificationGesture)
                .simultaneousGesture(doubleTapGesture)
                .simultaneousGesture(singleTapGesture)
                .simultaneousGesture(longPressGesture)

                // Mouse-only Snapping overlay (only intercepts indirectPointer mouse clicks/hover; finger passes through)
                if mouseSnappingEnabled && isInteractiveDrawingMode && map.transform.isGeoreferenced {
                    MousePointerInputTracker(
                        isActive: true,
                        onMouseHover: { screenPt in
                            guard let pt = screenPt else {
                                hoveredSnapScreenPt = nil
                                return
                            }
                            let pp = screenToPage(pt, size: canvasSize)
                            if let g = map.transform.pageToGeo(x: pp.x, y: pp.y),
                               let snapped = snapCandidateProvider?(g) {
                                hoveredSnapScreenPt = geoToScreen(snapped, size: canvasSize)
                            } else {
                                hoveredSnapScreenPt = nil
                            }
                        },
                        onMouseClick: { screenPt in
                            let pp = screenToPage(screenPt, size: canvasSize)
                            if let g = map.transform.pageToGeo(x: pp.x, y: pp.y) {
                                onMouseSnapTapGeo?(g)
                            }
                        }
                    )
                }

                // Apple Pencil-only Freehand Sketch overlay (strict palm & finger rejection!)
                if pencilFreehandEnabled && map.transform.isGeoreferenced {
                    ApplePencilFreehandOverlay(isEnabled: true) { screenPts in
                        let geoPts = screenPts.compactMap { pt -> GeoPoint? in
                            let pp = screenToPage(pt, size: canvasSize)
                            return map.transform.pageToGeo(x: pp.x, y: pp.y)
                        }
                        if geoPts.count >= 2 {
                            onPencilFreehandCompleted?(geoPts)
                        }
                    }
                }

                if baseImage == nil {
                    VStack(spacing: 10) {
                        ProgressView()
                            .tint(.white)
                        Text(map.isRasterTiff ? "Merender GeoTIFF..." : "Merender GeoPDF...")
                            .font(.caption)
                            .foregroundColor(.white.opacity(0.85))
                    }
                }
            }
            .onAppear {
                canvasSize = geo.size
                restoreSavedViewport()
                loadBasePdf()
                emitMetersPerPoint(size: geo.size)
            }
            .onChange(of: geo.size) { newSize in
                canvasSize = newSize
                offset = clampOffset(offset, forScale: scale, in: newSize)
                emitCrosshair(size: newSize)
                emitMetersPerPoint(size: newSize)
            }
            .onChange(of: scale) { _ in
                persistViewport()
                emitMetersPerPoint(size: canvasSize)
            }
            .onChange(of: offset) { _ in
                persistViewport()
            }
            .onChange(of: map.id) { _ in
                highResTile = nil
                restoreSavedViewport()
                loadBasePdf()
            }
            .onChange(of: gpsState.geoPoint) { newGeo in
                guard isFollowingGps, let g = newGeo, map.transform.isGeoreferenced, canvasSize.width > 10 else { return }
                if let pt = map.transform.geoToPage(lat: g.latitude, lon: g.longitude),
                   pt.x >= -0.05 && pt.x <= 1.05 && pt.y >= -0.05 && pt.y <= 1.05 {
                    followPagePointPreservingScale(pt)
                }
            }
            .onChange(of: cameraJump) { req in
                guard let req, canvasSize.width > 10 else { return }
                jumpTo(pagePoint: req.targetPagePoint, targetZoom: req.targetZoom)
            }
            .onChange(of: zoomCommand) { cmd in
                guard let cmd, canvasSize.width > 10 else { return }
                applyZoomCommand(cmd)
            }
        }
    }

    // MARK: - Coordinate Mapping (Page <-> Screen)

    private func baseFittedRect(in size: CGSize) -> CGRect {
        let aspect: CGFloat
        if let img = baseImage, img.size.height > 0 {
            aspect = img.size.width / img.size.height
        } else {
            let pw = max(CGFloat(map.transform.pageWidthPt), 1)
            let ph = max(CGFloat(map.transform.pageHeightPt), 1)
            aspect = pw / ph
        }
        guard size.width > 0, size.height > 0 else { return .zero }
        let viewAspect = size.width / size.height
        let w: CGFloat
        let h: CGFloat
        if aspect > viewAspect {
            w = size.width
            h = size.width / aspect
        } else {
            h = size.height
            w = size.height * aspect
        }
        return CGRect(x: (size.width - w) / 2.0, y: (size.height - h) / 2.0, width: w, height: h)
    }

    private func pageToScreen(_ p: PagePoint, size: CGSize) -> CGPoint {
        let rect = baseFittedRect(in: size)
        let bx = rect.minX + CGFloat(p.x) * rect.width
        let by = rect.minY + CGFloat(p.y) * rect.height
        let cx = size.width / 2.0
        let cy = size.height / 2.0
        return CGPoint(
            x: cx + (bx - cx) * scale + offset.width,
            y: cy + (by - cy) * scale + offset.height
        )
    }

    private func screenToPage(_ s: CGPoint, size: CGSize) -> PagePoint {
        let rect = baseFittedRect(in: size)
        guard rect.width > 0, rect.height > 0 else { return PagePoint(x: 0.5, y: 0.5) }
        let cx = size.width / 2.0
        let cy = size.height / 2.0
        let bx = cx + (s.x - cx - offset.width) / scale
        let by = cy + (s.y - cy - offset.height) / scale
        return PagePoint(
            x: Double((bx - rect.minX) / rect.width),
            y: Double((by - rect.minY) / rect.height)
        )
    }

    private func geoToScreen(_ g: GeoPoint, size: CGSize) -> CGPoint? {
        guard let p = map.transform.geoToPage(lat: g.latitude, lon: g.longitude) else { return nil }
        return pageToScreen(p, size: size)
    }

    // MARK: - Canvas Rendering

    private func drawMap(context: inout GraphicsContext, size: CGSize) {
        let topLeft = pageToScreen(PagePoint(x: 0, y: 0), size: size)
        let botRight = pageToScreen(PagePoint(x: 1, y: 1), size: size)
        let pageDrawRect = CGRect(
            x: topLeft.x,
            y: topLeft.y,
            width: botRight.x - topLeft.x,
            height: botRight.y - topLeft.y
        )

        // Optional Bing Aerial Satellite Underlay (georeferenced behind GeoPDF/GeoTIFF)
        if showBingSatelliteUnderlay && map.transform.isGeoreferenced && size.width > 10 && size.height > 10 {
            let pMid = screenToPage(CGPoint(x: size.width * 0.5, y: size.height * 0.5), size: size)
            let pLeft = screenToPage(CGPoint(x: 0, y: size.height * 0.5), size: size)
            let pRight = screenToPage(CGPoint(x: size.width, y: size.height * 0.5), size: size)
            if let gMid = map.transform.pageToGeo(x: pMid.x, y: pMid.y),
               let gL = map.transform.pageToGeo(x: pLeft.x, y: pLeft.y),
               let gR = map.transform.pageToGeo(x: pRight.x, y: pRight.y),
               let tlGeo = map.transform.pageToGeo(x: screenToPage(.zero, size: size).x, y: screenToPage(.zero, size: size).y),
               let brGeo = map.transform.pageToGeo(x: screenToPage(CGPoint(x: size.width, y: size.height), size: size).x, y: screenToPage(CGPoint(x: size.width, y: size.height), size: size).y) {
                let mpp = max(0.15, GeoMath.distanceMeters(gL, gR) / Double(size.width))
                let cosLat = max(0.1, cos(gMid.latitude * .pi / 180.0))
                let estZ = min(max(Int(log2(156543.03392 * cosLat / mpp)), 5), 18)
                let maxIdx = (1 << estZ) - 1
                let (wx1, wy1) = ProjectionMath.latLonToWorldPixel(lat: max(tlGeo.latitude, brGeo.latitude), lon: min(tlGeo.longitude, brGeo.longitude), zoom: Double(estZ))
                let (wx2, wy2) = ProjectionMath.latLonToWorldPixel(lat: min(tlGeo.latitude, brGeo.latitude), lon: max(tlGeo.longitude, brGeo.longitude), zoom: Double(estZ))
                let txMin = min(max(Int(floor(wx1 / 256.0)), 0), maxIdx)
                let txMax = min(max(Int(floor(wx2 / 256.0)), txMin), min(txMin + 8, maxIdx))
                let tyMin = min(max(Int(floor(wy1 / 256.0)), 0), maxIdx)
                let tyMax = min(max(Int(floor(wy2 / 256.0)), tyMin), min(tyMin + 8, maxIdx))

                for ty in tyMin...tyMax {
                    for tx in txMin...txMax {
                        let nw = ProjectionMath.worldPixelToLatLon(worldX: Double(tx) * 256.0, worldY: Double(ty) * 256.0, zoom: Double(estZ))
                        let se = ProjectionMath.worldPixelToLatLon(worldX: Double(tx + 1) * 256.0, worldY: Double(ty + 1) * 256.0, zoom: Double(estZ))
                        if let sNw = geoToScreen(nw, size: size), let sSe = geoToScreen(se, size: size) {
                            let rect = CGRect(
                                x: min(sNw.x, sSe.x),
                                y: min(sNw.y, sSe.y),
                                width: max(1, abs(sSe.x - sNw.x) + 0.8),
                                height: max(1, abs(sSe.y - sNw.y) + 0.8)
                            )
                            if let img = bingTileManager.tile(style: .esriSatellite, z: estZ, x: tx, y: ty) {
                                context.draw(Image(uiImage: img), in: rect)
                            }
                        }
                    }
                }
            }
        }

        if let img = baseImage, rasterOpacity > 0.01 {
            context.drawLayer { layerCtx in
                layerCtx.opacity = rasterOpacity
                layerCtx.draw(Image(uiImage: img), in: pageDrawRect)
                if let tile = highResTile, scale > 1.65 {
                    let tTL = pageToScreen(PagePoint(x: tile.normRect.minX, y: tile.normRect.minY), size: size)
                    let tBR = pageToScreen(PagePoint(x: tile.normRect.maxX, y: tile.normRect.maxY), size: size)
                    let tileRect = CGRect(x: tTL.x, y: tTL.y, width: tBR.x - tTL.x, height: tBR.y - tTL.y)
                    layerCtx.draw(Image(uiImage: tile.image), in: tileRect)
                }
            }
        }

        // Optional QGIS Hillshade Relief overlay on GeoTIFF
        if let hs = hillshadeOverlay, hillshadeOpacity > 0.01 {
            context.drawLayer { hsCtx in
                hsCtx.opacity = hillshadeOpacity
                hsCtx.blendMode = .multiply
                hsCtx.draw(Image(uiImage: hs), in: pageDrawRect)
            }
        }

        // Night mode anti-glare dimming veil over bright PDF paper
        if isDark {
            context.fill(Path(pageDrawRect), with: .color(Color.black.opacity(0.28)))
        }

        // Vector & 3D-projected layers (rendered in Z-order bottom to top)
        if map.transform.isGeoreferenced {
            drawVectorLayers(context: &context, size: size)
        }

        // QGIS Digitized Features (Polygons, Polylines, Points)
        if showDigitizedFeatures && !digitizedFeatures.isEmpty && map.transform.isGeoreferenced {
            drawDigitizedFeatures(context: &context, size: size)
        }

        // Active QGIS Digitizing Draft Vertices (Rubber-band preview)
        if !digitizeDraftVertices.isEmpty && map.transform.isGeoreferenced {
            drawDigitizeDraft(context: &context, size: size)
        }

        // Measure polyline
        if measurePoints.count >= 1 && map.transform.isGeoreferenced {
            drawMeasureOverlay(context: &context, size: size)
        }

        // Unsafe Radius Zones (translucent red circle + dashed perimeter + center pin + label)
        if !hazardZones.isEmpty && map.transform.isGeoreferenced {
            drawHazardZones(context: &context, size: size)
        }

        // Stakeout line & pulsing target reticle
        if let target = stakeoutTarget, map.transform.isGeoreferenced {
            drawStakeoutOverlay(context: &context, size: size, target: target)
        }

        // User placemarks (with 42 proportional Avenza PNG icons)
        drawPlacemarks(context: &context, size: size)

        // Mouse Snapping magnet highlight ring
        if let snapPt = hoveredSnapScreenPt {
            let outer = Path(ellipseIn: CGRect(x: snapPt.x - 13, y: snapPt.y - 13, width: 26, height: 26))
            context.fill(outer, with: .color(Color(hex: 0x10B981, alpha: 0.25)))
            context.stroke(outer, with: .color(Color(hex: 0x10B981)), lineWidth: 2.2)
            let dot = Path(ellipseIn: CGRect(x: snapPt.x - 3.5, y: snapPt.y - 3.5, width: 7, height: 7))
            context.fill(dot, with: .color(Color(hex: 0x34D399)))
        }

        // Live GPS dot + accuracy halo
        if let gpsGeo = gpsState.geoPoint, let gpsPt = geoToScreen(gpsGeo, size: size) {
            drawGpsIndicator(context: &context, at: gpsPt, size: size)
        }

        // Center Crosshair when in Drop-Pin, Measure, Calibration, or Digitizing mode
        if toolMode != .normal {
            drawCrosshair(context: &context, size: size)
        }
    }

    private func emitMetersPerPoint(size: CGSize) {
        guard map.transform.isGeoreferenced, size.width > 20, size.height > 20 else {
            onMetersPerPointChanged?(nil)
            return
        }
        let p1 = screenToPage(CGPoint(x: size.width / 2 - 40, y: size.height / 2), size: size)
        let p2 = screenToPage(CGPoint(x: size.width / 2 + 40, y: size.height / 2), size: size)
        if let g1 = map.transform.pageToGeo(x: p1.x, y: p1.y),
           let g2 = map.transform.pageToGeo(x: p2.x, y: p2.y) {
            onMetersPerPointChanged?(GeoMath.distanceMeters(g1, g2) / 80.0)
        } else {
            onMetersPerPointChanged?(nil)
        }
    }

    private func drawHazardZones(context: inout GraphicsContext, size: CGSize) {
        for hz in hazardZones where hz.isEnabled {
            guard let c = hz.center, let cPt = geoToScreen(c, size: size) else { continue }
            let edgeGeo = GeoPoint(latitude: c.latitude + hz.radiusMeters / 111320.0, longitude: c.longitude)
            guard let ePt = geoToScreen(edgeGeo, size: size) else { continue }
            let rad = max(14.0, hypot(ePt.x - cPt.x, ePt.y - cPt.y))
            let circle = Path(ellipseIn: CGRect(x: cPt.x - rad, y: cPt.y - rad, width: rad * 2, height: rad * 2))
            context.fill(circle, with: .color(Color(hex: 0xDC2626, alpha: 0.22)))
            context.stroke(circle, with: .color(Color(hex: 0xEF4444)), style: StrokeStyle(lineWidth: 2.4, dash: [8, 6]))

            let pinOuter = Path(ellipseIn: CGRect(x: cPt.x - 5.5, y: cPt.y - 5.5, width: 11, height: 11))
            context.fill(pinOuter, with: .color(.white))
            let pinInner = Path(ellipseIn: CGRect(x: cPt.x - 3.5, y: cPt.y - 3.5, width: 7, height: 7))
            context.fill(pinInner, with: .color(Color(hex: 0xDC2626)))

            let rTxt = hz.radiusMeters < 1.0 ? String(format: "%.0f cm", hz.radiusMeters * 100.0) : "\(Int(hz.radiusMeters)) m"
            let lbl = Text("⚠ \(hz.name) (\(rTxt))").font(.system(size: 11, weight: .bold)).foregroundColor(.white)
            let res = context.resolve(lbl)
            let sz = res.measure(in: CGSize(width: 220, height: 22))
            let ly = max(32, cPt.y - rad - 12)
            let rect = CGRect(x: cPt.x - sz.width / 2 - 6, y: ly - sz.height / 2 - 2, width: sz.width + 12, height: sz.height + 4)
            context.fill(Path(roundedRect: rect, cornerRadius: 6), with: .color(Color(hex: 0xB91C1C, alpha: 0.90)))
            context.draw(res, at: CGPoint(x: cPt.x, y: ly), anchor: .center)
        }
    }

    private func drawVectorLayers(context: inout GraphicsContext, size: CGSize) {
        // Draw bottom-to-top so higher-listed layers in QGIS Layer Tree draw on top
        let orderedLayers = kmlLayers.reversed()
        let placemarkSourceIds = Set(placemarks.compactMap { $0.sourceLayerId })

        for layer in orderedLayers where layer.isVisible && layer.opacity > 0.01 {
            guard let features = layer.document?.features else { continue }
            let layerAlpha = layer.opacity
            let allowLayerLabels = showLabels && layer.showLabels
            let skipPurePoints = placemarkSourceIds.contains(layer.id)

            context.drawLayer { layerCtx in
                layerCtx.opacity = layerAlpha
                for feat in features {
                    if skipPurePoints && feat.isPurePoint { continue }
                    for geom in feat.geometries {
                        switch geom {
                        case .polygon(let outer, let inners):
                            var path = Path()
                            let outerPts = outer.compactMap { geoToScreen($0, size: size) }
                            if outerPts.count >= 3 {
                                path.move(to: outerPts[0])
                                for p in outerPts.dropFirst() { path.addLine(to: p) }
                                path.closeSubpath()
                            }
                            for ring in inners {
                                let pts = ring.compactMap { geoToScreen($0, size: size) }
                                if pts.count >= 3 {
                                    path.move(to: pts[0])
                                    for p in pts.dropFirst() { path.addLine(to: p) }
                                    path.closeSubpath()
                                }
                            }
                            if feat.style.polyFill {
                                layerCtx.fill(path, with: .color(Color(argb: feat.style.polyColorArgb)), style: FillStyle(eoFill: true))
                            }
                            if feat.style.polyOutline {
                                layerCtx.stroke(path, with: .color(Color(argb: feat.style.lineColorArgb)), lineWidth: max(1.0, min(feat.style.lineWidth, 6.0)))
                            }
                        case .lineString(let coords):
                            let pts = coords.compactMap { geoToScreen($0, size: size) }
                            if pts.count >= 2 {
                                var path = Path()
                                path.move(to: pts[0])
                                for p in pts.dropFirst() { path.addLine(to: p) }
                                layerCtx.stroke(path, with: .color(Color(argb: feat.style.lineColorArgb)), lineWidth: max(1.2, min(feat.style.lineWidth, 6.0)))
                                if allowLayerLabels && feat.attributes["_isIndexContour"] == "true", !feat.name.isEmpty {
                                    let mid = pts[pts.count / 2]
                                    if mid.x >= 0 && mid.x <= size.width && mid.y >= 0 && mid.y <= size.height {
                                        let lbl = Text(feat.name).font(.system(size: 9.5, weight: .bold)).foregroundColor(isDark ? Color(hex: 0xFDE68A) : Color(hex: 0x78350F))
                                        layerCtx.draw(lbl, at: CGPoint(x: mid.x, y: mid.y - 6), anchor: .bottom)
                                    }
                                }
                            }
                        case .point(let pt):
                            if let sp = geoToScreen(pt, size: size) {
                                let r: CGFloat = 4.5
                                let circle = Path(ellipseIn: CGRect(x: sp.x - r, y: sp.y - r, width: r * 2, height: r * 2))
                                layerCtx.fill(circle, with: .color(Color(argb: feat.style.iconColorArgb)))
                                layerCtx.stroke(circle, with: .color(.white), lineWidth: 1.2)
                                if allowLayerLabels && !feat.name.isEmpty {
                                    let label = Text(feat.name).font(.system(size: 10, weight: .semibold)).foregroundColor(isDark ? .white : Color(hex: 0x0F172A))
                                    layerCtx.draw(label, at: CGPoint(x: sp.x, y: sp.y - 11), anchor: .bottom)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func drawPlacemarks(context: inout GraphicsContext, size: CGSize) {
        let hiddenLayerIds = Set(kmlLayers.filter { !$0.isVisible }.map { $0.id })
        let mutedLabelLayerIds = Set(kmlLayers.filter { !$0.showLabels }.map { $0.id })

        for pm in placemarks {
            if let srcId = pm.sourceLayerId, hiddenLayerIds.contains(srcId) { continue }
            let screenPt: CGPoint?
            if map.transform.isGeoreferenced,
               let sp = geoToScreen(GeoPoint(latitude: pm.latitude, longitude: pm.longitude), size: size) {
                screenPt = sp
            } else if let px = pm.pageX, let py = pm.pageY {
                screenPt = pageToScreen(PagePoint(x: px, y: py), size: size)
            } else {
                screenPt = nil
            }
            guard let origSp = screenPt else { continue }
            let isDraggingThis = (draggingPlacemark?.id == pm.id && dragPinScreenPos != nil)
            let sp = isDraggingThis ? dragPinScreenPos! : origSp
            guard sp.x >= -60, sp.x <= size.width + 60, sp.y >= -60, sp.y <= size.height + 60 else { continue }

            let isSelected = (pm.id == selectedPlacemarkId) || isDraggingThis
            let sym = AvenzaSymbolCatalog.byId(pm.symbolId)
            let iconBaseHeight: CGFloat = isSelected ? 42 : 34

            if isDraggingThis {
                let ring = Path(ellipseIn: CGRect(x: sp.x - 18, y: sp.y - 18, width: 36, height: 36))
                context.fill(ring, with: .color(Color(hex: 0x10B981, alpha: 0.30)))
                context.stroke(ring, with: .color(Color(hex: 0x10B981)), lineWidth: 2.2)
            } else if isSelected {
                let halo = Path(ellipseIn: CGRect(x: sp.x - 16, y: sp.y - 16, width: 32, height: 32))
                context.fill(halo, with: .color(AMMTheme.amberAccent.opacity(0.32)))
                context.stroke(halo, with: .color(AMMTheme.amberAccent), lineWidth: 2)
            }

            var renderedHalfHeight: CGFloat = iconBaseHeight / 2
            if let uiImg = AvenzaIconCache.shared.image(for: sym.id) {
                let aspect = (uiImg.size.height > 0) ? (uiImg.size.width / uiImg.size.height) : 1.0
                let drawRect: CGRect
                switch sym.anchor {
                case .bottomCenter:
                    let drawH = iconBaseHeight
                    let drawW = iconBaseHeight * aspect
                    drawRect = CGRect(x: sp.x - drawW / 2, y: sp.y - drawH, width: drawW, height: drawH)
                    renderedHalfHeight = 0
                case .center:
                    let maxDim: CGFloat = isSelected ? 36 : 28
                    let drawW = aspect >= 1 ? maxDim : maxDim * aspect
                    let drawH = aspect >= 1 ? maxDim / aspect : maxDim
                    drawRect = CGRect(x: sp.x - drawW / 2, y: sp.y - drawH / 2, width: drawW, height: drawH)
                    renderedHalfHeight = drawH / 2
                }
                context.draw(Image(uiImage: uiImg), in: drawRect)
            } else {
                let r: CGFloat = isSelected ? 10 : 8
                let circle = Path(ellipseIn: CGRect(x: sp.x - r, y: sp.y - r, width: r * 2, height: r * 2))
                context.fill(circle, with: .color(Color(hexString: pm.colorHex)))
                context.stroke(circle, with: .color(.white), lineWidth: 2)
                renderedHalfHeight = r
            }

            // Crisp pill label under pin (honoring global & per-layer label toggle)
            let layerAllowsLabel = pm.sourceLayerId.map { !mutedLabelLayerIds.contains($0) } ?? true
            if showLabels && layerAllowsLabel && !pm.title.isEmpty {
                let labelY = (sym.anchor == .bottomCenter) ? (sp.y + 9) : (sp.y + renderedHalfHeight + 9)
                let displayLabel = pm.collabUpdatedBy.isEmpty ? pm.title : "\(pm.title) (\(pm.collabUpdatedBy))"
                let labelText = Text(displayLabel)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundColor(.white)
                let resolved = context.resolve(labelText)
                let tSize = resolved.measure(in: CGSize(width: 150, height: 22))
                let pillRect = CGRect(
                    x: sp.x - tSize.width / 2 - 5,
                    y: labelY - tSize.height / 2 - 2,
                    width: tSize.width + 10,
                    height: tSize.height + 4
                )
                context.fill(
                    Path(roundedRect: pillRect, cornerRadius: 5),
                    with: .color(Color.black.opacity(isSelected ? 0.85 : 0.68))
                )
                context.draw(resolved, at: CGPoint(x: sp.x, y: labelY), anchor: .center)
            }
        }
    }

    private func drawGpsIndicator(context: inout GraphicsContext, at pt: CGPoint, size: CGSize) {
        if let acc = gpsState.accuracyMeters, let mPerNorm = map.transform.metersPerNormX(), mPerNorm > 0 {
            let normRadius = acc / mPerNorm
            let rect = baseFittedRect(in: size)
            let pxRadius = min(max(CGFloat(normRadius) * rect.width * scale, 14), 160)
            let accPath = Path(ellipseIn: CGRect(x: pt.x - pxRadius, y: pt.y - pxRadius, width: pxRadius * 2, height: pxRadius * 2))
            context.fill(accPath, with: .color(Color(hex: 0x3B82F6, alpha: 0.16)))
            context.stroke(accPath, with: .color(Color(hex: 0x3B82F6, alpha: 0.48)), lineWidth: 1.2)
        }
        // Directional Compass Flashlight Beam (cahaya sorot mengikuti kompas)
        if let heading = gpsState.bearing, heading.isFinite {
            let beamR: CGFloat = 52
            let halfSweep = 29.0
            var cone = Path()
            cone.move(to: pt)
            cone.addArc(
                center: pt,
                radius: beamR,
                startAngle: .degrees(heading - 90.0 - halfSweep),
                endAngle: .degrees(heading - 90.0 + halfSweep),
                clockwise: false
            )
            cone.closeSubpath()
            context.fill(
                cone,
                with: .radialGradient(
                    Gradient(colors: [
                        Color(hex: 0x38BDF8, alpha: 0.72),
                        Color(hex: 0x2563EB, alpha: 0.36),
                        Color(hex: 0x2563EB, alpha: 0.0)
                    ]),
                    center: pt,
                    startRadius: 2,
                    endRadius: beamR
                )
            )
        }
        let outer = Path(ellipseIn: CGRect(x: pt.x - 10, y: pt.y - 10, width: 20, height: 20))
        context.fill(outer, with: .color(.white))
        let inner = Path(ellipseIn: CGRect(x: pt.x - 7, y: pt.y - 7, width: 14, height: 14))
        context.fill(inner, with: .color(Color(hex: 0x2563EB)))
        let gleam = Path(ellipseIn: CGRect(x: pt.x - 4, y: pt.y - 4, width: 4.5, height: 4.5))
        context.fill(gleam, with: .color(Color(hex: 0x93C5FD, alpha: 0.75)))
    }

    private func drawStakeoutOverlay(context: inout GraphicsContext, size: CGSize, target: StakeoutTarget) {
        guard let targetPt = geoToScreen(target.geoPoint, size: size) else { return }
        let originGeo = gpsState.geoPoint ?? map.transform.pageToGeo(
            x: screenToPage(CGPoint(x: size.width / 2, y: size.height / 2), size: size).x,
            y: screenToPage(CGPoint(x: size.width / 2, y: size.height / 2), size: size).y
        )
        if let orig = originGeo, let origPt = geoToScreen(orig, size: size) {
            var line = Path()
            line.move(to: origPt)
            line.addLine(to: targetPt)
            context.stroke(
                line,
                with: .color(AMMTheme.stakeoutOrange),
                style: StrokeStyle(lineWidth: 2.5, dash: [8, 6])
            )
        }

        // Target concentric reticle
        for r in [18.0, 10.0] {
            let c = Path(ellipseIn: CGRect(x: targetPt.x - r, y: targetPt.y - r, width: r * 2, height: r * 2))
            context.stroke(c, with: .color(AMMTheme.stakeoutOrange), lineWidth: r == 18 ? 2.5 : 1.6)
        }
        var cross = Path()
        cross.move(to: CGPoint(x: targetPt.x - 24, y: targetPt.y))
        cross.addLine(to: CGPoint(x: targetPt.x + 24, y: targetPt.y))
        cross.move(to: CGPoint(x: targetPt.x, y: targetPt.y - 24))
        cross.addLine(to: CGPoint(x: targetPt.x, y: targetPt.y + 24))
        context.stroke(cross, with: .color(AMMTheme.stakeoutOrange), lineWidth: 2)

        let dot = Path(ellipseIn: CGRect(x: targetPt.x - 3.5, y: targetPt.y - 3.5, width: 7, height: 7))
        context.fill(dot, with: .color(.white))
    }

    private func drawDigitizedFeatures(context: inout GraphicsContext, size: CGSize) {
        for feat in digitizedFeatures {
            let pts = feat.coordinates.compactMap { geoToScreen($0, size: size) }
            guard !pts.isEmpty else { continue }
            let strokeColor = Color(hexString: feat.strokeColorHex)
            let fillColor = Color(hexString: feat.fillColorHex).opacity(feat.fillOpacity)
            let lw = CGFloat(max(1.5, min(feat.lineWidth, 8.0)))

            switch feat.geometryType {
            case .polygon:
                if pts.count >= 3 {
                    var path = Path()
                    path.move(to: pts[0])
                    for p in pts.dropFirst() { path.addLine(to: p) }
                    path.closeSubpath()
                    context.fill(path, with: .color(fillColor))
                    context.stroke(path, with: .color(strokeColor), lineWidth: lw)

                    // Vertex ticks + centroid label
                    let cx = pts.map(\.x).reduce(0, +) / CGFloat(pts.count)
                    let cy = pts.map(\.y).reduce(0, +) / CGFloat(pts.count)
                    drawDigitizedLabel(context: &context, text: feat.title, at: CGPoint(x: cx, y: cy), accent: strokeColor)
                }
            case .polyline:
                if pts.count >= 2 {
                    var path = Path()
                    path.move(to: pts[0])
                    for p in pts.dropFirst() { path.addLine(to: p) }
                    context.stroke(path, with: .color(strokeColor), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
                    for p in [pts.first!, pts.last!] {
                        let dot = Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
                        context.fill(dot, with: .color(strokeColor))
                        context.stroke(dot, with: .color(.white), lineWidth: 1.5)
                    }
                    let mid = pts[pts.count / 2]
                    drawDigitizedLabel(context: &context, text: feat.title, at: CGPoint(x: mid.x, y: mid.y - 12), accent: strokeColor)
                }
            case .point:
                let sp = pts[0]
                var diamond = Path()
                diamond.move(to: CGPoint(x: sp.x, y: sp.y - 9))
                diamond.addLine(to: CGPoint(x: sp.x + 9, y: sp.y))
                diamond.addLine(to: CGPoint(x: sp.x, y: sp.y + 9))
                diamond.addLine(to: CGPoint(x: sp.x - 9, y: sp.y))
                diamond.closeSubpath()
                context.fill(diamond, with: .color(strokeColor))
                context.stroke(diamond, with: .color(.white), lineWidth: 2)
                drawDigitizedLabel(context: &context, text: feat.title, at: CGPoint(x: sp.x, y: sp.y + 18), accent: strokeColor)
            }
        }
    }

    private func drawDigitizedLabel(context: inout GraphicsContext, text: String, at point: CGPoint, accent: Color) {
        guard showLabels, !text.isEmpty else { return }
        let labelText = Text(text)
            .font(.system(size: 10.5, weight: .bold))
            .foregroundColor(.white)
        let resolved = context.resolve(labelText)
        let tSize = resolved.measure(in: CGSize(width: 160, height: 20))
        let pillRect = CGRect(
            x: point.x - tSize.width / 2 - 6,
            y: point.y - tSize.height / 2 - 2,
            width: tSize.width + 12,
            height: tSize.height + 4
        )
        context.fill(Path(roundedRect: pillRect, cornerRadius: 5), with: .color(Color(hex: 0x0F172A, alpha: 0.82)))
        context.stroke(Path(roundedRect: pillRect, cornerRadius: 5), with: .color(accent.opacity(0.9)), lineWidth: 1)
        context.draw(resolved, at: point, anchor: .center)
    }

    private func drawDigitizeDraft(context: inout GraphicsContext, size: CGSize) {
        let pts = digitizeDraftVertices.compactMap { geoToScreen($0, size: size) }
        guard !pts.isEmpty else { return }
        let activeColor = Color(hex: 0x10B981)

        if toolMode == .digitizePolygon && pts.count >= 3 {
            var poly = Path()
            poly.move(to: pts[0])
            for p in pts.dropFirst() { poly.addLine(to: p) }
            poly.closeSubpath()
            context.fill(poly, with: .color(activeColor.opacity(0.22)))
            context.stroke(poly, with: .color(activeColor), style: StrokeStyle(lineWidth: 2.5, dash: [6, 4]))
        } else if pts.count >= 2 {
            var line = Path()
            line.move(to: pts[0])
            for p in pts.dropFirst() { line.addLine(to: p) }
            context.stroke(line, with: .color(activeColor), style: StrokeStyle(lineWidth: 2.8, dash: [6, 4]))
        }

        for (idx, p) in pts.enumerated() {
            let dot = Path(ellipseIn: CGRect(x: p.x - 7, y: p.y - 7, width: 14, height: 14))
            context.fill(dot, with: .color(idx == 0 ? Color(hex: 0xF59E0B) : activeColor))
            context.stroke(dot, with: .color(.white), lineWidth: 2)
            let num = Text("\(idx + 1)").font(.system(size: 8.5, weight: .bold)).foregroundColor(.white)
            context.draw(num, at: p, anchor: .center)
        }
    }

    private func drawMeasureOverlay(context: inout GraphicsContext, size: CGSize) {
        let pts = measurePoints.compactMap { geoToScreen($0, size: size) }
        guard !pts.isEmpty else { return }
        if pts.count >= 2 {
            var path = Path()
            path.move(to: pts[0])
            for p in pts.dropFirst() { path.addLine(to: p) }
            context.stroke(path, with: .color(AMMTheme.amberAccent), style: StrokeStyle(lineWidth: 3, dash: [7, 5]))
        }
        for p in pts {
            let dot = Path(ellipseIn: CGRect(x: p.x - 5.5, y: p.y - 5.5, width: 11, height: 11))
            context.fill(dot, with: .color(AMMTheme.amberAccent))
            context.stroke(dot, with: .color(.white), lineWidth: 2)
        }
    }

    private func drawCrosshair(context: inout GraphicsContext, size: CGSize) {
        let cx = size.width / 2.0
        let cy = size.height / 2.0
        let col: Color
        if toolMode == .calibratePoint1 || toolMode == .calibratePoint2 {
            col = Color(hex: 0x38BDF8)
        } else if toolMode.isDigitizing {
            col = Color(hex: 0x10B981)
        } else {
            col = AMMTheme.amberAccent
        }
        var p = Path()
        p.move(to: CGPoint(x: cx - 22, y: cy))
        p.addLine(to: CGPoint(x: cx + 22, y: cy))
        p.move(to: CGPoint(x: cx, y: cy - 22))
        p.addLine(to: CGPoint(x: cx, y: cy + 22))
        context.stroke(p, with: .color(col), lineWidth: 2.2)
        let ring = Path(ellipseIn: CGRect(x: cx - 10, y: cy - 10, width: 20, height: 20))
        context.stroke(ring, with: .color(col), lineWidth: 2)
    }

    // MARK: - Gestures (Strict Pinch/Drag Mutex + Bounds Clamping — Zero Blank-Black Zoom Jumps!)

    private func clampOffset(_ raw: CGSize, forScale targetScale: CGFloat, in size: CGSize) -> CGSize {
        guard raw.width.isFinite, raw.height.isFinite, targetScale.isFinite, size.width > 10, size.height > 10 else {
            return .zero
        }
        let rect = baseFittedRect(in: size)
        let maxX = max(size.width * 0.28, rect.width * targetScale * 0.56 + size.width * 0.12)
        let maxY = max(size.height * 0.28, rect.height * targetScale * 0.56 + size.height * 0.12)
        return CGSize(
            width: min(max(raw.width, -maxX), maxX),
            height: min(max(raw.height, -maxY), maxY)
        )
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard !isTouchLocked, draggingPlacemark == nil, !isPinching, pinchStartScale == nil else { return }
                if dragStartOffset == nil {
                    dragStartOffset = offset
                    onUserManualPan?()
                }
                let base = dragStartOffset ?? .zero
                let raw = CGSize(
                    width: base.width + value.translation.width,
                    height: base.height + value.translation.height
                )
                offset = clampOffset(raw, forScale: scale, in: canvasSize)
                emitCrosshair(size: canvasSize)
            }
            .onEnded { _ in
                dragStartOffset = nil
                guard !isTouchLocked, draggingPlacemark == nil, !isPinching else { return }
                scheduleHighResTileRender()
            }
    }

    private var magnificationGesture: some Gesture {
        MagnificationGesture()
            .onChanged { mag in
                guard !isTouchLocked, mag.isFinite, mag > 0.05 else { return }
                if pinchStartScale == nil {
                    isPinching = true
                    dragStartOffset = nil // Prevent simultaneous 1-finger drag from clobbering offset on pinch end!
                    pinchStartScale = scale
                    pinchStartOffset = offset
                }
                let startS = pinchStartScale ?? 1.0
                let startO = pinchStartOffset ?? .zero
                let safeMag = min(max(mag, 0.25), 4.0)
                let newS = min(max(startS * safeMag, minScale), maxScale)
                let ratio = newS / max(startS, 0.001)
                scale = newS
                offset = clampOffset(
                    CGSize(width: startO.width * ratio, height: startO.height * ratio),
                    forScale: newS,
                    in: canvasSize
                )
                emitCrosshair(size: canvasSize)
                onZoomChanged?(Double(scale))
            }
            .onEnded { _ in
                pinchStartScale = nil
                pinchStartOffset = nil
                dragStartOffset = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    isPinching = false
                }
                scheduleHighResTileRender()
            }
    }

    private var doubleTapGesture: some Gesture {
        SpatialTapGesture(count: 2)
            .onEnded { value in
                guard !isTouchLocked else { return }
                if toolMode.isDigitizing { return }
                let nextScale = min(scale * 2.0, maxScale)
                zoomAround(point: value.location, toScale: nextScale)
            }
    }

    private var singleTapGesture: some Gesture {
        SpatialTapGesture(count: 1)
            .onEnded { value in
                guard !isTouchLocked else { return }
                handleTap(at: value.location)
            }
    }

    private var longPressGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.45)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                guard !isTouchLocked, !isPinching, toolMode == .normal else { return }
                if case .second(true, let drag?) = value {
                    if draggingPlacemark == nil {
                        if let hit = hitTestPlacemark(at: drag.startLocation) {
                            draggingPlacemark = hit
                            dragPinScreenPos = drag.location
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        }
                    } else {
                        dragPinScreenPos = drag.location
                    }
                }
            }
            .onEnded { value in
                if let pm = draggingPlacemark, let pos = dragPinScreenPos {
                    draggingPlacemark = nil
                    dragPinScreenPos = nil
                    let pp = screenToPage(pos, size: canvasSize)
                    onPlacemarkMoved?(pm, pp)
                    return
                }
                draggingPlacemark = nil
                dragPinScreenPos = nil
                if case .second(true, let drag) = value {
                    let loc = drag?.location ?? CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
                    let pp = screenToPage(loc, size: canvasSize)
                    let gp = map.transform.pageToGeo(x: pp.x, y: pp.y)
                    onLongPressPoint(gp, pp)
                }
            }
    }

    private func hitTestPlacemark(at loc: CGPoint) -> UserPlacemark? {
        let hiddenLayerIds = Set(kmlLayers.filter { !$0.isVisible }.map { $0.id })
        var bestPm: UserPlacemark? = nil
        var bestDist: CGFloat = 38.0
        for pm in placemarks {
            if let srcId = pm.sourceLayerId, hiddenLayerIds.contains(srcId) { continue }
            let sp: CGPoint?
            if map.transform.isGeoreferenced {
                sp = geoToScreen(GeoPoint(latitude: pm.latitude, longitude: pm.longitude), size: canvasSize)
            } else if let px = pm.pageX, let py = pm.pageY {
                sp = pageToScreen(PagePoint(x: px, y: py), size: canvasSize)
            } else {
                sp = nil
            }
            guard let pt = sp else { continue }
            let d = hypot(pt.x - loc.x, pt.y - loc.y)
            if d < bestDist {
                bestDist = d
                bestPm = pm
            }
        }
        return bestPm
    }

    private func handleTap(at loc: CGPoint) {
        let pp = screenToPage(loc, size: canvasSize)
        switch toolMode {
        case .calibratePoint1, .calibratePoint2:
            onCalibrateTap(pp)
            return
        case .measureDistance:
            if let g = map.transform.pageToGeo(x: pp.x, y: pp.y) {
                onMeasureTap(g)
            }
            return
        case .digitizePoint, .digitizeLine, .digitizePolygon:
            if let g = map.transform.pageToGeo(x: pp.x, y: pp.y) {
                onDigitizeTapGeo?(g)
            }
            return
        case .dropPinCrosshair:
            return
        case .normal:
            break
        }

        // Hit-test placemarks (34pt radius)
        let hiddenLayerIds = Set(kmlLayers.filter { !$0.isVisible }.map { $0.id })
        var bestPm: UserPlacemark?
        var bestDist: CGFloat = 34.0
        for pm in placemarks {
            if let src = pm.sourceLayerId, hiddenLayerIds.contains(src) { continue }
            let sp: CGPoint?
            if map.transform.isGeoreferenced {
                sp = geoToScreen(GeoPoint(latitude: pm.latitude, longitude: pm.longitude), size: canvasSize)
            } else if let px = pm.pageX, let py = pm.pageY {
                sp = pageToScreen(PagePoint(x: px, y: py), size: canvasSize)
            } else {
                sp = nil
            }
            if let sp {
                let d = hypot(sp.x - loc.x, sp.y - loc.y)
                if d < bestDist {
                    bestDist = d
                    bestPm = pm
                }
            }
        }
        if let hit = bestPm {
            onPlacemarkTapped(hit)
            return
        }

        // Hit-test QGIS digitized features
        if showDigitizedFeatures && map.transform.isGeoreferenced {
            for feat in digitizedFeatures {
                let pts = feat.coordinates.compactMap { geoToScreen($0, size: canvasSize) }
                if pts.contains(where: { hypot($0.x - loc.x, $0.y - loc.y) < 26.0 }) {
                    onDigitizedFeatureTapped?(feat)
                    return
                }
                if feat.geometryType == .polygon && pts.count >= 3 {
                    let cx = pts.map(\.x).reduce(0, +) / CGFloat(pts.count)
                    let cy = pts.map(\.y).reduce(0, +) / CGFloat(pts.count)
                    if hypot(cx - loc.x, cy - loc.y) < 32.0 {
                        onDigitizedFeatureTapped?(feat)
                        return
                    }
                }
            }
        }

        // Hit-test KML/DXF/GPKG/SHP/CSV/Vulcan point features
        if map.transform.isGeoreferenced {
            for layer in kmlLayers where layer.isVisible {
                for feat in layer.document?.features ?? [] {
                    if let g = feat.primaryGeoPoint(), let sp = geoToScreen(g, size: canvasSize) {
                        if hypot(sp.x - loc.x, sp.y - loc.y) < 28.0 {
                            onKmlFeatureTapped(feat)
                            return
                        }
                    }
                }
            }
        }
    }

    // MARK: - Camera & Sharp Vector Tile Rendering

    private func zoomAround(point: CGPoint, toScale newScale: CGFloat) {
        let clamped = min(max(newScale, minScale), maxScale)
        let ratio = clamped / max(scale, 0.001)
        let cx = canvasSize.width / 2.0
        let cy = canvasSize.height / 2.0
        let dx = point.x - cx
        let dy = point.y - cy
        withAnimation(.easeOut(duration: 0.2)) {
            scale = clamped
            offset = clampOffset(
                CGSize(
                    width: dx - (dx - offset.width) * ratio,
                    height: dy - (dy - offset.height) * ratio
                ),
                forScale: clamped,
                in: canvasSize
            )
        }
        onZoomChanged?(Double(clamped))
        emitCrosshair(size: canvasSize)
        scheduleHighResTileRender()
    }

    private func applyZoomCommand(_ cmd: MapZoomCommand) {
        let center = CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
        switch cmd.action {
        case .zoomIn:
            zoomAround(point: center, toScale: scale * 1.55)
        case .zoomOut:
            zoomAround(point: center, toScale: scale / 1.55)
        case .reset:
            withAnimation(.easeOut(duration: 0.25)) {
                scale = 1.0
                offset = .zero
            }
            highResTile = nil
            onZoomChanged?(1.0)
            emitCrosshair(size: canvasSize)
        }
    }

    private func jumpTo(pagePoint: PagePoint, targetZoom: CGFloat?) {
        let desired = targetZoom.map { max(scale, $0) } ?? scale
        let newScale = min(max(desired, minScale), maxScale)
        let rect = baseFittedRect(in: canvasSize)
        let bx = rect.minX + CGFloat(pagePoint.x) * rect.width
        let by = rect.minY + CGFloat(pagePoint.y) * rect.height
        let cx = canvasSize.width / 2.0
        let cy = canvasSize.height / 2.0
        withAnimation(.easeInOut(duration: 0.3)) {
            scale = newScale
            offset = clampOffset(
                CGSize(width: -(bx - cx) * newScale, height: -(by - cy) * newScale),
                forScale: newScale,
                in: canvasSize
            )
        }
        onZoomChanged?(Double(newScale))
        emitCrosshair(size: canvasSize)
        scheduleHighResTileRender()
    }

    private func emitCrosshair(size: CGSize) {
        guard size.width > 10, size.height > 10 else { return }
        let pp = screenToPage(CGPoint(x: size.width / 2, y: size.height / 2), size: size)
        let gp = map.transform.pageToGeo(x: pp.x, y: pp.y)
        onCrosshairChanged(gp, pp)
    }

    private func followPagePointPreservingScale(_ pagePoint: PagePoint) {
        let rect = baseFittedRect(in: canvasSize)
        let bx = rect.minX + CGFloat(pagePoint.x) * rect.width
        let by = rect.minY + CGFloat(pagePoint.y) * rect.height
        let cx = canvasSize.width / 2.0
        let cy = canvasSize.height / 2.0
        withAnimation(.easeOut(duration: 0.25)) {
            offset = clampOffset(
                CGSize(width: -(bx - cx) * scale, height: -(by - cy) * scale),
                forScale: scale,
                in: canvasSize
            )
        }
        emitCrosshair(size: canvasSize)
        scheduleHighResTileRender()
    }

    private func persistViewport() {
        let d = UserDefaults.standard
        let id = map.id
        d.set(Double(scale), forKey: "amm_pdf_scale_\(id)")
        d.set(Double(offset.width), forKey: "amm_pdf_offx_\(id)")
        d.set(Double(offset.height), forKey: "amm_pdf_offy_\(id)")
    }

    private func restoreSavedViewport() {
        let d = UserDefaults.standard
        let id = map.id
        let savedScale = d.double(forKey: "amm_pdf_scale_\(id)")
        if savedScale >= Double(minScale) && savedScale <= Double(maxScale) {
            scale = CGFloat(savedScale)
            let ox = d.double(forKey: "amm_pdf_offx_\(id)")
            let oy = d.double(forKey: "amm_pdf_offy_\(id)")
            offset = clampOffset(CGSize(width: ox, height: oy), forScale: scale, in: canvasSize)
        } else {
            scale = 1.0
            offset = .zero
        }
    }

    private func cachedBaseImageURL(for mapId: String) -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
        let dir = caches.appendingPathComponent("pdf_base_cache", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("\(mapId).jpg")
    }

    private func loadBasePdf() {
        let mapId = map.id
        let path = map.filePath
        let cacheURL = cachedBaseImageURL(for: mapId)

        // Instant Resume Path: decode pre-rendered base JPEG synchronously (~15ms) so reopening NEVER shows "Merender GeoPDF..."!
        if FileManager.default.fileExists(atPath: cacheURL.path),
           let cachedImg = UIImage(contentsOfFile: cacheURL.path) {
            baseImage = cachedImg
            emitCrosshair(size: canvasSize)
            if scale > 1.75 {
                scheduleHighResTileRender()
            }
            return
        }

        // First-time open path: render base page and persist JPEG cache for instant future launches
        baseImage = nil
        Task.detached(priority: .userInitiated) {
            let img = MapRepository.renderPdfBaseImage(pdfPath: path, maxDimension: 2048)
            if let img, let jpeg = img.jpegData(compressionQuality: 0.90) {
                try? jpeg.write(to: cacheURL, options: .atomic)
            }
            await MainActor.run {
                baseImage = img
                emitCrosshair(size: canvasSize)
                if scale > 1.75 {
                    scheduleHighResTileRender()
                }
            }
        }
    }

    private func scheduleHighResTileRender() {
        tileRenderTask?.cancel()
        guard scale > 1.75, canvasSize.width > 10, canvasSize.height > 10 else {
            if scale <= 1.65 { highResTile = nil }
            return
        }
        let path = map.filePath
        let tl = screenToPage(CGPoint(x: 0, y: 0), size: canvasSize)
        let br = screenToPage(CGPoint(x: canvasSize.width, y: canvasSize.height), size: canvasSize)

        let minX = max(0.0, min(tl.x, br.x) - 0.02)
        let minY = max(0.0, min(tl.y, br.y) - 0.02)
        let maxX = min(1.0, max(tl.x, br.x) + 0.02)
        let maxY = min(1.0, max(tl.y, br.y) + 0.02)
        guard maxX - minX > 0.002, maxY - minY > 0.002 else { return }

        let cropRect = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
        let screenScale = UIScreen.main.scale
        let pixelSize = CGSize(
            width: min(canvasSize.width * screenScale * 1.15, 2048),
            height: min(canvasSize.height * screenScale * 1.15, 2048)
        )

        tileRenderTask = Task.detached(priority: .userInitiated) {
            try? await Task.sleep(nanoseconds: 140_000_000)
            guard !Task.isCancelled else { return }
            if let tileImg = MapRepository.renderPdfViewportTile(pdfPath: path, cropNormRect: cropRect, outputPixelSize: pixelSize) {
                guard !Task.isCancelled else { return }
                await MainActor.run {
                    highResTile = HighResPdfTile(image: tileImg, normRect: cropRect)
                }
            }
        }
    }
}
