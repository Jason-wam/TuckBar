import Foundation

/// Minimal ZIP (store method, UTF-8 file names) writer used by the File Shelf packer.
/// Written in pure Swift so Chinese / emoji file names display correctly everywhere.
enum ZipWriter {
    private static let crcTable: [UInt32] = (0..<256).map { i -> UInt32 in
        var c = UInt32(i)
        for _ in 0..<8 {
            c = (c & 1) != 0 ? (0xEDB88320 ^ (c >> 1)) : (c >> 1)
        }
        return c
    }

    static func crc32(_ data: Data) -> UInt32 {
        var c: UInt32 = 0xFFFFFFFF
        data.withUnsafeBytes { raw in
            let bytes = raw.bindMemory(to: UInt8.self)
            for b in bytes {
                c = crcTable[Int((c ^ UInt32(b)) & 0xFF)] ^ (c >> 8)
            }
        }
        return c ^ 0xFFFFFFFF
    }

    static func write(files: [(name: String, data: Data)], to url: URL) throws {
        var out = Data()
        var central = Data()
        let (dosTime, dosDate) = dosDateTime(Date())

        for file in files {
            let nameData = file.name.data(using: .utf8) ?? Data()
            let crc = crc32(file.data)
            let size = UInt32(file.data.count)
            let offset = UInt32(out.count)

            // Local file header
            out.appendLE(UInt32(0x04034b50))
            out.appendLE(UInt16(20))          // version needed
            out.appendLE(UInt16(0x0800))      // general purpose flag: UTF-8 names
            out.appendLE(UInt16(0))           // compression: store
            out.appendLE(dosTime)
            out.appendLE(dosDate)
            out.appendLE(crc)
            out.appendLE(size)
            out.appendLE(size)
            out.appendLE(UInt16(nameData.count))
            out.appendLE(UInt16(0))           // extra length
            out.append(nameData)
            out.append(file.data)

            // Central directory record
            central.appendLE(UInt32(0x02014b50))
            central.appendLE(UInt16(0x031E))  // version made by: Unix, 3.0
            central.appendLE(UInt16(20))      // version needed
            central.appendLE(UInt16(0x0800))  // UTF-8 flag
            central.appendLE(UInt16(0))       // method: store
            central.appendLE(dosTime)
            central.appendLE(dosDate)
            central.appendLE(crc)
            central.appendLE(size)
            central.appendLE(size)
            central.appendLE(UInt16(nameData.count))
            central.appendLE(UInt16(0))       // extra
            central.appendLE(UInt16(0))       // comment
            central.appendLE(UInt16(0))       // disk number start
            central.appendLE(UInt16(0))       // internal attrs
            central.appendLE(UInt32(0))       // external attrs
            central.appendLE(offset)
            central.append(nameData)
        }

        let cdOffset = UInt32(out.count)
        out.append(central)
        let cdSize = UInt32(central.count)

        // End of central directory
        out.appendLE(UInt32(0x06054b50))
        out.appendLE(UInt16(0))               // this disk
        out.appendLE(UInt16(0))               // central dir disk
        out.appendLE(UInt16(files.count))
        out.appendLE(UInt16(files.count))
        out.appendLE(cdSize)
        out.appendLE(cdOffset)
        out.appendLE(UInt16(0))               // comment length

        try out.write(to: url, options: .atomic)
    }

    private static func dosDateTime(_ date: Date) -> (UInt16, UInt16) {
        let c = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let year = max(1980, min(c.year ?? 2024, 2107))
        let time = UInt16(((c.hour ?? 0) << 11) | ((c.minute ?? 0) << 5) | (min(c.second ?? 0, 59) / 2))
        let day = UInt16(((year - 1980) << 9) | ((c.month ?? 1) << 5) | (c.day ?? 1))
        return (time, day)
    }
}

private extension Data {
    mutating func appendLE(_ v: UInt16) {
        var x = v.littleEndian
        Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) }
    }
    mutating func appendLE(_ v: UInt32) {
        var x = v.littleEndian
        Swift.withUnsafeBytes(of: &x) { append(contentsOf: $0) }
    }
}