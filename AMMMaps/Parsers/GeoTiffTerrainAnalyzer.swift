import CoreGraphics
import Foundation
import ImageIO
import UIKit

/// Native QGIS-Style Raster Terrain Analysis Engine for AMM Maps Pro iPad (v4.1).
/// Extracts real elevation grids from GeoTIFF / DEM rasters (Float32, Int16, UInt16, or ImageIO grayscale fallback)
/// and performs:
/// 1. **Hillshade (Shaded Relief)** via Horn's 3×3 weighted finite-difference gradient (`azimuth`, `altitude`, `zFactor`)
/// 2. **Contour Lines (Garis Kontur)** via Marching Squares at custom intervals (`1m`, `2m`, `5m`, `10m`, `25m`, `50m`)
///    with bold Index Contours every 5th interval and elevation labels!
enum GeoTiffTerrainAnalyzer {
    struct ElevationGrid {
        let width: Int
        let height: Int
        let values: [Double]      // Row-major, NaN for NoData
        let minZ: Double
        let maxZ: Double
        let cellSizeMetersX: Double
        let cellSizeMetersY: Double
        let isRealDemElevation: Bool
    }

    struct ContourResult {
        let document: KmlDocument
        let lineCount: Int
        let minLevel: Double
        let maxLevel: Double
    }

    enum TerrainError: LocalizedError {
        case cannotReadRaster(String)
        var errorDescription: String? {
            switch self {
            case .cannotReadRaster(let msg): return msg
            }
        }
    }

    // MARK: - 1. Extract Elevation Grid from GeoTIFF

    static func loadElevationGrid(
        from map: PdfMapRecord,
        maxGridDim: Int = 360
    ) throws -> ElevationGrid {
        let url = URL(fileURLWithPath: map.filePath)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw TerrainError.cannotReadRaster("File GeoTIFF tidak ditemukan di penyimpanan.")
        }

        // Compute real meters per grid cell from GeoPdfTransform
        let totalMetersX = map.transform.metersPerNormX() ?? 1000.0
        let totalMetersY = totalMetersX * (map.transform.pageHeightPt / max(map.transform.pageWidthPt, 1.0))

        // First try reading raw uncompressed Float32 / Int16 / UInt16 TIFF DEM strips directly
        if let rawData = try? Data(contentsOf: url, options: .mappedIfSafe),
           let dem = tryDecodeUncompressedDemTiff(data: rawData, maxGridDim: maxGridDim, totalMetersX: totalMetersX, totalMetersY: totalMetersY) {
            return dem
        }

        // Fallback: Decode via Apple ImageIO (supports compressed Deflate/LZW/PackBits 16-bit & 8-bit TIFFs!)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw TerrainError.cannotReadRaster("Gagal membaca piksel GeoTIFF.")
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: maxGridDim,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
                ?? CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw TerrainError.cannotReadRaster("Gagal mendekode citra GeoTIFF untuk analisis terrain.")
        }

        let w = cgImg.width
        let h = cgImg.height
        guard w >= 4, h >= 4 else {
            throw TerrainError.cannotReadRaster("Resolusi GeoTIFF terlalu kecil (\(w)×\(h)).")
        }

        // Render into 16-bit grayscale buffer so 16-bit DEMs preserve full elevation precision
        var gray16 = [UInt16](repeating: 0, count: w * h)
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue | CGBitmapInfo.byteOrder16Little.rawValue)
        guard let ctx = CGContext(
            data: &gray16,
            width: w,
            height: h,
            bitsPerComponent: 16,
            bytesPerRow: w * 2,
            space: colorSpace,
            bitmapInfo: bitmapInfo.rawValue
        ) else {
            throw TerrainError.cannotReadRaster("Gagal membuat konteks grayscale 16-bit.")
        }
        ctx.draw(cgImg, in: CGRect(x: 0, y: 0, width: w, height: h))

        let is16Bit = cgImg.bitsPerComponent >= 16
        var values = [Double](repeating: 0, count: w * h)
        var minZ = Double.greatestFiniteMagnitude
        var maxZ = -Double.greatestFiniteMagnitude

        for i in 0..<(w * h) {
            let v: Double = is16Bit ? Double(gray16[i]) * 0.1 : Double(gray16[i]) / 257.0
            values[i] = v
            minZ = min(minZ, v)
            maxZ = max(maxZ, v)
        }
        if !minZ.isFinite || maxZ <= minZ { minZ = 0; maxZ = 100 }

        return ElevationGrid(
            width: w,
            height: h,
            values: values,
            minZ: minZ,
            maxZ: maxZ,
            cellSizeMetersX: max(0.1, totalMetersX / Double(w)),
            cellSizeMetersY: max(0.1, totalMetersY / Double(h)),
            isRealDemElevation: is16Bit
        )
    }

    // MARK: - 2. Horn's 3×3 Hillshade Relief Generator

    static func generateHillshade(
        from grid: ElevationGrid,
        azimuthDeg: Double = 315.0,
        altitudeDeg: Double = 45.0,
        zFactor: Double = 1.5
    ) -> UIImage? {
        let w = grid.width
        let h = grid.height
        guard w >= 3, h >= 3 else { return nil }

        let zenithRad = (90.0 - altitudeDeg) * .pi / 180.0
        let azimuthMath = (360.0 - azimuthDeg + 90.0).truncatingRemainder(dividingBy: 360.0)
        let azimuthRad = azimuthMath * .pi / 180.0
        let cosZenith = cos(zenithRad)
        let sinZenith = sin(zenithRad)
        let dx8 = 8.0 * grid.cellSizeMetersX
        let dy8 = 8.0 * grid.cellSizeMetersY

        // Auto-boost zFactor gently for normalized 8-bit grayscale imagery so relief looks crisp
        let effectiveZFactor = grid.isRealDemElevation ? zFactor : zFactor * max(1.0, (grid.cellSizeMetersX * 0.25))

        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        let vals = grid.values

        @inline(__always) func sample(_ r: Int, _ c: Int) -> Double {
            let rr = max(0, min(h - 1, r))
            let cc = max(0, min(w - 1, c))
            let v = vals[rr * w + cc]
            return v.isFinite ? v : grid.minZ
        }

        for r in 0..<h {
            for c in 0..<w {
                let a = sample(r - 1, c - 1), b = sample(r - 1, c), cc = sample(r - 1, c + 1)
                let d = sample(r, c - 1),                           f = sample(r, c + 1)
                let g = sample(r + 1, c - 1), hh = sample(r + 1, c), ii = sample(r + 1, c + 1)

                let dzdx = ((cc + 2.0 * f + ii) - (a + 2.0 * d + g)) / dx8
                let dzdy = ((g + 2.0 * hh + ii) - (a + 2.0 * b + cc)) / dy8

                let slopeRad = atan(effectiveZFactor * sqrt(dzdx * dzdx + dzdy * dzdy))
                let aspectRad: Double
                if dzdx != 0 {
                    var asp = atan2(dzdy, -dzdx)
                    if asp < 0 { asp += 2.0 * .pi }
                    aspectRad = asp
                } else if dzdy > 0 {
                    aspectRad = .pi / 2.0
                } else if dzdy < 0 {
                    aspectRad = 3.0 * .pi / 2.0
                } else {
                    aspectRad = 0
                }

                var shade = cosZenith * cos(slopeRad) + sinZenith * sin(slopeRad) * cos(azimuthRad - aspectRad)
                shade = min(max(shade, 0.0), 1.0)
                let lum = UInt8(min(max(Int((shade * 255.0).rounded()), 0), 255))
                let p = (r * w + c) * 4
                rgba[p] = lum
                rgba[p + 1] = lum
                rgba[p + 2] = lum
                rgba[p + 3] = 255
            }
        }

        let cs = CGColorSpaceCreateDeviceRGB()
        guard let provider = CGDataProvider(data: Data(rgba) as CFData),
              let cg = CGImage(
                width: w,
                height: h,
                bitsPerComponent: 8,
                bitsPerPixel: 32,
                bytesPerRow: w * 4,
                space: cs,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider,
                decode: nil,
                shouldInterpolate: true,
                intent: .defaultIntent
              ) else {
            return nil
        }
        return UIImage(cgImage: cg)
    }

    // MARK: - 3. Marching Squares Contour Generator (Garis Kontur)

    static func generateContours(
        from grid: ElevationGrid,
        transform: GeoPdfTransform,
        intervalMeters: Double,
        layerTitle: String
    ) -> ContourResult {
        let interval = max(0.25, intervalMeters)
        let startLevel = ceil(grid.minZ / interval) * interval
        let endLevel = floor(grid.maxZ / interval) * interval
        guard endLevel >= startLevel else {
            return ContourResult(document: KmlDocument(name: layerTitle, features: []), lineCount: 0, minLevel: grid.minZ, maxLevel: grid.maxZ)
        }

        // Cap level count to <= 60 so huge DEM ranges never freeze
        let rawCount = Int((endLevel - startLevel) / interval) + 1
        let effInterval = rawCount > 60 ? ceil((endLevel - startLevel) / 50.0) : interval

        let w = grid.width
        let h = grid.height
        let vals = grid.values
        let wDenom = Double(max(w - 1, 1))
        let hDenom = Double(max(h - 1, 1))

        var features: [KmlFeature] = []
        var totalSegments = 0

        var level = ceil(grid.minZ / effInterval) * effInterval
        var levelIdx = 0

        while level <= endLevel + 1e-6 && levelIdx < 70 {
            let isIndex = (Int((level / effInterval).rounded()) % 5 == 0)
            var rawSegs: [((Double, Double), (Double, Double))] = []

            for r in 0..<(h - 1) {
                let row0 = r * w
                let row1 = (r + 1) * w
                for c in 0..<(w - 1) {
                    let zTL = vals[row0 + c]
                    let zTR = vals[row0 + c + 1]
                    let zBR = vals[row1 + c + 1]
                    let zBL = vals[row1 + c]
                    guard zTL.isFinite, zTR.isFinite, zBR.isFinite, zBL.isFinite else { continue }

                    var mask = 0
                    if zTL >= level { mask |= 8 }
                    if zTR >= level { mask |= 4 }
                    if zBR >= level { mask |= 2 }
                    if zBL >= level { mask |= 1 }
                    if mask == 0 || mask == 15 { continue }

                    func interp(_ a: Double, _ b: Double) -> Double {
                        let d = b - a
                        if abs(d) < 1e-9 { return 0.5 }
                        return min(max((level - a) / d, 0.0), 1.0)
                    }

                    let x0 = Double(c), y0 = Double(r)
                    let top = (x0 + interp(zTL, zTR), y0)
                    let right = (x0 + 1.0, y0 + interp(zTR, zBR))
                    let bottom = (x0 + interp(zBL, zBR), y0 + 1.0)
                    let left = (x0, y0 + interp(zTL, zBL))

                    switch mask {
                    case 1, 14: rawSegs.append((left, bottom))
                    case 2, 13: rawSegs.append((bottom, right))
                    case 3, 12: rawSegs.append((left, right))
                    case 4, 11: rawSegs.append((top, right))
                    case 5:
                        rawSegs.append((left, top))
                        rawSegs.append((bottom, right))
                    case 6, 9: rawSegs.append((top, bottom))
                    case 7, 8: rawSegs.append((left, top))
                    case 10:
                        rawSegs.append((left, bottom))
                        rawSegs.append((top, right))
                    default: break
                    }
                }
            }

            // Stitch contiguous segments into clean polylines
            let chains = stitchSegments(rawSegs)
            let lineColor: UInt32 = isIndex ? 0xFFB45309 : 0xCC92400E
            let lineWidth: CGFloat = isIndex ? 2.4 : 1.2

            for chain in chains where chain.count >= 2 {
                // Convert grid (col, row) -> normalized page -> WGS84 GeoPoint
                let step = chain.count > 120 ? 2 : 1
                var geoLine: [GeoPoint] = []
                for pi in stride(from: 0, to: chain.count, by: step) {
                    let pt = chain[pi]
                    let nx = pt.0 / wDenom
                    let ny = pt.1 / hDenom
                    if let gp = transform.pageToGeo(x: nx, y: ny) {
                        geoLine.append(GeoPoint(latitude: gp.latitude, longitude: gp.longitude, altitude: level))
                    }
                }
                if let lastPt = chain.last,
                   let gp = transform.pageToGeo(x: lastPt.0 / wDenom, y: lastPt.1 / hDenom),
                   geoLine.last != gp {
                    geoLine.append(GeoPoint(latitude: gp.latitude, longitude: gp.longitude, altitude: level))
                }
                guard geoLine.count >= 2 else { continue }

                let lvlText = effInterval >= 1.0 ? String(format: "%.0fm", level) : String(format: "%.1fm", level)
                features.append(KmlFeature(
                    name: lvlText,
                    description: isIndex ? "Kontur Indeks • Elevasi \(lvlText)" : "Garis Kontur • Elevasi \(lvlText)",
                    folderPath: layerTitle,
                    style: KmlStyle(lineColorArgb: lineColor, lineWidth: lineWidth, polyColorArgb: 0x00000000, polyFill: false, polyOutline: true, iconColorArgb: lineColor),
                    attributes: [
                        "ELEV": String(format: "%.2f", level),
                        "INTERVAL": String(format: "%.2f m", effInterval),
                        "_isIndexContour": isIndex ? "true" : "false",
                        "_format": "DEM Contour"
                    ],
                    geometries: [.lineString(geoLine)]
                ))
                totalSegments += 1
            }

            level += effInterval
            levelIdx += 1
        }

        return ContourResult(
            document: KmlDocument(name: layerTitle, features: features),
            lineCount: totalSegments,
            minLevel: startLevel,
            maxLevel: endLevel
        )
    }

    private static func stitchSegments(_ segs: [((Double, Double), (Double, Double))]) -> [[(Double, Double)]] {
        guard !segs.isEmpty else { return [] }
        struct Key: Hashable {
            let x: Int
            let y: Int
            init(_ p: (Double, Double)) {
                self.x = Int((p.0 * 100.0).rounded())
                self.y = Int((p.1 * 100.0).rounded())
            }
        }

        var adj: [Key: [Int]] = [:]
        adj.reserveCapacity(segs.count * 2)
        for (i, s) in segs.enumerated() {
            adj[Key(s.0), default: []].append(i)
            adj[Key(s.1), default: []].append(i)
        }

        var used = [Bool](repeating: false, count: segs.count)
        var chains: [[(Double, Double)]] = []

        for i in 0..<segs.count {
            if used[i] { continue }
            used[i] = true
            var chain: [(Double, Double)] = [segs[i].0, segs[i].1]

            // Extend forward
            while true {
                let tailKey = Key(chain.last!)
                guard let candidates = adj[tailKey] else { break }
                var extended = false
                for ci in candidates where !used[ci] {
                    used[ci] = true
                    let s = segs[ci]
                    if Key(s.0) == tailKey { chain.append(s.1) } else { chain.append(s.0) }
                    extended = true
                    break
                }
                if !extended { break }
            }

            // Extend backward
            while true {
                let headKey = Key(chain.first!)
                guard let candidates = adj[headKey] else { break }
                var extended = false
                for ci in candidates where !used[ci] {
                    used[ci] = true
                    let s = segs[ci]
                    if Key(s.0) == headKey { chain.insert(s.1, at: 0) } else { chain.insert(s.0, at: 0) }
                    extended = true
                    break
                }
                if !extended { break }
            }

            chains.append(chain)
        }
        return chains
    }

    // MARK: - Uncompressed Binary Float32 / Int16 / UInt16 GeoTIFF DEM Direct Reader

    private static func tryDecodeUncompressedDemTiff(
        data: Data,
        maxGridDim: Int,
        totalMetersX: Double,
        totalMetersY: Double
    ) -> ElevationGrid? {
        guard data.count >= 16 else { return nil }
        let le: Bool
        if data[0] == 0x49 && data[1] == 0x49 { le = true }
        else if data[0] == 0x4D && data[1] == 0x4D { le = false }
        else { return nil }
        guard readU16(data, 2, le) == 42 else { return nil }
        let ifdOff = Int(readU32(data, 4, le))
        guard ifdOff > 0, ifdOff + 2 <= data.count else { return nil }

        let count = Int(readU16(data, ifdOff, le))
        var imgW = 0, imgH = 0, bitsPerSample = 8, compression = 1, spp = 1, sampleFormat = 1, rowsPerStrip = 0
        var stripOffsets: [Int] = []
        var noDataVal: Double? = nil

        for i in 0..<count {
            let e = ifdOff + 2 + i * 12
            guard e + 12 <= data.count else { break }
            let tag = readU16(data, e, le)
            let ftype = readU16(data, e + 2, le)
            let cnt = Int(readU32(data, e + 4, le))
            let rawVal = readU32(data, e + 8, le)

            func scalarInt() -> Int {
                if ftype == 3 && cnt == 1 { return Int(readU16(data, e + 8, le)) }
                return Int(rawVal)
            }

            switch tag {
            case 256: imgW = scalarInt()
            case 257: imgH = scalarInt()
            case 258: if cnt == 1 { bitsPerSample = scalarInt() }
            case 259: compression = scalarInt()
            case 277: spp = scalarInt()
            case 278: rowsPerStrip = scalarInt()
            case 339: if cnt == 1 { sampleFormat = scalarInt() }
            case 273:
                if cnt == 1 {
                    stripOffsets = [Int(rawVal)]
                } else {
                    let off = Int(rawVal)
                    let elemSz = (ftype == 3) ? 2 : 4
                    if off + cnt * elemSz <= data.count {
                        for k in 0..<cnt {
                            stripOffsets.append(ftype == 3 ? Int(readU16(data, off + k * 2, le)) : Int(readU32(data, off + k * 4, le)))
                        }
                    }
                }
            case 42113: // GDAL_NODATA ASCII
                let off = Int(rawVal)
                if cnt > 0 && off + cnt <= data.count {
                    let s = (String(data: data.subdata(in: off..<(off + cnt)), encoding: .ascii) ?? "").trimmingCharacters(in: .controlCharacters.union(.whitespaces))
                    noDataVal = Double(s)
                }
            default: break
            }
        }

        // Only handle single-band uncompressed Float32 (32-bit, sampleFormat=3) or Int16/UInt16 (16-bit) DEMs here
        guard compression == 1, spp == 1, imgW >= 4, imgH >= 4, !stripOffsets.isEmpty else { return nil }
        guard (bitsPerSample == 32 && sampleFormat == 3) || bitsPerSample == 16 else { return nil }

        let effRowsPerStrip = rowsPerStrip > 0 ? rowsPerStrip : imgH
        let bytesPerSample = bitsPerSample / 8
        let strideStep = max(1, max(imgW, imgH) / maxGridDim)
        let outW = max(4, imgW / strideStep)
        let outH = max(4, imgH / strideStep)

        var values = [Double](repeating: .nan, count: outW * outH)
        var minZ = Double.greatestFiniteMagnitude
        var maxZ = -Double.greatestFiniteMagnitude

        for gy in 0..<outH {
            let srcY = min(imgH - 1, gy * strideStep)
            let stripIdx = srcY / effRowsPerStrip
            guard stripIdx < stripOffsets.count else { continue }
            let rowInStrip = srcY % effRowsPerStrip
            let rowBase = stripOffsets[stripIdx] + rowInStrip * imgW * bytesPerSample

            for gx in 0..<outW {
                let srcX = min(imgW - 1, gx * strideStep)
                let p = rowBase + srcX * bytesPerSample
                guard p + bytesPerSample <= data.count else { continue }

                let v: Double
                if bitsPerSample == 32 && sampleFormat == 3 {
                    v = Double(Float(bitPattern: readU32(data, p, le)))
                } else if sampleFormat == 2 {
                    v = Double(Int16(bitPattern: readU16(data, p, le)))
                } else {
                    v = Double(readU16(data, p, le))
                }
                if !v.isFinite || abs(v) > 1e6 || (noDataVal != nil && abs(v - noDataVal!) < 1e-4) {
                    continue
                }
                values[gy * outW + gx] = v
                minZ = min(minZ, v)
                maxZ = max(maxZ, v)
            }
        }

        guard minZ.isFinite, maxZ > minZ else { return nil }
        return ElevationGrid(
            width: outW,
            height: outH,
            values: values,
            minZ: minZ,
            maxZ: maxZ,
            cellSizeMetersX: max(0.1, totalMetersX / Double(outW)),
            cellSizeMetersY: max(0.1, totalMetersY / Double(outH)),
            isRealDemElevation: true
        )
    }

    private static func readU16(_ d: Data, _ o: Int, _ le: Bool) -> UInt16 {
        le ? (UInt16(d[o]) | (UInt16(d[o + 1]) << 8)) : ((UInt16(d[o]) << 8) | UInt16(d[o + 1]))
    }

    private static func readU32(_ d: Data, _ o: Int, _ le: Bool) -> UInt32 {
        let b0 = UInt32(d[o]), b1 = UInt32(d[o + 1]), b2 = UInt32(d[o + 2]), b3 = UInt32(d[o + 3])
        return le ? (b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)) : ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
    }
}
