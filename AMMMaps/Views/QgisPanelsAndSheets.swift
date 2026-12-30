import SwiftUI
import UIKit

// MARK: - 1. QGIS Digitized Feature Editor Sheet

struct DigitizedFeatureEditorSheet: View {
    let initialDraft: DigitizedFeatureDraft
    let isDark: Bool
    let onSave: (DigitizedFeatureDraft) -> Void
    let onCancel: () -> Void
    var onDelete: (() -> Void)? = nil

    @State private var draft: DigitizedFeatureDraft
    @Environment(\.dismiss) private var dismiss

    private let colorSwatches: [(String, String)] = [
        ("Amber", "#F59E0B"),
        ("Emerald", "#10B981"),
        ("Sky", "#38BDF8"),
        ("Merah", "#EF4444"),
        ("Ungu", "#8B5CF6"),
        ("Oranye", "#F97316"),
        ("Pink", "#EC4899"),
        ("Putih", "#F8FAFC")
    ]

    init(
        initialDraft: DigitizedFeatureDraft,
        isDark: Bool,
        onSave: @escaping (DigitizedFeatureDraft) -> Void,
        onCancel: @escaping () -> Void,
        onDelete: (() -> Void)? = nil
    ) {
        self.initialDraft = initialDraft
        self.isDark = isDark
        self.onSave = onSave
        self.onCancel = onCancel
        self.onDelete = onDelete
        _draft = State(initialValue: initialDraft)
    }

    private var previewFeature: DigitizedFeature {
        DigitizedFeature(
            mapId: "",
            layerName: draft.layerName,
            title: draft.title,
            description: draft.description,
            geometryType: draft.geometryType,
            coordinates: draft.coordinates,
            strokeColorHex: draft.strokeColorHex,
            fillColorHex: draft.fillColorHex,
            fillOpacity: draft.fillOpacity,
            lineWidth: draft.lineWidth
        )
    }

    var body: some View {
        NavigationStack {
            Form {
                identitySection
                geometryMetricsSection
                symbologySection
                miningAttributesSection
                notesSection
                if draft.existingId != nil, let onDelete {
                    Section {
                        Button(role: .destructive) {
                            onDelete()
                            dismiss()
                        } label: {
                            Label("Hapus Fitur Digitasi", systemImage: "trash")
                                .frame(maxWidth: .infinity, alignment: .center)
                        }
                    }
                }
            }
            .navigationTitle(draft.existingId == nil ? "Simpan Fitur Digitasi" : "Edit Fitur Digitasi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") {
                        onCancel()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Simpan") {
                        onSave(draft)
                        dismiss()
                    }
                    .fontWeight(.bold)
                }
            }
        }
    }

    private var identitySection: some View {
        Section("Identitas Fitur (QGIS)") {
            TextField("Nama Fitur (misal: Pit Utara Blok A)", text: $draft.title)
            TextField("Nama Layer (misal: Poligon Pit / Haul Road)", text: $draft.layerName)
            HStack {
                Text("Tipe Geometri")
                    .foregroundColor(.secondary)
                Spacer()
                Label(draft.geometryType.label, systemImage: draft.geometryType.systemImage)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(AMMTheme.accent(isDark: isDark))
            }
        }
    }

    private var geometryMetricsSection: some View {
        Section("Geometri & Pengukuran") {
            HStack {
                Text("Jumlah Vertex")
                Spacer()
                Text("\(draft.coordinates.count)")
                    .font(.subheadline.monospacedDigit().weight(.semibold))
            }
            HStack {
                Text("Ringkasan")
                Spacer()
                Text(previewFeature.metricsSummary())
                    .font(.caption.weight(.semibold))
                    .foregroundColor(AMMTheme.accent(isDark: isDark))
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private var symbologySection: some View {
        Section("Simbologi & Gaya Vektor") {
            VStack(alignment: .leading, spacing: 8) {
                Text("Warna Garis / Outline")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(.secondary)
                swatchRow(selectedHex: $draft.strokeColorHex, syncFill: true)
            }

            if draft.geometryType == .polygon {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Transparansi Isi (Fill)")
                            .font(.caption)
                        Spacer()
                        Text("\(Int(draft.fillOpacity * 100))%")
                            .font(.caption.monospacedDigit())
                    }
                    Slider(value: $draft.fillOpacity, in: 0.05...0.75, step: 0.05)
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Ketebalan Garis")
                        .font(.caption)
                    Spacer()
                    Text(String(format: "%.1f pt", draft.lineWidth))
                        .font(.caption.monospacedDigit())
                }
                Slider(value: $draft.lineWidth, in: 1.5...7.0, step: 0.5)
            }
        }
    }

    private func swatchRow(selectedHex: Binding<String>, syncFill: Bool) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(colorSwatches, id: \.1) { item in
                    let isSel = selectedHex.wrappedValue.caseInsensitiveCompare(item.1) == .orderedSame
                    Button {
                        selectedHex.wrappedValue = item.1
                        if syncFill { draft.fillColorHex = item.1 }
                    } label: {
                        Circle()
                            .fill(Color(hexString: item.1))
                            .frame(width: 28, height: 28)
                            .overlay(
                                Circle()
                                    .stroke(isSel ? Color.primary : Color.gray.opacity(0.4), lineWidth: isSel ? 3 : 1)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 2)
        }
    }

    private var miningAttributesSection: some View {
        Section("Atribut Tambang (Opsional)") {
            Picker("Grade Ore", selection: $draft.oreGrade) {
                Text("Tidak Diisi").tag("")
                ForEach(PlacemarkPresets.oreGrades, id: \.self) { g in
                    Text(g).tag(g)
                }
            }
            Picker("Selektivitas", selection: $draft.miningMethod) {
                Text("Tidak Diisi").tag("")
                ForEach(PlacemarkPresets.miningMethods, id: \.self) { m in
                    Text(m).tag(m)
                }
            }
            TextField("Nilai Assay (misal: Ni 1.85%)", text: $draft.assayValue)
        }
    }

    private var notesSection: some View {
        Section("Keterangan / Catatan Lapangan") {
            TextEditor(text: $draft.description)
                .frame(minHeight: 72)
        }
    }
}

// MARK: - 2. QGIS Digitized Feature Detail Sheet

struct DigitizedFeatureDetailSheet: View {
    let feature: DigitizedFeature
    let utmZone: IndonesiaUtmZone
    let isDark: Bool
    let onFocus: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    headerCard
                    metricsCard
                    if !feature.oreGrade.isEmpty || !feature.miningMethod.isEmpty || !feature.assayValue.isEmpty {
                        miningCard
                    }
                    if !feature.description.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Keterangan")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.secondary)
                            Text(feature.description)
                                .font(.subheadline)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AMMTheme.surfaceVariant(isDark: isDark))
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                    }
                    actionButtons
                }
                .padding(16)
            }
            .navigationTitle("Detail Fitur Digitasi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }

    private var headerCard: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color(hexString: feature.strokeColorHex).opacity(0.2))
                    .frame(width: 44, height: 44)
                Image(systemName: feature.geometryType.systemImage)
                    .font(.title3.weight(.bold))
                    .foregroundColor(Color(hexString: feature.strokeColorHex))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(feature.title)
                    .font(.headline.weight(.bold))
                Text("\(feature.layerName) • \(feature.geometryType.label)")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
    }

    private var metricsCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(feature.metricsSummary(), systemImage: "ruler")
                .font(.subheadline.weight(.semibold))
                .foregroundColor(AMMTheme.accent(isDark: isDark))
            if let first = feature.primaryGeoPoint {
                Text("Koordinat Awal: \(GeoMath.formatCoordinate(first, format: .utm, utmZonePref: utmZone))")
                    .font(.caption.monospaced())
                    .foregroundColor(.secondary)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(AMMTheme.surfaceVariant(isDark: isDark))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var miningCard: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Atribut Tambang")
                .font(.caption.weight(.semibold))
                .foregroundColor(.secondary)
            HStack(spacing: 10) {
                if !feature.oreGrade.isEmpty {
                    pillTag("Grade: \(feature.oreGrade)", color: Color(hex: 0x16A34A))
                }
                if !feature.miningMethod.isEmpty {
                    pillTag(feature.miningMethod, color: Color(hex: 0x0284C7))
                }
                if !feature.assayValue.isEmpty {
                    pillTag("Assay: \(feature.assayValue)", color: Color(hex: 0xD97706))
                }
            }
        }
    }

    private func pillTag(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.18))
            .foregroundColor(color)
            .clipShape(Capsule())
    }

    private var actionButtons: some View {
        HStack(spacing: 10) {
            Button {
                onFocus()
                dismiss()
            } label: {
                Label("Zoom", systemImage: "location.viewfinder")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.borderedProminent)
            .tint(AMMTheme.fabPrimary(isDark: isDark))

            Button {
                dismiss()
                onEdit()
            } label: {
                Label("Edit", systemImage: "pencil")
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
            }
            .buttonStyle(.bordered)

            Button(role: .destructive) {
                onDelete()
                dismiss()
            } label: {
                Image(systemName: "trash")
                    .padding(.vertical, 10)
                    .padding(.horizontal, 12)
            }
            .buttonStyle(.bordered)
        }
    }
}

// MARK: - 3. QGIS Attribute Table Inspector (Embeddable in iPad Drawer or Sheet)

struct QgisAttributeRow: Identifiable {
    let id: String
    let name: String
    let geomLabel: String
    let summary: String
    let attributes: [String: String]
    let targetGeo: GeoPoint?
    let digitizedFeature: DigitizedFeature?
    let placemark: UserPlacemark?
}

struct QgisAttributeTableView: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    var onRowZoom: (() -> Void)? = nil

    @State private var selectedSourceId: String = "DIGITIZED"
    @State private var searchText: String = ""

    private var rows: [QgisAttributeRow] {
        let base: [QgisAttributeRow]
        if selectedSourceId == "DIGITIZED" {
            base = viewModel.digitizedFeatures.map { f in
                var attrs = f.attributes
                if !f.oreGrade.isEmpty { attrs["Grade"] = f.oreGrade }
                if !f.miningMethod.isEmpty { attrs["Metode"] = f.miningMethod }
                if !f.assayValue.isEmpty { attrs["Assay"] = f.assayValue }
                return QgisAttributeRow(
                    id: f.id,
                    name: f.title,
                    geomLabel: f.geometryType.rawValue,
                    summary: f.metricsSummary(),
                    attributes: attrs,
                    targetGeo: f.primaryGeoPoint,
                    digitizedFeature: f,
                    placemark: nil
                )
            }
        } else if selectedSourceId == "PLACEMARKS" {
            base = viewModel.placemarks.map { pm in
                var attrs = pm.attributes
                if !pm.oreGrade.isEmpty { attrs["Grade"] = pm.oreGrade }
                if !pm.miningMethod.isEmpty { attrs["Metode"] = pm.miningMethod }
                if !pm.assayValue.isEmpty { attrs["Assay"] = pm.assayValue }
                return QgisAttributeRow(
                    id: pm.id,
                    name: pm.title,
                    geomLabel: "POINT",
                    summary: pm.miningSummary().isEmpty ? pm.category : pm.miningSummary(),
                    attributes: attrs,
                    targetGeo: GeoPoint(latitude: pm.latitude, longitude: pm.longitude, altitude: pm.altitude),
                    digitizedFeature: nil,
                    placemark: pm
                )
            }
        } else if let layer = viewModel.kmlLayers.first(where: { $0.id == selectedSourceId }),
                  let feats = layer.document?.features {
            base = feats.prefix(250).map { f in
                let gLabel: String
                switch f.geometries.first {
                case .polygon: gLabel = "POLYGON"
                case .lineString: gLabel = "LINE"
                case .point: gLabel = "POINT"
                case .none: gLabel = "ATTR"
                }
                return QgisAttributeRow(
                    id: f.id,
                    name: f.name.isEmpty ? "Fitur" : f.name,
                    geomLabel: gLabel,
                    summary: f.description.isEmpty ? f.folderPath : f.description,
                    attributes: f.attributes,
                    targetGeo: f.primaryGeoPoint(),
                    digitizedFeature: nil,
                    placemark: nil
                )
            }
        } else {
            base = []
        }

        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return base }
        return base.filter { row in
            row.name.lowercased().contains(q)
            || row.summary.lowercased().contains(q)
            || row.attributes.values.contains(where: { $0.lowercased().contains(q) })
        }
    }

    var body: some View {
        VStack(spacing: 8) {
            sourcePickerBar
            searchBar
            if rows.isEmpty {
                emptyTableView
            } else {
                ScrollView {
                    LazyVStack(spacing: 6) {
                        ForEach(rows) { row in
                            attributeRowCard(row)
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private var sourcePickerBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                sourceChip(id: "DIGITIZED", title: "Digitasi (\(viewModel.digitizedFeatures.count))")
                sourceChip(id: "PLACEMARKS", title: "Titik (\(viewModel.placemarks.count))")
                ForEach(viewModel.kmlLayers) { layer in
                    sourceChip(id: layer.id, title: "\(layer.format.rawValue): \(layer.name)")
                }
            }
        }
    }

    private func sourceChip(id: String, title: String) -> some View {
        let active = selectedSourceId == id
        return Button {
            selectedSourceId = id
        } label: {
            Text(title)
                .font(.caption2.weight(.bold))
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(active ? AMMTheme.fabPrimary(isDark: isDark) : AMMTheme.surfaceVariant(isDark: isDark))
                .foregroundColor(active ? .white : AMMTheme.onSurface(isDark: isDark))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundColor(.secondary)
            TextField("Filter atribut / nama fitur...", text: $searchText)
                .font(.caption)
            if !searchText.isEmpty {
                Button { searchText = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(AMMTheme.surfaceVariant(isDark: isDark))
        .clipShape(RoundedRectangle(cornerRadius: 9))
    }

    private var emptyTableView: some View {
        VStack(spacing: 6) {
            Image(systemName: "tablecells")
                .font(.title2)
                .foregroundColor(.secondary)
            Text("Belum ada baris atribut pada layer ini.")
                .font(.caption)
                .foregroundColor(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
    }

    private func attributeRowCard(_ row: QgisAttributeRow) -> some View {
        Button {
            if let g = row.targetGeo {
                viewModel.focusOnGeoPoint(g, zoom: viewModel.activeMap?.isOsmMap == true ? 17.0 : 4.2)
            }
            if let df = row.digitizedFeature {
                viewModel.selectedDigitizedFeature = df
            } else if let pm = row.placemark {
                viewModel.selectedPlacemark = pm
            }
            onRowZoom?()
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(row.name)
                        .font(.caption.weight(.bold))
                        .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                        .lineLimit(1)
                    Spacer()
                    Text(row.geomLabel)
                        .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(AMMTheme.accent(isDark: isDark).opacity(0.18))
                        .foregroundColor(AMMTheme.accent(isDark: isDark))
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                if !row.summary.isEmpty {
                    Text(row.summary)
                        .font(.caption2)
                        .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                        .lineLimit(2)
                }
                if !row.attributes.isEmpty {
                    let topPairs = row.attributes.sorted { $0.key < $1.key }.prefix(4)
                    HStack(spacing: 6) {
                        ForEach(Array(topPairs), id: \.key) { kv in
                            Text("\(kv.key): \(kv.value)")
                                .font(.system(size: 9.5, design: .monospaced))
                                .lineLimit(1)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 2)
                                .background(AMMTheme.surfaceVariant(isDark: isDark))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
            }
            .padding(9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(AMMTheme.surface(isDark: isDark))
            .overlay(
                RoundedRectangle(cornerRadius: 10)
                    .stroke(AMMTheme.outline(isDark: isDark).opacity(0.45), lineWidth: 1)
            )
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 4. Apple Continuity Handoff Sheet

struct ContinuityHandoffSheet: View {
    @ObservedObject var viewModel: MapViewModel
    @ObservedObject var handoffManager = HandoffManager.shared
    let isDark: Bool
    let onImportSessionTap: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    statusCard
                    howItWorksCard
                    sessionActionsCard
                }
                .padding(18)
            }
            .navigationTitle("Continuity Handoff (iPhone ↔ iPad)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }

    private var statusCard: some View {
        HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(handoffManager.isBroadcasting ? Color(hex: 0x10B981).opacity(0.2) : Color.gray.opacity(0.2))
                    .frame(width: 48, height: 48)
                Image(systemName: "ipad.and.iphone")
                    .font(.title2.weight(.semibold))
                    .foregroundColor(handoffManager.isBroadcasting ? Color(hex: 0x10B981) : .secondary)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(handoffManager.isBroadcasting ? "Apple Handoff Aktif & Menyiarkan" : "Siap Menerima Sesi Handoff")
                    .font(.subheadline.weight(.bold))
                Text(handoffManager.isBroadcasting
                     ? "Sesi '\(handoffManager.lastBroadcastTitle)' siap dilanjutkan di iPad / iPhone Anda."
                     : "Buka peta untuk menyiarkan progres secara otomatis.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(AMMTheme.surfaceVariant(isDark: isDark))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var howItWorksCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Cara Lanjut Progres Tanpa Ulang dari Awal")
                .font(.caption.weight(.bold))
                .foregroundColor(AMMTheme.accent(isDark: isDark))
            bulletRow("1", "Pastikan iPhone & iPad masuk dengan Apple ID yang sama, Bluetooth + Wi-Fi aktif, dan Handoff nyala di Pengaturan > Umum > AirPlay & Continuity.")
            bulletRow("2", "Buka peta atau digitasi di iPhone. Ikon AMM Maps otomatis muncul di Dock / App Switcher iPad Anda.")
            bulletRow("3", "Ketuk ikon Handoff di iPad — koordinat, zoom, titik survei, digitasi, dan Stakeout langsung tersambung otomatis.")
            bulletRow("4", "Jika Apple ID berbeda, gunakan tombol Kirim Paket Sesi (.ammproj) via AirDrop di bawah.")
        }
        .padding(14)
        .background(AMMTheme.surface(isDark: isDark))
        .overlay(
            RoundedRectangle(cornerRadius: 14)
                .stroke(AMMTheme.outline(isDark: isDark).opacity(0.45), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private func bulletRow(_ num: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(num)
                .font(.caption2.weight(.bold))
                .foregroundColor(.white)
                .frame(width: 18, height: 18)
                .background(AMMTheme.fabPrimary(isDark: isDark))
                .clipShape(Circle())
            Text(text)
                .font(.caption)
                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
        }
    }

    private var sessionActionsCard: some View {
        VStack(spacing: 10) {
            if viewModel.activeMap != nil {
                Button {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        viewModel.exportHandoffSessionPackage(destination: .airDrop)
                    }
                } label: {
                    Label("Kirim Sesi ke iPad/iPhone via AirDrop (.ammproj)", systemImage: "airplayaudio")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.borderedProminent)
                .tint(AMMTheme.fabPrimary(isDark: isDark))

                Button {
                    dismiss()
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        viewModel.exportHandoffSessionPackage(destination: .saveToDevice)
                    }
                } label: {
                    Label("Simpan Paket Sesi ke Files (.ammproj)", systemImage: "folder.badge.plus")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 11)
                }
                .buttonStyle(.bordered)
            }

            Button {
                dismiss()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    onImportSessionTap()
                }
            } label: {
                Label("Buka / Impor Paket Sesi (.ammproj)", systemImage: "tray.and.arrow.down.fill")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
            }
            .buttonStyle(.bordered)
        }
    }
}

// MARK: - 5. Pro Multi-Format Export Sheet (KMZ, KML, GeoJSON QGIS, CSV UTM)

enum ProExportFormat: String, CaseIterable {
    case kmz = "KMZ"
    case dxf = "DXF"
    case shapefile = "SHP.ZIP"
    case geoJson = "GeoJSON"
    case csv = "CSV UTM"
    case kml = "KML"
    case ammPack = "AMMPACK"

    var fileExtensionHint: String {
        switch self {
        case .kmz: return "kmz"
        case .dxf: return "dxf (UTM)"
        case .shapefile: return "zip (SHP+DBF+PRJ)"
        case .geoJson: return "geojson"
        case .csv: return "csv"
        case .kml: return "kml"
        case .ammPack: return "ammpack"
        }
    }
}

struct ProExportOptionsSheet: View {
    let pointCount: Int
    let digitizedCount: Int
    let isDark: Bool
    let onExport: (ProExportFormat, ExportDestination) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedFormat: ProExportFormat = .kmz

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("\(pointCount) titik survei & \(digitizedCount) fitur digitasi siap diekspor ke QGIS, AutoCAD, Surpac, Vulcan, Avenza, atau Excel.")
                    .font(.footnote)
                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(ProExportFormat.allCases, id: \.self) { fmt in
                            Button {
                                selectedFormat = fmt
                            } label: {
                                Text(fmt.rawValue)
                                    .font(.caption.weight(.bold))
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 7)
                                    .background(selectedFormat == fmt ? AMMTheme.fabPrimary(isDark: isDark) : AMMTheme.surfaceVariant(isDark: isDark))
                                    .foregroundColor(selectedFormat == fmt ? .white : AMMTheme.onSurface(isDark: isDark))
                                    .clipShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }

                VStack(spacing: 10) {
                    destRow(icon: "folder.fill.badge.plus", title: "Simpan ke Perangkat (Files)", subtitle: "Simpan file .\(selectedFormat.fileExtensionHint) ke iPad / iCloud Drive", highlight: true, dest: .saveToDevice)
                    destRow(icon: "airplayaudio", title: "Bagikan melalui AirDrop", subtitle: "Kirim cepat ke Mac, iPad, atau iPhone terdekat", highlight: false, dest: .airDrop)
                    destRow(icon: "paperplane.fill", title: "Bagikan melalui WhatsApp", subtitle: "Kirim langsung ke chat atau grup tim lapangan", highlight: false, dest: .whatsApp)
                    destRow(icon: "square.and.arrow.up", title: "Bagikan ke Platform Lainnya", subtitle: "QGIS, AutoCAD, Avenza Maps, Email, Drive", highlight: false, dest: .otherPlatforms)
                }
                Spacer(minLength: 0)
            }
            .padding(18)
            .navigationTitle("Ekspor Data GIS Pro")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }

    private func destRow(icon: String, title: String, subtitle: String, highlight: Bool, dest: ExportDestination) -> some View {
        Button {
            dismiss()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                onExport(selectedFormat, dest)
            }
        } label: {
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
                RoundedRectangle(cornerRadius: 12)
                    .fill(AMMTheme.surface(isDark: isDark))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(AMMTheme.outline(isDark: isDark).opacity(0.5), lineWidth: 1))
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 6. QGIS Raster Terrain Analysis Sheet (Hillshade & Marching Squares Contours from GeoTIFF)

struct GeoTiffTerrainAnalysisSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var azimuth: Double = 315.0
    @State private var altitude: Double = 45.0
    @State private var zFactor: Double = 1.5
    @State private var contourInterval: Double = 5.0

    private let contourPresets: [Double] = [1.0, 2.0, 5.0, 10.0, 25.0, 50.0]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    hillshadeCard
                    contourCard
                }
                .padding(18)
            }
            .navigationTitle("Analisis Terrain GeoTIFF (QGIS)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }

    private var hillshadeCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label("Hillshade (Shaded Relief)", systemImage: "sun.haze.fill")
                    .font(.subheadline.weight(.bold))
                Spacer()
                if viewModel.activeHillshadeImage != nil {
                    Toggle("Aktif", isOn: $viewModel.showHillshade)
                        .labelsHidden()
                        .tint(AMMTheme.fabPrimary(isDark: isDark))
                }
            }

            Text("Menghitung bayangan lereng topografi dari GeoTIFF DEM menggunakan algoritma Horn 3×3 dan menampilkannya langsung di atas peta.")
                .font(.caption)
                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))

            VStack(spacing: 8) {
                HStack {
                    Text("Azimuth Matahari: \(Int(azimuth))°")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text("315° = Barat Laut")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
                Slider(value: $azimuth, in: 0...360, step: 5)

                HStack {
                    Text("Ketinggian Matahari (Altitude): \(Int(altitude))°")
                        .font(.caption.weight(.semibold))
                    Spacer()
                }
                Slider(value: $altitude, in: 10...85, step: 5)

                HStack {
                    Text("Z-Factor (Penekanan Relief): \(String(format: "%.1fx", zFactor))")
                        .font(.caption.weight(.semibold))
                    Spacer()
                }
                Slider(value: $zFactor, in: 0.5...5.0, step: 0.5)

                if viewModel.activeHillshadeImage != nil {
                    HStack {
                        Text("Opasitas Overlay: \(Int(viewModel.hillshadeOpacity * 100))%")
                            .font(.caption.weight(.semibold))
                        Spacer()
                    }
                    Slider(value: $viewModel.hillshadeOpacity, in: 0.15...0.95)
                }
            }

            HStack(spacing: 10) {
                Button {
                    dismiss()
                    viewModel.generateGeoTiffHillshade(azimuth: azimuth, altitude: altitude, zFactor: zFactor)
                } label: {
                    Label("Buat Hillshade", systemImage: "sparkles")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 10)
                }
                .buttonStyle(.borderedProminent)
                .tint(AMMTheme.fabPrimary(isDark: isDark))

                if viewModel.activeHillshadeImage != nil {
                    Button(role: .destructive) {
                        viewModel.clearHillshade()
                    } label: {
                        Text("Hapus")
                            .font(.subheadline.weight(.semibold))
                            .padding(.vertical, 10)
                            .padding(.horizontal, 14)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(14)
        .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }

    private var contourCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("Ekstraksi Garis Kontur (Marching Squares)", systemImage: "lines.measurement.horizontal")
                .font(.subheadline.weight(.bold))

            Text("Menghasilkan layer vektor garis kontur elevasi otomatis dari GeoTIFF lengkap dengan Kontur Indeks (setiap kelipatan 5 interval) & label elevasi.")
                .font(.caption)
                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(contourPresets, id: \.self) { val in
                        Button {
                            contourInterval = val
                        } label: {
                            Text("\(Int(val)) m")
                                .font(.caption.weight(.bold))
                                .padding(.horizontal, 12)
                                .padding(.vertical, 7)
                                .background(contourInterval == val ? Color(hex: 0xB45309) : AMMTheme.surface(isDark: isDark))
                                .foregroundColor(contourInterval == val ? .white : AMMTheme.onSurface(isDark: isDark))
                                .clipShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                dismiss()
                viewModel.generateGeoTiffContours(intervalMeters: contourInterval)
            } label: {
                Label("Buat Layer Kontur Interval \(Int(contourInterval))m", systemImage: "plus.circle.fill")
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 11)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(hex: 0xB45309))
        }
        .padding(14)
        .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.65))
        .clipShape(RoundedRectangle(cornerRadius: 14))
    }
}

// MARK: - 7. QGIS Project (.qgs / .qgz) Interactive Layer Relinker Pop-up

struct QgisProjectRelinkerSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let session: QgisProjectSession
    let isDark: Bool

    @State private var pickingLayerId: String? = nil

    private var activeSession: QgisProjectSession {
        viewModel.activeQgisProjectSession ?? session
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                projectHeaderBanner

                List {
                    Section {
                        ForEach(activeSession.localFileLayers) { layer in
                            layerRelinkRow(layer)
                        }
                    } header: {
                        Text("File Asli yang Dibutuhkan (\(activeSession.linkedCount)/\(activeSession.localFileLayers.count) Terhubung)")
                    } footer: {
                        Text("Karena iPad menyimpan file di sandbox terpisah dari komputer/QGIS desktop, ketuk tombol 'Pilih File' pada tiap layer agar AMM Maps memuat file aslinya.")
                    }

                    let onlineLayers = activeSession.layers.filter(\.isOnlineBasemap)
                    if !onlineLayers.isEmpty {
                        Section("Basemap Online di Proyek (Otomatis via OSM)") {
                            ForEach(onlineLayers) { l in
                                HStack {
                                    Image(systemName: "globe.asia.australia.fill")
                                        .foregroundColor(Color(hex: 0x0284C7))
                                    VStack(alignment: .leading) {
                                        Text(l.name).font(.subheadline.weight(.semibold))
                                        Text("Provider: \(l.provider.uppercased())").font(.caption2).foregroundColor(.secondary)
                                    }
                                    Spacer()
                                    Text("Siap")
                                        .font(.caption2.weight(.bold))
                                        .foregroundColor(Color(hex: 0x10B981))
                                }
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)

                bottomActionBar
            }
            .navigationTitle("Proyek QGIS: \(activeSession.projectTitle)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") {
                        viewModel.activeQgisProjectSession = nil
                    }
                }
            }
            .sheet(isPresented: Binding(
                get: { pickingLayerId != nil },
                set: { if !$0 { pickingLayerId = nil } }
            )) {
                DocumentFilePicker(mode: .anyGisFile) { url in
                    if let lid = pickingLayerId {
                        viewModel.linkQgisProjectLayer(layerId: lid, fileURL: url)
                    }
                    pickingLayerId = nil
                }
            }
        }
    }

    private var projectHeaderBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.badge.gearshape")
                .font(.title2.weight(.bold))
                .foregroundColor(Color(hex: 0x15803D))
                .frame(width: 44, height: 44)
                .background(Color(hex: 0x15803D).opacity(0.14))
                .clipShape(RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 2) {
                Text(activeSession.projectTitle)
                    .font(.headline.weight(.bold))
                Text(activeSession.projectEpsg.map { "CRS Proyek: EPSG:\($0) • \(activeSession.layers.count) layer ditemukan" }
                     ?? "\(activeSession.layers.count) layer ditemukan di file proyek QGIS")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.55))
    }

    private func layerRelinkRow(_ layer: QgisProjectLayerSpec) -> some View {
        let isLinked = (layer.linkedFileURL != nil)
        return HStack(spacing: 10) {
            Text(layer.detectedFormat.rawValue)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundColor(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color(hex: layer.detectedFormat.badgeColorHex))
                .clipShape(RoundedRectangle(cornerRadius: 5))

            VStack(alignment: .leading, spacing: 2) {
                Text(layer.name)
                    .font(.subheadline.weight(.bold))
                Text("File dibutuhkan: \(layer.expectedFileName)")
                    .font(.caption2)
                    .foregroundColor(.secondary)
                    .lineLimit(1)
                if let linked = layer.linkedFileURL {
                    Text("✓ Terhubung: \(linked.lastPathComponent)")
                        .font(.caption2.weight(.semibold))
                        .foregroundColor(Color(hex: 0x10B981))
                        .lineLimit(1)
                }
            }

            Spacer()

            Button {
                pickingLayerId = layer.id
            } label: {
                Text(isLinked ? "Ganti" : "Pilih File")
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(isLinked ? AMMTheme.surfaceVariant(isDark: isDark) : AMMTheme.fabPrimary(isDark: isDark))
                    .foregroundColor(isLinked ? AMMTheme.onSurface(isDark: isDark) : .white)
                    .clipShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.vertical, 4)
    }

    private var bottomActionBar: some View {
        HStack(spacing: 10) {
            if let nextMissing = activeSession.localFileLayers.first(where: { $0.linkedFileURL == nil }) {
                Button {
                    pickingLayerId = nextMissing.id
                } label: {
                    Label("Pilih '\(nextMissing.expectedFileName)'", systemImage: "doc.badge.plus")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                }
                .buttonStyle(.bordered)
            }

            Button {
                viewModel.commitQgisProjectSession()
            } label: {
                Label("Muat Proyek (\(activeSession.linkedCount) Layer)", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.bold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
            }
            .buttonStyle(.borderedProminent)
            .tint(AMMTheme.fabPrimary(isDark: isDark))
            .disabled(activeSession.linkedCount == 0)
        }
        .padding(14)
        .background(AMMTheme.surface(isDark: isDark))
    }
}

// MARK: - 8. Surpac DTM Companion .str Pairing Sheet

struct SurpacCompanionStrSheet: View {
    let pending: PendingSurpacDtmCompanion
    let isDark: Bool
    let onPickedStr: (URL) -> Void
    let onCancel: () -> Void

    @State private var showPicker = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image(systemName: "cube.transparent.fill")
                    .font(.system(size: 44))
                    .foregroundColor(Color(hex: 0x0E7490))
                    .padding(.top, 12)

                Text("Pilih File Pasangan Surpac (.str)")
                    .font(.headline.weight(.bold))

                Text("File wireframe Surpac '\(pending.displayName).dtm' menyimpan indeks segitiga 3D, sedangkan koordinat titik (X, Y, Z) tersimpan di file pasangan '\(pending.suggestedStrName)'.\n\nKetuk tombol di bawah untuk memilih file .str pasangannya.")
                    .font(.subheadline)
                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 12)

                Button {
                    showPicker = true
                } label: {
                    Label("Pilih File '\(pending.suggestedStrName)'", systemImage: "folder.badge.plus")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: 0x0E7490))
                .padding(.horizontal, 18)

                Spacer()
            }
            .navigationTitle("Pasangan Surpac DTM + STR")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { onCancel() }
                }
            }
            .sheet(isPresented: $showPicker) {
                DocumentFilePicker(mode: .anyGisFile) { url in
                    onPickedStr(url)
                }
            }
        }
    }
}

