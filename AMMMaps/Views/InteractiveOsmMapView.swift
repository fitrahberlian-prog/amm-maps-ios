import SwiftUI
import UIKit

/// Interactive OpenStreetMap / OpenTopoMap / Esri Satellite canvas with automatic
/// offline disk tile caching, KML/KMZ/DXF vector rendering, 42 Avenza icons, GPS & Stakeout.
struct InteractiveOsmMapView: View {
    let map: PdfMapRecord
    let basemapStyle: OsmBasemapStyle
    let placemarks: [UserPlacemark]
    let kmlLayers: [KmlLayerRecord]
    let gpsState: GpsLocationState
    let toolMode: MapToolMode
    let measurePoints: [GeoPoint]
    let selectedPlacemarkId: String?
    let stakeoutTarget: StakeoutTarget?
    let jumpRequest: OsmJumpRequest?
    let zoomCommand: MapZoomCommand?
    let isDark: Bool

    var digitizedFeatures: [DigitizedFeature] = []
    var showDigitizedFeatures: Bool = true
    var digitizeDraftVertices: [GeoPoint] = []
    var showLabels: Bool = true
    var hazardZones: [HazardZone] = []
    var mouseSnappingEnabled: Bool = false
    var pencilFreehandEnabled: Bool = false
    var isTouchLocked: Bool = false
    var isFollowingGps: Bool = false

    let onCrosshairChanged: (GeoPoint) -> Void
    let onPlacemarkTapped: (UserPlacemark) -> Void
    let onKmlFeatureTapped: (KmlFeature) -> Void
    let onLongPressGeo: (GeoPoint) -> Void
    let onMeasureTapGeo: (GeoPoint) -> Void
    var onDigitizeTapGeo: ((GeoPoint) -> Void)? = nil
    var onDigitizedFeatureTapped: ((DigitizedFeature) -> Void)? = nil
    var onZoomChanged: ((Double) -> Void)? = nil
    var onPlacemarkMoved: ((UserPlacemark, GeoPoint) -> Void)? = nil
    var onMetersPerPointChanged: ((Double?) -> Void)? = nil
    var snapCandidateProvider: ((GeoPoint) -> GeoPoint?)? = nil
    var onMouseSnapTapGeo: ((GeoPoint) -> Void)? = nil
    var onPencilFreehandCompleted: (([GeoPoint]) -> Void)? = nil
    var onUserManualPan: (() -> Void)? = nil

    @ObservedObject private var tileManager = OsmTileManager.shared

    @State private var centerLat: Double = -2.5489
    @State private var centerLon: Double = 118.0149
    @State private var zoom: Double = 5.5
    @State private var dragStartWorldCenter: (Double, Double)? = nil
    @State private var pinchStartZoom: Double? = nil
    @State private var isPinching: Bool = false
    @State private var canvasSize: CGSize = .zero
    @State private var didInitialize = false
    @State private var draggingPlacemark: UserPlacemark? = nil
    @State private var dragPinScreenPos: CGPoint? = nil
    @State private var hoveredSnapScreenPt: CGPoint? = nil

    private let minZoom: Double = 3.0

    private var isInteractiveDrawingMode: Bool {
        toolMode == .digitizePoint || toolMode == .digitizeLine || toolMode == .digitizePolygon || toolMode == .measureDistance
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                AMMTheme.mapCanvas(isDark: isDark)

                // Observe tileManager.revision to refresh Canvas as tiles finish downloading
                Canvas { context, size in
                    _ = tileManager.revision
                    drawOsmCanvas(context: &context, size: size)
                }
                .contentShape(Rectangle())
                .gesture(dragGesture)
                .simultaneousGesture(magnificationGesture)
                .simultaneousGesture(doubleTapGesture)
                .simultaneousGesture(singleTapGesture)
                .simultaneousGesture(longPressGesture)

                if mouseSnappingEnabled && isInteractiveDrawingMode {
                    MousePointerInputTracker(
                        isActive: true,
                        onMouseHover: { screenPt in
                            guard let pt = screenPt else {
                                hoveredSnapScreenPt = nil
                                return
                            }
                            let g = screenToGeo(pt, size: canvasSize)
                            if let snapped = snapCandidateProvider?(g) {
                                hoveredSnapScreenPt = geoToScreen(snapped, size: canvasSize)
                            } else {
                                hoveredSnapScreenPt = nil
                            }
                        },
                        onMouseClick: { screenPt in
                            onMouseSnapTapGeo?(screenToGeo(screenPt, size: canvasSize))
                        }
                    )
                }

                if pencilFreehandEnabled {
                    ApplePencilFreehandOverlay(isEnabled: true) { screenPts in
                        let geoPts = screenPts.map { screenToGeo($0, size: canvasSize) }
                        if geoPts.count >= 2 {
                            onPencilFreehandCompleted?(geoPts)
                        }
                    }
                }
            }
            .onAppear {
                canvasSize = geo.size
                if !didInitialize {
                    didInitialize = true
                    initializeCamera()
                }
                onMetersPerPointChanged?(ProjectionMath.metersPerPixel(lat: centerLat, zoom: zoom))
            }
            .onChange(of: geo.size) { newSize in
                canvasSize = newSize
            }
            .onChange(of: zoom) { newZ in
                persistOsmViewport()
                onMetersPerPointChanged?(ProjectionMath.metersPerPixel(lat: centerLat, zoom: newZ))
            }
            .onChange(of: centerLat) { newLat in
                persistOsmViewport()
                onMetersPerPointChanged?(ProjectionMath.metersPerPixel(lat: newLat, zoom: zoom))
            }
            .onChange(of: centerLon) { _ in
                persistOsmViewport()
            }
            .onChange(of: map.id) { _ in
                initializeCamera()
            }
            .onChange(of: gpsState.geoPoint) { newGeo in
                guard isFollowingGps, let g = newGeo else { return }
                centerLat = g.latitude
                centerLon = g.longitude
                onCrosshairChanged(GeoPoint(latitude: centerLat, longitude: centerLon))
            }
            .onChange(of: jumpRequest) { req in
                guard let req else { return }
                centerLat = req.targetGeo.latitude
                centerLon = req.targetGeo.longitude
                // Strictly preserve user's chosen zoom when targetZoom == nil (My Location)
                if let tz = req.targetZoom {
                    zoom = min(max(zoom, tz), Double(basemapStyle.maxZoom))
                }
                onCrosshairChanged(GeoPoint(latitude: centerLat, longitude: centerLon))
            }
            .onChange(of: zoomCommand) { cmd in
                guard let cmd else { return }
                switch cmd.action {
                case .zoomIn:
                    zoom = min(zoom + 1.0, Double(basemapStyle.maxZoom))
                case .zoomOut:
                    zoom = max(zoom - 1.0, minZoom)
                case .reset:
                    fitFullMapExtent()
                }
            }
        }
    }

    private func fitFullMapExtent() {
        var allPts: [GeoPoint] = placemarks.map { GeoPoint(latitude: $0.latitude, longitude: $0.longitude) }
        for layer in kmlLayers where layer.isVisible {
            for feat in layer.document?.features ?? [] {
                if let p = feat.primaryGeoPoint() { allPts.append(p) }
            }
        }
        if allPts.count >= 2,
           let minLat = allPts.map(\.latitude).min(),
           let maxLat = allPts.map(\.latitude).max(),
           let minLon = allPts.map(\.longitude).min(),
           let maxLon = allPts.map(\.longitude).max() {
            centerLat = (minLat + maxLat) / 2.0
            centerLon = (minLon + maxLon) / 2.0
            let span = max(max(maxLat - minLat, maxLon - minLon), 0.004)
            let fitZ = floor(log2(360.0 / (span * 2.2)))
            zoom = min(max(fitZ, 4.5), 14.5)
        } else if let first = allPts.first {
            centerLat = first.latitude
            centerLon = first.longitude
            zoom = 13.0
        } else if let gps = gpsState.geoPoint {
            centerLat = gps.latitude
            centerLon = gps.longitude
            zoom = 12.5
        } else {
            centerLat = -2.5489
            centerLon = 118.0149
            zoom = 5.2
        }
        onCrosshairChanged(GeoPoint(latitude: centerLat, longitude: centerLon))
    }

    private func persistOsmViewport() {
        let d = UserDefaults.standard
        let id = map.id
        d.set(centerLat, forKey: "amm_osm_lat_\(id)")
        d.set(centerLon, forKey: "amm_osm_lon_\(id)")
        d.set(zoom, forKey: "amm_osm_zoom_\(id)")
        d.set(true, forKey: "amm_osm_saved_\(id)")
    }

    private func initializeCamera() {
        let d = UserDefaults.standard
        let id = map.id
        if d.bool(forKey: "amm_osm_saved_\(id)") {
            let sLat = d.double(forKey: "amm_osm_lat_\(id)")
            let sLon = d.double(forKey: "amm_osm_lon_\(id)")
            let sZ = d.double(forKey: "amm_osm_zoom_\(id)")
            if sLat.isFinite && sLon.isFinite && sZ >= minZoom {
                centerLat = min(max(sLat, -85.0), 85.0)
                centerLon = min(max(sLon, -180.0), 180.0)
                zoom = min(max(sZ, minZoom), Double(basemapStyle.maxZoom))
                onCrosshairChanged(GeoPoint(latitude: centerLat, longitude: centerLon))
                return
            }
        }
        if let first = placemarks.first {
            centerLat = first.latitude
            centerLon = first.longitude
            zoom = 15.0
        } else if let gps = gpsState.geoPoint {
            centerLat = gps.latitude
            centerLon = gps.longitude
            zoom = 15.0
        } else {
            let latSpan = abs(map.transform.maxLat - map.transform.minLat)
            if latSpan > 0.001 && latSpan < 60 {
                centerLat = (map.transform.minLat + map.transform.maxLat) / 2.0
                centerLon = (map.transform.minLon + map.transform.maxLon) / 2.0
                zoom = latSpan < 0.5 ? 14.0 : 5.5
            } else {
                centerLat = -2.5489
                centerLon = 118.0149
                zoom = 5.2
            }
        }
        onCrosshairChanged(GeoPoint(latitude: centerLat, longitude: centerLon))
    }

    // MARK: - Projection Helpers

    private func geoToScreen(_ g: GeoPoint, size: CGSize) -> CGPoint {
        let (cwX, cwY) = ProjectionMath.latLonToWorldPixel(lat: centerLat, lon: centerLon, zoom: zoom)
        let (pwX, pwY) = ProjectionMath.latLonToWorldPixel(lat: g.latitude, lon: g.longitude, zoom: zoom)
        return CGPoint(
            x: size.width / 2.0 + CGFloat(pwX - cwX),
            y: size.height / 2.0 + CGFloat(pwY - cwY)
        )
    }

    private func screenToGeo(_ pt: CGPoint, size: CGSize) -> GeoPoint {
        let (cwX, cwY) = ProjectionMath.latLonToWorldPixel(lat: centerLat, lon: centerLon, zoom: zoom)
        let worldX = cwX + Double(pt.x - size.width / 2.0)
        let worldY = cwY + Double(pt.y - size.height / 2.0)
        return ProjectionMath.worldPixelToLatLon(worldX: worldX, worldY: worldY, zoom: zoom)
    }

    // MARK: - Drawing

    private func drawOsmCanvas(context: inout GraphicsContext, size: CGSize) {
        let tileZ = min(max(Int(floor(zoom)), 1), basemapStyle.maxZoom)
        let tileScale = pow(2.0, zoom - Double(tileZ))
        let drawTileSize = ProjectionMath.tileSize * tileScale

        let (cwX, cwY) = ProjectionMath.latLonToWorldPixel(lat: centerLat, lon: centerLon, zoom: zoom)
        let minWorldX = cwX - Double(size.width / 2.0)
        let maxWorldX = cwX + Double(size.width / 2.0)
        let minWorldY = cwY - Double(size.height / 2.0)
        let maxWorldY = cwY + Double(size.height / 2.0)

        let minTileX = Int(floor(minWorldX / drawTileSize))
        let maxTileX = Int(floor(maxWorldX / drawTileSize))
        let maxIdx = (1 << tileZ) - 1
        let minTileY = max(0, Int(floor(minWorldY / drawTileSize)))
        let maxTileY = min(maxIdx, Int(floor(maxWorldY / drawTileSize)))

        for tx in minTileX...maxTileX {
            for ty in minTileY...maxTileY {
                let x = CGFloat(Double(tx) * drawTileSize - minWorldX)
                let y = CGFloat(Double(ty) * drawTileSize - minWorldY)
                let tileRect = CGRect(x: x, y: y, width: CGFloat(drawTileSize) + 0.6, height: CGFloat(drawTileSize) + 0.6)

                if let img = tileManager.tile(style: basemapStyle, z: tileZ, x: tx, y: ty) {
                    context.draw(Image(uiImage: img), in: tileRect)
                } else {
                    context.fill(Path(tileRect), with: .color(AMMTheme.mapCanvas(isDark: isDark)))
                    context.stroke(Path(tileRect), with: .color(Color.white.opacity(0.06)), lineWidth: 0.5)
                }
            }
        }

        // Night mode anti-glare veil for OSM & Topo
        if isDark && basemapStyle != .esriSatellite {
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color.black.opacity(0.32)))
        }

        drawVectorLayers(context: &context, size: size)

        if showDigitizedFeatures && !digitizedFeatures.isEmpty {
            drawDigitizedFeatures(context: &context, size: size)
        }

        if !digitizeDraftVertices.isEmpty {
            drawDigitizeDraft(context: &context, size: size)
        }

        if !measurePoints.isEmpty {
            drawMeasureOverlay(context: &context, size: size)
        }

        if !hazardZones.isEmpty {
            drawHazardZones(context: &context, size: size)
        }

        if let target = stakeoutTarget {
            drawStakeoutOverlay(context: &context, size: size, target: target)
        }

        drawPlacemarks(context: &context, size: size)

        if let snapPt = hoveredSnapScreenPt {
            let outer = Path(ellipseIn: CGRect(x: snapPt.x - 13, y: snapPt.y - 13, width: 26, height: 26))
            context.fill(outer, with: .color(Color(hex: 0x10B981, alpha: 0.25)))
            context.stroke(outer, with: .color(Color(hex: 0x10B981)), lineWidth: 2.2)
            let dot = Path(ellipseIn: CGRect(x: snapPt.x - 3.5, y: snapPt.y - 3.5, width: 7, height: 7))
            context.fill(dot, with: .color(Color(hex: 0x34D399)))
        }

        if let gpsGeo = gpsState.geoPoint {
            drawGpsIndicator(context: &context, geo: gpsGeo, size: size)
        }

        if toolMode != .normal {
            drawCrosshair(context: &context, size: size)
        }
    }

    private func drawHazardZones(context: inout GraphicsContext, size: CGSize) {
        for hz in hazardZones where hz.isEnabled {
            guard let c = hz.center else { continue }
            let cPt = geoToScreen(c, size: size)
            let ePt = geoToScreen(GeoPoint(latitude: c.latitude + hz.radiusMeters / 111320.0, longitude: c.longitude), size: size)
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
                            let outerPts = outer.map { geoToScreen($0, size: size) }
                            if outerPts.count >= 3 {
                                path.move(to: outerPts[0])
                                for p in outerPts.dropFirst() { path.addLine(to: p) }
                                path.closeSubpath()
                            }
                            for ring in inners {
                                let pts = ring.map { geoToScreen($0, size: size) }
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
                            let pts = coords.map { geoToScreen($0, size: size) }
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
                            let sp = geoToScreen(pt, size: size)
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

    private func drawPlacemarks(context: inout GraphicsContext, size: CGSize) {
        let hiddenLayerIds = Set(kmlLayers.filter { !$0.isVisible }.map { $0.id })
        let mutedLabelLayerIds = Set(kmlLayers.filter { !$0.showLabels }.map { $0.id })

        for pm in placemarks {
            if let src = pm.sourceLayerId, hiddenLayerIds.contains(src) { continue }
            let origSp = geoToScreen(GeoPoint(latitude: pm.latitude, longitude: pm.longitude), size: size)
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

    private func drawGpsIndicator(context: inout GraphicsContext, geo: GeoPoint, size: CGSize) {
        let pt = geoToScreen(geo, size: size)
        if let acc = gpsState.accuracyMeters {
            let mpp = ProjectionMath.metersPerPixel(lat: geo.latitude, zoom: zoom)
            if mpp > 0 {
                let pxRadius = min(max(CGFloat(acc / mpp), 14), 160)
                let accPath = Path(ellipseIn: CGRect(x: pt.x - pxRadius, y: pt.y - pxRadius, width: pxRadius * 2, height: pxRadius * 2))
                context.fill(accPath, with: .color(Color(hex: 0x3B82F6, alpha: 0.16)))
                context.stroke(accPath, with: .color(Color(hex: 0x3B82F6, alpha: 0.48)), lineWidth: 1.2)
            }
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
        let targetPt = geoToScreen(target.geoPoint, size: size)
        let originGeo = gpsState.geoPoint ?? GeoPoint(latitude: centerLat, longitude: centerLon)
        let origPt = geoToScreen(originGeo, size: size)

        var line = Path()
        line.move(to: origPt)
        line.addLine(to: targetPt)
        context.stroke(line, with: .color(AMMTheme.stakeoutOrange), style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))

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
    }

    private func drawDigitizedFeatures(context: inout GraphicsContext, size: CGSize) {
        for feat in digitizedFeatures {
            let pts = feat.coordinates.map { geoToScreen($0, size: size) }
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
        let pts = digitizeDraftVertices.map { geoToScreen($0, size: size) }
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
        let pts = measurePoints.map { geoToScreen($0, size: size) }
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
        let col = toolMode.isDigitizing ? Color(hex: 0x10B981) : AMMTheme.amberAccent
        var p = Path()
        p.move(to: CGPoint(x: cx - 22, y: cy))
        p.addLine(to: CGPoint(x: cx + 22, y: cy))
        p.move(to: CGPoint(x: cx, y: cy - 22))
        p.addLine(to: CGPoint(x: cx, y: cy + 22))
        context.stroke(p, with: .color(col), lineWidth: 2.2)
        let ring = Path(ellipseIn: CGRect(x: cx - 10, y: cy - 10, width: 20, height: 20))
        context.stroke(ring, with: .color(col), lineWidth: 2)
    }

    // MARK: - Gestures (Strict Pinch/Drag Mutex — Zero Coordinate Teleport on Zoom!)

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 2)
            .onChanged { value in
                guard !isTouchLocked, draggingPlacemark == nil, !isPinching, pinchStartZoom == nil else { return }
                if dragStartWorldCenter == nil {
                    dragStartWorldCenter = ProjectionMath.latLonToWorldPixel(lat: centerLat, lon: centerLon, zoom: zoom)
                    onUserManualPan?()
                }
                guard let start = dragStartWorldCenter else { return }
                let newGeo = ProjectionMath.worldPixelToLatLon(
                    worldX: start.0 - Double(value.translation.width),
                    worldY: start.1 - Double(value.translation.height),
                    zoom: zoom
                )
                if newGeo.latitude.isFinite && newGeo.longitude.isFinite {
                    centerLat = min(max(newGeo.latitude, -85.0), 85.0)
                    centerLon = min(max(newGeo.longitude, -180.0), 180.0)
                    onCrosshairChanged(GeoPoint(latitude: centerLat, longitude: centerLon))
                }
            }
            .onEnded { _ in
                dragStartWorldCenter = nil
            }
    }

    private var magnificationGesture: some Gesture {
        MagnificationGesture()
            .onChanged { mag in
                guard !isTouchLocked, mag.isFinite, mag > 0.05 else { return }
                if pinchStartZoom == nil {
                    isPinching = true
                    dragStartWorldCenter = nil // Critical: never apply stale drag world pixel after zoom changes!
                    pinchStartZoom = zoom
                }
                let baseZ = pinchStartZoom ?? zoom
                let safeMag = min(max(Double(mag), 0.25), 4.0)
                let delta = log2(safeMag)
                zoom = min(max(baseZ + delta, minZoom), Double(basemapStyle.maxZoom))
                onZoomChanged?(zoom)
            }
            .onEnded { _ in
                pinchStartZoom = nil
                dragStartWorldCenter = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) {
                    isPinching = false
                }
            }
    }

    private var doubleTapGesture: some Gesture {
        SpatialTapGesture(count: 2)
            .onEnded { value in
                guard !isTouchLocked else { return }
                if toolMode.isDigitizing { return }
                let tapGeo = screenToGeo(value.location, size: canvasSize)
                centerLat = tapGeo.latitude
                centerLon = tapGeo.longitude
                zoom = min(zoom + 1.2, Double(basemapStyle.maxZoom))
                onZoomChanged?(zoom)
                onCrosshairChanged(tapGeo)
            }
    }

    private var singleTapGesture: some Gesture {
        SpatialTapGesture(count: 1)
            .onEnded { value in
                guard !isTouchLocked else { return }
                let tapGeo = screenToGeo(value.location, size: canvasSize)
                if toolMode == .measureDistance {
                    onMeasureTapGeo(tapGeo)
                    return
                }
                if toolMode.isDigitizing {
                    onDigitizeTapGeo?(tapGeo)
                    return
                }
                if toolMode != .normal { return }

                let hiddenLayerIds = Set(kmlLayers.filter { !$0.isVisible }.map { $0.id })
                var bestPm: UserPlacemark?
                var bestDist: CGFloat = 34.0
                for pm in placemarks {
                    if let src = pm.sourceLayerId, hiddenLayerIds.contains(src) { continue }
                    let sp = geoToScreen(GeoPoint(latitude: pm.latitude, longitude: pm.longitude), size: canvasSize)
                    let d = hypot(sp.x - value.location.x, sp.y - value.location.y)
                    if d < bestDist {
                        bestDist = d
                        bestPm = pm
                    }
                }
                if let hit = bestPm {
                    onPlacemarkTapped(hit)
                    return
                }

                // Hit-test QGIS digitized features
                if showDigitizedFeatures {
                    for feat in digitizedFeatures {
                        let pts = feat.coordinates.map { geoToScreen($0, size: canvasSize) }
                        if pts.contains(where: { hypot($0.x - value.location.x, $0.y - value.location.y) < 26.0 }) {
                            onDigitizedFeatureTapped?(feat)
                            return
                        }
                        if feat.geometryType == .polygon && pts.count >= 3 {
                            let cx = pts.map(\.x).reduce(0, +) / CGFloat(pts.count)
                            let cy = pts.map(\.y).reduce(0, +) / CGFloat(pts.count)
                            if hypot(cx - value.location.x, cy - value.location.y) < 32.0 {
                                onDigitizedFeatureTapped?(feat)
                                return
                            }
                        }
                    }
                }

                for layer in kmlLayers where layer.isVisible {
                    for feat in layer.document?.features ?? [] {
                        if let g = feat.primaryGeoPoint() {
                            let sp = geoToScreen(g, size: canvasSize)
                            if hypot(sp.x - value.location.x, sp.y - value.location.y) < 28.0 {
                                onKmlFeatureTapped(feat)
                                return
                            }
                        }
                    }
                }
            }
    }

    private var longPressGesture: some Gesture {
        LongPressGesture(minimumDuration: 0.45)
            .sequenced(before: DragGesture(minimumDistance: 0))
            .onChanged { value in
                guard !isTouchLocked, !isPinching, toolMode == .normal else { return }
                if case .second(true, let drag?) = value {
                    if draggingPlacemark == nil {
                        let hiddenLayerIds = Set(kmlLayers.filter { !$0.isVisible }.map { $0.id })
                        var bestPm: UserPlacemark? = nil
                        var bestDist: CGFloat = 38.0
                        for pm in placemarks {
                            if let src = pm.sourceLayerId, hiddenLayerIds.contains(src) { continue }
                            let sp = geoToScreen(GeoPoint(latitude: pm.latitude, longitude: pm.longitude), size: canvasSize)
                            let d = hypot(sp.x - drag.startLocation.x, sp.y - drag.startLocation.y)
                            if d < bestDist { bestDist = d; bestPm = pm }
                        }
                        if let hit = bestPm {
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
                    onPlacemarkMoved?(pm, screenToGeo(pos, size: canvasSize))
                    return
                }
                draggingPlacemark = nil
                dragPinScreenPos = nil
                if case .second(true, let drag) = value {
                    let loc = drag?.location ?? CGPoint(x: canvasSize.width / 2, y: canvasSize.height / 2)
                    onLongPressGeo(screenToGeo(loc, size: canvasSize))
                }
            }
    }
}
