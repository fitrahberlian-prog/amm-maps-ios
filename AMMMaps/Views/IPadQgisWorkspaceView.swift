import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Split-Pane GIS Workspace for iPadOS (AMM Maps v5.1 — Landscape).
/// Features: Top Ribbon, collapsible Left Layer Tree / Placemarks / Digitizing drawer,
/// full-resolution GeoPDF/GeoTIFF/OSM canvas with live vector digitizing, collapsible Right
/// Attribute Table & 3D/Properties inspector, Bottom status bar, Apple Continuity Handoff,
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
    @State private var showQgisProjectPicker = false
    @State private var showTerrainSheet = false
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
    @State private var showCrossSectionSheet = false
    @State private var showCutFillSheet = false
    @State private var showDrillholeSheet = false
    @State private var showArStakeoutSheet = false
    @State private var showLidarSheet = false
    @State private var showGeofenceSheet = false
    @State private var showCollabSheet = false
    @State private var showAreaTonnageSheet = false
    @State private var showSplitCompareSheet = false
    @State private var showSuperToolbox = false
    @State private var activeV6Action: IPadSuperToolboxAction? = nil
    @State private var showPointCloudPicker = false
    @State private var dismissedCompassAlert = false

    @State private var zoomCommand: MapZoomCommand? = nil
    @State private var latestCrosshairPagePoint = PagePoint(x: 0.5, y: 0.5)
    @State private var liveMetersPerPoint: Double? = nil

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
                onOpenQgisProject: { showQgisProjectPicker = true },
                onImportPointCloud: { showPointCloudPicker = true },
                onOpenAiCopilot: { activeV6Action = .aiCopilot },
                onOpenSuperToolbox: { showSuperToolbox = true },
                onOpenQgisPlugins: { activeV6Action = .qgisPluginManager },
                onOpenCadEditor: { activeV6Action = .cadMiniEditor },
                onOpenSmartPaste: { activeV6Action = .smartCoordPaste },
                onOpenWorkspaceFolder: { activeV6Action = .workspaceFolderManager },
                onOpenTerrainAnalysis: { showTerrainSheet = true },
                onOpenCrossSection: { showCrossSectionSheet = true },
                onOpenCutFill: { showCutFillSheet = true },
                onOpenDrillhole: { showDrillholeSheet = true },
                onOpenAreaTonnage: { showAreaTonnageSheet = true },
                onOpenSplitCompare: { showSplitCompareSheet = true },
                onOpenArStakeout: { showArStakeoutSheet = true },
                onOpenLidar: { showLidarSheet = true },
                onOpenGeofence: { showGeofenceSheet = true },
                onOpenLiveCollab: { showCollabSheet = true },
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
            .zIndex(50)

            HStack(spacing: 0) {
                if showLeftDrawer {
                    IPadQgisLeftDrawer(
                        viewModel: viewModel,
                        map: map,
                        isDark: isDark,
                        onImportVector: { showVectorPicker = true },
                        onOpenQgisProject: { showQgisProjectPicker = true },
                        onOpenTerrainAnalysis: { showTerrainSheet = true },
                        onOpenAttributeTable: {
                            rightDrawerTab = 0
                            withAnimation(.easeInOut(duration: 0.2)) { showRightDrawer = true }
                        }
                    )
                    .frame(width: 312)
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
                metersPerPoint: liveMetersPerPoint,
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
            showQgisProjectPicker: $showQgisProjectPicker,
            showTerrainSheet: $showTerrainSheet,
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
        .modifier(IPadQgisProV50SheetsModifier(
            viewModel: viewModel,
            isDark: isDark,
            showCrossSectionSheet: $showCrossSectionSheet,
            showCutFillSheet: $showCutFillSheet,
            showDrillholeSheet: $showDrillholeSheet,
            showAreaTonnageSheet: $showAreaTonnageSheet,
            showSplitCompareSheet: $showSplitCompareSheet,
            showArStakeoutSheet: $showArStakeoutSheet,
            showLidarSheet: $showLidarSheet,
            showGeofenceSheet: $showGeofenceSheet,
            showCollabSheet: $showCollabSheet
        ))
        .modifier(IPadV6SuperStudioSheetsModifier(
            viewModel: viewModel,
            isDark: isDark,
            showSuperToolbox: $showSuperToolbox,
            activeV6Action: $activeV6Action,
            showPointCloudPicker: $showPointCloudPicker,
            showExportSheet: $showExportSheet,
            showCrossSectionSheet: $showCrossSectionSheet,
            showCutFillSheet: $showCutFillSheet,
            showAreaTonnageSheet: $showAreaTonnageSheet,
            showSplitCompareSheet: $showSplitCompareSheet,
            showDrillholeSheet: $showDrillholeSheet,
            showArStakeoutSheet: $showArStakeoutSheet,
            showLidarSheet: $showLidarSheet
        ))
    }

    // MARK: - Center Canvas & Floating HUDs

    private var centerMapWorkspace: some View {
        ZStack {
            mapCanvasView

            // Top Floating Banners & Active Tool HUD
            VStack(spacing: 8) {
                if let alert = viewModel.geofenceAlert {
                    HStack(spacing: 8) {
                        Button {
                            showGeofenceSheet = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.white)
                                Text(alert.isInside
                                     ? "ANDA BERADA DI ZONA TIDAK AMAN: \(alert.zoneName.uppercased())"
                                     : "PERINGATAN: \(Int(alert.distanceToEdgeMeters))m dari \(alert.zoneName)")
                                    .font(.caption.weight(.heavy))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                        Spacer()
                        Button {
                            viewModel.toggleUnsafeRadiusMute()
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: viewModel.unsafeRadiusMuted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                    .font(.caption2.weight(.bold))
                                Text(viewModel.unsafeRadiusMuted ? "Bunyikan" : "Bisukan")
                                    .font(.caption2.weight(.bold))
                            }
                            .foregroundColor(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Color.black.opacity(0.28))
                            .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .ammLiquidGlass(cornerRadius: 12, isDark: true, tint: Color(hex: 0xB91C1C))
                    .frame(maxWidth: 660)
                }

                if viewModel.outOfBoundsGpsBanner {
                    HStack(spacing: 8) {
                        Image(systemName: "location.slash.fill")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                        Text("Peta di luar lokasi GPS")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                        Spacer()
                        Button {
                            viewModel.outOfBoundsGpsBanner = false
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundColor(.white.opacity(0.85))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .ammLiquidGlass(cornerRadius: 12, isDark: true, tint: Color(hex: 0xD97706))
                    .frame(maxWidth: 460)
                }

                if viewModel.isTouchLocked {
                    HStack(spacing: 10) {
                        Image(systemName: "drop.fill")
                            .font(.caption.weight(.bold))
                            .foregroundColor(Color(hex: 0x38BDF8))
                        Text("Layar Terkunci (Mode Hujan)")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                        Spacer()
                        Button("Buka Kunci") {
                            viewModel.toggleTouchLock()
                        }
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Color(hex: 0x0284C7))
                        .clipShape(Capsule())
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .ammLiquidGlass(cornerRadius: 12, isDark: true, tint: Color(hex: 0x0F172A))
                    .frame(maxWidth: 460)
                }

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
                    .frame(maxWidth: 620)
                }

                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 8) {
                        if viewModel.gpsState.isCompassAvailable {
                            CompassBadgeOverlay(gpsState: viewModel.gpsState) {
                                showCompassSheet = true
                            }
                        }
                        if viewModel.gpsState.isExternalRtk {
                            RtkNivoBulatView(rtkTilt: viewModel.gpsState.rtkTilt)
                        }
                    }
                    Spacer()
                }

                Spacer()

                HStack(alignment: .bottom, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        if let mpp = liveMetersPerPoint, mpp > 0, mpp.isFinite {
                            CartographicScaleBarView(metersPerPoint: mpp, isDark: isDark)
                        }

                        if !map.isOsmMap && viewModel.showBingSatelliteUnderlay {
                            HStack(spacing: 10) {
                                Image(systemName: "square.stack.3d.down.right.fill")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(Color(hex: 0x38BDF8))
                                Text("Transparansi Peta")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(.white)
                                Slider(value: $viewModel.rasterOpacity, in: 0.0...1.0)
                                    .tint(Color(hex: 0x38BDF8))
                                Text("\(Int((viewModel.rasterOpacity * 100).rounded()))%")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundColor(.white)
                                    .frame(width: 34, alignment: .trailing)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .ammLiquidGlass(cornerRadius: 14, isDark: true, tint: Color(hex: 0x0F172A))
                            .frame(maxWidth: 360)
                        }

                        if viewModel.stakeoutQueue.count > 1, let target = viewModel.stakeoutTarget {
                            HStack(spacing: 8) {
                                Image(systemName: "list.number")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(Color(hex: 0xFDE68A))
                                Text("Patok \(viewModel.stakeoutQueueIndex + 1)/\(viewModel.stakeoutQueue.count) • \(target.label)")
                                    .font(.caption.weight(.bold))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                Spacer()
                                Button("Patok Berikutnya ✓") {
                                    viewModel.advanceStakeoutQueue(markCurrentDone: true)
                                }
                                .font(.caption2.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color(hex: 0x059669))
                                .clipShape(Capsule())
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .ammLiquidGlass(cornerRadius: 14, isDark: true, tint: Color(hex: 0x0F172A))
                            .frame(maxWidth: 420)
                        }

                        if let target = viewModel.stakeoutTarget {
                            StakeoutHudCard(
                                target: target,
                                originGeo: viewModel.gpsState.geoPoint ?? viewModel.crosshairGeo,
                                usingGpsOrigin: viewModel.gpsState.geoPoint != nil,
                                utmZonePref: viewModel.selectedUtmZone,
                                isDark: isDark,
                                headingDeg: viewModel.gpsState.bearing,
                                onFocus: { viewModel.focusOnStakeoutTarget() },
                                onSavePoint: { viewModel.saveStakeoutAsPlacemark() },
                                onEditTarget: { showStakeoutSheet = true },
                                onClose: { viewModel.clearStakeout() }
                            )
                            .frame(maxWidth: 420)
                        }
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
                showLabels: viewModel.showMapLabels,
                hazardZones: viewModel.hazardZones,
                mouseSnappingEnabled: viewModel.vertexSnappingEnabled,
                pencilFreehandEnabled: viewModel.freehandSketchEnabled,
                isTouchLocked: viewModel.isTouchLocked,
                isFollowingGps: viewModel.isFollowingGps,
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
                    viewModel.appendMeasurePoint(geo, fromMouse: false)
                },
                onDigitizeTapGeo: { geo in
                    viewModel.appendDigitizeVertex(geo, fromMouse: false)
                },
                onDigitizedFeatureTapped: { feat in
                    viewModel.selectedDigitizedFeature = feat
                },
                onZoomChanged: { z in
                    viewModel.currentZoomLevel = z
                    viewModel.scheduleHandoffBroadcast()
                },
                onPlacemarkMoved: { pm, newGeo in
                    viewModel.movePlacemarkOnOsm(pm, to: newGeo)
                },
                onMetersPerPointChanged: { mpp in
                    liveMetersPerPoint = mpp
                },
                snapCandidateProvider: { raw in
                    viewModel.nearestSnapTarget(for: raw)
                },
                onMouseSnapTapGeo: { geo in
                    if viewModel.toolMode == .measureDistance {
                        viewModel.appendMeasurePoint(geo, fromMouse: true)
                    } else {
                        viewModel.appendDigitizeVertex(geo, fromMouse: true)
                    }
                },
                onPencilFreehandCompleted: { pts in
                    viewModel.completePencilFreehandStroke(pts)
                },
                onUserManualPan: {
                    viewModel.isFollowingGps = false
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
                showLabels: viewModel.showMapLabels,
                hillshadeOverlay: viewModel.showHillshade ? viewModel.activeHillshadeImage : nil,
                hillshadeOpacity: viewModel.hillshadeOpacity,
                hazardZones: viewModel.hazardZones,
                mouseSnappingEnabled: viewModel.vertexSnappingEnabled,
                pencilFreehandEnabled: viewModel.freehandSketchEnabled,
                showBingSatelliteUnderlay: viewModel.showBingSatelliteUnderlay,
                isTouchLocked: viewModel.isTouchLocked,
                isFollowingGps: viewModel.isFollowingGps,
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
                    viewModel.appendMeasurePoint(geo, fromMouse: false)
                },
                onCalibrateTap: { pp in
                    viewModel.recordCalibrationPagePoint(pp)
                },
                onDigitizeTapGeo: { geo in
                    viewModel.appendDigitizeVertex(geo, fromMouse: false)
                },
                onDigitizedFeatureTapped: { feat in
                    viewModel.selectedDigitizedFeature = feat
                },
                onZoomChanged: { z in
                    viewModel.currentZoomLevel = z
                    viewModel.scheduleHandoffBroadcast()
                },
                onPlacemarkMoved: { pm, newPage in
                    viewModel.movePlacemarkOnPdf(pm, to: newPage)
                },
                onMetersPerPointChanged: { mpp in
                    liveMetersPerPoint = mpp
                },
                snapCandidateProvider: { raw in
                    viewModel.nearestSnapTarget(for: raw)
                },
                onMouseSnapTapGeo: { geo in
                    if viewModel.toolMode == .measureDistance {
                        viewModel.appendMeasurePoint(geo, fromMouse: true)
                    } else {
                        viewModel.appendDigitizeVertex(geo, fromMouse: true)
                    }
                },
                onPencilFreehandCompleted: { pts in
                    viewModel.completePencilFreehandStroke(pts)
                },
                onUserManualPan: {
                    viewModel.isFollowingGps = false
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
        .ammLiquidGlass(cornerRadius: 12, isDark: true, tint: Color(hex: 0x064E3B))
        .frame(maxWidth: 620)
    }

    private var canvasFabColumn: some View {
        VStack(spacing: 8) {
            if map.isOsmMap {
                fabButton(icon: "globe.asia.australia.fill", tint: Color(hex: 0x0284C7)) {
                    viewModel.cycleOsmBasemapStyle()
                }
            } else if map.transform.isGeoreferenced {
                fabButton(
                    icon: "globe.asia.australia.fill",
                    tint: viewModel.showBingSatelliteUnderlay ? .white : Color(hex: 0x0284C7),
                    bgTint: viewModel.showBingSatelliteUnderlay ? Color(hex: 0x0284C7) : nil
                ) {
                    viewModel.toggleBingSatelliteUnderlay()
                }
                .help("Overlay Satelit Bing")
            }
            fabButton(
                icon: viewModel.isTouchLocked ? "lock.fill" : "lock.open",
                tint: viewModel.isTouchLocked ? .white : AMMTheme.onSurface(isDark: isDark),
                bgTint: viewModel.isTouchLocked ? Color(hex: 0x0284C7) : nil
            ) {
                viewModel.toggleTouchLock()
            }
            .help("Kunci Layar Mode Hujan")
            fabButton(
                icon: viewModel.isFollowingGps
                    ? "location.north.line.fill"
                    : (viewModel.gpsState.hasFix ? "location.fill" : "location"),
                tint: viewModel.isFollowingGps
                    ? .white
                    : (viewModel.gpsState.hasFix ? Color(hex: 0x2563EB) : AMMTheme.onSurface(isDark: isDark)),
                bgTint: viewModel.isFollowingGps ? Color(hex: 0x2563EB) : nil
            ) {
                viewModel.focusOnGps()
            }
            .help(viewModel.isFollowingGps ? "Mengikuti Lokasi GPS" : "Pusatkan ke Lokasi GPS")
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

    private func fabButton(icon: String, tint: Color, bgTint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 42, height: 42)
                .ammLiquidGlassCircle(isDark: isDark, tint: bgTint)
        }
    }
}

// MARK: - Top Ribbon

private struct IPadQgisTopRibbon: View {
    @ObservedObject var viewModel: MapViewModel
    @ObservedObject var handoffManager = HandoffManager.shared
    let map: PdfMapRecord
    let isDark: Bool
    @Binding var showLeftDrawer: Bool
    @Binding var showRightDrawer: Bool

    let onImportVector: () -> Void
    let onImportRaster: () -> Void
    let onOpenQgisProject: () -> Void
    let onImportPointCloud: () -> Void
    let onOpenAiCopilot: () -> Void
    let onOpenSuperToolbox: () -> Void
    let onOpenQgisPlugins: () -> Void
    let onOpenCadEditor: () -> Void
    let onOpenSmartPaste: () -> Void
    let onOpenWorkspaceFolder: () -> Void
    let onOpenTerrainAnalysis: () -> Void
    let onOpenCrossSection: () -> Void
    let onOpenCutFill: () -> Void
    let onOpenDrillhole: () -> Void
    let onOpenAreaTonnage: () -> Void
    let onOpenSplitCompare: () -> Void
    let onOpenArStakeout: () -> Void
    let onOpenLidar: () -> Void
    let onOpenGeofence: () -> Void
    let onOpenLiveCollab: () -> Void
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
                Image(systemName: "chevron.left")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(0.14))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .help("Kembali ke Pustaka")

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showLeftDrawer.toggle() }
            } label: {
                Image(systemName: "sidebar.left")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundColor(showLeftDrawer ? Color(hex: 0x6EE7B7) : .white.opacity(0.8))
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(showLeftDrawer ? 0.16 : 0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .help("Panel Layer")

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
            .frame(maxWidth: 165, alignment: .leading)
        }
    }

    private var mapTypeLabel: String {
        if map.isOsmMap { return viewModel.osmBasemapStyle.label }
        if map.isRasterTiff { return "GeoTIFF • \(map.transform.crsName)" }
        return map.transform.isGeoreferenced ? "GeoPDF • \(map.transform.crsName)" : "PDF"
    }

    private var digitizeToolGroup: some View {
        HStack(spacing: 6) {
            VulcanHoverIconButton(
                info: VulcanToolInfo(
                    id: "dig_pt", title: "Digitasi Titik", category: "Digitasi QGIS",
                    icon: "mappin.and.ellipse", accentHex: 0x10B981,
                    shortFunction: "Buat titik vektor baru dengan crosshair presisi di atas peta.",
                    outputLabel: "Titik Vektor GIS", previewKind: .digitizePoint
                ),
                isActive: viewModel.toolMode == .digitizePoint
            ) {
                if viewModel.toolMode == .digitizePoint { viewModel.cancelDigitizing() }
                else { viewModel.startDigitize(.point) }
            }

            VulcanHoverIconButton(
                info: VulcanToolInfo(
                    id: "dig_ln", title: "Digitasi Garis", category: "Digitasi QGIS",
                    icon: "scribble.variable", accentHex: 0x0EA5E9,
                    shortFunction: "Gambar polyline jalan tambang, crest, toe, atau garis penampang.",
                    outputLabel: "Polyline + Panjang (m)", previewKind: .offsetBuffer
                ),
                isActive: viewModel.toolMode == .digitizeLine
            ) {
                if viewModel.toolMode == .digitizeLine { viewModel.cancelDigitizing() }
                else { viewModel.startDigitize(.polyline) }
            }

            VulcanHoverIconButton(
                info: VulcanToolInfo(
                    id: "dig_poly", title: "Digitasi Poligon", category: "Digitasi QGIS",
                    icon: "hexagon", accentHex: 0xF59E0B,
                    shortFunction: "Gambar poligon blok ore, pit, atau stockpile + hitung luas m²/Ha otomatis.",
                    outputLabel: "Poligon Blok + Luas", previewKind: .oreBlockSummary
                ),
                isActive: viewModel.toolMode == .digitizePolygon
            ) {
                if viewModel.toolMode == .digitizePolygon { viewModel.cancelDigitizing() }
                else { viewModel.startDigitize(.polygon) }
            }

            VulcanHoverIconButton(
                info: VulcanToolInfo(
                    id: "add_pin", title: "Tambah Pin Survei", category: "Lapangan",
                    icon: "plus.circle", accentHex: 0x22C55E,
                    shortFunction: "Catat titik survei (Grade SAP/LG, Assay, Foto Watermark PT AMM).",
                    outputLabel: "Pin Avenza + Foto", previewKind: .addPin
                ),
                isActive: viewModel.toolMode == .dropPinCrosshair
            ) {
                viewModel.toolMode = (viewModel.toolMode == .dropPinCrosshair) ? .normal : .dropPinCrosshair
            }

            VulcanHoverIconButton(
                info: VulcanToolInfo(
                    id: "meas", title: "Ukur Jarak & Luas", category: "Survei",
                    icon: "ruler", accentHex: 0x38BDF8,
                    shortFunction: "Ukur jarak antar titik, azimuth, dan profil garis langsung di kanvas.",
                    outputLabel: "Jarak Meter & Azimuth", previewKind: .measureDistance
                ),
                isActive: viewModel.toolMode == .measureDistance
            ) {
                if viewModel.toolMode == .measureDistance {
                    viewModel.toolMode = .normal
                    viewModel.measurePoints = []
                } else {
                    viewModel.measurePoints = []
                    viewModel.toolMode = .measureDistance
                }
            }

            VulcanHoverIconButton(
                info: VulcanToolInfo(
                    id: "stake", title: "Stakeout XY", category: "Navigasi",
                    icon: "scope", accentHex: 0xEA580C,
                    shortFunction: "Cari koordinat target UTM/DD/DMS real-time dengan kompas & Dynamic Island.",
                    outputLabel: "Arah & ΔE/ΔN Target", previewKind: .stakeout
                ),
                isActive: viewModel.stakeoutTarget != nil
            ) {
                onOpenStakeout()
            }
        }
    }

    private var gisActionsGroup: some View {
        HStack(spacing: 6) {
            Menu {
                Button(action: onImportVector) {
                    Label("Impor Vektor & 3D (00T, BMF, STR, DTM, MDL, GPKG, SHP, CSV, DXF, KMZ)", systemImage: "cube.transparent")
                }
                Button(action: onImportPointCloud) {
                    Label("Impor Point Cloud Drone (.LAS / .XYZ / .PTS / .ASC)", systemImage: "cloud.fill")
                }
                Button(action: onImportRaster) {
                    Label("Buka Raster (GeoTIFF, ECW, GeoPDF)", systemImage: "photo.on.rectangle.angled")
                }
                Divider()
                Button(action: onOpenQgisProject) {
                    Label("Buka Proyek QGIS (.qgs / .qgz)", systemImage: "folder.badge.gearshape")
                }
            } label: {
                Image(systemName: "doc.badge.plus")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
                    .background(Color(hex: 0x059669))
                    .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            }
            .help("Impor Data GIS, 3D & Point Cloud")

            VulcanHoverIconButton(
                info: VulcanToolInfo(
                    id: "ai_copilot", title: "AMM AI Copilot", category: "Agentic AI",
                    icon: "sparkles", accentHex: 0xA855F7,
                    shortFunction: "Gemini, GPT, Claude & AI Offline On-Device: ketik perintah bebas, AI otomatis pilih & jalankan tools AMM Maps!",
                    outputLabel: "Eksekusi Otomatis Multi-Tool", previewKind: .aiCopilot
                ),
                isActive: false,
                action: onOpenAiCopilot
            )

            VulcanHoverIconButton(
                info: VulcanToolInfo(
                    id: "super_toolbox", title: "Toolbox GIS & Tambang", category: "Vulcan + QGIS",
                    icon: "wrench.and.screwdriver.fill", accentHex: 0x7C3AED,
                    shortFunction: "25+ tools lengkap: Blast Pattern, Pit Shell 3D, Haul Road, TIN, Block Model, Brunton, TARP, EOM, CAD.",
                    outputLabel: "Semua Modul Tambang & GIS", previewKind: .pitBenchShell
                ),
                isActive: false,
                action: onOpenSuperToolbox
            )

            VulcanHoverIconButton(
                info: VulcanToolInfo(
                    id: "qgis_plugins", title: "QGIS Plugin Manager", category: "QGIS Plugins",
                    icon: "puzzlepiece.extension.fill", accentHex: 0x16A34A,
                    shortFunction: "Jelajahi plugins.qgis.org, instal file plugin .zip, jalankan 22 algoritma QGIS & skrip JS.",
                    outputLabel: "Plugin & Processing QGIS", previewKind: .qgisPlugins
                ),
                isActive: false,
                action: onOpenQgisPlugins
            )

            VulcanHoverIconButton(
                info: VulcanToolInfo(
                    id: "cad_edit", title: "CAD Editor & Offset", category: "Survey & CAD",
                    icon: "scissors", accentHex: 0x0284C7,
                    shortFunction: "Offset sejajar, Buffer radius meter, Split poligon jadi 2, Merge poligon & Simplify.",
                    outputLabel: "Geometri CAD Baru", previewKind: .cadEditor
                ),
                isActive: false,
                alignTrailing: true,
                action: onOpenCadEditor
            )

            VulcanHoverIconButton(
                info: VulcanToolInfo(
                    id: "smart_paste", title: "Smart Paste Koordinat", category: "Lapangan",
                    icon: "doc.on.clipboard.fill", accentHex: 0x0EA5E9,
                    shortFunction: "Tempel koordinat UTM/DD/DMS dari WhatsApp → langsung lompat ke lokasi atau Stakeout.",
                    outputLabel: "Fokus / Stakeout Instan", previewKind: .stakeout
                ),
                isActive: false,
                alignTrailing: true,
                action: onOpenSmartPaste
            )

            VulcanHoverIconButton(
                info: VulcanToolInfo(
                    id: "workspace_folder", title: "Folder & Ganti Peta", category: "Proyek",
                    icon: "folder.fill", accentHex: 0x3B82F6,
                    shortFunction: "Kelompokkan peta per Pit/Blok & pindah peta cepat tanpa keluar ke beranda.",
                    outputLabel: "Pindah Peta Cepat", previewKind: .workspaceFolder
                ),
                isActive: false,
                alignTrailing: true,
                action: onOpenWorkspaceFolder
            )

            if map.isRasterTiff {
                VulcanHoverIconButton(
                    info: VulcanToolInfo(
                        id: "terrain", title: "Analisis Terrain", category: "GeoTIFF DEM",
                        icon: "mountain.2.fill", accentHex: 0xB45309,
                        shortFunction: "Render Hillshade 3D & ekstrak garis kontur otomatis dari raster DEM GeoTIFF.",
                        outputLabel: "Hillshade + Kontur", previewKind: .terrainAnalysis
                    ),
                    isActive: viewModel.showHillshade,
                    alignTrailing: true,
                    action: onOpenTerrainAnalysis
                )
            }

            VulcanHoverIconButton(
                info: VulcanToolInfo(
                    id: "export", title: "Ekspor CAD & GIS", category: "Ekspor",
                    icon: "square.and.arrow.up", accentHex: 0x059669,
                    shortFunction: "Ekspor ke KMZ Avenza, AutoCAD DXF (UTM), ESRI Shapefile (.zip), GeoJSON, CSV & .ammpack.",
                    outputLabel: "DXF / SHP / KMZ / AMMPACK", previewKind: .exportCadGis
                ),
                isActive: false,
                alignTrailing: true,
                action: onOpenExport
            )
        }
    }

    private var trailingControlsGroup: some View {
        HStack(spacing: 6) {
            if viewModel.collabStatus.isActive {
                let cSt = viewModel.collabStatus
                Button(action: onOpenLiveCollab) {
                    HStack(spacing: 5) {
                        Circle()
                            .fill(cSt.isConnected ? Color(hex: 0x4ADE80) : Color(hex: 0xFBBF24))
                            .frame(width: 7, height: 7)
                        Text(cSt.isConnected ? "LIVE \(cSt.roomCode) • \(max(1, cSt.members.count))" : "\(cSt.roomCode) • Offline")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(cSt.isConnected ? Color(hex: 0x059669) : Color(hex: 0xB45309))
                    .clipShape(Capsule())
                }
                .help("Kolaborasi Shift Live (\(cSt.userName)/\(cSt.areaName))")
            }

            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showRightDrawer.toggle() }
            } label: {
                Image(systemName: "tablecells")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(showRightDrawer ? Color(hex: 0x6EE7B7) : .white.opacity(0.85))
                    .frame(width: 34, height: 34)
                    .background(Color.white.opacity(showRightDrawer ? 0.16 : 0.08))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
            .help("Tabel Atribut & Inspector")

            Menu {
                Button(action: onOpenLiveCollab) {
                    Label(
                        viewModel.collabStatus.isActive
                            ? "Kolaborasi Shift (LIVE • \(viewModel.collabStatus.roomCode))"
                            : "Kolaborasi Shift (Live)",
                        systemImage: "person.3.fill"
                    )
                }
                Button(action: onOpenHandoff) {
                    Label(handoffManager.isBroadcasting ? "Handoff (Aktif)" : "Handoff (iPhone ↔ iPad)", systemImage: "ipad.and.iphone")
                }
                Button(action: onOpenLocationSource) {
                    Label("Sumber Lokasi", systemImage: "antenna.radiowaves.left.and.right")
                }
                Button(action: onOpenGeofence) {
                    Label("Tambah Radius Tidak Aman", systemImage: "exclamationmark.triangle.fill")
                }
                Divider()
                Button {
                    viewModel.toggleVertexSnapping()
                } label: {
                    Label(viewModel.vertexSnappingEnabled ? "Snapping: Aktif (Mouse)" : "Snapping (Mouse)", systemImage: "magnet")
                }
                Button {
                    viewModel.toggleFreehandSketch()
                } label: {
                    Label(viewModel.freehandSketchEnabled ? "Sketsa Freehand: Aktif (Pencil)" : "Sketsa Freehand (Pencil)", systemImage: "pencil.tip.crop.circle")
                }
                if AMMDeviceCapabilities.supportsLidar {
                    Button(action: onOpenLidar) {
                        Label("3D Scanner LiDAR", systemImage: "cube.transparent")
                    }
                }
                Divider()
                Button(action: onOpenQgisProject) {
                    Label("Buka Proyek QGIS", systemImage: "folder.badge.gearshape")
                }
                if map.isRasterTiff {
                    Button(action: onOpenTerrainAnalysis) {
                        Label("Analisis Terrain", systemImage: "mountain.2.fill")
                    }
                }
                if map.isOsmMap {
                    Menu("Peta Dasar") {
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
                    Label("Kompas", systemImage: "safari")
                }
                Button(action: onOpenElevation) {
                    Label("Elevasi & Barometer", systemImage: "mountain.2.fill")
                }
                Button(action: onOpenTheme) {
                    Label("Tema Tampilan", systemImage: "circle.lefthalf.filled")
                }
                if !map.isOsmMap {
                    Button {
                        viewModel.shareActivePdfMap()
                    } label: {
                        Label(map.isRasterTiff ? "Bagikan GeoTIFF" : "Bagikan PDF", systemImage: "square.and.arrow.up")
                    }
                    Button {
                        viewModel.beginManualCalibration()
                    } label: {
                        Label("Kalibrasi 2-Titik", systemImage: "viewfinder")
                    }
                }
                Button(action: onOpenMapInfo) {
                    Label("Info Peta", systemImage: "info.circle")
                }
                Divider()
                Button(action: onOpenAbout) {
                    Label("Tentang Aplikasi", systemImage: "building.2")
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 19))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
            }
        }
    }

    private func ribbonIconBtn(
        icon: String,
        tooltip: String,
        active: Bool,
        activeColor: Color = Color(hex: 0x10B981),
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundColor(.white)
                .frame(width: 34, height: 34)
                .background(active ? activeColor : Color.white.opacity(0.10))
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .help(tooltip)
    }

    private var ribbonDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.18))
            .frame(width: 1, height: 24)
    }
}

// MARK: - Left Collapsible QGIS-Style Layer Tree / Placemarks / Digitizing Drawer

private struct IPadQgisLeftDrawer: View {
    @ObservedObject var viewModel: MapViewModel
    let map: PdfMapRecord
    let isDark: Bool
    let onImportVector: () -> Void
    let onOpenQgisProject: () -> Void
    let onOpenTerrainAnalysis: () -> Void
    let onOpenAttributeTable: () -> Void

    @State private var selectedTab: Int = 0 // 0 = Layers, 1 = Titik, 2 = Digitasi
    @State private var layerSearch: String = ""
    @State private var expandedLayerIds: Set<String> = []

    private var filteredLayers: [KmlLayerRecord] {
        let q = layerSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return viewModel.kmlLayers }
        return viewModel.kmlLayers.filter {
            $0.name.lowercased().contains(q) || $0.format.rawValue.lowercased().contains(q)
        }
    }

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
            // QGIS Layer Tree Quick Toolbar (Search + Global Labels + Add Layer + Open QGIS Project)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundColor(.secondary)
                TextField("Filter layer...", text: $layerSearch)
                    .font(.caption)
                if !layerSearch.isEmpty {
                    Button { layerSearch = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.caption).foregroundColor(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(AMMTheme.surfaceVariant(isDark: isDark))
            .clipShape(RoundedRectangle(cornerRadius: 8))

            // Global Labels & Digitizing Visibility Bar
            HStack(spacing: 8) {
                Button {
                    viewModel.toggleMapLabels()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: viewModel.showMapLabels ? "checkmark.square.fill" : "square")
                            .foregroundColor(viewModel.showMapLabels ? Color(hex: 0x0284C7) : .secondary)
                        Text("Label Peta")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)

                Button {
                    viewModel.showDigitizedFeatures.toggle()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: viewModel.showDigitizedFeatures ? "checkmark.square.fill" : "square")
                            .foregroundColor(viewModel.showDigitizedFeatures ? Color(hex: 0x10B981) : .secondary)
                        Text("Digitasi (\(viewModel.digitizedFeatures.count))")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.75))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }

            // Imported Vector, Contour, & 3D Mining Layers (Top of Z-Order!)
            HStack {
                Text("LAYER VEKTOR & 3D MINING")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundColor(.secondary)
                Spacer()
                Button("+ Impor", action: onImportVector)
                    .font(.caption2.weight(.bold))
            }
            .padding(.top, 2)

            if !filteredLayers.isEmpty {
                ForEach(Array(filteredLayers.enumerated()), id: \.element.id) { idx, layer in
                    qgisLayerCard(layer: layer, index: idx, totalCount: filteredLayers.count)
                }
            } else if !layerSearch.trimmingCharacters(in: .whitespaces).isEmpty {
                Text("Tidak ada layer yang cocok.")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .padding(.vertical, 6)
            }

            // Optional Active Hillshade Layer Card
            if viewModel.activeHillshadeImage != nil {
                hillshadeLayerCard
            }

            // Base Raster / OSM Layer Card (Bottom of Z-Order just like QGIS!)
            baseRasterLayerCard

            // Bottom Quick Action Buttons
            HStack(spacing: 8) {
                Button(action: onImportVector) {
                    Label("Tambah Layer", systemImage: "plus.square.on.square")
                        .font(.caption2.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.borderedProminent)
                .tint(AMMTheme.fabPrimary(isDark: isDark))

                Button(action: onOpenQgisProject) {
                    Label("Proyek .QGS", systemImage: "folder.badge.gearshape")
                        .font(.caption2.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var hillshadeLayerCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button { viewModel.showHillshade.toggle() } label: {
                    Image(systemName: viewModel.showHillshade ? "checkmark.square.fill" : "square")
                        .foregroundColor(viewModel.showHillshade ? Color(hex: 0xB45309) : .secondary)
                }
                .buttonStyle(.plain)

                Text("SHADE")
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color(hex: 0xB45309))
                    .clipShape(RoundedRectangle(cornerRadius: 4))

                Text("Hillshade Relief")
                    .font(.caption.weight(.bold))
                Spacer()
                Button(action: onOpenTerrainAnalysis) {
                    Image(systemName: "slider.horizontal.3").font(.caption)
                }
                .buttonStyle(.plain)
                Button(role: .destructive) { viewModel.clearHillshade() } label: {
                    Image(systemName: "trash").font(.caption).foregroundColor(.red.opacity(0.8))
                }
                .buttonStyle(.plain)
            }
            HStack(spacing: 6) {
                Text("Opasitas").font(.caption2).foregroundColor(.secondary)
                Slider(value: $viewModel.hillshadeOpacity, in: 0.15...0.95)
                Text("\(Int(viewModel.hillshadeOpacity * 100))%").font(.caption2.monospacedDigit()).frame(width: 34)
            }
        }
        .padding(9)
        .background(Color(hex: 0xB45309).opacity(0.12))
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }

    private var baseRasterLayerCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: map.isOsmMap ? "globe.asia.australia.fill" : (map.isRasterTiff ? "photo.fill" : "doc.richtext.fill"))
                    .foregroundColor(AMMTheme.accent(isDark: isDark))
                VStack(alignment: .leading, spacing: 1) {
                    Text(map.isOsmMap ? "Basemap OpenStreetMap" : (map.isRasterTiff ? "Base Raster GeoTIFF" : "Base GeoPDF"))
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
                if map.isRasterTiff {
                    Button(action: onOpenTerrainAnalysis) {
                        Label("Analisis Hillshade & Kontur DEM", systemImage: "mountain.2.fill")
                            .font(.caption2.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.bordered)
                    .tint(Color(hex: 0xB45309))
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
    }

    private func qgisLayerCard(layer: KmlLayerRecord, index: Int, totalCount: Int) -> some View {
        let isExpanded = expandedLayerIds.contains(layer.id)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 7) {
                // QGIS Checkbox
                Button {
                    viewModel.toggleLayerVisibility(layer)
                } label: {
                    Image(systemName: layer.isVisible ? "checkmark.square.fill" : "square")
                        .font(.system(size: 16))
                        .foregroundColor(layer.isVisible ? AMMTheme.accent(isDark: isDark) : .secondary)
                }
                .buttonStyle(.plain)

                // Format Badge
                Text(layer.format.rawValue)
                    .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                    .foregroundColor(.white)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(Color(hex: layer.format.badgeColorHex))
                    .clipShape(RoundedRectangle(cornerRadius: 4))

                // Name + Feature count
                VStack(alignment: .leading, spacing: 1) {
                    Text(layer.name)
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                    Text("\(layer.featureCount) fitur • \(Int(layer.opacity * 100))%")
                        .font(.system(size: 9.5))
                        .foregroundColor(.secondary)
                }

                Spacer(minLength: 2)

                // Instant 3D Viewer Button for Mining 3D formats (.00t, .bmf, .str, .dtm, .mdl)
                if layer.supports3DViewer {
                    Button {
                        viewModel.open3DViewer(for: layer)
                    } label: {
                        HStack(spacing: 2) {
                            Image(systemName: "cube.fill")
                                .font(.system(size: 9, weight: .bold))
                            Text("3D")
                                .font(.system(size: 9.5, weight: .black))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color(hex: 0xEA580C))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                // Expand / Collapse Layer Options
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if isExpanded { expandedLayerIds.remove(layer.id) }
                        else { expandedLayerIds.insert(layer.id) }
                    }
                } label: {
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundColor(.secondary)
                        .frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
            }

            if isExpanded {
                Divider()
                // Opacity Slider
                HStack(spacing: 6) {
                    Text("Opasitas")
                        .font(.system(size: 10))
                        .foregroundColor(.secondary)
                    Slider(
                        value: Binding(
                            get: { layer.opacity },
                            set: { viewModel.setLayerOpacity(layer, opacity: $0) }
                        ),
                        in: 0.1...1.0
                    )
                    Text("\(Int(layer.opacity * 100))%")
                        .font(.system(size: 10, design: .monospaced))
                        .frame(width: 32)
                }

                // QGIS Layer Quick Action Row (Up/Down Z-order, Labels, Zoom, Table, Delete)
                HStack(spacing: 6) {
                    Button {
                        viewModel.moveLayerUp(layer)
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.caption2.weight(.bold))
                            .frame(width: 26, height: 24)
                    }
                    .buttonStyle(.bordered)
                    .disabled(index == 0)

                    Button {
                        viewModel.moveLayerDown(layer)
                    } label: {
                        Image(systemName: "arrow.down")
                            .font(.caption2.weight(.bold))
                            .frame(width: 26, height: 24)
                    }
                    .buttonStyle(.bordered)
                    .disabled(index >= totalCount - 1)

                    Button {
                        viewModel.toggleLayerLabels(layer)
                    } label: {
                        Image(systemName: layer.showLabels ? "tag.fill" : "tag.slash")
                            .font(.caption2)
                            .foregroundColor(layer.showLabels ? Color(hex: 0x0284C7) : .secondary)
                            .frame(width: 26, height: 24)
                    }
                    .buttonStyle(.bordered)

                    if let firstPt = layer.document?.features.first?.primaryGeoPoint() {
                        Button {
                            viewModel.focusOnGeoPoint(firstPt, zoom: map.isOsmMap ? 15.5 : 3.2)
                        } label: {
                            Image(systemName: "scope")
                                .font(.caption2)
                                .frame(width: 26, height: 24)
                        }
                        .buttonStyle(.bordered)
                    }

                    Button(action: onOpenAttributeTable) {
                        Image(systemName: "tablecells")
                            .font(.caption2)
                            .frame(width: 26, height: 24)
                    }
                    .buttonStyle(.bordered)

                    Spacer()

                    Button(role: .destructive) {
                        viewModel.deleteLayer(layer)
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption2)
                            .foregroundColor(.red)
                            .frame(width: 26, height: 24)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(8)
        .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(isExpanded ? 0.85 : 0.55))
        .clipShape(RoundedRectangle(cornerRadius: 10))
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
                                let authorInfo = pm.collabAuthorSummary()
                                if !authorInfo.isEmpty {
                                    Text("Oleh: \(authorInfo)")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundColor(Color(hex: 0x0F766E))
                                        .lineLimit(1)
                                }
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
                    Text(viewModel.toolMode == .digitizePolygon ? "Digitasi Poligon" : (viewModel.toolMode == .digitizeLine ? "Digitasi Garis" : "Digitasi Titik"))
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                    Text(liveDigitizeMetrics)
                        .font(.caption2.monospacedDigit())
                        .foregroundColor(Color(hex: 0xA7F3D0))
                }
                Spacer()
                if let cg = viewModel.crosshairGeo {
                    Button("+ Crosshair") {
                        viewModel.appendDigitizeVertex(cg, fromMouse: false)
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(hex: 0x0284C7))
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                }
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
                    Button("Simpan") {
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
                    Text("Pasang Pin (Crosshair)")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                    Text("Geser peta ke target lalu tekan Pasang")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.8))
                }
                Spacer()
                Button("Pasang Pin") {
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
                    if let elevSlope = viewModel.measureElevationAndSlope {
                        Text(String(format: "ΔRL %+.1f m • Slope %.1f%% (%.1f°)", elevSlope.deltaRL, elevSlope.slopePct, elevSlope.slopeDeg))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundColor(Color(hex: 0x7DD3FC))
                    } else {
                        Text("\(viewModel.measurePoints.count) titik • Geser crosshair atau ketuk peta")
                            .font(.caption2)
                            .foregroundColor(.white.opacity(0.8))
                    }
                }
                Spacer()
                if let cg = viewModel.crosshairGeo {
                    Button("+ Crosshair") {
                        viewModel.appendMeasurePoint(cg, fromMouse: false)
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(hex: 0x059669))
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                }
                if !viewModel.measurePoints.isEmpty {
                    Button { viewModel.undoMeasurePoint() } label: {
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
        .ammLiquidGlass(cornerRadius: 14, isDark: true, tint: Color(hex: 0x0F172A))
    }
}

// MARK: - Bottom Status Bar

private struct IPadQgisBottomStatusBar: View {
    @ObservedObject var viewModel: MapViewModel
    @ObservedObject var handoffManager = HandoffManager.shared
    let isDark: Bool
    let metersPerPoint: Double?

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

    private var scaleRatioText: String {
        guard let mpp = metersPerPoint, mpp > 0, mpp.isFinite else { return "1 : —" }
        let rawDenom = max(10.0, mpp * 5197.0)
        let nice: Int
        if rawDenom < 100 { nice = max(10, Int((rawDenom / 10.0).rounded()) * 10) }
        else if rawDenom < 1_000 { nice = Int((rawDenom / 50.0).rounded()) * 50 }
        else if rawDenom < 10_000 { nice = Int((rawDenom / 250.0).rounded()) * 250 }
        else if rawDenom < 100_000 { nice = Int((rawDenom / 1_000.0).rounded()) * 1_000 }
        else { nice = Int((rawDenom / 10_000.0).rounded()) * 10_000 }
        let nf = NumberFormatter()
        nf.locale = Locale(identifier: "id_ID")
        nf.numberStyle = .decimal
        return "Skala 1 : \(nf.string(from: NSNumber(value: nice)) ?? "\(nice)")"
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
                Text("UTM \(viewModel.selectedUtmZone.shortCode)")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundColor(Color(hex: 0xFDE68A))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.white.opacity(0.1))
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)

            Text(scaleRatioText)
                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                .foregroundColor(Color(hex: 0xA7F3D0))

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
    @Binding var showQgisProjectPicker: Bool
    @Binding var showTerrainSheet: Bool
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
            .modifier(IPadQgisProV41SheetsModifier(
                viewModel: viewModel,
                isDark: isDark,
                showQgisProjectPicker: $showQgisProjectPicker,
                showTerrainSheet: $showTerrainSheet
            ))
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
                    subtitle: "Pilih zona UTM (46N–54S) untuk koordinat, Stakeout, DXF, SHP, CSV, Vulcan (.00t/.bmf), & Surpac (.str/.dtm/.mdl).",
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
                LocationSourcePickerSheet(isDark: isDark, locationManager: viewModel.locationManager)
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
                    case .dxf: viewModel.exportActiveMapToDxf(destination: dest)
                    case .shapefile: viewModel.exportActiveMapToShapefileZip(destination: dest)
                    case .kml: viewModel.exportKml(destination: dest)
                    case .geoJson: viewModel.exportGeoJson(destination: dest)
                    case .csv: viewModel.exportCsvPoints(destination: dest)
                    case .ammPack: viewModel.exportActiveMapToAmmPack(destination: dest)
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

private struct IPadQgisProV41SheetsModifier: ViewModifier {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Binding var showQgisProjectPicker: Bool
    @Binding var showTerrainSheet: Bool

    func body(content: Content) -> some View {
        content
            .fullScreenCover(item: $viewModel.active3DModel) { model in
                Mining3DViewerSheet(model: model, isDark: isDark)
            }
            .sheet(isPresented: $showQgisProjectPicker) {
                DocumentFilePicker(mode: .qgisProject) { url in
                    viewModel.openQgisProject(from: url)
                }
            }
            .sheet(item: $viewModel.activeQgisProjectSession) { session in
                QgisProjectRelinkerSheet(viewModel: viewModel, session: session, isDark: isDark)
            }
            .sheet(isPresented: $showTerrainSheet) {
                GeoTiffTerrainAnalysisSheet(viewModel: viewModel, isDark: isDark)
                    .presentationDetents([.medium, .large])
            }
            .sheet(item: $viewModel.pendingSurpacDtmCompanion) { pending in
                SurpacCompanionStrSheet(
                    pending: pending,
                    isDark: isDark,
                    onPickedStr: { url in viewModel.attachSurpacCompanionStr(from: url) },
                    onCancel: { viewModel.cancelPendingSurpacDtmCompanion() }
                )
                .presentationDetents([.medium])
            }
    }
}

private struct IPadQgisProV50SheetsModifier: ViewModifier {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Binding var showCrossSectionSheet: Bool
    @Binding var showCutFillSheet: Bool
    @Binding var showDrillholeSheet: Bool
    @Binding var showAreaTonnageSheet: Bool
    @Binding var showSplitCompareSheet: Bool
    @Binding var showArStakeoutSheet: Bool
    @Binding var showLidarSheet: Bool
    @Binding var showGeofenceSheet: Bool
    @Binding var showCollabSheet: Bool

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showCrossSectionSheet) {
                CrossSectionSheet(viewModel: viewModel, isDark: isDark)
            }
            .sheet(isPresented: $showCutFillSheet) {
                CutFillVolumeSheet(viewModel: viewModel, isDark: isDark)
            }
            .sheet(isPresented: $showDrillholeSheet) {
                DrillholeImportSheet(viewModel: viewModel, isDark: isDark)
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showAreaTonnageSheet) {
                AreaTonnageCalculatorSheet(viewModel: viewModel, isDark: isDark)
            }
            .fullScreenCover(isPresented: $showSplitCompareSheet) {
                SplitMapComparisonSheet(viewModel: viewModel, isDark: isDark)
            }
            .fullScreenCover(isPresented: $showArStakeoutSheet) {
                ARStakeoutOverlaySheet(viewModel: viewModel, isDark: isDark)
            }
            .fullScreenCover(isPresented: $showLidarSheet) {
                LidarSlopeStockpileSheet(viewModel: viewModel, isDark: isDark)
            }
            .sheet(isPresented: $showGeofenceSheet) {
                UnsafeRadiusSheet(viewModel: viewModel, isDark: isDark)
                    .presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showCollabSheet) {
                LiveCollabShiftSheet(viewModel: viewModel, isDark: isDark)
                    .presentationDetents([.medium, .large])
            }
    }
}

private struct IPadV6SuperStudioSheetsModifier: ViewModifier {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Binding var showSuperToolbox: Bool
    @Binding var activeV6Action: IPadSuperToolboxAction?
    @Binding var showPointCloudPicker: Bool
    @Binding var showExportSheet: Bool
    @Binding var showCrossSectionSheet: Bool
    @Binding var showCutFillSheet: Bool
    @Binding var showAreaTonnageSheet: Bool
    @Binding var showSplitCompareSheet: Bool
    @Binding var showDrillholeSheet: Bool
    @Binding var showArStakeoutSheet: Bool
    @Binding var showLidarSheet: Bool

    func body(content: Content) -> some View {
        content
            .sheet(isPresented: $showSuperToolbox) {
                IPadSuperToolboxSheet(isDark: isDark) { action in
                    handleToolboxAction(action)
                }
            }
            .sheet(item: $activeV6Action) { action in
                v6SheetView(for: action)
            }
            .fileImporter(
                isPresented: $showPointCloudPicker,
                allowedContentTypes: [.data, .plainText, .commaSeparatedText],
                allowsMultipleSelection: false
            ) { result in
                if case .success(let urls) = result, let url = urls.first {
                    viewModel.importDronePointCloud(from: url)
                }
            }
    }

    private func handleToolboxAction(_ action: IPadSuperToolboxAction) {
        switch action {
        case .crossSection:
            showCrossSectionSheet = true
        case .cutFillVolume, .eomCutFillBeritaAcara:
            showCutFillSheet = true
        case .areaTonnage:
            showAreaTonnageSheet = true
        case .splitCompare:
            showSplitCompareSheet = true
        case .drillhole3D:
            showDrillholeSheet = true
        case .arStakeout:
            showArStakeoutSheet = true
        case .lidarScanner:
            if AMMDeviceCapabilities.supportsLidar {
                showLidarSheet = true
            } else {
                viewModel.showToast("Perangkat iPad ini tidak dilengkapi sensor LiDAR.")
            }
        case .dronePointCloudImport:
            showPointCloudPicker = true
        case .exportDxfAndShp:
            showExportSheet = true
        default:
            activeV6Action = action
        }
    }

    @ViewBuilder
    private func v6SheetView(for action: IPadSuperToolboxAction) -> some View {
        switch action {
        case .aiCopilot:
            IPadAiCopilotSheet(viewModel: viewModel, isDark: isDark) { nextAction in
                handleToolboxAction(nextAction)
            }
        case .qgisPluginManager:
            QgisPluginManagerSheet(viewModel: viewModel, isDark: isDark)
        case .gridBlastPattern:
            GridBlastPatternSheet(viewModel: viewModel, isDark: isDark)
        case .haulRoadGradeAndFleet:
            HaulRoadGradeAndFleetSheet(viewModel: viewModel, isDark: isDark)
        case .pitBenchShell:
            PitBenchShellSheet(viewModel: viewModel, isDark: isDark)
        case .tinSurfaceBuilder:
            TinSurfaceAndContourSheet(viewModel: viewModel, isDark: isDark)
        case .offsetAndBuffer, .cadMiniEditor:
            OffsetBufferAndCadEditorSheet(viewModel: viewModel, isDark: isDark)
        case .surveyControllerImport:
            SurveyControllerAndSiteLocSheet(viewModel: viewModel, isDark: isDark, initialTab: 0)
        case .siteLocalization:
            SurveyControllerAndSiteLocSheet(viewModel: viewModel, isDark: isDark, initialTab: 1)
        case .oreBlockSummary:
            OreBlockAndBlockModelSlicerSheet(viewModel: viewModel, isDark: isDark, initialTab: 0)
        case .blockModelSlicer:
            OreBlockAndBlockModelSlicerSheet(viewModel: viewModel, isDark: isDark, initialTab: 1)
        case .boreholeLogger:
            BoreholeLoggerAndStripLogSheet(viewModel: viewModel, isDark: isDark)
        case .bruntonCompass:
            BruntonAndSlopeMonitorSheet(viewModel: viewModel, isDark: isDark, initialTab: 0)
        case .slopeDisplacement:
            BruntonAndSlopeMonitorSheet(viewModel: viewModel, isDark: isDark, initialTab: 1)
        case .photoMarkup:
            PhotoMarkupEditorSheet(viewModel: viewModel, isDark: isDark)
        case .smartCoordPaste:
            SmartCoordPasteSheet(viewModel: viewModel, isDark: isDark)
        case .layerSymbology:
            LayerSymbologyAndWorkspaceSheet(viewModel: viewModel, mode: 0, isDark: isDark)
        case .workspaceFolderManager:
            LayerSymbologyAndWorkspaceSheet(viewModel: viewModel, mode: 1, isDark: isDark)
        case .projectPackageAmmPack:
            LayerSymbologyAndWorkspaceSheet(viewModel: viewModel, mode: 2, isDark: isDark)
        default:
            EmptyView()
        }
    }
}

