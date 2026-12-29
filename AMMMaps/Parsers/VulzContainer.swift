import Compression
import Foundation

/// Clean-room Maptek Vulcan `vulZ` compressed container unwrapper (v1 & v2).
/// Supports both `codec == 2` (RFC 1950 zlib via Apple Compression) and `codec == 4` (LZF LZ77)
/// addressed by a 4-level 256-way radix tree of 64-bit little-endian file offsets.
enum VulzContainer {
    private static let magic: [UInt8] = [0xEA, 0xFB, 0xA7, 0x8A, 0x76, 0x75, 0x6C, 0x5A] // \xea\xfb\xa7\x8avulZ

    struct Header {
        let version: UInt32
        let codec: UInt32
        let flags: UInt32
        let pageSize: Int
        let rootOffset: Int
        let uncompressedSize: Int
    }

    enum VulzError: LocalizedError {
        case truncated(String)
        case unsupportedCodec(UInt32)
        case decompressionFailed(String)

        var errorDescription: String? {
            switch self {
            case .truncated(let msg): return "File vulZ terpotong: \(msg)"
            case .unsupportedCodec(let c): return "Codec vulZ tidak didukung (codec=\(c))"
            case .decompressionFailed(let msg): return "Gagal dekompresi vulZ: \(msg)"
            }
        }
    }

    static func isVulz(_ data: Data) -> Bool {
        guard data.count >= 8 else { return false }
        for i in 0..<8 {
            if data[i] != magic[i] { return false }
        }
        return true
    }

    /// Transparently unwraps a `vulZ` container or returns raw data unchanged if uncompressed.
    static func unwrap(_ data: Data) throws -> (payload: Data, header: Header?) {
        guard isVulz(data) else { return (data, nil) }
        guard data.count >= 40 else {
            throw VulzError.truncated("Header < 40 byte")
        }

        let version = readU32LE(data, 8)
        let codec = readU32LE(data, 12)
        let flags = readU32LE(data, 16)
        let pageSize = Int(readU32LE(data, 20))
        let rootOffset = Int(readU64LE(data, 24))
        let uncompressedSize = Int(readU64LE(data, 32))

        guard pageSize > 0, pageSize <= 16_777_216, uncompressedSize >= 0, uncompressedSize <= 512_000_000 else {
            throw VulzError.truncated("Parameter ukuran vulZ tidak valid (page=\(pageSize), size=\(uncompressedSize))")
        }

        let hdr = Header(
            version: version,
            codec: codec,
            flags: flags,
            pageSize: pageSize,
            rootOffset: rootOffset,
            uncompressedSize: uncompressedSize
        )

        let expectedPages = (uncompressedSize + pageSize - 1) / pageSize
        var output = Data()
        output.reserveCapacity(uncompressedSize)
        let zeroPage = Data(count: pageSize)
        var emittedPages = 0

        func walk(offset: Int, level: Int) throws {
            if emittedPages >= expectedPages { return }
            if offset == 0 {
                // Sparse all-zero subtree
                let span: Int
                switch level {
                case 0: span = 1
                case 1: span = 256
                case 2: span = 65_536
                default: span = expectedPages
                }
                let take = min(span, expectedPages - emittedPages)
                for _ in 0..<take {
                    output.append(zeroPage)
                }
                emittedPages += take
                return
            }

            if level == 0 {
                guard offset >= 0, offset + 8 <= data.count else {
                    throw VulzError.truncated("Leaf offset 0x\(String(offset, radix: 16)) melebihi ukuran file")
                }
                let compLen = Int(readU32LE(data, offset))
                guard compLen >= 0, offset + 8 + compLen <= data.count else {
                    throw VulzError.truncated("Chunk terkompresi (\(compLen) B) terpotong")
                }
                let chunk = data.subdata(in: (offset + 8)..<(offset + 8 + compLen))
                let decoded: Data
                if codec == 4 {
                    decoded = try lzfDecompress(chunk, expectedCapacity: pageSize)
                } else if codec == 2 {
                    decoded = try zlibDecompress(chunk, expectedCapacity: pageSize)
                } else {
                    throw VulzError.unsupportedCodec(codec)
                }
                output.append(decoded)
                emittedPages += 1
                return
            }

            guard offset >= 0, offset + 2048 <= data.count else {
                throw VulzError.truncated("Tabel pointer radix level \(level) terpotong")
            }
            for idx in 0..<256 {
                if emittedPages >= expectedPages { break }
                let childOff = Int(readU64LE(data, offset + idx * 8))
                try walk(offset: childOff, level: level - 1)
            }
        }

        try walk(offset: rootOffset, level: 4)

        if output.count < uncompressedSize {
            output.append(Data(count: uncompressedSize - output.count))
        } else if output.count > uncompressedSize {
            output = output.prefix(uncompressedSize)
        }
        return (output, hdr)
    }

    // MARK: - Pure-Swift LZF Decompressor (codec == 4)

    static func lzfDecompress(_ src: Data, expectedCapacity: Int = 32768) throws -> Data {
        let bytes = [UInt8](src)
        let n = bytes.count
        var out: [UInt8] = []
        out.reserveCapacity(expectedCapacity)
        var i = 0

        while i < n {
            let ctrl = Int(bytes[i])
            i += 1
            if ctrl < 32 {
                let len = ctrl + 1
                guard i + len <= n else {
                    throw VulzError.decompressionFailed("Literal LZF terpotong di offset \(i)")
                }
                out.append(contentsOf: bytes[i..<(i + len)])
                i += len
            } else {
                var len = ctrl >> 5
                var refOff = (ctrl & 0x1F) << 8
                if len == 7 {
                    guard i < n else {
                        throw VulzError.decompressionFailed("Panjang LZF terpotong di offset \(i)")
                    }
                    len += Int(bytes[i])
                    i += 1
                }
                guard i < n else {
                    throw VulzError.decompressionFailed("Back-ref LZF terpotong di offset \(i)")
                }
                refOff += Int(bytes[i]) + 1
                i += 1
                len += 2

                var start = out.count - refOff
                guard start >= 0 else {
                    throw VulzError.decompressionFailed("Back-ref LZF tidak valid (-\(refOff))")
                }
                if refOff >= len {
                    out.append(contentsOf: out[start..<(start + len)])
                } else if refOff == 1 {
                    let b = out[start]
                    out.append(contentsOf: repeatElement(b, count: len))
                } else {
                    for _ in 0..<len {
                        out.append(out[start])
                        start += 1
                    }
                }
            }
        }
        return Data(out)
    }

    // MARK: - RFC 1950 Zlib Decompressor via Apple Compression (codec == 2)

    static func zlibDecompress(_ src: Data, expectedCapacity: Int = 32768) throws -> Data {
        guard src.count >= 6 else {
            throw VulzError.decompressionFailed("Stream zlib terlalu pendek")
        }
        // RFC 1950 header: 2 bytes (CMF, FLG) + optional 4-byte DICTID if FLG & 0x20 != 0, trailing 4-byte Adler32
        let flg = src[1]
        let hdrLen = (flg & 0x20) != 0 ? 6 : 2
        let rawEnd = max(hdrLen, src.count - 4)
        let rawDeflate = src.subdata(in: hdrLen..<rawEnd)

        var dstCapacity = max(expectedCapacity + 1024, rawDeflate.count * 4)
        for _ in 0..<4 {
            var dstBuffer = [UInt8](repeating: 0, count: dstCapacity)
            let decodedCount = rawDeflate.withUnsafeBytes { srcPtr -> Int in
                guard let base = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(&dstBuffer, dstCapacity, base, rawDeflate.count, nil, COMPRESSION_ZLIB)
            }
            if decodedCount > 0 && decodedCount < dstCapacity {
                return Data(dstBuffer.prefix(decodedCount))
            }
            if decodedCount == dstCapacity {
                dstCapacity *= 2
                continue
            }
            break
        }

        // Fallback: try raw without stripping trailer (some encoders omit Adler32)
        let rawNoTailStrip = src.subdata(in: hdrLen..<src.count)
        var dstBuffer = [UInt8](repeating: 0, count: max(expectedCapacity + 2048, 65536))
        let decodedCount = rawNoTailStrip.withUnsafeBytes { srcPtr -> Int in
            guard let base = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_decode_buffer(&dstBuffer, dstBuffer.count, base, rawNoTailStrip.count, nil, COMPRESSION_ZLIB)
        }
        if decodedCount > 0 {
            return Data(dstBuffer.prefix(decodedCount))
        }
        throw VulzError.decompressionFailed("Apple Compression zlib gagal mendekode blok")
    }

    // MARK: - Little-Endian Readers

    private static func readU32LE(_ d: Data, _ o: Int) -> UInt32 {
        UInt32(d[o]) | (UInt32(d[o + 1]) << 8) | (UInt32(d[o + 2]) << 16) | (UInt32(d[o + 3]) << 24)
    }

    private static func readU64LE(_ d: Data, _ o: Int) -> UInt64 {
        var v: UInt64 = 0
        for i in 0..<8 { v |= UInt64(d[o + i]) << (i * 8) }
        return v
    }
}
