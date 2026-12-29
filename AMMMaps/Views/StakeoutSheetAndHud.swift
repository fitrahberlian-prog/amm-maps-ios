import SwiftUI

/// Interactive Stakeout XY coordinate input sheet supporting WGS 1984 UTM Indonesia (46N–54S),
/// Decimal Degrees (DD), and Degrees Minutes Seconds (DMS), plus optional target Elevation (Z).
struct StakeoutInputSheet: View {
    let initialZone: IndonesiaUtmZone
    let crosshairGeo: GeoPoint?
    let existingTarget: StakeoutTarget?
    let isDark: Bool
    let onStartStakeout: (StakeoutTarget) -> Void

    @Environment(\.dismiss) private var dismiss

    @State private var format: CoordFormat = .utm
    @State private var label: String = "Target Stakeout"
    @State private var selectedZone: IndonesiaUtmZone = IndonesiaUtmCatalog.byId("51S")

    // UTM fields
    @State private var eastingText: String = ""
    @State private var northingText: String = ""

    // DD fields
    @State private var latText: String = ""
    @State private var lonText: String = ""

    // DMS fields
    @State private var latDeg: String = ""
    @State private var latMin: String = ""
    @State private var latSec: String = ""
    @State private var latSouth: Bool = true
    @State private var lonDeg: String = ""
    @State private var lonMin: String = ""
    @State private var lonSec: String = ""
    @State private var lonWest: Bool = false

    // Optional elevation
    @State private var elevationText: String = ""
    @State private var errorMessage: String? = nil
    @State private var showZonePicker = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Format selector (UTM / DD / DMS)
                    Picker("Format Koordinat", selection: $format) {
                        Text("UTM (X/Y)").tag(CoordFormat.utm)
                        Text("DD (Desimal)").tag(CoordFormat.decimal)
                        Text("DMS (Derajat)").tag(CoordFormat.dms)
                    }
                    .pickerStyle(.segmented)

                    // Target Label
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Nama / ID Target")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                        TextField("Contoh: BM-01 / Patok Pit A", text: $label)
                            .textFieldStyle(.roundedBorder)
                    }

                    // Fill from Crosshair quick action
                    if let ch = crosshairGeo {
                        Button {
                            populateFields(from: ch, zone: selectedZone)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus.viewfinder")
                                Text("Isi dari Posisi Crosshair Peta")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundColor(AMMTheme.accent(isDark: isDark))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(AMMTheme.surfaceVariant(isDark: isDark))
                            .clipShape(Capsule())
                        }
                    }

                    // Format-specific fields
                    switch format {
                    case .utm:
                        utmInputSection
                    case .decimal:
                        ddInputSection
                    case .dms:
                        dmsInputSection
                    }

                    // Optional Elevation (Z)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Elevasi Target / Z (opsional, meter mdpl)")
                            .font(.caption.weight(.semibold))
                            .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                        TextField("Contoh: 145.5", text: $elevationText)
                            .keyboardType(.numbersAndPunctuation)
                            .textFieldStyle(.roundedBorder)
                    }

                    // Live parsed preview
                    if let preview = parseCurrentPoint() {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Pratinjau Koordinat Valid")
                                .font(.caption2.weight(.bold))
                                .foregroundColor(AMMTheme.accent(isDark: isDark))
                            Text(GeoMath.formatCoordinate(preview, format: .utm, utmZonePref: selectedZone))
                                .font(.system(size: 11.5, design: .monospaced))
                            Text(GeoMath.formatCoordinate(preview, format: .decimal))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(AMMTheme.surfaceVariant(isDark: isDark))
                        )
                    }

                    if let err = errorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundColor(.red)
                    }

                    Button {
                        submit()
                    } label: {
                        HStack {
                            Image(systemName: "scope")
                            Text("Mulai Stakeout")
                                .fontWeight(.bold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(AMMTheme.stakeoutOrange)
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .padding(.top, 4)
                }
                .padding(18)
            }
            .navigationTitle("Stakeout Koordinat XY")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }
                }
            }
            .onAppear {
                let concrete = initialZone.zone != nil ? initialZone : IndonesiaUtmCatalog.byId("51S")
                selectedZone = existingTarget?.utmZone.zone != nil ? (existingTarget?.utmZone ?? concrete) : concrete
                if let existing = existingTarget {
                    label = existing.label
                    populateFields(from: existing.geoPoint, zone: selectedZone)
                } else if let ch = crosshairGeo {
                    populateFields(from: ch, zone: selectedZone)
                }
            }
            .sheet(isPresented: $showZonePicker) {
                IndonesiaUtmZonePickerSheet(
                    selectedZone: selectedZone,
                    isDark: isDark,
                    title: "Pilih Zona UTM Stakeout",
                    subtitle: "Zona WGS 1984 UTM Indonesia (46N–54S)",
                    allowAuto: false,
                    onSelect: { zone in
                        selectedZone = zone
                    }
                )
                .presentationDetents([.medium, .large])
            }
        }
    }

    private var utmInputSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                showZonePicker = true
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Zona WGS 1984 UTM Indonesia")
                            .font(.caption2)
                            .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                        Text("\(selectedZone.label) (\(selectedZone.shortCode))")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                    }
                    Spacer()
                    Image(systemName: "chevron.right")
                        .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                }
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(AMMTheme.surfaceVariant(isDark: isDark))
                )
            }
            .buttonStyle(.plain)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Easting (X) — meter")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                    TextField("Contoh: 407250.5", text: $eastingText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Northing (Y) — meter")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                    TextField("Contoh: 9704120.2", text: $northingText)
                        .keyboardType(.decimalPad)
                        .textFieldStyle(.roundedBorder)
                }
            }
        }
    }

    private var ddInputSection: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Latitude (DD)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                TextField("Contoh: -2.675410", text: $latText)
                    .keyboardType(.numbersAndPunctuation)
                    .textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Longitude (DD)")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                TextField("Contoh: 122.165320", text: $lonText)
                    .keyboardType(.numbersAndPunctuation)
                    .textFieldStyle(.roundedBorder)
            }
        }
    }

    private var dmsInputSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Lintang (Latitude DMS)")
                .font(.caption.weight(.semibold))
                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
            HStack(spacing: 6) {
                TextField("Deg", text: $latDeg).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                Text("°")
                TextField("Min", text: $latMin).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                Text("'")
                TextField("Sec", text: $latSec).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                Text("\"")
                Picker("", selection: $latSouth) {
                    Text("S").tag(true)
                    Text("N").tag(false)
                }
                .pickerStyle(.segmented)
                .frame(width: 72)
            }

            Text("Bujur (Longitude DMS)")
                .font(.caption.weight(.semibold))
                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
            HStack(spacing: 6) {
                TextField("Deg", text: $lonDeg).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                Text("°")
                TextField("Min", text: $lonMin).keyboardType(.numberPad).textFieldStyle(.roundedBorder)
                Text("'")
                TextField("Sec", text: $lonSec).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                Text("\"")
                Picker("", selection: $lonWest) {
                    Text("E").tag(false)
                    Text("W").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(width: 72)
            }
        }
    }

    private func populateFields(from geo: GeoPoint, zone: IndonesiaUtmZone) {
        let utm = ProjectionMath.wgs84ToUtm(
            latDeg: geo.latitude,
            lonDeg: geo.longitude,
            forcedZone: zone.zone,
            forcedSouthern: zone.isSouthern
        )
        eastingText = String(format: "%.2f", utm.easting)
        northingText = String(format: "%.2f", utm.northing)
        latText = String(format: "%.6f", geo.latitude)
        lonText = String(format: "%.6f", geo.longitude)

        latSouth = geo.latitude < 0
        let absLat = abs(geo.latitude)
        let ld = Int(floor(absLat))
        let lmFull = (absLat - Double(ld)) * 60.0
        let lm = Int(floor(lmFull))
        let ls = (lmFull - Double(lm)) * 60.0
        latDeg = "\(ld)"
        latMin = "\(lm)"
        latSec = String(format: "%.2f", ls)

        lonWest = geo.longitude < 0
        let absLon = abs(geo.longitude)
        let od = Int(floor(absLon))
        let omFull = (absLon - Double(od)) * 60.0
        let om = Int(floor(omFull))
        let os = (omFull - Double(om)) * 60.0
        lonDeg = "\(od)"
        lonMin = "\(om)"
        lonSec = String(format: "%.2f", os)

        if let alt = geo.altitude {
            elevationText = String(format: "%.1f", alt)
        }
    }

    private func parseCurrentPoint() -> GeoPoint? {
        switch format {
        case .utm:
            return StakeoutCoordinateParser.parseUtm(
                eastingText: eastingText,
                northingText: northingText,
                zone: selectedZone,
                elevationText: elevationText
            )
        case .decimal:
            return StakeoutCoordinateParser.parseDecimalDegrees(
                latText: latText,
                lonText: lonText,
                elevationText: elevationText
            )
        case .dms:
            return StakeoutCoordinateParser.parseDmsComponents(
                latDeg: latDeg, latMin: latMin, latSec: latSec, latSouth: latSouth,
                lonDeg: lonDeg, lonMin: lonMin, lonSec: lonSec, lonWest: lonWest,
                elevationText: elevationText
            )
        }
    }

    private func submit() {
        guard let pt = parseCurrentPoint() else {
            errorMessage = "Koordinat tidak valid. Periksa kembali angka X/Y atau Lat/Lon."
            return
        }
        errorMessage = nil
        let cleanLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
        let summary = GeoMath.formatCoordinate(pt, format: format, utmZonePref: selectedZone)
        let target = StakeoutTarget(
            label: cleanLabel.isEmpty ? "Target Stakeout" : cleanLabel,
            geoPoint: pt,
            inputSummary: summary,
            utmZone: selectedZone
        )
        onStartStakeout(target)
        dismiss()
    }
}

// MARK: - Live Stakeout HUD Card

struct StakeoutHudCard: View {
    let target: StakeoutTarget
    let originGeo: GeoPoint?
    let usingGpsOrigin: Bool
    let utmZonePref: IndonesiaUtmZone
    let isDark: Bool
    var headingDeg: Double? = nil
    let onFocus: () -> Void
    let onSavePoint: () -> Void
    let onEditTarget: () -> Void
    let onClose: () -> Void

    @State private var showBullseye = true

    var body: some View {
        let distance = originGeo.map { GeoMath.distanceMeters($0, target.geoPoint) }
        let bearing = originGeo.map { GeoMath.bearingDegrees($0, target.geoPoint) }
        let deltas = originGeo.map { StakeoutCoordinateParser.computeUtmDeltaMeters(from: $0, to: target.geoPoint, zonePref: utmZonePref) }
        let deltaZ: Double? = {
            guard let tAlt = target.geoPoint.altitude, let oAlt = originGeo?.altitude else { return nil }
            return tAlt - oAlt
        }()
        let arrived = (distance ?? 999) <= 2.0
        let liveHeading = headingDeg ?? 0.0

        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: arrived ? "checkmark.seal.fill" : "scope")
                    .foregroundColor(arrived ? Color(hex: 0x4ADE80) : AMMTheme.stakeoutOrange)
                    .font(.system(size: 16, weight: .bold))

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(target.label)
                            .font(.caption.weight(.bold))
                            .foregroundColor(.white)
                            .lineLimit(1)
                        if arrived {
                            Text("✓ TIBA")
                                .font(.system(size: 9.5, weight: .black))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color(hex: 0x16A34A))
                                .foregroundColor(.white)
                                .clipShape(Capsule())
                        }
                    }
                    Text(usingGpsOrigin ? "GPS Live • Hadap \(Int(liveHeading))°" : "Crosshair Peta")
                        .font(.system(size: 10))
                        .foregroundColor(.white.opacity(0.72))
                }

                Spacer()

                if let dist = distance, let brg = bearing {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(GeoMath.formatDistance(dist))
                            .font(.system(size: 15, weight: .heavy, design: .monospaced))
                            .foregroundColor(arrived ? Color(hex: 0x4ADE80) : Color(hex: 0xFDE047))
                        Text(String(format: "Az %.0f° (%@)", brg, GeoMath.cardinalDirection(brg)))
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundColor(.white.opacity(0.88))
                    }
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { showBullseye.toggle() }
                } label: {
                    Image(systemName: showBullseye ? "target" : "circle.dashed")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundColor(showBullseye ? Color(hex: 0x38BDF8) : .white.opacity(0.7))
                }

                Button(action: onClose) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 19))
                        .foregroundColor(.white.opacity(0.75))
                }
            }

            // Realtime Sensor-Fused Heading-Up Bullseye Radar
            if showBullseye, let dist = distance, let brg = bearing {
                let relRad = (brg - liveHeading) * .pi / 180.0
                let fwdM = dist * cos(relRad)
                let rightM = dist * sin(relRad)
                let maxScale: Double = dist <= 1.0 ? 1.0 : (dist <= 5.0 ? 5.0 : (dist <= 20.0 ? 20.0 : 50.0))

                HStack(spacing: 12) {
                    Canvas { ctx, size in
                        let c = CGPoint(x: size.width / 2, y: size.height / 2)
                        let rMax = min(size.width, size.height) / 2 - 6

                        // Forward sight cone
                        var cone = Path()
                        cone.move(to: c)
                        cone.addLine(to: CGPoint(x: c.x - rMax * 0.34, y: c.y - rMax))
                        cone.addLine(to: CGPoint(x: c.x + rMax * 0.34, y: c.y - rMax))
                        cone.closeSubpath()
                        ctx.fill(cone, with: .color(Color(hex: 0x38BDF8, alpha: 0.16)))

                        // Concentric rings
                        for frac in [1.0, 0.65, 0.32] {
                            let r = rMax * frac
                            let rect = CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)
                            ctx.stroke(Path(ellipseIn: rect), with: .color(Color.white.opacity(0.24)), lineWidth: 1)
                        }

                        // Rotating North indicator synced to live magnetometer+gyro heading
                        let northRad = -liveHeading * .pi / 180.0
                        let nPt = CGPoint(x: c.x + CGFloat(sin(northRad)) * rMax, y: c.y - CGFloat(cos(northRad)) * rMax)
                        ctx.fill(Path(ellipseIn: CGRect(x: nPt.x - 4, y: nPt.y - 4, width: 8, height: 8)), with: .color(Color(hex: 0xEF4444)))

                        // Center device dot
                        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)), with: .color(Color(hex: 0x38BDF8)))

                        // Target dot rotated relative to phone heading
                        let tx = min(max(rightM / maxScale, -1.0), 1.0)
                        let ty = min(max(-fwdM / maxScale, -1.0), 1.0)
                        let tPt = CGPoint(x: c.x + CGFloat(tx) * rMax, y: c.y + CGFloat(ty) * rMax)
                        var line = Path()
                        line.move(to: c)
                        line.addLine(to: tPt)
                        ctx.stroke(line, with: .color(arrived ? Color(hex: 0x4ADE80) : AMMTheme.stakeoutOrange), lineWidth: 2)
                        ctx.fill(Path(ellipseIn: CGRect(x: tPt.x - 5.5, y: tPt.y - 5.5, width: 11, height: 11)), with: .color(arrived ? Color(hex: 0x4ADE80) : AMMTheme.stakeoutOrange))
                    }
                    .frame(width: 82, height: 82)

                    VStack(alignment: .leading, spacing: 4) {
                        Text(fwdM >= 0 ? String(format: "MAJU %.2f m", abs(fwdM)) : String(format: "MUNDUR %.2f m", abs(fwdM)))
                            .font(.system(size: 12, weight: .heavy, design: .monospaced))
                            .foregroundColor(Color(hex: 0x38BDF8))
                        Text(rightM >= 0 ? String(format: "KANAN %.2f m", abs(rightM)) : String(format: "KIRI %.2f m", abs(rightM)))
                            .font(.system(size: 12, weight: .heavy, design: .monospaced))
                            .foregroundColor(Color(hex: 0xFBBF24))
                        if let dz = deltaZ {
                            Text(dz >= 0 ? String(format: "FILL %+.2f m", dz) : String(format: "CUT %.2f m", dz))
                                .font(.system(size: 11, weight: .bold, design: .monospaced))
                                .foregroundColor(dz >= 0 ? Color(hex: 0x4ADE80) : Color(hex: 0xF87171))
                        }
                    }
                    Spacer()
                }
                .padding(.vertical, 2)
            } else if let (dx, dy) = deltas {
                HStack(spacing: 8) {
                    deltaChip(
                        title: "ΔX (E)",
                        value: String(format: "%+.1fm %@", dx, dx >= 0 ? "Timur" : "Barat")
                    )
                    deltaChip(
                        title: "ΔY (N)",
                        value: String(format: "%+.1fm %@", dy, dy >= 0 ? "Utara" : "Selatan")
                    )
                    if let dz = deltaZ {
                        deltaChip(
                            title: "ΔZ",
                            value: String(format: "%+.1fm", dz)
                        )
                    }
                }
            }

            HStack(spacing: 8) {
                hudMiniButton(icon: "scope", title: "Fokus", action: onFocus)
                hudMiniButton(icon: "mappin.and.ellipse", title: "Simpan Titik", action: onSavePoint)
                hudMiniButton(icon: "pencil", title: "Ubah XY", action: onEditTarget)
            }
        }
        .padding(10)
        .ammLiquidGlass(cornerRadius: 16, isDark: true, tint: Color(hex: 0x09101C))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke((arrived ? Color(hex: 0x22C55E) : AMMTheme.stakeoutOrange).opacity(0.8), lineWidth: 1.3)
        )
    }

    private func deltaChip(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 9, weight: .bold))
                .foregroundColor(.white.opacity(0.65))
            Text(value)
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.1))
        .clipShape(RoundedRectangle(cornerRadius: 7))
    }

    private func hudMiniButton(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 11))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
            .background(Color.white.opacity(0.14))
            .clipShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
    }
}
