import CoreGraphics
import Foundation

struct KmlStyle: Equatable {
    var lineColorArgb: UInt32 = 0xFF1D4ED8
    var lineWidth: CGFloat = 3.0
    var polyColorArgb: UInt32 = 0x441D4ED8
    var polyFill: Bool = true
    var polyOutline: Bool = true
    var iconColorArgb: UInt32 = 0xFFE53935
    var iconHref: String? = nil
}

enum KmlGeometry: Equatable {
    case point(GeoPoint)
    case lineString([GeoPoint])
    case polygon(outer: [GeoPoint], inner: [[GeoPoint]])
}

struct KmlFeature: Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var description: String
    var folderPath: String = ""
    var style: KmlStyle = KmlStyle()
    var attributes: [String: String] = [:]
    var geometries: [KmlGeometry] = []
    var photoRelativePath: String? = nil
    var timestampMs: Double? = nil

    var isPurePoint: Bool {
        !geometries.isEmpty && geometries.allSatisfy {
            if case .point = $0 { return true }
            return false
        }
    }

    func primaryGeoPoint() -> GeoPoint? {
        for g in geometries {
            switch g {
            case .point(let p): return p
            case .lineString(let pts): if let first = pts.first { return first }
            case .polygon(let outer, _): if let first = outer.first { return first }
            }
        }
        return nil
    }
}

struct KmlDocument: Equatable {
    var name: String
    var features: [KmlFeature]
}
