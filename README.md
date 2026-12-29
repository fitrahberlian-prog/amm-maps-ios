# AMM Maps v4.0.0 — Universal iPhone & iPad Pro GIS Edition

Aplikasi GIS & pemetaan lapangan **AMM Maps** versi native Universal **iOS + iPadOS** (**SwiftUI, iOS/iPadOS 16+**).
- Di **iPhone**: tampilan lapangan yang ringkas & cepat (sama dengan AMM Maps Android v3.0).
- Di **iPad**: otomatis berubah menjadi **QGIS-class Pro GIS Studio** (*Super App*) dengan Split-Pane Workspace, Layer Tree, Digitasi Vektor interaktif, Tabel Atribut, dan dukungan format GIS & tambang lengkap.

- **Perusahaan**: PT Antareja Mahada Makmur (AMM)
- **Developer**: Fitra Berlian (`fitraberlian2@gmail.com`)
- **Bundle ID**: `com.geofield.maps`
- **Target**: Universal iPhone + iPad (`TARGETED_DEVICE_FAMILY = "1,2"`), iOS/iPadOS 16.0+, **tanpa dependency pihak ketiga** (100% framework bawaan Apple: SwiftUI, PDFKit, ImageIO, SQLite3, CoreLocation, CoreMotion, Compression).

## Fitur Utama (v4.0.0)
- **iPad Pro QGIS Studio (Split-Pane Workspace)**:
  - **Top Pro Ribbon**: tombol cepat Digitasi (Titik, Garis, Poligon), Pin, Ukur Jarak, Stakeout, Impor GIS, Ekspor Pro, Continuity Handoff, dan Toggle Drawer.
  - **Panel Kiri (Layer Tree, Titik Survei & Digitasi)**: atur visibilitas tiap layer, slider opasitas GeoPDF/GeoTIFF, ganti basemap OSM, dan fokus ke fitur.
  - **Panel Kanan (Tabel Atribut & Inspector 3D)**: tabel atribut bergaya spreadsheet dengan pencarian & filter lintas layer (Digitasi, Titik, GPKG, SHP, CSV, Vulcan `.00t`, ECW, DXF, KMZ), legenda elevasi hipsometrik Vulcan 3D, serta panel properti CRS.
  - **Status Bar QGIS Bawah**: koordinat live (UTM / DD / DMS), Zona UTM Indonesia (46N–54S), skala zoom, GPS + Elevasi Barometer, dan status Handoff.
- **Apple Continuity Handoff (`iPhone ↔ iPad`)**:
  - Progres yang dibuka di iPhone (peta aktif, koordinat, zoom, titik survei, digitasi, draft vertex, hingga target Stakeout) otomatis muncul di Dock / App Switcher iPad untuk dilanjutkan tanpa mengulang dari awal.
  - Dilengkapi ekspor/impor **Paket Sesi (`.ammproj`)** via AirDrop / Files untuk perangkat dengan Apple ID berbeda.
- **Dukungan Format File GIS & Tambang Lengkap**:
  - **GeoPackage (`.gpkg`)** — pembaca native SQLite3 + OGC GP/WKB + tabel atribut lengkap.
  - **ESRI Shapefile (`.shp` + `.dbf`/`.prj` atau `.zip`)** — pembaca biner native + atribut dBASE.
  - **Points CSV / TSV / TXT (`.csv`)** — deteksi otomatis delimiter & koordinat Lat/Lon vs UTM Indonesia.
  - **GeoTIFF / TIFF Raster (`.tif` / `.tiff`)** — pembaca GeoKeys IFD + `.tfw` world file, zoom tajam hingga 25x + slider opasitas.
  - **Maptek Vulcan Triangulation (`.00t`)** — pembaca triangulasi biner & ASCII dengan pewarnaan elevasi hipsometrik (RL), tepi segitiga, serta statistik luas permukaan 3D & RL Min/Max/Rata-rata.
  - **ERDAS ECW (`.ecw`)** — pembaca header biner + `.eww`/`.ers` untuk footprint georeferensi & metadata (dengan panduan konversi `gdal_translate -of GTiff` untuk tampilan piksel penuh).
  - **GeoPDF, OpenStreetMap (OSM/Topo/Esri + Cache Offline), AutoCAD DXF, KMZ/KML (42 simbol Avenza), & GeoJSON**.
- **Digitasi Vektor Layaknya QGIS**:
  - Gambar **Titik**, **Garis (Polyline)** dengan panjang live, dan **Poligon (Area)** dengan luas live (`m²` & `Ha`) + keliling, undo vertex, styling warna/opasitas/tebal garis, atribut tambang (`Grade`, `Selektivitas`, `Assay`), serta ekspor ke **KMZ, KML, GeoJSON (QGIS), & CSV (UTM + WGS84)**.
- **Kebijakan Sumber Lokasi Eksternal (RTK GNSS)**:
  - Sesuai ketentuan, dukungan **RTK GNSS / Mock Location eksternal tetap tidak didukung di iOS/iPadOS** dan menampilkan peringatan merah khusus Android pada menu Sumber Lokasi.

## Cara Build & Install ke iPhone & iPad

### Opsi 1 — Unduh `.ipa` Universal dari GitHub Actions
1. Buka tab **Actions → Build AMM Maps iOS (.ipa)**.
2. Unduh artefak **`AMM-Maps-iOS-iPad-v4.0.0-ipa`** (`AMM-Maps-iOS-iPad-v4.0.0-unsigned.ipa`).
3. Install ke **iPhone maupun iPad** menggunakan **Sideloadly / AltStore / SideStore / ESign / Apple Developer signing / 3uTools** (sign `.ipa` menggunakan Apple ID).

### Opsi 2 — Langsung di Mac (Xcode 15/16+)
1. Buka **`AMMMaps.xcodeproj`** di Xcode.
2. Pilih target **`AMMMaps` → Signing & Capabilities → Team** (pilih akun Apple ID / Apple Developer Anda).
3. Pilih iPhone atau iPad sebagai target run lalu tekan **Run (`⌘R`)**.
