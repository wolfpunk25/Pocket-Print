import Foundation

struct PrintPacket {
    let data: Data
    let delay: TimeInterval
    let acknowledged: Bool
    let rasterBytes: Int
}

enum M02Protocol {
    static let width = 384
    static let rowBytes = 48

    // These commands and timings were verified with the M02 in Pocket Print web v0.4.
    static func packets(raster: Data, chunkSize: Int) -> [PrintPacket] {
        guard !raster.isEmpty, raster.count % rowBytes == 0, chunkSize > 0 else { return [] }
        let rows = raster.count / rowBytes
        var output: [PrintPacket] = []
        func command(_ bytes: [UInt8], delay: TimeInterval) {
            output.append(PrintPacket(data: Data(bytes), delay: delay, acknowledged: true, rasterBytes: 0))
        }
        command([0x10, 0xff, 0xfe, 0x01], delay: 0.050)
        command([0x1b, 0x40], delay: 0.100)
        for row in stride(from: 0, to: rows, by: 240) {
            let count = min(240, rows - row)
            command([0x1d, 0x76, 0x30, 0, 48, 0, UInt8(count & 255), UInt8(count >> 8)], delay: 0)
            let start = row * rowBytes, end = (row + count) * rowBytes
            for offset in stride(from: start, to: end, by: chunkSize) {
                let next = min(end, offset + chunkSize)
                output.append(PrintPacket(data: raster.subdata(in: offset..<next),
                                          delay: next == end ? 0.325 : 0.025,
                                          acknowledged: false, rasterBytes: next - offset))
            }
        }
        command([0x1b, 0x4a, 24], delay: 0.500)
        return output
    }
}
