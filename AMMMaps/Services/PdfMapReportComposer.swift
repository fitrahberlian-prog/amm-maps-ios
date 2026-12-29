import CoreGraphics
import Foundation
import PDFKit
import UIKit

struct PrintReportOptions {
    var reportTitle: String = "PETA LAPANGAN & GRADE CONTROL"
    var pitAreaName: String = "Site PT Antareja Mahada Makmur"
    var surveyorName: String = "Fitra Berlian"
    var isLandscape: Bool = true
    var includePlacemarkTable: Bool = true
}

/// QGIS-Style Print Layout Composer generating a print-ready A4 Survey PDF Report
/// with PT Antareja Mahada Makmur corporate title block, UTM grid ticks, North Arrow,
/// Scale Bar, Layer Legend, and Placemark/Assay Summary Table (iPad Pro v5.0).
enum PdfMapReportComposer {

    static func composePdfReport(
        map: PdfMapRecord,
        mapImage: UIImage?,
        placemarks: [UserPlacemark],
        layers: [KmlLayerRecord],
        digitized: [DigitizedFeature],
        utmZone: IndonesiaUtmZone,
        options: PrintReportOptions,
        outputURL: URL
    ) throws -> URL {
        // A4 points: 595 x 842 (portrait) or 842 x 595 (landscape)
        let pageSize = options.isLandscape ? CGSize(width: 842, height: 595) : CGSize(width: 595, height: 842)
        let pageRect = CGRect(origin: .zero, size: pageSize)

        let meta: [String: Any] = [
            kCGPDFContextCreator as String: "AMM Maps v\(AMMAppVersion.short)",
            kCGPDFContextAuthor as String: options.surveyorName,
            kCGPDFContextTitle as String: options.reportTitle
        ]
        let format = UIGraphicsPDFRendererFormat()
        format.documentInfo = meta

        let renderer = UIGraphicsPDFRenderer(bounds: pageRect, format: format)
        let data = renderer.pdfData { ctx in
            // --- PAGE 1: Formal Map Layout Sheet ---
            ctx.beginPage()
            let cg = ctx.cgContext
            let margin: CGFloat = 28

            // Outer frame border
            cg.setStrokeColor(UIColor(red: 10 / 255, green: 54 / 255, blue: 34 / 255, alpha: 1).cgColor)
            cg.setLineWidth(2.0)
            cg.stroke(pageRect.insetBy(dx: margin - 6, dy: margin - 6))

            // Header Banner (PT AMM Title Block)
            let headerRect = CGRect(x: margin, y: margin, width: pageSize.width - margin * 2, height: 58)
            cg.setFillColor(UIColor(red: 10 / 255, green: 54 / 255, blue: 34 / 255, alpha: 1).cgColor)
            cg.fill(headerRect)

            let companyAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 10),
                .foregroundColor: UIColor(red: 167 / 255, green: 243 / 255, blue: 208 / 255, alpha: 1)
            ]
            let titleAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: 16),
                .foregroundColor: UIColor.white
            ]
            let metaAttrs: [NSAttributedString.Key: Any] = [
                .font: UIFont.monospacedSystemFont(ofSize: 9, weight: .medium),
                .foregroundColor: UIColor(white: 0.92, alpha: 1)
            ]

            ("PT ANTAREJA MAHADA MAKMUR (AMM) • AMM MAPS PRO" as NSString)
                .draw(at: CGPoint(x: headerRect.minX + 12, y: headerRect.minY + 8), withAttributes: companyAttrs)
            (options.reportTitle as NSString)
                .draw(at: CGPoint(x: headerRect.minX + 12, y: headerRect.minY + 23), withAttributes: titleAttrs)

            let df = DateFormatter()
            df.dateFormat = "dd MMM yyyy HH:mm"
            let rightBlock = "Area: \(options.pitAreaName)\nSurveyor: \(options.surveyorName) • \(df.string(from: Date()))\nCRS: WGS 1984 UTM \(utmZone.shortCode) • Peta: \(map.name)"
            (rightBlock as NSString).draw(
                in: CGRect(x: headerRect.maxX - 310, y: headerRect.minY + 8, width: 298, height: 46),
                withAttributes: metaAttrs
            )

            // Main Map Frame + Right Legend Sidebar
            let sidebarW: CGFloat = options.isLandscape ? 190 : 165
            let contentTop = headerRect.maxY + 12
            let contentH = pageSize.height - contentTop - margin - 26
            let mapFrame = CGRect(x: margin, y: contentTop, width: pageSize.width - margin * 2 - sidebarW - 12, height: contentH)
            let sideFrame = CGRect(x: mapFrame.maxX + 12, y: contentTop, width: sidebarW, height: contentH)

            // Draw Map Image + Placemark pins inside mapFrame
            cg.saveGState()
            cg.setFillColor(UIColor(white: 0.95, alpha: 1).cgColor)
            cg.fill(mapFrame)
            cg.clip(to: mapFrame)

            if let img = mapImage {
                let aspectImg = img.size.width / max(1, img.size.height)
                let aspectBox = mapFrame.width / max(1, mapFrame.height)
                let drawRect: CGRect
                if aspectImg > aspectBox {
                    let h = mapFrame.width / aspectImg
                    drawRect = CGRect(x: mapFrame.minX, y: mapFrame.midY - h / 2, width: mapFrame.width, height: h)
                } else {
                    let w = mapFrame.height * aspectImg
                    drawRect = CGRect(x: mapFrame.midX - w / 2, y: mapFrame.minY, width: w, height: mapFrame.height)
                }
                img.draw(in: drawRect)

                // Plot user placemarks onto the rendered GeoPDF/GeoTIFF map frame
                if !map.isOsmMap && map.transform.isGeoreferenced {
                    for pm in placemarks {
                        if let pp = map.transform.geoToPage(lat: pm.latitude, lon: pm.longitude) {
                            let sx = drawRect.minX + CGFloat(pp.x) * drawRect.width
                            let sy = drawRect.minY + CGFloat(pp.y) * drawRect.height
                            cg.setFillColor(UIColor.red.cgColor)
                            cg.fillEllipse(in: CGRect(x: sx - 4, y: sy - 4, width: 8, height: 8))
                            cg.setStrokeColor(UIColor.white.cgColor)
                            cg.setLineWidth(1.5)
                            cg.strokeEllipse(in: CGRect(x: sx - 4, y: sy - 4, width: 8, height: 8))
                            (pm.title as NSString).draw(
                                at: CGPoint(x: sx + 6, y: sy - 6),
                                withAttributes: [.font: UIFont.boldSystemFont(ofSize: 7.5), .foregroundColor: UIColor.black]
                            )
                        }
                    }
                }
            } else {
                ("Preview Peta: \(map.name)" as NSString).draw(
                    at: CGPoint(x: mapFrame.midX - 70, y: mapFrame.midY - 8),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 12), .foregroundColor: UIColor.darkGray]
                )
            }

            // Subtle UTM Grid Overlay (4x4)
            cg.setStrokeColor(UIColor.black.withAlphaComponent(0.18).cgColor)
            cg.setLineWidth(0.5)
            for i in 1..<4 {
                let gx = mapFrame.minX + mapFrame.width * CGFloat(i) / 4.0
                let gy = mapFrame.minY + mapFrame.height * CGFloat(i) / 4.0
                cg.move(to: CGPoint(x: gx, y: mapFrame.minY))
                cg.addLine(to: CGPoint(x: gx, y: mapFrame.maxY))
                cg.move(to: CGPoint(x: mapFrame.minX, y: gy))
                cg.addLine(to: CGPoint(x: mapFrame.maxX, y: gy))
            }
            cg.strokePath()
            cg.restoreGState()

            cg.setStrokeColor(UIColor.darkGray.cgColor)
            cg.setLineWidth(1.2)
            cg.stroke(mapFrame)

            // Draw North Arrow + Scale Bar inside bottom-right of mapFrame
            drawNorthArrow(in: cg, center: CGPoint(x: mapFrame.maxX - 28, y: mapFrame.minY + 34))
            drawScaleBar(in: cg, origin: CGPoint(x: mapFrame.minX + 16, y: mapFrame.maxY - 22))

            // Draw Legend Sidebar
            cg.setFillColor(UIColor(white: 0.97, alpha: 1).cgColor)
            cg.fill(sideFrame)
            cg.setStrokeColor(UIColor.lightGray.cgColor)
            cg.setLineWidth(0.8)
            cg.stroke(sideFrame)

            var sy = sideFrame.minY + 10
            ("LEGENDA & RINGKASAN" as NSString).draw(
                at: CGPoint(x: sideFrame.minX + 10, y: sy),
                withAttributes: [.font: UIFont.boldSystemFont(ofSize: 10), .foregroundColor: UIColor(red: 10 / 255, green: 54 / 255, blue: 34 / 255, alpha: 1)]
            )
            sy += 18

            let stats = [
                "• Titik Lapangan: \(placemarks.count)",
                "• Layer Aktif: \(layers.filter(\.isVisible).count) / \(layers.count)",
                "• Fitur Digitasi: \(digitized.count)",
                "• SAP 1: \(placemarks.filter { $0.oreGrade == "SAP 1" }.count)",
                "• SAP 2: \(placemarks.filter { $0.oreGrade == "SAP 2" }.count)",
                "• SAP 3: \(placemarks.filter { $0.oreGrade == "SAP 3" }.count)",
                "• Low Grade: \(placemarks.filter { $0.oreGrade == "Low grade" }.count)"
            ]
            for st in stats {
                (st as NSString).draw(
                    at: CGPoint(x: sideFrame.minX + 10, y: sy),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 9), .foregroundColor: UIColor.darkGray]
                )
                sy += 14
            }

            sy += 8
            ("DAFTAR LAYER:" as NSString).draw(
                at: CGPoint(x: sideFrame.minX + 10, y: sy),
                withAttributes: [.font: UIFont.boldSystemFont(ofSize: 9), .foregroundColor: UIColor.black]
            )
            sy += 14
            for layer in layers.prefix(10) {
                let mark = layer.isVisible ? "☑" : "☐"
                ("\(mark) \(layer.name)" as NSString).draw(
                    in: CGRect(x: sideFrame.minX + 10, y: sy, width: sideFrame.width - 18, height: 14),
                    withAttributes: [.font: UIFont.systemFont(ofSize: 8.5), .foregroundColor: UIColor.darkGray]
                )
                sy += 13
            }

            // Footer
            ("Dicetak oleh AMM Maps v\(AMMAppVersion.short) — PT Antareja Mahada Makmur" as NSString).draw(
                at: CGPoint(x: margin, y: pageSize.height - margin - 14),
                withAttributes: [.font: UIFont.italicSystemFont(ofSize: 8.5), .foregroundColor: UIColor.gray]
            )

            // --- PAGE 2: Tabulated Placemark & Assay Summary Table ---
            if options.includePlacemarkTable && !placemarks.isEmpty {
                ctx.beginPage()
                var ty = margin
                ("TABEL RINGKASAN TITIK & GRADE CONTROL / ASSAY (\(placemarks.count) Titik)" as NSString).draw(
                    at: CGPoint(x: margin, y: ty),
                    withAttributes: [.font: UIFont.boldSystemFont(ofSize: 13), .foregroundColor: UIColor(red: 10 / 255, green: 54 / 255, blue: 34 / 255, alpha: 1)]
                )
                ty += 22

                let cols: [(String, CGFloat)] = [
                    ("No", 28), ("Nama Titik", 130), ("UTM Easting", 82), ("UTM Northing", 88),
                    ("RL (m)", 52), ("Grade", 66), ("Assay", 62), ("Keterangan", pageSize.width - margin * 2 - 508)
                ]
                var cx = margin
                cg.setFillColor(UIColor(red: 15 / 255, green: 81 / 255, blue: 50 / 255, alpha: 1).cgColor)
                cg.fill(CGRect(x: margin, y: ty, width: pageSize.width - margin * 2, height: 18))
                for (hTitle, w) in cols {
                    (hTitle as NSString).draw(
                        in: CGRect(x: cx + 3, y: ty + 3, width: w - 6, height: 14),
                        withAttributes: [.font: UIFont.boldSystemFont(ofSize: 8.5), .foregroundColor: UIColor.white]
                    )
                    cx += w
                }
                ty += 20

                for (idx, pm) in placemarks.prefix(40).enumerated() {
                    if ty > pageSize.height - margin - 20 { break }
                    let u = ProjectionMath.wgs84ToUtm(
                        latDeg: pm.latitude, lonDeg: pm.longitude,
                        forcedZone: utmZone.zone, forcedSouthern: utmZone.isSouthern
                    )
                    if idx % 2 == 1 {
                        cg.setFillColor(UIColor(white: 0.96, alpha: 1).cgColor)
                        cg.fill(CGRect(x: margin, y: ty - 1, width: pageSize.width - margin * 2, height: 15))
                    }
                    let vals = [
                        "\(idx + 1)",
                        pm.title,
                        String(format: "%.2f", u.easting),
                        String(format: "%.2f", u.northing),
                        pm.altitude.map { String(format: "%.1f", $0) } ?? "-",
                        pm.oreGrade.isEmpty ? "-" : pm.oreGrade,
                        pm.assayValue.isEmpty ? "-" : pm.assayValue,
                        pm.description
                    ]
                    var rx = margin
                    for (ci, val) in vals.enumerated() {
                        let w = cols[ci].1
                        (val as NSString).draw(
                            in: CGRect(x: rx + 3, y: ty, width: w - 6, height: 14),
                            withAttributes: [.font: UIFont.systemFont(ofSize: 8), .foregroundColor: UIColor.black]
                        )
                        rx += w
                    }
                    ty += 15
                }
            }
        }

        try data.write(to: outputURL, options: .atomic)
        return outputURL
    }

    private static func drawNorthArrow(in cg: CGContext, center: CGPoint) {
        cg.saveGState()
        cg.setFillColor(UIColor.white.withAlphaComponent(0.88).cgColor)
        cg.fillEllipse(in: CGRect(x: center.x - 18, y: center.y - 18, width: 36, height: 36))
        cg.setStrokeColor(UIColor.darkGray.cgColor)
        cg.setLineWidth(1.0)
        cg.strokeEllipse(in: CGRect(x: center.x - 18, y: center.y - 18, width: 36, height: 36))

        cg.beginPath()
        cg.move(to: CGPoint(x: center.x, y: center.y - 12))
        cg.addLine(to: CGPoint(x: center.x + 6, y: center.y + 8))
        cg.addLine(to: CGPoint(x: center.x, y: center.y + 3))
        cg.addLine(to: CGPoint(x: center.x - 6, y: center.y + 8))
        cg.closePath()
        cg.setFillColor(UIColor(red: 15 / 255, green: 81 / 255, blue: 50 / 255, alpha: 1).cgColor)
        cg.fillPath()

        ("N" as NSString).draw(
            at: CGPoint(x: center.x - 4, y: center.y - 25),
            withAttributes: [.font: UIFont.boldSystemFont(ofSize: 9), .foregroundColor: UIColor.black]
        )
        cg.restoreGState()
    }

    private static func drawScaleBar(in cg: CGContext, origin: CGPoint) {
        cg.saveGState()
        cg.setFillColor(UIColor.white.withAlphaComponent(0.85).cgColor)
        cg.fill(CGRect(x: origin.x - 4, y: origin.y - 14, width: 112, height: 22))
        cg.setFillColor(UIColor.black.cgColor)
        cg.fill(CGRect(x: origin.x, y: origin.y, width: 50, height: 5))
        cg.setStrokeColor(UIColor.black.cgColor)
        cg.setLineWidth(1.0)
        cg.stroke(CGRect(x: origin.x, y: origin.y, width: 100, height: 5))
        ("0         50        100 m" as NSString).draw(
            at: CGPoint(x: origin.x, y: origin.y - 12),
            withAttributes: [.font: UIFont.monospacedSystemFont(ofSize: 7.5, weight: .bold), .foregroundColor: UIColor.black]
        )
        cg.restoreGState()
    }
}
