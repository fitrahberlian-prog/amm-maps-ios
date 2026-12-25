import Foundation

struct ElevationReading: Equatable {
    var elevationMeters: Double?
    var gpsAltitudeMeters: Double?
    var pressureHpa: Double?
    var sourceLabel: String
    var isBarometerActive: Bool
    var isCalibrated: Bool
    var isManualBenchmark: Bool
    var verticalAccuracyMeters: Double?
}

/// Fuses iPhone GPS ellipsoidal/orthometric altitude with iPhone hardware barometer (CMAltimeter)
/// using a complementary auto-calibration filter + optional manual Benchmark (BM) calibration.
final class ElevationCalibrator {
    private static let stdSeaLevelHpa: Double = 1013.25
    private static let maxAcceptableGpsVAcc: Double = 25.0

    private let lock = NSLock()
    private var hasBarometerHardware: Bool
    private var latestPressureHpa: Double?
    private var latestBaroRawAlt: Double?
    private var latestGpsAlt: Double?
    private var latestGpsVAcc: Double?
    private var baroOffsetMeters: Double?
    private var isManualLocked: Bool = false
    private var calibrationSamples: Int = 0

    init(hasBarometerHardware: Bool) {
        self.hasBarometerHardware = hasBarometerHardware
    }

    func setBarometerSupported(_ supported: Bool) {
        lock.lock()
        hasBarometerHardware = supported
        lock.unlock()
    }

    /// Pressure in hPa (millibars). Note: Apple's CMAltimeter reports kPa -> multiply by 10.0 before passing here.
    func updateBarometer(pressureHpa: Double) -> ElevationReading {
        lock.lock()
        defer { lock.unlock() }
        guard pressureHpa.isFinite, (300.0...1150.0).contains(pressureHpa) else {
            return buildReadingLocked()
        }
        latestPressureHpa = pressureHpa
        let baroRaw = Self.pressureToAltitudeMeters(pressureHpa)
        latestBaroRawAlt = baroRaw

        if baroOffsetMeters == nil, let gpsAlt = latestGpsAlt {
            baroOffsetMeters = gpsAlt - baroRaw
            calibrationSamples = 1
        }
        return buildReadingLocked()
    }

    func updateGps(altitudeMeters: Double?, verticalAccuracyMeters: Double?) -> ElevationReading {
        lock.lock()
        defer { lock.unlock() }

        guard let alt = altitudeMeters, alt.isFinite else {
            return buildReadingLocked()
        }
        latestGpsAlt = alt
        if let vacc = verticalAccuracyMeters, vacc.isFinite, vacc >= 0 {
            latestGpsVAcc = vacc
        }

        if let baroRaw = latestBaroRawAlt, !isManualLocked {
            let vAcc = latestGpsVAcc ?? 12.0
            if vAcc <= Self.maxAcceptableGpsVAcc || baroOffsetMeters == nil {
                let targetOffset = alt - baroRaw
                if let currentOffset = baroOffsetMeters {
                    // Faster convergence during first 8 samples, smooth drift tracking afterwards
                    let alpha: Double = calibrationSamples < 8 ? 0.28 : (vAcc <= 8.0 ? 0.08 : 0.03)
                    baroOffsetMeters = currentOffset + alpha * (targetOffset - currentOffset)
                    calibrationSamples += 1
                } else {
                    baroOffsetMeters = targetOffset
                    calibrationSamples = 1
                }
            }
        }
        return buildReadingLocked()
    }

    /// Manually calibrates elevation to a known Benchmark (BM) elevation in meters (MDPL).
    func calibrateToKnownElevation(_ knownElevationMeters: Double) -> ElevationReading {
        lock.lock()
        defer { lock.unlock() }
        guard knownElevationMeters.isFinite else { return buildReadingLocked() }
        if let baroRaw = latestBaroRawAlt {
            baroOffsetMeters = knownElevationMeters - baroRaw
            isManualLocked = true
            calibrationSamples = max(calibrationSamples, 10)
        } else {
            latestGpsAlt = knownElevationMeters
            isManualLocked = true
        }
        return buildReadingLocked()
    }

    func resetManualCalibration() -> ElevationReading {
        lock.lock()
        defer { lock.unlock() }
        isManualLocked = false
        if let gpsAlt = latestGpsAlt, let baroRaw = latestBaroRawAlt {
            baroOffsetMeters = gpsAlt - baroRaw
            calibrationSamples = 1
        }
        return buildReadingLocked()
    }

    func currentReading() -> ElevationReading {
        lock.lock()
        defer { lock.unlock() }
        return buildReadingLocked()
    }

    private func buildReadingLocked() -> ElevationReading {
        if let baroRaw = latestBaroRawAlt {
            if let offset = baroOffsetMeters {
                let fused = baroRaw + offset
                let label = isManualLocked ? "GPS+Baro (BM)" : "GPS+Baro"
                return ElevationReading(
                    elevationMeters: fused,
                    gpsAltitudeMeters: latestGpsAlt,
                    pressureHpa: latestPressureHpa,
                    sourceLabel: label,
                    isBarometerActive: true,
                    isCalibrated: true,
                    isManualBenchmark: isManualLocked,
                    verticalAccuracyMeters: latestGpsVAcc
                )
            } else {
                return ElevationReading(
                    elevationMeters: baroRaw,
                    gpsAltitudeMeters: latestGpsAlt,
                    pressureHpa: latestPressureHpa,
                    sourceLabel: "Baro (Std)",
                    isBarometerActive: true,
                    isCalibrated: false,
                    isManualBenchmark: false,
                    verticalAccuracyMeters: latestGpsVAcc
                )
            }
        }

        if let gpsAlt = latestGpsAlt {
            let label = isManualLocked ? "BM Manual" : (hasBarometerHardware ? "GPS (Baro standby)" : "GPS")
            return ElevationReading(
                elevationMeters: gpsAlt,
                gpsAltitudeMeters: gpsAlt,
                pressureHpa: latestPressureHpa,
                sourceLabel: label,
                isBarometerActive: false,
                isCalibrated: isManualLocked,
                isManualBenchmark: isManualLocked,
                verticalAccuracyMeters: latestGpsVAcc
            )
        }

        return ElevationReading(
            elevationMeters: nil,
            gpsAltitudeMeters: nil,
            pressureHpa: latestPressureHpa,
            sourceLabel: hasBarometerHardware ? "GPS+Baro" : "GPS",
            isBarometerActive: false,
            isCalibrated: false,
            isManualBenchmark: false,
            verticalAccuracyMeters: nil
        )
    }

    private static func pressureToAltitudeMeters(_ pressureHpa: Double) -> Double {
        44330.0 * (1.0 - pow(pressureHpa / stdSeaLevelHpa, 0.190294957))
    }
}
