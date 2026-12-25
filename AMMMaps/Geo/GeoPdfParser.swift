import CoreGraphics
import Foundation

/// Native iOS CoreGraphics GeoPDF metadata parser.
/// Supports both ISO 32000-1 Geospatial PDF (/VP -> /Measure -> /GPTS, /BBox, /LPTS, /GCS)
/// and TerraGo GeoPDF (/LGIDict -> /Registration, /Projection) with zero external dependencies.
enum GeoPdfParser {

    struct ParseResult {
        let transform: GeoPdfTransform
        let pageCount: Int
    }

    static func parse(url: URL) -> ParseResult {
        guard let doc = CGPDFDocument(url as CFURL),
              let page = doc.page(at: 1) else {
            return ParseResult(transform: .unreferenced(pageWidthPt: 612, pageHeightPt: 792), pageCount: 1)
        }

        let mediaBox = page.getBoxRect(.mediaBox)
        let cropBox = page.getBoxRect(.cropBox)
        let pageBox = cropBox.isEmpty ? mediaBox : cropBox
        let pageW = Double(max(pageBox.width, 1))
        let pageH = Double(max(pageBox.height, 1))
        let pageCount = max(doc.numberOfPages, 1)

        guard let pageDict = page.dictionary else {
            return ParseResult(transform: .unreferenced(pageWidthPt: pageW, pageHeightPt: pageH), pageCount: pageCount)
        }

        // 1. Try ISO 32000-1 /VP (Viewports)
        if let iso = parseIsoViewports(pageDict: pageDict, pageBox: pageBox) {
            return ParseResult(transform: iso, pageCount: pageCount)
        }

        // 2. Try TerraGo /LGIDict
        if let lgi = parseTerraGoLgi(pageDict: pageDict, pageBox: pageBox) {
            return ParseResult(transform: lgi, pageCount: pageCount)
        }

        return ParseResult(transform: .unreferenced(pageWidthPt: pageW, pageHeightPt: pageH), pageCount: pageCount)
    }

    // MARK: - ISO 32000-1 (/VP -> /Measure -> /GPTS)

    private static func parseIsoViewports(pageDict: CGPDFDictionaryRef, pageBox: CGRect) -> GeoPdfTransform? {
        var vpArray: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(pageDict, "VP", &vpArray), let vps = vpArray else { return nil }

        let count = CGPDFArrayGetCount(vps)
        var best: GeoPdfTransform?

        for i in 0..<count {
            var vpDict: CGPDFDictionaryRef?
            guard CGPDFArrayGetDictionary(vps, i, &vpDict), let vp = vpDict else { continue }
            var measureDict: CGPDFDictionaryRef?
            guard CGPDFDictionaryGetDictionary(vp, "Measure", &measureDict), let measure = measureDict else { continue }

            let gpts = readDoubleArray(dict: measure, key: "GPTS")
            guard gpts.count >= 6 else { continue }

            let bbox = readDoubleArray(dict: vp, key: "BBox")
            let vpRect: NormalizedRect
            if bbox.count == 4 {
                let xMin = min(bbox[0], bbox[2])
                let xMax = max(bbox[0], bbox[2])
                let yMin = min(bbox[1], bbox[3])
                let yMax = max(bbox[1], bbox[3])
                let normLeft = (xMin - Double(pageBox.minX)) / Double(pageBox.width)
                let normRight = (xMax - Double(pageBox.minX)) / Double(pageBox.width)
                let normTop = (Double(pageBox.maxY) - yMax) / Double(pageBox.height)
                let normBottom = (Double(pageBox.maxY) - yMin) / Double(pageBox.height)
                vpRect = NormalizedRect(
                    left: min(max(normLeft, 0), 1),
                    top: min(max(normTop, 0), 1),
                    right: min(max(normRight, 0), 1),
                    bottom: min(max(normBottom, 0), 1)
                )
            } else {
                vpRect = NormalizedRect(left: 0, top: 0, right: 1, bottom: 1)
            }

            let lptsRaw = readDoubleArray(dict: measure, key: "LPTS")
            let lpts: [Double] = lptsRaw.count == gpts.count ? lptsRaw : [0, 1, 0, 0, 1, 0, 1, 1]
            let ptCount = min(gpts.count, lpts.count) / 2
            guard ptCount >= 3 else { continue }

            var pagePts: [PagePoint] = []
            var geoPts: [GeoPoint] = []
            for k in 0..<ptCount {
                let lx = lpts[k * 2]
                let ly = lpts[k * 2 + 1]
                // LPTS (0,0) = lower-left of BBox, (1,1) = upper-right of BBox
                let normX = vpRect.left + lx * vpRect.width
                let normY = vpRect.bottom - ly * vpRect.height
                let lat = gpts[k * 2]
                let lon = gpts[k * 2 + 1]
                if (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lon) {
                    pagePts.append(PagePoint(x: normX, y: normY))
                    geoPts.append(GeoPoint(latitude: lat, longitude: lon))
                }
            }

            let crsName = extractCrsName(measureDict: measure)
            if let candidate = GeoPdfTransform.fromControlPoints(
                pagePoints: pagePts,
                geoPoints: geoPts,
                standard: "ISO 32000 GeoPDF",
                crsName: crsName,
                pageWidthPt: Double(pageBox.width),
                pageHeightPt: Double(pageBox.height),
                viewportRect: vpRect
            ) {
                if best == nil || candidate.viewportRect.area > best!.viewportRect.area {
                    best = candidate
                }
            }
        }
        return best
    }

    // MARK: - TerraGo GeoPDF (/LGIDict)

    private static func parseTerraGoLgi(pageDict: CGPDFDictionaryRef, pageBox: CGRect) -> GeoPdfTransform? {
        var lgiDicts: [CGPDFDictionaryRef] = []
        var singleDict: CGPDFDictionaryRef?
        if CGPDFDictionaryGetDictionary(pageDict, "LGIDict", &singleDict), let d = singleDict {
            lgiDicts.append(d)
        } else {
            var arr: CGPDFArrayRef?
            if CGPDFDictionaryGetArray(pageDict, "LGIDict", &arr), let a = arr {
                for i in 0..<CGPDFArrayGetCount(a) {
                    var d: CGPDFDictionaryRef?
                    if CGPDFArrayGetDictionary(a, i, &d), let dict = d {
                        lgiDicts.append(dict)
                    }
                }
            }
        }

        for lgi in lgiDicts {
            var regArr: CGPDFArrayRef?
            guard CGPDFDictionaryGetArray(lgi, "Registration", &regArr), let reg = regArr else { continue }
            var pagePts: [PagePoint] = []
            var geoPts: [GeoPoint] = []

            let projInfo = extractLgiProjection(lgiDict: lgi)

            for i in 0..<CGPDFArrayGetCount(reg) {
                var pairArr: CGPDFArrayRef?
                guard CGPDFArrayGetArray(reg, i, &pairArr), let pair = pairArr,
                      CGPDFArrayGetCount(pair) >= 4 else { continue }
                let pxPt = readDouble(array: pair, index: 0) ?? 0
                let pyPt = readDouble(array: pair, index: 1) ?? 0
                let gx = readDouble(array: pair, index: 2) ?? 0
                let gy = readDouble(array: pair, index: 3) ?? 0

                let normX = (pxPt - Double(pageBox.minX)) / Double(pageBox.width)
                let normY = (Double(pageBox.maxY) - pyPt) / Double(pageBox.height)

                if let geo = convertLgiCoord(gx: gx, gy: gy, proj: projInfo) {
                    pagePts.append(PagePoint(x: normX, y: normY))
                    geoPts.append(geo)
                }
            }

            if let tf = GeoPdfTransform.fromControlPoints(
                pagePoints: pagePts,
                geoPoints: geoPts,
                standard: "TerraGo GeoPDF (LGIDict)",
                crsName: projInfo.label,
                pageWidthPt: Double(pageBox.width),
                pageHeightPt: Double(pageBox.height),
                viewportRect: NormalizedRect(left: 0, top: 0, right: 1, bottom: 1)
            ) {
                return tf
            }
        }
        return nil
    }

    private struct LgiProj {
        var label: String
        var utmZone: Int?
        var isSouthern: Bool
        var isWebMercator: Bool
    }

    private static func extractLgiProjection(lgiDict: CGPDFDictionaryRef) -> LgiProj {
        var projDict: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(lgiDict, "Projection", &projDict), let p = projDict else {
            return LgiProj(label: "WGS 84", utmZone: nil, isSouthern: true, isWebMercator: false)
        }
        let desc = readString(dict: p, key: "Description") ?? readString(dict: p, key: "ProjectionType") ?? "WGS 84"
        let upper = desc.uppercased()
        if upper.contains("MERCATOR") && (upper.contains("3857") || upper.contains("WEB") || upper.contains("AUXILIARY")) {
            return LgiProj(label: desc, utmZone: nil, isSouthern: false, isWebMercator: true)
        }
        var zone: Int? = nil
        if let zStr = readString(dict: p, key: "Zone"), let zInt = Int(zStr) {
            zone = zInt
        } else if let zDbl = readDouble(dict: p, key: "Zone") {
            zone = Int(zDbl)
        }
        let hemiStr = (readString(dict: p, key: "Hemisphere") ?? "").uppercased()
        let isSouth = hemiStr.hasPrefix("S") || upper.contains("SOUTH") || upper.contains("S)")
        return LgiProj(label: desc, utmZone: zone, isSouthern: isSouth, isWebMercator: false)
    }

    private static func convertLgiCoord(gx: Double, gy: Double, proj: LgiProj) -> GeoPoint? {
        if (-180.0...180.0).contains(gx), (-90.0...90.0).contains(gy) {
            return GeoPoint(latitude: gy, longitude: gx)
        }
        if proj.isWebMercator {
            return ProjectionMath.webMercatorToWgs84(x: gx, y: gy)
        }
        if let z = proj.utmZone, (1...60).contains(z) {
            return ProjectionMath.utmToWgs84(easting: gx, northing: gy, zone: z, isSouthern: proj.isSouthern)
        }
        return nil
    }

    private static func extractCrsName(measureDict: CGPDFDictionaryRef) -> String {
        var gcsDict: CGPDFDictionaryRef?
        guard CGPDFDictionaryGetDictionary(measureDict, "GCS", &gcsDict), let gcs = gcsDict else {
            return "WGS 84 / Geographic"
        }
        if let wkt = readString(dict: gcs, key: "WKT") {
            if let range = wkt.range(of: #"(?:PROJCS|GEOGCS)\["([^"]+)""#, options: .regularExpression) {
                let sub = String(wkt[range])
                if let firstQ = sub.firstIndex(of: "\""), let lastQ = sub.lastIndex(of: "\""), firstQ < lastQ {
                    return String(sub[sub.index(after: firstQ)..<lastQ])
                }
            }
        }
        if let epsg = readDouble(dict: gcs, key: "EPSG") {
            return "EPSG:\(Int(epsg))"
        }
        return "WGS 84 / GeoPDF"
    }

    // MARK: - CGPDF Low-Level Helpers

    private static func readDoubleArray(dict: CGPDFDictionaryRef, key: String) -> [Double] {
        var arr: CGPDFArrayRef?
        guard CGPDFDictionaryGetArray(dict, key, &arr), let a = arr else { return [] }
        var out: [Double] = []
        let count = CGPDFArrayGetCount(a)
        out.reserveCapacity(count)
        for i in 0..<count {
            if let v = readDouble(array: a, index: i) { out.append(v) }
        }
        return out
    }

    private static func readDouble(array: CGPDFArrayRef, index: Int) -> Double? {
        var num: CGPDFReal = 0
        if CGPDFArrayGetNumber(array, index, &num) { return Double(num) }
        var strRef: CGPDFStringRef?
        if CGPDFArrayGetString(array, index, &strRef), let sRef = strRef,
           let cfStr = CGPDFStringCopyTextString(sRef) {
            return Double((cfStr as String).trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    private static func readDouble(dict: CGPDFDictionaryRef, key: String) -> Double? {
        var num: CGPDFReal = 0
        if CGPDFDictionaryGetNumber(dict, key, &num) { return Double(num) }
        if let s = readString(dict: dict, key: key) { return Double(s) }
        return nil
    }

    private static func readString(dict: CGPDFDictionaryRef, key: String) -> String? {
        var strRef: CGPDFStringRef?
        if CGPDFDictionaryGetString(dict, key, &strRef), let sRef = strRef,
           let cfStr = CGPDFStringCopyTextString(sRef) {
            return cfStr as String
        }
        var namePtr: UnsafePointer<Int8>?
        if CGPDFDictionaryGetName(dict, key, &namePtr), let ptr = namePtr {
            return String(cString: ptr)
        }
        return nil
    }
}
