import SwiftUI
import UIKit

// MARK: - 1. Track Recording + Elevation Profile Sheet (iPhone & iPad)

struct TrackRecorderSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let session = viewModel.trackSession
        let elevs = session.points.compactMap(\.altitude)

        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    // Summary metrics
                    HStack(spacing: 10) {
                        statCard(
                            title: "Jarak",
                            value: session.totalDistanceMeters >= 1000
                                ? String(format: "%.2f km", session.totalDistanceMeters / 1000.0)
                                : String(format: "%.0f m", session.totalDistanceMeters),
                            color: Color(hex: 0x0284C7)
                        )
                        statCard(
                            title: "Naik (+RL)",
                            value: "+\(Int(session.elevationGainMeters)) m",
                            color: Color(hex: 0x16A34A)
                        )
                        statCard(
                            title: "Turun (-RL)",
                            value: "-\(Int(session.elevationLossMeters)) m",
                            color: Color(hex: 0xEA580C)
                        )
                    }

                    // Elevation Profile Chart
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Profil Elevasi (RL)")
                                .font(.caption.weight(.bold))
                                .foregroundColor(Color(hex: 0x94A3B8))
                            Spacer()
                            if let lo = session.minElevation, let hi = session.maxElevation {
                                Text(String(format: "%.1f – %.1f m", lo, hi))
                                    .font(.caption.monospaced().weight(.semibold))
                                    .foregroundColor(Color(hex: 0x38BDF8))
                            }
                        }

                        if elevs.count >= 2 {
                            Canvas { ctx, size in
                                let lo = elevs.min() ?? 0
                                let hi = elevs.max() ?? 1
                                let span = max(1.0, hi - lo)
                                var line = Path()
                                var fill = Path()
                                for (i, z) in elevs.enumerated() {
                                    let x = size.width * CGFloat(i) / CGFloat(max(1, elevs.count - 1))
                                    let y = size.height - CGFloat((z - lo) / span) * (size.height - 10) - 5
                                    if i == 0 {
                                        line.move(to: CGPoint(x: x, y: y))
                                        fill.move(to: CGPoint(x: x, y: size.height))
                                        fill.addLine(to: CGPoint(x: x, y: y))
                                    } else {
                                        line.addLine(to: CGPoint(x: x, y: y))
                                        fill.addLine(to: CGPoint(x: x, y: y))
                                    }
                                }
                                fill.addLine(to: CGPoint(x: size.width, y: size.height))
                                fill.closeSubpath()
                                ctx.fill(fill, with: .color(Color(hex: 0x38BDF8, alpha: 0.22)))
                                ctx.stroke(line, with: .color(Color(hex: 0x38BDF8)), lineWidth: 2.5)
                            }
                            .frame(height: 110)
                        } else {
                            Text("Grafik profil elevasi akan tampil otomatis setelah >= 2 titik GPS terekam.")
                                .font(.caption)
                                .foregroundColor(Color(hex: 0x94A3B8))
                                .frame(maxWidth: .infinity, minHeight: 74)
                        }
                    }
                    .padding(14)
                    .background(Color(hex: 0x0F172A))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    Toggle(isOn: Binding(
                        get: { viewModel.trackSession.autoPauseEnabled },
                        set: { viewModel.setTrackAutoPause($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Auto-Pause Saat Diam").font(.subheadline.weight(.semibold))
                            Text("Hemat baterai jika kecepatan < 0.4 m/s").font(.caption).foregroundColor(.secondary)
                        }
                    }
                    .padding(12)
                    .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.6))
                    .clipShape(RoundedRectangle(cornerRadius: 12))

                    HStack(spacing: 10) {
                        if !session.isRecording || session.isPaused {
                            Button {
                                viewModel.startOrResumeTrack()
                            } label: {
                                Label(session.isPaused ? "Lanjutkan" : "Mulai Rekam", systemImage: "play.fill")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AMMTheme.fabPrimary(isDark: isDark))
                        } else {
                            Button {
                                viewModel.pauseTrack()
                            } label: {
                                Label("Jeda", systemImage: "pause.fill")
                                    .font(.subheadline.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 12)
                            }
                            .buttonStyle(.bordered)
                        }

                        if session.isRecording || !session.points.isEmpty {
                            Button(role: .destructive) {
                                viewModel.resetTrack()
                            } label: {
                                Label("Reset", systemImage: "stop.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.vertical, 12)
                                    .padding(.horizontal, 14)
                            }
                            .buttonStyle(.bordered)
                        }
                    }

                    if session.points.count >= 2 {
                        HStack(spacing: 10) {
                            Button {
                                dismiss()
                                viewModel.exportTrack(asGpx: true)
                            } label: {
                                Label("Ekspor GPX", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.bordered)

                            Button {
                                dismiss()
                                viewModel.exportTrack(asGpx: false)
                            } label: {
                                Label("Ekspor KML", systemImage: "square.and.arrow.up")
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Rekam Jejak & Elevasi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }

    private func statCard(title: String, value: String, color: Color) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.caption2).foregroundColor(.secondary)
            Text(value).font(.headline.weight(.heavy)).foregroundColor(color)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }
}

// MARK: - 2. Geofencing & Blasting / Hazard Zone Sheet (iPhone & iPad)

struct GeofenceHazardSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var zoneName = "Zona Blasting Pit"
    @State private var radiusM: Double = 300
    @State private var kind: HazardZoneKind = .blasting

    var body: some View {
        NavigationStack {
            List {
                if let alert = viewModel.geofenceAlert {
                    Section {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.white)
                            Text(alert.isInside
                                 ? "BAHAYA! Anda berada di dalam \(alert.zoneName) (\(alert.kind.label))"
                                 : "Peringatan: \(Int(alert.distanceToEdgeMeters))m dari \(alert.zoneName)")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.white)
                        }
                        .padding(.vertical, 6)
                    }
                    .listRowBackground(Color(hex: 0xB91C1C))
                }

                Section("Tambah Radius Cepat (Posisi Peta / GPS)") {
                    TextField("Nama Zona", text: $zoneName)
                    Picker("Kategori", selection: $kind) {
                        ForEach(HazardZoneKind.allCases) { k in
                            Text(k.label).tag(k)
                        }
                    }
                    HStack {
                        Text("Radius: \(Int(radiusM)) m").font(.subheadline.weight(.semibold))
                        Spacer()
                        ForEach([100.0, 300.0, 500.0], id: \.self) { r in
                            Button("\(Int(r))m") { radiusM = r }
                                .buttonStyle(.bordered)
                                .tint(radiusM == r ? Color(hex: 0xDC2626) : .secondary)
                        }
                    }
                    Button {
                        viewModel.addCircularHazardZoneAtCurrentFocus(
                            name: zoneName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Zona Blasting" : zoneName,
                            kind: kind,
                            radiusMeters: radiusM
                        )
                    } label: {
                        Label("Tambah Zona Radius \(Int(radiusM))m", systemImage: "plus.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0xDC2626))
                }

                if !viewModel.kmlLayers.isEmpty {
                    Section("Tandai Layer Poligon sebagai Zona Bahaya") {
                        ForEach(viewModel.kmlLayers.prefix(6)) { layer in
                            let exists = viewModel.hazardZones.contains { $0.sourceLayerId == layer.id }
                            HStack {
                                Text(layer.name).lineLimit(1)
                                Spacer()
                                Button(exists ? "Aktif" : "+ Tandai") {
                                    viewModel.addLayerHazardZone(layer: layer, kind: .iupBoundary)
                                }
                                .disabled(exists)
                            }
                        }
                    }
                }

                if !viewModel.hazardZones.isEmpty {
                    Section("Zona Bahaya Aktif (\(viewModel.hazardZones.count))") {
                        ForEach(viewModel.hazardZones) { z in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(z.name).font(.subheadline.weight(.bold))
                                    Text(z.center != nil ? "\(z.kind.label) • Radius \(Int(z.radiusMeters))m" : "\(z.kind.label) • Poligon Layer")
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                }
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { z.isEnabled },
                                    set: { _ in viewModel.toggleHazardZone(id: z.id) }
                                ))
                                .labelsHidden()
                            }
                        }
                        .onDelete { idxs in
                            for i in idxs {
                                viewModel.deleteHazardZone(id: viewModel.hazardZones[i].id)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Geofencing & Zona Bahaya")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Selesai") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 3. Offline Basemap Tile Caching Sheet (iPhone & iPad)

struct OfflineTileCacheSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var selectedStyle: OsmBasemapStyle = .osmStandard
    @State private var maxZoom: Int = 16

    var body: some View {
        NavigationStack {
            Form {
                Section("Gaya Peta Basemap Offline") {
                    Picker("Basemap", selection: $selectedStyle) {
                        ForEach(OsmBasemapStyle.allCases, id: \.self) { st in
                            Text(st.label).tag(st)
                        }
                    }
                    .pickerStyle(.segmented)

                    Picker("Detail Zoom Maksimum", selection: $maxZoom) {
                        Text("Sedang (z15)").tag(15)
                        Text("Tajam (z16)").tag(16)
                        Text("Ultra (z17)").tag(17)
                    }
                    .pickerStyle(.segmented)
                }

                Section("Status Cache Perangkat") {
                    HStack {
                        Text("Ukuran Cache Offline")
                        Spacer()
                        Text(String(format: "%.1f MB", viewModel.offlineCacheSizeMb))
                            .font(.subheadline.monospaced().weight(.bold))
                    }

                    if let prog = viewModel.offlineCacheProgress, prog.isRunning {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: Double(prog.done), total: Double(max(1, prog.total)))
                            Text("Mengunduh tile: \(prog.done) / \(prog.total)")
                                .font(.caption.monospaced())
                                .foregroundColor(.secondary)
                        }
                    }

                    Button {
                        viewModel.downloadOfflineTiles(style: selectedStyle, minZoom: 12, maxZoom: maxZoom)
                    } label: {
                        Label("Unduh Area Peta Ini untuk Offline", systemImage: "arrow.down.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0x0284C7))
                    .disabled(viewModel.offlineCacheProgress?.isRunning == true)

                    if viewModel.offlineCacheSizeMb > 0.05 {
                        Button(role: .destructive) {
                            viewModel.clearOfflineTileCache()
                        } label: {
                            Label("Hapus Semua Cache Tile Offline", systemImage: "trash")
                        }
                    }
                }
            }
            .navigationTitle("Peta Offline (Tile Cache)")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                selectedStyle = viewModel.osmBasemapStyle
                viewModel.refreshOfflineCacheSize()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }
}
