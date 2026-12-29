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
            "User-Agent": "AMM-Maps-iOS/5.1.0 (PT Antareja Mahada Makmur; contact@ammm.co.id)"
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
