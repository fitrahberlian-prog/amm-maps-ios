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

    var body: some View {
        let az = gpsState.bearing ?? 0.0
        let needsCal = gpsState.compassNeedsCalibration

        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Rotating Live Compass Dial
                    ZStack {
                        Canvas { ctx, size in
                            let cx = size.width / 2
                            let cy = size.height / 2
                            let r = min(size.width, size.height) * 0.45

                            ctx.fill(Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)), with: .color(Color(hex: 0x0F172A)))
                            ctx.stroke(
                                Path(ellipseIn: CGRect(x: cx - r, y: cy - r, width: r * 2, height: r * 2)),
                                with: .color(needsCal ? Color(hex: 0xF59E0B) : Color(hex: 0x10B981)),
                                lineWidth: 3
                            )

                            for deg in stride(from: 0, to: 360, by: 15) {
                                let rad = (Double(deg) - az - 90.0) * .pi / 180.0
                                let isMajor = deg % 90 == 0
                                let inner = r * (isMajor ? 0.78 : 0.87)
                                let outer = r * 0.95
                                var tick = Path()
                                tick.move(to: CGPoint(x: cx + cos(rad) * inner, y: cy + sin(rad) * inner))
                                tick.addLine(to: CGPoint(x: cx + cos(rad) * outer, y: cy + sin(rad) * outer))
                                ctx.stroke(
                                    tick,
                                    with: .color(deg == 0 ? Color(hex: 0xEF4444) : Color(hex: 0x94A3B8)),
                                    lineWidth: isMajor ? 2.5 : 1.2
                                )
                            }
                        }
                        .frame(width: 164, height: 164)

                        // Needle pointing Magnetic/True North
                        VStack(spacing: 0) {
                            TrianglePointer()
                                .fill(Color(hex: 0xEF4444))
                                .frame(width: 16, height: 48)
                            TrianglePointer()
                                .fill(Color(hex: 0xCBD5E1))
                                .rotationEffect(.degrees(180))
                                .frame(width: 16, height: 48)
                        }
                        .rotationEffect(.degrees(-az))

                        Circle()
                            .fill(Color.white)
                            .frame(width: 10, height: 10)

                        // Fixed top heading lubber marker
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Color(hex: 0x38BDF8))
                            .frame(width: 4, height: 12)
                            .offset(y: -78)
                    }

                    // Digital Heading
                    if let heading = gpsState.bearing {
                        Text(String(format: "%03d° %@", Int(heading) % 360, GeoMath.cardinalDirection(heading)))
                            .font(.system(size: 30, weight: .heavy, design: .monospaced))
                    } else {
                        Text("Menunggu Sensor Kompas...")
                            .font(.headline)
                    }

                    // Accuracy pill
                    HStack(spacing: 6) {
                        Image(systemName: needsCal ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                            .foregroundColor(needsCal ? Color(hex: 0xF59E0B) : Color(hex: 0x10B981))
                        let accStr = gpsState.headingAccuracyDeg.map { String(format: "±%.0f°", $0) } ?? "--"
                        Text(needsCal ? "Perlu Kalibrasi (\(accStr))" : "Kompas Akurat (\(accStr))")
                            .font(.caption.weight(.bold))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background((needsCal ? Color(hex: 0xF59E0B) : Color(hex: 0x10B981)).opacity(0.18))
                    .clipShape(Capsule())

                    // Animated Figure-8 (∞) Phone Calibration Card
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
}

/// 60fps glowing Lissajous figure-8 (∞) loop with a 3D-tilting iPhone icon tracing the path.
struct FigureEightCalibrationView: View {
    var body: some View {
        TimelineView(.animation) { timeline in
            let secs = timeline.date.timeIntervalSinceReferenceDate
            let phase = (secs.truncatingRemainder(dividingBy: 3.2) / 3.2) * 2.0 * .pi

            Canvas { ctx, size in
                let cx = size.width / 2
                let cy = size.height / 2
                let ampX = size.width * 0.36
                let ampY = size.height * 0.35

                // Full ∞ base track
                var track = Path()
                let steps = 96
                for i in 0...steps {
                    let t = (Double(i) / Double(steps)) * 2.0 * .pi
                    let pt = CGPoint(x: cx + ampX * sin(t), y: cy + ampY * sin(2 * t))
                    if i == 0 { track.move(to: pt) } else { track.addLine(to: pt) }
                }
                ctx.stroke(track, with: .color(Color(hex: 0x334155)), style: StrokeStyle(lineWidth: 5, lineCap: .round))

                // Glowing emerald comet trail
                for i in 0..<26 {
                    let frac = Double(i) / 26.0
                    let t = phase - frac * 1.35
                    let x = cx + ampX * sin(t)
                    let y = cy + ampY * sin(2 * t)
                    let r = 5.5 - frac * 3.5
                    ctx.fill(
                        Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                        with: .color(Color(hex: 0x34D399, alpha: (1.0 - frac) * 0.85))
                    )
                }

                // 3D-tilting iPhone tracing the figure-8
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

                    // Soft glow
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
}

// MARK: - 5. Location Source Picker Sheet (iOS: External RTK GNSS shows Red Android-Only Popup)

struct LocationSourcePickerSheet: View {
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var showRedAndroidOnlyPopup = false

    var body: some View {
        NavigationStack {
            ZStack {
                VStack(spacing: 12) {
                    // Option 1: GPS HP (Internal) - Active on iOS
                    Button {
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
                                Text("Lokasi GPS iPhone + elevasi terkalibrasi barometer internal")
                                    .font(.caption2)
                                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                            }
                            Spacer()
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundColor(AMMTheme.accent(isDark: isDark))
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(AMMTheme.accent(isDark: isDark).opacity(0.14))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(AMMTheme.accent(isDark: isDark), lineWidth: 1.3)
                                )
                        )
                    }
                    .buttonStyle(.plain)

                    // Option 2: External RTK GNSS (triggers prominent RED popup on iOS)
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            showRedAndroidOnlyPopup = true
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundColor(Color(hex: 0xEF4444))
                                .frame(width: 40, height: 40)
                                .background(Color(hex: 0xEF4444).opacity(0.14))
                                .clipShape(RoundedRectangle(cornerRadius: 10))

                            VStack(alignment: .leading, spacing: 2) {
                                Text("Alat Eksternal (RTK GNSS)")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                                Text("Lokasi, koordinat & elevasi dari RTK GNSS via Mock Location")
                                    .font(.caption2)
                                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                            }
                            Spacer()
                            Image(systemName: "circle")
                                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark).opacity(0.6))
                        }
                        .padding(12)
                        .background(
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .fill(AMMTheme.surface(isDark: isDark))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                                        .stroke(AMMTheme.outline(isDark: isDark).opacity(0.45), lineWidth: 1.1)
                                )
                        )
                    }
                    .buttonStyle(.plain)

                    Spacer()
                }
                .padding(18)

                // Prominent RED Pop-up Modal: Android-Only Feature Notice
                if showRedAndroidOnlyPopup {
                    Color.black.opacity(0.55)
                        .ignoresSafeArea()
                        .onTapGesture {
                            withAnimation { showRedAndroidOnlyPopup = false }
                        }

                    VStack(spacing: 14) {
                        ZStack {
                            Circle()
                                .fill(Color.white.opacity(0.20))
                                .frame(width: 58, height: 58)
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.system(size: 28, weight: .bold))
                                .foregroundColor(.white)
                        }

                        Text("Hanya Mendukung di Android")
                            .font(.headline.weight(.heavy))
                            .foregroundColor(.white)
                            .multilineTextAlignment(.center)

                        Text("Fitur lokasi dari alat eksternal (RTK GNSS / Mock Location) hanya mendukung di AMM Maps versi Android.")
                            .font(.subheadline.weight(.medium))
                            .foregroundColor(.white.opacity(0.95))
                            .multilineTextAlignment(.center)

                        Button {
                            withAnimation { showRedAndroidOnlyPopup = false }
                        } label: {
                            Text("Mengerti")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(Color(hex: 0xB91C1C))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(Color.white)
                                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                        }
                        .padding(.top, 4)
                    }
                    .padding(20)
                    .background(
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(hex: 0xDC2626), Color(hex: 0x991B1B)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 20, style: .continuous)
                                    .stroke(Color(hex: 0xFCA5A5).opacity(0.65), lineWidth: 1.5)
                            )
                            .shadow(color: Color(hex: 0x991B1B).opacity(0.55), radius: 18, x: 0, y: 8)
                    )
                    .padding(.horizontal, 24)
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
            }
            .navigationTitle("Sumber Lokasi & Elevasi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }
}
