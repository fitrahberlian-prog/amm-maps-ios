import CoreMotion
import SwiftUI

// MARK: - 1. Theme Mode Picker Sheet (Auto System / Manual Light / Manual Dark)

struct ThemeModePickerSheet: View {
    let selectedMode: AppThemeMode
    let isDark: Bool
    let onSelect: (AppThemeMode) -> Void
    @Environment(\.dismiss) private var dismiss

    private let items: [(mode: AppThemeMode, title: String, subtitle: String, icon: String)] = [
        (.system, "Otomatis (Ikuti Sistem)", "Mengikuti pengaturan mode terang/gelap iPhone", "circle.lefthalf.filled"),
        (.light, "Mode Terang (Manual)", "Tampilan cerah untuk siang hari", "sun.max.fill"),
        (.dark, "Mode Gelap (Manual)", "Tampilan gelap anti-silau untuk malam hari", "moon.fill")
    ]

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                ForEach(items, id: \.mode) { item in
                    let isSelected = item.mode == selectedMode
                    Button {
                        onSelect(item.mode)
                        dismiss()
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: item.icon)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(isSelected ? .white : AMMTheme.accent(isDark: isDark))
                                .frame(width: 38, height: 38)
                                .background(isSelected ? AMMTheme.fabPrimary(isDark: isDark) : AMMTheme.surfaceVariant(isDark: isDark))
                                .clipShape(RoundedRectangle(cornerRadius: 10))

                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                                Text(item.subtitle)
                                    .font(.caption2)
                                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                            }
                            Spacer()
                            if isSelected {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(AMMTheme.accent(isDark: isDark))
                            }
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(isSelected ? AMMTheme.accent(isDark: isDark).opacity(0.14) : AMMTheme.surface(isDark: isDark))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(isSelected ? AMMTheme.accent(isDark: isDark) : AMMTheme.outline(isDark: isDark).opacity(0.45), lineWidth: 1.2)
                                )
                        )
                    }
                    .buttonStyle(.plain)
                }
                Spacer()
            }
            .padding(18)
            .navigationTitle("Tema Tampilan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 2. Floating Live Compass Badge

struct CompassBadgeOverlay: View {
    let gpsState: GpsLocationState
    let onTap: () -> Void

    var body: some View {
        let az = gpsState.bearing ?? 0.0
        Button(action: onTap) {
            HStack(spacing: 7) {
                ZStack {
                    Circle()
                        .fill(Color(hex: 0x1E293B))
                        .frame(width: 28, height: 28)
                    Circle()
                        .stroke(gpsState.compassNeedsCalibration ? Color(hex: 0xF59E0B) : Color(hex: 0x475569), lineWidth: 1.5)
                        .frame(width: 24, height: 24)
                    // Rotating North/South needle
                    VStack(spacing: 0) {
                        TrianglePointer()
                            .fill(Color(hex: 0xEF4444))
                            .frame(width: 6, height: 9)
                        TrianglePointer()
                            .fill(Color(hex: 0xE2E8F0))
                            .rotationEffect(.degrees(180))
                            .frame(width: 6, height: 9)
                    }
                    .rotationEffect(.degrees(-az))
                    Circle()
                        .fill(Color.white)
                        .frame(width: 4, height: 4)
                }

                VStack(alignment: .leading, spacing: 0) {
                    if let heading = gpsState.bearing {
                        let deg = Int(heading) % 360
                        Text(String(format: "%03d° %@", deg, GeoMath.cardinalDirection(heading)))
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                    } else {
                        Text("---°")
                            .font(.system(size: 11, weight: .bold, design: .monospaced))
                            .foregroundColor(.white)
                    }
                    if gpsState.compassNeedsCalibration {
                        Text("Kalibrasi!")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(Color(hex: 0xFBBF24))
                    }
                }
            }
            .padding(.leading, 6)
            .padding(.trailing, 10)
            .padding(.vertical, 5)
            .background(
                Capsule()
                    .fill(Color(hex: 0x0F172A, alpha: 0.90))
                    .shadow(color: .black.opacity(0.28), radius: 4, x: 0, y: 2)
            )
        }
        .buttonStyle(.plain)
    }
}

private struct TrianglePointer: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.midX, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        p.closeSubpath()
        return p
    }
}

// MARK: - 3. Proactive Compass Calibration Notification Banner

struct CompassCalibrationBanner: View {
    let onCalibrate: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(Color(hex: 0xFDE047))
                .font(.system(size: 16))

            Button(action: onCalibrate) {
                VStack(alignment: .leading, spacing: 1) {
                    Text("Kompas iPhone perlu dikalibrasi")
                        .font(.caption.weight(.bold))
                        .foregroundColor(.white)
                    Text("Ketuk untuk panduan kalibrasi putar angka 8")
                        .font(.caption2)
                        .foregroundColor(Color(hex: 0xFEF3C7))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .buttonStyle(.plain)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundColor(.white.opacity(0.85))
                    .frame(width: 24, height: 24)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(hex: 0x78350F, alpha: 0.94))
        )
    }
}

// MARK: - 4. Full Live Compass & Animated Figure-8 Calibration Sheet

struct CompassAndCalibrationSheet: View {
    let gpsState: GpsLocationState
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    private var azimuth: Double { gpsState.bearing ?? 0.0 }
    private var needsCal: Bool { gpsState.compassNeedsCalibration }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    compassDialView
                    headingReadoutView
                    accuracyPillView
                    figureEightCardView
                }
                .padding(18)
            }
            .navigationTitle("Kompas & Kalibrasi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Selesai") { dismiss() }
                }
            }
        }
    }

    private var compassDialView: some View {
        ZStack {
            CompassDialCanvas(azimuth: azimuth, needsCalibration: needsCal)
                .frame(width: 164, height: 164)

            VStack(spacing: 0) {
                TrianglePointer()
                    .fill(Color(hex: 0xEF4444))
                    .frame(width: 16, height: 48)
                TrianglePointer()
                    .fill(Color(hex: 0xCBD5E1))
                    .rotationEffect(.degrees(180))
                    .frame(width: 16, height: 48)
            }
            .rotationEffect(.degrees(-azimuth))

            Circle()
                .fill(Color.white)
                .frame(width: 10, height: 10)

            RoundedRectangle(cornerRadius: 2)
                .fill(Color(hex: 0x38BDF8))
                .frame(width: 4, height: 12)
                .offset(y: -78)
        }
    }

    @ViewBuilder
    private var headingReadoutView: some View {
        if let heading = gpsState.bearing {
            Text(String(format: "%03d° %@", Int(heading) % 360, GeoMath.cardinalDirection(heading)))
                .font(.system(size: 30, weight: .heavy, design: .monospaced))
        } else {
            Text("Menunggu Sensor Kompas...")
                .font(.headline)
        }
    }

    private var accuracyPillView: some View {
        let statusColor = needsCal ? Color(hex: 0xF59E0B) : Color(hex: 0x10B981)
        let accStr = gpsState.headingAccuracyDeg.map { String(format: "±%.0f°", $0) } ?? "--"
        let labelText = needsCal ? "Perlu Kalibrasi (\(accStr))" : "Kompas Akurat (\(accStr))"
        return HStack(spacing: 6) {
            Image(systemName: needsCal ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundColor(statusColor)
            Text(labelText)
                .font(.caption.weight(.bold))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(statusColor.opacity(0.18))
        .clipShape(Capsule())
    }

    private var figureEightCardView: some View {
        VStack(spacing: 8) {
            Text("Kalibrasi Putar Angka 8 (∞)")
                .font(.subheadline.weight(.bold))
                .foregroundColor(Color(hex: 0x7DD3FC))

            FigureEightCalibrationView()
                .frame(height: 120)

            Text("Gerakkan iPhone membentuk pola angka 8 (∞) secara perlahan sambil memutar pergelangan tangan hingga akurasi kompas stabil.")
                .font(.caption2)
                .foregroundColor(Color(hex: 0xCBD5E1))
                .multilineTextAlignment(.center)
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(hex: 0x0B1320))
        )
    }
}

private struct CompassDialCanvas: View {
    let azimuth: Double
    let needsCalibration: Bool

    var body: some View {
        Canvas { ctx, size in
            let cx = size.width / 2
            let cy = size.height / 2
            let r = min(size.width, size.height) * 0.45
            let circleRect = CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)
            let ringColor = needsCalibration ? Color(hex: 0xF59E0B) : Color(hex: 0x10B981)

            ctx.fill(Path(ellipseIn: circleRect), with: .color(Color(hex: 0x0F172A)))
            ctx.stroke(Path(ellipseIn: circleRect), with: .color(ringColor), lineWidth: 3)

            for deg in stride(from: 0, to: 360, by: 15) {
                let rad = (Double(deg) - azimuth - 90.0) * .pi / 180.0
                let isMajor = deg % 90 == 0
                let inner = r * (isMajor ? 0.78 : 0.87)
                let outer = r * 0.95
                var tick = Path()
                tick.move(to: CGPoint(x: cx + cos(rad) * inner, y: cy + sin(rad) * inner))
                tick.addLine(to: CGPoint(x: cx + cos(rad) * outer, y: cy + sin(rad) * outer))
                let tickColor = deg == 0 ? Color(hex: 0xEF4444) : Color(hex: 0x94A3B8)
                ctx.stroke(tick, with: .color(tickColor), lineWidth: isMajor ? 2.5 : 1.2)
            }
        }
    }
}

/// 60fps glowing Lissajous figure-8 (∞) loop with a 3D-tilting iPhone icon tracing the path.
struct FigureEightCalibrationView: View {
    var body: some View {
        TimelineView(.animation) { timeline in
            let secs = timeline.date.timeIntervalSinceReferenceDate
            let phase = (secs.truncatingRemainder(dividingBy: 3.2) / 3.2) * 2.0 * .pi
            FigureEightCanvas(phase: phase)
        }
    }
}

private struct FigureEightCanvas: View {
    let phase: Double

    var body: some View {
        Canvas { ctx, size in
            let cx = size.width / 2
            let cy = size.height / 2
            let ampX = size.width * 0.36
            let ampY = size.height * 0.35

            var track = Path()
            let steps = 96
            for i in 0...steps {
                let t = (Double(i) / Double(steps)) * 2.0 * .pi
                let pt = CGPoint(x: cx + ampX * sin(t), y: cy + ampY * sin(2 * t))
                if i == 0 { track.move(to: pt) } else { track.addLine(to: pt) }
            }
            ctx.stroke(track, with: .color(Color(hex: 0x334155)), style: StrokeStyle(lineWidth: 5, lineCap: .round))

            for i in 0..<26 {
                let frac = Double(i) / 26.0
                let t = phase - frac * 1.35
                let x = cx + ampX * sin(t)
                let y = cy + ampY * sin(2 * t)
                let r = 5.5 - frac * 3.5
                let dotRect = CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)
                ctx.fill(
                    Path(ellipseIn: dotRect),
                    with: .color(Color(hex: 0x34D399, alpha: (1.0 - frac) * 0.85))
                )
            }

            let px = cx + ampX * sin(phase)
            let py = cy + ampY * sin(2 * phase)
            let dx = ampX * cos(phase)
            let dy = 2.0 * ampY * cos(2 * phase)
            let angle = atan2(dy, dx) * 0.45
            let tilt = 0.62 + 0.38 * abs(cos(phase))
            let pw = 24.0 * tilt
            let ph = 40.0

            ctx.drawLayer { layer in
                layer.translateBy(x: px, y: py)
                layer.rotate(by: .radians(angle))

                layer.fill(
                    Path(ellipseIn: CGRect(x: -24, y: -24, width: 48, height: 48)),
                    with: .color(Color(hex: 0x10B981, alpha: 0.25))
                )
                let bodyRect = CGRect(x: -pw / 2, y: -ph / 2, width: pw, height: ph)
                layer.fill(Path(roundedRect: bodyRect, cornerRadius: 5), with: .color(Color(hex: 0x1E293B)))
                layer.stroke(Path(roundedRect: bodyRect, cornerRadius: 5), with: .color(Color(hex: 0x38BDF8)), lineWidth: 2)

                let screenRect = CGRect(x: -pw * 0.36, y: -ph * 0.34, width: pw * 0.72, height: ph * 0.64)
                layer.fill(Path(roundedRect: screenRect, cornerRadius: 2), with: .color(Color(hex: 0x0F5132)))

                layer.fill(Path(ellipseIn: CGRect(x: -2.5, y: -4.5, width: 5, height: 5)), with: .color(Color(hex: 0xFDE047)))
            }
        }
    }
}

// MARK: - 5. Location Source Picker Sheet (iOS v7.0.0: Internal GPS + Full Stonex Bluetooth/TCP RTK GNSS)

struct LocationSourcePickerSheet: View {
    let isDark: Bool
    @ObservedObject var locationManager: LocationElevationManager
    @Environment(\.dismiss) private var dismiss
    @State private var showRtkClientSheet = false

    private var currentMode: GpsLocationSourceMode {
        locationManager.state.sourceMode
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                gpsPhoneCard
                externalRtkCard

                if currentMode.isExternalRtk {
                    Button {
                        showRtkClientSheet = true
                    } label: {
                        Label("Konfigurasi RTK Stonex (Bluetooth / Antena)", systemImage: "antenna.radiowaves.left.and.right")
                            .font(.subheadline.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0x059669))
                }

                Spacer()
            }
            .padding(18)
            .navigationTitle("Sumber Lokasi & Elevasi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
            .sheet(isPresented: $showRtkClientSheet) {
                RtkGnssClientSheet(locationManager: locationManager, isDark: isDark)
            }
        }
    }

    private var gpsPhoneCard: some View {
        let selected = currentMode == .phoneGps
        return Button {
            locationManager.setLocationSourceMode(.phoneGps)
            dismiss()
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "location.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(AMMTheme.fabPrimary(isDark: isDark))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 2) {
                    Text("GPS HP (Internal)")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                    Text("Lokasi GPS perangkat + elevasi barometer internal")
                        .font(.caption2)
                        .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundColor(selected ? AMMTheme.accent(isDark: isDark) : AMMTheme.onSurfaceVariant(isDark: isDark).opacity(0.6))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(selected ? AMMTheme.accent(isDark: isDark).opacity(0.14) : AMMTheme.surface(isDark: isDark))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(selected ? AMMTheme.accent(isDark: isDark) : AMMTheme.outline(isDark: isDark).opacity(0.45), lineWidth: selected ? 1.4 : 1.0)
                    )
            )
        }
        .buttonStyle(.plain)
    }

    private var externalRtkCard: some View {
        let selected = currentMode == .externalRtkBluetooth
        return Button {
            locationManager.setLocationSourceMode(.externalRtkBluetooth)
            showRtkClientSheet = true
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(.white)
                    .frame(width: 40, height: 40)
                    .background(Color(hex: 0x059669))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                VStack(alignment: .leading, spacing: 2) {
                    Text("RTK GNSS Stonex (Bluetooth / NTRIP)")
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                    Text("Bluetooth RTK, NTRIP CORS / Radio UHF, Tinggi Antena & Nivo Bulat")
                        .font(.caption2)
                        .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                }
                Spacer()
                Image(systemName: selected ? "checkmark.circle.fill" : "chevron.right")
                    .foregroundColor(selected ? Color(hex: 0x059669) : AMMTheme.onSurfaceVariant(isDark: isDark).opacity(0.6))
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(selected ? Color(hex: 0x059669).opacity(0.14) : AMMTheme.surface(isDark: isDark))
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(selected ? Color(hex: 0x059669) : AMMTheme.outline(isDark: isDark).opacity(0.45), lineWidth: selected ? 1.4 : 1.0)
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 6. iPhone/iPad Stonex RTK GNSS Internal Radio + NTRIP + Bluetooth + Antenna Parameters Sheet

struct RtkGnssClientSheet: View {
    @ObservedObject var locationManager: LocationElevationManager
    @ObservedObject private var rtk: IosRtkGnssClient
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var correctionMode: RtkCorrectionMode
    @State private var transport: String
    @State private var profileName: String
    @State private var host: String
    @State private var portText: String
    @State private var ntripVersion: String
    @State private var mountpoint: String
    @State private var username: String
    @State private var password: String
    @State private var ggaDelayText: String
    @State private var poleHeightText: String
    @State private var antennaType: AntennaMeasurementType
    @State private var antennaOffsetText: String
    @State private var radioChannel: Int
    @State private var radioFreqText: String
    @State private var radioProtocol: StonexRadioProtocol
    @State private var radioSpacingKhz: Double
    @State private var radioAutoSendSic: Bool
    @State private var notifyBaseChange: Bool
    @State private var showRadioAdvanced: Bool = false

    @State private var tcpHost: String
    @State private var tcpPortText: String
    @State private var selectedBtId: String
    @State private var selectedBtName: String

    @State private var mountpoints: [String] = []
    @State private var loadingMounts = false
    @State private var mountMessage: String? = nil

    init(locationManager: LocationElevationManager, isDark: Bool) {
        self.locationManager = locationManager
        self._rtk = ObservedObject(wrappedValue: locationManager.rtkClient)
        self.isDark = isDark
        let c = locationManager.rtkClient.config
        _correctionMode = State(initialValue: c.correctionMode)
        _transport = State(initialValue: c.roverTransport)
        _profileName = State(initialValue: c.profileName)
        _host = State(initialValue: c.host)
        _portText = State(initialValue: "\(c.port)")
        _ntripVersion = State(initialValue: c.ntripVersion)
        _mountpoint = State(initialValue: c.mountpoint)
        _username = State(initialValue: c.username)
        _password = State(initialValue: c.password)
        _ggaDelayText = State(initialValue: "\(c.ggaIntervalSec)")
        _poleHeightText = State(initialValue: String(format: "%.3f", c.poleHeightMeters))
        _antennaType = State(initialValue: c.antennaMeasurementType)
        _antennaOffsetText = State(initialValue: String(format: "%.3f", c.antennaPhaseOffsetMeters))
        _radioChannel = State(initialValue: min(max(c.radioChannel, 1), 8))
        _radioFreqText = State(initialValue: String(format: "%.5f", c.radioFrequencyMhz))
        _radioProtocol = State(initialValue: c.radioProtocol)
        _radioSpacingKhz = State(initialValue: c.radioChannelSpacingKhz)
        _radioAutoSendSic = State(initialValue: c.radioAutoSendSic)
        _notifyBaseChange = State(initialValue: c.notifyBaseCoordChange)
        _tcpHost = State(initialValue: c.roverTcpHost)
        _tcpPortText = State(initialValue: "\(c.roverTcpPort)")
        _selectedBtId = State(initialValue: c.bluetoothDeviceId)
        _selectedBtName = State(initialValue: c.bluetoothDeviceName)
    }

    private var parsedMeasuredHeight: Double {
        let cleaned = poleHeightText.replacingOccurrences(of: ",", with: ".")
        return min(max(Double(cleaned) ?? 1.600, 0.0), 10.0)
    }

    private var parsedAntennaOffset: Double {
        let cleaned = antennaOffsetText.replacingOccurrences(of: ",", with: ".")
        return min(max(Double(cleaned) ?? AntennaMeasurementType.stonexArpToApcMeters, 0.0), 0.5)
    }

    private var parsedRadioFreq: Double {
        let cleaned = radioFreqText.replacingOccurrences(of: ",", with: ".")
        return min(max(Double(cleaned) ?? StonexRadioChannelPreset.frequency(forChannel: radioChannel), 400.0), 480.0)
    }

    private func buildConfig() -> RtkNtripConfig {
        RtkNtripConfig(
            correctionMode: correctionMode,
            profileName: profileName.trimmingCharacters(in: .whitespaces).isEmpty ? "IDN: PTVI (MIND ID)" : profileName,
            host: host.trimmingCharacters(in: .whitespaces),
            port: Int(portText) ?? 2001,
            ntripVersion: ntripVersion,
            mountpoint: mountpoint.trimmingCharacters(in: .whitespaces),
            username: username.trimmingCharacters(in: .whitespaces),
            password: password,
            ggaIntervalSec: min(max(Int(ggaDelayText) ?? 5, 1), 30),
            poleHeightMeters: parsedMeasuredHeight,
            antennaMeasurementType: antennaType,
            antennaPhaseOffsetMeters: parsedAntennaOffset,
            radioChannel: min(max(radioChannel, 1), 8),
            radioFrequencyMhz: parsedRadioFreq,
            radioProtocol: radioProtocol,
            radioChannelSpacingKhz: radioSpacingKhz,
            radioAutoSendSic: radioAutoSendSic,
            notifyBaseCoordChange: notifyBaseChange,
            roverTransport: transport,
            roverTcpHost: tcpHost.trimmingCharacters(in: .whitespaces),
            roverTcpPort: Int(tcpPortText) ?? 9000,
            bluetoothDeviceId: selectedBtId,
            bluetoothDeviceName: selectedBtName
        )
    }

    var body: some View {
        let effectiveAntennaHeight = buildConfig().effectiveAntennaHeightMeters
        NavigationStack {
            Form {
                // Live RTK Status Banner
                Section {
                    let st = rtk.status
                    let fix = st.latestFix
                    let col = fix.map { Color(hex: $0.fixQuality.colorHex) } ?? Color(hex: 0x475569)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(fix?.fixQuality.shortBadge ?? (st.isConnected ? "TERHUBUNG" : "OFFLINE"))
                                .font(.subheadline.weight(.heavy))
                                .foregroundColor(col)
                            Spacer()
                            Text(st.isNtripStreaming ? "RTCM \(st.rtcmBytesReceived / 1024) KB" : st.statusText)
                                .font(.caption2)
                                .foregroundColor(.secondary)
                                .lineLimit(1)
                        }
                        if let fix {
                            let hrmsTxt = fix.hrmsMeters.map { $0 < 1.0 ? String(format: "%.1f cm", $0 * 100.0) : String(format: "%.2f m", $0) } ?? "-"
                            let ageTxt = fix.diffAgeSeconds.map { String(format: " • Age %.1fs", $0) } ?? ""
                            let altTxt = fix.altitudeMeters.map { String(format: " • Elev %.3f m", $0) } ?? ""
                            let baseTxt = fix.diffStationId.map { " • Base #\($0)" } ?? ""
                            Text("Sat: \(fix.satellites) • HRMS: \(hrmsTxt)\(ageTxt)\(altTxt)\(baseTxt)")
                                .font(.caption2.monospaced())
                                .foregroundColor(.primary)
                        }
                        if let ack = st.lastRadioAck {
                            Text(ack)
                                .font(.caption2.weight(.semibold))
                                .foregroundColor(Color(hex: 0x059669))
                        }
                        if let alertTxt = st.baseChangeAlert {
                            Text("⚠ \(alertTxt)")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(Color(hex: 0xDC2626))
                        }
                    }
                    .padding(.vertical, 4)

                    Toggle(isOn: Binding(
                        get: { rtk.rtkVoiceEnabled },
                        set: { rtk.setRtkVoiceEnabled($0) }
                    )) {
                        Label("Suara Status RTK (Fix/Float/Single)", systemImage: "speaker.wave.2.fill")
                            .font(.subheadline)
                    }
                } header: {
                    Text("Status RTK GNSS")
                }

                // Datalink / Communication Mode (Internal Radio vs NTRIP Internet)
                Section {
                    Picker("Communication Mode", selection: $correctionMode) {
                        Text("Internal Radio").tag(RtkCorrectionMode.radioBaseUhf)
                        Text("NTRIP (Internet)").tag(RtkCorrectionMode.ntripInternet)
                    }
                    .pickerStyle(.segmented)

                    if correctionMode == .radioBaseUhf {
                        // Channel Picker (1: 438.12500 .. 8: 447.12500)
                        Picker("Channel", selection: $radioChannel) {
                            ForEach(StonexRadioChannelPreset.defaults) { preset in
                                Text(preset.label)
                                    .font(.body.monospaced())
                                    .tag(preset.channel)
                            }
                        }
                        .onChange(of: radioChannel) { newCh in
                            let f = StonexRadioChannelPreset.frequency(forChannel: newCh)
                            radioFreqText = String(format: "%.5f", f)
                        }

                        // Frequency (MHz)
                        HStack {
                            Text("Frequency")
                            Spacer()
                            TextField("441.12500", text: $radioFreqText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .font(.body.monospaced())
                                .frame(width: 130)
                            Text("MHz")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                        }

                        // Protocol Picker (Exact 8 Stonex Protocols)
                        Picker("Protocol", selection: $radioProtocol) {
                            ForEach(StonexRadioProtocol.allCases) { proto in
                                Text(proto.label).tag(proto)
                            }
                        }

                        // Advanced DisclosureGroup (Spacing, Air Baud, Auto #SIC)
                        DisclosureGroup("Advanced", isExpanded: $showRadioAdvanced) {
                            Picker("Channel Spacing", selection: $radioSpacingKhz) {
                                Text("12.5 kHz").tag(12.5)
                                Text("25.0 kHz").tag(25.0)
                            }
                            .pickerStyle(.segmented)

                            HStack {
                                Text("Air Baud Rate")
                                Spacer()
                                Text("\(radioProtocol.airBaud) bps")
                                    .font(.caption.monospaced())
                                    .foregroundColor(.secondary)
                            }

                            Toggle("Kirim perintah #SIC ke Rover", isOn: $radioAutoSendSic)
                        }

                        // Notify when base coordinates change toggle
                        Toggle("Notify when base coordinates change", isOn: $notifyBaseChange)
                    }
                } header: {
                    Text(correctionMode == .radioBaseUhf ? "Datalink • Radio Mode (Stonex)" : "Datalink")
                }

                // Antenna Parameters (Measured Height + Measurement Type -> Antenna Height + Apply)
                Section {
                    HStack(spacing: 8) {
                        Text("Measured Height")
                            .font(.subheadline)
                        Spacer()
                        Button {
                            adjustMeasuredHeight(by: -0.10)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .font(.title3)
                                .foregroundColor(Color(hex: 0x0284C7))
                        }
                        .buttonStyle(.plain)

                        TextField("1.600", text: $poleHeightText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.center)
                            .font(.subheadline.weight(.bold).monospaced())
                            .frame(width: 72)

                        Text("m")
                            .font(.caption.weight(.bold))
                            .foregroundColor(.secondary)

                        Button {
                            adjustMeasuredHeight(by: 0.10)
                        } label: {
                            Image(systemName: "plus.circle.fill")
                                .font(.title3)
                                .foregroundColor(Color(hex: 0x0284C7))
                        }
                        .buttonStyle(.plain)
                    }

                    HStack(spacing: 6) {
                        ForEach([1.600, 1.800, 2.000, 2.200], id: \.self) { preset in
                            Button {
                                poleHeightText = String(format: "%.3f", preset)
                            } label: {
                                Text(String(format: "%.2f m", preset))
                                    .font(.caption2.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(abs(parsedMeasuredHeight - preset) < 0.005 ? Color(hex: 0x059669) : Color.secondary.opacity(0.16))
                                    .foregroundColor(abs(parsedMeasuredHeight - preset) < 0.005 ? .white : .primary)
                                    .clipShape(RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    Picker("Measurement Type", selection: $antennaType) {
                        ForEach(AntennaMeasurementType.allCases) { t in
                            Text(t.label).tag(t)
                        }
                    }

                    if antennaType != .phaseCenter {
                        HStack {
                            Text("APC Vertical Offset")
                                .font(.subheadline)
                            Spacer()
                            TextField("0.078", text: $antennaOffsetText)
                                .keyboardType(.decimalPad)
                                .multilineTextAlignment(.trailing)
                                .font(.subheadline.monospaced())
                                .frame(width: 76)
                            Text("m")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }

                    HStack {
                        Text("Antenna Height")
                            .font(.subheadline.weight(.semibold))
                        Spacer()
                        Text(String(format: "%.3f m", effectiveAntennaHeight))
                            .font(.headline.weight(.heavy).monospaced())
                            .foregroundColor(Color(hex: 0x059669))
                    }

                    Button {
                        rtk.applyConfigLive(buildConfig())
                    } label: {
                        Label(
                            rtk.status.isConnected ? "Apply (Kirim ke Rover Stonex)" : "Apply (Simpan Pengaturan)",
                            systemImage: "checkmark.circle.fill"
                        )
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0x1D4ED8))
                } header: {
                    Text("Antenna Parameters")
                } footer: {
                    Text("Elevasi tanah otomatis dikurangi Antenna Height (Measured Height + offset fase antena) secara real-time.")
                }

                // Rover Transport: Bluetooth BLE vs TCP/Wi-Fi
                Section {
                    Picker("Koneksi Rover", selection: $transport) {
                        Text("Bluetooth RTK").tag("BLUETOOTH")
                        Text("TCP / Wi-Fi").tag("TCP")
                    }
                    .pickerStyle(.segmented)

                    if transport == "BLUETOOTH" {
                        HStack {
                            Button {
                                if rtk.isScanningBluetooth {
                                    rtk.stopBluetoothScan()
                                } else {
                                    rtk.startBluetoothScan()
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    if rtk.isScanningBluetooth {
                                        ProgressView().controlSize(.small)
                                        Text("Stop Cari")
                                    } else {
                                        Image(systemName: "dot.radiowaves.left.and.right")
                                        Text("Cari Perangkat RTK")
                                    }
                                }
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(rtk.isScanningBluetooth ? Color(hex: 0xD97706) : Color(hex: 0x0284C7))
                        }

                        Text(rtk.bluetoothStateMessage)
                            .font(.caption2)
                            .foregroundColor(.secondary)

                        if !selectedBtId.isEmpty {
                            HStack(spacing: 6) {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(Color(hex: 0x059669))
                                Text("Dipilih: \(selectedBtName.isEmpty ? "Perangkat RTK" : selectedBtName)")
                                    .font(.caption.weight(.bold))
                            }
                        }

                        ForEach(rtk.discoveredDevices) { dev in
                            let isPicked = selectedBtId == dev.id.uuidString
                            Button {
                                selectedBtId = dev.id.uuidString
                                selectedBtName = dev.name
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 5) {
                                            Text(dev.name)
                                                .font(.subheadline.weight(isPicked || dev.isLikelyGnss ? .bold : .regular))
                                                .foregroundColor(.primary)
                                            if dev.isLikelyGnss {
                                                Text("RTK")
                                                    .font(.system(size: 10, weight: .heavy))
                                                    .foregroundColor(.white)
                                                    .padding(.horizontal, 5)
                                                    .padding(.vertical, 1)
                                                    .background(Color(hex: 0x059669))
                                                    .clipShape(RoundedRectangle(cornerRadius: 4))
                                            }
                                        }
                                        Text("Sinyal: \(dev.rssi) dBm")
                                            .font(.caption2.monospaced())
                                            .foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    if isPicked {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundColor(Color(hex: 0x059669))
                                    }
                                }
                            }
                        }
                    } else {
                        TextField("IP Rover (misal 192.168.4.1)", text: $tcpHost)
                            .keyboardType(.URL)
                            .autocorrectionDisabled()
                        TextField("Port TCP (misal 9000)", text: $tcpPortText)
                            .keyboardType(.numberPad)
                    }
                } header: {
                    Text("Koneksi Rover Stonex / GNSS")
                }

                // NTRIP Server Configuration (only when NTRIP Internet is selected)
                if correctionMode == .ntripInternet {
                    Section {
                        TextField("Nama Server", text: $profileName)
                        HStack {
                            TextField("IP / Host", text: $host)
                                .autocorrectionDisabled()
                            TextField("Port", text: $portText)
                                .keyboardType(.numberPad)
                                .frame(width: 72)
                        }
                        Picker("Versi NTRIP", selection: $ntripVersion) {
                            Text("NTRIP v2.0").tag("2.0")
                            Text("NTRIP v1.0").tag("1.0")
                        }
                        .pickerStyle(.segmented)

                        HStack {
                            TextField("User", text: $username)
                                .autocorrectionDisabled()
                                .textInputAutocapitalization(.never)
                            SecureField("Password", text: $password)
                        }
                        TextField("Mountpoint", text: $mountpoint)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                        HStack {
                            Text("Interval GGA (dtk)")
                            Spacer()
                            TextField("5", text: $ggaDelayText)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(width: 60)
                        }

                        Button {
                            fetchMounts()
                        } label: {
                            HStack {
                                if loadingMounts { ProgressView().controlSize(.small) }
                                else { Image(systemName: "arrow.clockwise") }
                                Text("Ambil Daftar Mountpoint")
                            }
                        }
                        .disabled(loadingMounts || host.isEmpty)

                        if let msg = mountMessage {
                            Text(msg).font(.caption2).foregroundColor(.secondary)
                        }
                        if !mountpoints.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(mountpoints.prefix(14), id: \.self) { mp in
                                        Button {
                                            mountpoint = mp
                                        } label: {
                                            Text(mp)
                                                .font(.caption2.weight(.bold))
                                                .padding(.horizontal, 9)
                                                .padding(.vertical, 5)
                                                .background(mountpoint.caseInsensitiveCompare(mp) == .orderedSame ? Color(hex: 0x059669) : Color.secondary.opacity(0.18))
                                                .foregroundColor(mountpoint.caseInsensitiveCompare(mp) == .orderedSame ? .white : .primary)
                                                .clipShape(Capsule())
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    } header: {
                        Text("Server NTRIP (CORS)")
                    }
                }

                // Connect / Disconnect Action
                Section {
                    if rtk.status.isConnected {
                        Button(role: .destructive) {
                            rtk.disconnect()
                        } label: {
                            Label("Putuskan Koneksi RTK", systemImage: "xmark.circle.fill")
                                .font(.headline)
                                .frame(maxWidth: .infinity)
                        }
                    } else {
                        let canConnect = (transport == "BLUETOOTH" && !selectedBtId.isEmpty) || (transport == "TCP" && !tcpHost.isEmpty)
                        Button {
                            let cfg = buildConfig()
                            locationManager.setLocationSourceMode(.externalRtkBluetooth)
                            rtk.connect(with: cfg)
                        } label: {
                            Label(
                                transport == "BLUETOOTH" && selectedBtId.isEmpty
                                    ? "Pilih Perangkat Bluetooth Dulu"
                                    : (correctionMode == .radioBaseUhf ? "Hubungkan Internal Radio" : "Hubungkan RTK GNSS"),
                                systemImage: "antenna.radiowaves.left.and.right"
                            )
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                        }
                        .disabled(!canConnect)
                    }
                }
            }
            .navigationTitle("Klien RTK Stonex")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") {
                        rtk.stopBluetoothScan()
                        dismiss()
                    }
                }
            }
            .onAppear {
                if transport == "BLUETOOTH" && rtk.discoveredDevices.isEmpty {
                    rtk.startBluetoothScan()
                }
            }
            .onDisappear {
                rtk.stopBluetoothScan()
            }
        }
    }

    private func adjustMeasuredHeight(by delta: Double) {
        let next = min(max(parsedMeasuredHeight + delta, 0.0), 10.0)
        poleHeightText = String(format: "%.3f", next)
    }

    private func fetchMounts() {
        loadingMounts = true
        mountMessage = nil
        Task {
            let res = await rtk.fetchMountpoints(
                host: host,
                port: Int(portText) ?? 2001,
                username: username,
                password: password,
                ntripVersion: ntripVersion
            )
            await MainActor.run {
                loadingMounts = false
                switch res {
                case .success(let list):
                    mountpoints = list
                    mountMessage = list.isEmpty ? "Tidak ada mountpoint" : "\(list.count) mountpoint tersedia"
                case .failure(let err):
                    mountMessage = "Gagal: \(err.localizedDescription)"
                }
            }
        }
    }
}

// MARK: - 7. Electronic Bullseye Level / Nivo Bulat (Blue-Eye) for RTK GNSS

final class PhoneTiltSensorModel: ObservableObject {
    @Published var rollDeg: Double = 0
    @Published var pitchDeg: Double = 0
    private let motionManager = CMMotionManager()

    func start() {
        guard motionManager.isDeviceMotionAvailable, !motionManager.isDeviceMotionActive else { return }
        motionManager.deviceMotionUpdateInterval = 0.05
        motionManager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let g = motion?.gravity else { return }
            let r = atan2(g.x, -g.z) * 180.0 / .pi
            let p = atan2(g.y, hypot(g.x, g.z)) * 180.0 / .pi
            self.rollDeg = self.rollDeg * 0.7 + min(45, max(-45, r)) * 0.3
            self.pitchDeg = self.pitchDeg * 0.7 + min(45, max(-45, p)) * 0.3
        }
    }

    func stop() {
        if motionManager.isDeviceMotionActive {
            motionManager.stopDeviceMotionUpdates()
        }
    }
}

struct RtkNivoBulatView: View {
    let rtkTilt: RtkTiltData?
    @StateObject private var phoneSensor = PhoneTiltSensorModel()
    @State private var zeroRoll: Double = 0
    @State private var zeroPitch: Double = 0
    @State private var isCompact: Bool = false

    private var useRtkImu: Bool {
        guard let t = rtkTilt else { return false }
        return t.isFromRtkImu && Date().timeIntervalSince(t.timestamp) < 6.0
    }

    private var rollDeg: Double {
        useRtkImu ? (rtkTilt?.rollDeg ?? 0) : (phoneSensor.rollDeg - zeroRoll)
    }

    private var pitchDeg: Double {
        useRtkImu ? (rtkTilt?.pitchDeg ?? 0) : (phoneSensor.pitchDeg - zeroPitch)
    }

    private var totalTilt: Double {
        useRtkImu ? (rtkTilt?.tiltDeg ?? 0) : hypot(rollDeg, pitchDeg)
    }

    private var levelColor: Color {
        if totalTilt <= 1.5 { return Color(hex: 0x22C55E) }
        if totalTilt <= 5.0 { return Color(hex: 0xF59E0B) }
        return Color(hex: 0xEF4444)
    }

    var body: some View {
        Group {
            if isCompact {
                HStack(spacing: 5) {
                    Circle().fill(levelColor).frame(width: 9, height: 9)
                    Text(String(format: "Nivo %.1f°", totalTilt))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundColor(.white)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 6)
            } else {
                VStack(spacing: 4) {
                    Text(useRtkImu ? "NIVO RTK IMU" : "NIVO RTK")
                        .font(.system(size: 8.5, weight: .heavy))
                        .foregroundColor(useRtkImu ? Color(hex: 0x34D399) : Color(hex: 0x38BDF8))

                    Canvas { ctx, size in
                        let cx = size.width / 2
                        let cy = size.height / 2
                        let maxR = min(cx, cy) - 2
                        let center = CGPoint(x: cx, y: cy)

                        let bgCircle = Path(ellipseIn: CGRect(x: cx - maxR, y: cy - maxR, width: maxR * 2, height: maxR * 2))
                        ctx.fill(bgCircle, with: .radialGradient(
                            Gradient(colors: [Color(hex: 0x1E3A5F), Color(hex: 0x0A192F)]),
                            center: center, startRadius: 0, endRadius: maxR
                        ))
                        ctx.stroke(bgCircle, with: .color(Color(hex: 0x64748B)), lineWidth: 1.8)

                        let r5 = maxR * 0.62
                        ctx.stroke(Path(ellipseIn: CGRect(x: cx - r5, y: cy - r5, width: r5 * 2, height: r5 * 2)),
                                   with: .color(.white.opacity(0.35)), lineWidth: 1.0)

                        let r15 = maxR * 0.28
                        ctx.stroke(Path(ellipseIn: CGRect(x: cx - r15, y: cy - r15, width: r15 * 2, height: r15 * 2)),
                                   with: .color(levelColor.opacity(0.88)), lineWidth: 1.5)

                        var cross = Path()
                        cross.move(to: CGPoint(x: cx - maxR, y: cy))
                        cross.addLine(to: CGPoint(x: cx + maxR, y: cy))
                        cross.move(to: CGPoint(x: cx, y: cy - maxR))
                        cross.addLine(to: CGPoint(x: cx, y: cy + maxR))
                        ctx.stroke(cross, with: .color(.white.opacity(0.28)), lineWidth: 0.9)

                        let maxDeg = 12.0
                        let dxN = min(1.0, max(-1.0, rollDeg / maxDeg))
                        let dyN = min(1.0, max(-1.0, -pitchDeg / maxDeg))
                        let mag = hypot(dxN, dyN)
                        let s = mag > 1.0 ? 1.0 / mag : 1.0
                        let travel = Double(maxR) * 0.72
                        let bx = cx + CGFloat(dxN * s * travel)
                        let by = cy + CGFloat(dyN * s * travel)
                        let bR = maxR * 0.22
                        let bPath = Path(ellipseIn: CGRect(x: bx - bR, y: by - bR, width: bR * 2, height: bR * 2))
                        ctx.fill(bPath, with: .radialGradient(
                            Gradient(colors: [.white, levelColor, levelColor.opacity(0.75)]),
                            center: CGPoint(x: bx - bR * 0.25, y: by - bR * 0.25),
                            startRadius: 0, endRadius: bR * 1.25
                        ))
                        ctx.stroke(bPath, with: .color(.white.opacity(0.85)), lineWidth: 1.1)
                    }
                    .frame(width: 62, height: 62)

                    Text(String(format: "%.1f°%@", totalTilt, totalTilt <= 1.5 ? " ✓" : ""))
                        .font(.system(size: 11, weight: .heavy, design: .monospaced))
                        .foregroundColor(levelColor)

                    if !useRtkImu {
                        Button("Set Nol") {
                            zeroRoll = phoneSensor.rollDeg
                            zeroPitch = phoneSensor.pitchDeg
                        }
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundColor(Color(hex: 0xCBD5E1))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.white.opacity(0.14))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
        }
        .background(Color(hex: 0x0B1220).opacity(0.88))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(levelColor.opacity(0.45), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.35), radius: 6, y: 2)
        .onTapGesture {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                isCompact.toggle()
            }
        }
        .onAppear { phoneSensor.start() }
        .onDisappear { phoneSensor.stop() }
    }
}

