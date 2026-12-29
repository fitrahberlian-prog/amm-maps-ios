import Foundation

/// Unified 3D Mining Data Structures for SceneKit + Metal Visualization on iPad Pro GIS.
/// Supports Maptek Vulcan (.00t, .bmf) and GEOVIA Surpac (.str, .dtm, .mdl).

struct Vec3D: Codable, Equatable {
    var x: Double
    var y: Double
    var z: Double
}

struct TriIndex: Codable, Equatable {
    var a: Int
    var b: Int
    var c: Int
}

struct Polyline3D: Identifiable, Equatable {
    let id = UUID()
    var stringId: Int
    var points: [Vec3D]
    var label: String
}

/// 3D Triangulated Wireframe / Solid Surface (Vulcan .00t, Surpac .dtm, Surpac .str).
struct Mining3DMesh: Equatable {
    var title: String
    var sourceFormat: String       // "Vulcan .00t", "Surpac .dtm", "Surpac .str"
    var vertices: [Vec3D]          // Local / UTM (Easting, Northing, RL)
    var triangles: [TriIndex]      // 0-based indices into vertices
    var polylines: [Polyline3D]    // Optional 3D strings (Surpac .str)
    var minBound: Vec3D
    var maxBound: Vec3D
    var surfaceArea3D: Double
    var metadata: [String: String]
}

/// Single numeric or categorical block attribute column for 3D Block Models (.bmf / .mdl).
struct BlockModelVariable: Identifiable, Equatable {
    var id: String { name }
    var name: String
    var isCategorical: Bool
    var numericValues: [Double]    // Parallel to blocks array (NaN if missing/categorical)
    var stringValues: [String]     // Parallel to blocks array (for rock/lithology/code)
    var minVal: Double
    var maxVal: Double
    var distinctCategories: [String]
}

/// Single 3D voxel block (centroid + edge dimensions in UTM/local meters).
struct Mining3DBlock: Equatable {
    var cx: Double
    var cy: Double
    var cz: Double
    var dx: Double
    var dy: Double
    var dz: Double
}

/// Full 3D Block Model (Maptek Vulcan .bmf TBMS2.0 / Classic & GEOVIA Surpac .mdl v3/v4).
struct Mining3DBlockModel: Equatable {
    var title: String
    var sourceFormat: String       // "Vulcan .bmf (TBMS2.0)", "Vulcan .bmf (Classic)", "Surpac .mdl v4.0"
    var totalBlockCount: Int       // Original count in file before any display decimation
    var blocks: [Mining3DBlock]    // Decoded blocks (subsampled cleanly if > 45,000 for 60fps mobile)
    var variables: [BlockModelVariable]
    var minBound: Vec3D
    var maxBound: Vec3D
    var totalVolume: Double
    var utmZone: IndonesiaUtmZone
    var metadata: [String: String]

    var defaultVariableName: String {
        let preferred = ["ni", "fe", "au", "cu", "grade", "ore", "rock", "lith", "lit", "zone", "sg", "density"]
        for pref in preferred {
            if let found = variables.first(where: { $0.name.lowercased().contains(pref) }) {
                return found.name
            }
        }
        return variables.first?.name ?? ""
    }
}

enum Mining3DModel: Identifiable, Equatable {
    case mesh(id: String, layerId: String, mesh: Mining3DMesh)
    case blockModel(id: String, layerId: String, model: Mining3DBlockModel)

    var id: String {
        switch self {
        case .mesh(let id, _, _): return id
        case .blockModel(let id, _, _): return id
        }
    }

    var layerId: String {
        switch self {
        case .mesh(_, let lid, _): return lid
        case .blockModel(_, let lid, _): return lid
        }
    }

    var title: String {
        switch self {
        case .mesh(_, _, let m): return m.title
        case .blockModel(_, _, let b): return b.title
        }
    }

    var subtitle: String {
        switch self {
        case .mesh(_, _, let m):
            if !m.triangles.isEmpty {
                return "\(m.sourceFormat) • \(m.vertices.count) vertex • \(m.triangles.count) segitiga"
            }
            return "\(m.sourceFormat) • \(m.polylines.count) string • \(m.vertices.count) titik"
        case .blockModel(_, _, let b):
            return "\(b.sourceFormat) • \(b.totalBlockCount) blok • \(b.variables.count) variabel"
        }
    }
}

/// Thread-safe in-memory cache of parsed 3D mining models keyed by KmlLayerRecord.id
/// so 2D map layers open instantaneously in the interactive SceneKit 3D Viewer.
final class Mining3DLayerStore {
    static let shared = Mining3DLayerStore()
    private let lock = NSLock()
    private var modelsByLayerId: [String: Mining3DModel] = [:]

    private init() {}

    func set(_ model: Mining3DModel, forLayerId layerId: String) {
        lock.lock()
        modelsByLayerId[layerId] = model
        lock.unlock()
    }

    func model(forLayerId layerId: String) -> Mining3DModel? {
        lock.lock()
        defer { lock.unlock() }
        return modelsByLayerId[layerId]
    }

    func remove(forLayerId layerId: String) {
        lock.lock()
        modelsByLayerId.removeValue(forKey: layerId)
        lock.unlock()
    }

    func allModels() -> [Mining3DModel] {
        lock.lock()
        defer { lock.unlock() }
        return Array(modelsByLayerId.values)
    }
}
