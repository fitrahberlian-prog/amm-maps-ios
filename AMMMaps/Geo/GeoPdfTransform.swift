import Foundation

/// Affine transformation mapping normalized PDF page coordinates (0..1, 0..1)
/// to WGS84 geographic coordinates (latitude, longitude).
struct GeoPdfTransform: Codable, Equatable {
    var isGeoreferenced: Bool
    var standard: String
    var crsName: String
    var pageWidthPt: Double
    var pageHeightPt: Double
    var viewportRect: NormalizedRect
    // lat = a0 + a1 * x + a2 * y
    var a0: Double
    var a1: Double
    var a2: Double
    // lon = b0 + b1 * x + b2 * y
    var b0: Double
    var b1: Double
    var b2: Double
    var minLat: Double
    var maxLat: Double
    var minLon: Double
    var maxLon: Double

    func pageToGeo(x: Double, y: Double) -> GeoPoint? {
        guard isGeoreferenced else { return nil }
        let lat = a0 + a1 * x + a2 * y
        let lon = b0 + b1 * x + b2 * y
        guard lat.isFinite, lon.isFinite, (-90.0...90.0).contains(lat), (-180.0...180.0).contains(lon) else {
            return nil
        }
        return GeoPoint(latitude: lat, longitude: lon)
    }

    func geoToPage(lat: Double, lon: Double) -> PagePoint? {
        guard isGeoreferenced else { return nil }
        let det = a1 * b2 - a2 * b1
        guard abs(det) > 1e-18 else { return nil }
        let dLat = lat - a0
        let dLon = lon - b0
        let x = (dLat * b2 - a2 * dLon) / det
        let y = (a1 * dLon - dLat * b1) / det
        guard x.isFinite, y.isFinite else { return nil }
        return PagePoint(x: x, y: y)
    }

    func centerGeo() -> GeoPoint? {
        guard isGeoreferenced else { return nil }
        return pageToGeo(
            x: (viewportRect.left + viewportRect.right) / 2.0,
            y: (viewportRect.top + viewportRect.bottom) / 2.0
        )
    }

    func metersPerNormX() -> Double? {
        guard isGeoreferenced,
              let left = pageToGeo(x: viewportRect.left, y: (viewportRect.top + viewportRect.bottom) / 2.0),
              let right = pageToGeo(x: viewportRect.right, y: (viewportRect.top + viewportRect.bottom) / 2.0),
              viewportRect.width > 1e-6 else { return nil }
        return GeoMath.distanceMeters(left, right) / viewportRect.width
    }

    static func unreferenced(pageWidthPt: Double, pageHeightPt: Double) -> GeoPdfTransform {
        GeoPdfTransform(
            isGeoreferenced: false,
            standard: "Non-Georef PDF",
            crsName: "Belum Tergeoreferensi",
            pageWidthPt: pageWidthPt,
            pageHeightPt: pageHeightPt,
            viewportRect: NormalizedRect(left: 0, top: 0, right: 1, bottom: 1),
            a0: 0, a1: 0, a2: 0, b0: 0, b1: 0, b2: 0,
            minLat: 0, maxLat: 0, minLon: 0, maxLon: 0
        )
    }

    static func osmDefault() -> GeoPdfTransform {
        GeoPdfTransform(
            isGeoreferenced: true,
            standard: "OpenStreetMap / XYZ Slippy Tiles",
            crsName: "WGS 84 / Web Mercator (EPSG:3857)",
            pageWidthPt: 1000,
            pageHeightPt: 1000,
            viewportRect: NormalizedRect(left: 0, top: 0, right: 1, bottom: 1),
            a0: 0, a1: 0, a2: 0, b0: 0, b1: 0, b2: 0,
            minLat: -85.0, maxLat: 85.0, minLon: -180.0, maxLon: 180.0
        )
    }

    static func fromControlPoints(
        pagePoints: [PagePoint],
        geoPoints: [GeoPoint],
        standard: String,
        crsName: String,
        pageWidthPt: Double,
        pageHeightPt: Double,
        viewportRect: NormalizedRect
    ) -> GeoPdfTransform? {
        let n = min(pagePoints.count, geoPoints.count)
        guard n >= 3 else { return nil }

        // Least-squares normal equations for 3 unknowns (c0, c1, c2)
        var ata = Array(repeating: Array(repeating: 0.0, count: 3), count: 3)
        var atLat = Array(repeating: 0.0, count: 3)
        var atLon = Array(repeating: 0.0, count: 3)

        for i in 0..<n {
            let v = [1.0, pagePoints[i].x, pagePoints[i].y]
            let lat = geoPoints[i].latitude
            let lon = geoPoints[i].longitude
            for r in 0..<3 {
                atLat[r] += v[r] * lat
                atLon[r] += v[r] * lon
                for c in 0..<3 {
                    ata[r][c] += v[r] * v[c]
                }
            }
        }

        guard let latCoeffs = solve3x3(ata, atLat),
              let lonCoeffs = solve3x3(ata, atLon) else { return nil }

        let det = latCoeffs[1] * lonCoeffs[2] - latCoeffs[2] * lonCoeffs[1]
        guard abs(det) > 1e-18 else { return nil }

        let lats = geoPoints.prefix(n).map { $0.latitude }
        let lons = geoPoints.prefix(n).map { $0.longitude }

        return GeoPdfTransform(
            isGeoreferenced: true,
            standard: standard,
            crsName: crsName,
            pageWidthPt: pageWidthPt,
            pageHeightPt: pageHeightPt,
            viewportRect: viewportRect,
            a0: latCoeffs[0], a1: latCoeffs[1], a2: latCoeffs[2],
            b0: lonCoeffs[0], b1: lonCoeffs[1], b2: lonCoeffs[2],
            minLat: lats.min() ?? 0, maxLat: lats.max() ?? 0,
            minLon: lons.min() ?? 0, maxLon: lons.max() ?? 0
        )
    }

    static func fromTwoPointCalibration(
        p1Page: PagePoint, p1Geo: GeoPoint,
        p2Page: PagePoint, p2Geo: GeoPoint,
        pageWidthPt: Double, pageHeightPt: Double
    ) -> GeoPdfTransform? {
        let dx = p2Page.x - p1Page.x
        let dy = p2Page.y - p1Page.y
        guard abs(dx) > 0.02, abs(dy) > 0.02 else { return nil }

        let b1 = (p2Geo.longitude - p1Geo.longitude) / dx
        let a2 = (p2Geo.latitude - p1Geo.latitude) / dy
        guard abs(b1) > 1e-9, abs(a2) > 1e-9 else { return nil }

        let b0 = p1Geo.longitude - b1 * p1Page.x
        let a0 = p1Geo.latitude - a2 * p1Page.y

        let c1 = GeoPoint(latitude: a0, longitude: b0)
        let c2 = GeoPoint(latitude: a0 + a2, longitude: b0 + b1)

        return GeoPdfTransform(
            isGeoreferenced: true,
            standard: "Kalibrasi Manual 2-Titik",
            crsName: "WGS 84 (Kalibrasi Manual)",
            pageWidthPt: pageWidthPt,
            pageHeightPt: pageHeightPt,
            viewportRect: NormalizedRect(left: 0, top: 0, right: 1, bottom: 1),
            a0: a0, a1: 0.0, a2: a2,
            b0: b0, b1: b1, b2: 0.0,
            minLat: min(c1.latitude, c2.latitude),
            maxLat: max(c1.latitude, c2.latitude),
            minLon: min(c1.longitude, c2.longitude),
            maxLon: max(c1.longitude, c2.longitude)
        )
    }

    private static func solve3x3(_ mat: [[Double]], _ rhs: [Double]) -> [Double]? {
        var a = mat
        var b = rhs
        for col in 0..<3 {
            var pivot = col
            for row in (col + 1)..<3 {
                if abs(a[row][col]) > abs(a[pivot][col]) { pivot = row }
            }
            if abs(a[pivot][col]) < 1e-18 { return nil }
            a.swapAt(col, pivot)
            b.swapAt(col, pivot)
            let div = a[col][col]
            for c in col..<3 { a[col][c] /= div }
            b[col] /= div
            for row in 0..<3 where row != col {
                let factor = a[row][col]
                for c in col..<3 { a[row][c] -= factor * a[col][c] }
                b[row] -= factor * b[col]
            }
        }
        return b
    }
}
