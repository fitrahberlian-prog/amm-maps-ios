import CoreGraphics
import Foundation
import UIKit

// MARK: - 1. Cross-Section (Penampang Melintang) Engine (iPad Pro)

struct CrossSectionCurve: Identifiable {
    let id = UUID().uuidString
    let name: String
    let colorHex: UInt32
    /// Pairs of (chainageMeters, elevationRL)
    let samples: [(chainage: Double, rl: Double)]
}

struct CrossSectionBlockCell: Identifiable {
    let id = UUID().uuidString
    let chainageStart: Double
    let chainageEnd: Double
    let rlBottom: Double
    let rlTop: Double
    let value: Double
    let colorHex: UInt32
}

struct CrossSectionResult: Identifiable {
    let id = UUID().uuidString
    let startUtmLabel: String
    let endUtmLabel: String
    let totalLengthMeters: Double
    let azimuthDeg: Double
    let curves: [CrossSectionCurve]
    let blockCells: [CrossSectionBlockCell]
    let blockVarName: String?
    let minRL: Double
    let maxRL: Double
}

enum CrossSectionAnalyzer {

    static func generateSection(
        startGeo: GeoPoint,
        endGeo: GeoPoint,
        utmZone: IndonesiaUtmZone,
        activeMap: PdfMapRecord?,
        loadedModels: [(name: String, model: Mining3DModel)],
        sampleCount: Int = 120
    ) -> CrossSectionResult {
        let uStart = ProjectionMath.wgs84ToUtm(
            latDeg: startGeo.latitude,
            lonDeg: startGeo.longitude,
            forcedZone: utmZone.zone,
            forcedSouthern: utmZone.isSouthern
        )
        let uEnd = ProjectionMath.wgs84ToUtm(
            latDeg: endGeo.latitude,
            lonDeg: endGeo.longitude,
            forcedZone: uStart.zone,
            forcedSouthern: uStart.isSouthern
        )
        let dE = uEnd.easting - uStart.easting
        let dN = uEnd.northing - uStart.northing
        let totalLen = max(1.0, hypot(dE, dN))
        let az = fmod(atan2(dE, dN) * 180.0 / .pi + 360.0, 360.0)
        let hemi = uStart.isSouthern ? "S" : "N"

        var curves: [CrossSectionCurve] = []
        var blockCells: [CrossSectionBlockCell] = []
        var blockVarName: String? = nil

        // 1. Sample active GeoTIFF DEM if available
        if let map = activeMap, map.isRasterTiff, map.transform.isGeoreferenced,
           let grid = try? GeoTiffTerrainAnalyzer.loadElevationGrid(from: map, maxGridDim: 320) {
            var pts: [(Double, Double)] = []
            for i in 0...sampleCount {
                let t = Double(i) / Double(sampleCount)
                let e = uStart.easting + dE * t
                let n = uStart.northing + dN * t
                let gp = ProjectionMath.utmToWgs84(easting: e, northing: n, zone: uStart.zone, isSouthern: uStart.isSouthern)
                if let page = map.transform.geoToPage(lat: gp.latitude, lon: gp.longitude) {
                    let col = Int(round(page.x * Double(grid.width - 1)))
                    let row = Int(round(page.y * Double(grid.height - 1)))
                    if col >= 0 && col < grid.width && row >= 0 && row < grid.height {
                        let z = grid.values[row * grid.width + col]
                        if z.isFinite { pts.append((t * totalLen, z)) }
                    }
                }
            }
            if pts.count >= 2 {
                curves.append(CrossSectionCurve(name: "DEM: \(map.name)", colorHex: 0x38BDF8, samples: pts))
            }
        }

        // 2. Slice loaded 3D Triangulations (.00t / .dtm) & Block Models (.bmf / .mdl)
        let meshColors: [UInt32] = [0xF97316, 0x22C55E, 0xEAB308, 0xA855F7, 0xEC4899]
        var meshIdx = 0
        let corridorHalfWidth = max(4.0, totalLen * 0.025)

        for (layerName, model) in loadedModels {
            switch model {
            case .mesh(_, _, let mesh):
                guard !mesh.triangles.isEmpty else { continue }
                var samples: [(Double, Double)] = []
                for i in 0...sampleCount {
                    let t = Double(i) / Double(sampleCount)
                    let px = uStart.easting + dE * t
                    let py = uStart.northing + dN * t
                    if let z = sampleMeshElevation(mesh: mesh, x: px, y: py) {
                        samples.append((t * totalLen, z))
                    }
                }
                if samples.count >= 2 {
                    let col = meshColors[meshIdx % meshColors.count]
                    meshIdx += 1
                    curves.append(CrossSectionCurve(name: layerName, colorHex: col, samples: samples))
                }

            case .blockModel(_, _, let bm):
                guard !bm.blocks.isEmpty else { continue }
                let primaryVar = bm.variables.first(where: { !$0.isCategorical }) ?? bm.variables.first
                blockVarName = primaryVar?.name ?? "Grade"
                let vMin = primaryVar?.minVal ?? 0
                let vMax = max(vMin + 1e-6, primaryVar?.maxVal ?? 1)
                let ux = dE / totalLen
                let uy = dN / totalLen

                for (bIdx, b) in bm.blocks.enumerated() {
                    let rx = b.cx - uStart.easting
                    let ry = b.cy - uStart.northing
                    let along = rx * ux + ry * uy
                    let perp = abs(-rx * uy + ry * ux)
                    let halfSpan = max(b.dx, b.dy) * 0.65
                    if along >= -halfSpan && along <= totalLen + halfSpan && perp <= max(corridorHalfWidth, halfSpan) {
                        let rawVal: Double = {
                            if let pv = primaryVar, bIdx < pv.numericValues.count, pv.numericValues[bIdx].isFinite {
                                return pv.numericValues[bIdx]
                            }
                            return b.cz
                        }()
                        let norm = max(0, min(1, (rawVal - vMin) / (vMax - vMin)))
                        blockCells.append(CrossSectionBlockCell(
                            chainageStart: max(0, along - b.dx * 0.5),
                            chainageEnd: min(totalLen, along + b.dx * 0.5),
                            rlBottom: b.cz - b.dz * 0.5,
                            rlTop: b.cz + b.dz * 0.5,
                            value: rawVal,
                            colorHex: gradeRampHex(norm)
                        ))
                        if blockCells.count >= 1800 { break }
                    }
                }
            }
        }

        var lo = Double.greatestFiniteMagnitude
        var hi = -Double.greatestFiniteMagnitude
        for c in curves {
            for s in c.samples {
                if s.rl < lo { lo = s.rl }
                if s.rl > hi { hi = s.rl }
            }
        }
        for cell in blockCells {
            if cell.rlBottom < lo { lo = cell.rlBottom }
            if cell.rlTop > hi { hi = cell.rlTop }
        }
        if lo > hi { lo = 0; hi = 100 }
        let pad = max(2.0, (hi - lo) * 0.12)

        return CrossSectionResult(
            startUtmLabel: String(format: "%d%@ E%.0f N%.0f", uStart.zone, hemi, uStart.easting, uStart.northing),
            endUtmLabel: String(format: "%d%@ E%.0f N%.0f", uEnd.zone, hemi, uEnd.easting, uEnd.northing),
            totalLengthMeters: totalLen,
            azimuthDeg: az,
            curves: curves,
            blockCells: blockCells,
            blockVarName: blockVarName,
            minRL: lo - pad,
            maxRL: hi + pad
        )
    }

    static func sampleMeshElevation(mesh: Mining3DMesh, x: Double, y: Double) -> Double? {
        guard x >= mesh.minBound.x && x <= mesh.maxBound.x && y >= mesh.minBound.y && y <= mesh.maxBound.y else { return nil }
        var bestZ: Double? = nil
        let verts = mesh.vertices
        for tri in mesh.triangles {
            let i0 = tri.a, i1 = tri.b, i2 = tri.c
            guard i0 >= 0 && i1 >= 0 && i2 >= 0 && i0 < verts.count && i1 < verts.count && i2 < verts.count else { continue }
            let a = verts[i0], b = verts[i1], c = verts[i2]
            if x < min(a.x, min(b.x, c.x)) || x > max(a.x, max(b.x, c.x)) { continue }
            if y < min(a.y, min(b.y, c.y)) || y > max(a.y, max(b.y, c.y)) { continue }
            let denom = (b.y - c.y) * (a.x - c.x) + (c.x - b.x) * (a.y - c.y)
            guard abs(denom) > 1e-9 else { continue }
            let w1 = ((b.y - c.y) * (x - c.x) + (c.x - b.x) * (y - c.y)) / denom
            let w2 = ((c.y - a.y) * (x - c.x) + (a.x - c.x) * (y - c.y)) / denom
            let w3 = 1.0 - w1 - w2
            if w1 >= -1e-4 && w2 >= -1e-4 && w3 >= -1e-4 {
                let z = w1 * a.z + w2 * b.z + w3 * c.z
                if bestZ == nil || z > bestZ! { bestZ = z }
            }
        }
        return bestZ
    }

    private static func gradeRampHex(_ t: Double) -> UInt32 {
        switch t {
        case ..<0.25: return 0x2563EB
        case ..<0.50: return 0x06B6D4
        case ..<0.72: return 0x22C55E
        case ..<0.88: return 0xEAB308
        default: return 0xEF4444
        }
    }
}

// MARK: - 2. Cut & Fill Volume Calculator (Compare 2 Surfaces on iPad Pro)

struct CutFillResult: Identifiable {
    let id = UUID().uuidString
    let baseName: String
    let compareName: String
    let gridSpacingMeters: Double
    let cutVolumeM3: Double
    let fillVolumeM3: Double
    let netVolumeM3: Double
    let affectedAreaHa: Double
    let maxCutDepthM: Double
    let maxFillHeightM: Double
    let sampledCellCount: Int
    let heatmapImage: UIImage?
}

enum CutFillVolumeCalculator {

    static func compute(
        baseMesh: Mining3DMesh,
        compareMesh: Mining3DMesh,
        gridSpacingMeters: Double = 5.0
    ) -> CutFillResult {
        let minX = max(baseMesh.minBound.x, compareMesh.minBound.x)
        let maxX = min(baseMesh.maxBound.x, compareMesh.maxBound.x)
        let minY = max(baseMesh.minBound.y, compareMesh.minBound.y)
        let maxY = min(baseMesh.maxBound.y, compareMesh.maxBound.y)

        guard maxX > minX && maxY > minY else {
            return CutFillResult(
                baseName: baseMesh.title,
                compareName: compareMesh.title,
                gridSpacingMeters: gridSpacingMeters,
                cutVolumeM3: 0, fillVolumeM3: 0, netVolumeM3: 0,
                affectedAreaHa: 0, maxCutDepthM: 0, maxFillHeightM: 0,
                sampledCellCount: 0, heatmapImage: nil
            )
        }

        // Cap grid resolution at 140x140 so calculation finishes smoothly on iPad in < 1 second
        let rawCols = Int(ceil((maxX - minX) / max(0.5, gridSpacingMeters)))
        let rawRows = Int(ceil((maxY - minY) / max(0.5, gridSpacingMeters)))
        let scaleDown = max(1.0, Double(max(rawCols, rawRows)) / 120.0)
        let step = max(0.5, gridSpacingMeters * scaleDown)
        let cols = max(2, Int(ceil((maxX - minX) / step)))
        let rows = max(2, Int(ceil((maxY - minY) / step)))
        let cellArea = step * step

        var cutVol = 0.0
        var fillVol = 0.0
        var maxCut = 0.0
        var maxFill = 0.0
        var validCells = 0
        var deltas = [Double](repeating: .nan, count: cols * rows)

        for r in 0..<rows {
            let y = maxY - (Double(r) + 0.5) * step
            for c in 0..<cols {
                let x = minX + (Double(c) + 0.5) * step
                guard let zBase = CrossSectionAnalyzer.sampleMeshElevation(mesh: baseMesh, x: x, y: y),
                      let zComp = CrossSectionAnalyzer.sampleMeshElevation(mesh: compareMesh, x: x, y: y) else {
                    continue
                }
                let diff = zComp - zBase // negative = cut (excavation), positive = fill
                deltas[r * cols + c] = diff
                validCells += 1
                if diff < 0 {
                    let d = -diff
                    cutVol += d * cellArea
                    if d > maxCut { maxCut = d }
                } else if diff > 0 {
                    fillVol += diff * cellArea
                    if diff > maxFill { maxFill = diff }
                }
            }
        }

        let img = renderHeatmap(deltas: deltas, cols: cols, rows: rows, maxAbs: max(1.0, max(maxCut, maxFill)))

        return CutFillResult(
            baseName: baseMesh.title,
            compareName: compareMesh.title,
            gridSpacingMeters: step,
            cutVolumeM3: cutVol,
            fillVolumeM3: fillVol,
            netVolumeM3: fillVol - cutVol,
            affectedAreaHa: (Double(validCells) * cellArea) / 10_000.0,
            maxCutDepthM: maxCut,
            maxFillHeightM: maxFill,
            sampledCellCount: validCells,
            heatmapImage: img
        )
    }

    private static func renderHeatmap(deltas: [Double], cols: Int, rows: Int, maxAbs: Double) -> UIImage? {
        var rgba = [UInt8](repeating: 0, count: cols * rows * 4)
        for i in 0..<(cols * rows) {
            let d = deltas[i]
            let off = i * 4
            if !d.isFinite {
                rgba[off] = 15; rgba[off + 1] = 23; rgba[off + 2] = 42; rgba[off + 3] = 255
                continue
            }
            let ratio = min(1.0, abs(d) / maxAbs)
            if d < -0.05 {
                // Cut = crimson/orange
                rgba[off] = UInt8(min(255, Int(120 + 135 * ratio)))
                rgba[off + 1] = UInt8(max(20, Int(100 * (1.0 - ratio))))
                rgba[off + 2] = 38
                rgba[off + 3] = 255
            } else if d > 0.05 {
                // Fill = cyan/blue
                rgba[off] = 30
                rgba[off + 1] = UInt8(min(255, Int(110 + 120 * (1.0 - ratio))))
                rgba[off + 2] = UInt8(min(255, Int(150 + 105 * ratio)))
                rgba[off + 3] = 255
            } else {
                // Zero-change = neutral slate-green
                rgba[off] = 34; rgba[off + 1] = 95; rgba[off + 2] = 70; rgba[off + 3] = 255
            }
        }
        let data = Data(rgba)
        guard let provider = CGDataProvider(data: data as CFData),
              let cg = CGImage(
                width: cols, height: rows,
                bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: cols * 4,
                space: CGColorSpaceCreateDeviceRGB(),
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ) else { return nil }
        return UIImage(cgImage: cg)
    }
}
