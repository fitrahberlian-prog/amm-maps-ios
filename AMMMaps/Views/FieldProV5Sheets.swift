import SwiftUI
import UIKit

// MARK: - Tambah Radius Tidak Aman Sheet (iPhone & iPad)

struct UnsafeRadiusSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    // Empty initial value so transparent placeholder ("Lereng Retak / Zona Blasting") disappears on typing!
    @State private var zoneName = ""
    @State private var radiusM: Double = 300
    @State private var kind: HazardZoneKind = .crackedSlope

    var body: some View {
        NavigationStack {
            List {
                if let alert = viewModel.geofenceAlert {
                    Section {
                        HStack(spacing: 10) {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .foregroundColor(.white)
                            Text(alert.isInside
                                 ? "ZONA TIDAK AMAN: \(alert.zoneName)"
                                 : "\(Int(alert.distanceToEdgeMeters)) m dari \(alert.zoneName)")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.white)
                            Spacer()
                            if alert.isInside {
                                Button(viewModel.unsafeRadiusMuted ? "Bunyikan" : "Bisukan") {
                                    viewModel.toggleUnsafeRadiusMute()
                                }
                                .font(.caption.weight(.bold))
                                .foregroundColor(.white)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(Color.black.opacity(0.32))
                                .clipShape(Capsule())
                            }
                        }
                        .padding(.vertical, 6)
                    }
                    .listRowBackground(Color(hex: 0xB91C1C))
                }

                Section("Radius Baru") {
                    TextField("Lereng Retak / Zona Blasting", text: $zoneName)
                    Picker("Jenis", selection: $kind) {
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
                        let finalName = zoneName.trimmingCharacters(in: .whitespacesAndNewlines)
                        viewModel.addCircularHazardZoneAtCurrentFocus(
                            name: finalName.isEmpty ? kind.label : finalName,
                            kind: kind,
                            radiusMeters: radiusM
                        )
                        zoneName = ""
                    } label: {
                        Label("Tambah Radius \(Int(radiusM)) m", systemImage: "plus.circle.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Color(hex: 0xDC2626))
                }

                if !viewModel.kmlLayers.isEmpty {
                    Section("Dari Layer Poligon") {
                        ForEach(viewModel.kmlLayers.prefix(6)) { layer in
                            let exists = viewModel.hazardZones.contains { $0.sourceLayerId == layer.id }
                            HStack {
                                Text(layer.name).lineLimit(1)
                                Spacer()
                                Button(exists ? "Aktif" : "+ Tandai") {
                                    viewModel.addLayerHazardZone(layer: layer, kind: kind)
                                }
                                .disabled(exists)
                            }
                        }
                    }
                }

                if !viewModel.hazardZones.isEmpty {
                    Section("Zona Aktif (\(viewModel.hazardZones.count))") {
                        ForEach(viewModel.hazardZones) { z in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(z.name).font(.subheadline.weight(.bold))
                                    Text(z.center != nil ? "\(z.kind.label) • \(Int(z.radiusMeters)) m" : z.kind.label)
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
            .navigationTitle("Tambah Radius Tidak Aman")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Selesai") { dismiss() }
                }
            }
        }
    }
}
