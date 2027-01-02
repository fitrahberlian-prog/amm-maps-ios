import AVFoundation
import Combine
import CoreBluetooth
import CoreLocation
import CoreMotion
import Foundation
import Network

// MARK: - Location Source, RTK Fix Quality & IMU Tilt Models (v7.0.0)

enum GpsLocationSourceMode: String, Codable, CaseIterable, Equatable {
    case phoneGps = "PHONE_GPS"
    case externalRtkBluetooth = "EXTERNAL_RTK_BT"

    var label: String {
        switch self {
        case .phoneGps: return "GPS HP (Internal)"
        case .externalRtkBluetooth: return "RTK GNSS Stonex / Bluetooth"
        }
    }

    var isExternalRtk: Bool {
        self == .externalRtkBluetooth
    }
}

enum RtkCorrectionMode: String, Codable, CaseIterable, Equatable, Identifiable {
    case ntripInternet = "NTRIP_INTERNET"
    case radioBaseUhf = "RADIO_BASE_UHF"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .ntripInternet: return "NTRIP (Internet)"
        case .radioBaseUhf: return "Internal Radio (UHF)"
        }
    }
}

/// Exact Stonex Internal UHF Radio preset channels (matching Stonex Cube-a Radio Mode).
struct StonexRadioChannelPreset: Identifiable, Equatable {
    let channel: Int
    let frequencyMhz: Double

    var id: Int { channel }
    var label: String {
        String(format: "%d: %.5f", channel, frequencyMhz)
    }

    static let defaults: [StonexRadioChannelPreset] = [
        StonexRadioChannelPreset(channel: 1, frequencyMhz: 438.12500),
        StonexRadioChannelPreset(channel: 2, frequencyMhz: 440.12500),
        StonexRadioChannelPreset(channel: 3, frequencyMhz: 441.12500),
        StonexRadioChannelPreset(channel: 4, frequencyMhz: 442.12500),
        StonexRadioChannelPreset(channel: 5, frequencyMhz: 443.12500),
        StonexRadioChannelPreset(channel: 6, frequencyMhz: 444.12500),
        StonexRadioChannelPreset(channel: 7, frequencyMhz: 446.12500),
        StonexRadioChannelPreset(channel: 8, frequencyMhz: 447.12500)
    ]

    static func frequency(forChannel ch: Int) -> Double {
        defaults.first(where: { $0.channel == ch })?.frequencyMhz ?? 441.12500
    }
}

/// Exact Stonex Internal UHF Radio protocols (matching Stonex Cube-a Radio Mode).
enum StonexRadioProtocol: String, Codable, CaseIterable, Equatable, Identifiable {
    case satel = "SATEL"
    case pccEot4fsk = "PCC_EOT_4FSK"
    case pccEotGmsk = "PCC_EOT_GMSK"
    case trimTalk450s = "TRIMTALK_450S"
    case south9600 = "SOUTH_9600"
    case trimMark3_19200 = "TRIMMARK_III_19200"
    case south19200 = "SOUTH_19200"
    case trimTalk4800 = "TRIMTALK_4800"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .satel: return "SATEL"
        case .pccEot4fsk: return "PCC-EOT(4FSK)"
        case .pccEotGmsk: return "PCC-EOT(GMSK)"
        case .trimTalk450s: return "TrimTalk 450S(T)"
        case .south9600: return "South 9600"
        case .trimMark3_19200: return "TrimMark III 19200"
        case .south19200: return "South 19200"
        case .trimTalk4800: return "TrimTalk 4800"
        }
    }

    var sicCode: String {
        switch self {
        case .satel: return "SATEL"
        case .pccEot4fsk: return "PCC_EOT_4FSK"
        case .pccEotGmsk: return "PCC_EOT_GMSK"
        case .trimTalk450s: return "TRIMTALK"
        case .south9600: return "SOUTH"
        case .trimMark3_19200: return "TRIMMARK3"
        case .south19200: return "SOUTH19200"
        case .trimTalk4800: return "TRIMTALK4800"
        }
    }

    var airBaud: Int {
        switch self {
        case .satel, .trimMark3_19200, .south19200: return 19200
        case .pccEot4fsk, .pccEotGmsk, .trimTalk450s, .south9600: return 9600
        case .trimTalk4800: return 4800
        }
    }
}

/// Stonex Antenna Measurement Type (Vertical height / Slant height / Phase center).
/// Matches Cube-a: Measured Height 1.600 m + Vertical offset 0.078 m = Antenna Height 1.678 m.
enum AntennaMeasurementType: String, Codable, CaseIterable, Equatable, Identifiable {
    case verticalHeight = "VERTICAL_HEIGHT"
    case slantHeight = "SLANT_HEIGHT"
    case phaseCenter = "PHASE_CENTER"

    static let stonexArpToApcMeters: Double = 0.078
    static let stonexSlantRadiusMeters: Double = 0.077

    var id: String { rawValue }
    var label: String {
        switch self {
        case .verticalHeight: return "Vertical height"
        case .slantHeight: return "Slant height"
        case .phaseCenter: return "Phase center (APC)"
        }
    }
}

enum RtkFixQuality: Int, Codable, Equatable {
    case invalid = 0
    case single = 1
    case dgps = 2
    case rtkFixed = 4
    case rtkFloat = 5

    static func fromGgaCode(_ code: Int) -> RtkFixQuality {
        switch code {
        case 4: return .rtkFixed
        case 5: return .rtkFloat
        case 2, 9: return .dgps
        case 1: return .single
        default: return .invalid
        }
    }

    var shortBadge: String {
        switch self {
        case .invalid: return "NO FIX"
        case .single: return "SINGLE"
        case .dgps: return "DGPS"
        case .rtkFixed: return "FIX"
        case .rtkFloat: return "FLOAT"
        }
    }

    var spokenIndonesian: String {
        switch self {
        case .invalid: return "RTK tidak ada sinyal"
        case .single: return "RTK Single"
        case .dgps: return "RTK DGPS"
        case .rtkFixed: return "RTK Fix"
        case .rtkFloat: return "RTK Float"
        }
    }

    var colorHex: UInt32 {
        switch self {
        case .invalid: return 0x64748B
        case .single: return 0xD97706
        case .dgps: return 0x0284C7
        case .rtkFixed: return 0x059669
        case .rtkFloat: return 0xEA580C
        }
    }
}

struct RtkTiltData: Equatable {
    var tiltDeg: Double = 0
    var rollDeg: Double = 0
    var pitchDeg: Double = 0
    var azimuthDeg: Double? = nil
    var isFromRtkImu: Bool = false
    var timestamp: Date = Date()
}

struct RtkNmeaFix: Equatable {
    let latitude: Double
    let longitude: Double
    let altitudeMeters: Double?
    let geoidSepMeters: Double?
    let fixQuality: RtkFixQuality
    let satellites: Int
    let hdop: Double?
    let hrmsMeters: Double?
    let vrmsMeters: Double?
    let diffAgeSeconds: Double?
    let diffStationId: String?
    let bearingDeg: Double?
    let speedMps: Double?
    let tiltData: RtkTiltData?
    let timestamp: Date
}

struct RtkBleDeviceItem: Identifiable, Equatable {
    let id: UUID
    let name: String
    let rssi: Int
    let isLikelyGnss: Bool
}

struct RtkNtripConfig: Codable, Equatable {
    var correctionMode: RtkCorrectionMode = .radioBaseUhf
    var profileName: String = "IDN: PTVI (MIND ID)"
    var host: String = "114.8.141.81"
    var port: Int = 2001
    var ntripVersion: String = "2.0"
    var mountpoint: String = "bboh-rtcm3msm5"
    var username: String = "vale1234"
    var password: String = "vale1234"
    var ggaIntervalSec: Int = 5
    var poleHeightMeters: Double = 1.600
    var antennaMeasurementType: AntennaMeasurementType = .verticalHeight
    var antennaPhaseOffsetMeters: Double = AntennaMeasurementType.stonexArpToApcMeters
    var radioChannel: Int = 3
    var radioFrequencyMhz: Double = 441.12500
    var radioProtocol: StonexRadioProtocol = .trimTalk4800
    var radioChannelSpacingKhz: Double = 12.5
    var radioAutoSendSic: Bool = true
    var notifyBaseCoordChange: Bool = false
    var roverTransport: String = "BLUETOOTH" // "BLUETOOTH" (BLE UART) or "TCP" (Wi-Fi Rover)
    var roverTcpHost: String = "192.168.4.1"
    var roverTcpPort: Int = 9000
    var bluetoothDeviceId: String = ""
    var bluetoothDeviceName: String = ""

    var effectiveAntennaHeightMeters: Double {
        let h = min(max(poleHeightMeters, 0.0), 10.0)
        let apc = min(max(antennaPhaseOffsetMeters, 0.0), 0.5)
        switch antennaMeasurementType {
        case .verticalHeight:
            return h + apc
        case .slantHeight:
            let r = AntennaMeasurementType.stonexSlantRadiusMeters
            let vert = h > r ? sqrt(h * h - r * r) : h
            return vert + apc
        case .phaseCenter:
            return h
        }
    }

    private static let storageKey = "amm_ios_rtk_ntrip_config_v71"

    static func load() -> RtkNtripConfig {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(RtkNtripConfig.self, from: data) else {
            return RtkNtripConfig()
        }
        return decoded
    }

    func save() {
        if let data = try? JSONEncoder().encode(self) {
            UserDefaults.standard.set(data, forKey: Self.storageKey)
        }
    }
}

struct RtkClientStatus: Equatable {
    var isConnected: Bool = false
    var isNtripStreaming: Bool = false
    var activeCorrectionMode: RtkCorrectionMode = .radioBaseUhf
    var rtcmBytesReceived: Int = 0
    var roverBytesReceived: Int = 0
    var nmeaSentencesCount: Int = 0
    var latestFix: RtkNmeaFix? = nil
    var latestTilt: RtkTiltData? = nil
    var statusText: String = "Belum terhubung"
    var lastRawNmea: String = ""
    var lastRadioAck: String? = nil
    var baseChangeAlert: String? = nil
}

struct GpsLocationState: Equatable {
    var sourceMode: GpsLocationSourceMode = .phoneGps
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
    var rtkFixQuality: RtkFixQuality? = nil
    var satelliteCount: Int? = nil
    var hdop: Double? = nil
    var hrmsMeters: Double? = nil
    var diffAgeSeconds: Double? = nil
    var rtkTilt: RtkTiltData? = nil
    var hasFix: Bool = false
    var hasPermission: Bool = false
    var isTracking: Bool = false

    var isExternalRtk: Bool { sourceMode.isExternalRtk }

    var geoPoint: GeoPoint? {
        guard let lat = latitude, let lon = longitude else { return nil }
        return GeoPoint(latitude: lat, longitude: lon, altitude: altitudeMeters)
    }
}

// MARK: - NMEA-0183 & RTK IMU Tilt Parser (Stonex / CHCNAV / South / Hi-Target / Emlid / Trimble)

final class RtkNmeaParser {
    private var lastLatStd: Double? = nil
    private var lastLonStd: Double? = nil
    private var lastAltStd: Double? = nil
    private var lastBearing: Double? = nil
    private var lastSpeedMps: Double? = nil
    private var lastTilt: RtkTiltData? = nil

    func parseTiltLine(_ line: String) -> RtkTiltData? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let dollar = trimmed.firstIndex(of: "$") else { return nil }
        let nmea = String(trimmed[dollar...])
        let body = nmea.split(separator: "*", maxSplits: 1).first.map(String.init) ?? nmea
        let parts = body.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 4 else { return nil }
        let head = parts[0].uppercased()

        var parsed: RtkTiltData? = nil
        if head == "$KSXT", parts.count >= 16 {
            let heading = parts.count > 14 ? Double(parts[14]) : nil
            let pitch = parts.count > 15 ? Double(parts[15]) : nil
            let roll = (parts.count > 18 ? Double(parts[18]) : nil) ?? (parts.count > 16 ? Double(parts[16]) : nil)
            if let p = pitch, let r = roll, abs(p) <= 90, abs(r) <= 90 {
                parsed = RtkTiltData(tiltDeg: hypot(p, r), rollDeg: r, pitchDeg: p, azimuthDeg: heading, isFromRtkImu: true, timestamp: Date())
            }
        } else if head == "$PASHR", parts.count >= 6 {
            let heading = Double(parts[2])
            if let r = Double(parts[4]), let p = Double(parts[5]) {
                parsed = RtkTiltData(tiltDeg: hypot(p, r), rollDeg: r, pitchDeg: p, azimuthDeg: heading, isFromRtkImu: true, timestamp: Date())
            }
        } else if head == "$PSAT", parts[1].uppercased() == "HPR", parts.count >= 6 {
            let heading = Double(parts[3])
            if let p = Double(parts[4]), let r = Double(parts[5]) {
                parsed = RtkTiltData(tiltDeg: hypot(p, r), rollDeg: r, pitchDeg: p, azimuthDeg: heading, isFromRtkImu: true, timestamp: Date())
            }
        } else if head.contains("TILT") || head.hasSuffix("ATT") {
            let nums = parts.dropFirst().compactMap { Double($0) }
            if nums.count >= 2 {
                let p = min(90, max(-90, nums[0]))
                let r = min(90, max(-90, nums[1]))
                let az = nums.count > 2 ? nums[2] : nil
                parsed = RtkTiltData(tiltDeg: hypot(p, r), rollDeg: r, pitchDeg: p, azimuthDeg: az, isFromRtkImu: true, timestamp: Date())
            }
        }
        if let t = parsed { lastTilt = t }
        return parsed
    }

    func parseLine(_ line: String, poleHeightMeters: Double) -> RtkNmeaFix? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let dollar = trimmed.firstIndex(of: "$") else { return nil }
        let nmea = String(trimmed[dollar...])
        let body = nmea.split(separator: "*", maxSplits: 1).first.map(String.init) ?? nmea
        let parts = body.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        guard !parts.isEmpty else { return nil }
        let head = parts[0].uppercased()

        if parseTiltLine(nmea) != nil { return nil }

        if head.hasSuffix("GST"), parts.count >= 9 {
            lastLatStd = Double(parts[6])
            lastLonStd = Double(parts[7])
            lastAltStd = Double(parts[8])
            return nil
        }
        if head.hasSuffix("RMC"), parts.count >= 9 {
            if let knots = Double(parts[7]) { lastSpeedMps = knots * 0.514444 }
            lastBearing = Double(parts[8])
            return nil
        }
        if head.hasSuffix("GGA"), parts.count >= 12 {
            guard let lat = parseDmm(parts[2], hemi: parts[3]),
                  let lon = parseDmm(parts[4], hemi: parts[5]) else { return nil }
            let q = Int(parts[6]) ?? 0
            let sats = Int(parts[7]) ?? 0
            let hdop = Double(parts[8])
            let rawAlt = Double(parts[9])
            let groundAlt = rawAlt.map { $0 - poleHeightMeters }
            let geoid = Double(parts[11])
            let diffAge = parts.count > 13 ? Double(parts[13]) : nil
            let diffStationId: String? = parts.count > 14 ? {
                let s = parts[14].trimmingCharacters(in: .whitespacesAndNewlines)
                return s.isEmpty ? nil : s
            }() : nil
            let fixQ = RtkFixQuality.fromGgaCode(q)

            let hrms: Double?
            if let ls = lastLatStd, let lo = lastLonStd {
                hrms = hypot(ls, lo)
            } else {
                switch fixQ {
                case .rtkFixed: hrms = 0.015
                case .rtkFloat: hrms = 0.25
                case .dgps: hrms = 0.8
                case .single: hrms = (hdop ?? 1.5) * 2.0
                case .invalid: hrms = nil
                }
            }
            let activeTilt = lastTilt.flatMap { Date().timeIntervalSince($0.timestamp) < 6.0 ? $0 : nil }
            return RtkNmeaFix(
                latitude: lat,
                longitude: lon,
                altitudeMeters: groundAlt,
                geoidSepMeters: geoid,
                fixQuality: fixQ,
                satellites: sats,
                hdop: hdop,
                hrmsMeters: hrms,
                vrmsMeters: lastAltStd,
                diffAgeSeconds: diffAge,
                diffStationId: diffStationId,
                bearingDeg: lastBearing,
                speedMps: lastSpeedMps,
                tiltData: activeTilt,
                timestamp: Date()
            )
        }
        return nil
    }

    private func parseDmm(_ raw: String, hemi: String) -> Double? {
        guard let v = Double(raw) else { return nil }
        let deg = floor(v / 100.0)
        let min = v - deg * 100.0
        var dd = deg + min / 60.0
        if hemi.uppercased() == "S" || hemi.uppercased() == "W" {
            dd = -dd
        }
        return dd
    }
}

// MARK: - iOS CoreBluetooth + TCP + NTRIP v1/v2 RTK GNSS Rover Client (Stonex / Universal)

final class IosRtkGnssClient: NSObject, ObservableObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    @Published var config: RtkNtripConfig = RtkNtripConfig.load()
    @Published var status = RtkClientStatus()
    @Published var discoveredDevices: [RtkBleDeviceItem] = []
    @Published var isScanningBluetooth: Bool = false
    @Published var bluetoothStateMessage: String = "Ketuk 'Cari Perangkat RTK' untuk memindai Bluetooth"
    @Published var rtkVoiceEnabled: Bool = true

    var onFixReceived: ((RtkNmeaFix) -> Void)?
    var onTiltReceived: ((RtkTiltData) -> Void)?

    private var centralManager: CBCentralManager?
    private var peripheralsById: [UUID: CBPeripheral] = [:]
    private var activePeripheral: CBPeripheral?
    private var activeWriteCharacteristic: CBCharacteristic?
    private var tcpRoverConn: NWConnection?
    private var ntripConn: NWConnection?
    private var ggaTimer: Timer?
    private var scanStopWorkItem: DispatchWorkItem?
    private let netQueue = DispatchQueue(label: "com.amm.ios.rtk.net", qos: .userInitiated)
    private let parser = RtkNmeaParser()
    private var nmeaLineBuffer = ""
    private var latestGgaSentence: String? = nil
    private var lastSpokenQuality: RtkFixQuality? = nil
    private var lastDiffStationId: String? = nil
    private let tts = AVSpeechSynthesizer()
    private var pendingScanAfterPowerOn = false

    private let knownUartNotifyUuids: Set<String> = [
        "6E400003-B5A3-F393-E0A9-E50E24DCCA9E", // Nordic UART TX
        "FFE1",                                  // HM-10 / Stonex / CHC / South BLE
        "0000FFE1-0000-1000-8000-00805F9B34FB",
        "49535343-1E4D-4BD9-BA61-23C647249616", // ISSC / Microchip Transparent UART
        "2456E1B9-26E2-8F83-E744-F34F01E9D703", // u-blox SPS
        "FFF1"
    ]
    private let knownUartWriteUuids: Set<String> = [
        "6E400002-B5A3-F393-E0A9-E50E24DCCA9E", // Nordic UART RX
        "FFE1",
        "0000FFE1-0000-1000-8000-00805F9B34FB",
        "49535343-8841-43F4-A8D4-ECBE34729BB3",
        "2456E1B9-26E2-8F83-E744-F34F01E9D703",
        "FFF2"
    ]

    override init() {
        super.init()
        rtkVoiceEnabled = UserDefaults.standard.object(forKey: "amm_ios_rtk_voice") as? Bool ?? true
    }

    func setRtkVoiceEnabled(_ enabled: Bool) {
        rtkVoiceEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: "amm_ios_rtk_voice")
    }

    func updatePoleHeightLive(_ meters: Double) {
        let clamped = min(max(meters, 0.0), 10.0)
        config.poleHeightMeters = clamped
        config.save()
    }

    /// Live Apply (matches Stonex Cube-a "Apply" button):
    /// Saves Measured Height / Measurement Type / Radio Channel / Frequency / Protocol and,
    /// if currently connected, immediately pushes Stonex #SIC commands over Bluetooth/TCP.
    func applyConfigLive(_ newConfig: RtkNtripConfig) {
        config = newConfig
        config.save()
        let freqStr = String(format: "%.5f", newConfig.radioFrequencyMhz)
        if !status.isConnected {
            status.activeCorrectionMode = newConfig.correctionMode
            status.lastRadioAck = "Disimpan • Ch \(newConfig.radioChannel) (\(freqStr) MHz • \(newConfig.radioProtocol.label))"
            return
        }
        if newConfig.correctionMode == .radioBaseUhf {
            ggaTimer?.invalidate()
            ggaTimer = nil
            ntripConn?.cancel()
            ntripConn = nil
            status.isNtripStreaming = false
            status.activeCorrectionMode = .radioBaseUhf
            sendStonexInternalRadioConfig(newConfig)
        } else {
            status.activeCorrectionMode = .ntripInternet
            if !newConfig.host.isEmpty && !newConfig.mountpoint.isEmpty {
                startNtripStream(newConfig)
            }
        }
    }

    /// Sends standard Stonex / South SIC ASCII commands over Bluetooth BLE UART or TCP
    /// to configure Internal UHF Radio Channel, Frequency (MHz), Protocol, Baud & Bandwidth.
    func sendStonexInternalRadioConfig(_ cfg: RtkNtripConfig) {
        let freq = min(max(cfg.radioFrequencyMhz, 400.0), 480.0)
        let freqStr = String(format: "%.5f", freq)
        let bwStr = cfg.radioChannelSpacingKhz >= 20.0 ? "25" : "12.5"
        let ch = min(max(cfg.radioChannel, 1), 8)
        let cmds = [
            "#SIC,,SET,DEVICE.SYS_MODE,ROVER\r\n",
            "#SIC,,SET,DEVICE.CUR_DATALINK,UHF\r\n",
            "#SIC,,SET,RADIO.PROTOCOL,\(cfg.radioProtocol.sicCode)\r\n",
            "#SIC,,SET,RADIO.BAUD,\(cfg.radioProtocol.airBaud)\r\n",
            "#SIC,,SET,RADIO.BANDWIDTH,\(bwStr)\r\n",
            "#SIC,,SET,RADIO.CHANNEL,\(ch)\r\n",
            "#SIC,,SET,RADIO.FREQUENCE,\(freqStr)\r\n",
            "#SIC,,SET,RADIO.CHANNEL_FREQUENCY,\(ch),\(freqStr)\r\n"
        ]
        for (idx, cmd) in cmds.enumerated() {
            let delaySec = Double(idx) * 0.11
            netQueue.asyncAfter(deadline: .now() + delaySec) { [weak self] in
                self?.writeBytesToRover(Data(cmd.utf8))
            }
        }
        DispatchQueue.main.async { [weak self] in
            self?.status.lastRadioAck = "Radio diterapkan: Ch \(ch) (\(freqStr) MHz) • \(cfg.radioProtocol.label)"
        }
    }

    private func ensureCentralManager() -> CBCentralManager {
        if let cm = centralManager { return cm }
        let cm = CBCentralManager(delegate: self, queue: .main)
        centralManager = cm
        return cm
    }

    private func isLikelyGnssName(_ name: String) -> Bool {
        let up = name.uppercased()
        let keys = [
            "STONEX", "S900", "S980", "S990", "S700", "S850", "S580", "S3", "S5", "S7", "S8", "S9",
            "CHC", "I73", "I83", "I90", "I93", "SOUTH", "GALAXY", "HITARGET", "HI-TARGET", "V90", "V200",
            "COMNAV", "SINO", "EMLID", "REACH", "TRIMBLE", "R2", "R8", "R10", "R12", "DA2",
            "LEICA", "GS18", "SOKKIA", "TOPCON", "TERSUS", "UBLOX", "U-BLOX", "BAD ELF", "GNSS", "RTK", "ROVER", "GPS"
        ]
        return keys.contains { up.contains($0) }
    }

    func startBluetoothScan() {
        let cm = ensureCentralManager()
        switch cm.state {
        case .poweredOn:
            pendingScanAfterPowerOn = false
            beginBleDiscovery(cm)
        case .poweredOff:
            bluetoothStateMessage = "Bluetooth iPhone/iPad mati — nyalakan di Pengaturan"
            isScanningBluetooth = false
        case .unauthorized:
            bluetoothStateMessage = "Izin Bluetooth ditolak — aktifkan di Pengaturan > AMM Maps"
            isScanningBluetooth = false
        case .unsupported:
            bluetoothStateMessage = "Perangkat tidak mendukung Bluetooth BLE"
            isScanningBluetooth = false
        default:
            pendingScanAfterPowerOn = true
            bluetoothStateMessage = "Menyiapkan Bluetooth..."
        }
    }

    private func beginBleDiscovery(_ cm: CBCentralManager) {
        stopBluetoothScan()
        isScanningBluetooth = true
        bluetoothStateMessage = "Memindai perangkat Bluetooth RTK GNSS..."
        cm.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])

        let stopWork = DispatchWorkItem { [weak self] in
            self?.stopBluetoothScan()
        }
        scanStopWorkItem = stopWork
        DispatchQueue.main.asyncAfter(deadline: .now() + 14.0, execute: stopWork)
    }

    func stopBluetoothScan() {
        scanStopWorkItem?.cancel()
        scanStopWorkItem = nil
        if let cm = centralManager, cm.state == .poweredOn, cm.isScanning {
            cm.stopScan()
        }
        isScanningBluetooth = false
        if discoveredDevices.isEmpty {
            bluetoothStateMessage = "Belum ada perangkat Bluetooth terdeteksi. Pastikan RTK menyala lalu pindai ulang."
        } else {
            bluetoothStateMessage = "\(discoveredDevices.count) perangkat Bluetooth siap dipilih"
        }
    }

    // MARK: - Connect / Disconnect

    func connect(with newConfig: RtkNtripConfig) {
        disconnect()
        stopBluetoothScan()
        config = newConfig
        config.save()
        lastSpokenQuality = nil
        lastDiffStationId = nil
        nmeaLineBuffer = ""
        latestGgaSentence = nil

        if newConfig.roverTransport == "BLUETOOTH" {
            guard !newConfig.bluetoothDeviceId.isEmpty,
                  let uuid = UUID(uuidString: newConfig.bluetoothDeviceId) else {
                status = RtkClientStatus(isConnected: false, statusText: "Pilih perangkat Bluetooth RTK terlebih dahulu")
                return
            }
            let cm = ensureCentralManager()
            guard cm.state == .poweredOn else {
                status = RtkClientStatus(isConnected: false, statusText: "Nyalakan Bluetooth iPhone terlebih dahulu")
                return
            }
            let peripheral = peripheralsById[uuid] ?? cm.retrievePeripherals(withIdentifiers: [uuid]).first
            guard let target = peripheral else {
                status = RtkClientStatus(isConnected: false, statusText: "Perangkat tidak ditemukan — pindai ulang Bluetooth")
                return
            }
            activePeripheral = target
            target.delegate = self
            status = RtkClientStatus(
                isConnected: false,
                activeCorrectionMode: newConfig.correctionMode,
                statusText: "Menghubungkan Bluetooth ke \(newConfig.bluetoothDeviceName.isEmpty ? "RTK" : newConfig.bluetoothDeviceName)..."
            )
            cm.connect(target, options: nil)
        } else {
            connectTcpRover(newConfig)
        }
    }

    func disconnect() {
        ggaTimer?.invalidate()
        ggaTimer = nil
        ntripConn?.cancel()
        ntripConn = nil
        tcpRoverConn?.cancel()
        tcpRoverConn = nil
        if let p = activePeripheral, let cm = centralManager {
            cm.cancelPeripheralConnection(p)
        }
        activePeripheral = nil
        activeWriteCharacteristic = nil
        DispatchQueue.main.async {
            self.status = RtkClientStatus(isConnected: false, isNtripStreaming: false, statusText: "Terputus")
        }
    }

    // MARK: - CBCentralManagerDelegate

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        switch central.state {
        case .poweredOn:
            if pendingScanAfterPowerOn {
                pendingScanAfterPowerOn = false
                beginBleDiscovery(central)
            } else {
                bluetoothStateMessage = "Bluetooth siap — ketuk 'Cari Perangkat RTK'"
            }
        case .poweredOff:
            isScanningBluetooth = false
            bluetoothStateMessage = "Bluetooth mati — nyalakan Bluetooth iPhone/iPad"
        case .unauthorized:
            isScanningBluetooth = false
            bluetoothStateMessage = "Izin Bluetooth belum diberikan di Pengaturan"
        default:
            break
        }
    }

    func centralManager(
        _ central: CBCentralManager,
        didDiscover peripheral: CBPeripheral,
        advertisementData: [String: Any],
        rssi RSSI: NSNumber
    ) {
        let advName = (advertisementData[CBAdvertisementDataLocalNameKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let rawName = peripheral.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let bestName = !rawName.isEmpty ? rawName : advName
        guard !bestName.isEmpty else { return }

        peripheralsById[peripheral.identifier] = peripheral
        let item = RtkBleDeviceItem(
            id: peripheral.identifier,
            name: bestName,
            rssi: RSSI.intValue,
            isLikelyGnss: isLikelyGnssName(bestName)
        )
        if let idx = discoveredDevices.firstIndex(where: { $0.id == item.id }) {
            discoveredDevices[idx] = item
        } else {
            discoveredDevices.append(item)
        }
        discoveredDevices.sort { lhs, rhs in
            if lhs.isLikelyGnss != rhs.isLikelyGnss { return lhs.isLikelyGnss }
            if lhs.rssi != rhs.rssi { return lhs.rssi > rhs.rssi }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
        bluetoothStateMessage = "Memindai... \(discoveredDevices.count) perangkat ditemukan"
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        status.statusText = "Terhubung BLE • Mencari layanan NMEA UART..."
        peripheral.discoverServices(nil)
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        status = RtkClientStatus(
            isConnected: false,
            statusText: "Gagal terhubung Bluetooth: \(error?.localizedDescription ?? "timeout")"
        )
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        ggaTimer?.invalidate()
        ggaTimer = nil
        ntripConn?.cancel()
        ntripConn = nil
        activeWriteCharacteristic = nil
        status.isConnected = false
        status.isNtripStreaming = false
        status.statusText = "Bluetooth RTK terputus"
    }

    // MARK: - CBPeripheralDelegate (BLE UART RX/TX)

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        guard error == nil, let services = peripheral.services else {
            status.statusText = "Layanan BLE UART tidak ditemukan"
            return
        }
        for svc in services {
            peripheral.discoverCharacteristics(nil, for: svc)
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        guard error == nil, let chars = service.characteristics else { return }
        var foundNotify = false
        for ch in chars {
            let u = ch.uuid.uuidString.uppercased()
            let canNotify = ch.properties.contains(.notify) || ch.properties.contains(.indicate)
            let canWrite = ch.properties.contains(.write) || ch.properties.contains(.writeWithoutResponse)

            if canNotify && (knownUartNotifyUuids.contains(u) || !status.isConnected) {
                peripheral.setNotifyValue(true, for: ch)
                foundNotify = true
            }
            if canWrite && (knownUartWriteUuids.contains(u) || activeWriteCharacteristic == nil) {
                activeWriteCharacteristic = ch
            }
        }
        if foundNotify && !status.isConnected {
            let isRadio = config.correctionMode == .radioBaseUhf
            status.isConnected = true
            status.activeCorrectionMode = config.correctionMode
            status.statusText = isRadio
                ? "Internal Radio Ch \(config.radioChannel) • Membaca NMEA..."
                : "Bluetooth RTK aktif • Membaca NMEA..."
            if isRadio && config.radioAutoSendSic {
                let cfgCopy = config
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
                    self?.sendStonexInternalRadioConfig(cfgCopy)
                }
            } else if !isRadio && !config.host.isEmpty && !config.mountpoint.isEmpty {
                startNtripStream(config)
            }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard error == nil, let data = characteristic.value, !data.isEmpty else { return }
        ingestRoverBytes(data)
    }

    // MARK: - TCP / Wi-Fi Rover Connection (Stonex Wi-Fi / Non-BLE Classic Bridge)

    private func connectTcpRover(_ cfg: RtkNtripConfig) {
        let host = NWEndpoint.Host(cfg.roverTcpHost.trimmingCharacters(in: .whitespaces))
        guard let port = NWEndpoint.Port(rawValue: UInt16(min(max(cfg.roverTcpPort, 1), 65535))) else {
            status.statusText = "Port TCP tidak valid"
            return
        }
        let conn = NWConnection(host: host, port: port, using: .tcp)
        tcpRoverConn = conn
        status = RtkClientStatus(
            isConnected: false,
            activeCorrectionMode: cfg.correctionMode,
            statusText: "Menghubungkan TCP \(cfg.roverTcpHost):\(cfg.roverTcpPort)..."
        )

        conn.stateUpdateHandler = { [weak self] st in
            guard let self else { return }
            switch st {
            case .ready:
                let isRadio = cfg.correctionMode == .radioBaseUhf
                DispatchQueue.main.async {
                    self.status.isConnected = true
                    self.status.activeCorrectionMode = cfg.correctionMode
                    self.status.statusText = isRadio
                        ? "TCP Internal Radio Ch \(cfg.radioChannel) • Membaca NMEA..."
                        : "TCP Rover aktif • Membaca NMEA..."
                }
                if isRadio && cfg.radioAutoSendSic {
                    self.netQueue.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                        self?.sendStonexInternalRadioConfig(cfg)
                    }
                } else if !isRadio && !cfg.host.isEmpty && !cfg.mountpoint.isEmpty {
                    self.startNtripStream(cfg)
                }
                self.receiveTcpLoop(conn)
            case .failed(let err):
                DispatchQueue.main.async {
                    self.status.isConnected = false
                    self.status.isNtripStreaming = false
                    self.status.statusText = "TCP gagal: \(err.localizedDescription)"
                }
            default:
                break
            }
        }
        conn.start(queue: netQueue)
    }

    private func receiveTcpLoop(_ conn: NWConnection) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 2048) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty {
                DispatchQueue.main.async { self.ingestRoverBytes(data) }
            }
            if error == nil && !isComplete && self.tcpRoverConn === conn {
                self.receiveTcpLoop(conn)
            } else if self.tcpRoverConn === conn {
                DispatchQueue.main.async {
                    self.status.isConnected = false
                    self.status.statusText = "Koneksi TCP rover terputus"
                }
            }
        }
    }

    private func writeBytesToRover(_ data: Data) {
        if let conn = tcpRoverConn {
            conn.send(content: data, completion: .idempotent)
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, let p = self.activePeripheral, let ch = self.activeWriteCharacteristic else { return }
            let writeType: CBCharacteristicWriteType = ch.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
            let chunkSize = min(120, max(20, p.maximumWriteValueLength(for: writeType)))
            var offset = 0
            while offset < data.count {
                let end = min(offset + chunkSize, data.count)
                p.writeValue(data.subdata(in: offset..<end), for: ch, type: writeType)
                offset = end
            }
        }
    }

    // MARK: - Binary-Safe NMEA & @SIC Stream Decoder

    private func ingestRoverBytes(_ data: Data) {
        status.roverBytesReceived += data.count
        for byte in data {
            let c = Character(UnicodeScalar(byte))
            if c == "\r" || c == "\n" {
                if !nmeaLineBuffer.isEmpty {
                    let line = nmeaLineBuffer
                    nmeaLineBuffer = ""
                    if line.contains("@") && line.uppercased().contains("SIC") {
                        handleSicResponse(line)
                    } else if line.contains("$") {
                        handleNmeaLine(line)
                    }
                }
            } else if c == "$" || c == "@" {
                if nmeaLineBuffer.hasPrefix("$") {
                    handleNmeaLine(nmeaLineBuffer)
                } else if nmeaLineBuffer.hasPrefix("@") && nmeaLineBuffer.uppercased().contains("SIC") {
                    handleSicResponse(nmeaLineBuffer)
                }
                nmeaLineBuffer = String(c)
            } else if !nmeaLineBuffer.isEmpty && nmeaLineBuffer.count < 220 && byte >= 32 && byte <= 126 {
                nmeaLineBuffer.append(c)
            }
        }
    }

    private func handleSicResponse(_ raw: String) {
        if raw.uppercased().contains("OK") {
            let freqStr = String(format: "%.5f", config.radioFrequencyMhz)
            status.lastRadioAck = "Rover OK • Ch \(config.radioChannel) (\(freqStr) MHz • \(config.radioProtocol.label))"
        }
    }

    private func handleNmeaLine(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let dollar = trimmed.firstIndex(of: "$") else { return }
        let clean = String(trimmed[dollar...])

        if clean.uppercased().contains("GGA") {
            latestGgaSentence = clean
        }

        if let tilt = parser.parseTiltLine(clean) {
            status.latestTilt = tilt
            onTiltReceived?(tilt)
            return
        }

        status.nmeaSentencesCount += 1
        status.lastRawNmea = String(clean.prefix(80))

        if let fix = parser.parseLine(clean, poleHeightMeters: config.effectiveAntennaHeightMeters) {
            if let stId = fix.diffStationId, fix.fixQuality != .invalid && fix.fixQuality != .single {
                if let prev = lastDiffStationId, prev != stId, config.notifyBaseCoordChange {
                    status.baseChangeAlert = "Koordinat / Stasiun Base berubah (ID \(prev) → \(stId))"
                    speakIndonesian("Perhatian, stasiun Base R T K berubah")
                }
                lastDiffStationId = stId
            }

            let prefix = config.correctionMode == .radioBaseUhf ? "Ch\(config.radioChannel) " : ""
            let ageTxt = fix.diffAgeSeconds.map { String(format: " • Age %.1fs", $0) } ?? ""
            status.latestFix = fix
            if let t = fix.tiltData { status.latestTilt = t }
            status.statusText = "\(prefix)\(fix.fixQuality.shortBadge) • \(fix.satellites) sat\(ageTxt)"
            onFixReceived?(fix)

            if rtkVoiceEnabled && fix.fixQuality != lastSpokenQuality {
                lastSpokenQuality = fix.fixQuality
                speakIndonesian(fix.fixQuality.spokenIndonesian)
            }
        }
    }

    private func speakIndonesian(_ text: String) {
        let utt = AVSpeechUtterance(string: text)
        utt.voice = AVSpeechSynthesisVoice(language: "id-ID")
        utt.rate = 0.50
        tts.stopSpeaking(at: .immediate)
        tts.speak(utt)
    }

    // MARK: - NTRIP v1/v2 Caster Stream & Sourcetable Fetch

    func fetchMountpoints(host: String, port: Int, username: String, password: String, ntripVersion: String) async -> Result<[String], Error> {
        await withCheckedContinuation { cont in
            let endpointHost = NWEndpoint.Host(host.trimmingCharacters(in: .whitespaces))
            guard let endpointPort = NWEndpoint.Port(rawValue: UInt16(min(max(port, 1), 65535))) else {
                cont.resume(returning: .failure(NSError(domain: "NTRIP", code: -1, userInfo: [NSLocalizedDescriptionKey: "Port tidak valid"])))
                return
            }
            let conn = NWConnection(host: endpointHost, port: endpointPort, using: .tcp)
            var collected = Data()
            var finished = false
            let finishOnce: (Result<[String], Error>) -> Void = { res in
                guard !finished else { return }
                finished = true
                conn.cancel()
                cont.resume(returning: res)
            }

            netQueue.asyncAfter(deadline: .now() + 8.0) {
                finishOnce(.failure(NSError(domain: "NTRIP", code: -2, userInfo: [NSLocalizedDescriptionKey: "Timeout server NTRIP"])))
            }

            conn.stateUpdateHandler = { st in
                switch st {
                case .ready:
                    let auth: String
                    if !username.isEmpty {
                        let cred = Data("\(username):\(password)".utf8).base64EncodedString()
                        auth = "Authorization: Basic \(cred)\r\n"
                    } else { auth = "" }
                    let isV2 = ntripVersion.hasPrefix("2")
                    var req = isV2 ? "GET / HTTP/1.1\r\n" : "GET / HTTP/1.0\r\n"
                    req += "Host: \(host.trimmingCharacters(in: .whitespaces)):\(port)\r\n"
                    if isV2 { req += "Ntrip-Version: Ntrip/2.0\r\n" }
                    req += "User-Agent: NTRIP AMM-Maps/7.0\r\nAccept: */*\r\nConnection: close\r\n\(auth)\r\n"
                    conn.send(content: Data(req.utf8), completion: .contentProcessed { _ in
                        func readMore() {
                            conn.receive(minimumIncompleteLength: 1, maximumLength: 4096) { data, _, isComplete, err in
                                if let data { collected.append(data) }
                                let str = String(data: collected, encoding: .ascii) ?? ""
                                if isComplete || err != nil || str.contains("ENDSOURCETABLE") || collected.count > 96_000 {
                                    var mounts: [String] = []
                                    for line in str.components(separatedBy: .newlines) {
                                        if line.hasPrefix("STR;") {
                                            let cols = line.components(separatedBy: ";")
                                            if cols.count > 1 && !cols[1].isEmpty {
                                                mounts.append(cols[1].trimmingCharacters(in: .whitespaces))
                                            }
                                        }
                                    }
                                    var uniq: [String] = []
                                    for m in mounts where !uniq.contains(m) { uniq.append(m) }
                                    finishOnce(.success(uniq))
                                } else {
                                    readMore()
                                }
                            }
                        }
                        readMore()
                    })
                case .failed(let err):
                    finishOnce(.failure(err))
                default:
                    break
                }
            }
            conn.start(queue: netQueue)
        }
    }

    private func startNtripStream(_ cfg: RtkNtripConfig) {
        ntripConn?.cancel()
        let host = NWEndpoint.Host(cfg.host.trimmingCharacters(in: .whitespaces))
        guard let port = NWEndpoint.Port(rawValue: UInt16(min(max(cfg.port, 1), 65535))) else { return }
        let conn = NWConnection(host: host, port: port, using: .tcp)
        ntripConn = conn

        conn.stateUpdateHandler = { [weak self] st in
            guard let self else { return }
            switch st {
            case .ready:
                let auth: String
                if !cfg.username.isEmpty {
                    let cred = Data("\(cfg.username):\(cfg.password)".utf8).base64EncodedString()
                    auth = "Authorization: Basic \(cred)\r\n"
                } else { auth = "" }
                let mount = cfg.mountpoint.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                let isV2 = cfg.ntripVersion.hasPrefix("2")
                var req = isV2 ? "GET /\(mount) HTTP/1.1\r\n" : "GET /\(mount) HTTP/1.0\r\n"
                req += "Host: \(cfg.host.trimmingCharacters(in: .whitespaces)):\(cfg.port)\r\n"
                if isV2 { req += "Ntrip-Version: Ntrip/2.0\r\n" }
                req += "User-Agent: NTRIP AMM-Maps/7.0\r\nAccept: */*\r\nConnection: close\r\n\(auth)\r\n"

                conn.send(content: Data(req.utf8), completion: .contentProcessed { _ in
                    self.startNtripGgaTimer(conn: conn, intervalSec: max(1, min(30, cfg.ggaIntervalSec)))
                    self.readNtripLoop(conn: conn, headerSkipped: false)
                })
            case .failed(let err):
                DispatchQueue.main.async {
                    self.status.isNtripStreaming = false
                    self.status.statusText = "NTRIP error: \(err.localizedDescription)"
                }
            default:
                break
            }
        }
        conn.start(queue: netQueue)
    }

    private func startNtripGgaTimer(conn: NWConnection, intervalSec: Int) {
        DispatchQueue.main.async { [weak self] in
            self?.ggaTimer?.invalidate()
            self?.ggaTimer = Timer.scheduledTimer(withTimeInterval: Double(intervalSec), repeats: true) { [weak self] _ in
                guard let self, let gga = self.latestGgaSentence else { return }
                conn.send(content: Data("\(gga)\r\n".utf8), completion: .idempotent)
            }
        }
    }

    private func readNtripLoop(conn: NWConnection, headerSkipped: Bool) {
        conn.receive(minimumIncompleteLength: 1, maximumLength: 2048) { [weak self] data, _, isComplete, err in
            guard let self, self.ntripConn === conn else { return }
            var nextSkipped = headerSkipped
            if let data, !data.isEmpty {
                if !nextSkipped {
                    let txt = String(data: data, encoding: .ascii) ?? ""
                    if txt.contains("ICY 200") || txt.contains("200 OK") {
                        nextSkipped = true
                        DispatchQueue.main.async { self.status.isNtripStreaming = true }
                        if let range = data.range(of: Data("\r\n\r\n".utf8)), range.upperBound < data.endIndex {
                            let rtcm = data.subdata(in: range.upperBound..<data.endIndex)
                            self.writeBytesToRover(rtcm)
                            DispatchQueue.main.async { self.status.rtcmBytesReceived += rtcm.count }
                        }
                    } else {
                        DispatchQueue.main.async {
                            self.status.isNtripStreaming = false
                            self.status.statusText = "NTRIP ditolak: \(txt.components(separatedBy: .newlines).first ?? "")"
                        }
                        conn.cancel()
                        return
                    }
                } else {
                    self.writeBytesToRover(data)
                    DispatchQueue.main.async {
                        self.status.isNtripStreaming = true
                        self.status.rtcmBytesReceived += data.count
                    }
                }
            }
            if err == nil && !isComplete && self.ntripConn === conn {
                self.readNtripLoop(conn: conn, headerSkipped: nextSkipped)
            }
        }
    }
}

// MARK: - CoreLocation + Barometer + External RTK GNSS Unified Manager

/// Manages iPhone/iPad CoreLocation GPS + Compass + CoreMotion CMAltimeter hardware barometer,
/// AND integrates Stonex / Universal Bluetooth & TCP RTK GNSS (NTRIP + Radio Base UHF + Antenna Height + IMU Tilt).
final class LocationElevationManager: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published private(set) var state = GpsLocationState()
    let rtkClient = IosRtkGnssClient()

    private let locationManager = CLLocationManager()
    private let altimeter = CMAltimeter()
    private let altimeterQueue = OperationQueue()
    private let calibrator: ElevationCalibrator
    private let barometerSupported: Bool
    private var sourceMode: GpsLocationSourceMode = .phoneGps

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
            sourceMode: .phoneGps,
            isCompassAvailable: CLLocationManager.headingAvailable(),
            elevationSource: supported ? "GPS+Baro" : "GPS",
            isBarometerSupported: supported,
            hasPermission: granted,
            isTracking: false
        )

        rtkClient.onFixReceived = { [weak self] fix in
            self?.injectExternalRtkFix(fix)
        }
        rtkClient.onTiltReceived = { [weak self] tilt in
            DispatchQueue.main.async {
                guard let self, self.sourceMode.isExternalRtk else { return }
                self.state.rtkTilt = tilt
            }
        }
    }

    deinit {
        stop()
        rtkClient.disconnect()
    }

    func setLocationSourceMode(_ mode: GpsLocationSourceMode) {
        sourceMode = mode
        DispatchQueue.main.async {
            self.state.sourceMode = mode
            if mode == .phoneGps {
                self.rtkClient.disconnect()
                self.state.rtkFixQuality = nil
                self.state.satelliteCount = nil
                self.state.hdop = nil
                self.state.hrmsMeters = nil
                self.state.diffAgeSeconds = nil
                self.state.rtkTilt = nil
                self.state.elevationSource = self.barometerSupported ? "GPS+Baro" : "GPS"
                self.startUpdates()
            } else {
                // Keep compass active for blue-dot flashlight cone, but stop phone barometer override
                if self.barometerSupported { self.altimeter.stopRelativeAltitudeUpdates() }
                if CLLocationManager.headingAvailable() { self.locationManager.startUpdatingHeading() }
                self.state.elevationSource = "RTK GNSS"
            }
        }
    }

    private func injectExternalRtkFix(_ fix: RtkNmeaFix) {
        DispatchQueue.main.async {
            self.sourceMode = .externalRtkBluetooth
            self.state.sourceMode = .externalRtkBluetooth
            self.state.latitude = fix.latitude
            self.state.longitude = fix.longitude
            self.state.altitudeMeters = fix.altitudeMeters
            self.state.gpsAltitudeMeters = fix.altitudeMeters
            self.state.accuracyMeters = fix.hrmsMeters
            self.state.hrmsMeters = fix.hrmsMeters
            self.state.rtkFixQuality = fix.fixQuality
            self.state.satelliteCount = fix.satellites
            self.state.hdop = fix.hdop
            self.state.diffAgeSeconds = fix.diffAgeSeconds
            if let t = fix.tiltData { self.state.rtkTilt = t }
            if let brg = fix.bearingDeg, !self.state.isCompassAvailable {
                self.state.bearing = brg
            }
            self.state.elevationSource = "RTK GNSS"
            self.state.hasFix = true
            self.state.hasPermission = true
            self.state.isTracking = true
        }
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

        if barometerSupported && sourceMode == .phoneGps {
            altimeter.startRelativeAltitudeUpdates(to: altimeterQueue) { [weak self] data, error in
                guard let self, error == nil, let data, self.sourceMode == .phoneGps else { return }
                let pressureHpa = data.pressure.doubleValue * 10.0
                let reading = self.calibrator.updateBarometer(pressureHpa: pressureHpa)
                DispatchQueue.main.async {
                    guard self.sourceMode == .phoneGps else { return }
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
        guard sourceMode == .phoneGps else { return }
        let reading = calibrator.calibrateToKnownElevation(knownElevationMeters)
        DispatchQueue.main.async {
            self.applyElevation(reading)
        }
    }

    func resetManualElevationCalibration() {
        guard sourceMode == .phoneGps else { return }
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
        guard sourceMode == .phoneGps else { return }
        guard let loc = locations.last else { return }
        let hasValidAlt = loc.verticalAccuracy >= 0
        let gpsAlt: Double? = hasValidAlt ? loc.altitude : nil
        let vAcc: Double? = hasValidAlt ? loc.verticalAccuracy : nil
        let reading = calibrator.updateGps(altitudeMeters: gpsAlt, verticalAccuracyMeters: vAcc)

        DispatchQueue.main.async {
            guard self.sourceMode == .phoneGps else { return }
            self.state.latitude = loc.coordinate.latitude
            self.state.longitude = loc.coordinate.longitude
            self.state.accuracyMeters = loc.horizontalAccuracy >= 0 ? loc.horizontalAccuracy : nil
            if loc.course >= 0 && !self.state.isCompassAvailable {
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
