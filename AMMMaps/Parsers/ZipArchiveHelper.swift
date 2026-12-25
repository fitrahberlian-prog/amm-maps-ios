import Compression
import Foundation

/// Pure-Swift ZIP reader/writer using Apple's built-in Compression framework (raw DEFLATE)
/// for reading and exporting Avenza-compatible KMZ archives with zero external dependencies.
enum ZipArchiveHelper {

    struct Entry {
        let name: String
        let data: Data
    }

    // MARK: - Read ZIP / KMZ

    static func readEntries(from url: URL) throws -> [Entry] {
        let data = try Data(contentsOf: url)
        return readEntries(from: data)
    }

    static func readEntries(from data: Data) -> [Entry] {
        var entries: [Entry] = []
        let bytes = [UInt8](data)
        let count = bytes.count
        guard count >= 22 else { return [] }

        // Locate End of Central Directory (EOCD) signature 0x06054b50
        var eocdOffset = -1
        let minSearch = max(0, count - 65557)
        for i in stride(from: count - 22, through: minSearch, by: -1) {
            if bytes[i] == 0x50 && bytes[i + 1] == 0x4B && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
                eocdOffset = i
                break
            }
        }
        guard eocdOffset >= 0 else { return [] }

        let totalEntries = Int(readUInt16(bytes, eocdOffset + 10))
        var cdOffset = Int(readUInt32(bytes, eocdOffset + 16))

        for _ in 0..<totalEntries {
            guard cdOffset + 46 <= count,
                  bytes[cdOffset] == 0x50, bytes[cdOffset + 1] == 0x4B,
                  bytes[cdOffset + 2] == 0x01, bytes[cdOffset + 3] == 0x02 else { break }

            let method = readUInt16(bytes, cdOffset + 10)
            let compSize = Int(readUInt32(bytes, cdOffset + 20))
            let uncompSize = Int(readUInt32(bytes, cdOffset + 24))
            let nameLen = Int(readUInt16(bytes, cdOffset + 28))
            let extraLen = Int(readUInt16(bytes, cdOffset + 30))
            let commentLen = Int(readUInt16(bytes, cdOffset + 32))
            let localOffset = Int(readUInt32(bytes, cdOffset + 42))

            let nameStart = cdOffset + 46
            guard nameStart + nameLen <= count else { break }
            let name = String(bytes: bytes[nameStart..<(nameStart + nameLen)], encoding: .utf8) ?? ""
            cdOffset = nameStart + nameLen + extraLen + commentLen

            if name.hasSuffix("/") { continue }
            guard localOffset + 30 <= count,
                  bytes[localOffset] == 0x50, bytes[localOffset + 1] == 0x4B,
                  bytes[localOffset + 2] == 0x03, bytes[localOffset + 3] == 0x04 else { continue }

            let lhNameLen = Int(readUInt16(bytes, localOffset + 26))
            let lhExtraLen = Int(readUInt16(bytes, localOffset + 28))
            let dataStart = localOffset + 30 + lhNameLen + lhExtraLen
            guard dataStart + compSize <= count else { continue }

            let payload = Data(bytes[dataStart..<(dataStart + compSize)])
            if method == 0 {
                entries.append(Entry(name: name, data: payload))
            } else if method == 8 {
                if let inflated = inflateRawDeflate(payload, expectedSize: max(uncompSize, compSize * 4)) {
                    entries.append(Entry(name: name, data: inflated))
                }
            }
        }
        return entries
    }

    // MARK: - Write ZIP / KMZ

    static func writeArchive(entries: [Entry], to url: URL) throws {
        var out = Data()
        var centralDir = Data()

        for entry in entries {
            let nameData = Data(entry.name.utf8)
            let crc = crc32(entry.data)
            let uncompSize = UInt32(entry.data.count)

            let deflated = deflateRaw(entry.data)
            let useDeflate = deflated != nil && deflated!.count < entry.data.count
            let method: UInt16 = useDeflate ? 8 : 0
            let body = useDeflate ? deflated! : entry.data
            let compSize = UInt32(body.count)

            let localHeaderOffset = UInt32(out.count)

            // Local file header
            appendUInt32(&out, 0x04034B50)
            appendUInt16(&out, 20) // version needed
            appendUInt16(&out, 0x0800) // UTF-8 flag
            appendUInt16(&out, method)
            appendUInt16(&out, 0) // mod time
            appendUInt16(&out, 0) // mod date
            appendUInt32(&out, crc)
            appendUInt32(&out, compSize)
            appendUInt32(&out, uncompSize)
            appendUInt16(&out, UInt16(nameData.count))
            appendUInt16(&out, 0) // extra len
            out.append(nameData)
            out.append(body)

            // Central directory header
            appendUInt32(&centralDir, 0x02014B50)
            appendUInt16(&centralDir, 20)
            appendUInt16(&centralDir, 20)
            appendUInt16(&centralDir, 0x0800)
            appendUInt16(&centralDir, method)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt32(&centralDir, crc)
            appendUInt32(&centralDir, compSize)
            appendUInt32(&centralDir, uncompSize)
            appendUInt16(&centralDir, UInt16(nameData.count))
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt16(&centralDir, 0)
            appendUInt32(&centralDir, 0)
            appendUInt32(&centralDir, localHeaderOffset)
            centralDir.append(nameData)
        }

        let cdOffset = UInt32(out.count)
        out.append(centralDir)

        // End of Central Directory record
        appendUInt32(&out, 0x06054B50)
        appendUInt16(&out, 0)
        appendUInt16(&out, 0)
        appendUInt16(&out, UInt16(entries.count))
        appendUInt16(&out, UInt16(entries.count))
        appendUInt32(&out, UInt32(centralDir.count))
        appendUInt32(&out, cdOffset)
        appendUInt16(&out, 0)

        try out.write(to: url, options: .atomic)
    }

    // MARK: - Compression & CRC32 Helpers

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int) -> Data? {
        guard !compressed.isEmpty else { return Data() }
        var dstCapacity = max(expectedSize + 64, 4096)
        for _ in 0..<4 {
            var dst = [UInt8](repeating: 0, count: dstCapacity)
            let decodedCount = compressed.withUnsafeBytes { srcPtr -> Int in
                guard let base = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    &dst, dstCapacity,
                    base, compressed.count,
                    nil,
                    COMPRESSION_ZLIB
                )
            }
            if decodedCount > 0 && decodedCount < dstCapacity {
                return Data(dst[0..<decodedCount])
            }
            if decodedCount == 0 { return nil }
            dstCapacity *= 2
        }
        return nil
    }

    private static func deflateRaw(_ raw: Data) -> Data? {
        guard !raw.isEmpty else { return Data() }
        let dstCapacity = max(raw.count + 128, 1024)
        var dst = [UInt8](repeating: 0, count: dstCapacity)
        let encodedCount = raw.withUnsafeBytes { srcPtr -> Int in
            guard let base = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_encode_buffer(
                &dst, dstCapacity,
                base, raw.count,
                nil,
                COMPRESSION_ZLIB
            )
        }
        guard encodedCount > 0 else { return nil }
        return Data(dst[0..<encodedCount])
    }

    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    private static func crc32(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let idx = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = crcTable[idx] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }

    private static func readUInt16(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }

    private static func readUInt32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }

    private static func appendUInt16(_ data: inout Data, _ v: UInt16) {
        var le = v.littleEndian
        data.append(Data(bytes: &le, count: 2))
    }

    private static func appendUInt32(_ data: inout Data, _ v: UInt32) {
        var le = v.littleEndian
        data.append(Data(bytes: &le, count: 4))
    }
}
