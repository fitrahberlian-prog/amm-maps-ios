import SwiftUI

struct MapZoomCommand: Equatable {
    enum Action: Equatable {
        case zoomIn
        case zoomOut
        case reset
    }
    let action: Action
    let nonce = UUID()
}

/// Main interactive Map Viewer screen matching Android AMM Maps v2.7.0 layout:
/// Floating dark-green top bar, dark live Coordinate + UTM + GPS + Elevation HUD strip,
/// right-side circular FAB stack, Stakeout HUD card, and 5-action bottom pill bar.
struct MapViewerView: View {
    @ObservedObject var viewModel: MapViewModel
    let map: PdfMapRecord
    let isDark: Bool

    @State private var showVectorPicker = false
    @State private var showLayersSheet = false
    @State private var showUtmZoneSheet = false
    @State private var showElevationSheet = false
    @State private var showStakeoutSheet = false
    @State private var showMapInfoSheet = false
    @State private var showAboutSheet = false
    @State private var showExportDialog = false
    @State private var showThemeSheet = false
    @State private var showCompassSheet = false
    @State private var showLocationSourceSheet = false
    @State private var showRtkClientSheet = false
    @State private var showHandoffSheet = false
    @State private var showHandoffImportPicker = false
    @State private var showArStakeout = false
    @State private var showLidarScanner = false
    @State private var showGeofenceSheet = false
    @State private var showCollabSheet = false
    @State private var showMoreMenuSheet = false
    @State private var dismissedCompassAlert = false
    @State private var zoomCommand: MapZoomCommand? = nil
    @State private var latestCrosshairPagePoint = PagePoint(x: 0.5, y: 0.5)
    @State private var liveMetersPerPoint: Double? = nil

    var body: some View {
        ZStack {
            // Interactive Map Canvas (GeoPDF / GeoTIFF or OSM)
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
                    },
                    onPlacemarkMoved: { pm, newGeo in
                        viewModel.movePlacemarkOnOsm(pm, to: newGeo)
                    },
                    onMetersPerPointChanged: { mpp in
                        liveMetersPerPoint = mpp
                    },
                    onUserManualPan: {
                        viewModel.isFollowingGps = false
                    }
                )
                .ignoresSafeArea()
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
                    hazardZones: viewModel.hazardZones,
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
                    },
                    onPlacemarkMoved: { pm, newPage in
                        viewModel.movePlacemarkOnPdf(pm, to: newPage)
                    },
                    onMetersPerPointChanged: { mpp in
                        liveMetersPerPoint = mpp
                    },
                    onUserManualPan: {
                        viewModel.isFollowingGps = false
                    }
                )
                .ignoresSafeArea()
            }

            // Floating HUD Overlays
            VStack(spacing: 0) {
                topOverlay
                    .padding(.horizontal, 10)
                    .padding(.top, 6)

                if viewModel.collabStatus.isActive {
                    let cSt = viewModel.collabStatus
                    Button {
                        showCollabSheet = true
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(cSt.isConnected ? Color(hex: 0x4ADE80) : Color(hex: 0xFBBF24))
                                .frame(width: 8, height: 8)
                            Text(
                                cSt.isConnected
                                    ? "LIVE • \(cSt.roomCode) • \(max(1, cSt.members.count)) tim (\(cSt.userName)/\(cSt.areaName))"
                                    : "\(cSt.roomCode) • Offline\(cSt.pendingQueueCount > 0 ? " (Antre \(cSt.pendingQueueCount))" : "")"
                            )
                            .font(.caption2.weight(.bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                            Spacer()
                            Text("Detail")
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(Color(hex: 0xA7F3D0))
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(cSt.isConnected ? Color(hex: 0x065F46, alpha: 0.92) : Color(hex: 0x92400E, alpha: 0.92))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
                }

                Spacer()

                HStack(alignment: .bottom) {
                    if let mpp = liveMetersPerPoint, mpp > 0, mpp.isFinite {
                        CartographicScaleBarView(metersPerPoint: mpp, isDark: isDark)
                            .padding(.leading, 10)
                    }
                    Spacer()
                    rightFabCluster
                }
                .padding(.trailing, 10)
                .padding(.bottom, 10)

                if let alert = viewModel.geofenceAlert {
                    HStack(spacing: 8) {
                        Button {
                            showGeofenceSheet = true
                        } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.white)
                                Text(alert.isInside
                                     ? "ZONA TIDAK AMAN: \(alert.zoneName.uppercased())"
                                     : "\(Int(alert.distanceToEdgeMeters)) m dari \(alert.zoneName)")
                                    .font(.caption.weight(.heavy))
                                    .foregroundColor(.white)
                                    .lineLimit(2)
                                Spacer()
                            }
                        }
                        .buttonStyle(.plain)

                        if alert.isInside {
                            Button {
                                viewModel.toggleUnsafeRadiusMute()
                            } label: {
                                Text(viewModel.unsafeRadiusMuted ? "Bunyikan" : "Bisukan")
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.black.opacity(0.32))
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(Color(hex: 0xB91C1C, alpha: 0.94))
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .padding(.horizontal, 10)
                    .padding(.bottom, 6)
                }

                bottomOverlay
                    .padding(.horizontal, 10)
                    .padding(.bottom, 8)
            }
        }
        // MARK: - v5.1 Apple Hardware & Unsafe Radius Sheets
        .fullScreenCover(isPresented: $showArStakeout) {
            ARStakeoutOverlaySheet(viewModel: viewModel, isDark: isDark)
        }
        .fullScreenCover(isPresented: $showLidarScanner) {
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
        .sheet(isPresented: $showMoreMenuSheet) {
            MapMoreOptionsSheet(
                isOsmMap: map.isOsmMap,
                currentBasemap: viewModel.osmBasemapStyle,
                collabBadgeText: viewModel.collabStatus.isActive ? "LIVE • \(viewModel.collabStatus.roomCode)" : nil,
                onSelectBasemap: { style in
                    viewModel.setOsmBasemapStyle(style)
                    showMoreMenuSheet = false
                },
                onLiveCollab: {
                    showMoreMenuSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showCollabSheet = true }
                },
                onLocationSource: {
                    showMoreMenuSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showLocationSourceSheet = true }
                },
                onRtkClient: {
                    showMoreMenuSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showRtkClientSheet = true }
                },
                onHandoff: {
                    showMoreMenuSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showHandoffSheet = true }
                },
                onArStakeout: {
                    showMoreMenuSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showArStakeout = true }
                },
                onLidar: {
                    showMoreMenuSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showLidarScanner = true }
                },
                onUnsafeRadius: {
                    showMoreMenuSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showGeofenceSheet = true }
                },
                onTheme: {
                    showMoreMenuSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showThemeSheet = true }
                },
                onSharePdf: {
                    showMoreMenuSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { viewModel.shareActivePdfMap() }
                },
                onMapInfo: {
                    showMoreMenuSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showMapInfoSheet = true }
                },
                onExportKmz: {
                    showMoreMenuSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showExportDialog = true }
                },
                onCalibrate: {
                    showMoreMenuSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { viewModel.beginManualCalibration() }
                },
                onAbout: {
                    showMoreMenuSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { showAboutSheet = true }
                }
            )
            .presentationDetents([.medium, .large])
        }
        // MARK: - Sheets & Dialogs
        .sheet(isPresented: $showVectorPicker) {
            DocumentFilePicker(mode: .vectorLayer) { url in
                viewModel.importVectorFile(from: url)
            }
        }
        .sheet(isPresented: $showLayersSheet) {
            LayersAndPointsSheet(
                viewModel: viewModel,
                isDark: isDark,
                onImportVector: {
                    showLayersSheet = false
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        showVectorPicker = true
                    }
                }
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showUtmZoneSheet) {
            IndonesiaUtmZonePickerSheet(
                selectedZone: viewModel.selectedUtmZone,
                isDark: isDark,
                title: "Zona WGS 1984 UTM Indonesia",
                subtitle: "Pilih zona UTM (46N–54S) untuk tampilan koordinat, Stakeout, dan impor DXF.",
                allowAuto: true,
                onSelect: { zone in
                    viewModel.setUtmZone(zone)
                    viewModel.showToast("Zona UTM: \(zone.shortCode)")
                }
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $viewModel.pendingDxfImport) { pending in
            IndonesiaUtmZonePickerSheet(
                selectedZone: viewModel.effectiveUtmZone(for: nil),
                isDark: isDark,
                title: "Pilih Zona UTM untuk DXF",
                subtitle: "File '\(pending.displayName).dxf' menggunakan koordinat meter UTM. Pilih zona WGS 1984 UTM Indonesia:",
                allowAuto: false,
                onSelect: { zone in
                    viewModel.confirmPendingDxfWithUtmZone(zone)
                },
                onCancel: {
                    viewModel.cancelPendingDxfImport()
                }
            )
            .presentationDetents([.medium, .large])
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
            .presentationDetents([.medium, .large])
        }
        .sheet(item: $viewModel.editingDigitizedDraft) { draft in
            DigitizedFeatureEditorSheet(
                initialDraft: draft,
                isDark: isDark,
                onSave: { viewModel.saveDigitizedDraft($0) },
                onCancel: { viewModel.editingDigitizedDraft = nil }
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
        .sheet(isPresented: $showHandoffSheet) {
            ContinuityHandoffSheet(viewModel: viewModel, isDark: isDark) {
                showHandoffImportPicker = true
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showHandoffImportPicker) {
            DocumentFilePicker(mode: .handoffSession) { url in
                viewModel.importHandoffSessionPackage(from: url)
            }
        }
        .sheet(isPresented: $showElevationSheet) {
            ElevationCalibrationSheet(viewModel: viewModel, isDark: isDark)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showStakeoutSheet) {
            StakeoutInputSheet(
                initialZone: viewModel.effectiveUtmZone(for: viewModel.crosshairGeo),
                crosshairGeo: viewModel.crosshairGeo,
                existingTarget: viewModel.stakeoutTarget,
                isDark: isDark,
                onStartStakeout: { target in
                    viewModel.startStakeout(target)
                }
            )
            .presentationDetents([.large])
        }
        .sheet(item: $viewModel.editingDraft) { draft in
            PlacemarkEditorSheet(
                initialDraft: draft,
                viewModel: viewModel,
                isDark: isDark
            )
            .presentationDetents([.large])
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
            .presentationDetents([.medium, .large])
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
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $viewModel.pendingCalibrationGeoPrompt) {
            CalibrationCoordSheet(
                pointNumber: viewModel.toolMode == .calibratePoint1 ? 1 : 2,
                gpsGeo: viewModel.gpsState.geoPoint,
                utmZone: viewModel.effectiveUtmZone(for: nil),
                isDark: isDark,
                onSubmit: { geo in
                    viewModel.submitCalibrationGeoPoint(geo)
                },
                onCancel: {
                    viewModel.cancelCalibration()
                }
            )
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showMapInfoSheet) {
            MapInfoSheet(map: map, isDark: isDark)
                .presentationDetents([.medium])
        }
        .sheet(isPresented: $showAboutSheet) {
            AboutAppSheet(isDark: isDark)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showThemeSheet) {
            ThemeModePickerSheet(
                selectedMode: viewModel.themeMode,
                isDark: isDark,
                onSelect: { viewModel.setThemeMode($0) }
            )
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showCompassSheet) {
            CompassAndCalibrationSheet(
                gpsState: viewModel.gpsState,
                isDark: isDark
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showLocationSourceSheet) {
            LocationSourcePickerSheet(isDark: isDark, locationManager: viewModel.locationManager)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showRtkClientSheet) {
            RtkGnssClientSheet(locationManager: viewModel.locationManager, isDark: isDark)
                .presentationDetents([.large])
        }
        .sheet(item: $viewModel.pendingExport) { payload in
            switch payload.destination {
            case .saveToDevice:
                DocumentExportPicker(url: payload.url) { saved in
                    if saved {
                        viewModel.showToast("File \(payload.url.lastPathComponent) tersimpan di perangkat")
                    }
                }
            case .airDrop:
                ShareActivitySheet(
                    items: [payload.url],
                    excludedActivityTypes: [
                        .addToReadingList,
                        .assignToContact,
                        .copyToPasteboard,
                        .markupAsPDF,
                        .openInIBooks,
                        .postToFacebook,
                        .postToFlickr,
                        .postToTencentWeibo,
                        .postToTwitter,
                        .postToVimeo,
                        .postToWeibo,
                        .print,
                        .saveToCameraRoll
                    ]
                )
            case .whatsApp:
                ShareActivitySheet(items: [payload.url])
            case .otherPlatforms:
                ShareActivitySheet(items: [payload.url])
            }
        }
        .sheet(isPresented: $showExportDialog) {
            ExportOptionsSheet(
                pointCount: viewModel.placemarks.count,
                isDark: isDark,
                onExport: { format, destination in
                    if destination == .whatsApp,
                       let waUrl = URL(string: "whatsapp://"),
                       !UIApplication.shared.canOpenURL(waUrl) {
                        viewModel.showToast("WhatsApp tidak terdeteksi — pilih aplikasi di menu berbagi")
                    }
                    switch format {
                    case "CSV":
                        viewModel.exportPlacemarksCsv(destination: destination)
                    case "KML":
                        viewModel.exportKml(destination: destination)
                    default:
                        viewModel.exportKmz(destination: destination)
                    }
                }
            )
            .presentationDetents([.medium])
        }
    }

    // MARK: - Top Floating Header + Live Coordinate/Elevation HUD Strip

    private var topOverlay: some View {
        VStack(spacing: 6) {
            // Header Bar
            HStack(spacing: 6) {
                Button {
                    viewModel.closeActiveMap()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundColor(.white)
                        .frame(width: 36, height: 36)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(map.name)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(.white)
                        .lineLimit(1)
                    Text(headerSubtitle)
                        .font(.caption2)
                        .foregroundColor(
                            (map.isOsmMap || map.transform.isGeoreferenced)
                                ? Color(hex: 0xA7F3D0)
                                : Color(hex: 0xFDE68A)
                        )
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Button {
                    showThemeSheet = true
                } label: {
                    Image(systemName: viewModel.themeMode == .system
                          ? "circle.lefthalf.filled"
                          : (viewModel.themeMode == .light ? "sun.max.fill" : "moon.fill"))
                        .font(.system(size: 16))
                        .foregroundColor(isDark ? Color(hex: 0xFDE047) : .white)
                        .frame(width: 34, height: 34)
                }

                Button {
                    showMoreMenuSheet = true
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.system(size: 19))
                        .foregroundColor(.white)
                        .frame(width: 34, height: 34)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .ammLiquidGlass(cornerRadius: 16, isDark: true, tint: AMMTheme.headerBackground(isDark: isDark))

            // Live Coordinate, UTM Zone, GPS & Calibrated Elevation HUD Strip
            VStack(spacing: 4) {
                HStack(spacing: 6) {
                    // Tap coordinate to cycle UTM -> DD -> DMS
                    Button {
                        viewModel.cycleCoordFormat()
                    } label: {
                        HStack(spacing: 5) {
                            Text(viewModel.coordFormat.rawValue)
                                .font(.system(size: 10, weight: .bold))
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(Color(hex: 0x22C55E).opacity(0.24))
                                .foregroundColor(Color(hex: 0x86EFAC))
                                .clipShape(RoundedRectangle(cornerRadius: 4))

                            Text(liveCoordinateText)
                                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(.white)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 4)

                    // UTM Zone Chip
                    Button {
                        showUtmZoneSheet = true
                    } label: {
                        Text("UTM \(viewModel.selectedUtmZone.shortCode)")
                            .font(.system(size: 10.5, weight: .bold))
                            .foregroundColor(Color(hex: 0xFDE68A))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.white.opacity(0.12))
                            .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                HStack(spacing: 8) {
                    // GPS / RTK Fix Badge (tappable to open Sumber Lokasi / RTK sheet)
                    Button {
                        if viewModel.gpsState.isExternalRtk {
                            showRtkClientSheet = true
                        } else {
                            showLocationSourceSheet = true
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: viewModel.gpsState.isExternalRtk
                                  ? "antenna.radiowaves.left.and.right"
                                  : (viewModel.gpsState.hasFix ? "location.fill" : "location.slash"))
                                .font(.system(size: 10))
                                .foregroundColor(gpsBadgeColor)
                            Text(gpsBadgeText)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(.white.opacity(0.95))
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2.5)
                        .background(viewModel.gpsState.isExternalRtk ? gpsBadgeColor.opacity(0.24) : Color.white.opacity(0.09))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 4)

                    // Live Calibrated Elevation Badge (tappable to open Barometer/BM sheet)
                    Button {
                        showElevationSheet = true
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "mountain.2.fill")
                                .font(.system(size: 10))
                                .foregroundColor(viewModel.gpsState.isBarometerCalibrated ? Color(hex: 0x38BDF8) : Color(hex: 0xCBD5E1))
                            Text(elevationBadgeText)
                                .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                .foregroundColor(.white)
                            Text("• \(viewModel.gpsState.elevationSource)")
                                .font(.system(size: 10, weight: .medium))
                                .foregroundColor(viewModel.gpsState.isBarometerCalibrated ? Color(hex: 0x7DD3FC) : Color.white.opacity(0.75))
                        }
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Color.white.opacity(0.11))
                        .clipShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .ammLiquidGlass(cornerRadius: 12, isDark: true, tint: Color(hex: isDark ? 0x060B13 : 0x0F172A))

            // Out-of-bounds GPS Notice Banner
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
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .ammLiquidGlass(cornerRadius: 12, isDark: true, tint: Color(hex: 0xD97706))
            }

            // Rain / Glove Touch Lock Banner
            if viewModel.isTouchLocked {
                HStack(spacing: 8) {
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
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .ammLiquidGlass(cornerRadius: 12, isDark: true, tint: Color(hex: 0x0F172A))
            }

            // Proactive Compass Calibration Notification Banner
            if viewModel.gpsState.isCompassAvailable && viewModel.gpsState.compassNeedsCalibration && !dismissedCompassAlert {
                CompassCalibrationBanner(
                    onCalibrate: { showCompassSheet = true },
                    onDismiss: { dismissedCompassAlert = true }
                )
            }

            // Live Interactive Compass Badge & RTK Electronic Nivo Bulat (Blue-Eye)
            if viewModel.gpsState.isCompassAvailable || viewModel.gpsState.isExternalRtk {
                HStack(alignment: .top, spacing: 8) {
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
            }
        }
    }

    private var headerSubtitle: String {
        if map.isOsmMap {
            return viewModel.osmBasemapStyle.label
        } else if map.transform.isGeoreferenced {
            return map.transform.crsName
        } else {
            return "Non-Georef"
        }
    }

    private var liveCoordinateText: String {
        if let geo = viewModel.crosshairGeo ?? viewModel.gpsState.geoPoint {
            return GeoMath.formatCoordinate(geo, format: viewModel.coordFormat, utmZonePref: viewModel.selectedUtmZone)
        }
        return "Belum tergeoreferensi"
    }

    private var gpsBadgeColor: Color {
        if viewModel.gpsState.isExternalRtk {
            if let q = viewModel.gpsState.rtkFixQuality {
                return Color(hex: q.colorHex)
            }
            return Color(hex: 0xF59E0B)
        }
        return viewModel.gpsState.hasFix ? Color(hex: 0x4ADE80) : Color(hex: 0xFBBF24)
    }

    private var gpsBadgeText: String {
        if viewModel.gpsState.isExternalRtk {
            if let q = viewModel.gpsState.rtkFixQuality {
                if let hrms = viewModel.gpsState.hrmsMeters ?? viewModel.gpsState.accuracyMeters {
                    if hrms < 1.0 {
                        return String(format: "%@ ±%.1fcm", q.shortBadge, hrms * 100.0)
                    }
                    return String(format: "%@ ±%.2fm", q.shortBadge, hrms)
                }
                return q.shortBadge
            }
            return "RTK Standby"
        }
        if viewModel.gpsState.hasFix {
            if let acc = viewModel.gpsState.accuracyMeters {
                return String(format: "GPS ±%.0fm", acc)
            }
            return "GPS Aktif"
        }
        return viewModel.gpsState.hasPermission ? "Mencari GPS..." : "GPS Standby"
    }

    private var elevationBadgeText: String {
        if let alt = viewModel.gpsState.altitudeMeters {
            return String(format: "Elev %.1f m", alt)
        }
        return "Elev -- m"
    }

    // MARK: - Right-Side Liquid Glass FAB Stack

    private var rightFabCluster: some View {
        VStack(spacing: 8) {
            if map.isOsmMap {
                mapFab(
                    icon: "globe.asia.australia.fill",
                    tint: Color(hex: 0x0284C7),
                    bg: isDark ? Color(hex: 0x1E293B) : .white,
                    action: { viewModel.cycleOsmBasemapStyle() }
                )
            } else if map.transform.isGeoreferenced {
                mapFab(
                    icon: "globe.asia.australia.fill",
                    tint: viewModel.showBingSatelliteUnderlay ? .white : Color(hex: 0x0284C7),
                    bg: viewModel.showBingSatelliteUnderlay ? Color(hex: 0x0284C7) : (isDark ? Color(hex: 0x1E293B) : .white),
                    action: { viewModel.toggleBingSatelliteUnderlay() }
                )
                .accessibilityLabel("Overlay Satelit Bing")
            }

            mapFab(
                icon: viewModel.isTouchLocked ? "lock.fill" : "lock.open",
                tint: viewModel.isTouchLocked ? .white : AMMTheme.onSurface(isDark: isDark),
                bg: viewModel.isTouchLocked ? Color(hex: 0x0284C7) : (isDark ? Color(hex: 0x1E293B) : .white),
                action: { viewModel.toggleTouchLock() }
            )
            .accessibilityLabel("Kunci Layar Mode Hujan")

            mapFab(
                icon: viewModel.isFollowingGps
                    ? "location.north.line.fill"
                    : (viewModel.gpsState.hasFix ? "location.fill" : "location"),
                tint: viewModel.isFollowingGps
                    ? .white
                    : (viewModel.gpsState.hasFix ? Color(hex: 0x2563EB) : AMMTheme.onSurface(isDark: isDark)),
                bg: viewModel.isFollowingGps
                    ? Color(hex: 0x2563EB)
                    : (isDark ? Color(hex: 0x1E293B) : .white),
                action: { viewModel.focusOnGps() }
            )
            .accessibilityLabel(viewModel.isFollowingGps ? "Mengikuti Lokasi GPS" : "Pusatkan ke Lokasi GPS")

            mapFab(
                icon: "scope",
                tint: viewModel.stakeoutTarget != nil ? .white : AMMTheme.stakeoutOrange,
                bg: viewModel.stakeoutTarget != nil ? AMMTheme.stakeoutOrange : (isDark ? Color(hex: 0x1E293B) : .white),
                action: { showStakeoutSheet = true }
            )

            mapFab(
                icon: "ruler",
                tint: viewModel.toolMode == .measureDistance ? .white : AMMTheme.onSurface(isDark: isDark),
                bg: viewModel.toolMode == .measureDistance ? AMMTheme.amberAccent : (isDark ? Color(hex: 0x1E293B) : .white),
                action: {
                    if viewModel.toolMode == .measureDistance {
                        viewModel.toolMode = .normal
                        viewModel.measurePoints = []
                    } else {
                        viewModel.measurePoints = []
                        viewModel.toolMode = .measureDistance
                        viewModel.showToast("Ketuk titik pada peta untuk ukur jarak")
                    }
                }
            )

            mapFab(
                icon: "plus",
                tint: AMMTheme.onSurface(isDark: isDark),
                bg: isDark ? Color(hex: 0x1E293B) : .white,
                action: { zoomCommand = MapZoomCommand(action: .zoomIn) }
            )

            mapFab(
                icon: "minus",
                tint: AMMTheme.onSurface(isDark: isDark),
                bg: isDark ? Color(hex: 0x1E293B) : .white,
                action: { zoomCommand = MapZoomCommand(action: .zoomOut) }
            )

            mapFab(
                icon: "arrow.down.right.and.arrow.up.left",
                tint: AMMTheme.accent(isDark: isDark),
                bg: isDark ? Color(hex: 0x1E293B) : .white,
                action: { zoomCommand = MapZoomCommand(action: .reset) }
            )
            .accessibilityLabel("Zoom Out Peta")
        }
    }

    private func mapFab(icon: String, tint: Color, bg: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .semibold))
                .foregroundColor(tint)
                .frame(width: 44, height: 44)
                .ammLiquidGlassCircle(isDark: isDark, tint: bg == .white ? nil : bg)
        }
    }

    // MARK: - Bottom Overlay (Opacity Slider + Multi-Stakeout + Stakeout HUD + Tool Mode Panel + Liquid Glass 5-Action Pill Bar)

    private var bottomOverlay: some View {
        VStack(spacing: 8) {
            // PDF / GeoTIFF Opacity Slider when Bing Satellite Underlay is active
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
            }

            // Multi-Point Sequential Stakeout Queue Bar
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
            }

            if viewModel.toolMode != .normal {
                activeToolPanel
            }

            // 5-Action Bottom Liquid Glass Pill Bar
            HStack(spacing: 4) {
                bottomPillButton(
                    icon: "mappin.and.ellipse",
                    label: "Tambah Titik",
                    highlight: viewModel.toolMode == .dropPinCrosshair
                ) {
                    if viewModel.toolMode == .dropPinCrosshair {
                        viewModel.beginNewPlacemark(at: viewModel.crosshairGeo, pagePoint: latestCrosshairPagePoint)
                    } else {
                        viewModel.toolMode = .dropPinCrosshair
                    }
                }

                bottomPillButton(
                    icon: "scope",
                    label: "Stakeout",
                    highlight: viewModel.stakeoutTarget != nil
                ) {
                    showStakeoutSheet = true
                }

                bottomPillButton(
                    icon: "doc.badge.plus",
                    label: "KMZ / DXF",
                    highlight: false
                ) {
                    showVectorPicker = true
                }

                bottomPillButton(
                    icon: "square.3.layers.3d",
                    label: "Titik (\(viewModel.placemarks.count))",
                    highlight: false
                ) {
                    showLayersSheet = true
                }

                bottomPillButton(
                    icon: "square.and.arrow.up",
                    label: "Ekspor",
                    highlight: false
                ) {
                    showExportDialog = true
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 7)
            .ammLiquidGlass(cornerRadius: 22, isDark: isDark)
        }
    }

    private func bottomPillButton(icon: String, label: String, highlight: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 17, weight: .semibold))
                Text(label)
                    .font(.system(size: 10, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundColor(highlight ? .white : AMMTheme.onSurface(isDark: isDark))
            .frame(maxWidth: .infinity)
            .padding(.vertical, 7)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(highlight ? AMMTheme.fabPrimary(isDark: isDark) : Color.clear)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var activeToolPanel: some View {
        HStack(spacing: 10) {
            switch viewModel.toolMode {
            case .dropPinCrosshair:
                VStack(alignment: .leading, spacing: 2) {
                    Text("Arahkan Crosshair ke Lokasi")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                    Text("Geser peta lalu tekan Pasang Titik")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.8))
                }
                Spacer()
                Button("Pasang Titik") {
                    viewModel.beginNewPlacemark(at: viewModel.crosshairGeo, pagePoint: latestCrosshairPagePoint)
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(AMMTheme.amberAccent)
                .foregroundColor(.white)
                .clipShape(Capsule())

                Button {
                    viewModel.toolMode = .normal
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundColor(.white.opacity(0.85))
                }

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
                    Button("+ Titik") {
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
                    Button {
                        viewModel.undoMeasurePoint()
                    } label: {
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
                    Text(viewModel.toolMode == .calibratePoint1 ? "Kalibrasi Titik #1" : "Kalibrasi Titik #2")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                    Text("Ketuk titik referensi yang diketahui koordinatnya pada peta")
                        .font(.caption2)
                        .foregroundColor(.white.opacity(0.85))
                }
                Spacer()
                Button("Batal") {
                    viewModel.cancelCalibration()
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(Color.red.opacity(0.75))
                .foregroundColor(.white)
                .clipShape(Capsule())

            case .digitizePoint, .digitizeLine, .digitizePolygon:
                VStack(alignment: .leading, spacing: 2) {
                    Text(viewModel.toolMode == .digitizePolygon ? "Digitasi Poligon" : (viewModel.toolMode == .digitizeLine ? "Digitasi Garis" : "Digitasi Titik"))
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                    Text("\(viewModel.digitizeDraftVertices.count) vertex • Ketuk peta untuk menambah")
                        .font(.caption2)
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
                    Button("Simpan") {
                        viewModel.finishDigitizingToEditor()
                    }
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color(hex: 0x10B981))
                    .foregroundColor(.white)
                    .clipShape(Capsule())
                }
                Button("Batal") {
                    viewModel.cancelDigitizing()
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.red.opacity(0.75))
                .foregroundColor(.white)
                .clipShape(Capsule())

            case .normal:
                EmptyView()
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .ammLiquidGlass(cornerRadius: 14, isDark: true, tint: AMMTheme.headerBackground(isDark: isDark))
    }
}

// MARK: - 4-Destination Export Sheet (Files, AirDrop, WhatsApp, Other Platforms) — KMZ / KML / CSV (Excel)

private struct ExportOptionsSheet: View {
    let pointCount: Int
    let isDark: Bool
    let onExport: (String, ExportDestination) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedFormat: String = "KMZ"

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("\(pointCount) titik aktif siap diekspor beserta atribut lapangan.")
                    .font(.footnote)
                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))

                Picker("Format", selection: $selectedFormat) {
                    Text("KMZ").tag("KMZ")
                    Text("KML").tag("KML")
                    Text("CSV (Excel)").tag("CSV")
                }
                .pickerStyle(.segmented)

                VStack(spacing: 10) {
                    exportActionRow(
                        icon: "folder.fill.badge.plus",
                        title: "Simpan ke Perangkat (Files)",
                        subtitle: "Simpan langsung ke penyimpanan iPhone / iCloud",
                        highlight: true
                    ) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            onExport(selectedFormat, .saveToDevice)
                        }
                    }

                    exportActionRow(
                        icon: "airplayaudio",
                        title: "Bagikan melalui AirDrop",
                        subtitle: "Kirim cepat ke iPhone, iPad, atau Mac terdekat",
                        highlight: false
                    ) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            onExport(selectedFormat, .airDrop)
                        }
                    }

                    exportActionRow(
                        icon: "paperplane.fill",
                        title: "Bagikan melalui WhatsApp",
                        subtitle: "Kirim file langsung ke chat atau grup WhatsApp",
                        highlight: false
                    ) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            onExport(selectedFormat, .whatsApp)
                        }
                    }

                    exportActionRow(
                        icon: "square.and.arrow.up",
                        title: "Bagikan ke Platform Lainnya",
                        subtitle: "Avenza Maps, Excel, Telegram, Email, Google Drive, dll.",
                        highlight: false
                    ) {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                            onExport(selectedFormat, .otherPlatforms)
                        }
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(18)
            .navigationTitle("Ekspor Data Peta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }

    private func exportActionRow(
        icon: String,
        title: String,
        subtitle: String,
        highlight: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(highlight ? .white : AMMTheme.accent(isDark: isDark))
                    .frame(width: 38, height: 38)
                    .background(highlight ? AMMTheme.fabPrimary(isDark: isDark) : AMMTheme.surfaceVariant(isDark: isDark))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AMMTheme.surface(isDark: isDark))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(AMMTheme.outline(isDark: isDark).opacity(0.5), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Isolated Scroll-Safe 3-Dot Menu Sheet (Fixes iPhone Scroll-Jump on Live GPS/Compass Ticks)

private struct MapMoreOptionsSheet: View {
    let isOsmMap: Bool
    let currentBasemap: OsmBasemapStyle
    let collabBadgeText: String?
    let onSelectBasemap: (OsmBasemapStyle) -> Void
    let onLiveCollab: () -> Void
    let onLocationSource: () -> Void
    let onRtkClient: () -> Void
    let onHandoff: () -> Void
    let onArStakeout: () -> Void
    let onLidar: () -> Void
    let onUnsafeRadius: () -> Void
    let onTheme: () -> Void
    let onSharePdf: () -> Void
    let onMapInfo: () -> Void
    let onExportKmz: () -> Void
    let onCalibrate: () -> Void
    let onAbout: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("Navigasi & Lapangan") {
                    Button(action: onLiveCollab) {
                        HStack {
                            Label("Kolaborasi Shift (Live)", systemImage: "person.3.fill")
                                .foregroundColor(Color(hex: 0x0F766E))
                            Spacer()
                            if let badge = collabBadgeText {
                                Text(badge)
                                    .font(.caption2.weight(.bold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 3)
                                    .background(Color(hex: 0x059669))
                                    .clipShape(Capsule())
                            }
                        }
                    }
                    Button(action: onLocationSource) {
                        Label("Sumber Lokasi", systemImage: "location.circle")
                    }
                    Button(action: onRtkClient) {
                        Label("Klien RTK Stonex (Bluetooth / NTRIP)", systemImage: "antenna.radiowaves.left.and.right")
                    }
                    Button(action: onHandoff) {
                        Label("Handoff (iPhone ↔ iPad)", systemImage: "ipad.and.iphone")
                    }
                    Button(action: onArStakeout) {
                        Label("AR Stakeout", systemImage: "arkit")
                    }
                    if AMMDeviceCapabilities.supportsLidar {
                        Button(action: onLidar) {
                            Label("3D Scanner LiDAR (Volume)", systemImage: "cube.transparent")
                        }
                    }
                    Button(action: onUnsafeRadius) {
                        Label("Tambah Radius Tidak Aman", systemImage: "exclamationmark.triangle.fill")
                            .foregroundColor(Color(hex: 0xDC2626))
                    }
                }

                if isOsmMap {
                    Section("Peta Dasar") {
                        ForEach(OsmBasemapStyle.allCases, id: \.self) { style in
                            Button {
                                onSelectBasemap(style)
                            } label: {
                                HStack {
                                    Text(style.label)
                                    Spacer()
                                    if currentBasemap == style {
                                        Image(systemName: "checkmark")
                                            .foregroundColor(Color(hex: 0x059669))
                                    }
                                }
                            }
                        }
                    }
                }

                Section("Peta & Tampilan") {
                    Button(action: onTheme) {
                        Label("Tema Tampilan", systemImage: "circle.lefthalf.filled")
                    }
                    if !isOsmMap {
                        Button(action: onSharePdf) {
                            Label("Bagikan Peta PDF", systemImage: "square.and.arrow.up")
                        }
                        Button(action: onCalibrate) {
                            Label("Kalibrasi 2-Titik", systemImage: "viewfinder")
                        }
                    }
                    Button(action: onMapInfo) {
                        Label("Info Peta", systemImage: "info.circle")
                    }
                    Button(action: onExportKmz) {
                        Label("Ekspor KMZ (Kompatibel Avenza)", systemImage: "doc.zipper")
                    }
                }

                Section {
                    Button(action: onAbout) {
                        Label("Tentang Aplikasi", systemImage: "building.2")
                    }
                }
            }
            .navigationTitle("Menu Peta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }
}

