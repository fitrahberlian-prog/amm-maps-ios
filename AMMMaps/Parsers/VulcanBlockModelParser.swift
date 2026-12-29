import Foundation

/// Clean-room Maptek Vulcan Block Model (`.bmf`) Reader for AMM Maps Pro iPad.
/// Supports BOTH Maptek Vulcan block model architectures:
/// 1. Extended `TBMS2.0` (2056-byte page-tree VFS, self-describing metadata stream, sparse global defaults, named string tables)
/// 2. Classic Fixed-Record (big-endian `0x118` preamble, fixed-stride records, big-endian footer with 4x4 transform & schemas)
///
/// Produces BOTH a 2D georeferenced RL Bench Plan-View `KmlDocument` AND a full 3D `Mining3DBlockModel`
/// for the interactive SceneKit + Metal 3D Block Model Viewer (with Variable Picker, Cut-Off Filter & RL Slicer)!
enum VulcanBlockModelParser {
    struct ParseResult {
        let document: KmlDocument
        let blockModel3D: Mining3DBlockModel
    }

    enum BmfError: LocalizedError {
        case invalidFormat(String)
        var errorDescription: String? {
            switch self {
            case .invalidFormat(let msg): return msg
            }
        }
    }

    private struct RawSchema {
        var name: String
        var lower: Vec3D
        var upper: Vec3D
        var minBlock: Vec3D
        var dims: (Int, Int, Int)
    }

    private struct RawVar {
        var name: String
        var varType: String
        var defaultStr: String
        var globalStr: String
        var location: Int
        var recordOffset: Int
        var byteSize: Int
        var stringTable: [Int: String]
    }

    static func parseFile(
        at url: URL,
        utmZone: IndonesiaUtmZone,
        fallbackName: String,
        layerId: String? = nil
    ) throws -> KmlDocument {
        let res = try parseFull(at: url, utmZone: utmZone, fallbackName: fallbackName)
        if let lid = layerId {
            Mining3DLayerStore.shared.set(.blockModel(id: UUID().uuidString, layerId: lid, model: res.blockModel3D), forLayerId: lid)
        }
        return res.document
    }

    static func parseFull(
        at url: URL,
        utmZone: IndonesiaUtmZone,
        fallbackName: String
    ) throws -> ParseResult {
        let raw = try Data(contentsOf: url, options: .mappedIfSafe)
        guard raw.count >= 64 else {
            throw BmfError.invalidFormat("File Block Model .bmf terlalu kecil atau kosong.")
        }

        let (dec, vulzHdr) = try VulzContainer.unwrap(raw)
        let magicStr = String(data: dec.prefix(7), encoding: .ascii) ?? ""

        if magicStr == "TBMS2.0" {
            return try parseTbms2(data: dec, utmZone: utmZone, fallbackName: fallbackName, compressed: vulzHdr != nil)
        }

        if dec.count >= 0x118 && readU32BE(dec, 0) == 0x118 {
            return try parseClassic(data: dec, utmZone: utmZone, fallbackName: fallbackName, compressed: vulzHdr != nil)
        }

        throw BmfError.invalidFormat("Header .bmf Vulcan tidak dikenali (bukan TBMS2.0 maupun Classic BMF).")
    }

    // MARK: - 1. Extended TBMS2.0 Reader

    private static func parseTbms2(
        data: Data,
        utmZone: IndonesiaUtmZone,
        fallbackName: String,
        compressed: Bool
    ) throws -> ParseResult {
        guard data.count >= 0x40 else {
            throw BmfError.invalidFormat("Superblock TBMS2.0 terpotong.")
        }
        let metaRoot = Int(readU64LE(data, 0x18))
        let metaBytes = try readTbmsMetaStream(data: data, rootOffset: metaRoot)
        let metaText = String(data: metaBytes, encoding: .isoLatin1) ?? ""
        let rootDict = parseTbmsMetaDict(metaText)

        let nBlocks = intVal(rootDict["n_blocks"]) ?? 0
        guard nBlocks > 0 else {
            throw BmfError.invalidFormat("Block model TBMS2.0 tidak memiliki blok (n_blocks = 0).")
        }

        let ox = doubleVal(rootDict["origin_x"]) ?? 0
        let oy = doubleVal(rootDict["origin_y"]) ?? 0
        let oz = doubleVal(rootDict["origin_z"]) ?? 0
        let dip = doubleVal(rootDict["orientation_1"]) ?? 0
        let plunge = doubleVal(rootDict["orientation_2"]) ?? 0
        let bearing = doubleVal(rootDict["orientation_3"]) ?? 90.0
        let rot = rotationMatrix(bearingDeg: bearing, plungeDeg: plunge, dipDeg: dip)

        var specials: [String: RawVar] = [:]
        var vars: [(Int, RawVar)] = []
        for (k, v) in rootDict {
            guard let dict = v as? [String: Any] else { continue }
            if k.hasPrefix("special_"), let rv = buildTbmsVar(dict) {
                specials[rv.name] = rv
            } else if k.hasPrefix("var_"), let idx = Int(k.dropFirst(4)), let rv = buildTbmsVar(dict) {
                vars.append((idx, rv))
            }
        }
        vars.sort { $0.0 < $1.0 }
        let orderedVars = vars.map(\.1)

        guard let sLX = specials["__lower_x"], let sUX = specials["__upper_x"],
              let sLY = specials["__lower_y"], let sUY = specials["__upper_y"],
              let sLZ = specials["__lower_z"], let sUZ = specials["__upper_z"] else {
            throw BmfError.invalidFormat("Kolom geometri TBMS2.0 (__lower_x..__upper_z) tidak ditemukan.")
        }

        // Subsample cleanly for smooth 60fps iPad RAM & Metal rendering if model has > 35,000 blocks
        let maxDisplayBlocks = 35_000
        let step = max(1, nBlocks / maxDisplayBlocks)
        let sampledIndices = Array(stride(from: 0, to: nBlocks, by: step))

        let lx = readTbmsDoubles(data: data, variable: sLX, nBlocks: nBlocks)
        let ux = readTbmsDoubles(data: data, variable: sUX, nBlocks: nBlocks)
        let ly = readTbmsDoubles(data: data, variable: sLY, nBlocks: nBlocks)
        let uy = readTbmsDoubles(data: data, variable: sUY, nBlocks: nBlocks)
        let lz = readTbmsDoubles(data: data, variable: sLZ, nBlocks: nBlocks)
        let uz = readTbmsDoubles(data: data, variable: sUZ, nBlocks: nBlocks)

        var totalVol = 0.0
        for i in 0..<nBlocks {
            totalVol += max(0, ux[i] - lx[i]) * max(0, uy[i] - ly[i]) * max(0, uz[i] - lz[i])
        }

        var blocks: [Mining3DBlock] = []
        blocks.reserveCapacity(sampledIndices.count)
        for i in sampledIndices {
            let dx = max(0.01, ux[i] - lx[i])
            let dy = max(0.01, uy[i] - ly[i])
            let dz = max(0.01, uz[i] - lz[i])
            let mx = 0.5 * (lx[i] + ux[i])
            let my = 0.5 * (ly[i] + uy[i])
            let mz = 0.5 * (lz[i] + uz[i])
            let wx = ox + rot.0.0 * mx + rot.0.1 * my + rot.0.2 * mz
            let wy = oy + rot.1.0 * mx + rot.1.1 * my + rot.1.2 * mz
            let wz = oz + rot.2.0 * mx + rot.2.1 * my + rot.2.2 * mz
            blocks.append(Mining3DBlock(cx: wx, cy: wy, cz: wz, dx: dx, dy: dy, dz: dz))
        }

        // Decode up to 16 variables (prioritizing grade/assay/rock/density)
        let selectedVars = Array(orderedVars.prefix(16))
        var decodedVars: [BlockModelVariable] = []
        for rv in selectedVars {
            let isNamed = rv.varType.lowercased().hasPrefix("named")
            let rawVals = readTbmsDoubles(data: data, variable: rv, nBlocks: nBlocks)
            var numVals: [Double] = []
            var strVals: [String] = []
            var minV = Double.greatestFiniteMagnitude
            var maxV = -Double.greatestFiniteMagnitude
            var cats = Set<String>()
            numVals.reserveCapacity(sampledIndices.count)
            if isNamed { strVals.reserveCapacity(sampledIndices.count) }

            for i in sampledIndices {
                let v = rawVals[i]
                if isNamed {
                    let code = Int(v.rounded())
                    let label = rv.stringTable[code] ?? "\(code)"
                    strVals.append(label)
                    numVals.append(Double(code))
                    cats.insert(label)
                } else {
                    numVals.append(v)
                    if v.isFinite && v > -99.0 {
                        minV = min(minV, v)
                        maxV = max(maxV, v)
                    }
                }
            }
            if !minV.isFinite { minV = 0; maxV = 1 }
            decodedVars.append(BlockModelVariable(
                name: rv.name,
                isCategorical: isNamed,
                numericValues: numVals,
                stringValues: strVals,
                minVal: minV,
                maxVal: maxV,
                distinctCategories: Array(cats).sorted()
            ))
        }

        return buildOutputs(
            title: fallbackName,
            formatLabel: compressed ? "Vulcan .bmf (TBMS2.0 + vulZ)" : "Vulcan .bmf (TBMS2.0)",
            totalBlockCount: nBlocks,
            blocks: blocks,
            variables: decodedVars,
            totalVolume: totalVol,
            utmZone: utmZone,
            extraMeta: [
                "Bearing": String(format: "%.1f°", bearing),
                "Origin": String(format: "%.1f, %.1f, %.1f", ox, oy, oz)
            ]
        )
    }

    // MARK: - 2. Classic Fixed-Record Big-Endian BMF Reader

    private static func parseClassic(
        data: Data,
        utmZone: IndonesiaUtmZone,
        fallbackName: String,
        compressed: Bool
    ) throws -> ParseResult {
        let dataOff = Int(readU32BE(data, 0))
        let footOff = Int(readU32BE(data, 4))
        guard dataOff == 0x118, footOff > dataOff, footOff + 0x204 <= data.count else {
            throw BmfError.invalidFormat("Pointer footer Classic .bmf tidak valid.")
        }

        let nBlocks = Int(readU32BE(data, footOff))
        let nVars = Int(readU32BE(data, footOff + 4))
        let nSchemas = Int(readU32BE(data, footOff + 8))
        let ox = readDoubleBE(data, footOff + 0x10)
        let oy = readDoubleBE(data, footOff + 0x18)
        let oz = readDoubleBE(data, footOff + 0x20)
        let bearing = readDoubleBE(data, footOff + 0x40)

        var m: [Double] = []
        for i in 0..<16 { m.append(readDoubleBE(data, footOff + 0xD0 + i * 8)) }
        let rot = (
            (m[0], m[4], m[8]),
            (m[1], m[5], m[9]),
            (m[2], m[6], m[10])
        )

        let payloadBytes = footOff - dataOff
        guard nBlocks > 0, payloadBytes % nBlocks == 0 else {
            throw BmfError.invalidFormat("Ukuran record Classic .bmf tidak konsisten (n_blocks=\(nBlocks)).")
        }
        let recSize = payloadBytes / nBlocks

        // Parse 536-byte variable descriptors
        let varStride = 536
        let varBase0 = footOff + 0x204
        var rawVars: [RawVar] = []
        for vi in 0..<min(nVars, 64) {
            let vb = varBase0 + vi * varStride
            guard vb + varStride <= data.count else { break }
            let vname = readAsciiZ(data, vb, 80)
            let voff = Int(readI32BE(data, vb + 0x1A4))
            let vsz = Int(readI32BE(data, vb + 0x1A8))
            let vcode = Int(readI32BE(data, vb + 0x1AC))
            let vtype: String
            if vcode == 0 && vsz == 8 { vtype = "double" }
            else if vcode == 1 { vtype = "int" }
            else { vtype = "float" }
            rawVars.append(RawVar(
                name: vname.isEmpty ? "var_\(vi)" : vname,
                varType: vtype,
                defaultStr: "0",
                globalStr: "0",
                location: 0,
                recordOffset: voff,
                byteSize: max(4, vsz),
                stringTable: [:]
            ))
        }

        // Parse 440-byte schema descriptors
        let schemaStride = 0x1B8
        let schemaBase0 = varBase0 + nVars * varStride - 4
        var schemas: [RawSchema] = []
        for si in 0..<min(nSchemas, 64) {
            let sb = schemaBase0 + si * schemaStride
            guard sb >= footOff, sb + schemaStride <= data.count else { break }
            let sname = readAsciiZ(data, sb + 2, 256)
            let emin = Vec3D(x: readDoubleBE(data, sb + 0x108), y: readDoubleBE(data, sb + 0x110), z: readDoubleBE(data, sb + 0x118))
            let emax = Vec3D(x: readDoubleBE(data, sb + 0x128), y: readDoubleBE(data, sb + 0x130), z: readDoubleBE(data, sb + 0x138))
            let bmin = Vec3D(x: readDoubleBE(data, sb + 0x168), y: readDoubleBE(data, sb + 0x170), z: readDoubleBE(data, sb + 0x178))
            let nx = max(1, Int(readU32BE(data, sb + 0x1A8)))
            let ny = max(1, Int(readU32BE(data, sb + 0x1AC)))
            let nz = max(1, Int(readU32BE(data, sb + 0x1B0)))
            schemas.append(RawSchema(name: sname, lower: emin, upper: emax, minBlock: bmin, dims: (nx, ny, nz)))
        }
        guard !schemas.isEmpty else {
            throw BmfError.invalidFormat("Schema grid Classic .bmf tidak ditemukan.")
        }

        let maxDisplayBlocks = 35_000
        let step = max(1, nBlocks / maxDisplayBlocks)
        let sampledIndices = Array(stride(from: 0, to: nBlocks, by: step))

        var blocks: [Mining3DBlock] = []
        blocks.reserveCapacity(sampledIndices.count)
        var totalVol = 0.0

        for i in sampledIndices {
            let rOff = dataOff + i * recSize
            let s0 = Int(readU32BE(data, rOff))
            let s1 = Int(readU32BE(data, rOff + 4))
            let scId = Int(readU16BE(data, rOff + 8))
            guard scId < schemas.count else { continue }
            let sc = schemas[scId]
            let (nx, ny, _) = sc.dims
            let nxy = nx * ny
            let ix0 = s0 % nx, iy0 = (s0 / nx) % ny, iz0 = s0 / nxy
            let ix1 = s1 % nx, iy1 = (s1 / nx) % ny, iz1 = s1 / nxy
            let dx = Double(max(1, ix1 - ix0 + 1)) * sc.minBlock.x
            let dy = Double(max(1, iy1 - iy0 + 1)) * sc.minBlock.y
            let dz = Double(max(1, iz1 - iz0 + 1)) * sc.minBlock.z
            let mx = sc.lower.x + Double(ix0) * sc.minBlock.x + 0.5 * dx
            let my = sc.lower.y + Double(iy0) * sc.minBlock.y + 0.5 * dy
            let mz = sc.lower.z + Double(iz0) * sc.minBlock.z + 0.5 * dz
            let wx = ox + rot.0.0 * mx + rot.0.1 * my + rot.0.2 * mz
            let wy = oy + rot.1.0 * mx + rot.1.1 * my + rot.1.2 * mz
            let wz = oz + rot.2.0 * mx + rot.2.1 * my + rot.2.2 * mz
            blocks.append(Mining3DBlock(cx: wx, cy: wy, cz: wz, dx: dx, dy: dy, dz: dz))
            totalVol += dx * dy * dz * Double(step)
        }

        var decodedVars: [BlockModelVariable] = []
        for rv in rawVars.prefix(16) {
            var numVals: [Double] = []
            numVals.reserveCapacity(sampledIndices.count)
            var minV = Double.greatestFiniteMagnitude
            var maxV = -Double.greatestFiniteMagnitude
            for i in sampledIndices {
                let colOff = dataOff + i * recSize + 12 + rv.recordOffset
                guard colOff + rv.byteSize <= footOff else { numVals.append(0); continue }
                let val: Double
                if rv.varType == "double" {
                    val = readDoubleBE(data, colOff)
                } else if rv.varType == "int" {
                    val = Double(readI32BE(data, colOff))
                } else {
                    val = Double(Float(bitPattern: readU32BE(data, colOff)))
                }
                numVals.append(val)
                if val.isFinite && val > -99.0 {
                    minV = min(minV, val); maxV = max(maxV, val)
                }
            }
            if !minV.isFinite { minV = 0; maxV = 1 }
            decodedVars.append(BlockModelVariable(
                name: rv.name,
                isCategorical: false,
                numericValues: numVals,
                stringValues: [],
                minVal: minV,
                maxVal: maxV,
                distinctCategories: []
            ))
        }

        return buildOutputs(
            title: fallbackName,
            formatLabel: compressed ? "Vulcan .bmf (Classic + vulZ)" : "Vulcan .bmf (Classic)",
            totalBlockCount: nBlocks,
            blocks: blocks,
            variables: decodedVars,
            totalVolume: totalVol,
            utmZone: utmZone,
            extraMeta: [
                "Bearing": String(format: "%.1f°", bearing),
                "Origin": String(format: "%.1f, %.1f, %.1f", ox, oy, oz)
            ]
        )
    }

    // MARK: - Build 2D Bench Plan-View KmlDocument + 3D Mining3DBlockModel (Shared with Surpac .mdl!)

    static func buildOutputs(
        title: String,
        formatLabel: String,
        totalBlockCount: Int,
        blocks: [Mining3DBlock],
        variables: [BlockModelVariable],
        totalVolume: Double,
        utmZone: IndonesiaUtmZone,
        extraMeta: [String: String] = [:]
    ) -> ParseResult {
        var minX = Double.greatestFiniteMagnitude, maxX = -Double.greatestFiniteMagnitude
        var minY = Double.greatestFiniteMagnitude, maxY = -Double.greatestFiniteMagnitude
        var minZ = Double.greatestFiniteMagnitude, maxZ = -Double.greatestFiniteMagnitude
        for b in blocks {
            minX = min(minX, b.cx - b.dx * 0.5); maxX = max(maxX, b.cx + b.dx * 0.5)
            minY = min(minY, b.cy - b.dy * 0.5); maxY = max(maxY, b.cy + b.dy * 0.5)
            minZ = min(minZ, b.cz - b.dz * 0.5); maxZ = max(maxZ, b.cz + b.dz * 0.5)
        }
        if !minX.isFinite { minX = 0; maxX = 0; minY = 0; maxY = 0; minZ = 0; maxZ = 0 }

        var meta: [String: String] = [
            "_format": formatLabel,
            "Total Blok": "\(totalBlockCount)",
            "Blok Ditampilkan": "\(blocks.count)",
            "Variabel": variables.map(\.name).prefix(8).joined(separator: ", "),
            "Rentang RL": String(format: "%.1f – %.1f m", minZ, maxZ),
            "Total Volume": String(format: "%.0f m³", totalVolume),
            "Zona UTM": utmZone.shortCode
        ]
        for (k, v) in extraMeta { meta[k] = v }

        let model3D = Mining3DBlockModel(
            title: title,
            sourceFormat: formatLabel,
            totalBlockCount: totalBlockCount,
            blocks: blocks,
            variables: variables,
            minBound: Vec3D(x: minX, y: minY, z: minZ),
            maxBound: Vec3D(x: maxX, y: maxY, z: maxZ),
            totalVolume: totalVolume,
            utmZone: utmZone,
            metadata: meta
        )

        // Generate 2D Plan-View RL Bench Slice (middle elevation bench) for 2D map overlay
        let midZ = 0.5 * (minZ + maxZ)
        let avgDz = blocks.isEmpty ? 5.0 : max(2.0, blocks.prefix(200).map(\.dz).reduce(0, +) / Double(min(blocks.count, 200)))
        let halfBand = avgDz * 1.15
        let primaryVar = variables.first(where: { $0.name == model3D.defaultVariableName }) ?? variables.first

        var sliceIndices: [Int] = []
        for (idx, b) in blocks.enumerated() {
            if abs(b.cz - midZ) <= halfBand {
                sliceIndices.append(idx)
            }
        }
        if sliceIndices.isEmpty {
            sliceIndices = Array(stride(from: 0, to: blocks.count, by: max(1, blocks.count / 1200)))
        }
        let max2DBlocks = 1800
        let drawStep = max(1, sliceIndices.count / max2DBlocks)

        let epsg = utmZone.epsg ?? 0
        let numBuckets = 6
        var bucketGeoms = Array(repeating: [KmlGeometry](), count: numBuckets)

        for si in stride(from: 0, to: sliceIndices.count, by: drawStep) {
            let idx = sliceIndices[si]
            let b = blocks[idx]
            let x0 = b.cx - b.dx * 0.5, x1 = b.cx + b.dx * 0.5
            let y0 = b.cy - b.dy * 0.5, y1 = b.cy + b.dy * 0.5
            guard let p0 = GeoPackageParser.projectToWgs84(x: x0, y: y0, z: b.cz, epsgCode: epsg, fallbackUtmZone: utmZone),
                  let p1 = GeoPackageParser.projectToWgs84(x: x1, y: y0, z: b.cz, epsgCode: epsg, fallbackUtmZone: utmZone),
                  let p2 = GeoPackageParser.projectToWgs84(x: x1, y: y1, z: b.cz, epsgCode: epsg, fallbackUtmZone: utmZone),
                  let p3 = GeoPackageParser.projectToWgs84(x: x0, y: y1, z: b.cz, epsgCode: epsg, fallbackUtmZone: utmZone) else { continue }

            let ratio: Double
            if let pv = primaryVar, idx < pv.numericValues.count, pv.maxVal > pv.minVal, pv.numericValues[idx].isFinite {
                ratio = min(max((pv.numericValues[idx] - pv.minVal) / (pv.maxVal - pv.minVal), 0.0), 0.9999)
            } else {
                ratio = (maxZ > minZ) ? min(max((b.cz - minZ) / (maxZ - minZ), 0.0), 0.9999) : 0.5
            }
            let bucket = Int(ratio * Double(numBuckets))
            bucketGeoms[bucket].append(.polygon(outer: [p0, p1, p2, p3, p0], inner: []))
        }

        var features: [KmlFeature] = []
        for b in 0..<numBuckets where !bucketGeoms[b].isEmpty {
            let t = (Double(b) + 0.5) / Double(numBuckets)
            let fill = QgisGeometryMath.elevationRampArgb(z: t, minZ: 0, maxZ: 1, alpha: 0x7A)
            let stroke = QgisGeometryMath.elevationRampArgb(z: t, minZ: 0, maxZ: 1, alpha: 0xEE)
            let vLabel = primaryVar?.name ?? "RL"
            features.append(KmlFeature(
                name: "\(title) [\(vLabel) • RL \(String(format: "%.0f", midZ))m]",
                description: "\(formatLabel) • \(totalBlockCount) blok • Buka Viewer 3D untuk filter Grade/RL",
                folderPath: title,
                style: KmlStyle(lineColorArgb: stroke, lineWidth: 0.9, polyColorArgb: fill, polyFill: true, polyOutline: true, iconColorArgb: stroke),
                attributes: meta,
                geometries: bucketGeoms[b]
            ))
        }

        // Also add outer bounding box outline if slice had few polygons
        if features.isEmpty,
           let c0 = GeoPackageParser.projectToWgs84(x: minX, y: minY, z: midZ, epsgCode: epsg, fallbackUtmZone: utmZone),
           let c1 = GeoPackageParser.projectToWgs84(x: maxX, y: minY, z: midZ, epsgCode: epsg, fallbackUtmZone: utmZone),
           let c2 = GeoPackageParser.projectToWgs84(x: maxX, y: maxY, z: midZ, epsgCode: epsg, fallbackUtmZone: utmZone),
           let c3 = GeoPackageParser.projectToWgs84(x: minX, y: maxY, z: midZ, epsgCode: epsg, fallbackUtmZone: utmZone) {
            features.append(KmlFeature(
                name: "\(title) (Batas Block Model)",
                description: "\(formatLabel) • \(totalBlockCount) blok",
                folderPath: title,
                style: KmlStyle(lineColorArgb: 0xFFC2410C, lineWidth: 2.0, polyColorArgb: 0x33C2410C, polyFill: true, polyOutline: true, iconColorArgb: 0xFFC2410C),
                attributes: meta,
                geometries: [.polygon(outer: [c0, c1, c2, c3, c0], inner: [])]
            ))
        }

        return ParseResult(document: KmlDocument(name: title, features: features), blockModel3D: model3D)
    }

    // MARK: - TBMS2.0 Page-Tree & Metadata Helpers

    private static func readTbmsMetaStream(data: Data, rootOffset: Int) throws -> Data {
        var out = Data()
        func walk(_ off: Int) throws {
            guard off > 0, off + 2056 <= data.count else {
                throw BmfError.invalidFormat("Offset halaman TBMS2.0 tidak valid (0x\(String(off, radix: 16)))")
            }
            let ptype = data[off]
            let countOrLen = Int(readU16LE(data, off + 2))
            if ptype >= 1 {
                let nSlots = countOrLen > 0 ? min(countOrLen, 256) : 256
                for i in 0..<nSlots {
                    let child = Int(readU64LE(data, off + 8 + i * 8))
                    if child != 0 { try walk(child) }
                }
            } else {
                let nBytes = countOrLen > 0 ? min(countOrLen, 2048) : 2048
                out.append(data.subdata(in: (off + 8)..<(off + 8 + nBytes)))
            }
        }
        try walk(rootOffset)
        return out
    }

    private static func readTbmsDoubles(data: Data, variable: RawVar, nBlocks: Int) -> [Double] {
        let vt = variable.varType.lowercased()
        let itemSize: Int
        switch vt {
        case "double", "longlong": itemSize = 8
        case "short", "namedshort": itemSize = 2
        case "byte", "char": itemSize = 1
        default: itemSize = 4
        }

        let rawDef = !variable.globalStr.isEmpty ? variable.globalStr : variable.defaultStr
        var fillVal = Double(rawDef) ?? 0.0
        if vt.hasPrefix("named") {
            if let match = variable.stringTable.first(where: { $0.value == rawDef }) {
                fillVal = Double(match.key)
            }
        }

        var arr = [Double](repeating: fillVal, count: nBlocks)
        guard variable.location > 0 else { return arr }

        let itemsPerLeaf = 2048 / itemSize

        func walk(_ off: Int, _ baseIdx: Int) {
            guard off > 0, baseIdx < nBlocks, off + 2056 <= data.count else { return }
            let pt = Int(data[off])
            if pt == 0 {
                let take = min(itemsPerLeaf, nBlocks - baseIdx)
                for j in 0..<take {
                    let p = off + 8 + j * itemSize
                    let val: Double
                    switch vt {
                    case "double": val = readDoubleLE(data, p)
                    case "float": val = Double(Float(bitPattern: readU32LE(data, p)))
                    case "short", "namedshort": val = Double(Int16(bitPattern: readU16LE(data, p)))
                    case "byte", "char": val = Double(Int8(bitPattern: data[p]))
                    case "longlong": val = Double(Int64(bitPattern: readU64LE(data, p)))
                    default: val = Double(Int32(bitPattern: readU32LE(data, p)))
                    }
                    arr[baseIdx + j] = val
                }
            } else {
                var strideItems = itemsPerLeaf
                for _ in 0..<(pt - 1) {
                    if strideItems > nBlocks { break }
                    strideItems *= 256
                }
                for i in 0..<256 {
                    let idx = baseIdx + i * strideItems
                    if idx >= nBlocks { break }
                    let child = Int(readU64LE(data, off + 8 + i * 8))
                    if child != 0 { walk(child, idx) }
                }
            }
        }

        walk(variable.location, 0)
        return arr
    }

    private static func buildTbmsVar(_ vd: [String: Any]) -> RawVar? {
        guard let name = vd["name"] as? String else { return nil }
        var st: [Int: String] = [:]
        for (k, v) in vd where k.hasPrefix("string_") {
            if let code = Int(k.dropFirst(7)) {
                st[code] = "\(v)"
            }
        }
        let vtype = (vd["type"] as? String) ?? "float"
        let defStr = vd["default"].map { "\($0)" } ?? ""
        let globStr = vd["global"].map { "\($0)" } ?? defStr
        let loc = intVal(vd["location"]) ?? 0
        return RawVar(name: name, varType: vtype, defaultStr: defStr, globalStr: globStr, location: loc, recordOffset: 0, byteSize: 4, stringTable: st)
    }

    private static func parseTbmsMetaDict(_ text: String) -> [String: Any] {
        // Tokenize TBMS2.0 JSON-like key-value syntax ("key" = value { ... })
        var tokens: [String] = []
        let chars = Array(text)
        let n = chars.count
        var i = 0
        while i < n {
            let c = chars[i]
            if c.isWhitespace { i += 1; continue }
            if c == "{" || c == "}" || c == "=" || c == "," {
                tokens.append(String(c))
                i += 1
            } else if c == "\"" {
                var s = "\""
                i += 1
                while i < n {
                    let ch = chars[i]
                    s.append(ch)
                    i += 1
                    if ch == "\\" && i < n {
                        s.append(chars[i])
                        i += 1
                    } else if ch == "\"" {
                        break
                    }
                }
                tokens.append(s)
            } else {
                var s = ""
                while i < n && !chars[i].isWhitespace && chars[i] != "{" && chars[i] != "}" && chars[i] != "=" && chars[i] != "," {
                    s.append(chars[i])
                    i += 1
                }
                tokens.append(s)
            }
        }

        var pos = 0
        func parseVal() -> Any {
            guard pos < tokens.count else { return "" }
            let tok = tokens[pos]
            if tok == "{" {
                pos += 1
                var dict: [String: Any] = [:]
                while pos < tokens.count && tokens[pos] != "}" {
                    var key = tokens[pos]
                    if key.hasPrefix("\"") && key.hasSuffix("\"") && key.count >= 2 {
                        key = String(key.dropFirst().dropLast())
                    }
                    pos += 1
                    if pos < tokens.count && tokens[pos] == "=" { pos += 1 }
                    dict[key] = parseVal()
                    if pos < tokens.count && tokens[pos] == "," { pos += 1 }
                }
                if pos < tokens.count && tokens[pos] == "}" { pos += 1 }
                return dict
            }
            pos += 1
            if tok.hasPrefix("\"") && tok.hasSuffix("\"") && tok.count >= 2 {
                return String(tok.dropFirst().dropLast())
            }
            if let iv = Int(tok) { return iv }
            if let dv = Double(tok) { return dv }
            return tok
        }

        return (parseVal() as? [String: Any]) ?? [:]
    }

    private static func rotationMatrix(bearingDeg: Double, plungeDeg: Double, dipDeg: Double) -> ((Double, Double, Double), (Double, Double, Double), (Double, Double, Double)) {
        if bearingDeg == 90.0 && plungeDeg == 0.0 && dipDeg == 0.0 {
            return ((1, 0, 0), (0, 1, 0), (0, 0, 1))
        }
        let a = (90.0 - bearingDeg) * .pi / 180.0
        let b = (-plungeDeg) * .pi / 180.0
        let g = dipDeg * .pi / 180.0
        let ca = cos(a), sa = sin(a)
        let cb = cos(b), sb = sin(b)
        let cg = cos(g), sg = sin(g)
        return (
            (ca * cb, ca * sb * sg - sa * cg, ca * sb * cg + sa * sg),
            (sa * cb, sa * sb * sg + ca * cg, sa * sb * cg - ca * sg),
            (-sb, cb * sg, cb * cg)
        )
    }

    private static func intVal(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let d = v as? Double { return Int(d) }
        if let s = v as? String { return Int(s) }
        return nil
    }

    private static func doubleVal(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }

    private static func readAsciiZ(_ d: Data, _ o: Int, _ maxLen: Int) -> String {
        guard o >= 0, o + maxLen <= d.count else { return "" }
        let sub = d.subdata(in: o..<(o + maxLen))
        let z = sub.firstIndex(of: 0) ?? sub.count
        return (String(data: sub.prefix(z), encoding: .isoLatin1) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func readU16LE(_ d: Data, _ o: Int) -> UInt16 { UInt16(d[o]) | (UInt16(d[o + 1]) << 8) }
    private static func readU32LE(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
    }
    private static func readU64LE(_ d: Data, _ o: Int) -> UInt64 {
        var v: UInt64 = 0; for i in 0..<8 { v |= UInt64(d[o + i]) << (i * 8) }; return v
    }
    private static func readDoubleLE(_ d: Data, _ o: Int) -> Double { Double(bitPattern: readU64LE(d, o)) }

    private static func readU16BE(_ d: Data, _ o: Int) -> UInt16 { (UInt16(d[o]) << 8) | UInt16(d[o + 1]) }
    private static func readU32BE(_ d: Data, _ o: Int) -> UInt32 {
        (UInt32(d[o]) << 24) | (UInt32(d[o + 1]) << 16) | (UInt32(d[o + 2]) << 8) | UInt32(d[o + 3])
    }
    private static func readI32BE(_ d: Data, _ o: Int) -> Int32 { Int32(bitPattern: readU32BE(d, o)) }
    private static func readDoubleBE(_ d: Data, _ o: Int) -> Double {
        var v: UInt64 = 0; for i in 0..<8 { v = (v << 8) | UInt64(d[o + i]) }; return Double(bitPattern: v)
    }
}
