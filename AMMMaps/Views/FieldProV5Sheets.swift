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

// MARK: - v7.2.0 Kolaborasi Shift Live (Grade Control Multi-User Real-Time)

struct LiveCollabShiftSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    @State private var userName: String = ""
    @State private var areaName: String = "Barat"
    @State private var roomCode: String = ""
    @State private var serverUrl: String = defaultCollabServerURL
    @State private var autoSyncLocal: Bool = true
    @State private var showServerConfig: Bool = false

    private static let timeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    var body: some View {
        NavigationStack {
            List {
                // Live Status Banner
                if viewModel.collabStatus.isActive {
                    let st = viewModel.collabStatus
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Circle()
                                    .fill(st.isConnected ? Color(hex: 0x4ADE80) : Color(hex: 0xFBBF24))
                                    .frame(width: 9, height: 9)
                                Text(st.isConnected ? "LIVE • Room \(st.roomCode)" : st.statusText)
                                    .font(.subheadline.weight(.bold))
                                    .foregroundColor(.white)
                                Spacer()
                                if st.pendingQueueCount > 0 {
                                    Text("Antre \(st.pendingQueueCount)")
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(Color(hex: 0xFDE047))
                                }
                            }
                            Text("User: \(st.userName) (\(st.areaName)) • Online: \(max(1, st.members.count))")
                                .font(.caption)
                                .foregroundColor(Color.white.opacity(0.9))
                        }
                        .padding(.vertical, 4)
                    }
                    .listRowBackground(st.isConnected ? Color(hex: 0x065F46) : Color(hex: 0x92400E))
                }

                Section("Identitas & Area Split Shift") {
                    TextField("Nama User / Geologist (mis. Fitra)", text: $userName)
                        .disabled(viewModel.collabStatus.isActive)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(CollabConfig.areaPresets, id: \.self) { preset in
                                Button(preset) {
                                    if !viewModel.collabStatus.isActive {
                                        areaName = preset
                                    }
                                }
                                .buttonStyle(.bordered)
                                .tint(areaName.caseInsensitiveCompare(preset) == .orderedSame ? Color(hex: 0x0F766E) : .secondary)
                                .disabled(viewModel.collabStatus.isActive)
                            }
                        }
                    }

                    TextField("Area custom (mis. Pit Utara)", text: $areaName)
                        .disabled(viewModel.collabStatus.isActive)
                }

                Section("Room Shift Bersama") {
                    HStack(spacing: 8) {
                        TextField("Kode Room (mis. GC-4821)", text: $roomCode)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .disabled(viewModel.collabStatus.isActive)
                        if !viewModel.collabStatus.isActive {
                            Button("Buat") {
                                roomCode = CollabConfig.generateRoomCode()
                            }
                            .buttonStyle(.bordered)
                        }
                        Button {
                            let code = roomCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
                            if !code.isEmpty {
                                UIPasteboard.general.string = code
                                viewModel.showToast("Kode Room \(code) disalin")
                            }
                        } label: {
                            Image(systemName: "doc.on.doc")
                        }
                        .buttonStyle(.bordered)
                    }

                    if !viewModel.collabStatus.isActive {
                        Toggle("Bagikan titik peta ini saat gabung", isOn: $autoSyncLocal)
                    }

                    if viewModel.collabStatus.isActive {
                        HStack(spacing: 10) {
                            Button {
                                viewModel.syncCollabBatchNow()
                            } label: {
                                Label("Sinkron Ulang", systemImage: "arrow.triangle.2.circlepath")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.bordered)

                            Button(role: .destructive) {
                                viewModel.leaveCollabRoom()
                            } label: {
                                Label("Keluar Room", systemImage: "rectangle.portrait.and.arrow.right")
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(Color(hex: 0xDC2626))
                        }
                    } else {
                        Button {
                            let trimmedCode = roomCode.trimmingCharacters(in: .whitespacesAndNewlines)
                            let finalCode = trimmedCode.isEmpty ? CollabConfig.generateRoomCode() : trimmedCode
                            roomCode = finalCode
                            let cfg = CollabConfig(
                                userName: userName.trimmingCharacters(in: .whitespacesAndNewlines),
                                areaName: areaName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Barat" : areaName.trimmingCharacters(in: .whitespacesAndNewlines),
                                roomCode: finalCode,
                                serverUrl: serverUrl.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? defaultCollabServerURL : serverUrl.trimmingCharacters(in: .whitespacesAndNewlines),
                                autoSyncLocalOnJoin: autoSyncLocal
                            )
                            viewModel.joinCollabRoom(cfg)
                        } label: {
                            Label("Gabung / Mulai Kolaborasi Live", systemImage: "person.3.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(userName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0x0F766E))
                    }
                }

                if viewModel.collabStatus.isActive && !viewModel.collabStatus.members.isEmpty {
                    Section("Tim Online (\(viewModel.collabStatus.members.count))") {
                        ForEach(viewModel.collabStatus.members) { m in
                            HStack {
                                Image(systemName: m.device == "ipad" ? "ipad" : "iphone")
                                    .foregroundColor(Color(hex: 0x10B981))
                                Text(m.user)
                                    .font(.subheadline.weight(.semibold))
                                Text(m.device.uppercased())
                                    .font(.caption2)
                                    .foregroundColor(.secondary)
                                Spacer()
                                if !m.area.isEmpty {
                                    Text(m.area)
                                        .font(.caption.weight(.bold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(Color(hex: 0x0F766E).opacity(0.16))
                                        .foregroundColor(Color(hex: 0x0F766E))
                                        .clipShape(Capsule())
                                }
                            }
                        }
                    }
                }

                if viewModel.collabStatus.isActive && !viewModel.collabStatus.activity.isEmpty {
                    Section("Aktivitas Real-Time") {
                        ForEach(viewModel.collabStatus.activity.prefix(12)) { act in
                            HStack(alignment: .top, spacing: 8) {
                                Text(act.formattedHeadline())
                                    .font(.caption)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(Self.timeFormatter.string(from: Date(timeIntervalSince1970: Double(act.timestampMs) / 1000.0)))
                                    .font(.caption2.monospaced())
                                    .foregroundColor(.secondary)
                            }
                        }
                    }
                }

                Section {
                    DisclosureGroup("Pengaturan Server Sync", isExpanded: $showServerConfig) {
                        TextField("Server URL", text: $serverUrl)
                            .keyboardType(.URL)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .disabled(viewModel.collabStatus.isActive)
                    }
                }
            }
            .navigationTitle("Kolaborasi Shift Live")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
            .onAppear {
                let cfg = viewModel.collabConfig
                userName = cfg.userName
                areaName = cfg.areaName.isEmpty ? "Barat" : cfg.areaName
                roomCode = cfg.roomCode
                serverUrl = cfg.serverUrl.isEmpty ? defaultCollabServerURL : cfg.serverUrl
                autoSyncLocal = cfg.autoSyncLocalOnJoin
            }
        }
    }
}

