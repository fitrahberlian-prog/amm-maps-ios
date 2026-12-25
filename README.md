# AMM Maps v3.0.0 — iOS (iPhone)

Aplikasi peta lapangan **AMM Maps** versi native iOS (**SwiftUI, iOS 16+, khusus iPhone**) dengan tampilan dan fitur yang disamakan dengan **AMM Maps Android v3.0.0**.

- **Perusahaan**: PT Antareja Mahada Makmur (AMM)
- **Developer**: Fitra Berlian (`fitraberlian2@gmail.com`)
- **Bundle ID**: `com.geofield.maps`
- **Target**: iPhone only (`TARGETED_DEVICE_FAMILY = 1`), iOS 16.0+, **tanpa dependency pihak ketiga** (100% framework bawaan Apple: SwiftUI, PDFKit/CoreGraphics, CoreLocation, CoreMotion, Compression).

## Fitur Utama (v3.0.0)
- **Logo Minimalis v3.0** yang lebih bersih dengan highlight emblem AMM.
- **Menu Peta (`⋯`) Bersih & Ringkas**: Sumber Lokasi, Tema Tampilan (Otomatis / Terang / Gelap), Bagikan Peta PDF, Info Peta, Ekspor KMZ (Simpan File / AirDrop / WhatsApp / Platform Lainnya), Kalibrasi Manual 2-Titik, dan Tentang AMM Maps (+ Kirim Masukan Email).
- **GeoPDF Anti-Pecah (Zoom Vektor hingga 25x)** + parser ISO 32000 & TerraGo GeoPDF + **Kalibrasi Manual 2-Titik**.
- **Peta Dasar OSM** (OSM Standar, OpenTopoMap, Satelit Esri) dengan **cache tile offline** otomatis.
- **Impor/Ekspor KMZ & KML** (100% kompatibel dengan **Avenza Maps iOS**, termasuk **42 simbol Avenza** dan foto lapangan) + **Impor AutoCAD DXF (ASCII)** dengan **Zona WGS 1984 UTM Indonesia (46N–54S)**.
- **Kompas Live & Animasi Kalibrasi Putar Angka 8 (∞)** + **Stakeout Koordinat XY** (UTM / DD / DMS) + **Elevasi GPS + Barometer (`CMAltimeter`)**.
- **Form Lapangan Tambang**: Grade (`SAP 1`, `SAP 2`, `SAP 3`, `Low grade`), Selektivitas (`Selective`, `Non Selective`), Nilai Assay, serta **Kamera Langsung & Galeri**.
- **Catatan Sumber Lokasi Eksternal (RTK GNSS / Mock Location)**: Pilihan tersedia pada menu Sumber Lokasi; pada iOS menampilkan peringatan bahwa fitur RTK GNSS Mock Location hanya mendukung di AMM Maps versi Android.

## Cara Build & Install ke iPhone

### Opsi 1 — Langsung di Mac (Xcode 15+)
1. Ekstrak arsip `AMMMaps-iOS-v3.0.0.zip` dan buka **`AMMMaps.xcodeproj`** di Xcode.
2. Pilih target **`AMMMaps` → Signing & Capabilities → Team** (pilih akun Apple ID / Apple Developer Anda).
3. Sambungkan iPhone via kabel USB, pilih iPhone sebagai target run, lalu tekan **Run (`⌘R`)** (atau **Product → Archive** untuk ekspor `.ipa`).

### Opsi 2 — Build `.ipa` Otomatis via GitHub Actions (Tanpa Mac / Windows)
1. Upload isi folder `AMMMaps-iOS` ke repositori GitHub Anda.
2. Buka tab **Actions → Build AMM Maps iOS (.ipa) → Run workflow**.
3. Unduh artefak **`AMM-Maps-iOS-v3.0.0-unsigned.ipa`** dan install ke iPhone menggunakan **Sideloadly / AltStore / ESign / Apple Developer signing**.
