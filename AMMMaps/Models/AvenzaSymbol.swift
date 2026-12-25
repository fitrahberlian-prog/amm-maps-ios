import UIKit

enum AvenzaSymbolGroup: String, CaseIterable {
    case avenzaPins = "Avenza Symbols"
    case classicPins = "Classic Symbols"
    case mapIcons = "Map & Field Symbols"

    var title: String { rawValue }
}

enum AvenzaAnchor {
    case bottomCenter
    case center
}

struct AvenzaSymbol: Identifiable, Hashable {
    let id: String
    let displayName: String
    let fileName: String
    let group: AvenzaSymbolGroup
    let fallbackColorHex: String
    let anchor: AvenzaAnchor
    let bundleInKmzIconsDir: Bool

    init(
        id: String,
        displayName: String,
        fileName: String,
        group: AvenzaSymbolGroup,
        fallbackColorHex: String,
        anchor: AvenzaAnchor,
        bundleInKmzIconsDir: Bool = false
    ) {
        self.id = id
        self.displayName = displayName
        self.fileName = fileName
        self.group = group
        self.fallbackColorHex = fallbackColorHex
        self.anchor = anchor
        self.bundleInKmzIconsDir = bundleInKmzIconsDir
    }

    var avenzaRemoteHref: String {
        "http://download.avenza.com/images/pdfmaps_icons/\(fileName)"
    }

    var kmzBundledHref: String {
        "icons/\(fileName)"
    }
}

enum AvenzaSymbolCatalog {
    static let allSymbols: [AvenzaSymbol] = [
        // --- AVENZA SYMBOLS (10 Teardrop Pins) ---
        AvenzaSymbol(id: "red_pin", displayName: "Red Pin", fileName: "red_pin.png", group: .avenzaPins, fallbackColorHex: "#E53935", anchor: .bottomCenter),
        AvenzaSymbol(id: "blue_pin", displayName: "Blue Pin", fileName: "blue_pin.png", group: .avenzaPins, fallbackColorHex: "#2196F3", anchor: .bottomCenter),
        AvenzaSymbol(id: "green_pin", displayName: "Green Pin", fileName: "green_pin.png", group: .avenzaPins, fallbackColorHex: "#2E7D32", anchor: .bottomCenter),
        AvenzaSymbol(id: "yellow_pin", displayName: "Yellow Pin", fileName: "yellow_pin.png", group: .avenzaPins, fallbackColorHex: "#FBC02D", anchor: .bottomCenter),
        AvenzaSymbol(id: "orange_pin", displayName: "Orange Pin", fileName: "orange_pin.png", group: .avenzaPins, fallbackColorHex: "#FB8C00", anchor: .bottomCenter),
        AvenzaSymbol(id: "gray_pin", displayName: "Gray Pin", fileName: "gray_pin.png", group: .avenzaPins, fallbackColorHex: "#607D8B", anchor: .bottomCenter),
        AvenzaSymbol(id: "indigo_pin", displayName: "Indigo Pin", fileName: "indigo_pin.png", group: .avenzaPins, fallbackColorHex: "#5C6BC0", anchor: .bottomCenter),
        AvenzaSymbol(id: "pink_pin", displayName: "Pink Pin", fileName: "pink_pin.png", group: .avenzaPins, fallbackColorHex: "#EC407A", anchor: .bottomCenter),
        AvenzaSymbol(id: "purple_pin", displayName: "Purple Pin", fileName: "purple_pin.png", group: .avenzaPins, fallbackColorHex: "#8E24AA", anchor: .bottomCenter),
        AvenzaSymbol(id: "teal_pin", displayName: "Teal Pin", fileName: "teal_pin.png", group: .avenzaPins, fallbackColorHex: "#00897B", anchor: .bottomCenter),

        // --- CLASSIC SYMBOLS (10 Pushpins) ---
        AvenzaSymbol(id: "red_pin_classic", displayName: "Red Pin (Classic)", fileName: "red_pin_classic.png", group: .classicPins, fallbackColorHex: "#E53935", anchor: .bottomCenter, bundleInKmzIconsDir: true),
        AvenzaSymbol(id: "blue_pin_classic", displayName: "Blue Pin (Classic)", fileName: "blue_pin_classic.png", group: .classicPins, fallbackColorHex: "#2196F3", anchor: .bottomCenter, bundleInKmzIconsDir: true),
        AvenzaSymbol(id: "green_pin_classic", displayName: "Green Pin (Classic)", fileName: "green_pin_classic.png", group: .classicPins, fallbackColorHex: "#2E7D32", anchor: .bottomCenter, bundleInKmzIconsDir: true),
        AvenzaSymbol(id: "yellow_pin_classic", displayName: "Yellow Pin (Classic)", fileName: "yellow_pin_classic.png", group: .classicPins, fallbackColorHex: "#FBC02D", anchor: .bottomCenter, bundleInKmzIconsDir: true),
        AvenzaSymbol(id: "orange_pin_classic", displayName: "Orange Pin (Classic)", fileName: "orange_pin_classic.png", group: .classicPins, fallbackColorHex: "#FB8C00", anchor: .bottomCenter, bundleInKmzIconsDir: true),
        AvenzaSymbol(id: "gray_pin_classic", displayName: "Gray Pin (Classic)", fileName: "gray_pin_classic.png", group: .classicPins, fallbackColorHex: "#607D8B", anchor: .bottomCenter, bundleInKmzIconsDir: true),
        AvenzaSymbol(id: "indigo_pin_classic", displayName: "Indigo Pin (Classic)", fileName: "indigo_pin_classic.png", group: .classicPins, fallbackColorHex: "#5C6BC0", anchor: .bottomCenter, bundleInKmzIconsDir: true),
        AvenzaSymbol(id: "pink_pin_classic", displayName: "Pink Pin (Classic)", fileName: "pink_pin_classic.png", group: .classicPins, fallbackColorHex: "#EC407A", anchor: .bottomCenter, bundleInKmzIconsDir: true),
        AvenzaSymbol(id: "purple_pin_classic", displayName: "Purple Pin (Classic)", fileName: "purple_pin_classic.png", group: .classicPins, fallbackColorHex: "#8E24AA", anchor: .bottomCenter, bundleInKmzIconsDir: true),
        AvenzaSymbol(id: "teal_pin_classic", displayName: "Teal Pin (Classic)", fileName: "teal_pin_classic.png", group: .classicPins, fallbackColorHex: "#00897B", anchor: .bottomCenter, bundleInKmzIconsDir: true),

        // --- MAP & FIELD SYMBOLS (22 Avenza Pictograms) ---
        AvenzaSymbol(id: "Alert", displayName: "Alert", fileName: "Alert.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Parking", displayName: "Parking", fileName: "Parking.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "FirstAid", displayName: "First Aid", fileName: "FirstAid.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Information", displayName: "Information", fileName: "Information.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Water", displayName: "Water", fileName: "Water.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Food", displayName: "Food", fileName: "Food.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Telephone", displayName: "Telephone", fileName: "Telephone.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Hiking", displayName: "Hiking", fileName: "Hiking.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Climbing", displayName: "Climbing", fileName: "Climbing.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Biking", displayName: "Biking", fileName: "Biking.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Beach", displayName: "Beach", fileName: "Beach.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Boating", displayName: "Boating", fileName: "Boating.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "BoatLaunch", displayName: "Boat Launch", fileName: "BoatLaunch.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Canoeing", displayName: "Canoeing", fileName: "Canoeing.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Fishing", displayName: "Fishing", fileName: "Fishing.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Archery", displayName: "Archery", fileName: "Archery.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "CrossCountrySkiing", displayName: "Cross Country Skiing", fileName: "CrossCountrySkiing.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Golfing", displayName: "Golfing", fileName: "Golfing.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Hunting", displayName: "Hunting", fileName: "Hunting.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Swimming", displayName: "Swimming", fileName: "Swimming.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "Skiing", displayName: "Skiing", fileName: "Skiing.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center),
        AvenzaSymbol(id: "HorsebackRiding", displayName: "Horseback Riding", fileName: "HorsebackRiding.png", group: .mapIcons, fallbackColorHex: "#1E293B", anchor: .center)
    ]

    static let defaultSymbol: AvenzaSymbol = allSymbols[0]

    private static let byIdLower: [String: AvenzaSymbol] = Dictionary(
        uniqueKeysWithValues: allSymbols.map { ($0.id.lowercased(), $0) }
    )

    static func byId(_ id: String?) -> AvenzaSymbol {
        guard let raw = id?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return defaultSymbol
        }
        return byIdLower[raw.lowercased()] ?? defaultSymbol
    }

    static func resolveFromIconHref(_ href: String?, fallbackColorArgb: UInt32? = nil) -> AvenzaSymbol {
        if let href, !href.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let trimmed = href.trimmingCharacters(in: .whitespacesAndNewlines)
            let noQuery = trimmed.components(separatedBy: "?").first ?? trimmed
            let lastSeg = noQuery.replacingOccurrences(of: "\\", with: "/").components(separatedBy: "/").last ?? noQuery
            let stem = (lastSeg as NSString).deletingPathExtension
            let cleaned = stem.replacingOccurrences(of: #"(\s+\d+)+$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)

            if let match = byIdLower[cleaned.lowercased()] { return match }

            let compact = cleaned.replacingOccurrences(of: #"[\s_-]+"#, with: "", options: .regularExpression).lowercased()
            if let found = allSymbols.first(where: {
                $0.id.replacingOccurrences(of: "_", with: "").lowercased() == compact ||
                $0.displayName.replacingOccurrences(of: #"[\s()]+"#, with: "", options: .regularExpression).lowercased() == compact
            }) {
                return found
            }

            let lower = cleaned.lowercased()
            if lower.contains("ylw") || lower.contains("yellow") { return byId("yellow_pin") }
            if lower.contains("blu") || lower.contains("blue") { return byId("blue_pin") }
            if lower.contains("grn") || lower.contains("green") { return byId("green_pin") }
            if lower.contains("org") || lower.contains("orange") { return byId("orange_pin") }
            if lower.contains("pink") { return byId("pink_pin") }
            if lower.contains("purple") { return byId("purple_pin") }
            if lower.contains("teal") || lower.contains("ltblu") { return byId("teal_pin") }
            if lower.contains("gry") || lower.contains("gray") || lower.contains("wht") { return byId("gray_pin") }
            if lower.contains("red") { return byId("red_pin") }
        }
        if let argb = fallbackColorArgb {
            return nearestPin(for: argb)
        }
        return defaultSymbol
    }

    private static func nearestPin(for argb: UInt32) -> AvenzaSymbol {
        let r = Int((argb >> 16) & 0xFF)
        let g = Int((argb >> 8) & 0xFF)
        let b = Int(argb & 0xFF)
        var best = defaultSymbol
        var bestDist = Int.max
        for sym in allSymbols where sym.group == .avenzaPins {
            let hex = UInt32(sym.fallbackColorHex.replacingOccurrences(of: "#", with: ""), radix: 16) ?? 0xE53935
            let sr = Int((hex >> 16) & 0xFF)
            let sg = Int((hex >> 8) & 0xFF)
            let sb = Int(hex & 0xFF)
            let d = (r - sr) * (r - sr) + (g - sg) * (g - sg) + (b - sb) * (b - sb)
            if d < bestDist {
                bestDist = d
                best = sym
            }
        }
        return best
    }
}

final class AvenzaIconCache {
    static let shared = AvenzaIconCache()
    private var cache: [String: UIImage] = [:]
    private let lock = NSLock()

    func image(for symbolId: String) -> UIImage? {
        let sym = AvenzaSymbolCatalog.byId(symbolId)
        lock.lock()
        if let cached = cache[sym.id] {
            lock.unlock()
            return cached
        }
        lock.unlock()

        let stem = (sym.fileName as NSString).deletingPathExtension
        let url = Bundle.main.url(forResource: stem, withExtension: "png", subdirectory: "avenza_icons")
            ?? Bundle.main.url(forResource: stem, withExtension: "png")
        guard let url, let data = try? Data(contentsOf: url), let img = UIImage(data: data) else {
            return nil
        }

        lock.lock()
        cache[sym.id] = img
        lock.unlock()
        return img
    }

    func iconData(for symbolId: String) -> Data? {
        let sym = AvenzaSymbolCatalog.byId(symbolId)
        let stem = (sym.fileName as NSString).deletingPathExtension
        let url = Bundle.main.url(forResource: stem, withExtension: "png", subdirectory: "avenza_icons")
            ?? Bundle.main.url(forResource: stem, withExtension: "png")
        return url.flatMap { try? Data(contentsOf: $0) }
    }
}
