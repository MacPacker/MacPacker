//
//  CraftedArchives.swift
//  MacPackerCommandLineTests
//
//  Archives made here, as only a crafted one is: their headers say what no
//  tool writes. The same as CoreTests' ArchiveSizeTests.swift has, which this
//  target can't reach.
//

import Foundation

/// A zip of `sizes.count` entries of two bytes each, stored, whose zip64
/// extra fields state `sizes` as what they unpack to.
func craftedZip64(stating sizes: [UInt64], at url: URL) throws {
    func le<T: FixedWidthInteger>(_ value: T) -> Data { withUnsafeBytes(of: value.littleEndian) { Data($0) } }
    let body = Data("hi".utf8)
    var file = Data(), central = Data()
    for (i, size) in sizes.enumerated() {
        let name = Data("f\(i).bin".utf8)
        let offset = UInt64(file.count)
        // local header, version 4.5, stored, 2025-01-01: its sizes in zip64
        file += le(UInt32(0x0403_4B50)) + le(UInt16(45)) + le(UInt16(0)) + le(UInt16(0)) + le(UInt16(0)) + le(UInt16(0x5A21))
        file += le(UInt32(0)) + le(UInt32.max) + le(UInt32.max) + le(UInt16(name.count)) + le(UInt16(20)) + name
        file += le(UInt16(1)) + le(UInt16(16)) + le(size) + le(UInt64(body.count)) + body
        // its entry in the central directory: sizes and offset in zip64
        central += le(UInt32(0x0201_4B50)) + le(UInt16(45)) + le(UInt16(45)) + le(UInt16(0)) + le(UInt16(0))
        central += le(UInt16(0)) + le(UInt16(0x5A21)) + le(UInt32(0)) + le(UInt32.max) + le(UInt32.max)
        central += le(UInt16(name.count)) + le(UInt16(28)) + le(UInt16(0)) + le(UInt16(0)) + le(UInt16(0))
        central += le(UInt32(0)) + le(UInt32.max) + name
        central += le(UInt16(1)) + le(UInt16(24)) + le(size) + le(UInt64(body.count)) + le(offset)
    }
    let directory = UInt32(file.count)
    file += central
    file += le(UInt32(0x0605_4B50)) + le(UInt16(0)) + le(UInt16(0)) + le(UInt16(sizes.count)) + le(UInt16(sizes.count))
    file += le(UInt32(central.count)) + le(directory) + le(UInt16(0))
    try file.write(to: url)
}
