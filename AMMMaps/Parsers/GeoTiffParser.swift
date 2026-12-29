import CoreGraphics
import Foundation
import ImageIO
import UIKit

/// Native GeoTIFF / TIFF Raster parser using Apple ImageIO + raw binary TIFF IFD GeoKey tag parsing.
/// Reads ModelPixelScale (33550), ModelTiepoint (33922), ModelTransformation (34264),
/// GeoKeyDirectory (34735) for WGS84 & Indonesian UTM (EPSG:32646–32754), plus companion .tfw world files.
enum GeoTiffParser {
    struct ParsedGeoTiff {
        let transform: GeoPdfTransform
        let pixelWidth: Int
        let pixelHeight: Int
        let epsgCode: Int?
    }

    static func parse(url: URL, fallbackUtmZone: IndonesiaUtmZone = IndonesiaUtmCatalog.auto) -> ParsedGeoTiff {
        let (imgW, imgH) = readImageDimensions(url: url)
        let w = max(Double(imgW), 1000.0)
        let h = max(Double(imgH), 1000.0)

        // 1. Parse embedded GeoTIFF binary IFD tags
        if let data = try? Data(contentsOf: url),
           let geo = parseTiffGeoTags(data: data) {
            let epsg = geo.epsgCode ?? fallbackUtmZone.epsg
            if let transform = buildTransformFromGeoTags(
                geo: geo,
                width: w,
                height: h,
                epsgCode: epsg,
                fallbackUtmZone: fallbackUtmZone
            ) {
                return ParsedGeoTiff(transform: transform, pixelWidth: imgW, pixelHeight: imgH, epsgCode: epsg)
            }
        }

        // 2. Fallback: companion World File (.tfw / .tifw / .wld)
        let base = url.deletingPathExtension()
        for ext in ["tfw", "tifw", "wld"] {
            let wfURL = base.appendingPathExtension(ext)
            if let wfText = try? String(contentsOf: wfURL, encoding: .utf8),
               let t = buildTransformFromWorldFile(
                text: wfText,
                width: w,
                height: h,
                fallbackUtmZone: fallbackUtmZone
               ) {
                return ParsedGeoTiff(transform: t, pixelWidth: imgW, pixelHeight: imgH, epsgCode: fallbackUtmZone.epsg)
            }
        }

        // 3. Plain non-georeferenced TIFF (can still be viewed & calibrated with 2-Point Calibration)
        var unref = GeoPdfTransform.unreferenced(pageWidthPt: w, pageHeightPt: h)
        unref.standard = "TIFF Raster (Non-Georef)"
        unref.crsName = "TIFF Belum Tergeoreferensi (Kalibrasi 2-Titik)"
        return ParsedGeoTiff(transform: unref, pixelWidth: imgW, pixelHeight: imgH, epsgCode: nil)
    }

    /// Decodes a GeoTIFF/TIFF image efficiently at a target max dimension using ImageIO downsampling.
    static func renderImage(atPath path: String, maxDimension: CGFloat = 3200) -> UIImage? {
        let url = URL(fileURLWithPath: path)
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            return UIImage(contentsOfFile: path)
        }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: Int(maxDimension)
        ]
        if let cgImg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
            return UIImage(cgImage: cgImg)
        }
        if let cgFull = CGImageSourceCreateImageAtIndex(src, 0, nil) {
            return UIImage(cgImage: cgFull)
        }
        return UIImage(contentsOfFile: path)
    }

    private static func readImageDimensions(url: URL) -> (Int, Int) {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any] else {
            return (1000, 1000)
        }
        let w = (props[kCGImagePropertyPixelWidth] as? Int) ?? 1000
        let h = (props[kCGImagePropertyPixelHeight] as? Int) ?? 1000
        return (w, h)
    }

    // MARK: - Binary TIFF IFD Tag Parser

    private struct RawGeoTags {
        var pixelScale: [Double]?
        var tiepoints: [Double]?
        var modelTransform: [Double]?
        var epsgCode: Int?
    }

    private static func parseTiffGeoTags(data: Data) -> RawGeoTags? {
        guard data.count >= 16 else { return nil }
        let b0 = data[0], b1 = data[1]
        let le: Bool
        if b0 == 0x49 && b1 == 0x49 { le = true }       // "II"
        else if b0 == 0x4D && b1 == 0x4D { le = false } // "MM"
        else { return nil }

        let magic = readU16(data, 2, le)
        guard magic == 42 else { return nil } // Classic TIFF

        let ifdOffset = Int(readU32(data, 4, le))
        guard ifdOffset > 0, ifdOffset + 2 <= data.count else { return nil }

        let entryCount = Int(readU16(data, ifdOffset, le))
        var tags = RawGeoTags()

        for i in 0..<entryCount {
            let eOff = ifdOffset + 2 + i * 12
            guard eOff + 12 <= data.count else { break }
            let tagId = readU16(data, eOff, le)
            let fieldType = readU16(data, eOff + 2, le)
            let count = Int(readU32(data, eOff + 4, le))
            let valOffset = Int(readU32(data, eOff + 8, le))

            switch tagId {
            case 33550: // ModelPixelScaleTag (DOUBLE[3])
                if fieldType == 12 && count >= 2 {
                    tags.pixelScale = readDoubles(data, offset: valOffset, count: min(count, 3), le: le)
                }
            case 33922: // ModelTiepointTag (DOUBLE[6*n])
                if fieldType == 12 && count >= 6 {
                    tags.tiepoints = readDoubles(data, offset: valOffset, count: min(count, 24), le: le)
                }
            case 34264: // ModelTransformationTag (DOUBLE[16])
                if fieldType == 12 && count == 16 {
                    tags.modelTransform = readDoubles(data, offset: valOffset, count: 16, le: le)
                }
            case 34735: // GeoKeyDirectoryTag (SHORT[4*n])
                if fieldType == 3 && count >= 8 {
                    let shorts = readShorts(data, offset: valOffset, count: min(count, 256), le: le)
                    tags.epsgCode = extractEpsgFromGeoKeys(shorts)
                }
            default:
                break
            }
        }

        if tags.pixelScale == nil && tags.tiepoints == nil && tags.modelTransform == nil {
            return nil
        }
        return tags
    }

    private static func extractEpsgFromGeoKeys(_ keys: [UInt16]) -> Int? {
        guard keys.count >= 4 else { return nil }
        let numKeys = Int(keys[3])
        var projEpsg: Int?
        var geogEpsg: Int?
        for i in 0..<numKeys {
            let base = 4 + i * 4
            guard base + 3 < keys.count else { break }
            let keyId = keys[base]
            let tiffTagLoc = keys[base + 1]
            let val = Int(keys[base + 3])
            if tiffTagLoc == 0 {
                if keyId == 3072 && val > 0 && val != 32767 { projEpsg = val } // ProjectedCSTypeGeoKey
                if keyId == 2048 && val > 0 && val != 32767 { geogEpsg = val } // GeographicTypeGeoKey
            }
        }
        return projEpsg ?? geogEpsg
    }

    private static func buildTransformFromGeoTags(
        geo: RawGeoTags,
        width: Double,
        height: Double,
        epsgCode: Int?,
        fallbackUtmZone: IndonesiaUtmZone
    ) -> GeoPdfTransform? {
        func mapPixelToModel(px: Double, py: Double) -> (Double, Double)? {
            if let m = geo.modelTransform, m.count == 16 {
                let x = m[0] * px + m[1] * py + m[3]
                let y = m[4] * px + m[5] * py + m[7]
                return (x, y)
            }
            if let scale = geo.pixelScale, scale.count >= 2,
               let tp = geo.tiepoints, tp.count >= 6 {
                let ti = tp[0], tj = tp[1]
                let tx = tp[3], ty = tp[4]
                let x = tx + (px - ti) * scale[0]
                let y = ty - (py - tj) * scale[1]
                return (x, y)
            }
            return nil
        }

        let normCorners: [PagePoint] = [
            PagePoint(x: 0, y: 0),
            PagePoint(x: 1, y: 0),
            PagePoint(x: 1, y: 1),
            PagePoint(x: 0, y: 1)
        ]
        let pixCorners: [(Double, Double)] = [
            (0, 0), (width, 0), (width, height), (0, height)
        ]

        var geoCorners: [GeoPoint] = []
        let effEpsg = epsgCode ?? 0
        for (px, py) in pixCorners {
            guard let (mx, my) = mapPixelToModel(px: px, py: py),
                  let gp = GeoPackageParser.projectToWgs84(
                    x: mx,
                    y: my,
                    z: nil,
                    epsgCode: effEpsg,
                    fallbackUtmZone: fallbackUtmZone
                  ) else { return nil }
            geoCorners.append(gp)
        }

        let crsLabel = effEpsg > 0 ? "GeoTIFF (EPSG:\(effEpsg))" : "GeoTIFF (WGS 84)"
        return GeoPdfTransform.fromControlPoints(
            pagePoints: normCorners,
            geoPoints: geoCorners,
            standard: "GeoTIFF Raster",
            crsName: crsLabel,
            pageWidthPt: width,
            pageHeightPt: height,
            viewportRect: NormalizedRect(left: 0, top: 0, right: 1, bottom: 1)
        )
    }

    private static func buildTransformFromWorldFile(
        text: String,
        width: Double,
        height: Double,
        fallbackUtmZone: IndonesiaUtmZone
    ) -> GeoPdfTransform? {
        let nums = text.components(separatedBy: .newlines)
            .compactMap { Double($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard nums.count >= 6 else { return nil }
        let A = nums[0], D = nums[1], B = nums[2], E = nums[3], C = nums[4], F = nums[5]
        let normCorners: [PagePoint] = [
            PagePoint(x: 0, y: 0), PagePoint(x: 1, y: 0), PagePoint(x: 1, y: 1), PagePoint(x: 0, y: 1)
        ]
        let pixCorners: [(Double, Double)] = [(0, 0), (width, 0), (width, height), (0, height)]
        var geoCorners: [GeoPoint] = []
        let epsg = fallbackUtmZone.epsg ?? 0
        for (px, py) in pixCorners {
            let mx = A * px + B * py + C
            let my = D * px + E * py + F
            guard let gp = GeoPackageParser.projectToWgs84(x: mx, y: my, z: nil, epsgCode: epsg, fallbackUtmZone: fallbackUtmZone) else {
                return nil
            }
            geoCorners.append(gp)
        }
        return GeoPdfTransform.fromControlPoints(
            pagePoints: normCorners,
            geoPoints: geoCorners,
            standard: "TIFF + World File (.tfw)",
            crsName: "GeoTIFF (World File)",
            pageWidthPt: width,
            pageHeightPt: height,
            viewportRect: NormalizedRect(left: 0, top: 0, right: 1, bottom: 1)
        )
    }

    private static func readU16(_ d: Data, _ o: Int, _ le: Bool) -> UInt16 {
        le ? (UInt16(d[o]) | (UInt16(d[o + 1]) << 8)) : ((UInt16(d[o]) << 8) | UInt16(d[o + 1]))
    }

    private static func readU32(_ d: Data, _ o: Int, _ le: Bool) -> UInt32 {
        let b0 = UInt32(d[o]), b1 = UInt32(d[o + 1]), b2 = UInt32(d[o + 2]), b3 = UInt32(d[o + 3])
        return le ? (b0 | (b1 << 8) | (b2 << 16) | (b3 << 24)) : ((b0 << 24) | (b1 << 16) | (b2 << 8) | b3)
    }

    private static func readDoubles(_ d: Data, offset: Int, count: Int, le: Bool) -> [Double]? {
        guard offset >= 0, offset + count * 8 <= d.count else { return nil }
        var out: [Double] = []
        for i in 0..<count {
            let base = offset + i * 8
            var bits: UInt64 = 0
            if le {
                for j in 0..<8 { bits |= UInt64(d[base + j]) << (j * 8) }
            } else {
                for j in 0..<8 { bits = (bits << 8) | UInt64(d[base + j]) }
            }
            out.append(Double(bitPattern: bits))
        }
        return out
    }

    private static func readShorts(_ d: Data, offset: Int, count: Int, le: Bool) -> [UInt16] {
        guard offset >= 0, offset + count * 2 <= d.count else { return [] }
        var out: [UInt16] = []
        for i in 0..<count {
            out.append(readU16(d, offset + i * 2, le))
        }
        return out
    }
}
