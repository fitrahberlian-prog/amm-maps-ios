import Combine
import CoreLocation
import CoreMotion
import Foundation

struct GpsLocationState: Equatable {
    var latitude: Double? = nil
    var longitude: Double? = nil
    var accuracyMeters: Double? = nil
    var bearing: Double? = nil
    var headingAccuracyDeg: Double? = nil
    var isCompassAvailable: Bool = false
    var compassNeedsCalibration: Bool = false
    var altitudeMeters: Double? = nil
    var gpsAltitudeMeters: Double? = nil
    var verticalAccuracyMeters: Double? = nil
    var pressureHpa: Double? = nil
    var elevationSource: String = "GPS"
    var isBarometerSupported: Bool = false
    var isBarometerCalibrated: Bool = false
    var isManualElevationCalibrated: Bool = false
    var hasFix: Bool = false
    var hasPermission: Bool = false
    var isTracking: Bool = false

    var geoPoint: GeoPoint? {
        guard let lat = latitude, let lon = longitude else { return nil }
        return GeoPoint(latitude: lat, longitude: lon, altitude: altitudeMeters)
    }
}

/// Manages iPhone CoreLocation GPS + Compass + CoreMotion CMAltimeter hardware barometer
/// to produce high-accuracy position, heading calibration alerts, and auto-calibrated elevation.
final class LocationElevationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var state = GpsLocationState()

    private let locationManager = CLLocationManager()
    private let altimeter = CMAltimeter()
    private let altimeterQueue = OperationQueue()
    private let calibrator: ElevationCalibrator
    private let barometerSupported: Bool

    override init() {
        let supported = CMAltimeter.isRelativeAltitudeAvailable()
        self.barometerSupported = supported
        self.calibrator = ElevationCalibrator(hasBarometerHardware: supported)
        super.init()

        altimeterQueue.name = "com.geofield.maps.barometer"
        altimeterQueue.maxConcurrentOperationCount = 1

        locationManager.delegate = self
        locationManager.desiredAccuracy = kCLLocationAccuracyBest
        locationManager.distanceFilter = kCLDistanceFilterNone
        locationManager.activityType = .otherNavigation

        let auth = locationManager.authorizationStatus
        let granted = (auth == .authorizedWhenInUse || auth == .authorizedAlways)
        state = GpsLocationState(
            isCompassAvailable: CLLocationManager.headingAvailable(),
            elevationSource: supported ? "GPS+Baro" : "GPS",
            isBarometerSupported: supported,
            hasPermission: granted,
            isTracking: false
        )
    }

    deinit {
        stop()
    }

    func requestPermissionAndStart() {
        let status = locationManager.authorizationStatus
        switch status {
        case .notDetermined:
            locationManager.requestWhenInUseAuthorization()
        case .authorizedWhenInUse, .authorizedAlways:
            startUpdates()
        case .denied, .restricted:
            DispatchQueue.main.async {
                self.state.hasPermission = false
                self.state.isTracking = false
            }
        @unknown default:
            locationManager.requestWhenInUseAuthorization()
        }
    }

    func setBackgroundTrackingEnabled(_ enabled: Bool) {
        let status = locationManager.authorizationStatus
        if enabled && status == .authorizedWhenInUse {
            locationManager.requestAlwaysAuthorization()
        }
        locationManager.allowsBackgroundLocationUpdates = enabled
        locationManager.pausesLocationUpdatesAutomatically = !enabled
        locationManager.showsBackgroundLocationIndicator = enabled
    }

    func startUpdates() {
        locationManager.startUpdatingLocation()
        if CLLocationManager.headingAvailable() {
            locationManager.startUpdatingHeading()
        }

        if barometerSupported {
            altimeter.startRelativeAltitudeUpdates(to: altimeterQueue) { [weak self] data, error in
                guard let self, error == nil, let data else { return }
                // IMPORTANT: Apple's CMAltimeter reports pressure in kilopascals (kPa).
                // Convert kPa -> hPa (millibars) by multiplying by 10.0.
                let pressureHpa = data.pressure.doubleValue * 10.0
                let reading = self.calibrator.updateBarometer(pressureHpa: pressureHpa)
                DispatchQueue.main.async {
                    self.applyElevation(reading)
                }
            }
        }

        DispatchQueue.main.async {
            self.state.hasPermission = true
            self.state.isTracking = true
        }
    }

    func stop() {
        locationManager.allowsBackgroundLocationUpdates = false
        locationManager.showsBackgroundLocationIndicator = false
        locationManager.stopUpdatingLocation()
        locationManager.stopUpdatingHeading()
        if barometerSupported {
            altimeter.stopRelativeAltitudeUpdates()
        }
        DispatchQueue.main.async {
            self.state.isTracking = false
        }
    }

    func calibrateElevationToBenchmark(_ knownElevationMeters: Double) {
        let reading = calibrator.calibrateToKnownElevation(knownElevationMeters)
        DispatchQueue.main.async {
            self.applyElevation(reading)
        }
    }

    func resetManualElevationCalibration() {
        let reading = calibrator.resetManualCalibration()
        DispatchQueue.main.async {
            self.applyElevation(reading)
        }
    }

    // MARK: - CLLocationManagerDelegate

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        let status = manager.authorizationStatus
        let granted = (status == .authorizedWhenInUse || status == .authorizedAlways)
        DispatchQueue.main.async {
            self.state.hasPermission = granted
        }
        if granted {
            startUpdates()
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let loc = locations.last else { return }
        let hasValidAlt = loc.verticalAccuracy >= 0
        let gpsAlt: Double? = hasValidAlt ? loc.altitude : nil
        let vAcc: Double? = hasValidAlt ? loc.verticalAccuracy : nil
        let reading = calibrator.updateGps(altitudeMeters: gpsAlt, verticalAccuracyMeters: vAcc)

        DispatchQueue.main.async {
            self.state.latitude = loc.coordinate.latitude
            self.state.longitude = loc.coordinate.longitude
            self.state.accuracyMeters = loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : nil
            if loc.course >= 0 {
                self.state.bearing = loc.course
            }
            self.state.hasFix = true
            self.state.hasPermission = true
            self.state.isTracking = true
            self.applyElevation(reading)
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        let deg = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
        let acc = newHeading.headingAccuracy
        let needsCal = (acc < 0 || acc > 25.0)
        DispatchQueue.main.async {
            self.state.isCompassAvailable = true
            if deg >= 0 {
                self.state.bearing = deg
            }
            self.state.headingAccuracyDeg = acc >= 0 ? acc : nil
            self.state.compassNeedsCalibration = needsCal
        }
    }

    func locationManagerShouldDisplayHeadingCalibration(_ manager: CLLocationManager) -> Bool {
        // Use AMM Maps' own animated Figure-8 calibration UI instead of the legacy system dialog
        false
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        // Keep last known fix intact on transient CoreLocation errors
    }

    private func applyElevation(_ reading: ElevationReading) {
        state.altitudeMeters = reading.elevationMeters
        state.gpsAltitudeMeters = reading.gpsAltitudeMeters
        state.verticalAccuracyMeters = reading.verticalAccuracyMeters
        state.pressureHpa = reading.pressureHpa
        state.elevationSource = reading.sourceLabel
        state.isBarometerSupported = barometerSupported
        state.isBarometerCalibrated = reading.isBarometerActive && reading.isCalibrated
        state.isManualElevationCalibrated = reading.isManualBenchmark
    }
}
