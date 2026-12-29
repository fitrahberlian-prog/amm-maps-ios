import Combine
import Foundation
import UIKit

/// Asynchronous Slippy XYZ tile downloader & two-tier (RAM + Disk) offline cache
/// for OpenStreetMap, OpenTopoMap, and Esri World Imagery satellite tiles.
final class OsmTileManager: ObservableObject {
    static let shared = OsmTileManager()

    @Published private(set) var revision: Int = 0

    private let memoryCache = NSCache<NSString, UIImage>()
    private let diskRoot: URL
    private let session: URLSession
    private let queue = DispatchQueue(label: "com.geofield.maps.osmtiles", attributes: .concurrent)
    private var inFlight = Set<String>()
    private let lock = NSLock()
    private var pendingBump = false

    private init() {
        memoryCache.countLimit = 280
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        diskRoot = caches.appendingPathComponent("osm_tiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: diskRoot, withIntermediateDirectories: true)

        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 12
        config.timeoutIntervalForResource = 20
        config.httpMaximumConnectionsPerHost = 6
        config.httpAdditionalHeaders = [
            "User-Agent": "AMM-Maps-iOS/5.0.0 (PT Antareja Mahada Makmur; contact@ammm.co.id)"
        ]
        session = URLSession(configuration: config)
    }

    func tile(style: OsmBasemapStyle, z: Int, x: Int, y: Int) -> UIImage? {
        let maxIndex = 1 << z
        guard y >= 0, y < maxIndex else { return nil }
        let wrappedX = ((x % maxIndex) + maxIndex) % maxIndex
        let key = "\(style.rawValue)/\(z)/\(wrappedX)/\(y)"
        let nsKey = key as NSString

        if let cached = memoryCache.object(forKey: nsKey) {
            return cached
        }

        let fileURL = diskURL(style: style, z: z, x: wrappedX, y: y)
        if let data = try? Data(contentsOf: fileURL), let img = UIImage(data: data) {
            memoryCache.setObject(img, forKey: nsKey)
            return img
        }

        fetchTileIfNeeded(key: key, style: style, z: z, x: wrappedX, y: y, diskURL: fileURL)
        return nil
    }

    func clearCache() {
        memoryCache.removeAllObjects()
        try? FileManager.default.removeItem(at: diskRoot)
        try? FileManager.default.createDirectory(at: diskRoot, withIntermediateDirectories: true)
        bumpRevision()
    }

    func getCacheSizeBytes() -> Int64 {
        guard let enumerator = FileManager.default.enumerator(at: diskRoot, includingPropertiesForKeys: [.fileSizeKey]) else {
            return 0
        }
        var total: Int64 = 0
        for case let fileURL as URL in enumerator {
            if let sz = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                total += Int64(sz)
            }
        }
        return total
    }

    func downloadRegionTiles(
        style: OsmBasemapStyle,
        center: GeoPoint,
        radiusDegrees: Double = 0.022,
        minZoom: Int = 12,
        maxZoom: Int = 16,
        onProgress: @escaping (OfflineCacheProgress) -> Void
    ) async -> Int {
        let zMin = max(8, min(minZoom, style.maxZoom))
        let zMax = max(zMin, min(maxZoom, style.maxZoom))
        var tasks: [(Int, Int, Int)] = []
        for z in zMin...zMax {
            let n = 1 << z
            let (px1, py1) = ProjectionMath.latLonToWorldPixel(lat: center.latitude + radiusDegrees, lon: center.longitude - radiusDegrees, zoom: Double(z))
            let (px2, py2) = ProjectionMath.latLonToWorldPixel(lat: center.latitude - radiusDegrees, lon: center.longitude + radiusDegrees, zoom: Double(z))
            let xStart = max(0, min(n - 1, Int(floor(min(px1, px2) / ProjectionMath.tileSize))))
            let xEnd = max(0, min(n - 1, Int(floor(max(px1, px2) / ProjectionMath.tileSize))))
            let yStart = max(0, min(n - 1, Int(floor(min(py1, py2) / ProjectionMath.tileSize))))
            let yEnd = max(0, min(n - 1, Int(floor(max(py1, py2) / ProjectionMath.tileSize))))
            for x in xStart...xEnd {
                for y in yStart...yEnd {
                    tasks.append((z, x, y))
                    if tasks.count >= 450 { break }
                }
                if tasks.count >= 450 { break }
            }
            if tasks.count >= 450 { break }
        }

        await MainActor.run {
            onProgress(OfflineCacheProgress(isRunning: true, done: 0, total: tasks.count))
        }
        var done = 0
        var saved = 0
        for (z, x, y) in tasks {
            let f = diskURL(style: style, z: z, x: x, y: y)
            if FileManager.default.fileExists(atPath: f.path) {
                saved += 1
            } else if let url = style.tileURL(z: z, x: x, y: y) {
                var req = URLRequest(url: url)
                req.setValue("AMM-Maps-iOS/5.0.0 (PT Antareja Mahada Makmur)", forHTTPHeaderField: "User-Agent")
                if let (data, resp) = try? await session.data(for: req),
                   let http = resp as? HTTPURLResponse,
                   (200...299).contains(http.statusCode),
                   let img = UIImage(data: data) {
                    memoryCache.setObject(img, forKey: "\(style.rawValue)/\(z)/\(x)/\(y)" as NSString)
                    try? FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try? data.write(to: f, options: .atomic)
                    saved += 1
                }
            }
            done += 1
            if done % 5 == 0 || done == tasks.count {
                let dSnap = done
                let tSnap = tasks.count
                await MainActor.run {
                    onProgress(OfflineCacheProgress(isRunning: dSnap < tSnap, done: dSnap, total: tSnap))
                }
            }
        }
        bumpRevision()
        return saved
    }

    private func diskURL(style: OsmBasemapStyle, z: Int, x: Int, y: Int) -> URL {
        diskRoot
            .appendingPathComponent(style.rawValue, isDirectory: true)
            .appendingPathComponent("\(z)", isDirectory: true)
            .appendingPathComponent("\(x)", isDirectory: true)
            .appendingPathComponent("\(y).png")
    }

    private func fetchTileIfNeeded(
        key: String,
        style: OsmBasemapStyle,
        z: Int,
        x: Int,
        y: Int,
        diskURL: URL
    ) {
        lock.lock()
        if inFlight.contains(key) {
            lock.unlock()
            return
        }
        inFlight.insert(key)
        lock.unlock()

        guard let url = style.tileURL(z: z, x: x, y: y) else {
            removeInFlight(key)
            return
        }

        var req = URLRequest(url: url)
        req.setValue("AMM-Maps-iOS/3.0 (PT Antareja Mahada Makmur)", forHTTPHeaderField: "User-Agent")

        let task = session.dataTask(with: req) { [weak self] data, response, error in
            guard let self else { return }
            defer { self.removeInFlight(key) }

            guard error == nil,
                  let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let data,
                  let img = UIImage(data: data) else {
                return
            }

            self.memoryCache.setObject(img, forKey: key as NSString)
            try? FileManager.default.createDirectory(
                at: diskURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try? data.write(to: diskURL, options: .atomic)
            self.bumpRevision()
        }
        task.resume()
    }

    private func removeInFlight(_ key: String) {
        lock.lock()
        inFlight.remove(key)
        lock.unlock()
    }

    private func bumpRevision() {
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.pendingBump else { return }
            self.pendingBump = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { [weak self] in
                guard let self else { return }
                self.pendingBump = false
                self.revision &+= 1
            }
        }
    }
}
