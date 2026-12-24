import Foundation
let raster = Data(repeating: 0xA5, count: 512*48)
let packets = M02Protocol.packets(raster: raster, chunkSize: 128)
precondition(packets.first?.data == Data([0x10,0xff,0xfe,1]))
precondition(packets.last?.data == Data([0x1b,0x4a,24]))
let headers = packets.filter { $0.data.starts(with:[0x1d,0x76,0x30,0]) }
precondition(headers.map { $0.data[6] } == [240,240,32])
precondition(packets.filter{ !$0.acknowledged }.reduce(Data(), { $0 + $1.data }) == raster)
precondition(packets.filter{ !$0.acknowledged }.allSatisfy { $0.data.count <= 128 })
precondition(packets.reduce(0, { $0+$1.rasterBytes }) == raster.count)
precondition(M02Protocol.packets(raster: Data([1]), chunkSize: 128).isEmpty)
print("Native protocol packet framing: PASS (\(packets.count) packets)")
