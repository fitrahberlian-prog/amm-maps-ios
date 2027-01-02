import SwiftUI
import UIKit

// MARK: - 1. Placemark Editor Sheet (Grade, Selektivitas, Assay, Camera/Gallery, 42 Avenza Symbols)

struct PlacemarkEditorSheet: View {
    let initialDraft: PlacemarkDraft
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool

    @Environment(\.dismiss) private var dismiss

    @State private var draft: PlacemarkDraft
    @State private var coordInputMode: CoordFormat = .utm
    @State private var eastingText: String = ""
    @State private var northingText: String = ""
    @State private var latText: String = ""
    @State private var lonText: String = ""
    @State private var elevationText: String = ""
    @State private var editZone: IndonesiaUtmZone

    @State private var showSymbolPicker = false
    @State private var showCamera = false
    @State private var showGallery = false
    @State private var showZoomPhoto = false
    @State private var coordError: String? = nil
    @State private var fieldTemplate: FieldFormTemplate = .gradeControl

    private let quickSymbolIds = [
        "red_pin", "blue_pin", "green_pin", "yellow_pin", "orange_pin",
        "purple_pin", "Alert", "Parking", "Information", "Water"
    ]

    init(initialDraft: PlacemarkDraft, viewModel: MapViewModel, isDark: Bool) {
        self.initialDraft = initialDraft
        self.viewModel = viewModel
        self.isDark = isDark
        _draft = State(initialValue: initialDraft)
        _fieldTemplate = State(initialValue: FieldFormTemplate.fromId(initialDraft.attributes["_template"]))
        let z = viewModel.effectiveUtmZone(for: GeoPoint(latitude: initialDraft.latitude, longitude: initialDraft.longitude))
        _editZone = State(initialValue: z.zone != nil ? z : IndonesiaUtmCatalog.byId("51S"))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // v5.0 Departmental Field Form Template Selector
                    fieldGroup("Template Form Departemen") {
                        Picker("Template", selection: $fieldTemplate) {
                            ForEach(FieldFormTemplate.allCases) { tpl in
                                Text(tpl.shortLabel).tag(tpl)
                            }
                        }
                        .pickerStyle(.segmented)
                        .onChange(of: fieldTemplate) { newTpl in
                            draft.attributes["_template"] = newTpl.rawValue
                            if draft.existingId == nil {
                                draft.symbolId = newTpl.defaultSymbolId
                                draft.colorHex = AvenzaSymbolCatalog.byId(newTpl.defaultSymbolId).fallbackColorHex
                            }
                        }
                    }

                    // Title
                    fieldGroup("Nama Titik") {
                        TextField("Contoh: TP-01 / Patok Blok A", text: $draft.title)
                            .textFieldStyle(.roundedBorder)
                    }

                    // Avenza Symbol Picker
                    fieldGroup("Simbol Avenza") {
                        HStack(spacing: 10) {
                            AvenzaSymbolImageView(symbolId: draft.symbolId, size: 36)
                                .padding(6)
                                .background(AMMTheme.surfaceVariant(isDark: isDark))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(AvenzaSymbolCatalog.byId(draft.symbolId).displayName)
                                    .font(.subheadline.weight(.semibold))
                                Text(AvenzaSymbolCatalog.byId(draft.symbolId).group.title)
                                    .font(.caption2)
                                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                            }
                            Spacer()
                            Button("42 Simbol...") {
                                showSymbolPicker = true
                            }
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(AMMTheme.fabPrimary(isDark: isDark))
                            .foregroundColor(.white)
                            .clipShape(Capsule())
                        }

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(quickSymbolIds, id: \.self) { sid in
                                    Button {
                                        draft.symbolId = sid
                                        draft.colorHex = AvenzaSymbolCatalog.byId(sid).fallbackColorHex
                                    } label: {
                                        AvenzaSymbolImageView(symbolId: sid, size: 28)
                                            .padding(6)
                                            .background(
                                                RoundedRectangle(cornerRadius: 8)
                                                    .fill(draft.symbolId == sid ? AMMTheme.accent(isDark: isDark).opacity(0.22) : AMMTheme.surfaceVariant(isDark: isDark))
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 8)
                                                    .stroke(draft.symbolId == sid ? AMMTheme.accent(isDark: isDark) : Color.clear, lineWidth: 1.6)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }

                    // Dynamic Departmental Template Fields
                    switch fieldTemplate {
                    case .gradeControl:
                        fieldGroup("Grade Ore") {
                            chipRow(options: PlacemarkPresets.oreGrades, selected: draft.oreGrade) { chosen in
                                draft.oreGrade = (draft.oreGrade == chosen) ? "" : chosen
                            }
                        }
                        fieldGroup("Selektivitas") {
                            chipRow(options: PlacemarkPresets.miningMethods, selected: draft.miningMethod) { chosen in
                                draft.miningMethod = (draft.miningMethod == chosen) ? "" : chosen
                            }
                        }
                        fieldGroup("Nilai Assay") {
                            TextField("Contoh: 1.85% Ni / 0.14% Co", text: $draft.assayValue)
                                .textFieldStyle(.roundedBorder)
                        }
                    case .geoteknik:
                        fieldGroup("Struktur Lereng (Dip & Dip Direction)") {
                            HStack(spacing: 8) {
                                TextField("Dip (°)", text: attrBinding("Dip")).textFieldStyle(.roundedBorder)
                                TextField("Dip Dir (°)", text: attrBinding("Dip_Dir")).textFieldStyle(.roundedBorder)
                            }
                        }
                        fieldGroup("Litologi") {
                            chipRow(options: FieldTemplateCatalog.rockTypes, selected: draft.attributes["Litologi"] ?? "") { v in
                                draft.attributes["Litologi"] = v
                            }
                        }
                        fieldGroup("Kondisi Air Lereng") {
                            chipRow(options: FieldTemplateCatalog.waterConditions, selected: draft.attributes["Kondisi_Air"] ?? "") { v in
                                draft.attributes["Kondisi_Air"] = v
                            }
                        }
                    case .safetyHse:
                        fieldGroup("Tingkat Risiko Bahaya") {
                            chipRow(options: FieldTemplateCatalog.riskLevels, selected: draft.attributes["Risiko"] ?? "Sedang") { v in
                                draft.attributes["Risiko"] = v
                            }
                        }
                        fieldGroup("Kategori Bahaya") {
                            chipRow(options: FieldTemplateCatalog.hazardCategories, selected: draft.attributes["Kategori_Bahaya"] ?? "") { v in
                                draft.attributes["Kategori_Bahaya"] = v
                            }
                        }
                        fieldGroup("PIC / Penanggung Jawab") {
                            TextField("Nama PIC Safety/Pengawas", text: attrBinding("PIC"))
                                .textFieldStyle(.roundedBorder)
                        }
                    case .pitSurvey:
                        fieldGroup("Jenis Titik Survey") {
                            chipRow(options: FieldTemplateCatalog.surveyPointTypes, selected: draft.attributes["Tipe_Survey"] ?? "") { v in
                                draft.attributes["Tipe_Survey"] = v
                            }
                        }
                        fieldGroup("Kode Patok / Target Bench RL") {
                            TextField("Contoh: BM-12 / RL 145", text: attrBinding("Bench_RL"))
                                .textFieldStyle(.roundedBorder)
                        }
                    }

                    // Auto-Watermark Survey Photo Toggle
                    Toggle(isOn: Binding(
                        get: { viewModel.autoWatermarkEnabled },
                        set: { viewModel.setAutoWatermarkEnabled($0) }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Auto-Watermark Foto Survey AMM")
                                .font(.caption.weight(.bold))
                            Text("Stempel UTM, RL, Kompas, Grade & Waktu otomatis di foto")
                                .font(.caption2)
                                .foregroundColor(.secondary)
                        }
                    }
                    .padding(10)
                    .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.55))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                    // Category
                    fieldGroup("Kategori") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 6) {
                                ForEach(PlacemarkPresets.categories, id: \.self) { cat in
                                    selectableChip(title: cat, isSelected: draft.category == cat) {
                                        draft.category = cat
                                    }
                                }
                            }
                        }
                    }

                    // Description
                    fieldGroup("Keterangan / Deskripsi") {
                        TextEditor(text: $draft.description)
                            .frame(minHeight: 74)
                            .padding(6)
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(AMMTheme.outline(isDark: isDark), lineWidth: 1)
                            )
                    }

                    // Direct Camera & Photo Gallery
                    fieldGroup("Foto Lapangan") {
                        HStack(spacing: 10) {
                            Button {
                                showCamera = true
                            } label: {
                                Label("Kamera Langsung", systemImage: "camera.fill")
                                    .font(.caption.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(AMMTheme.fabPrimary(isDark: isDark))
                                    .foregroundColor(.white)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }

                            Button {
                                showGallery = true
                            } label: {
                                Label("Galeri", systemImage: "photo.on.rectangle")
                                    .font(.caption.weight(.bold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(AMMTheme.surfaceVariant(isDark: isDark))
                                    .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                            }
                        }

                        if let path = draft.photoPath, let img = UIImage(contentsOfFile: path) {
                            ZStack(alignment: .topTrailing) {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(height: 160)
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .onTapGesture { showZoomPhoto = true }

                                Button {
                                    draft.photoPath = nil
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.title2)
                                        .foregroundColor(.white)
                                        .shadow(radius: 4)
                                }
                                .padding(8)
                            }
                            .fullScreenCover(isPresented: $showZoomPhoto) {
                                FullscreenPhotoZoomSheet(image: img, title: draft.title.isEmpty ? "Foto Lapangan" : draft.title)
                            }
                        }
                    }

                    // Coordinates + Elevation
                    fieldGroup("Koordinat & Elevasi (Zona \(editZone.shortCode))") {
                        HStack {
                            Picker("", selection: $coordInputMode) {
                                Text("UTM").tag(CoordFormat.utm)
                                Text("DD").tag(CoordFormat.decimal)
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 140)

                            Spacer()

                            if let gps = viewModel.gpsState.geoPoint {
                                Button {
                                    applyGeoToFields(gps)
                                    if let alt = viewModel.gpsState.altitudeMeters {
                                        elevationText = String(format: "%.1f", alt)
                                    }
                                } label: {
                                    Label("Isi GPS", systemImage: "location.fill")
                                        .font(.caption.weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 5)
                                        .background(Color(hex: 0x2563EB).opacity(0.16))
                                        .foregroundColor(Color(hex: 0x3B82F6))
                                        .clipShape(Capsule())
                                }
                            }
                        }

                        if coordInputMode == .utm {
                            HStack(spacing: 8) {
                                TextField("Easting (X)", text: $eastingText)
                                    .keyboardType(.decimalPad)
                                    .textFieldStyle(.roundedBorder)
                                TextField("Northing (Y)", text: $northingText)
                                    .keyboardType(.decimalPad)
                                    .textFieldStyle(.roundedBorder)
                            }
                        } else {
                            HStack(spacing: 8) {
                                TextField("Latitude", text: $latText)
                                    .keyboardType(.numbersAndPunctuation)
                                    .textFieldStyle(.roundedBorder)
                                TextField("Longitude", text: $lonText)
                                    .keyboardType(.numbersAndPunctuation)
                                    .textFieldStyle(.roundedBorder)
                            }
                        }

                        HStack(spacing: 8) {
                            TextField("Elevasi (mdpl)", text: $elevationText)
                                .keyboardType(.numbersAndPunctuation)
                                .textFieldStyle(.roundedBorder)

                            if let baroAlt = viewModel.gpsState.altitudeMeters {
                                Button {
                                    elevationText = String(format: "%.1f", baroAlt)
                                } label: {
                                    Text(String(format: "%.1fm (%@)", baroAlt, viewModel.gpsState.elevationSource))
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(AMMTheme.surfaceVariant(isDark: isDark))
                                        .clipShape(Capsule())
                                }
                            }
                        }

                        if let err = coordError {
                            Text(err)
                                .font(.caption2)
                                .foregroundColor(.red)
                        }
                    }
                }
                .padding(18)
            }
            .navigationTitle(draft.existingId == nil ? "Tambah Titik Survei" : "Edit Titik")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") {
                        viewModel.editingDraft = nil
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Simpan") {
                        save()
                    }
                    .fontWeight(.bold)
                }
            }
            .onAppear {
                applyGeoToFields(GeoPoint(latitude: draft.latitude, longitude: draft.longitude, altitude: draft.altitude))
                if let alt = draft.altitude {
                    elevationText = String(format: "%.1f", alt)
                }
            }
            .sheet(isPresented: $showSymbolPicker) {
                AvenzaSymbolPickerSheet(selectedSymbolId: draft.symbolId, isDark: isDark) { sym in
                    draft.symbolId = sym.id
                    draft.colorHex = sym.fallbackColorHex
                }
                .presentationDetents([.large])
            }
            .sheet(isPresented: $showCamera) {
                ImagePickerSheet(sourceType: .camera) { img in
                    if let saved = viewModel.savePhotoForDraft(img, for: draft) {
                        draft.photoPath = saved
                    }
                }
            }
            .sheet(isPresented: $showGallery) {
                ImagePickerSheet(sourceType: .photoLibrary) { img in
                    if let saved = viewModel.savePhotoForDraft(img, for: draft) {
                        draft.photoPath = saved
                    }
                }
            }
        }
    }

    private func attrBinding(_ key: String) -> Binding<String> {
        Binding(
            get: { draft.attributes[key] ?? "" },
            set: { draft.attributes[key] = $0 }
        )
    }

    private func applyGeoToFields(_ geo: GeoPoint) {
        let utm = ProjectionMath.wgs84ToUtm(
            latDeg: geo.latitude,
            lonDeg: geo.longitude,
            forcedZone: editZone.zone,
            forcedSouthern: editZone.isSouthern
        )
        eastingText = String(format: "%.2f", utm.easting)
        northingText = String(format: "%.2f", utm.northing)
        latText = String(format: "%.6f", geo.latitude)
        lonText = String(format: "%.6f", geo.longitude)
    }

    private func save() {
        let parsedGeo: GeoPoint?
        if coordInputMode == .utm {
            parsedGeo = StakeoutCoordinateParser.parseUtm(
                eastingText: eastingText,
                northingText: northingText,
                zone: editZone,
                elevationText: elevationText
            )
        } else {
            parsedGeo = StakeoutCoordinateParser.parseDecimalDegrees(
                latText: latText,
                lonText: lonText,
                elevationText: elevationText
            )
        }

        if let geo = parsedGeo {
            draft.latitude = geo.latitude
            draft.longitude = geo.longitude
            draft.altitude = geo.altitude
            coordError = nil
            viewModel.savePlacemarkDraft(draft)
            dismiss()
        } else {
            coordError = "Format koordinat tidak valid."
        }
    }

    private func fieldGroup<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
            content()
        }
    }

    private func chipRow(options: [String], selected: String, onTap: @escaping (String) -> Void) -> some View {
        HStack(spacing: 6) {
            ForEach(options, id: \.self) { opt in
                selectableChip(title: opt, isSelected: selected == opt) {
                    onTap(opt)
                }
            }
        }
    }

    private func selectableChip(title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(isSelected ? AMMTheme.fabPrimary(isDark: isDark) : AMMTheme.surfaceVariant(isDark: isDark))
                .foregroundColor(isSelected ? .white : AMMTheme.onSurface(isDark: isDark))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 2. Avenza 42-Symbol Picker Sheet

struct AvenzaSymbolPickerSheet: View {
    let selectedSymbolId: String
    let isDark: Bool
    let onSelect: (AvenzaSymbol) -> Void

    @Environment(\.dismiss) private var dismiss

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 5)

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(AvenzaSymbolGroup.allCases, id: \.self) { group in
                        let items = AvenzaSymbolCatalog.allSymbols.filter { $0.group == group }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("\(group.title) (\(items.count))")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(AMMTheme.onSurface(isDark: isDark))

                            LazyVGrid(columns: columns, spacing: 10) {
                                ForEach(items) { sym in
                                    Button {
                                        onSelect(sym)
                                        dismiss()
                                    } label: {
                                        VStack(spacing: 4) {
                                            AvenzaSymbolImageView(symbolId: sym.id, size: 32)
                                            Text(sym.displayName)
                                                .font(.system(size: 9))
                                                .lineLimit(1)
                                                .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                                        }
                                        .padding(6)
                                        .frame(maxWidth: .infinity)
                                        .background(
                                            RoundedRectangle(cornerRadius: 10)
                                                .fill(sym.id == selectedSymbolId
                                                      ? AMMTheme.accent(isDark: isDark).opacity(0.22)
                                                      : AMMTheme.surfaceVariant(isDark: isDark))
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 10)
                                                .stroke(sym.id == selectedSymbolId ? AMMTheme.accent(isDark: isDark) : .clear, lineWidth: 1.6)
                                        )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle("Pilih Simbol Avenza (42)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 3. Placemark Detail Sheet

struct PlacemarkDetailSheet: View {
    let placemark: UserPlacemark
    let utmZone: IndonesiaUtmZone
    let isDark: Bool
    let onEdit: () -> Void
    let onStakeout: () -> Void
    let onFocus: () -> Void
    let onDelete: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false
    @State private var showZoomPhoto = false
    @State private var savedPhotoNote: String? = nil

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 12) {
                        AvenzaSymbolImageView(symbolId: placemark.symbolId, size: 42)
                            .padding(8)
                            .background(AMMTheme.surfaceVariant(isDark: isDark))
                            .clipShape(RoundedRectangle(cornerRadius: 12))

                        VStack(alignment: .leading, spacing: 3) {
                            Text(placemark.title)
                                .font(.headline.weight(.bold))
                            HStack(spacing: 6) {
                                Text(placemark.category)
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2.5)
                                    .background(AMMTheme.surfaceVariant(isDark: isDark))
                                    .clipShape(Capsule())
                                if placemark.isImportedFromKmz {
                                    Text("KMZ")
                                        .font(.caption2.weight(.bold))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2.5)
                                        .background(Color.blue.opacity(0.18))
                                        .foregroundColor(.blue)
                                        .clipShape(Capsule())
                                }
                            }
                        }
                        Spacer()
                    }

                    // Live Collaboration User Attribution
                    let authorSummary = placemark.collabAuthorSummary()
                    if !authorSummary.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            let updatedDate = Date(timeIntervalSince1970: placemark.updatedAt)
                            Text("Diperbarui oleh: \(authorSummary) • \(updatedDate.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption.weight(.bold))
                                .foregroundColor(isDark ? Color(hex: 0x6EE7B7) : Color(hex: 0x065F46))
                            if !placemark.collabCreatedBy.isEmpty && placemark.collabCreatedBy != placemark.collabUpdatedBy {
                                Text("Dibuat pertama oleh: \(placemark.collabCreatedBy)")
                                    .font(.caption2)
                                    .foregroundColor(isDark ? Color(hex: 0xA7F3D0) : Color(hex: 0x047857))
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color(hex: isDark ? 0x064E3B : 0xD1FAE5))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    // Mining summary badge if present
                    let mining = placemark.miningSummary()
                    if !mining.isEmpty {
                        Text(mining)
                            .font(.caption.weight(.bold))
                            .foregroundColor(isDark ? Color(hex: 0xFDE68A) : Color(hex: 0x92400E))
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(hex: isDark ? 0x451A03 : 0xFEF3C7))
                            .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    // Coordinates & Elevation box
                    let geo = GeoPoint(latitude: placemark.latitude, longitude: placemark.longitude, altitude: placemark.altitude)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(GeoMath.formatCoordinate(geo, format: .utm, utmZonePref: utmZone))
                            .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        Text(GeoMath.formatCoordinate(geo, format: .decimal))
                            .font(.system(size: 11.5, design: .monospaced))
                            .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                        if let alt = placemark.altitude {
                            Text(String(format: "Elevasi: %.1f mdpl", alt))
                                .font(.caption.weight(.semibold))
                                .foregroundColor(AMMTheme.accent(isDark: isDark))
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AMMTheme.surfaceVariant(isDark: isDark))
                    .clipShape(RoundedRectangle(cornerRadius: 10))

                    if !placemark.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Keterangan")
                                .font(.caption.weight(.bold))
                                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                            Text(placemark.description)
                                .font(.subheadline)
                        }
                    }

                    if let path = placemark.photoPath, let img = UIImage(contentsOfFile: path) {
                        VStack(spacing: 8) {
                            ZStack(alignment: .bottomTrailing) {
                                Image(uiImage: img)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(maxHeight: 220)
                                    .frame(maxWidth: .infinity)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    .onTapGesture { showZoomPhoto = true }

                                Text("Ketuk perbesar")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundColor(.white)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(Color.black.opacity(0.65))
                                    .clipShape(Capsule())
                                    .padding(8)
                            }
                            Button {
                                PhotoLibrarySaver.save(img) { ok in
                                    savedPhotoNote = ok ? "Foto tersimpan ke Galeri" : "Gagal menyimpan foto"
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) {
                                        savedPhotoNote = nil
                                    }
                                }
                            } label: {
                                Label(savedPhotoNote ?? "Simpan Foto ke Galeri", systemImage: "square.and.arrow.down")
                                    .font(.caption.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                            }
                            .buttonStyle(.bordered)
                        }
                        .fullScreenCover(isPresented: $showZoomPhoto) {
                            FullscreenPhotoZoomSheet(image: img, title: placemark.title)
                        }
                    }

                    // Action Buttons
                    HStack(spacing: 8) {
                        Button {
                            dismiss()
                            onEdit()
                        } label: {
                            Label("Edit", systemImage: "pencil")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(AMMTheme.fabPrimary(isDark: isDark))
                                .foregroundColor(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        Button {
                            dismiss()
                            onStakeout()
                        } label: {
                            Label("Stakeout", systemImage: "scope")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(AMMTheme.stakeoutOrange)
                                .foregroundColor(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        Button {
                            dismiss()
                            onFocus()
                        } label: {
                            Image(systemName: "viewfinder")
                                .font(.subheadline.weight(.bold))
                                .padding(11)
                                .background(AMMTheme.surfaceVariant(isDark: isDark))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }

                        Button(role: .destructive) {
                            confirmDelete = true
                        } label: {
                            Image(systemName: "trash")
                                .font(.subheadline.weight(.bold))
                                .foregroundColor(.red)
                                .padding(11)
                                .background(Color.red.opacity(0.12))
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }
                .padding(18)
            }
            .navigationTitle("Detail Titik")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
            .alert("Hapus Titik?", isPresented: $confirmDelete) {
                Button("Batal", role: .cancel) {}
                Button("Hapus", role: .destructive) {
                    dismiss()
                    onDelete()
                }
            } message: {
                Text("Titik \"\(placemark.title)\" akan dihapus dari peta ini.")
            }
        }
    }
}

// MARK: - 4. KML/DXF Feature Detail Sheet

struct KmlFeatureDetailSheet: View {
    let feature: KmlFeature
    let utmZone: IndonesiaUtmZone
    let isDark: Bool
    let onStakeout: () -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text(feature.name.isEmpty ? "Fitur Vektor" : feature.name)
                        .font(.headline.weight(.bold))

                    if !feature.folderPath.isEmpty {
                        Text("Layer: \(feature.folderPath)")
                            .font(.caption)
                            .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                    }

                    if let pt = feature.primaryGeoPoint() {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(GeoMath.formatCoordinate(pt, format: .utm, utmZonePref: utmZone))
                                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                            Text(GeoMath.formatCoordinate(pt, format: .decimal))
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(AMMTheme.surfaceVariant(isDark: isDark))
                        .clipShape(RoundedRectangle(cornerRadius: 10))
                    }

                    if !feature.description.isEmpty {
                        Text(feature.description)
                            .font(.subheadline)
                    }

                    if !feature.attributes.isEmpty {
                        Divider()
                        ForEach(feature.attributes.sorted(by: { $0.key < $1.key }), id: \.key) { k, v in
                            HStack {
                                Text(k).font(.caption.weight(.semibold))
                                Spacer()
                                Text(v).font(.caption).foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                            }
                        }
                    }

                    if feature.primaryGeoPoint() != nil {
                        Button {
                            dismiss()
                            onStakeout()
                        } label: {
                            Label("Stakeout ke Fitur Ini", systemImage: "scope")
                                .font(.subheadline.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                                .background(AMMTheme.stakeoutOrange)
                                .foregroundColor(.white)
                                .clipShape(RoundedRectangle(cornerRadius: 12))
                        }
                    }
                }
                .padding(18)
            }
            .navigationTitle("Info Fitur Vektor")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 5. Layers & Points Sheet (2 Tabs + Search)

struct LayersAndPointsSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool
    let onImportVector: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var selectedTab = 0
    @State private var searchQuery = ""
    @State private var selectedGradeFilter: String? = nil
    @State private var selectedMethodFilter: String? = nil
    @State private var todayOnly = false

    private var filteredPlacemarks: [UserPlacemark] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let startOfTodaySec = Calendar.current.startOfDay(for: Date()).timeIntervalSince1970
        return viewModel.placemarks.filter { pm in
            let matchQ = q.isEmpty ||
                pm.title.lowercased().contains(q) ||
                pm.description.lowercased().contains(q) ||
                pm.oreGrade.lowercased().contains(q) ||
                pm.miningMethod.lowercased().contains(q) ||
                pm.assayValue.lowercased().contains(q) ||
                pm.category.lowercased().contains(q)
            let matchG = selectedGradeFilter == nil || pm.oreGrade.caseInsensitiveCompare(selectedGradeFilter!) == .orderedSame
            let matchM = selectedMethodFilter == nil || pm.miningMethod.caseInsensitiveCompare(selectedMethodFilter!) == .orderedSame
            let matchT = !todayOnly || pm.createdAt >= startOfTodaySec
            return matchQ && matchG && matchM && matchT
        }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                Picker("", selection: $selectedTab) {
                    Text("Titik (\(viewModel.placemarks.count))").tag(0)
                    Text("Layer KML/DXF (\(viewModel.kmlLayers.count))").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)

                HStack {
                    Label("Tampilkan Label Nama di Peta", systemImage: viewModel.showMapLabels ? "tag.fill" : "tag.slash")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                    Spacer()
                    Toggle("", isOn: Binding(
                        get: { viewModel.showMapLabels },
                        set: { viewModel.setShowMapLabels($0) }
                    ))
                    .labelsHidden()
                    .tint(AMMTheme.fabPrimary(isDark: isDark))
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 6)
                .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.6))
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 16)

                if selectedTab == 0 {
                    // Grade summary bar
                    let s1 = viewModel.placemarks.filter { $0.oreGrade.caseInsensitiveCompare("SAP 1") == .orderedSame }.count
                    let s2 = viewModel.placemarks.filter { $0.oreGrade.caseInsensitiveCompare("SAP 2") == .orderedSame }.count
                    let s3 = viewModel.placemarks.filter { $0.oreGrade.caseInsensitiveCompare("SAP 3") == .orderedSame }.count
                    let lg = viewModel.placemarks.filter { $0.oreGrade.lowercased().contains("low") }.count
                    if s1 + s2 + s3 + lg > 0 {
                        Text("Grade: SAP 1 (\(s1)) • SAP 2 (\(s2)) • SAP 3 (\(s3)) • Low Grade (\(lg))")
                            .font(.caption2.weight(.bold))
                            .foregroundColor(AMMTheme.accent(isDark: isDark))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                    }

                    // Smart Filter Chips
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            filterChip("Semua", active: selectedGradeFilter == nil && selectedMethodFilter == nil && !todayOnly) {
                                selectedGradeFilter = nil
                                selectedMethodFilter = nil
                                todayOnly = false
                            }
                            ForEach(["SAP 1", "SAP 2", "SAP 3", "Low Grade"], id: \.self) { g in
                                filterChip(g, active: selectedGradeFilter == g) {
                                    selectedGradeFilter = (selectedGradeFilter == g) ? nil : g
                                }
                            }
                            ForEach(["Selective", "Non Selective"], id: \.self) { m in
                                filterChip(m, active: selectedMethodFilter == m) {
                                    selectedMethodFilter = (selectedMethodFilter == m) ? nil : m
                                }
                            }
                            filterChip("Hari Ini", active: todayOnly) {
                                todayOnly.toggle()
                            }
                        }
                        .padding(.horizontal, 16)
                    }

                    TextField("Cari nama titik, grade, assay...", text: $searchQuery)
                        .textFieldStyle(.roundedBorder)
                        .padding(.horizontal, 16)

                    if filteredPlacemarks.count >= 2 {
                        Button {
                            let list = filteredPlacemarks
                            dismiss()
                            viewModel.startMultiPointStakeout(list)
                        } label: {
                            Label("Mulai Multi-Stakeout Berurutan (\(filteredPlacemarks.count) patok)", systemImage: "scope")
                                .font(.caption.weight(.bold))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Color(hex: 0xEA580C))
                        .padding(.horizontal, 16)
                    }

                    if filteredPlacemarks.isEmpty {
                        Spacer()
                        Text("Belum ada titik tersimpan.")
                            .font(.subheadline)
                            .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                        Spacer()
                    } else {
                        List {
                            ForEach(filteredPlacemarks) { pm in
                                Button {
                                    dismiss()
                                    viewModel.focusOnPlacemark(pm)
                                    viewModel.selectedPlacemark = pm
                                } label: {
                                    HStack(spacing: 10) {
                                        AvenzaSymbolImageView(symbolId: pm.symbolId, size: 30)
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 5) {
                                                Text(pm.title)
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                                                if viewModel.completedStakeoutLabels.contains(pm.title) {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .font(.caption)
                                                        .foregroundColor(Color(hex: 0x16A34A))
                                                }
                                            }
                                            let summary = pm.miningSummary()
                                            if !summary.isEmpty {
                                                Text(summary)
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundColor(AMMTheme.amberAccent)
                                            }
                                            let authorInfo = pm.collabAuthorSummary()
                                            if !authorInfo.isEmpty {
                                                Text("Oleh: \(authorInfo)")
                                                    .font(.caption2.weight(.medium))
                                                    .foregroundColor(Color(hex: 0x0F766E))
                                            }
                                            Text(GeoMath.formatCoordinate(
                                                GeoPoint(latitude: pm.latitude, longitude: pm.longitude),
                                                format: viewModel.coordFormat,
                                                utmZonePref: viewModel.selectedUtmZone
                                            ))
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right")
                                            .font(.caption)
                                            .foregroundColor(.secondary)
                                    }
                                }
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        viewModel.deletePlacemark(pm)
                                    } label: {
                                        Label("Hapus", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .listStyle(.plain)
                    }
                } else {
                    if viewModel.kmlLayers.isEmpty {
                        Spacer()
                        VStack(spacing: 10) {
                            Text("Belum ada layer KML, KMZ, atau DXF.")
                                .font(.subheadline)
                                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                            Button("Impor KMZ / KML / DXF / CSV") {
                                onImportVector()
                            }
                            .buttonStyle(.borderedProminent)
                            .tint(AMMTheme.fabPrimary(isDark: isDark))
                        }
                        Spacer()
                    } else {
                        List {
                            ForEach(viewModel.kmlLayers) { layer in
                                HStack {
                                    Toggle(isOn: Binding(
                                        get: { layer.isVisible },
                                        set: { _ in viewModel.toggleLayerVisibility(layer) }
                                    )) {
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(layer.name)
                                                .font(.subheadline.weight(.semibold))
                                            Text("\(layer.featureCount) fitur • \(URL(fileURLWithPath: layer.filePath).pathExtension.uppercased())")
                                                .font(.caption2)
                                                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                                        }
                                    }
                                    .tint(AMMTheme.fabPrimary(isDark: isDark))
                                }
                                .swipeActions(edge: .trailing) {
                                    Button(role: .destructive) {
                                        viewModel.deleteLayer(layer)
                                    } label: {
                                        Label("Hapus", systemImage: "trash")
                                    }
                                }
                            }
                        }
                        .listStyle(.plain)
                    }
                }
            }
            .padding(.top, 8)
            .navigationTitle("Titik & Layer Peta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        onImportVector()
                    } label: {
                        Label("Impor", systemImage: "plus")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }

    private func filterChip(_ title: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(active ? AMMTheme.fabPrimary(isDark: isDark) : AMMTheme.surfaceVariant(isDark: isDark))
                .foregroundColor(active ? .white : AMMTheme.onSurface(isDark: isDark))
                .clipShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 6. Indonesia WGS 1984 UTM Zone Picker (46N – 54S)

struct IndonesiaUtmZonePickerSheet: View {
    let selectedZone: IndonesiaUtmZone
    let isDark: Bool
    let title: String
    let subtitle: String
    let allowAuto: Bool
    let onSelect: (IndonesiaUtmZone) -> Void
    var onCancel: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    private var zones: [IndonesiaUtmZone] {
        allowAuto ? IndonesiaUtmCatalog.allZones : IndonesiaUtmCatalog.concreteZones
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 8) {
                Text(subtitle)
                    .font(.caption)
                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                    .padding(.horizontal, 16)
                    .padding(.top, 6)

                List(zones) { zone in
                    Button {
                        onSelect(zone)
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(zone.label)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                                Text(zone.regionHint)
                                    .font(.caption2)
                                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                            }
                            Spacer()
                            if zone.id == selectedZone.id {
                                Image(systemName: "checkmark.circle.fill")
                                    .foregroundColor(AMMTheme.accent(isDark: isDark))
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") {
                        onCancel?()
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - 7. Elevation & Barometer Calibration Sheet

struct ElevationCalibrationSheet: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool

    @Environment(\.dismiss) private var dismiss
    @State private var benchmarkText: String = ""

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    let gps = viewModel.gpsState

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: "mountain.2.fill")
                                .foregroundColor(AMMTheme.accent(isDark: isDark))
                            Text("Elevasi Terkalibrasi Saat Ini")
                                .font(.caption.weight(.bold))
                                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                        }

                        Text(gps.altitudeMeters.map { String(format: "%.1f mdpl", $0) } ?? "-- mdpl")
                            .font(.system(size: 28, weight: .heavy, design: .monospaced))
                            .foregroundColor(AMMTheme.onSurface(isDark: isDark))

                        HStack(spacing: 10) {
                            Label("Sumber: \(gps.elevationSource)", systemImage: "sensor.tag.radiowaves.forward")
                            if let hPa = gps.pressureHpa {
                                Text(String(format: "• %.1f hPa", hPa))
                            }
                        }
                        .font(.caption)
                        .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))

                        if let rawGps = gps.gpsAltitudeMeters {
                            let vaccStr = gps.verticalAccuracyMeters.map { String(format: " (±%.1fm)", $0) } ?? ""
                            Text(String(format: "Elevasi GPS mentah: %.1f m%@", rawGps, vaccStr))
                                .font(.caption2)
                                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                        }

                        Text(gps.isBarometerSupported
                             ? "Sensor Barometer: Tersedia"
                             : "Sensor Barometer: Tidak tersedia")
                            .font(.caption2)
                            .foregroundColor(AMMTheme.accent(isDark: isDark))
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(AMMTheme.surfaceVariant(isDark: isDark))
                    .clipShape(RoundedRectangle(cornerRadius: 14))

                    Divider()

                    VStack(alignment: .leading, spacing: 8) {
                        Text("Kalibrasi Manual Benchmark (BM)")
                            .font(.subheadline.weight(.bold))
                        Text("Jika Anda berdiri di atas patok Benchmark dengan elevasi diketahui, masukkan nilai mdpl untuk mengunci offset barometer:")
                            .font(.caption)
                            .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))

                        HStack(spacing: 8) {
                            TextField("Elevasi BM (mdpl), mis: 182.4", text: $benchmarkText)
                                .keyboardType(.numbersAndPunctuation)
                                .textFieldStyle(.roundedBorder)

                            Button("Kalibrasi") {
                                if let val = StakeoutCoordinateParser.parseDouble(benchmarkText) {
                                    viewModel.calibrateElevationToBenchmark(val)
                                    dismiss()
                                }
                            }
                            .font(.caption.weight(.bold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 9)
                            .background(AMMTheme.fabPrimary(isDark: isDark))
                            .foregroundColor(.white)
                            .clipShape(RoundedRectangle(cornerRadius: 9))
                        }

                        if viewModel.gpsState.isManualElevationCalibrated {
                            Button("Reset ke Auto-Kalibrasi GPS + Barometer") {
                                viewModel.resetManualElevationCalibration()
                                dismiss()
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.orange)
                        }
                    }
                }
                .padding(18)
            }
            .navigationTitle("Elevasi & Barometer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 8. Map Info Sheet

struct MapInfoSheet: View {
    let map: PdfMapRecord
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                infoRow("Nama Peta", map.name)
                infoRow("Tipe", map.isOsmMap ? "OpenStreetMap Slippy Tiles" : "GeoPDF")
                infoRow("Status Georeferensi", (map.isOsmMap || map.transform.isGeoreferenced) ? "Aktif" : "Belum Dikalibrasi")
                infoRow("Standar", map.transform.standard)
                infoRow("Sistem Koordinat (CRS)", map.transform.crsName)
                if !map.isOsmMap {
                    infoRow("Ukuran Halaman", String(format: "%.0f × %.0f pt (%d hal.)", map.transform.pageWidthPt, map.transform.pageHeightPt, map.pageCount))
                }
                if map.transform.isGeoreferenced {
                    infoRow("Rentang Lat", String(format: "%.5f s/d %.5f", map.transform.minLat, map.transform.maxLat))
                    infoRow("Rentang Lon", String(format: "%.5f s/d %.5f", map.transform.minLon, map.transform.maxLon))
                }
            }
            .navigationTitle("Info Peta")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
        }
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundColor(.secondary)
            Text(value).font(.subheadline.weight(.medium))
        }
    }
}

// MARK: - 9. Manual 2-Point PDF Calibration Coordinate Sheet

struct CalibrationCoordSheet: View {
    let pointNumber: Int
    let gpsGeo: GeoPoint?
    let utmZone: IndonesiaUtmZone
    let isDark: Bool
    let onSubmit: (GeoPoint) -> Void
    let onCancel: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var mode: CoordFormat = .utm
    @State private var eastingText = ""
    @State private var northingText = ""
    @State private var latText = ""
    @State private var lonText = ""
    @State private var error: String? = nil

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("Masukkan koordinat asli untuk Titik Referensi #\(pointNumber) (Zona \(utmZone.shortCode)):")
                    .font(.footnote)
                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))

                Picker("", selection: $mode) {
                    Text("UTM (X/Y)").tag(CoordFormat.utm)
                    Text("DD (Lat/Lon)").tag(CoordFormat.decimal)
                }
                .pickerStyle(.segmented)

                if mode == .utm {
                    TextField("Easting (X)", text: $eastingText).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                    TextField("Northing (Y)", text: $northingText).keyboardType(.decimalPad).textFieldStyle(.roundedBorder)
                } else {
                    TextField("Latitude", text: $latText).keyboardType(.numbersAndPunctuation).textFieldStyle(.roundedBorder)
                    TextField("Longitude", text: $lonText).keyboardType(.numbersAndPunctuation).textFieldStyle(.roundedBorder)
                }

                if let gps = gpsGeo {
                    Button("Isi dari Posisi GPS Saat Ini") {
                        let utm = ProjectionMath.wgs84ToUtm(
                            latDeg: gps.latitude, lonDeg: gps.longitude,
                            forcedZone: utmZone.zone, forcedSouthern: utmZone.isSouthern
                        )
                        eastingText = String(format: "%.2f", utm.easting)
                        northingText = String(format: "%.2f", utm.northing)
                        latText = String(format: "%.6f", gps.latitude)
                        lonText = String(format: "%.6f", gps.longitude)
                    }
                    .font(.caption.weight(.semibold))
                }

                if let error {
                    Text(error).font(.caption).foregroundColor(.red)
                }

                Spacer()

                Button {
                    let pt: GeoPoint?
                    if mode == .utm {
                        let z = utmZone.zone != nil ? utmZone : IndonesiaUtmCatalog.byId("51S")
                        pt = StakeoutCoordinateParser.parseUtm(eastingText: eastingText, northingText: northingText, zone: z)
                    } else {
                        pt = StakeoutCoordinateParser.parseDecimalDegrees(latText: latText, lonText: lonText)
                    }
                    if let pt {
                        dismiss()
                        onSubmit(pt)
                    } else {
                        error = "Koordinat tidak valid."
                    }
                } label: {
                    Text("Simpan Titik #\(pointNumber)")
                        .fontWeight(.bold)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(AMMTheme.fabPrimary(isDark: isDark))
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                }
            }
            .padding(18)
            .navigationTitle("Koordinat Kalibrasi #\(pointNumber)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") {
                        dismiss()
                        onCancel()
                    }
                }
            }
        }
    }
}
