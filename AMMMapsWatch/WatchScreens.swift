import SwiftUI

// MARK: - Watch Color Palette (Matches Wear OS AMM Maps Dark Theme)

extension Color {
    init(watchHex: UInt32, alpha: Double = 1.0) {
        let r = Double((watchHex >> 16) & 0xFF) / 255.0
        let g = Double((watchHex >> 8) & 0xFF) / 255.0
        let b = Double(watchHex & 0xFF) / 255.0
        self.init(.sRGB, red: r, green: g, blue: b, opacity: alpha)
    }

    static func fromWatchHexString(_ hex: String) -> Color {
        let cleaned = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        if let val = UInt32(cleaned, radix: 16) {
            return Color(watchHex: val & 0xFFFFFF)
        }
        return Color(watchHex: 0xE53935)
    }
}

enum WatchPalette {
    static let bgDark = Color(watchHex: 0x0A0F18)
    static let cardDark = Color(watchHex: 0x151F2E)
    static let cardEco = Color(watchHex: 0x0E1117)
    static let accentCyan = Color(watchHex: 0x22D3EE)
    static let accentOrange = Color(watchHex: 0xF97316)
    static let accentGreen = Color(watchHex: 0x10B981)
    static let accentRed = Color(watchHex: 0xEF4444)
    static let accentBlue = Color(watchHex: 0x0284C7)
    static let textMuted = Color(watchHex: 0x94A3B8)
}

// MARK: - Root Watch Container (Handles AOD, Unsafe Radius Overlay & Toast)

struct WatchRootView: View {
    @ObservedObject var viewModel: WatchViewModel
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced

    var body: some View {
        ZStack {
            if isLuminanceReduced || viewModel.isManualAod {
                WatchAodView(viewModel: viewModel) {
                    viewModel.exitManualAod()
                }
            } else {
                (viewModel.batterySaverEnabled ? Color.black : WatchPalette.bgDark)
                    .ignoresSafeArea()

                Group {
                    switch viewModel.route {
                    case .dashboard:
                        WatchDashboardView(viewModel: viewModel)
                    case .mapViewer:
                        WatchMapView(viewModel: viewModel)
                    case .quickAdd:
                        WatchQuickAddView(viewModel: viewModel)
                    case .quickTap:
                        WatchQuickTapView(viewModel: viewModel)
                    case .pointList:
                        WatchPointListView(viewModel: viewModel)
                    case .compassNav:
                        WatchCompassNavView(viewModel: viewModel)
                    }
                }

                // Unsafe Radius Red Emergency Alert Banner (Tap to mute)
                if let alert = viewModel.geofenceAlert {
                    VStack {
                        Button {
                            viewModel.dismissGeofenceAlert()
                        } label: {
                            Text(alert.isInside
                                 ? "⚠️ ZONA TIDAK AMAN\n\(String(alert.zoneName.prefix(18))) (Ketuk bisukan)"
                                 : "⚠️ \(Int(alert.distanceMeters))m: \(String(alert.zoneName.prefix(14)))")
                                .font(.system(size: 10, weight: .heavy))
                                .foregroundColor(.white)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .fill(Color(watchHex: 0xDC2626, alpha: 0.94))
                                )
                        }
                        .buttonStyle(.plain)
                        .padding(.top, 4)
                        .padding(.horizontal, 8)
                        Spacer()
                    }
                }

                // Floating feedback toast pill
                if let banner = viewModel.statusBanner, !banner.isEmpty {
                    VStack {
                        Spacer()
                        Text(banner)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(WatchPalette.accentCyan)
                            .multilineTextAlignment(.center)
                            .lineLimit(2)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                Capsule()
                                    .fill(Color(watchHex: 0x0F172A, alpha: 0.94))
                            )
                            .padding(.horizontal, 10)
                            .padding(.bottom, 6)
                    }
                    .allowsHitTesting(false)
                }
            }
        }
        .onChange(of: scenePhase) { newPhase in
            viewModel.onScenePhaseChanged(newPhase)
        }
        .onChange(of: isLuminanceReduced) { reduced in
            viewModel.onLuminanceReducedChanged(reduced)
        }
    }
}

// MARK: - Burn-In-Safe Pure-Black Always-On Display (AOD) Screen

struct WatchAodView: View {
    @ObservedObject var viewModel: WatchViewModel
    let onWake: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let minute = Calendar.current.component(.minute, from: context.date)
            let shiftIdx = minute % 4
            let shiftX: CGFloat = shiftIdx == 1 ? 2 : (shiftIdx == 3 ? -2 : 0)
            let shiftY: CGFloat = shiftIdx == 2 ? 2 : (shiftIdx == 3 ? -2 : 0)

            let activeAlt = viewModel.elevation.elevationMeters ?? viewModel.gpsFix?.altitude
            let stakeout = viewModel.mapState.stakeoutTarget
            let stakeoutDist: String? = {
                guard let st = stakeout, let gps = viewModel.gpsFix else { return nil }
                return WatchGeoMath.formatDistance(
                    WatchGeoMath.distanceMeters(lat1: gps.latitude, lon1: gps.longitude, lat2: st.latitude, lon2: st.longitude)
                )
            }()

            ZStack {
                Color.black.ignoresSafeArea()
                VStack(spacing: 4) {
                    Text("AMM MAPS • AOD")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(Color(watchHex: 0x64748B))
                        .tracking(1)

                    Text(context.date, style: .time)
                        .font(.system(size: 32, weight: .light, design: .rounded))
                        .foregroundColor(Color(watchHex: 0xD1D5DB))
                        .lineLimit(1)

                    if viewModel.mapState.hasMap {
                        Text(viewModel.mapState.mapName)
                            .font(.system(size: 10))
                            .foregroundColor(Color(watchHex: 0x94A3B8))
                            .lineLimit(1)
                    }

                    let metaLine = buildAodMetaLine(alt: activeAlt, stakeoutDist: stakeoutDist)
                    if !metaLine.isEmpty {
                        Text(metaLine)
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundColor(Color(watchHex: 0x9CA3AF))
                            .lineLimit(1)
                    }

                    if let gps = viewModel.gpsFix {
                        let utm = WatchGeoMath.wgs84ToUtm(lat: gps.latitude, lon: gps.longitude, forcedZoneId: viewModel.mapState.utmZoneId)
                        Text(String(format: "%.0fE • %.0fN", utm.easting, utm.northing))
                            .font(.system(size: 10, design: .monospaced))
                            .foregroundColor(Color(watchHex: 0x6EE7B7, alpha: 0.8))
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 12)
                .offset(x: shiftX, y: shiftY)
            }
            .contentShape(Rectangle())
            .onTapGesture { onWake() }
        }
    }

    private func buildAodMetaLine(alt: Double?, stakeoutDist: String?) -> String {
        var parts: [String] = []
        if let alt { parts.append(String(format: "▲ %.0fm", alt)) }
        if let d = stakeoutDist { parts.append("🎯 \(d)") }
        else if viewModel.gpsFix != nil { parts.append("UTM \(viewModel.mapState.utmZoneShort)") }
        return parts.joined(separator: " • ")
    }
}

// MARK: - 1. Watch Dashboard Screen

struct WatchDashboardView: View {
    @ObservedObject var viewModel: WatchViewModel

    var body: some View {
        let eco = viewModel.batterySaverEnabled
        let cardBg = eco ? WatchPalette.cardEco : WatchPalette.cardDark

        ScrollView {
            VStack(spacing: 6) {
                // Header & Phone/ECO link status
                VStack(spacing: 2) {
                    HStack(spacing: 5) {
                        Text("AMM MAPS")
                            .font(.system(size: 12, weight: .heavy))
                            .foregroundColor(WatchPalette.accentOrange)
                            .tracking(0.8)
                        if eco {
                            Text("ECO")
                                .font(.system(size: 8, weight: .black))
                                .foregroundColor(.black)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(WatchPalette.accentGreen)
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                    }

                    HStack(spacing: 5) {
                        Circle()
                            .fill(eco || viewModel.isPhoneReachable ? WatchPalette.accentGreen : WatchPalette.accentRed)
                            .frame(width: 6, height: 6)
                        Text(eco ? "Mode Hemat Baterai" : (viewModel.isPhoneReachable ? "iPhone Terhubung" : "iPhone Offline"))
                            .font(.system(size: 10, weight: .medium))
                            .foregroundColor(eco || viewModel.isPhoneReachable ? WatchPalette.accentGreen : WatchPalette.textMuted)
                            .lineLimit(1)
                    }
                }
                .padding(.top, 2)

                // Active Synced Map Card
                Button {
                    if !eco { viewModel.openMapViewer() }
                } label: {
                    VStack(spacing: 2) {
                        Text(viewModel.mapState.hasMap ? viewModel.mapState.mapName : "Peta OSM / GeoPDF")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        Text(activeMapMeta(eco: eco))
                            .font(.system(size: 9.5))
                            .foregroundColor(WatchPalette.textMuted)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 7)
                    .background(cardBg)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                // Quick Tap
                watchActionButton(
                    title: "Quick Tap",
                    subtitle: nil,
                    systemImage: "bolt.circle.fill",
                    bgColor: Color(watchHex: 0x047857),
                    fgColor: .white
                ) {
                    viewModel.navigateTo(.quickTap)
                }

                // Active Stakeout Card (1-tap compass guidance)
                if let st = viewModel.mapState.stakeoutTarget, !eco {
                    let stDist: String = {
                        guard let gps = viewModel.gpsFix else { return "Menunggu GPS" }
                        return WatchGeoMath.formatDistance(
                            WatchGeoMath.distanceMeters(lat1: gps.latitude, lon1: gps.longitude, lat2: st.latitude, lon2: st.longitude)
                        )
                    }()
                    watchActionButton(
                        title: "Stakeout: \(st.title)",
                        subtitle: "\(stDist) • Kompas",
                        systemImage: "scope",
                        bgColor: Color(watchHex: 0xEA580C),
                        fgColor: .white
                    ) {
                        viewModel.openCompassNav(st)
                    }
                }

                // Buka Peta (disabled in Battery Saver)
                if !eco {
                    watchActionButton(
                        title: "Buka Peta",
                        subtitle: viewModel.hasActiveGeoPdfImage ? "GeoPDF" : "OSM",
                        systemImage: "map.fill",
                        bgColor: WatchPalette.accentBlue,
                        fgColor: .white
                    ) {
                        viewModel.openMapViewer()
                    }
                }

                // Live GPS + Calibrated Elevation Card
                if !viewModel.hasLocationPermission {
                    watchActionButton(
                        title: "Izinkan GPS Jam",
                        subtitle: nil,
                        systemImage: "location.fill",
                        bgColor: WatchPalette.accentOrange,
                        fgColor: .white
                    ) {
                        viewModel.requestLocationPermission()
                    }
                } else {
                    Button {
                        viewModel.toggleCoordFormat()
                    } label: {
                        VStack(spacing: 2) {
                            if let gps = viewModel.gpsFix {
                                let lines = viewModel.showUtm
                                    ? WatchGeoMath.formatUtmLines(lat: gps.latitude, lon: gps.longitude, zoneId: viewModel.mapState.utmZoneId)
                                    : WatchGeoMath.formatDecimalLines(lat: gps.latitude, lon: gps.longitude)
                                Text(lines.0)
                                    .font(.system(size: 10.5, weight: .bold))
                                    .foregroundColor(WatchPalette.accentCyan)
                                Text(lines.1)
                                    .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                                    .foregroundColor(.white)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)

                                if let alt = viewModel.elevation.elevationMeters ?? gps.altitude {
                                    let src = viewModel.elevation.source == .none ? "GPS" : viewModel.elevation.source.shortLabel
                                    let press = viewModel.elevation.pressureHpa.map { String(format: " • %.0fhPa", $0) } ?? ""
                                    Text(String(format: "▲ %.1fm (%@%@)", alt, src, press))
                                        .font(.system(size: 9.5, weight: .bold))
                                        .foregroundColor(WatchPalette.accentGreen)
                                        .lineLimit(1)
                                }

                                let accPart = gps.accuracyMeters > 0 ? "±\(Int(gps.accuracyMeters))m • " : ""
                                Text("\(accPart)\(viewModel.showUtm ? "Tap: DD" : "Tap: UTM")")
                                    .font(.system(size: 8.5))
                                    .foregroundColor(WatchPalette.textMuted)
                            } else {
                                Text(viewModel.isAcquiringSingleFix ? "Mengunci GPS sekali..." : (eco ? "GPS Siaga (Ambil GPS)" : "Mencari sinyal GPS..."))
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundColor(WatchPalette.accentCyan)
                                if let baro = viewModel.elevation.elevationMeters {
                                    Text(String(format: "▲ %.1fm (%@)", baro, viewModel.elevation.source.shortLabel))
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundColor(WatchPalette.accentGreen)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 8)
                        .background(eco ? Color(watchHex: 0x0D141F) : Color(watchHex: 0x102235))
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                // Battery Saver 1-Shot GPS button
                if eco && viewModel.hasLocationPermission {
                    watchActionButton(
                        title: viewModel.isAcquiringSingleFix ? "Mengunci GPS..." : "Ambil GPS Sekali",
                        subtitle: "Mati otomatis setelah kunci",
                        systemImage: "location.circle.fill",
                        bgColor: Color(watchHex: 0x132A1F),
                        fgColor: WatchPalette.accentGreen
                    ) {
                        viewModel.requestOneShotGps()
                    }
                    .disabled(viewModel.isAcquiringSingleFix)
                }

                // 1-Tap Tandai Cepat
                watchActionButton(
                    title: viewModel.isSendingPoint ? "Mengirim..." : "Tandai Cepat",
                    subtitle: "1-tap simpan ke iPhone",
                    systemImage: "mappin.and.ellipse",
                    bgColor: WatchPalette.accentOrange,
                    fgColor: .white
                ) {
                    viewModel.quickMarkCurrentGps()
                }
                .disabled(viewModel.isSendingPoint)

                // Catat Grade / Assay
                watchActionButton(
                    title: "Catat Grade / Assay",
                    subtitle: "SAP 1-3, Selective, Simbol",
                    systemImage: "plus.circle.fill",
                    bgColor: cardBg,
                    fgColor: .white,
                    iconColor: WatchPalette.accentCyan
                ) {
                    viewModel.navigateTo(.quickAdd)
                }

                // Navigasi Titik (disabled in ECO)
                if !eco {
                    watchActionButton(
                        title: "Navigasi Titik (\(viewModel.mapState.points.count))",
                        subtitle: "Kompas & jarak ke titik",
                        systemImage: "safari.fill",
                        bgColor: cardBg,
                        fgColor: .white,
                        iconColor: WatchPalette.accentGreen
                    ) {
                        viewModel.navigateTo(.pointList)
                    }
                }

                // Battery Saver Toggle
                watchActionButton(
                    title: eco ? "Hemat Baterai: AKTIF" : "Hemat Baterai: OFF",
                    subtitle: eco ? "Ketuk untuk Mode Penuh" : "Pangkas peta, kompas & live GPS",
                    systemImage: eco ? "leaf.fill" : "battery.50",
                    bgColor: eco ? Color(watchHex: 0x14532D) : Color(watchHex: 0x1E293B),
                    fgColor: eco ? Color(watchHex: 0x86EFAC) : .white
                ) {
                    viewModel.toggleBatterySaver()
                }

                // Manual Sync button
                Button {
                    viewModel.refreshSync(silent: false)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 11, weight: .bold))
                        Text(viewModel.isSyncing ? "Sinkron..." : "Sinkron iPhone")
                            .font(.system(size: 11, weight: .semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color(watchHex: 0x1E293B))
                    .clipShape(Capsule())
                }
                .buttonStyle(.plain)
                .padding(.top, 2)
                .padding(.bottom, 8)
            }
            .padding(.horizontal, 6)
        }
    }

    private func activeMapMeta(eco: Bool) -> String {
        if eco {
            return "UTM \(viewModel.mapState.utmZoneShort) • Peta/Kompas OFF"
        }
        if viewModel.mapState.hasMap {
            let kind = viewModel.mapState.isOsm ? "OSM" : "GeoPDF"
            return "\(kind) • UTM \(viewModel.mapState.utmZoneShort) • \(viewModel.mapState.totalPointCount) titik"
        }
        return "Ketuk untuk buka peta di jam"
    }
}

// MARK: - 2. Quick Tap Screen (Large Glove-Friendly Mining Presets)

struct WatchQuickTapView: View {
    @ObservedObject var viewModel: WatchViewModel

    private let presets: [(label: String, symId: String, hex: UInt32)] = [
        ("SAP 1", "red_pin", 0xDC2626),
        ("SAP 2", "orange_pin", 0xEA580C),
        ("SAP 3", "yellow_pin", 0xCA8A04),
        ("Low grade", "green_pin", 0x15803D),
        ("Hazard", "Alert", 0x991B1B)
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text("Quick Tap")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(WatchPalette.accentCyan)

                ForEach(presets, id: \.label) { p in
                    Button {
                        viewModel.quickTapTag(presetLabel: p.label, symbolId: p.symId)
                    } label: {
                        Text(p.label)
                            .font(.system(size: 14, weight: .heavy))
                            .foregroundColor(.white)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 11)
                            .background(Color(watchHex: p.hex))
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isSendingPoint)
                }

                watchBackPill("Kembali") { viewModel.goBack() }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 8)
        }
    }
}

// MARK: - 3. Catat Grade / Assay Screen

struct WatchQuickAddView: View {
    @ObservedObject var viewModel: WatchViewModel

    var body: some View {
        ScrollView {
            VStack(spacing: 6) {
                Text("Catat Titik Baru")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(WatchPalette.accentCyan)

                // Symbol Picker
                Button { viewModel.cycleSymbol() } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(Color(watchHex: viewModel.draftSymbol.colorHex))
                            .frame(width: 14, height: 14)
                        VStack(alignment: .leading, spacing: 1) {
                            Text("Simbol").font(.system(size: 9.5)).foregroundColor(WatchPalette.textMuted)
                            Text(viewModel.draftSymbol.label).font(.system(size: 11.5, weight: .semibold)).foregroundColor(.white)
                        }
                        Spacer()
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(WatchPalette.cardDark)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                // Ore Grade
                Button { viewModel.cycleGrade() } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Grade").font(.system(size: 9.5)).foregroundColor(WatchPalette.textMuted)
                        Text(viewModel.draftGrade.isEmpty ? "Tidak diisi (ketuk)" : viewModel.draftGrade)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(viewModel.draftGrade.isEmpty ? .white : WatchPalette.accentOrange)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(WatchPalette.cardDark)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                // Selectivity
                Button { viewModel.cycleMethod() } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Selektivitas").font(.system(size: 9.5)).foregroundColor(WatchPalette.textMuted)
                        Text(viewModel.draftMethod.isEmpty ? "Tidak diisi (ketuk)" : viewModel.draftMethod)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundColor(viewModel.draftMethod.isEmpty ? .white : WatchPalette.accentGreen)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(WatchPalette.cardDark)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                // Assay Stepper
                VStack(spacing: 4) {
                    Text("Nilai Assay").font(.system(size: 9.5)).foregroundColor(WatchPalette.textMuted)
                    HStack(spacing: 12) {
                        Button { viewModel.adjustAssay(-5) } label: {
                            Text("−")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 34, height: 28)
                                .background(Color(watchHex: 0x263447))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)

                        Text(viewModel.draftAssayText.isEmpty ? "--" : viewModel.draftAssayText)
                            .font(.system(size: 14, weight: .bold, design: .monospaced))
                            .foregroundColor(WatchPalette.accentCyan)
                            .onTapGesture { viewModel.clearAssay() }

                        Button { viewModel.adjustAssay(+5) } label: {
                            Text("+")
                                .font(.system(size: 16, weight: .bold))
                                .foregroundColor(.white)
                                .frame(width: 34, height: 28)
                                .background(Color(watchHex: 0x263447))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(WatchPalette.cardDark)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))

                // Submit
                watchActionButton(
                    title: viewModel.isSendingPoint ? "Mengirim..." : "Kirim ke iPhone",
                    subtitle: nil,
                    systemImage: "paperplane.fill",
                    bgColor: WatchPalette.accentGreen,
                    fgColor: .black
                ) {
                    viewModel.submitDraftPoint()
                }
                .disabled(viewModel.isSendingPoint)

                watchBackPill("Kembali") { viewModel.goBack() }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 8)
        }
    }
}

// MARK: - 4. Synced Point List Screen

struct WatchPointListView: View {
    @ObservedObject var viewModel: WatchViewModel

    private var sortedPoints: [(point: WatchSyncedPoint, dist: Double?)] {
        guard let gps = viewModel.gpsFix else {
            return viewModel.mapState.points.map { ($0, nil) }
        }
        return viewModel.mapState.points.map { pt in
            (pt, WatchGeoMath.distanceMeters(lat1: gps.latitude, lon1: gps.longitude, lat2: pt.latitude, lon2: pt.longitude))
        }.sorted { ($0.dist ?? .greatestFiniteMagnitude) < ($1.dist ?? .greatestFiniteMagnitude) }
    }

    var body: some View {
        let items = sortedPoints
        ScrollView {
            VStack(spacing: 6) {
                Text("Daftar Titik (\(items.count))")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(WatchPalette.accentCyan)

                if items.isEmpty {
                    VStack(spacing: 6) {
                        Text("Belum ada titik tersinkron")
                            .font(.system(size: 11))
                            .foregroundColor(WatchPalette.textMuted)
                            .multilineTextAlignment(.center)
                        Button {
                            viewModel.refreshSync(silent: false)
                        } label: {
                            Label("Sinkron iPhone", systemImage: "arrow.triangle.2.circlepath")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(WatchPalette.accentOrange)
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.vertical, 10)
                } else {
                    ForEach(items, id: \.point.id) { item in
                        let sub = buildPointSubtitle(item.point, dist: item.dist)
                        Button {
                            viewModel.openCompassNav(item.point)
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: "mappin.circle.fill")
                                    .font(.system(size: 15))
                                    .foregroundColor(Color.fromWatchHexString(item.point.colorHex))
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(item.point.title.isEmpty ? "Titik" : item.point.title)
                                        .font(.system(size: 11.5, weight: .semibold))
                                        .foregroundColor(.white)
                                        .lineLimit(1)
                                    Text(sub)
                                        .font(.system(size: 9.5))
                                        .foregroundColor(WatchPalette.accentCyan)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 7)
                            .background(WatchPalette.cardDark)
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }

                watchBackPill("Kembali") { viewModel.goBack() }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 8)
        }
    }

    private func buildPointSubtitle(_ pt: WatchSyncedPoint, dist: Double?) -> String {
        var parts: [String] = []
        if let d = dist { parts.append(WatchGeoMath.formatDistance(d)) }
        if let alt = pt.altitude { parts.append(String(format: "▲%.0fm", alt)) }
        if !pt.miningBadge.isEmpty { parts.append(pt.miningBadge) }
        return parts.isEmpty ? "Ketuk untuk kompas" : parts.joined(separator: " • ")
    }
}

// MARK: - 5. Compass Navigation & Haptic Radar Screen

struct WatchCompassNavView: View {
    @ObservedObject var viewModel: WatchViewModel

    var body: some View {
        let target = viewModel.navTarget
        let gps = viewModel.gpsFix

        let distM: Double? = {
            guard let g = gps, let t = target else { return nil }
            return WatchGeoMath.distanceMeters(lat1: g.latitude, lon1: g.longitude, lat2: t.latitude, lon2: t.longitude)
        }()

        let bearing: Double? = {
            guard let g = gps, let t = target else { return nil }
            return WatchGeoMath.bearingDegrees(lat1: g.latitude, lon1: g.longitude, lat2: t.latitude, lon2: t.longitude)
        }()

        let arrowRot: Double = {
            guard let b = bearing else { return 0 }
            let h = viewModel.azimuthDeg ?? 0
            return ((b - h).truncatingRemainder(dividingBy: 360) + 360).truncatingRemainder(dividingBy: 360)
        }()

        ScrollView {
            VStack(spacing: 6) {
                Text(target?.title ?? "Navigasi")
                    .font(.system(size: 12.5, weight: .bold))
                    .foregroundColor(.white)
                    .lineLimit(1)

                // Rotating Compass Dial
                ZStack {
                    Circle()
                        .stroke(Color(watchHex: 0x1E293B), lineWidth: 4)
                    Circle()
                        .stroke(WatchPalette.accentCyan.opacity(0.28), lineWidth: 2)
                        .padding(5)

                    Canvas { ctx, size in
                        let cx = size.width / 2
                        let cy = size.height / 2
                        let r = min(cx, cy) - 4
                        let tipY = cy - r + 8
                        let baseY = cy + r * 0.45
                        let wingX = r * 0.36

                        var path = Path()
                        path.move(to: CGPoint(x: cx, y: tipY))
                        path.addLine(to: CGPoint(x: cx + wingX, y: baseY))
                        path.addLine(to: CGPoint(x: cx, y: cy + r * 0.18))
                        path.addLine(to: CGPoint(x: cx - wingX, y: baseY))
                        path.closeSubpath()

                        ctx.fill(path, with: .color(WatchPalette.accentOrange))

                        var tip = Path()
                        tip.move(to: CGPoint(x: cx, y: tipY - 2))
                        tip.addLine(to: CGPoint(x: cx, y: tipY + 12))
                        ctx.stroke(tip, with: .color(WatchPalette.accentCyan), style: StrokeStyle(lineWidth: 3.5, lineCap: .round))
                    }
                    .rotationEffect(.degrees(arrowRot))
                    .animation(.easeOut(duration: 0.18), value: arrowRot)
                }
                .frame(width: 84, height: 84)

                // Distance, Bearing & Elevation Delta
                VStack(spacing: 2) {
                    Text(distM.map { WatchGeoMath.formatDistance($0) } ?? "Menunggu GPS...")
                        .font(.system(size: 17, weight: .heavy))
                        .foregroundColor(WatchPalette.accentCyan)

                    if let b = bearing {
                        let dir = WatchGeoMath.cardinalDirection(b)
                        let mode = viewModel.azimuthDeg != nil ? "Kompas Aktif" : "Arah Utara"
                        Text(String(format: "%.0f° %@ • %@", b, dir, mode))
                            .font(.system(size: 9.5))
                            .foregroundColor(WatchPalette.textMuted)
                    }

                    if let elevLine = buildElevationDelta(cur: viewModel.elevation.elevationMeters ?? gps?.altitude, tgt: target?.altitude) {
                        Text(elevLine)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(WatchPalette.accentGreen)
                    }
                }

                if let t = target, (!t.miningBadge.isEmpty || !t.description.isEmpty) {
                    VStack(spacing: 2) {
                        if !t.miningBadge.isEmpty {
                            Text(t.miningBadge)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundColor(WatchPalette.accentGreen)
                                .multilineTextAlignment(.center)
                        }
                        if !t.description.isEmpty {
                            Text(t.description)
                                .font(.system(size: 9.5))
                                .foregroundColor(WatchPalette.textMuted)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(7)
                    .background(WatchPalette.cardDark)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
                }

                // Haptic Radar Toggle
                Button {
                    viewModel.toggleHapticRadar()
                } label: {
                    Text(viewModel.hapticRadarEnabled ? "Radar Getar: ON" : "Radar Getar: OFF")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .background(viewModel.hapticRadarEnabled ? Color(watchHex: 0x065F46) : Color(watchHex: 0x1E293B))
                        .clipShape(Capsule())
                }
                .buttonStyle(.plain)

                watchActionButton(
                    title: "Lihat di Peta Jam",
                    subtitle: nil,
                    systemImage: "map.fill",
                    bgColor: WatchPalette.accentBlue,
                    fgColor: .white
                ) {
                    if let t = target { viewModel.openMapViewer(focusPoint: t) }
                }

                watchActionButton(
                    title: "Buka di iPhone",
                    subtitle: nil,
                    systemImage: "iphone",
                    bgColor: WatchPalette.accentOrange,
                    fgColor: .white
                ) {
                    viewModel.focusPointOnPhone(target)
                }

                watchBackPill("Daftar Titik") { viewModel.goBack() }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 8)
        }
    }

    private func buildElevationDelta(cur: Double?, tgt: Double?) -> String? {
        if let c = cur, let t = tgt {
            let diff = t - c
            let sign = diff >= 0 ? "+" : ""
            return String(format: "▲ %.1fm (Δ %@%.1fm)", c, sign, diff)
        }
        if let c = cur {
            let src = viewModel.elevation.source == .none ? "GPS" : viewModel.elevation.source.shortLabel
            return String(format: "▲ %.1fm (%@)", c, src)
        }
        if let t = tgt {
            return String(format: "Target ▲ %.1fm", t)
        }
        return nil
    }
}

// MARK: - Shared Compact Watch Button Helpers

@ViewBuilder
private func watchActionButton(
    title: String,
    subtitle: String?,
    systemImage: String,
    bgColor: Color,
    fgColor: Color,
    iconColor: Color? = nil,
    action: @escaping () -> Void
) -> some View {
    Button(action: action) {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .bold))
                .foregroundColor(iconColor ?? fgColor)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundColor(fgColor)
                    .lineLimit(1)
                if let sub = subtitle, !sub.isEmpty {
                    Text(sub)
                        .font(.system(size: 9))
                        .foregroundColor(fgColor == .white ? .white.opacity(0.75) : WatchPalette.textMuted)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(bgColor)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
    .buttonStyle(.plain)
}

@ViewBuilder
private func watchBackPill(_ title: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        HStack(spacing: 4) {
            Image(systemName: "chevron.left")
                .font(.system(size: 10, weight: .bold))
            Text(title)
                .font(.system(size: 11, weight: .semibold))
        }
        .foregroundColor(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color(watchHex: 0x1E293B))
        .clipShape(Capsule())
    }
    .buttonStyle(.plain)
    .padding(.top, 2)
}
