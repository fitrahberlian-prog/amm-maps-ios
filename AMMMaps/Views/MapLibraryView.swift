import SwiftUI
import UIKit

/// Main Map Library screen (Universal iPhone & iPad Pro GIS v4.0.0).
struct MapLibraryView: View {
    @ObservedObject var viewModel: MapViewModel
    let isDark: Bool

    @State private var showPdfPicker = false
    @State private var showGisVectorPicker = false
    @State private var showHandoffPicker = false
    @State private var showCreateOsmSheet = false
    @State private var showAboutSheet = false
    @State private var showThemeSheet = false
    @State private var showHandoffSheet = false
    @State private var pendingDelete: PdfMapRecord? = nil

    private var isIPad: Bool {
        UIDevice.current.userInterfaceIdiom == .pad
    }

    private var gridColumns: [GridItem] {
        if isIPad {
            return [GridItem(.adaptive(minimum: 320, maximum: 460), spacing: 14)]
        }
        return [GridItem(.flexible())]
    }

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 0) {
                topBar

                ZStack {
                    AMMTheme.background(isDark: isDark)
                        .ignoresSafeArea(edges: .bottom)

                    if viewModel.maps.isEmpty {
                        emptyLibraryState
                            .frame(maxWidth: isIPad ? 540 : .infinity)
                            .padding(.horizontal, 24)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                HStack {
                                    Text("Daftar Peta & Proyek GIS (\(viewModel.maps.count))")
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                                    Spacer()
                                    if isIPad {
                                        Label("Mode iPad Pro GIS + Handoff Aktif", systemImage: "ipad.and.iphone")
                                            .font(.caption2.weight(.bold))
                                            .foregroundColor(AMMTheme.accent(isDark: isDark))
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 5)
                                            .background(AMMTheme.accent(isDark: isDark).opacity(0.14))
                                            .clipShape(Capsule())
                                    }
                                }

                                LazyVGrid(columns: gridColumns, spacing: 12) {
                                    ForEach(viewModel.maps) { map in
                                        PdfMapCard(
                                            record: map,
                                            isDark: isDark,
                                            onTap: { viewModel.openMap(map) },
                                            onDelete: { pendingDelete = map }
                                        )
                                    }
                                }

                                Text("AMM Maps v5.0.0 (\(isIPad ? "iPad Pro GIS + 3D Mining" : "iOS Universal")) • PT Antareja Mahada Makmur • Fitra Berlian")
                                    .font(.caption2)
                                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                                    .frame(maxWidth: .infinity)
                                    .padding(.top, 10)
                            }
                            .padding(.horizontal, isIPad ? 24 : 16)
                            .padding(.top, 14)
                            .padding(.bottom, 104)
                        }
                    }
                }
            }

            // Floating Action Buttons (+ GIS/QGIS/3D / + GeoPDF/TIFF/ECW)
            HStack(spacing: 10) {
                if isIPad {
                    Button {
                        showGisVectorPicker = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "cube.transparent.fill")
                                .font(.system(size: 15, weight: .bold))
                            Text("Buka QGIS / 00T / BMF / Surpac")
                                .font(.subheadline.weight(.semibold))
                        }
                        .foregroundColor(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .background(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(Color(hex: 0x0284C7))
                                .shadow(color: .black.opacity(0.25), radius: 8, x: 0, y: 4)
                        )
                    }
                }

                Button {
                    showPdfPicker = true
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .bold))
                        Text(isIPad ? "Impor PDF / TIFF / ECW" : "Impor GeoPDF")
                            .font(.subheadline.weight(.semibold))
                    }
                    .foregroundColor(.white)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 14)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(AMMTheme.fabPrimary(isDark: isDark))
                            .shadow(color: .black.opacity(0.28), radius: 8, x: 0, y: 4)
                    )
                }
            }
            .padding(.trailing, 18)
            .padding(.bottom, 18)
        }
        .sheet(isPresented: $showPdfPicker) {
            DocumentFilePicker(mode: .geoPdf) { url in
                viewModel.importGeoPdf(from: url)
            }
        }
        .sheet(isPresented: $showGisVectorPicker) {
            DocumentFilePicker(mode: .vectorLayer) { url in
                viewModel.importVectorFile(from: url)
            }
        }
        .sheet(item: $viewModel.activeQgisProjectSession) { session in
            QgisProjectRelinkerSheet(viewModel: viewModel, session: session, isDark: isDark)
        }
        .sheet(isPresented: $showHandoffPicker) {
            DocumentFilePicker(mode: .handoffSession) { url in
                viewModel.importHandoffSessionPackage(from: url)
            }
        }
        .sheet(isPresented: $showCreateOsmSheet) {
            CreateOsmMapSheet(isDark: isDark) { name in
                viewModel.createOsmMap(name: name)
            }
            .presentationDetents([.medium])
        }
        .sheet(isPresented: $showHandoffSheet) {
            ContinuityHandoffSheet(viewModel: viewModel, isDark: isDark) {
                showHandoffPicker = true
            }
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showAboutSheet) {
            AboutAppSheet(isDark: isDark)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $showThemeSheet) {
            ThemeModePickerSheet(
                selectedMode: viewModel.themeMode,
                isDark: isDark,
                onSelect: { viewModel.setThemeMode($0) }
            )
            .presentationDetents([.medium])
        }
        .alert("Hapus Peta?", isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        )) {
            Button("Batal", role: .cancel) { pendingDelete = nil }
            Button("Hapus", role: .destructive) {
                if let rec = pendingDelete {
                    viewModel.deleteMap(rec)
                }
                pendingDelete = nil
            }
        } message: {
            if let rec = pendingDelete {
                Text("Peta \"\(rec.name)\" beserta \(rec.placemarkCount) titik dan \(rec.layerCount) layer GIS di dalamnya akan dihapus permanen.")
            }
        }
    }

    // MARK: - Top App Bar

    private var topBar: some View {
        HStack(spacing: 10) {
            Image("AMMMapsLogo")
                .resizable()
                .scaledToFill()
                .frame(width: 38, height: 38)
                .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(isIPad ? "AMM Maps Pro v5.0 (iPad GIS)" : "AMM Maps v5.0")
                    .font(.headline.weight(.bold))
                    .foregroundColor(.white)
                    .lineLimit(1)
                Text("PT Antareja Mahada Makmur • Fitra Berlian")
                    .font(.caption2)
                    .foregroundColor(.white.opacity(0.85))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                showHandoffSheet = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "ipad.and.iphone")
                        .font(.system(size: 13, weight: .semibold))
                    if isIPad {
                        Text("Handoff")
                            .font(.caption.weight(.bold))
                    }
                }
                .foregroundColor(Color(hex: 0x6EE7B7))
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.14))
                .clipShape(Capsule())
            }
            .accessibilityLabel("Continuity Handoff iPhone iPad")

            Button {
                showCreateOsmSheet = true
            } label: {
                HStack(spacing: 3) {
                    Image(systemName: "globe")
                        .font(.system(size: 14, weight: .semibold))
                    Text("+OSM")
                        .font(.caption.weight(.bold))
                }
                .foregroundColor(.white)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .background(Color.white.opacity(0.14))
                .clipShape(Capsule())
            }

            Button {
                showThemeSheet = true
            } label: {
                Image(systemName: themeIconName)
                    .font(.system(size: 17))
                    .foregroundColor(isDark ? Color(hex: 0xFDE047) : .white)
                    .frame(width: 34, height: 34)
            }
            .accessibilityLabel("Tema Tampilan (\(viewModel.themeMode.label))")

            Button {
                showAboutSheet = true
            } label: {
                Image(systemName: "info.circle")
                    .font(.system(size: 18))
                    .foregroundColor(.white)
                    .frame(width: 34, height: 34)
            }
            .accessibilityLabel("Tentang Aplikasi")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(AMMTheme.headerBackground(isDark: isDark).ignoresSafeArea(edges: .top))
    }

    private var themeIconName: String {
        switch viewModel.themeMode {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max.fill"
        case .dark: return "moon.fill"
        }
    }

    // MARK: - Empty Library State

    private var emptyLibraryState: some View {
        VStack(spacing: 16) {
            Image("AMMMapsLogo")
                .resizable()
                .scaledToFill()
                .frame(width: 84, height: 84)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: .black.opacity(0.2), radius: 8, x: 0, y: 4)

            Text(isIPad ? "AMM Maps Pro GIS" : "AMM Maps")
                .font(.title2.weight(.bold))
                .foregroundColor(AMMTheme.onSurface(isDark: isDark))

            Text(isIPad
                 ? "Buka GeoPDF, GeoTIFF, GeoPackage, Shapefile, CSV, Vulcan .00t, ECW, atau lanjutkan sesi Handoff dari iPhone Anda."
                 : "Impor GeoPDF atau buat peta OSM untuk memulai.")
                .font(.subheadline)
                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 12)

            VStack(spacing: 10) {
                Button {
                    showPdfPicker = true
                } label: {
                    HStack {
                        Image(systemName: "doc.badge.plus")
                        Text(isIPad ? "Impor GeoPDF / GeoTIFF (.pdf, .tif)" : "Impor File GeoPDF")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(AMMTheme.fabPrimary(isDark: isDark))
                    .foregroundColor(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                if isIPad {
                    Button {
                        showGisVectorPicker = true
                    } label: {
                        HStack {
                            Image(systemName: "square.3.layers.3d.down.right")
                            Text("Buka File GIS (GPKG, SHP, CSV, 00T, ECW, DXF)")
                                .fontWeight(.semibold)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(Color(hex: 0x0284C7))
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }

                Button {
                    showCreateOsmSheet = true
                } label: {
                    HStack {
                        Image(systemName: "globe.asia.australia.fill")
                        Text("Buat Peta OSM (Tanpa PDF)")
                            .fontWeight(.semibold)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 13)
                    .background(AMMTheme.surface(isDark: isDark))
                    .foregroundColor(AMMTheme.accent(isDark: isDark))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(AMMTheme.accent(isDark: isDark), lineWidth: 1.4)
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(.top, 4)

            Text("PT Antareja Mahada Makmur • Fitra Berlian")
                .font(.caption)
                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark).opacity(0.8))
                .padding(.top, 6)
        }
        .padding(24)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(AMMTheme.surface(isDark: isDark))
                .shadow(color: .black.opacity(isDark ? 0.35 : 0.08), radius: 12, x: 0, y: 4)
        )
    }
}

// MARK: - Map Card

private struct PdfMapCard: View {
    let record: PdfMapRecord
    let isDark: Bool
    let onTap: () -> Void
    let onDelete: () -> Void

    private static let dateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "dd MMM yyyy, HH:mm"
        df.locale = Locale(identifier: "id_ID")
        return df
    }()

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 12) {
                thumbnailView
                    .frame(width: 72, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                VStack(alignment: .leading, spacing: 5) {
                    Text(record.name)
                        .font(.subheadline.weight(.bold))
                        .foregroundColor(AMMTheme.onSurface(isDark: isDark))
                        .lineLimit(1)

                    HStack(spacing: 6) {
                        statusBadge
                        if !record.isOsmMap {
                            Text("\(record.pageCount) hal.")
                                .font(.caption2)
                                .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                        }
                    }

                    HStack(spacing: 10) {
                        Label("\(record.placemarkCount) titik", systemImage: "mappin.and.ellipse")
                        Label("\(record.layerCount) layer", systemImage: "square.3.layers.3d")
                    }
                    .font(.caption)
                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))

                    Text(Self.dateFormatter.string(from: Date(timeIntervalSince1970: record.lastOpenedAt)))
                        .font(.caption2)
                        .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark).opacity(0.75))
                }

                Spacer(minLength: 4)

                Button(role: .destructive, action: onDelete) {
                    Image(systemName: "trash")
                        .font(.system(size: 16))
                        .foregroundColor(Color(hex: isDark ? 0xF87171 : 0xDC2626))
                        .frame(width: 36, height: 36)
                        .background(AMMTheme.surfaceVariant(isDark: isDark).opacity(0.6))
                        .clipShape(Circle())
                }
                .buttonStyle(.plain)
            }
            .padding(12)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(AMMTheme.surface(isDark: isDark))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(AMMTheme.outline(isDark: isDark).opacity(0.45), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(isDark ? 0.25 : 0.05), radius: 5, x: 0, y: 2)
            )
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var thumbnailView: some View {
        if let path = record.thumbnailPath,
           let img = UIImage(contentsOfFile: path) {
            Image(uiImage: img)
                .resizable()
                .scaledToFill()
        } else {
            ZStack {
                AMMTheme.surfaceVariant(isDark: isDark)
                Image(systemName: record.isOsmMap ? "globe.asia.australia.fill" : "map.fill")
                    .font(.title2)
                    .foregroundColor(AMMTheme.accent(isDark: isDark))
            }
        }
    }

    private var statusBadge: some View {
        let isGeo = record.isOsmMap || record.transform.isGeoreferenced
        let text: String
        if record.isOsmMap {
            text = "OSM + Cache"
        } else if record.isRasterTiff {
            text = record.transform.isGeoreferenced ? "GeoTIFF Aktif" : "TIFF Non-Georef"
        } else {
            text = record.transform.isGeoreferenced ? "GeoPDF Aktif" : "Belum Kalibrasi"
        }
        let bg: Color = isGeo
            ? (isDark ? Color(hex: 0x0B3B24) : AMMTheme.forestContainer)
            : Color(hex: isDark ? 0x451A03 : 0xFEF3C7)
        let fg: Color = isGeo
            ? (isDark ? Color(hex: 0xA7F3D0) : AMMTheme.forestDark)
            : Color(hex: isDark ? 0xFDE68A : 0xB45309)

        return HStack(spacing: 3) {
            Image(systemName: isGeo ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 10))
            Text(text)
                .font(.caption2.weight(.semibold))
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(bg)
        .foregroundColor(fg)
        .clipShape(Capsule())
    }
}

// MARK: - Create OSM Map Sheet

struct CreateOsmMapSheet: View {
    let isDark: Bool
    let onCreate: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var mapName = "Peta OSM Lapangan"

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                Text("Buat kanvas peta dasar OpenStreetMap (OSM Standar, OpenTopoMap, Satelit Esri) tanpa perlu file GeoPDF. Tile yang dibuka otomatis tersimpan di cache offline perangkat.")
                    .font(.footnote)
                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))

                VStack(alignment: .leading, spacing: 6) {
                    Text("Nama Peta OSM")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                    TextField("Contoh: Blok Pit Utara OSM", text: $mapName)
                        .textFieldStyle(.roundedBorder)
                }

                Spacer()

                Button {
                    onCreate(mapName)
                    dismiss()
                } label: {
                    Text("Buat & Buka Peta OSM")
                        .font(.subheadline.weight(.bold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 13)
                        .background(AMMTheme.fabPrimary(isDark: isDark))
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }
            .padding(20)
            .navigationTitle("Tambah Peta OSM")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Batal") { dismiss() }
                }
            }
        }
    }
}

// MARK: - About App Sheet

struct AboutAppSheet: View {
    let isDark: Bool
    @Environment(\.dismiss) private var dismiss
    @State private var showMailFallbackAlert = false

    private let appVersion = "5.0.0"
    private var isIPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Image("AMMMapsLogo")
                    .resizable()
                    .scaledToFill()
                    .frame(width: 92, height: 92)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))

                VStack(spacing: 4) {
                    Text(isIPad ? "AMM Maps Pro GIS" : "AMM Maps")
                        .font(.title2.weight(.bold))
                    Text(isIPad
                         ? "Versi \(appVersion) (iPad Pro GIS • Continuity Handoff)"
                         : "Versi \(appVersion) (iOS iPhone • Continuity Handoff)")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(AMMTheme.accent(isDark: isDark))
                }

                VStack(alignment: .leading, spacing: 8) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Perusahaan")
                            .font(.caption2)
                            .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                        Text("PT Antareja Mahada Makmur (AMM)")
                            .font(.subheadline.weight(.bold))
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pengembang / Developer")
                            .font(.caption2)
                            .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                        Text("Fitra Berlian")
                            .font(.subheadline.weight(.bold))
                            .foregroundColor(AMMTheme.accent(isDark: isDark))
                    }
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(AMMTheme.surfaceVariant(isDark: isDark))
                .clipShape(RoundedRectangle(cornerRadius: 12))

                Text(isIPad
                     ? "Super App GIS lapangan & tambang khusus iPad: GeoPDF, GeoTIFF, GPKG, SHP, CSV, Vulcan .00t, ECW, DXF, KMZ, digitasi vektor QGIS, dan Continuity Handoff."
                     : "Aplikasi peta lapangan untuk GeoPDF, OSM, KMZ/KML, DXF, dan Continuity Handoff ke iPad.")
                    .font(.footnote)
                    .foregroundColor(AMMTheme.onSurfaceVariant(isDark: isDark))
                    .multilineTextAlignment(.center)

                Button {
                    openFeedbackEmail()
                } label: {
                    Label("Kirim Masukan ke Pengembang", systemImage: "envelope.fill")
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(AMMTheme.fabPrimary(isDark: isDark))
                        .foregroundColor(.white)
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }

                Spacer()
            }
            .padding(22)
            .navigationTitle("Tentang AMM Maps")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Tutup") { dismiss() }
                }
            }
            .alert("Aplikasi Email Tidak Tersedia", isPresented: $showMailFallbackAlert) {
                Button("Salin Email") {
                    UIPasteboard.general.string = "fitraberlian2@gmail.com"
                }
                Button("Tutup", role: .cancel) {}
            } message: {
                Text("Kirim masukan ke fitraberlian2@gmail.com dengan subjek: Masukan AMM Maps iOS/iPadOS v\(appVersion)")
            }
        }
    }

    private func openFeedbackEmail() {
        let subject = "Masukan AMM Maps iOS/iPadOS v\(appVersion)"
        let iosVer = UIDevice.current.systemVersion
        let deviceName = UIDevice.current.model
        let body = """
        Halo Fitra Berlian (Pengembang AMM Maps),

        Versi Aplikasi: AMM Maps v\(appVersion) (iOS & iPadOS)
        Perangkat: \(deviceName) (iOS/iPadOS \(iosVer))

        Masukan / Perbaikan / Fitur yang Diharapkan:
        - 

        (Lampirkan screenshot kendala aplikasi jika ada)
        """
        var comps = URLComponents()
        comps.scheme = "mailto"
        comps.path = "fitraberlian2@gmail.com"
        comps.queryItems = [
            URLQueryItem(name: "subject", value: subject),
            URLQueryItem(name: "body", value: body)
        ]
        if let url = comps.url, UIApplication.shared.canOpenURL(url) {
            UIApplication.shared.open(url)
        } else {
            showMailFallbackAlert = true
        }
    }
}
