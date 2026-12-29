import SwiftUI
import UIKit

/// Full QGIS-class Split-Pane GIS Studio for iPadOS (AMM Maps v4.0.0 Super App).
/// Features: Top Pro Ribbon, collapsible Left Layer Tree / Placemarks / Digitizing drawer,
/// full-resolution GeoPDF/GeoTIFF/OSM canvas with live vector digitizing, collapsible Right
/// Attribute Table & 3D/Properties inspector, Bottom QGIS status bar, Apple Continuity Handoff,
/// and strict Android-only RTK GNSS policy (Red pop-up on iOS/iPadOS).
struct IPadQgisWorkspaceView: View {
    @ObservedObject var viewModel: MapViewModel
    let map: PdfMapRecord
    let isDark: Bool

    @State private var showLeftDrawer = true
    @State private var showRightDrawer = false
    @State private var rightDrawerTab: Int = 0 // 0 = Tabel Atribut, 1 = Properti & 3D

    @State private var showVectorPicker = false
    @State private var showRasterPicker = false
    @State private var showHandoffImportPicker = false
    @State private var showUtmZoneSheet = false
    @State private var showElevationSheet = false
    @State private var showStakeoutSheet = false
    @State private var showMapInfoSheet = false
    @State private var showAboutSheet = false
    @State private var showExportSheet = false
    @State private var showThemeSheet = false
    @State private var showCompassSheet = false
    @State private var showLocationSourceSheet = false
    @State private var showHandoffSheet = false
    @State private var dismissedCompassAlert = false

    @State private var zoomCommand: MapZoomCommand? = nil
    @State private var latestCrosshairPagePoint = PagePoint(x: 0.5, y: 0.5)

    var body: some View {
        VStack(spacing: 0) {
            IPadQgisTopRibbon(
                viewModel: viewModel,
                map: map,
                isDark: isDark,
                showLeftDrawer: $showLeftDrawer,
                showRightDrawer: $showRightDrawer,
                onImportVector: { showVectorPicker = true },
                onImportRaster: { showRasterPicker = true },
                onOpenStakeout: { showStakeoutSheet = true },
                onOpenHandoff: { showHandoffSheet = true },
                onOpenLocationSource: { showLocationSourceSheet = true },
                onOpenExport: { showExportSheet = true },
                onOpenTheme: { showThemeSheet = true },
                onOpenCompass: { showCompassSheet = true },
                onOpenElevation: { showElevationSheet = true },
                onOpenMapInfo: { showMapInfoSheet = true },
                onOpenAbout: { showAboutSheet = true }
            )

            HStack(spacing: 0) {
                if showLeftDrawer {
                    IPadQgisLeftDrawer(
                        viewModel: viewModel,
                        map: map,
                        isDark: isDark,
                        onImportVector: { showVectorPicker = true },
                        onOpenAttributeTable: {
                            rightDrawerTab = 0
                            withAnimation(.easeInOut(duration: 0.2)) { showRightDrawer = true }
                        }
                    )
                    .frame(width: 296)
                    .transition(.move(edge: .leading))
                    Divider()
                }

                centerMapWorkspace
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                if showRightDrawer {
                    Divider()
                    IPadQgisRightInspector(
                        viewModel: viewModel,
                        map: map,
                        isDark: isDark,
                        selectedTab: $rightDrawerTab,
                        onOpenLocationSource: { showLocationSourceSheet = true },
                        onOpenUtmZone: { showUtmZoneSheet = true },
                        onOpenElevation: { showElevationSheet = true }
                    )
                    .frame(width: 332)
                    .transition(.move(edge: .trailing))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            IPadQgisBottomStatusBar(
                viewModel: viewModel,
                isDark: isDark,
                onTapUtmZone: { showUtmZoneSheet = true },
                onTapElevation: { showElevationSheet = true },
                onTapLocationSource: { showLocationSourceSheet = true },
                onTapHandoff: { showHandoffSheet = true }
            )
        }
        .background(AMMTheme.background(isDark: isDark))
        .modifier(IPadQgisSheetsModifier(
            viewModel: viewModel,
            map: map,
            isDark: isDark,
            showVectorPicker: $showVectorPicker,
            showRasterPicker: $showRasterPicker,
            showHandoffImportPicker: $showHandoffImportPicker,
            showUtmZoneSheet: $showUtmZoneSheet,
            showElevationSheet: $showElevationSheet,
            showStakeoutSheet: $showStakeoutSheet,
            showMapInfoSheet: $showMapInfoSheet,
            showAboutSheet: $showAboutSheet,
            showExportSheet: $showExportSheet,
            showThemeSheet: $showThemeSheet,
            showCompassSheet: $showCompassSheet,
            showLocationSourceSheet: $showLocationSourceSheet,
            showHandoffSheet: $showHandoffSheet
        ))
    }

    // MARK: - Center Canvas & Floating HUDs

    private var centerMapWorkspace: some View {
        ZStack {
            mapCanvasView

            // Top Floating Banners & Active Tool HUD
            VStack(spacing: 8) {
                if let banner = viewModel.handoffBannerMessage {
                    handoffResumeBanner(banner)
                }

                if viewModel.gpsState.isCompassAvailable && viewModel.gpsState.compassNeedsCalibration && !dismissedCompassAlert {
                    CompassCalibrationBanner(
                        onCalibrate: { showCompassSheet = true },
                        onDismiss: { dismissedCompassAlert = true }
                    )
                    .frame(maxWidth: 460)
                }

                if viewModel.toolMode != .normal {
                    IPadQgisActiveToolHud(
                        viewModel: viewModel,
                        isDark: isDark,
                        latestCrosshairPagePoint: latestCrosshairPagePoint
                    )
                    .frame(maxWidth: 580)
                }

                HStack {
                    if viewModel.gpsState.isCompassAvailable {
                        CompassBadgeOverlay(gpsState: viewModel.gpsState) {
                            showCompassSheet = true
                        }
                    }
                    Spacer()
                }

                Spacer()

                HStack(alignment: .bottom, spacing: 12) {
                    if let target = viewModel.stakeoutTarget {
                        StakeoutHudCard(
                            target: target,
                            originGeo: viewModel.gpsState.geoPoint ?? viewModel.crosshairGeo,
                            usingGpsOrigin: viewModel.gpsState.geoPoint != nil,
                            utmZonePref: viewModel.selectedUtmZone,
                            isDark: isDark,
                            onFocus: { viewModel.focusOnStakeoutTarget() },
                            onSavePoint: { viewModel.saveStakeoutAsPlacemark() },
                            onEditTarget: { showStakeoutSheet = true },
                            onClose: { viewModel.clearStakeout() }
                        )
                        .frame(maxWidth: 420)
                    }
                    Spacer()
                    canvasFabColumn
                }
            }
            .padding(12)
        }
        .clipped()
    }

    @ViewBuilder
    private var mapCanvasView: some View {
        if map.isOsmMap {
            InteractiveOsmMapView(
                map: map,
                basemapStyle: viewModel.osmBasemapStyle,
                placemarks: viewModel.placemarks,
                kmlLayers: viewModel.kmlLayers,
                gpsState: viewModel.gpsState,
                toolMode: viewModel.toolMode,
                measurePoints: viewModel.measurePoints,
                selectedPlacemarkId: viewModel.selectedPlacemark?.id,
                stakeoutTarget: viewModel.stakeoutTarget,
                jumpRequest: viewModel.osmJump,
                zoomCommand: zoomCommand,
                isDark: isDark,
                digitizedFeatures: viewModel.digitizedFeatures,
                showDigitizedFeatures: viewModel.showDigitizedFeatures,
                digitizeDraftVertices: viewModel.digitizeDraftVertices,
                onCrosshairChanged: { geo in
                    viewModel.crosshairGeo = geo
                    viewModel.scheduleHandoffBroadcast()
                },
                onPlacemarkTapped: { pm in
                    viewModel.selectedPlacemark = pm
                },
                onKmlFeatureTapped: { feat in
                    viewModel.selectedKmlFeature = feat
                },
                onLongPressGeo: { geo in
                    viewModel.beginNewPlacemark(at: geo)
                },
                onMeasureTapGeo: { geo in
                    viewModel.measurePoints.append(geo)
                },
                onDigitizeTapGeo: { geo in
                    viewModel.appendDigitizeVertex(geo)
                },
                onDigitizedFeatureTapped: { feat in
                    viewModel.selectedDigitizedFeature = feat
                },
                onZoomChanged: { z in
                    viewModel.currentZoomLevel = z
                    viewModel.scheduleHandoffBroadcast()
                }
            )
        } else {
            InteractiveGeoPdfCanvasView(
                map: map,
                placemarks: viewModel.placemarks,
                kmlLayers: viewModel.kmlLayers,
                gpsState: viewModel.gpsState,
                toolMode: viewModel.toolMode,
                measurePoints: viewModel.measurePoints,
                selectedPlacemarkId: viewModel.selectedPlacemark?.id,
                stakeoutTarget: viewModel.stakeoutTarget,
                cameraJump: viewModel.cameraJump,
                zoomCommand: zoomCommand,
                isDark: isDark,
                digitizedFeatures: viewModel.digitizedFeatures,
                showDigitizedFeatures: viewModel.showDigitizedFeatures,
                digitizeDraftVertices: viewModel.digitizeDraftVertices,
                rasterOpacity: viewModel.rasterOpacity,
                onCrosshairChanged: { geo, pp in
                    viewModel.crosshairGeo = geo
                    latestCrosshairPagePoint = pp
                    viewModel.scheduleHandoffBroadcast()
                },
                onPlacemarkTapped: { pm in
                    viewModel.selectedPlacemark = pm
                },
                onKmlFeatureTapped: { feat in
                    viewModel.selectedKmlFeature = feat
                },
                onLongPressPoint: { geo, pp in
                    viewModel.beginNewPlacemark(at: geo, pagePoint: pp)
                },
                onMeasureTap: { geo in
                    viewModel.measurePoints.append(geo)
                },
                onCalibrateTap: { pp in
                    viewModel.recordCalibrationPagePoint(pp)
                },
                onDigitizeTapGeo: { geo in
                    viewModel.appendDigitizeVertex(geo)
                },
                onDigitizedFeatureTapped: { feat in
                    viewModel.selectedDigitizedFeature = feat
                },
                onZoomChanged: { z in
                    viewModel.currentZoomLevel = z
                    viewModel.scheduleHandoffBroadcast()
                }
            )
        }
    }

    private func handoffResumeBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "ipad.and.iphone")
                .font(.subheadline.weight(.bold))
                .foregroundColor(Color(hex: 0x34D399))
            Text(message)
                .font(.caption.weight(.semibold))
                .foregroundColor(.white)
                .lineLimit(2)
            Spacer()
            Button {
                viewModel.handoffBannerMessage = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundColor(.white.opacity(0.75))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 12)
                .fill(Color(hex: 0x064E3B, alpha: 0.94))
                .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(hex: 0x34D399).opacity(0.6), lineWidth: 1))
        )
        .frame(maxWidth: 620)
    }

    private var canvasFabColumn: some View {
        VStack(spacing: 8) {
            if map.isOsmMap {
                fabButton(icon: "globe.asia.australia.fill", tint: Color(hex: 0x0284C7)) {
                    viewModel.cycleOsmBasemapStyle()
                }
            }
            fabButton(
                icon: viewModel.gpsState.hasFix ? "location.fill" : "location",
                tint: viewModel.gpsState.hasFix ? Color(hex: 0x2563EB) : AMMTheme.onSurface(isDark: isDark)
            ) {
                viewModel.focusOnGps()
            }
            fabButton(icon: "plus", tint: AMMTheme.onSurface(isDark: isDark)) {
                zoomCommand = MapZoomCommand(action: .zoomIn)
            }
            fabButton(icon: "minus", tint: AMMTheme.onSurface(isDark: isDark)) {
                zoomCommand = MapZoomCommand(action: .zoomOut)
            }
            fabButton(icon: "arrow.down.right.and.arrow.up.left", tint: AMMTheme.accent(isDark: isDark)) {
                zoomCommand = MapZoomCommand(action: .reset)
            }
        }
    }

    private func fabButton(icon: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 42, height: 42)
                .background(
                    Circle()
                        .fill((isDark ? Color(hex: 0x1E293B) : Color.white).opacity(0.95))
                        .shadow(color: .black.opacity(0.25), radius: 5, x: 0, y: 2)
                )
        }
    }
}

// MARK: - Top QGIS Pro Ribbon

private struct IPadQgisTopRibbon: View {
    @ObservedObject var viewModel: MapViewModel
    @ObservedObject var handoffManager = HandoffManager.shared
    let map: PdfMapRecord
    let isDark: Bool
    @Binding var showLeftDrawer: Bool
    @Binding var showRightDrawer: Bool

    let onImportVector: () -> Void
    let onImportRaster: () -> Void
    let onOpenStakeout: () -> Void
    let onOpenHandoff: () -> Void
    let onOpenLocationSource: () -> Void
    let onOpenExport: () -> Void
    let onOpenTheme: () -> Void
    let onOpenCompass: () -> Void
    let onOpenElevation: () -> Void
    let onOpenMapInfo: () -> Void
    let onOpenAbout: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            leadingBrandGroup
            ribbonDivider
            digitizeToolGroup
            ribbonDivider
            gisActionsGroup
            Spacer(minLength: 4)
            trailingControlsGroup
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(AMMTheme.headerBackground(isDark: isDark).ignoresSafeArea(edges: .top))
    }

    private var leadingBrandGroup: some View {
        HStack(spacing: 8) {
            Button {
                viewModel.closeActiveMap()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .bold))
                    Text("Pustaka")
                        .font(.caption.weight(.semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showLeftDrawer.toggle() }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(showLeftDrawer ? Color(hex: 0x6EE7B7) : .white.opacity(0.8))
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(showLeftDrawer ? 0.16 : 0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .help("Tampilkan / Sembunyikan Panel Layer")

            VStack(alignment: .leading, spacing: 1) {
                Text(map.name)
                    .font(.subheadline.weight(.bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text(mapTypeLabel)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(Color(hex: 0xA7F3D0))
                    .lineLimit(1)
            }
            .frame(maxWidth: 210, alignment: .leading)
        }
    }

    private var mapTypeLabel: String {
        if map.isOsmMap { return "QGIS Studio • \(viewModel.osmBasemapStyle.label)" }
        if map.isRasterTiff { return "GeoTIFF Raster • \(map.transform.crsName)" }
        return map.transform.isGeoreferenced ? "GeoPDF • \(map.transform.crsName)" : "PDF Non-Georef"
    }

    private var digitizeToolGroup: some View {
        HStack(spacing: 5) {
            ribbonBtn(
                icon: "mappin.and.ellipse",
                title: "Titik",
                active: viewModel.toolMode == .digitizePoint
            ) {
                if viewModel.toolMode == .digitizePoint { viewModel.cancelDigitizing() }
                else { viewModel.startDigitize(.point) }
            }

            ribbonBtn(
                icon: "scribble.variable",
                title: "Garis",
                active: viewModel.toolMode == .digitizeLine
            ) {
                if viewModel.toolMode == .digitizeLine { viewModel.cancelDigitizing() }
                else { viewModel.startDigitize(.polyline) }
            }

            ribbonBtn(
                icon: "hexagon",
                title: "Poligon",
                active: viewModel.toolMode == .digitizePolygon
            ) {
                if viewModel.toolMode == .digitizePolygon { viewModel.cancelDigitizing() }
                else { viewModel.startDigitize(.polygon) }
            }

            ribbonBtn(
                icon: "plus.circle",
                title: "Pin",
                active: viewModel.toolMode == .dropPinCrosshair
            ) {
                viewModel.toolMode = (viewModel.toolMode == .dropPinCrosshair) ? .normal : .dropPinCrosshair
            }

            ribbonBtn(
                icon: "ruler",
                title: "Ukur",
                active: viewModel.toolMode == .measureDistance
            ) {
                if viewModel.toolMode == .measureDistance {
                    viewModel.toolMode = .normal
                    viewModel.measurePoints = []
                } else {
                    viewModel.measurePoints = []
                    viewModel.toolMode = .measureDistance
                }
            }

            ribbonBtn(
                icon: "scope",
                title: "Stakeout",
                active: viewModel.stakeoutTarget != nil,
                activeColor: AMMTheme.stakeoutOrange
            ) {
                onOpenStakeout()
            }
        }
    }

    private var gisActionsGroup: some View {
        HStack(spacing: 5) {
            Menu {
                Button {
                    onImportVector()
                } label: {
                    Label("Impor Vektor / Mining (GPKG, SHP, CSV, 00T, ECW, DXF, KMZ, GeoJSON)", systemImage: "square.3.layers.3d.down.right")
                }
                Button {
                    onImportRaster()
                } label: {
                    Label("Buka Peta Raster Baru (GeoTIFF .tif / GeoPDF .pdf)", systemImage: "photo.on.rectangle.angled")
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "doc.badge.plus")
                        .font(.system(size: 13, weight: .bold))
                    Text("Impor GIS")
                        .font(.caption.weight(.bold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color(hex: 0x059669))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            Button(action: onOpenExport) {
                HStack(spacing: 4) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Ekspor")
                        .font(.caption.weight(.semibold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
    }

    private var trailingControlsGroup: some View {
        HStack(spacing: 6) {
            Button(action: onOpenHandoff) {
                HStack(spacing: 4) {
                    Image(systemName: "ipad.and.iphone")
                        .font(.system(size: 13, weight: .semibold))
                    Text(handoffManager.isBroadcasting ? "Handoff" : "Continuity")
                        .font(.caption2.weight(.bold))
                }
                .foregroundColor(handoffManager.isBroadcasting ? Color(hex: 0x6EE7B7) : .white)
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
                .background(handoffManager.isBroadcasting ? Color(hex: 0x065F46) : Color.white.opacity(0.14))
                .clipShape(Capsule())
            }

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showRightDrawer.toggle() }
            } label: {
                Image(systemName: "tablecells")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(showRightDrawer ? Color(hex: 0x6EE7B7) : .white.opacity(0.85))
                    .frame(width: 32, height: 32)
                    .background(Color.white.opacity(showRightDrawer ? 0.16 : 0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .help("Tabel Atribut & Inspector")

            Menu {
                Button(action: onOpenLocationSource) {
                    Label("Sumber Lokasi (GPS iPad)", systemImage: "antenna.radiowaves.left.and.right")
                }
                if map.isOsmMap {
                    Menu("Basemap OSM") {
                        ForEach(OsmBasemapStyle.allCases, id: \.self) { style in
                            Button {
                                viewModel.setOsmBasemapStyle(style)
                            } label: {
                                if viewModel.osmBasemapStyle == style {
                                    Label(style.label, systemImage: "checkmark")
                                } else {
                                    Text(style.label)
                                }
                            }
                        }
                    }
                }
                Button(action: onOpenCompass) {
                    Label("Kompas & Kalibrasi", systemImage: "safari")
                }
                Button(action: onOpenElevation) {
                    Label("Kalibrasi Elevasi / Barometer", systemImage: "mountain.2.fill")
                }
                Button(action: onOpenTheme) {
                    Label("Tema Tampilan (\(viewModel.themeMode.label))", systemImage: "circle.lefthalf.filled")
                }
                if !map.isOsmMap {
                    Button {
                        viewModel.shareActivePdfMap()
                    } label: {
                        Label(map.isRasterTiff ? "Bagikan Peta GeoTIFF" : "Bagikan Peta PDF", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        viewModel.beginManualCalibration()
                    } label: {
                        Label("Kalibrasi Manual 2-Titik", systemImage: "viewfinder")
                    }
                }
                Button(action: onOpenMapInfo) {
                    Label("Info & Georeferensi Peta", systemImage: "info.circle")
                }
                Divider()
                Button(action: onOpenAbout) {
                    Label("Tentang AMM Maps v4.0", systemImage: "building.2")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 19))
                    .foregroundColor(.white)
                    .frame(width: 32, height: 32)
            }
        }
    }

    private func ribbonBtn(
        icon: String,
        title: String,
        active: Bool,
        activeColor: Color = Color(hex: 0x10B981),
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 12, weight: .bold))
                Text(title)
                    .font(.caption2.weight(.bold))
            }
            .foregroundColor(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(active ? activeColor : Color.white.opacity(0.12))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }

    private var ribbonDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.18))
            .frame(width: 1, height: 24)
    }
}

// MARK: - Left Collapsible QGIS Layer Tree / Placemarks / Digitizing Drawer

private struct IPadQgisLeftDrawer: View {
    @ObservedObject var viewModel: MapViewModel
    let map: PdfMapRecord
    let isDark: Bool
    let onImportVector: () -> Void
    let onOpenAttributeTable: () -> Void

    @State private var selectedTab: Int = 0 // 0 = Layers, 1 = Titik, 2 = Digitasi

    var body: some View {
        VStack(spacing: 0) {
            Picker("Panel Kiri", selection: $selectedTab) {
                Text("Layer (\(viewModel.kmlLayers.count + 2))").tag(0)
                Text("Titik (\(viewModel.placemarks.count))").tag(1)
                Text("Digitasi (\(viewModel.digitizedFeatures.count))").tag(2)
            }
            .pickerStyle(.segmented)
            .padding(10)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if selectedTab == 0 {
                        layersTreeContent
                    } else if selectedTab == 1 {
                        placemarksListContent
                    } else {
                        digitizedListContent
                    }
                }
                .padding(10)
            }
        }
        .background(AMMTheme.surface(isDark: isDark))
    }

    private var layersTreeContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Base Raster / OSM Layer Card
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: map.isOsmMap ? "globe.asia.australia.fill" : (map.isRasterTiff ? "photo.fill" : "doc.richtext.fill"))
                        .foregroundColor(AMMTheme.accent(isDark: isDark))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(map.isOsmMap ? "Basemap OpenStreetMap" : (map.isRasterTiff ? "Raster GeoTIFF" : "Base GeoPDF"))
                            .font(.caption.weight(.bold))
                        Text(map.name)
                            .font(.caption2)
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                }
                if !map.isOsmMap {
                    HStack(spacing: 6) {
                        Text("Opasitas")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Slider(value: $viewModel.rasterOpacity, in: 0.15...1.0)
                        Text("\(Int(viewModel.rasterOpacity * 100))%")
                            .font(.caption2.monospacedDigit())
                            .frame(width: 34)
                    }
                } else {
                    Picker("Basemap", selection: Binding(
                        get: { viewModel.osmBasemapStyle },
                        set: { viewModel.setOsmBasemapStyle($0) }
                    )) {
                        ForEach(OsmBasemapStyle.allCases, id: \.self) { s in
                            Text(s.label).tag(s)
                        }
                    }
                    .pickerStyle(.menu)
                    .font(.caption)
                }
            }
            .padding(10)
            .background(AMMTheme.surfaceVariant(isDark: isDark))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            // Built-in Digitized Layer Toggle
            HStack {
                Button {
                    viewModel.showDigitizedFeatures.toggle()
                } label: {
                    Image(systemName: viewModel.showDigitizedFeatures ? "eye.fill" : "eye.slash")
                        .foregroundColor(viewModel.showDigitizedFeatures ? Color(hex: 0x10B981) : .secondary)
                }
                .buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Layer Digitasi QGIS")
                        .font(.caption.weight(.bold))
                    Text("\(viewModel.digitizedFeatures.count) fitur vektor")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Spacer()
                Button {
                    onOpenAttributeTable()
                } label: {
                    Image(systemName: "tablecells")
                        .font(.caption)
                }
                .buttonStyle(.bordered)
            }
            .padding(10)
            .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.6))
            .clipShape(RoundedRectangle(cornerRadius: 10))

            // Imported Vector / Mining Layers
            HStack {
                Text("LAYER VEKTOR & MINING")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.secondary)
                Spacer()
                Button("+ Impor", action: onImportVector)
                    .font(.caption2.weight(.bold))
            }
            .padding(.top, 4)

            if viewModel.kmlLayers.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Belum ada layer GIS.")
                        .font(.caption.weight(.semibold))
                    Text("Mendukung GeoPackage (.gpkg), Shapefile (.shp/.zip), Points CSV, Vulcan Triangulation (.00t), ERDAS (.ecw), DXF, GeoJSON, & KMZ/KML.")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.4))
                .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                ForEach(viewModel.kmlLayers) { layer in
                    layerRow(layer)
                }
            }

            Button(action: onImportVector) {
                Label("Tambah Layer GIS / Mining", systemImage: "plus.square.on.square")
                    .font(.caption.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 9)
            }
            .buttonStyle(.borderedProminent)
            .tint(AMMTheme.fabPrimary(isDark: isDark))
        }
    }

    private func layerRow(_ layer: KmlLayerRecord) -> some View {
        HStack(spacing: 8) {
            Button {
                viewModel.toggleLayerVisibility(layer)
            } label: {
                Image(systemName: layer.isVisible ? "eye.fill" : "eye.slash")
                    .font(.caption)
                    .foregroundColor(layer.isVisible ? AMMTheme.accent(isDark: isDark) : .secondary)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)

            Text(layer.format.rawValue)
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(Color(hex: layer.format.badgeColorHex))
                .clipShape(RoundedRectangle(cornerRadius: 4))

            VStack(alignment: .leading, spacing: 1) {
                Text(layer.name)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text("\(layer.featureCount) fitur")
                    .font(.system(size: 10))
                    .foregroundColor(.secondary)
            }

            Spacer(minLength: 2)

            if let firstPt = layer.document?.features.first?.primaryGeoPoint() {
                Button {
                    viewModel.focusOnGeoPoint(firstPt, zoom: map.isOsmMap ? 15.5 : 3.2)
                } label: {
                    Image(systemName: "scope")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .buttonStyle(.plain)
            }

            Button(role: .destructive) {
                viewModel.deleteLayer(layer)
            } label: {
                Image(systemName: "trash")
                    .font(.caption)
                    .foregroundColor(.red.opacity(0.8))
            }
            .buttonStyle(.plain)
        }
        .padding(8)
        .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.55))
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private var placemarksListContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if viewModel.placemarks.isEmpty {
                Text("Belum ada titik survei. Tekan lama pada peta atau gunakan tombol 'Pin'.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(10)
            } else {
                ForEach(viewModel.placemarks) { pm in
                    Button {
                        viewModel.focusOnPlacemark(pm)
                        viewModel.selectedPlacemark = pm
                    } label: {
                        HStack(spacing: 8) {
                            Circle()
                                .fill(Color(hexString: pm.colorHex))
                                .frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(pm.title)
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                                    .lineLimit(1)
                                Text(pm.miningSummary().isEmpty ? pm.category : pm.miningSummary())
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                        .padding(8)
                        .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.55))
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var digitizedListContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { viewModel.startDigitize(.point) } label: {
                    Label("Titik", systemImage: "mappin").font(.caption2.weight(.bold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button { viewModel.startDigitize(.polyline) } label: {
                    Label("Garis", systemImage: "scribble").font(.caption2.weight(.bold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                Button { viewModel.startDigitize(.polygon) } label: {
                    Label("Poligon", systemImage: "hexagon").font(.caption2.weight(.bold)).frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
            }

            if viewModel.digitizedFeatures.isEmpty {
                Text("Belum ada fitur digitasi. Pilih Titik, Garis, atau Poligon di toolbar atas lalu ketuk peta untuk menggambar layaknya QGIS.")
                    .font(.caption)
                    .foregroundColor(.secondary)
                    .padding(10)
            } else {
                ForEach(viewModel.digitizedFeatures) { feat in
                    Button {
                        viewModel.focusOnDigitizedFeature(feat)
                        viewModel.selectedDigitizedFeature = feat
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: feat.geometryType.systemImage)
                                .font(.caption.weight(.bold))
                                .foregroundColor(Color(hexString: feat.strokeColorHex))
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(feat.title)
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                                    .lineLimit(1)
                                Text(feat.metricsSummary())
                                    .font(.system(size: 10))
                                    .foregroundColor(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                        }
                        .padding(8)
                        .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.55))
                        .clipShape(RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

// MARK: - Right Collapsible Attribute Table & 3D/Properties Inspector

private struct IPadQgisRightInspector: View {
    @ObservedObject var viewModel: MapViewModel
    let map: PdfMapRecord
    let isDark: Bool
    @Binding var selectedTab: Int

    let onOpenLocationSource: () -> Void
    let onOpenUtmZone: () -> Void
    let onOpenElevation: () -> Void

    private var hasVulcanLayer: Bool {
        viewModel.kmlLayers.contains(where: { $0.format == .vulcan00t })
    }

    private var hasEcwLayer: Bool {
        viewModel.kmlLayers.contains(where: { $0.format == .ecw })
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("Inspector", selection: $selectedTab) {
                Text("Tabel Atribut").tag(0)
                Text("Properti & 3D").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(10)

            Divider()

            if selectedTab == 0 {
                QgisAttributeTableView(viewModel: viewModel, isDark: isDark)
                    .padding(10)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        crsInspectorCard
                        if hasVulcanLayer {
                            vulcanLegendCard
                        }
                        if hasEcwLayer {
                            ecwInfoCard
                        }
                        locationSourcePolicyCard
                    }
                    .padding(12)
                }
            }
        }
        .background(AMMTheme.surface(isDark: isDark))
    }

    private var crsInspectorCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("SISTEM KOORDINAT & ELEVASI")
                .font(.system(size: 10, weight: .bold))
                .foregroundColor(.secondary)
            if let g = viewModel.crosshairGeo ?? viewModel.gpsState.geoPoint {
                Text("UTM: \(GeoMath.formatCoordinate(g, format: .utm, utmZonePref: viewModel.selectedUtmZone))")
                    .font(.caption.monospaced())
                Text("WGS84: \(String(format: "%.6f, %.6f", g.latitude, g.longitude))")
                    .font(.caption.monospaced())
                    .foregroundColor(.secondary)
            }
            HStack(spacing: 8) {
                Button("Zona \(viewModel.selectedUtmZone.shortCode)", action: onOpenUtmZone)
                    .font(.caption2.weight(.bold))
                    .buttonStyle(.bordered)
                Button("Kalibrasi BM", action: onOpenElevation)
                    .font(.caption2.weight(.bold))
                    .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AMMTheme.surfaceVariant(isDark: isDark))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var vulcanLegendCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Legenda Elevasi Vulcan (.00t)", systemImage: "triangle.inset.filled")
                .font(.caption.weight(.bold))
                .foregroundColor(Color(hex: 0xEA580C))
            LinearGradient(
                colors: [Color(hex: 0x1A59E6), Color(hex: 0x1AD9E6), Color(hex: 0x4DD940), Color(hex: 0xF5B814), Color(hex: 0xF22614)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 10)
            .clipShape(Capsule())
            HStack {
                Text("RL Rendah (Pit Floor)")
                Spacer()
                Text("RL Tinggi (Crest)")
            }
            .font(.system(size: 10))
            .foregroundColor(.secondary)
            Text("Ketuk segitiga atau buka Tabel Atribut untuk membaca statistik RL Min/Max/Rata-rata & Luas Permukaan 3D.")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AMMTheme.surfaceVariant(isDark: isDark))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var ecwInfoCard: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("ERDAS ECW Raster (.ecw)", systemImage: "square.dashed.inset.filled")
                .font(.caption.weight(.bold))
                .foregroundColor(Color(hex: 0x7C3AED))
            Text("Footprint georeferensi & metadata header ECW telah dimuat. Untuk menampilkan citra piksel resolusi penuh di iPad, konversi terlebih dahulu ke GeoTIFF (.tif) via QGIS atau gdal_translate -of GTiff.")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AMMTheme.surfaceVariant(isDark: isDark))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var locationSourcePolicyCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Sumber Lokasi Perangkat", systemImage: "antenna.radiowaves.left.and.right")
                .font(.caption.weight(.bold))
            Text("Aktif: GPS Internal iPadOS + Kalibrasi Barometer. Koneksi RTK GNSS eksternal (Mock Location) hanya tersedia pada AMM Maps Android.")
                .font(.caption2)
                .foregroundColor(.secondary)
            Button("Pengaturan Sumber Lokasi", action: onOpenLocationSource)
                .font(.caption2.weight(.bold))
                .buttonStyle(.bordered)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AMMTheme.surfaceVariant(isDark: isDark))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - Active Tool / Live QGIS Digitizing HUD

private struct IPadQgisActiveToolHud: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    let latestCrosshairPagePoint: PagePoint

    private var liveDigitizeMetrics: String {
        let pts = viewModel.digitizeDraftVertices
        switch viewModel.toolMode {
        case .digitizePoint:
            return "Ketuk peta untuk menempatkan titik digitasi"
        case .digitizeLine:
            let len = QgisGeometryMath.polylineLengthMeters(pts, closed: false)
            return "\(pts.count) vertex • Panjang: \(GeoMath.formatDistance(len))"
        case .digitizePolygon:
            let area = QgisGeometryMath.polygonAreaSquareMeters(pts)
            let ha = area / 10_000.0
            let areaStr = ha >= 0.01 ? String(format: "%.3f Ha (%.0f m²)", ha, area) : String(format: "%.1f m²", area)
            return "\(pts.count) vertex • Luas: \(areaStr)"
        default:
            return ""
        }
    }

    var body: some View {
        HStack(spacing: 10) {
            switch viewModel.toolMode {
            case .digitizePoint, .digitizeLine, .digitizePolygon:
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.toolMode == .digitizePolygon ? "Digitasi Poligon (QGIS)" : (viewModel.toolMode == .digitizeLine ? "Digitasi Garis (QGIS)" : "Digitasi Titik (QGIS)"))
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                    Text(liveDigitizeMetrics)
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(Color(hex: 0xA7F3D0))
                }
                Spacer()
                if !viewModel.digitizeDraftVertices.isEmpty {
                    Button {
                        viewModel.undoDigitizeVertex()
                    } label: {
                        Image(systemName: "arrow.uturn.backward.circle.fill")
                            .font(.title3)
                            .foregroundColor(.white)
                    }
                }
                if viewModel.toolMode != .digitizePoint {
                    Button("Simpan Fitur") {
                        viewModel.finishDigitizingToEditor()
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(hex: 0x10B981))
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                }
                Button("Batal") {
                    viewModel.cancelDigitizing()
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.red.opacity(0.78))
                .foregroundColor(.white)
                .clipShape(Capsule())

            case .dropPinCrosshair:
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pasang Titik Survei (Crosshair)")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                    Text("Geser peta ke target lalu tekan Pasang Titik")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.8))
                }
                Spacer()
                Button("Pasang Titik") {
                    viewModel.beginNewPlacemark(at: viewModel.crosshairGeo, pagePoint: latestCrosshairPagePoint)
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(AMMTheme.amberAccent)
                .foregroundColor(.white)
                .clipShape(Capsule())
                Button("Tutup") { viewModel.toolMode = .normal }
                    .font(.caption.weight(.bold))
                    .foregroundColor(.white.opacity(0.85))

            case .measureDistance:
                VStack(alignment: .leading, spacing: 2) {
                    Text("Ukur Jarak: \(GeoMath.formatDistance(viewModel.totalMeasureDistanceMeters))")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                    Text("\(viewModel.measurePoints.count) titik • Ketuk peta untuk menambah segmen")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.8))
                }
                Spacer()
                if !viewModel.measurePoints.isEmpty {
                    Button { _ = viewModel.measurePoints.popLast() } label: {
                        Image(systemName: "arrow.uturn.backward.circle.fill")
                            .font(.title3)
                            .foregroundColor(.white)
                    }
                }
                Button("Selesai") {
                    viewModel.toolMode = .normal
                    viewModel.measurePoints = []
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.2))
                .foregroundColor(.white)
                .clipShape(Capsule())

            case .calibratePoint1, .calibratePoint2:
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.toolMode == .calibratePoint1 ? "Kalibrasi Manual Titik #1" : "Kalibrasi Manual Titik #2")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                    Text("Ketuk titik referensi yang diketahui koordinatnya pada peta")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.85))
                }
                Spacer()
                Button("Batal") { viewModel.cancelCalibration() }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.red.opacity(0.75))
                    .foregroundColor(.white)
                    .clipShape(Capsule())

            case .normal:
                EmptyView()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color(hex: 0x0F172A, alpha: 0.94))
                .shadow(color: .black.opacity(0.3), radius: 8, x: 0, y: 3)
        )
    }
}

// MARK: - Bottom QGIS Status Bar

private struct IPadQgisBottomStatusBar: View {
    @ObservedObject var viewModel: MapViewModel
    @ObservedObject var handoffManager = HandoffManager.shared
    let isDark: Bool

    let onTapUtmZone: () -> Void
    let onTapElevation: () -> Void
    let onTapLocationSource: () -> Void
    let onTapHandoff: () -> Void

    private var coordText: String {
        if let g = viewModel.crosshairGeo ?? viewModel.gpsState.geoPoint {
            return GeoMath.formatCoordinate(g, format: viewModel.coordFormat, utmZonePref: viewModel.selectedUtmZone)
        }
        return "Belum tergeoreferensi"
    }

    var body: some View {
        HStack(spacing: 12) {
            Button { viewModel.cycleCoordFormat() } label: {
                HStack(spacing: 6) {
                    Text(viewModel.coordFormat.rawValue)
                        .font(.system(size: 10, weight: .bold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color(hex: 0x22C55E).opacity(0.24))
                        .foregroundColor(Color(hex: 0x86EFAC))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                    Text(coordText)
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)

            Button(action: onTapUtmZone) {
                Text("EPSG / UTM \(viewModel.selectedUtmZone.shortCode)")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(Color(hex: 0xFDE68A))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.1))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            Text(String(format: "Skala %.1fx", viewModel.currentZoomLevel))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundColor(.white.opacity(0.75))

            Spacer()

            Button(action: onTapLocationSource) {
                HStack(spacing: 4) {
                    Circle()
                        .fill(viewModel.gpsState.hasFix ? Color(hex: 0x4ADE80) : Color(hex: 0xFBBF24))
                        .frame(width: 7, height: 7)
                    Text(viewModel.gpsState.hasFix ? String(format: "GPS ±%.0fm", viewModel.gpsState.accuracyMeters ?? 0) : "GPS Standby")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundColor(.white.opacity(0.9))
                }
            }
            .buttonStyle(.plain)

            Button(action: onTapElevation) {
                HStack(spacing: 4) {
                    Image(systemName: "mountain.2.fill")
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: 0x38BDF8))
                    Text(viewModel.gpsState.altitudeMeters.map { String(format: "Elev %.1f m", $0) } ?? "Elev -- m")
                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                        .foregroundColor(.white)
                    Text("• \(viewModel.gpsState.elevationSource)")
                        .font(.system(size: 10))
                        .foregroundColor(Color(hex: 0x7DD3FC))
                }
            }
            .buttonStyle(.plain)

            Button(action: onTapHandoff) {
                HStack(spacing: 4) {
                    Image(systemName: "ipad.and.iphone")
                        .font(.system(size: 10))
                    Text(handoffManager.isBroadcasting ? "Handoff Aktif" : "Handoff")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundColor(handoffManager.isBroadcasting ? Color(hex: 0x6EE7B7) : .white.opacity(0.7))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color(hex: 0x060B13).ignoresSafeArea(edges: .bottom))
    }
}

// MARK: - Sheet Coordinator ViewModifier (keeps main body small for fast Swift compile)

private struct IPadQgisSheetsModifier: ViewModifier {
    @ObservedObject var viewModel: MapViewModel
    let map: PdfMapRecord
    let isDark: Bool

    @Binding var showVectorPicker: Bool
    @Binding var showRasterPicker: Bool
    @Binding var showHandoffImportPicker: Bool
    @Binding var showUtmZoneSheet: Bool
    @Binding var showElevationSheet: Bool
    @Binding var showStakeoutSheet: Bool
    @Binding var showMapInfoSheet: Bool
    @Binding var showAboutSheet: Bool
    @Binding var showExportSheet: Bool
    @Binding var showThemeSheet: Bool
    @Binding var showCompassSheet: Bool
    @Binding var showLocationSourceSheet: Bool
    @Binding var showHandoffSheet: Bool

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showVectorPicker) {
                DocumentFilePicker(mode: .vectorLayer) { url in
                    viewModel.importVectorFile(from: url)
                }
            }
            .sheet(isPresented: $showRasterPicker) {
                DocumentFilePicker(mode: .geoPdf) { url in
                    viewModel.importGeoPdf(from: url)
                }
            }
            .sheet(isPresented: $showHandoffImportPicker) {
                DocumentFilePicker(mode: .handoffSession) { url in
                    viewModel.importHandoffSessionPackage(from: url)
                }
            }
            .sheet(isPresented: $showUtmZoneSheet) {
                IndonesiaUtmZonePickerSheet(
                    selectedZone: viewModel.selectedUtmZone,
                    isDark: isDark,
                    title: "Zona WGS 1984 UTM Indonesia",
                    subtitle: "Pilih zona UTM (46N–54S) untuk koordinat, Stakeout, DXF, SHP, CSV, & Vulcan .00t.",
                    allowAuto: true,
                    onSelect: { zone in
                        viewModel.setUtmZone(zone)
                        viewModel.showToast("Zona UTM: \(zone.shortCode)")
                    }
                )
            }
            .sheet(item: $viewModel.pendingDxfImport) { pending in
                IndonesiaUtmZonePickerSheet(
                    selectedZone: viewModel.effectiveUtmZone(for: nil),
                    isDark: isDark,
                    title: "Pilih Zona UTM untuk DXF",
                    subtitle: "File '\(pending.displayName).dxf' menggunakan koordinat UTM. Pilih zona WGS 1984 UTM Indonesia:",
                    allowAuto: false,
                    onSelect: { viewModel.confirmPendingDxfWithUtmZone($0) },
                    onCancel: { viewModel.cancelPendingDxfImport() }
                )
            }
            .sheet(item: $viewModel.pendingProGisUtmImport) { pending in
                IndonesiaUtmZonePickerSheet(
                    selectedZone: viewModel.effectiveUtmZone(for: nil),
                    isDark: isDark,
                    title: "Zona UTM untuk \(pending.format.rawValue)",
                    subtitle: pending.reasonHint,
                    allowAuto: false,
                    onSelect: { viewModel.confirmPendingProGisUtmZone($0) },
                    onCancel: { viewModel.cancelPendingProGisUtmImport() }
                )
            }
            .sheet(item: $viewModel.editingDigitizedDraft) { draft in
                DigitizedFeatureEditorSheet(
                    initialDraft: draft,
                    isDark: isDark,
                    onSave: { viewModel.saveDigitizedDraft($0) },
                    onCancel: { viewModel.editingDigitizedDraft = nil },
                    onDelete: draft.existingId != nil ? {
                        if let existing = viewModel.digitizedFeatures.first(where: { $0.id == draft.existingId }) {
                            viewModel.deleteDigitizedFeature(existing)
                        }
                        viewModel.editingDigitizedDraft = nil
                    } : nil
                )
            }
            .sheet(item: $viewModel.selectedDigitizedFeature) { feat in
                DigitizedFeatureDetailSheet(
                    feature: feat,
                    utmZone: viewModel.selectedUtmZone,
                    isDark: isDark,
                    onFocus: { viewModel.focusOnDigitizedFeature(feat) },
                    onEdit: { viewModel.beginEditDigitizedFeature(feat) },
                    onDelete: { viewModel.deleteDigitizedFeature(feat) }
                )
            }
            .sheet(item: $viewModel.editingDraft) { draft in
                PlacemarkEditorSheet(initialDraft: draft, viewModel: viewModel, isDark: isDark)
            }
            .sheet(item: $viewModel.selectedPlacemark) { pm in
                PlacemarkDetailSheet(
                    placemark: pm,
                    utmZone: viewModel.selectedUtmZone,
                    isDark: isDark,
                    onEdit: { viewModel.beginEditPlacemark(pm) },
                    onStakeout: { viewModel.startStakeoutToPlacemark(pm) },
                    onFocus: {
                        viewModel.selectedPlacemark = nil
                        viewModel.focusOnPlacemark(pm)
                    },
                    onDelete: { viewModel.deletePlacemark(pm) }
                )
            }
            .sheet(item: $viewModel.selectedKmlFeature) { feat in
                KmlFeatureDetailSheet(
                    feature: feat,
                    utmZone: viewModel.selectedUtmZone,
                    isDark: isDark,
                    onStakeout: {
                        if let g = feat.primaryGeoPoint() {
                            let z = viewModel.effectiveUtmZone(for: g)
                            viewModel.selectedKmlFeature = nil
                            viewModel.startStakeout(StakeoutTarget(
                                label: feat.name.isEmpty ? "Fitur Vektor" : feat.name,
                                geoPoint: g,
                                inputSummary: GeoMath.formatCoordinate(g, format: .utm, utmZonePref: z),
                                utmZone: z
                            ))
                        }
                    }
                )
            }
            .sheet(isPresented: $viewModel.pendingCalibrationGeoPrompt) {
                CalibrationCoordSheet(
                    pointNumber: viewModel.toolMode == .calibratePoint1 ? 1 : 2,
                    gpsGeo: viewModel.gpsState.geoPoint,
                    utmZone: viewModel.effectiveUtmZone(for: nil),
                    isDark: isDark,
                    onSubmit: { viewModel.submitCalibrationGeoPoint($0) },
                    onCancel: { viewModel.cancelCalibration() }
                )
            }
            .sheet(isPresented: $showElevationSheet) {
                ElevationCalibrationSheet(viewModel: viewModel, isDark: isDark)
            }
            .sheet(isPresented: $showStakeoutSheet) {
                StakeoutInputSheet(
                    initialZone: viewModel.effectiveUtmZone(for: viewModel.crosshairGeo),
                    crosshairGeo: viewModel.crosshairGeo,
                    existingTarget: viewModel.stakeoutTarget,
                    isDark: isDark,
                    onStartStakeout: { viewModel.startStakeout($0) }
                )
            }
            .sheet(isPresented: $showMapInfoSheet) {
                MapInfoSheet(map: map, isDark: isDark)
            }
            .sheet(isPresented: $showAboutSheet) {
                AboutAppSheet(isDark: isDark)
            }
            .sheet(isPresented: $showThemeSheet) {
                ThemeModePickerSheet(selectedMode: viewModel.themeMode, isDark: isDark) {
                    viewModel.setThemeMode($0)
                }
            }
            .sheet(isPresented: $showCompassSheet) {
                CompassAndCalibrationSheet(gpsState: viewModel.gpsState, isDark: isDark)
            }
            .sheet(isPresented: $showLocationSourceSheet) {
                LocationSourcePickerSheet(isDark: isDark)
            }
            .sheet(isPresented: $showHandoffSheet) {
                ContinuityHandoffSheet(viewModel: viewModel, isDark: isDark) {
                    showHandoffImportPicker = true
                }
            }
            .sheet(isPresented: $showExportSheet) {
                ProExportOptionsSheet(
                    pointCount: viewModel.placemarks.count,
                    digitizedCount: viewModel.digitizedFeatures.count,
                    isDark: isDark
                ) { format, dest in
                    switch format {
                    case .kmz: viewModel.exportKmz(destination: dest)
                    case .kml: viewModel.exportKml(destination: dest)
                    case .geoJson: viewModel.exportGeoJson(destination: dest)
                    case .csv: viewModel.exportCsvPoints(destination: dest)
                    }
                }
            }
            .sheet(item: $viewModel.pendingExport) { payload in
                switch payload.destination {
                case .saveToDevice:
                    DocumentExportPicker(url: payload.url) { saved in
                        if saved { viewModel.showToast("File \(payload.url.lastPathComponent) tersimpan di perangkat") }
                    }
                case .airDrop:
                    ShareActivitySheet(
                        items: [payload.url],
                        excludedActivityTypes: [
                            .addToReadingList, .assignToContact, .copyToPasteboard,
                            .markupAsPDF, .openInIBooks, .postToFacebook, .postToFlickr,
                            .postToTencentWeibo, .postToTwitter, .postToVimeo, .postToWeibo,
                            .print, .saveToCameraRoll
                        ]
                    )
                case .whatsApp, .otherPlatforms:
                    ShareActivitySheet(items: [payload.url])
                }
            }
    }
}
