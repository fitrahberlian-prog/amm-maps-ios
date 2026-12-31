import Combine
import CoreLocation
import CoreMotion
import Foundation
import UIKit

// MARK: - WGS84 <-> UTM Indonesia (46N-54S) & Geo Utilities for Apple Watch

struct WatchUtmCoord: Equatable {
    let zone: Int
    let isSouthern: Bool
    let easting: Double
    let northing: Double

    var zoneLabel: String { "\(zone)\(isSouthern ? "S" : "N")" }
}

enum WatchGeoMath {
    private static let a = 6378137.0
    private static let f = 1.0 / 298.257223563
    private static let e2 = f * (2.0 - f)
    private static let ep2 = e2 / (1.0 - e2)
    private static let k0 = 0.9996

    static func parsePreferredZone(_ zoneId: String) -> (zone: Int, isSouthern: Bool)? {
        let up = zoneId.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard up != "AUTO", up.count >= 2 else { return nil }
        let last = up.last!
        guard last == "N" || last == "S" else { return nil }
        guard let z = Int(up.dropLast()), (1...60).contains(z) else { return nil }
        return (z, last == "S")
    }

    static func wgs84ToUtm(lat: Double, lon: Double, forcedZoneId: String = "AUTO") -> WatchUtmCoord {
        let pref = parsePreferredZone(forcedZoneId)
        let zone = pref?.zone ?? max(1, min(60, Int(floor((lon + 180.0) / 6.0)) + 1))
        let isSouth = pref?.isSouthern ?? (lat < 0.0)

        let latRad = lat * .pi / 180.0
        let lonRad = lon * .pi / 180.0
        let lonOrigin = Double((zone - 1) * 6 - 180 + 3) * .pi / 180.0

        let sinLat = sin(latRad)
        let cosLat = cos(latRad)
        let tanLat = tan(latRad)

        let n = a / sqrt(1.0 - e2 * sinLat * sinLat)
        let t = tanLat * tanLat
        let c = ep2 * cosLat * cosLat
        let aa = cosLat * (lonRad - lonOrigin)

        let m = a * (
            (1.0 - e2 / 4.0 - 3.0 * e2 * e2 / 64.0 - 5.0 * e2 * e2 * e2 / 256.0) * latRad
            - (3.0 * e2 / 8.0 + 3.0 * e2 * e2 / 32.0 + 45.0 * e2 * e2 * e2 / 1024.0) * sin(2.0 * latRad)
            + (15.0 * e2 * e2 / 256.0 + 45.0 * e2 * e2 * e2 / 1024.0) * sin(4.0 * latRad)
            - (35.0 * e2 * e2 * e2 / 3072.0) * sin(6.0 * latRad)
        )

        let easting = k0 * n * (
            aa
            + (1.0 - t + c) * pow(aa, 3) / 6.0
            + (5.0 - 18.0 * t + t * t + 72.0 * c - 58.0 * ep2) * pow(aa, 5) / 120.0
        ) + 500000.0

        var northing = k0 * (
            m + n * tanLat * (
                aa * aa / 2.0
                + (5.0 - t + 9.0 * c + 4.0 * c * c) * pow(aa, 4) / 24.0
                + (61.0 - 58.0 * t + t * t + 600.0 * c - 330.0 * ep2) * pow(aa, 6) / 720.0
            )
        )
        if isSouth {
            northing += 10000000.0
        }
        return WatchUtmCoord(zone: zone, isSouthern: isSouth, easting: easting, northing: northing)
    }

    static func formatUtmLines(lat: Double, lon: Double, zoneId: String = "AUTO") -> (String, String) {
        let u = wgs84ToUtm(lat: lat, lon: lon, forcedZoneId: zoneId)
        return ("UTM \(u.zoneLabel)", String(format: "%.0fE  %.0fN", u.easting, u.northing))
    }

    static func formatDecimalLines(lat: Double, lon: Double) -> (String, String) {
        ("WGS 84 (DD)", String(format: "%.5f, %.5f", lat, lon))
    }

    static func distanceMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6371000.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let aVal = sin(dLat / 2) * sin(dLat / 2)
            + cos(lat1 * .pi / 180.0) * cos(lat2 * .pi / 180.0) * sin(dLon / 2) * sin(dLon / 2)
        return 2.0 * r * atan2(sqrt(aVal), sqrt(max(0.0, 1.0 - aVal)))
    }

    static func bearingDegrees(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let p1 = lat1 * .pi / 180.0
        let p2 = lat2 * .pi / 180.0
        let dl = (lon2 - lon1) * .pi / 180.0
        let y = sin(dl) * cos(p2)
        let x = cos(p1) * sin(p2) - sin(p1) * cos(p2) * cos(dl)
        let deg = atan2(y, x) * 180.0 / .pi
        return (deg.truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0)
    }

    static func cardinalDirection(_ bearingDeg: Double) -> String {
        let dirs = ["U", "TL", "T", "TG", "S", "BD", "B", "BL"]
        let norm = (bearingDeg.truncatingRemainder(dividingBy: 360.0) + 360.0).truncatingRemainder(dividingBy: 360.0)
        let idx = Int(((norm + 22.5) / 45.0).rounded(.down)) % 8
        return dirs[idx]
    }

    static func formatDistance(_ meters: Double) -> String {
        if meters < 1000.0 {
            return String(format: "%.1f m", meters)
        } else {
            return String(format: "%.2f km", meters / 1000.0)
        }
    }
}

// MARK: - Web Mercator Projection for OSM Slippy Tiles on Apple Watch

enum WatchMercator {
    static let tileSize: Double = 256.0

    static func latLonToWorldPx(lat: Double, lon: Double, zoom: Double) -> (x: Double, y: Double) {
        let clampedLat = max(-85.05112878, min(85.05112878, lat))
        let scale = tileSize * pow(2.0, zoom)
        let x = (lon + 180.0) / 360.0 * scale
        let latRad = clampedLat * .pi / 180.0
        let y = (1.0 - log(tan(latRad) + 1.0 / cos(latRad)) / .pi) / 2.0 * scale
        return (x, y)
    }

    static func worldPxToLatLon(wx: Double, wy: Double, zoom: Double) -> (lat: Double, lon: Double) {
        let scale = tileSize * pow(2.0, zoom)
        let lon = wx / scale * 360.0 - 180.0
        let n = .pi - 2.0 * .pi * wy / scale
        let lat = 180.0 / .pi * atan(0.5 * (exp(n) - exp(-n)))
        return (max(-85.05112878, min(85.05112878, lat)), max(-180.0, min(180.0, lon)))
    }
}

// MARK: - Elevation Calibrator (Apple Watch GPS + Barometer Fusion)

enum WatchElevationSource: Equatable {
    case none
    case gpsOnly
    case barometerOnly
    case gpsBarometerCalibrated

    var shortLabel: String {
        switch self {
        case .none: return "—"
        case .gpsOnly: return "GPS"
        case .barometerOnly: return "Baro"
        case .gpsBarometerCalibrated: return "Baro+GPS"
        }
    }
}

struct WatchElevationSnapshot: Equatable {
    var elevationMeters: Double? = nil
    var pressureHpa: Double? = nil
    var source: WatchElevationSource = .none
    var barometerSupported: Bool = CMAltimeter.isRelativeAltitudeAvailable()
}

struct WatchGpsFix: Equatable {
    let latitude: Double
    let longitude: Double
    let altitude: Double?
    let accuracyMeters: Double
    let timestamp: Date
}

final class WatchElevationCalibrator {
    private var lastGpsAltitude: Double? = nil
    private var lastRelativeAlt: Double? = nil
    private var baseCalibrationOffset: Double? = nil
    private var lastPressureHpa: Double? = nil
    let barometerSupported: Bool = CMAltimeter.isRelativeAltitudeAvailable()

    func updateGps(altitude: Double?, verticalAccuracy: Double) -> WatchElevationSnapshot {
        if let alt = altitude, alt.isFinite, verticalAccuracy >= 0, verticalAccuracy < 60 {
            lastGpsAltitude = alt
            if let rel = lastRelativeAlt {
                let targetOffset = alt - rel
                if let prev = baseCalibrationOffset {
                    let alpha = verticalAccuracy < 12 ? 0.25 : 0.12
                    baseCalibrationOffset = prev + alpha * (targetOffset - prev)
                } else {
                    baseCalibrationOffset = targetOffset
                }
            }
        }
        return snapshot()
    }

    func updateBarometer(relativeAltitude: Double, pressureKpa: Double) -> WatchElevationSnapshot {
        lastRelativeAlt = relativeAltitude
        lastPressureHpa = pressureKpa * 10.0
        if baseCalibrationOffset == nil, let gpsAlt = lastGpsAltitude {
            baseCalibrationOffset = gpsAlt - relativeAltitude
        }
        return snapshot()
    }

    func snapshot() -> WatchElevationSnapshot {
        if let rel = lastRelativeAlt, let offset = baseCalibrationOffset {
            return WatchElevationSnapshot(
                elevationMeters: rel + offset,
                pressureHpa: lastPressureHpa,
                source: .gpsBarometerCalibrated,
                barometerSupported: barometerSupported
            )
        }
        if let gpsAlt = lastGpsAltitude {
            return WatchElevationSnapshot(
                elevationMeters: gpsAlt,
                pressureHpa: lastPressureHpa,
                source: .gpsOnly,
                barometerSupported: barometerSupported
            )
        }
        if let p = lastPressureHpa {
            let approx = 44330.0 * (1.0 - pow(p / 1013.25, 0.1903))
            return WatchElevationSnapshot(
                elevationMeters: approx,
                pressureHpa: p,
                source: .barometerOnly,
                barometerSupported: barometerSupported
            )
        }
        return WatchElevationSnapshot(barometerSupported: barometerSupported)
    }
}

// MARK: - Apple Watch GPS, Compass & Barometer Manager

final class WatchLocationCompassManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var authorizationStatus: CLAuthorizationStatus
    @Published private(set) var gpsFix: WatchGpsFix? = nil
    @Published private(set) var elevation: WatchElevationSnapshot = WatchElevationSnapshot()
    @Published private(set) var azimuthDeg: Double? = nil
    @Published private(set) var isAcquiringSingleFix: Bool = false

    private let locationManager = CLLocationManager()
    private let altimeter = CMAltimeter()
    private let motionManager = CMMotionManager()
    private let calibrator = WatchElevationCalibrator()
    private var gpsActive = false
    private var compassActive = false
    private var baroActive = false
    private var singleFixTimeoutWork: DispatchWorkItem?

    var hasLocationPermission: Bool {
        authorizationStatus == .authorizedWhenInUse || authorizationStatus == .authorizedAlways
    }

    override init() {
        self.authorizationStatus = locationManager.authorizationStatus
        super.init()
        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = 2.0
    }

    func requestPermission() {
        locationManager.requestWhenInUseAuthorization()
    }

    func seedLastKnownLocation() {
        if let loc = locationManager.location {
            applyLocation(loc)
        }
    }

    func startGps() {
        guard hasLocationPermission else { return }
        if !gpsActive {
            gpsActive = true
            locationManager.desiredAccuracy = kCLLocationAccuracyBest
            locationManager.distanceFilter = 2.0
            locationManager.startUpdatingLocation()
        }
        startBarometer()
    }

    func stopGps() {
        if gpsActive {
            gpsActive = false
            locationManager.stopUpdatingLocation()
        }
        cancelSingleFixTimer()
    }

    func requestSingleFix(timeoutSec: TimeInterval = 15.0) {
        guard hasLocationPermission else { return }
        isAcquiringSingleFix = true
        startBarometer()
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.requestLocation()

        cancelSingleFixTimer()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.isAcquiringSingleFix = false
            if !self.gpsActive {
                self.stopBarometer()
            }
        }
        singleFixTimeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timeoutSec, execute: work)
    }

    private func cancelSingleFixTimer() {
        singleFixTimeoutWork?.cancel()
        singleFixTimeoutWork = nil
        isAcquiringSingleFix = false
    }

    func startCompass() {
        guard motionManager.isDeviceMotionAvailable, !compassActive else { return }
        let frames = CMMotionManager.availableAttitudeReferenceFrames()
        let frame: CMAttitudeReferenceFrame
        if frames.contains(.xTrueNorthZVertical) {
            frame = .xTrueNorthZVertical
        } else if frames.contains(.xMagneticNorthZVertical) {
            frame = .xMagneticNorthZVertical
        } else {
            return
        }
        compassActive = true
        motionManager.deviceMotionUpdateInterval = 0.2
        motionManager.startDeviceMotionUpdates(using: frame, to: .main) { [weak self] motion, _ in
            guard let self, let m = motion else { return }
            let h = m.heading
            if h >= 0, h.isFinite {
                self.azimuthDeg = h
            }
        }
    }

    func stopCompass() {
        if compassActive {
            compassActive = false
            motionManager.stopDeviceMotionUpdates()
        }
    }

    func startBarometer() {
        guard CMAltimeter.isRelativeAltitudeAvailable(), !baroActive else { return }
        baroActive = true
        altimeter.startRelativeAltitudeUpdates(to: .main) { [weak self] data, _ in
            guard let self, let d = data else { return }
            self.elevation = self.calibrator.updateBarometer(
                relativeAltitude: d.relativeAltitude.doubleValue,
                pressureKpa: d.pressure.doubleValue
            )
        }
    }

    func stopBarometer() {
        if baroActive {
            baroActive = false
            altimeter.stopRelativeAltitudeUpdates()
        }
    }

    private func applyLocation(_ loc: CLLocation) {
        let validAlt: Double? = (loc.verticalAccuracy >= 0 && loc.altitude.isFinite) ? loc.altitude : nil
        let snap = calibrator.updateGps(altitude: validAlt, verticalAccuracy: loc.verticalAccuracy)
        elevation = snap
        if azimuthDeg == nil, loc.course >= 0, loc.speed > 0.5, loc.course.isFinite {
            azimuthDeg = loc.course
        }
        gpsFix = WatchGpsFix(
            latitude: loc.coordinate.latitude,
            longitude: loc.coordinate.longitude,
            altitude: snap.elevationMeters ?? validAlt,
            accuracyMeters: max(0, loc.horizontalAccuracy),
            timestamp: loc.timestamp
        )
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        DispatchQueue.main.async {
            self.authorizationStatus = manager.authorizationStatus
            if self.hasLocationPermission {
                self.seedLastKnownLocation()
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        DispatchQueue.main.async {
            self.applyLocation(loc)
            if self.isAcquiringSingleFix {
                self.cancelSingleFixTimer()
                if !self.gpsActive {
                    self.stopBarometer()
                }
            }
        }
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        DispatchQueue.main.async {
            if self.isAcquiringSingleFix {
                self.cancelSingleFixTimer()
                if !self.gpsActive {
                    self.stopBarometer()
                }
            }
        }
    }
}

// MARK: - OpenStreetMap Tile Store with Memory + Disk Cache for Apple Watch

final class WatchOsmTileStore {
    private let memCache = NSCache<NSString, UIImage>()
    private var inFlight = Set<String>()
    private let lock = NSLock()
    private let cacheDir: URL

    init() {
        memCache.countLimit = 48
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        cacheDir = caches.appendingPathComponent("amm_watch_osm_tiles", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
    }

    func memoryCached(z: Int, x: Int, y: Int) -> UIImage? {
        memCache.object(forKey: "\(z)_\(x)_\(y)" as NSString)
    }

    func loadTile(z: Int, x: Int, y: Int, completion: @escaping () -> Void) {
        let key = "\(z)_\(x)_\(y)"
        if memCache.object(forKey: key as NSString) != nil { return }

        lock.lock()
        if inFlight.contains(key) {
            lock.unlock()
            return
        }
        inFlight.insert(key)
        lock.unlock()

        let fileUrl = cacheDir.appendingPathComponent("\(key).png")
        if let data = try? Data(contentsOf: fileUrl), let img = UIImage(data: data) {
            memCache.setObject(img, forKey: key as NSString)
            finish(key: key, completion: completion)
            return
        }

        guard let url = URL(string: "https://tile.openstreetmap.org/\(z)/\(x)/\(y).png") else {
            finish(key: key, completion: nil)
            return
        }

        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("AMMMapsWatch/6.2 (PT Antareja Mahada Makmur)", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, _ in
            guard let self else { return }
            if let http = resp as? HTTPURLResponse, http.statusCode == 200,
               let data, let img = UIImage(data: data) {
                try? data.write(to: fileUrl, options: .atomic)
                self.memCache.setObject(img, forKey: key as NSString)
                self.finish(key: key, completion: completion)
            } else {
                self.finish(key: key, completion: nil)
            }
        }.resume()
    }

    private func finish(key: String, completion: (() -> Void)?) {
        lock.lock()
        inFlight.remove(key)
        lock.unlock()
        if let completion {
            DispatchQueue.main.async { completion() }
        }
    }
}
