import SwiftUI
import UIKit

// MARK: - Tambah Radius Tidak Aman Sheet (iPhone & iPad)

struct UnsafeRadiusSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    // Empty initial value so transparent placeholder ("Lereng Retak / Zona Blasting") disappears on typing!
    @State private var zoneName = ""
    @State private var radiusInput = "300"
    @State private var unitIsCm = false
    @State private var kind: HazardZoneKind = .crackedSlope

    private var parsedValue: Double {
        Double(radiusInput.replacingOccurrences(of: ",", with: ".")) ?? 0.0
    }

    private var radiusMeters: Double {
        let v = max(0.0, parsedValue)
        return unitIsCm ? (v / 100.0) : v
    }

    private func formatRadius(_ m: Double) -> String {
        if m < 1.0 {
            return String(format: "%.0f cm", m * 100.0)
        } else if m.truncatingRemainder(dividingBy: 1.0) == 0 {
            return "\(Int(m)) m"
        } else {
            return String(format: "%.2f m", m)
        }
    }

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
                                 : "\(formatRadius(alert.distanceToEdgeMeters)) dari \(alert.zoneName)")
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

                    // Manual numeric input + m / cm selector
                    HStack(spacing: 10) {
                        TextField("Nilai radius", text: $radiusInput)
                            .keyboardType(.decimalPad)
                            .textFieldStyle(.roundedBorder)
                        Picker("Satuan", selection: $unitIsCm) {
                            Text("m").tag(false)
                            Text("cm").tag(true)
                        }
                        .pickerStyle(.segmented)
                        .frame(width: 108)
                        .onChange(of: unitIsCm) { isCm in
                            let v = parsedValue
                            guard v > 0 else { return }
                            if isCm {
                                radiusInput = "\(Int(round(v * 100.0)))"
                            } else {
                                let m = v / 100.0
                                radiusInput = m.truncatingRemainder(dividingBy: 1.0) == 0
                                    ? "\(Int(m))"
                                    : String(format: "%.2f", m)
                            }
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            let presets: [(String, Double, Bool)] = [
                                ("50 cm", 50, true),
                                ("10 m", 10, false),
                                ("100 m", 100, false),
                                ("300 m", 300, false),
                                ("500 m", 500, false)
                            ]
                            ForEach(presets, id: \.0) { label, val, isCm in
                                let targetM = isCm ? val / 100.0 : val
                                Button(label) {
                                    unitIsCm = isCm
                                    radiusInput = "\(Int(val))"
                                }
                                .buttonStyle(.bordered)
                                .tint(abs(radiusMeters - targetM) < 0.005 ? Color(hex: 0xDC2626) : .secondary)
                            }
                        }
                    }

                    Button {
                        guard radiusMeters > 0 else { return }
                        let finalName = zoneName.trimmingCharacters(in: .whitespacesAndNewlines)
                        viewModel.addCircularHazardZoneAtCurrentFocus(
                            name: finalName.isEmpty ? kind.label : finalName,
                            kind: kind,
                            radiusMeters: radiusMeters
                        )
                        zoneName = ""
                    } label: {
                        Label(
                            radiusMeters > 0 ? "Tambah Radius \(formatRadius(radiusMeters))" : "Masukkan nilai radius",
                            systemImage: "plus.circle.fill"
                        )
                        .frame(maxWidth: .infinity)
                    }
                    .disabled(radiusMeters <= 0)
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
                                    Text(z.center != nil ? "\(z.kind.label) • \(formatRadius(z.radiusMeters))" : z.kind.label)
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
