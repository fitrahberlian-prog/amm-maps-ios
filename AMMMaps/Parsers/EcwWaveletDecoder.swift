import CoreGraphics
import Foundation
import UIKit

/// Clean-room, pure-Swift ERDAS ECW (v1, v2, v3) Wavelet Decoder & Auto-GeoTIFF Converter.
/// Implements the open ECW binary format specification (pyramid stages, v1/v2 headers, v3 ISO-BMFF
/// `ecwh`/`ihdr`/`gtif`/`ecwc` boxes, all 6 entropy codecs — raw, empty, zero-run words, prefix tree,
/// adaptive arithmetic 16-bit & byte-delta — exact wavelet synthesis, and YCbCr→RGB conversion)
/// with zero external libraries so iPad AMM Maps automatically decodes & displays `.ecw` pixels
/// as georeferenced GeoTIFF imagery without needing QGIS!
enum EcwWaveletDecoder {
    enum DecodeError: LocalizedError {
        case invalidFile(String)
        case unsupported(String)

        var errorDescription: String? {
            switch self {
            case .invalidFile(let msg): return "Format ECW tidak valid: \(msg)"
            case .unsupported(let msg): return "Fitur ECW belum didukung: \(msg)"
            }
        }
    }

    struct StageInfo {
        let width: Int
        let height: Int
        let quantSteps: [UInt32]
        let tilesAcross: Int
        let tilesDown: Int
        let firstTileIndex: Int
    }

    struct TileRange {
        let offset: Int
        let length: Int
    }

    struct Header {
        let version: Int
        let colorModel: UInt8   // 0=unspec, 1=gray, 2=YCbCr, 3=multiband, 4=RGB
        let width: Int
        let height: Int
        let bands: Int
        let quantDivisor: UInt16
        let tileWidth: Int
        let tileHeight: Int
        let cellSizeX: Double
        let cellSizeY: Double   // normally negative
        let originX: Double
        let originY: Double
        let datum: String
        let projection: String
        let epsgCode: Int?
        let stages: [StageInfo]
        let tiles: [TileRange]
    }

    struct DecodedRaster {
        let header: Header
        let width: Int
        let height: Int
        let channels: Int       // 1 (Gray) or 3 (RGB)
        let pixels: [UInt8]     // Interleaved row-major
        let scaledCellSizeX: Double
        let scaledCellSizeY: Double
    }

    // MARK: - Public API

    /// Automatically decodes an `.ecw` file at the sharpest wavelet pyramid resolution fitting within `maxDimension`
    /// and writes a standard georeferenced GeoTIFF (`.tif`) directly to `outputTiffURL`.
    static func convertEcwToGeoTiff(
        ecwURL: URL,
        outputTiffURL: URL,
        fallbackUtmZone: IndonesiaUtmZone,
        maxDimension: Int = 2400
    ) throws -> DecodedRaster {
        let data = try Data(contentsOf: ecwURL, options: .mappedIfSafe)
        let decoded = try decode(data: data, maxDimension: maxDimension)
        let epsg = decoded.header.epsgCode ?? detectEpsg(
            projection: decoded.header.projection,
            fallbackUtmZone: fallbackUtmZone
        )
        let tiffData = writeBaselineGeoTiff(
            width: decoded.width,
            height: decoded.height,
            channels: decoded.channels,
            pixels: decoded.pixels,
            originX: decoded.header.originX,
            originY: decoded.header.originY,
            cellSizeX: abs(decoded.scaledCellSizeX),
            cellSizeY: abs(decoded.scaledCellSizeY),
            epsgCode: epsg
        )
        try tiffData.write(to: outputTiffURL, options: .atomic)
        return decoded
    }

    static func decode(data: Data, maxDimension: Int = 2400) throws -> DecodedRaster {
        let hdr = try parseHeader(data: data)

        // Choose highest-detail pyramid stage whose reconstructed output fits safely within maxDimension
        // Reconstructing stage s produces the grid of stage s+1 (or full W x H when s == L-1).
        let L = hdr.stages.count
        var targetStage = L - 1
        var outW = hdr.width
        var outH = hdr.height

        for s in 0..<L {
            let nextW = (s + 1 < L) ? hdr.stages[s + 1].width : hdr.width
            let nextH = (s + 1 < L) ? hdr.stages[s + 1].height : hdr.height
            if max(nextW, nextH) <= maxDimension || s == 0 {
                targetStage = s
                outW = nextW
                outH = nextH
            } else {
                break
            }
        }

        // Guard against extreme memory even at coarsest stage
        guard outW > 0, outH > 0, outW * outH <= 18_000_000 else {
            throw DecodeError.unsupported("Dimensi level dasar ECW terlalu besar (\(outW)×\(outH) px).")
        }

        let outputChannels: Int
        switch hdr.colorModel {
        case 1: outputChannels = 1
        case 2:
            guard hdr.bands >= 3 else { throw DecodeError.invalidFile("ECW YCbCr membutuhkan >= 3 band.") }
            outputChannels = 3
        default:
            outputChannels = min(hdr.bands, 3)
        }

        let bandsToDecode = (hdr.colorModel == 2) ? 3 : outputChannels
        let qDiv = Float(hdr.quantDivisor)

        // Reconstruct each needed band through stages 0 ... targetStage
        var reconstructedBands: [[Float]] = Array(repeating: [], count: bandsToDecode)
        for b in 0..<bandsToDecode {
            var basePlane: [Float] = []
            for s in 0...targetStage {
                let st = hdr.stages[s]
                let nextW = (s + 1 < L) ? hdr.stages[s + 1].width : hdr.width
                let nextH = (s + 1 < L) ? hdr.stages[s + 1].height : hdr.height
                let stepF = Float(st.quantSteps[b]) / qDiv

                let subbandCount = (s == 0) ? 4 : 3
                var s0 = (s == 0) ? [Float](repeating: 0, count: st.width * st.height) : basePlane
                var s1 = [Float](repeating: 0, count: st.width * st.height)
                var s2 = [Float](repeating: 0, count: st.width * st.height)
                var s3 = [Float](repeating: 0, count: st.width * st.height)

                for ty in 0..<st.tilesDown {
                    let yStart = ty * hdr.tileHeight
                    let th = min(hdr.tileHeight, st.height - yStart)
                    for tx in 0..<st.tilesAcross {
                        let xStart = tx * hdr.tileWidth
                        let tw = min(hdr.tileWidth, st.width - xStart)
                        let tileIdx = st.firstTileIndex + ty * st.tilesAcross + tx
                        guard tileIdx < hdr.tiles.count else { continue }
                        let tr = hdr.tiles[tileIdx]
                        if tr.length == 0 { continue }

                        let tileEnd = tr.offset + tr.length
                        guard tr.offset >= 0, tileEnd <= data.count else { continue }

                        let totalStreams = hdr.bands * subbandCount
                        let tableBytes = 4 * max(0, totalStreams - 1)
                        guard tr.length >= tableBytes else { continue }

                        let firstBandStream = b * subbandCount
                        for sb in 0..<subbandCount {
                            let streamIdx = firstBandStream + sb
                            let relStart: Int
                            if streamIdx == 0 {
                                relStart = tableBytes
                            } else {
                                let aOff = Int(readU32BE(data, tr.offset + (streamIdx - 1) * 4))
                                relStart = tableBytes + aOff
                            }
                            let absStart = tr.offset + relStart
                            guard absStart < tileEnd else { continue }

                            let coeffs = try decodeCoefficientStream(data: data, start: absStart, end: tileEnd, count: tw * th)
                            let targetSub = (s == 0) ? sb : (sb + 1)

                            for row in 0..<th {
                                let dstRowOff = (yStart + row) * st.width + xStart
                                let srcRowOff = row * tw
                                switch targetSub {
                                case 0:
                                    for col in 0..<tw { s0[dstRowOff + col] = Float(coeffs[srcRowOff + col]) * stepF }
                                case 1:
                                    for col in 0..<tw { s1[dstRowOff + col] = Float(coeffs[srcRowOff + col]) * stepF }
                                case 2:
                                    for col in 0..<tw { s2[dstRowOff + col] = Float(coeffs[srcRowOff + col]) * stepF }
                                default:
                                    for col in 0..<tw { s3[dstRowOff + col] = Float(coeffs[srcRowOff + col]) * stepF }
                                }
                            }
                        }
                    }
                }

                // Exact ECW Wavelet Stage Synthesis (docs/SPEC.md Section 6)
                basePlane = reconstructStage(s0: s0, s1: s1, s2: s2, s3: s3, w: st.width, h: st.height, outW: nextW, outH: nextH)
            }
            reconstructedBands[b] = basePlane
        }

        // Convert to interleaved 8-bit RGB or Grayscale (docs/SPEC.md Section 8)
        let pixelCount = outW * outH
        var pixels = [UInt8](repeating: 0, count: pixelCount * outputChannels)

        if hdr.colorModel == 2 && outputChannels == 3 {
            let yBand = reconstructedBands[0]
            let cbBand = reconstructedBands[1]
            let crBand = reconstructedBands[2]
            for i in 0..<pixelCount {
                let yv = yBand[i]
                let cb = cbBand[i]
                let cr = crBand[i]
                let r = yv + 1.402 * cr
                let g = (yv + (-0.34414) * cb) + (-0.71414) * cr
                let bl = yv + 1.772 * cb
                let p = i * 3
                pixels[p] = clampU8(r)
                pixels[p + 1] = clampU8(g)
                pixels[p + 2] = clampU8(bl)
            }
        } else if outputChannels == 1 {
            let b0 = reconstructedBands[0]
            for i in 0..<pixelCount { pixels[i] = clampU8(b0[i]) }
        } else {
            for i in 0..<pixelCount {
                let p = i * outputChannels
                for c in 0..<outputChannels {
                    pixels[p + c] = clampU8(reconstructedBands[c][i])
                }
            }
        }

        let scaleX = Double(hdr.width) / Double(outW)
        let scaleY = Double(hdr.height) / Double(outH)
        return DecodedRaster(
            header: hdr,
            width: outW,
            height: outH,
            channels: outputChannels,
            pixels: pixels,
            scaledCellSizeX: hdr.cellSizeX * scaleX,
            scaledCellSizeY: hdr.cellSizeY * scaleY
        )
    }

    // MARK: - Header Parsing (ECW v1, v2, and v3 ISO-BMFF)

    static func parseHeader(data: Data) throws -> Header {
        guard data.count >= 24 else {
            throw DecodeError.invalidFile("File terlalu pendek (< 24 byte).")
        }
        if data[0] == 0x65 {
            return try parseV1V2Header(data: data)
        }
        if data[0] == 0x00 && data[1] == 0x00 && data[2] == 0x00 && data[3] == 0x10 {
            return try parseV3Header(data: data)
        }
        throw DecodeError.invalidFile("Magic byte ECW v1/v2/v3 tidak dikenali.")
    }

    private static func parseV1V2Header(data: Data) throws -> Header {
        let ver = Int(data[1])
        guard ver == 1 || ver == 2 else {
            throw DecodeError.unsupported("Versi header ECW \(ver) tidak didukung.")
        }
        let colorModel = data[3]
        let stageCount = Int(data[4])
        let subbands = Int(data[5])
        let width = Int(readU32BE(data, 6))
        let height = Int(readU32BE(data, 10))
        let bands = Int(readU16BE(data, 14))
        let qDiv = readU16BE(data, 16)
        let tw = Int(readU16BE(data, 18))
        let th = Int(readU16BE(data, 20))

        guard stageCount >= 1, subbands == 4, width > 0, height > 0, bands >= 1, qDiv != 0, tw > 0, th > 0 else {
            throw DecodeError.invalidFile("Parameter header ECW v\(ver) tidak valid.")
        }

        var cellX = 1.0, cellY = -1.0, origX = 0.0, origY = 0.0
        var datum = "RAW", proj = "RAW"
        var pos = 22

        if ver == 2 {
            guard data.count >= 89 else { throw DecodeError.invalidFile("Header ECW v2 terpotong.") }
            cellX = readDoubleLE(data, 25)
            cellY = readDoubleLE(data, 33)
            origX = readDoubleLE(data, 41)
            origY = readDoubleLE(data, 49)
            datum = readAsciiZ(data, 57, 16)
            proj = readAsciiZ(data, 73, 16)
            pos = 89
        }

        var stages: [StageInfo] = []
        var totalTiles = 0
        for s in 0..<stageCount {
            let recLen = 9 + 4 * bands
            guard pos + recLen <= data.count else { throw DecodeError.invalidFile("Stage record \(s) terpotong.") }
            let sw = Int(readU32BE(data, pos + 1))
            let sh = Int(readU32BE(data, pos + 5))
            var qSteps: [UInt32] = []
            for b in 0..<bands {
                qSteps.append(readU32BE(data, pos + 9 + b * 4))
            }
            pos += recLen
            let ta = (sw + tw - 1) / tw
            let td = (sh + th - 1) / th
            stages.append(StageInfo(width: sw, height: sh, quantSteps: qSteps, tilesAcross: ta, tilesDown: td, firstTileIndex: totalTiles))
            totalTiles += ta * td
        }

        // Tile directory (SPEC 3.2)
        guard pos + 5 <= data.count else { throw DecodeError.invalidFile("Direktori tile ECW terpotong.") }
        let dirPayloadTotal = Int(readU32BE(data, pos))
        guard dirPayloadTotal >= 1, pos + 4 + dirPayloadTotal <= data.count else {
            throw DecodeError.invalidFile("Panjang direktori tile ECW tidak valid.")
        }
        let dirStart = pos + 4
        let dirEnd = dirStart + dirPayloadTotal
        let dataStart = dirEnd

        let expectedBytes = 8 * (totalTiles + 1)
        let dirBytes = try decodeDirectoryBytes(data: data, start: dirStart, end: dirEnd, expectedByteCount: expectedBytes)

        var offsets: [Int] = []
        offsets.reserveCapacity(totalTiles + 1)
        for i in 0...totalTiles {
            offsets.append(Int(readU64LE(dirBytes, i * 8)))
        }
        var tiles: [TileRange] = []
        tiles.reserveCapacity(totalTiles)
        for i in 0..<totalTiles {
            let o0 = offsets[i]
            let o1 = offsets[i + 1]
            let len = max(0, o1 - o0)
            tiles.append(TileRange(offset: dataStart + o0, length: len))
        }

        let epsg = detectEpsg(projection: proj, fallbackUtmZone: IndonesiaUtmCatalog.auto)
        return Header(
            version: ver,
            colorModel: colorModel,
            width: width,
            height: height,
            bands: bands,
            quantDivisor: qDiv,
            tileWidth: tw,
            tileHeight: th,
            cellSizeX: cellX,
            cellSizeY: cellY,
            originX: origX,
            originY: origY,
            datum: datum,
            projection: proj,
            epsgCode: epsg,
            stages: stages,
            tiles: tiles
        )
    }

    private static func parseV3Header(data: Data) throws -> Header {
        var colorModel: UInt8 = 4
        var width = 0, height = 0, bands = 0, stageCount = 0, tw = 0, th = 0
        var cellX = 1.0, cellY = -1.0, origX = 0.0, origY = 0.0
        var epsgCode: Int? = nil
        var ecwcRange: Range<Int>? = nil
        var foundIhdr = false

        func scanBoxes(in range: Range<Int>, handler: (String, Range<Int>) throws -> Void) throws {
            var pos = range.lowerBound
            while pos + 8 <= range.upperBound {
                let len32 = UInt64(readU32BE(data, pos))
                let typeStr = String(data: data.subdata(in: (pos + 4)..<(pos + 8)), encoding: .isoLatin1) ?? ""
                let boxEnd: Int
                let payloadStart: Int
                if len32 == 1 {
                    guard pos + 16 <= range.upperBound else { break }
                    let len64 = readU64BE(data, pos + 8)
                    guard len64 >= 16 else { throw DecodeError.invalidFile("Box v3 ukuran tidak valid.") }
                    boxEnd = min(range.upperBound, pos + Int(len64))
                    payloadStart = pos + 16
                } else if len32 == 0 {
                    boxEnd = range.upperBound
                    payloadStart = pos + 8
                } else {
                    guard len32 >= 8 else { throw DecodeError.invalidFile("Box v3 < 8 byte.") }
                    boxEnd = min(range.upperBound, pos + Int(len32))
                    payloadStart = pos + 8
                }
                guard boxEnd > pos else { break }
                if payloadStart <= boxEnd {
                    try handler(typeStr, payloadStart..<boxEnd)
                }
                pos = boxEnd
            }
        }

        try scanBoxes(in: 0..<data.count) { boxType, payload in
            switch boxType {
            case "ecwh":
                try scanBoxes(in: payload) { subType, subPayload in
                    if subType == "ihdr" && subPayload.count >= 22 {
                        let p = subPayload.lowerBound
                        colorModel = data[p + 2]
                        height = Int(readU32BE(data, p + 3))
                        width = Int(readU32BE(data, p + 7))
                        bands = Int(readU16BE(data, p + 11))
                        stageCount = Int(data[p + 13])
                        tw = Int(readU16BE(data, p + 15))
                        th = Int(readU16BE(data, p + 17))
                        foundIhdr = true
                    }
                }
            case "gtif":
                var gp = payload.lowerBound + 5
                while gp + 6 <= payload.upperBound {
                    let tag = readU16BE(data, gp)
                    let tLen = Int(readU32BE(data, gp + 2))
                    gp += 6
                    guard gp + tLen <= payload.upperBound else { break }
                    if tag == 33550 && tLen >= 16 {
                        cellX = readDoubleLE(data, gp)
                        cellY = -abs(readDoubleLE(data, gp + 8))
                    } else if tag == 33922 && tLen >= 48 {
                        origX = readDoubleLE(data, gp + 24)
                        origY = readDoubleLE(data, gp + 32)
                    } else if tag == 34735 && tLen >= 16 {
                        let nShorts = tLen / 2
                        var idx = 4
                        while idx + 3 < nShorts {
                            let key = readU16LE(data, gp + idx * 2)
                            let loc = readU16LE(data, gp + (idx + 1) * 2)
                            let val = Int(readU16LE(data, gp + (idx + 3) * 2))
                            if (key == 2048 || key == 3072) && loc == 0 && val != 0 && val != 32767 {
                                epsgCode = val
                            }
                            idx += 4
                        }
                    }
                    gp += tLen
                }
            case "ecwc":
                ecwcRange = payload
            default:
                break
            }
        }

        guard foundIhdr, let ecwc = ecwcRange, stageCount >= 1, width > 0, height > 0, bands >= 1, tw > 0, th > 0 else {
            throw DecodeError.invalidFile("Box ihdr/ecwc pada ECW v3 tidak lengkap.")
        }

        var pos = ecwc.lowerBound
        var stages: [StageInfo] = []
        var totalTiles = 0
        for s in 0..<stageCount {
            let recLen = 9 + 4 * bands
            guard pos + recLen <= ecwc.upperBound else { throw DecodeError.invalidFile("Stage v3 \(s) terpotong.") }
            let sw = Int(readU32BE(data, pos + 1))
            let sh = Int(readU32BE(data, pos + 5))
            var qSteps: [UInt32] = []
            for b in 0..<bands { qSteps.append(readU32BE(data, pos + 9 + b * 4)) }
            pos += recLen
            let ta = (sw + tw - 1) / tw
            let td = (sh + th - 1) / th
            stages.append(StageInfo(width: sw, height: sh, quantSteps: qSteps, tilesAcross: ta, tilesDown: td, firstTileIndex: totalTiles))
            totalTiles += ta * td
        }

        guard pos + 5 <= ecwc.upperBound else { throw DecodeError.invalidFile("Block table v3 terpotong.") }
        pos += 4 // skip u32 BE length
        let encId = data[pos]
        pos += 1
        guard encId == 1 else {
            throw DecodeError.unsupported("Block table ECW v3 terkompresi (encoding=\(encId)) belum didukung.")
        }
        guard pos + totalTiles * 12 <= ecwc.upperBound else {
            throw DecodeError.invalidFile("Entri tile ECW v3 terpotong.")
        }

        var tiles: [TileRange] = []
        tiles.reserveCapacity(totalTiles)
        for _ in 0..<totalTiles {
            let off = Int(readU64LE(data, pos))
            let len = Int(readU32LE(data, pos + 8))
            tiles.append(TileRange(offset: off, length: len))
            pos += 12
        }

        let projStr = epsgCode.map { "EPSG:\($0)" } ?? "RAW"
        return Header(
            version: 3,
            colorModel: colorModel,
            width: width,
            height: height,
            bands: bands,
            quantDivisor: 1,
            tileWidth: tw,
            tileHeight: th,
            cellSizeX: cellX,
            cellSizeY: cellY,
            originX: origX,
            originY: origY,
            datum: "WGS84",
            projection: projStr,
            epsgCode: epsgCode,
            stages: stages,
            tiles: tiles
        )
    }

    // MARK: - Wavelet Stage Synthesis (docs/SPEC.md Section 6)

    private static func reconstructStage(
        s0: [Float], s1: [Float], s2: [Float], s3: [Float],
        w: Int, h: Int, outW: Int, outH: Int
    ) -> [Float] {
        var out = [Float](repeating: 0, count: outW * outH)
        let wMax = w - 1
        let hMax = h - 1

        @inline(__always) func clamp(_ v: Int, _ hi: Int) -> Int {
            v < 0 ? 0 : (v > hi ? hi : v)
        }

        for Y in 0..<outH {
            let yEven = (Y & 1) == 0
            let r0 = clamp(yEven ? (Y / 2 - 1) : ((Y - 1) / 2), hMax)
            let r1 = clamp(yEven ? (Y / 2) : ((Y - 1) / 2 + 1), hMax)
            let row0 = r0 * w
            let row1 = r1 * w
            let outRow = Y * outW

            for X in 0..<outW {
                let xEven = (X & 1) == 0
                let ca = clamp(xEven ? (X / 2 - 1) : ((X - 1) / 2), wMax)
                let cb = clamp(xEven ? (X / 2) : ((X - 1) / 2 + 1), wMax)

                let i0a = row0 + ca, i0b = row0 + cb
                let i1a = row1 + ca, i1b = row1 + cb

                let val: Float
                if yEven && xEven {
                    let b = ((s1[i0b] + s1[i1b]) + s2[i1a]) + s2[i1b]
                    let c = ((s3[i0a] + s3[i0b]) + s3[i1a]) + s3[i1b]
                    val = (s0[i1b] - b * 0.5) + c * 0.25
                } else if yEven && !xEven {
                    let a = (s0[i1a] + s0[i1b]) - (s3[i0a] + s3[i1a])
                    let b = ((s1[i0a] + s1[i0b]) + s1[i1a]) + s1[i1b]
                    val = (a * 0.5 - b * 0.25) + s2[i1a]
                } else if !yEven && xEven {
                    let a = (s0[i0b] + s0[i1b]) - (s3[i0a] + s3[i0b])
                    let c = ((s2[i0a] + s2[i0b]) + s2[i1a]) + s2[i1b]
                    val = (a * 0.5 + s1[i0b]) - c * 0.25
                } else {
                    let a = ((s0[i0a] + s0[i0b]) + s0[i1a]) + s0[i1b]
                    let b = ((s1[i0a] + s1[i0b]) + s2[i0a]) + s2[i1a]
                    val = (a * 0.25 + b * 0.5) + s3[i0a]
                }
                out[outRow + X] = val
            }
        }
        return out
    }

    // MARK: - Entropy Decoders (Encodings 1, 2, 3, 4, 5, 6 — docs/SPEC.md Section 5)

    private struct ByteCursor {
        let data: Data
        var pos: Int
        let end: Int

        mutating func next() -> UInt8? {
            guard pos < end else { return nil }
            let b = data[pos]
            pos += 1
            return b
        }

        mutating func nextOrZero() -> UInt8 {
            guard pos < end else { return 0 }
            let b = data[pos]
            pos += 1
            return b
        }

        mutating func nextU16LE() -> UInt16? {
            guard pos + 2 <= end else { return nil }
            let v = UInt16(data[pos]) | (UInt16(data[pos + 1]) << 8)
            pos += 2
            return v
        }
    }

    private final class ArithDecoder {
        var cur: ByteCursor
        var low: UInt32
        var width: UInt32
        var curByte: UInt32

        var cum = [UInt32](repeating: 0, count: 258)
        var counts = [UInt16](repeating: 16, count: 257)
        var lookup = [UInt16](repeating: 0, count: 256)
        var interval: UInt32 = 18
        var increment: UInt16 = 0
        var countdown: Int32 = 0
        var carry: UInt32 = 0

        init(cursor: ByteCursor) {
            var c = cursor
            _ = c.nextOrZero() // ignore first payload byte p
            let b1 = UInt32(c.nextOrZero())
            self.cur = c
            self.curByte = b1
            self.low = b1 >> 1
            self.width = 128
            for x in 241..<257 { counts[x] = 15 }
            adjust()
        }

        private func adjust() {
            if carry != 0 {
                increment = increment &+ 1
                countdown = Int32(carry)
                carry = 0
                return
            }
            if interval < 2000 { interval = min(interval * 2, 2000) }
            var suffix: UInt32 = 0
            for x in stride(from: 256, through: 1, by: -1) {
                suffix = suffix &+ UInt32(counts[x])
                cum[x] = 4096 &- suffix
            }
            cum[0] = 0
            cum[257] = 4096

            var x = 0
            for q in 0..<256 {
                let t = UInt32(q) << 4
                while x < 256 && cum[x + 1] <= t { x += 1 }
                lookup[q] = UInt16(x)
            }

            var sum: UInt32 = 0
            for idx in 0..<257 {
                counts[idx] = (counts[idx] >> 1) | 1
                sum += UInt32(counts[idx])
            }
            let m: UInt32 = sum < 4096 ? (4096 - sum) : 0
            increment = UInt16(m / interval)
            carry = m % interval
            countdown = Int32(interval - carry)
        }

        func nextSymbol() -> UInt32 {
            while width <= (1 << 23) {
                low = (low << 8) | ((curByte << 7) & 0xFF)
                curByte = UInt32(cur.nextOrZero())
                low |= curByte >> 1
                width <<= 8
            }
            let step = width >> 12
            if step == 0 { return 256 }
            let t = min(low / step, 4095)
            var x = Int(lookup[Int((t >> 4) & 255)])
            while x < 256 && cum[x + 1] <= t { x += 1 }

            let c0 = cum[x]
            let c1 = cum[x + 1]
            low = low &- (step &* c0)
            if c1 < 4096 {
                width = step &* (c1 &- c0)
            } else {
                width = width &- (step &* c0)
            }

            if countdown <= 0 { adjust() }
            countdown -= 1
            counts[x] = counts[x] &+ increment
            return UInt32(x)
        }
    }

    private static let leafFlag: UInt32 = 1 << 31

    private static func parsePrefixTree(_ cur: inout ByteCursor) throws -> (root: UInt32, inner: [(UInt32, UInt32)]) {
        guard let maxNodesU16 = cur.nextU16LE() else { throw DecodeError.invalidFile("Prefix tree terpotong.") }
        let maxNodes = Int(maxNodesU16)
        var inner: [(UInt32, UInt32)] = []
        var open: [(Int, Int)] = []
        var parsed = 0
        var root: UInt32 = leafFlag

        while true {
            guard parsed < maxNodes else { throw DecodeError.invalidFile("Prefix tree melebihi batas node.") }
            parsed += 1
            guard let t = cur.next() else { throw DecodeError.invalidFile("Prefix tree terpotong.") }
            let node: UInt32
            if t == 0 {
                inner.append((leafFlag, leafFlag))
                node = UInt32(inner.count - 1)
            } else if (t & 0x40) != 0 {
                let tu = UInt32(t)
                node = leafFlag | (((tu & 0x30) << 10) | (tu & 0x0F))
            } else {
                guard let w = cur.nextU16LE() else { throw DecodeError.invalidFile("Leaf word prefix tree terpotong.") }
                node = leafFlag | UInt32(w)
            }

            if open.isEmpty {
                root = node
            } else {
                let lastIdx = open.count - 1
                let parent = open[lastIdx].0
                let filled = open[lastIdx].1
                if filled == 0 { inner[parent].0 = node } else { inner[parent].1 = node }
                open[lastIdx].1 = filled + 1
            }

            if (node & leafFlag) == 0 {
                open.append((Int(node), 0))
            } else {
                while let last = open.last, last.1 == 2 { open.removeLast() }
                if open.isEmpty { break }
            }
        }
        return (root, inner)
    }

    private static func decodeCoefficientStream(data: Data, start: Int, end: Int, count: Int) throws -> [Int16] {
        var out = [Int16](repeating: 0, count: count)
        var cur = ByteCursor(data: data, pos: start, end: end)
        guard let encId = cur.next() else { return out }

        switch encId {
        case 5: // Empty
            return out
        case 1: // Raw i16 LE
            for i in 0..<count {
                guard let u = cur.nextU16LE() else { break }
                out[i] = Int16(bitPattern: u)
            }
            return out
        case 6: // Zero-run words
            var i = 0
            while i < count {
                guard let v = cur.nextU16LE() else { break }
                if (v & 0x8000) != 0 {
                    let run = Int(v & 0x7FFF)
                    if run == 0 { break }
                    i += run
                } else {
                    out[i] = (v & 0x4000) != 0 ? -Int16(v & 0x3FFF) : Int16(v)
                    i += 1
                }
            }
            return out
        case 2: // Prefix code
            let (root, inner) = try parsePrefixTree(&cur)
            var bitBuf: UInt32 = 0
            var bitCount: Int = 0
            var i = 0
            while i < count {
                var r = root
                while (r & leafFlag) == 0 {
                    if bitCount == 0 {
                        bitBuf = UInt32(cur.nextOrZero())
                        bitCount = 8
                    }
                    let bit = bitBuf & 1
                    bitBuf >>= 1
                    bitCount -= 1
                    let pair = inner[Int(r)]
                    r = (bit == 0) ? pair.0 : pair.1
                }
                let v = UInt16(r & 0xFFFF)
                if (v & 0x8000) != 0 {
                    let run = Int(v & 0x7FFF)
                    if run == 0 { break }
                    i += run
                } else {
                    out[i] = (v & 0x4000) != 0 ? -Int16(v & 0x3FFF) : Int16(v)
                    i += 1
                }
            }
            return out
        case 3: // Adaptive arithmetic 16-bit LE
            let ac = ArithDecoder(cursor: cur)
            for i in 0..<count {
                let lo = ac.nextSymbol()
                let hi = ac.nextSymbol()
                if lo > 255 || hi > 255 { break }
                out[i] = Int16(bitPattern: UInt16(lo) | (UInt16(hi) << 8))
            }
            return out
        case 4: // Adaptive arithmetic byte deltas
            let ac = ArithDecoder(cursor: cur)
            let hi = ac.nextSymbol()
            let lo = ac.nextSymbol()
            if hi > 255 || lo > 255 { return out }
            var z = Int16(bitPattern: (UInt16(hi) << 8) | UInt16(lo))
            for i in 0..<count {
                let sym = ac.nextSymbol()
                if sym > 255 { break }
                let delta = Int8(bitPattern: UInt8(sym))
                z = z &+ Int16(delta)
                out[i] = z
            }
            return out
        default:
            throw DecodeError.unsupported("Encoding stream ECW tidak dikenal (\(encId)).")
        }
    }

    private static func decodeDirectoryBytes(data: Data, start: Int, end: Int, expectedByteCount: Int) throws -> Data {
        var cur = ByteCursor(data: data, pos: start, end: end)
        guard let encId = cur.next() else { throw DecodeError.invalidFile("Direktori tile kosong.") }

        switch encId {
        case 1:
            guard cur.pos + expectedByteCount <= end else { throw DecodeError.invalidFile("Direktori raw terpotong.") }
            return data.subdata(in: cur.pos..<(cur.pos + expectedByteCount))
        case 5:
            return Data(count: expectedByteCount)
        case 3:
            let ac = ArithDecoder(cursor: cur)
            var out = [UInt8](repeating: 0, count: expectedByteCount)
            for i in 0..<expectedByteCount {
                let s = ac.nextSymbol()
                if s > 255 { break }
                out[i] = UInt8(s)
            }
            return Data(out)
        case 2, 4, 6:
            let wordCount = (expectedByteCount + 1) / 2
            let coeffs = try decodeCoefficientStream(data: data, start: start, end: end, count: wordCount)
            var out = [UInt8]()
            out.reserveCapacity(wordCount * 2)
            for c in coeffs {
                let u = UInt16(bitPattern: c)
                out.append(UInt8(u & 0xFF))
                out.append(UInt8(u >> 8))
            }
            return Data(out.prefix(expectedByteCount))
        default:
            throw DecodeError.unsupported("Encoding direktori ECW tidak dikenal (\(encId)).")
        }
    }

    // MARK: - Baseline GeoTIFF Writer (100% Native, Zero External Dependencies)

    static func writeBaselineGeoTiff(
        width: Int,
        height: Int,
        channels: Int,
        pixels: [UInt8],
        originX: Double,
        originY: Double,
        cellSizeX: Double,
        cellSizeY: Double,
        epsgCode: Int?
    ) -> Data {
        let isGeo = (cellSizeX > 0 && cellSizeY > 0 && (originX != 0 || originY != 0))
        let spp = (channels == 1) ? 1 : 3
        let photoInterp: UInt16 = (spp == 1) ? 1 : 2 // 1 = BlackIsZero, 2 = RGB

        // Build IFD entries (must be strictly ascending by tag ID!)
        struct IfdEntry {
            let tag: UInt16
            let type: UInt16
            let count: UInt32
            let valueOrOffset: UInt32
        }

        // Extra payload area sits right after the IFD, before pixel strip data
        var extraBytes = Data()
        func appendExtra(_ d: Data) -> Int {
            let rel = extraBytes.count
            extraBytes.append(d)
            if extraBytes.count % 2 != 0 { extraBytes.append(0) }
            return rel
        }

        var bitsPerSampleRel = -1
        if spp == 3 {
            var bps = Data()
            appendU16LE(&bps, 8); appendU16LE(&bps, 8); appendU16LE(&bps, 8)
            bitsPerSampleRel = appendExtra(bps)
        }

        var pixelScaleRel = -1
        var tiepointRel = -1
        var geoKeyRel = -1
        var geoKeyCount: UInt32 = 0

        if isGeo {
            var ps = Data()
            appendDoubleLE(&ps, cellSizeX)
            appendDoubleLE(&ps, cellSizeY)
            appendDoubleLE(&ps, 0.0)
            pixelScaleRel = appendExtra(ps)

            var tp = Data()
            appendDoubleLE(&tp, 0.0); appendDoubleLE(&tp, 0.0); appendDoubleLE(&tp, 0.0)
            appendDoubleLE(&tp, originX); appendDoubleLE(&tp, originY); appendDoubleLE(&tp, 0.0)
            tiepointRel = appendExtra(tp)

            if let epsg = epsgCode {
                var gk = Data()
                let isGeographic = (epsg == 4326)
                // Header: Version=1, KeyRev=1, MinorRev=0, NumKeys=2
                appendU16LE(&gk, 1); appendU16LE(&gk, 1); appendU16LE(&gk, 0); appendU16LE(&gk, 2)
                // Key 1024 GTModelTypeGeoKey: 1 = Projected, 2 = Geographic
                appendU16LE(&gk, 1024); appendU16LE(&gk, 0); appendU16LE(&gk, 1); appendU16LE(&gk, isGeographic ? 2 : 1)
                // Key 3072 (ProjectedCSTypeGeoKey) or 2048 (GeographicTypeGeoKey)
                appendU16LE(&gk, isGeographic ? 2048 : 3072); appendU16LE(&gk, 0); appendU16LE(&gk, 1); appendU16LE(&gk, UInt16(epsg & 0xFFFF))
                geoKeyRel = appendExtra(gk)
                geoKeyCount = 12
            }
        }

        let numEntries = 10 + (isGeo ? (epsgCode != nil ? 3 : 2) : 0)
        let ifdOffset = 8
        let ifdSize = 2 + numEntries * 12 + 4
        let extraBase = ifdOffset + ifdSize
        let pixelBase = extraBase + extraBytes.count

        var entries: [IfdEntry] = [
            IfdEntry(tag: 256, type: 4, count: 1, valueOrOffset: UInt32(width)),                  // ImageWidth
            IfdEntry(tag: 257, type: 4, count: 1, valueOrOffset: UInt32(height)),                 // ImageLength
            IfdEntry(tag: 258, type: 3, count: UInt32(spp), valueOrOffset: spp == 3 ? UInt32(extraBase + bitsPerSampleRel) : 8), // BitsPerSample
            IfdEntry(tag: 259, type: 3, count: 1, valueOrOffset: 1),                              // Compression = None
            IfdEntry(tag: 262, type: 3, count: 1, valueOrOffset: UInt32(photoInterp)),            // PhotometricInterpretation
            IfdEntry(tag: 273, type: 4, count: 1, valueOrOffset: UInt32(pixelBase)),              // StripOffsets
            IfdEntry(tag: 277, type: 3, count: 1, valueOrOffset: UInt32(spp)),                    // SamplesPerPixel
            IfdEntry(tag: 278, type: 4, count: 1, valueOrOffset: UInt32(height)),                 // RowsPerStrip
            IfdEntry(tag: 279, type: 4, count: 1, valueOrOffset: UInt32(pixels.count)),           // StripByteCounts
            IfdEntry(tag: 284, type: 3, count: 1, valueOrOffset: 1)                               // PlanarConfiguration = Chunky
        ]
        if isGeo {
            entries.append(IfdEntry(tag: 33550, type: 12, count: 3, valueOrOffset: UInt32(extraBase + pixelScaleRel)))
            entries.append(IfdEntry(tag: 33922, type: 12, count: 6, valueOrOffset: UInt32(extraBase + tiepointRel)))
            if geoKeyRel >= 0 {
                entries.append(IfdEntry(tag: 34735, type: 3, count: geoKeyCount, valueOrOffset: UInt32(extraBase + geoKeyRel)))
            }
        }
        entries.sort { $0.tag < $1.tag }

        var out = Data()
        out.reserveCapacity(pixelBase + pixels.count)
        // Little-endian TIFF header ("II", 42, IFD offset 8)
        out.append(contentsOf: [0x49, 0x49])
        appendU16LE(&out, 42)
        appendU32LE(&out, UInt32(ifdOffset))

        appendU16LE(&out, UInt16(entries.count))
        for e in entries {
            appendU16LE(&out, e.tag)
            appendU16LE(&out, e.type)
            appendU32LE(&out, e.count)
            appendU32LE(&out, e.valueOrOffset)
        }
        appendU32LE(&out, 0) // Next IFD offset = 0
        out.append(extraBytes)
        out.append(contentsOf: pixels)
        return out
    }

    // MARK: - Utilities

    private static func detectEpsg(projection: String, fallbackUtmZone: IndonesiaUtmZone) -> Int? {
        let up = projection.uppercased()
        if up.hasPrefix("SUTM"), let z = Int(up.dropFirst(4)), (1...60).contains(z) { return 32700 + z }
        if up.hasPrefix("NUTM"), let z = Int(up.dropFirst(4)), (1...60).contains(z) { return 32600 + z }
        if up.hasPrefix("EPSG:"), let code = Int(up.dropFirst(5)) { return code }
        if up == "GEODETIC" || up.contains("4326") { return 4326 }
        return fallbackUtmZone.epsg
    }

    @inline(__always)
    private static func clampU8(_ v: Float) -> UInt8 {
        if !v.isFinite || v <= 0 { return 0 }
        if v >= 255 { return 255 }
        return UInt8(v.rounded(.toNearestOrEven))
    }

    private static func readAsciiZ(_ d: Data, _ o: Int, _ len: Int) -> String {
        guard o >= 0, o + len <= d.count else { return "" }
        let sub = d.subdata(in: o..<(o + len))
        let z = sub.firstIndex(of: 0) ?? sub.count
        return (String(data: sub.prefix(z), encoding: .isoLatin1) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func readU16BE(_ d: Data, _ o: Int) -> UInt16 { (UInt16(d[o]) << 8) | UInt16(d[o + 1]) }
    private static func readU32BE(_ d: Data, _ o: Int) -> UInt32 {
        (UInt32(d[o]) << 24) | (UInt32(d[o + 1]) << 16) | (UInt32(d[o + 2]) << 8) | UInt32(d[o + 3])
    }
    private static func readU64BE(_ d: Data, _ o: Int) -> UInt64 {
        var v: UInt64 = 0; for i in 0..<8 { v = (v << 8) | UInt64(d[o + i]) }; return v
    }
    private static func readU16LE(_ d: Data, _ o: Int) -> UInt16 { UInt16(d[o]) | (UInt16(d[o + 1]) << 8) }
    private static func readU32LE(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
    }
    private static func readU64LE(_ d: Data, _ o: Int) -> UInt64 {
        var v: UInt64 = 0; for i in 0..<8 { v |= UInt64(d[o + i]) << (i * 8) }; return v
    }
    private static func readDoubleLE(_ d: Data, _ o: Int) -> Double { Double(bitPattern: readU64LE(d, o)) }

    private static func appendU16LE(_ d: inout Data, _ v: UInt16) {
        d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF))
    }
    private static func appendU32LE(_ d: inout Data, _ v: UInt32) {
        d.append(UInt8(v & 0xFF)); d.append(UInt8((v >> 8) & 0xFF))
        d.append(UInt8((v >> 16) & 0xFF)); d.append(UInt8((v >> 24) & 0xFF))
    }
    private static func appendDoubleLE(_ d: inout Data, _ v: Double) {
        var bits = v.bitPattern
        for _ in 0..<8 { d.append(UInt8(bits & 0xFF)); bits >>= 8 }
    }
}
