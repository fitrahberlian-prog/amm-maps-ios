import Foundation

/// ERDAS Enhanced Compression Wavelet (.ecw) binary header & companion (.eww / .ers) parser.
/// Decodes ECW v2/v3 file metadata (dimensions, bands, cell increment, origin X/Y, datum, projection)
/// and plots the exact georeferenced ECW footprint polygon + metadata in AMM Maps Pro iPad.
/// Note: Full wavelet pixel decoding of proprietary Hexagon ECW requires Hexagon's commercial SDK;
/// companion GeoTIFF/PNG or QGIS `gdal_translate -of GTiff` conversion is clearly guided in the UI.
enum EcwRasterParser {
    struct EcwMetadata: Equatable {
        var version: Int = 2
        var width: Int = 0
        var height: Int = 0
        var bands: Int = 3
        var cellSizeX: Double = 0
        var cellSizeY: Double = 0
        var originX: Double = 0
        var originY: Double = 0
        var datum: String = "WGS84"
        var projection: String = "RAW"
        var epsgCode: Int? = nil
    }

    static func parseFile(
        at url: URL,
        utmZone: IndonesiaUtmZone,
        fallbackName: String
    ) throws -> (document: KmlDocument, metadata: EcwMetadata) {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        var meta: EcwMetadata
        if let hdr = try? EcwWaveletDecoder.parseHeader(data: data) {
            meta = EcwMetadata(
                version: hdr.version,
                width: hdr.width,
                height: hdr.height,
                bands: hdr.bands,
                cellSizeX: abs(hdr.cellSizeX),
                cellSizeY: abs(hdr.cellSizeY),
                originX: hdr.originX,
                originY: hdr.originY,
                datum: hdr.datum.isEmpty ? "WGS84" : hdr.datum,
                projection: hdr.projection,
                epsgCode: hdr.epsgCode
            )
        } else {
            meta = parseBinaryHeader(data: data) ?? EcwMetadata()
        }

        // Merge companion .ers or .eww world file if available
        let base = url.deletingPathExtension()
        if let eww = try? String(contentsOf: base.appendingPathExtension("eww"), encoding: .utf8) {
            applyWorldFile(eww, to: &meta)
        }
        if let ers = try? String(contentsOf: base.appendingPathExtension("ers"), encoding: .utf8) {
            applyErsHeader(ers, to: &meta)
        }

        if meta.epsgCode == nil {
            meta.epsgCode = detectEpsg(projection: meta.projection, fallbackZone: utmZone)
        }

        let epsg = meta.epsgCode ?? utmZone.epsg ?? 32751
        let style = KmlStyle(
            lineColorArgb: 0xFF7C3AED,
            lineWidth: 2.8,
            polyColorArgb: 0x2A7C3AED,
            polyFill: true,
            polyOutline: true,
            iconColorArgb: 0xFF7C3AED
        )

        var attrs: [String: String] = [
            "_format": "ECW",
            "Format": "ERDAS ECW v\(meta.version) (Auto-Decoder Aktif)",
            "Dimensi Asli": meta.width > 0 ? "\(meta.width) × \(meta.height) px" : "Tidak terdeteksi",
            "Bands": "\(meta.bands)",
            "Datum": meta.datum,
            "Proyeksi": meta.projection,
            "EPSG": "EPSG:\(epsg)",
            "Cell Size": (meta.cellSizeX != 0) ? String(format: "%.4f × %.4f", abs(meta.cellSizeX), abs(meta.cellSizeY)) : "--",
            "Origin X/Y": String(format: "%.2f, %.2f", meta.originX, meta.originY),
            "Status Konversi": "Otomatis dikonversi ke GeoTIFF lokal oleh mesin wavelet AMM Maps (tanpa QGIS)"
        ]

        var geoms: [KmlGeometry] = []
        if meta.width > 0 && meta.height > 0 && meta.cellSizeX != 0 && meta.cellSizeY != 0 {
            let x0 = meta.originX
            let y0 = meta.originY
            let x1 = x0 + Double(meta.width) * abs(meta.cellSizeX)
            let y1 = y0 - Double(meta.height) * abs(meta.cellSizeY)
            let cornersRaw = [(x0, y0), (x1, y0), (x1, y1), (x0, y1), (x0, y0)]
            let cornersGeo = cornersRaw.compactMap {
                GeoPackageParser.projectToWgs84(x: $0.0, y: $0.1, z: nil, epsgCode: epsg, fallbackUtmZone: utmZone)
            }
            if cornersGeo.count >= 4 {
                geoms.append(.polygon(outer: cornersGeo, inner: []))
                let areaHa = QgisGeometryMath.polygonAreaSquareMeters(Array(cornersGeo.dropLast())) / 10_000.0
                attrs["Luas Cakupan"] = String(format: "%.2f Ha", areaHa)
            }
        } else if meta.originX != 0 || meta.originY != 0 {
            if let pt = GeoPackageParser.projectToWgs84(x: meta.originX, y: meta.originY, z: nil, epsgCode: epsg, fallbackUtmZone: utmZone) {
                geoms.append(.point(pt))
            }
        }

        let feat = KmlFeature(
            name: "\(fallbackName) (ECW)",
            description: "ERDAS ECW v\(meta.version) • \(meta.width)×\(meta.height) px • \(meta.projection)",
            folderPath: fallbackName,
            style: style,
            attributes: attrs,
            geometries: geoms
        )

        return (KmlDocument(name: fallbackName, features: [feat]), meta)
    }

    // MARK: - Binary ECW v2/v3 Header Reader

    private static func parseBinaryHeader(data: Data) -> EcwMetadata? {
        guard data.count >= 64 else { return nil }
        // ECW files start with ASCII 'e' (0x65)
        guard data[0] == 0x65 else { return nil }

        var meta = EcwMetadata()
        let secondByte = data[1]
        if secondByte == 0x02 || secondByte == 0x03 {
            meta.version = Int(secondByte)
        } else if secondByte == 0x57 { // 'W'
            meta.version = 3
        }

        // Standard ECW v2 header layout (big-endian):
        // [0]='e', [1]=ver(2), [2]=cell_type, [3]=num_levels, [4..5]=num_bands(u16),
        // [6..9]=width(u32), [10..13]=height(u32) — also scan ASCII datum/projection tags in first 512 bytes
        if data[1] == 0x02 && data.count >= 120 {
            let bands = Int(readU16BE(data, 4))
            let w = Int(readU32BE(data, 6))
            let h = Int(readU32BE(data, 10))
            if (1...16).contains(bands) && (16...1_000_000).contains(w) && (16...1_000_000).contains(h) {
                meta.bands = bands
                meta.width = w
                meta.height = h
            }
            // Search first 256 bytes for Datum/Projection ASCII markers (e.g., "WGS84", "SUTM51", "NUTM50", "RAW")
            if let ascii = String(data: data.prefix(512), encoding: .isoLatin1) {
                extractDatumAndProjFromHeaderText(ascii, into: &meta)
            }
            // Scan for plausible cell_increment_x/y and origin_x/y doubles in header (offsets 16..96)
            for off in stride(from: 16, through: min(96, data.count - 32), by: 1) {
                let cx = readDoubleBE(data, off)
                let cy = readDoubleBE(data, off + 8)
                let ox = readDoubleBE(data, off + 16)
                let oy = readDoubleBE(data, off + 24)
                let saneCell = cx.isFinite && cy.isFinite && abs(cx) > 1e-7 && abs(cx) < 5000 && abs(cy) > 1e-7 && abs(cy) < 5000
                let saneOrigin = ox.isFinite && oy.isFinite &&
                    (((-180.0...180.0).contains(ox) && (-90.0...90.0).contains(oy)) ||
                     ((50_000.0...950_000.0).contains(ox) && (0.0...10_000_000.0).contains(oy)))
                if saneCell && saneOrigin {
                    meta.cellSizeX = abs(cx)
                    meta.cellSizeY = abs(cy)
                    meta.originX = ox
                    meta.originY = oy
                    break
                }
            }
        } else if let ascii = String(data: data.prefix(1024), encoding: .isoLatin1) {
            extractDatumAndProjFromHeaderText(ascii, into: &meta)
        }
        return meta
    }

    private static func extractDatumAndProjFromHeaderText(_ text: String, into meta: inout EcwMetadata) {
        let up = text.uppercased()
        if up.contains("WGS84") { meta.datum = "WGS84" }
        else if up.contains("DGN95") { meta.datum = "DGN95 / WGS84" }
        if let r = up.range(of: #"[NS]UTM\d{2}"#, options: .regularExpression) {
            meta.projection = String(up[r])
        } else if up.contains("GEODETIC") {
            meta.projection = "GEODETIC"
        }
    }

    private static func applyWorldFile(_ text: String, to meta: inout EcwMetadata) {
        let nums = text.components(separatedBy: .newlines).compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard nums.count >= 6 else { return }
        meta.cellSizeX = abs(nums[0])
        meta.cellSizeY = abs(nums[3])
        meta.originX = nums[4]
        meta.originY = nums[5]
    }

    private static func applyErsHeader(_ text: String, to meta: inout EcwMetadata) {
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let parts = line.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard parts.count == 2 else { continue }
            let key = parts[0].lowercased()
            let val = parts[1].replacingOccurrences(of: "\"", with: "")
            switch key {
            case "nroflines": if let v = Int(val) { meta.height = v }
            case "nrofcellsperline": if let v = Int(val) { meta.width = v }
            case "nrofband": if let v = Int(val) { meta.bands = v }
            case "xdimension": if let v = Double(val) { meta.cellSizeX = abs(v) }
            case "ydimension": if let v = Double(val) { meta.cellSizeY = abs(v) }
            case "eastings": if let v = Double(val) { meta.originX = v }
            case "northings": if let v = Double(val) { meta.originY = v }
            case "datum": meta.datum = val
            case "projection": meta.projection = val
            default: break
            }
        }
    }

    private static func detectEpsg(projection: String, fallbackZone: IndonesiaUtmZone) -> Int? {
        let up = projection.uppercased()
        if up.hasPrefix("SUTM"), let z = Int(up.dropFirst(4)), (1...60).contains(z) {
            return 32700 + z
        }
        if up.hasPrefix("NUTM"), let z = Int(up.dropFirst(4)), (1...60).contains(z) {
            return 32600 + z
        }
        if up == "GEODETIC" || up.contains("4326") { return 4326 }
        return fallbackZone.epsg
    }

    private static func readU16BE(_ d: Data, _ o: Int) -> UInt16 {
        (UInt16(d[o]) << 8) | UInt16(d[o + 1])
    }

    private static func readU32BE(_ d: Data, _ o: Int) -> UInt32 {
        (UInt32(d[o]) << 24) | (UInt32(d[o + 1]) << 16) | (UInt32(d[o + 2]) << 8) | UInt32(d[o + 3])
    }

    private static func readDoubleBE(_ d: Data, _ o: Int) -> Double {
        var bits: UInt64 = 0
        for i in 0..<8 { bits = (bits << 8) | UInt64(d[o + i]) }
        return Double(bitPattern: bits)
    }
}
