import Foundation

/// Minimal, dependency-free ZIP writer (stored / no compression).
///
/// `.xlsx` is just a ZIP of XML parts, and the whole archive for even a few
/// thousand rows is a few hundred kilobytes, so skipping DEFLATE keeps this
/// file short and the output perfectly valid for Excel, Numbers and Sheets.
struct ZipArchiveWriter {
    private struct Entry {
        let name: String
        let data: Data
        let crc: UInt32
        let offset: UInt32
    }

    private var entries: [Entry] = []
    private var buffer = Data()
    private let timestamp: Date

    init(timestamp: Date = .now) {
        self.timestamp = timestamp
    }

    mutating func addFile(name: String, contents: String) {
        addFile(name: name, data: Data(contents.utf8))
    }

    mutating func addFile(name: String, data: Data) {
        let offset = UInt32(buffer.count)
        let crc = CRC32.checksum(data)
        let nameBytes = Data(name.utf8)
        let (dosTime, dosDate) = Self.dosTimestamp(timestamp)

        var header = Data()
        header.appendUInt32(0x0403_4b50)          // local file header signature
        header.appendUInt16(20)                   // version needed to extract
        header.appendUInt16(0x0800)               // flags: UTF-8 file names
        header.appendUInt16(0)                    // method: stored
        header.appendUInt16(dosTime)
        header.appendUInt16(dosDate)
        header.appendUInt32(crc)
        header.appendUInt32(UInt32(data.count))   // compressed size
        header.appendUInt32(UInt32(data.count))   // uncompressed size
        header.appendUInt16(UInt16(nameBytes.count))
        header.appendUInt16(0)                    // extra field length
        header.append(nameBytes)

        buffer.append(header)
        buffer.append(data)

        entries.append(Entry(name: name, data: data, crc: crc, offset: offset))
    }

    func build() -> Data {
        var output = buffer
        let centralDirectoryOffset = UInt32(output.count)
        let (dosTime, dosDate) = Self.dosTimestamp(timestamp)

        for entry in entries {
            let nameBytes = Data(entry.name.utf8)
            var record = Data()
            record.appendUInt32(0x0201_4b50)      // central directory signature
            record.appendUInt16(0x031E)           // version made by (UNIX, 3.0)
            record.appendUInt16(20)               // version needed
            record.appendUInt16(0x0800)           // flags: UTF-8
            record.appendUInt16(0)                // method: stored
            record.appendUInt16(dosTime)
            record.appendUInt16(dosDate)
            record.appendUInt32(entry.crc)
            record.appendUInt32(UInt32(entry.data.count))
            record.appendUInt32(UInt32(entry.data.count))
            record.appendUInt16(UInt16(nameBytes.count))
            record.appendUInt16(0)                // extra length
            record.appendUInt16(0)                // comment length
            record.appendUInt16(0)                // disk number start
            record.appendUInt16(0)                // internal attributes
            record.appendUInt32(0o100644 << 16)   // external attributes
            record.appendUInt32(entry.offset)
            record.append(nameBytes)
            output.append(record)
        }

        let centralDirectorySize = UInt32(output.count) - centralDirectoryOffset

        var end = Data()
        end.appendUInt32(0x0605_4b50)             // end of central directory
        end.appendUInt16(0)                       // this disk
        end.appendUInt16(0)                       // disk with central directory
        end.appendUInt16(UInt16(entries.count))
        end.appendUInt16(UInt16(entries.count))
        end.appendUInt32(centralDirectorySize)
        end.appendUInt32(centralDirectoryOffset)
        end.appendUInt16(0)                       // comment length
        output.append(end)

        return output
    }

    private static func dosTimestamp(_ date: Date) -> (time: UInt16, date: UInt16) {
        let components = Calendar(identifier: .gregorian).dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date
        )
        let year = max(1980, components.year ?? 1980)
        let time = UInt16(((components.hour ?? 0) << 11)
            | ((components.minute ?? 0) << 5)
            | ((components.second ?? 0) / 2))
        let day = UInt16((((year - 1980) & 0x7F) << 9)
            | ((components.month ?? 1) << 5)
            | (components.day ?? 1))
        return (time, day)
    }
}

enum CRC32 {
    private static let table: [UInt32] = {
        (0..<256).map { index -> UInt32 in
            var value = UInt32(index)
            for _ in 0..<8 {
                value = (value & 1) == 1 ? (0xEDB8_8320 ^ (value >> 1)) : (value >> 1)
            }
            return value
        }
    }()

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}

private extension Data {
    mutating func appendUInt16(_ value: UInt16) {
        append(contentsOf: [UInt8(value & 0xFF), UInt8((value >> 8) & 0xFF)])
    }

    mutating func appendUInt32(_ value: UInt32) {
        append(contentsOf: [
            UInt8(value & 0xFF),
            UInt8((value >> 8) & 0xFF),
            UInt8((value >> 16) & 0xFF),
            UInt8((value >> 24) & 0xFF)
        ])
    }
}
