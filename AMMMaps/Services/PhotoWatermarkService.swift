import CoreGraphics
import Foundation
import UIKit

struct PhotoWatermarkInfo {
    let title: String
    let templateLabel: String
    let latitude: Double
    let longitude: Double
    let altitudeMeters: Double?
    let utmZone: IndonesiaUtmZone
    let azimuthDeg: Double?
    let oreGrade: String
    let miningMethod: String
    let assayValue: String
    let extraSummary: String
    let timestamp: Date
}

/// Stamps a crisp PT Antareja Mahada Makmur (AMM) Survey Geotag Watermark directly onto iOS/iPadOS field photos.
enum PhotoWatermarkService {

    static func stampSurveyWatermark(on image: UIImage, info: PhotoWatermarkInfo) -> UIImage {
        let maxSide: CGFloat = 2048
        let origSize = image.size
        guard origSize.width > 0 && origSize.height > 0 else { return image }
        let scale = min(1.0, maxSide / max(origSize.width, origSize.height))
        let targetSize = CGSize(width: floor(origSize.width * scale), height: floor(origSize.height * scale))

        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1.0
        fmt.opaque = true
        let renderer = UIGraphicsImageRenderer(size: targetSize, format: fmt)

        return renderer.image { ctx in
            let cg = ctx.cgContext
            image.draw(in: CGRect(origin: .zero, size: targetSize))

            let w = targetSize.width
            let h = targetSize.height
            let unit = min(max(min(w, h) / 42.0, 14.0), 44.0)
            let pad = unit * 0.7

            // 1. Top-right PT AMM corporate badge with PT AMM Logo
            let logoImg = UIImage(named: "AMMMapsLogo")
            let badgeText = "PT ANTAREJA MAHADA MAKMUR • AMM MAPS" as NSString
            let badgeAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: unit * 0.82),
                .foregroundColor: UIColor.white
            ]
            let bSize = badgeText.size(withAttributes: badgeAttrs)
            let logoSize: CGFloat = logoImg != nil ? unit * 1.95 : 0
            let logoGap: CGFloat = logoImg != nil ? unit * 0.55 : 0
            let badgeH = max(bSize.height + pad * 1.1, logoSize + unit * 0.45)
            let badgeW = logoSize + logoGap + bSize.width + pad * 2.0
            let badgeRect = CGRect(
                x: w - badgeW - pad,
                y: pad,
                width: badgeW,
                height: badgeH
            )
            let badgePath = UIBezierPath(roundedRect: badgeRect, cornerRadius: unit * 0.48)
            UIColor(red: 10 / 255, green: 54 / 255, blue: 34 / 255, alpha: 0.88).setFill()
            badgePath.fill()
            UIColor(red: 52 / 255, green: 211 / 255, blue: 153 / 255, alpha: 0.92).setStroke()
            badgePath.lineWidth = max(1.5, unit * 0.08)
            badgePath.stroke()

            var textX = badgeRect.minX + pad
            if let logoImg {
                let logoRect = CGRect(
                    x: badgeRect.minX + pad * 0.72,
                    y: badgeRect.midY - logoSize * 0.5,
                    width: logoSize,
                    height: logoSize
                )
                let logoBg = UIBezierPath(roundedRect: logoRect, cornerRadius: unit * 0.34)
                UIColor.white.setFill()
                logoBg.fill()
                let inset = unit * 0.10
                logoImg.draw(in: logoRect.insetBy(dx: inset, dy: inset))
                textX = logoRect.maxX + logoGap
            }

            badgeText.draw(
                at: CGPoint(x: textX, y: badgeRect.midY - bSize.height * 0.5),
                withAttributes: badgeAttrs
            )

            // 2. Build bottom survey lines
            let utm = ProjectionMath.wgs84ToUtm(
                latDeg: info.latitude,
                lonDeg: info.longitude,
                forcedZone: info.utmZone.zone,
                forcedSouthern: info.utmZone.isSouthern
            )
            let hemi = utm.isSouthern ? "S" : "N"
            let df = DateFormatter()
            df.locale = Locale(identifier: "id_ID")
            df.dateFormat = "dd MMM yyyy  HH:mm:ss"
            let dateStr = df.string(from: info.timestamp)
            let elevPart = info.altitudeMeters.map { String(format: "RL %.2f m", $0) } ?? "RL —"
            let azPart = info.azimuthDeg.map { String(format: "  •  Az %.0f°", $0) } ?? ""

            var lines: [String] = []
            let cleanTitle = info.title.isEmpty ? "Titik Lapangan" : info.title
            lines.append(info.templateLabel.isEmpty ? cleanTitle : "\(cleanTitle)  •  \(info.templateLabel)")
            lines.append(String(format: "UTM %d%@: E %.2f  N %.2f  |  %@", utm.zone, hemi, utm.easting, utm.northing, elevPart))
            lines.append(String(format: "WGS84: %.6f, %.6f%@  |  %@", info.latitude, info.longitude, azPart, dateStr))

            var miningParts: [String] = []
            if !info.oreGrade.isEmpty { miningParts.append("Grade: \(info.oreGrade)") }
            if !info.miningMethod.isEmpty { miningParts.append("Metode: \(info.miningMethod)") }
            if !info.assayValue.isEmpty { miningParts.append("Assay: \(info.assayValue)") }
            if !info.extraSummary.isEmpty { miningParts.append(info.extraSummary) }
            if !miningParts.isEmpty { lines.append(miningParts.joined(separator: "  •  ")) }

            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: unit * 1.02),
                .foregroundColor: UIColor(red: 167 / 255, green: 243 / 255, blue: 208 / 255, alpha: 1.0)
            ]
            let monoAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: unit * 0.86, weight: .regular),
                .foregroundColor: UIColor.white
            ]
            let accentAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: unit * 0.90),
                .foregroundColor: UIColor(red: 253 / 255, green: 224 / 255, blue: 71 / 255, alpha: 1.0)
            ]

            let lineH = unit * 1.42
            let boxH = CGFloat(lines.count) * lineH + pad * 1.5
            let boxRect = CGRect(x: pad, y: h - boxH - pad, width: w - pad * 2, height: boxH)
            let boxPath = UIBezierPath(roundedRect: boxRect, cornerRadius: unit * 0.48)
            UIColor(red: 8 / 255, green: 15 / 255, blue: 26 / 255, alpha: 0.78).setFill()
            boxPath.fill()

            // Emerald accent strip
            cg.setFillColor(UIColor(red: 16 / 255, green: 185 / 255, blue: 129 / 255, alpha: 1.0).cgColor)
            cg.fill(CGRect(x: boxRect.minX, y: boxRect.minY, width: unit * 0.26, height: boxRect.height))

            var y = boxRect.minY + pad * 0.75
            for (idx, line) in lines.enumerated() {
                let attrs: [NSAttributedString.Key: Any]
                if idx == 0 {
                    attrs = titleAttrs
                } else if idx == lines.count - 1 && !miningParts.isEmpty {
                    attrs = accentAttrs
                } else {
                    attrs = monoAttrs
                }
                (line as NSString).draw(at: CGPoint(x: boxRect.minX + pad * 1.0, y: y), withAttributes: attrs)
                y += lineH
            }
        }
    }
}
