//
//  ArchiveSizeTests.swift
//  CoreTests
//
//  An archive whose entries state sizes past what 64 bits hold, as only a
//  crafted one does: it opens, is inspected and reported, fails to extract and
//  to be copied, and its progress is shown, without ending the app — with each
//  engine that reads its sizes. The zip is made here: what is crafted in it is
//  the sizes, which nothing checks before extracting.
//

import Foundation
import Testing
import Swift7zip
@testable import Core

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

/// A window on `archive`, a zip read by `engine`, as picked in Settings.
@MainActor
private func window(on archive: URL, engine: ArchiveEngineType) async throws -> ArchiveState {
    let catalog = ArchiveTypeCatalog()
    let store = ArchiveEngineConfigStore(catalog: catalog, defaults: isolatedDefaults("sizes-\(engine.configId)-\(UUID())"))
    store.isAutomatic = false
    store.setSelectedEngine(engine, for: "zip")
    let state = ArchiveState(catalog: catalog, engineSelector: ArchiveEngineSelector(catalog: catalog, configStore: store))
    state.defaults = isolatedDefaults()
    state.folderAccessProvider = { _ in true }
    state.open(url: archive)
    try await state.openTask?.value
    #expect(state.error == nil, "\(archive.lastPathComponent): \(state.error ?? "")")
    return state
}

extension AllCoreTests {
    @MainActor struct ArchiveSizeTests {

        /// The most an entry can state, one past what an Int holds, and three
        /// that add up past it.
        static let sizes: [UInt64] = [.max, 1 << 63, 1 << 62, 1 << 62, 1 << 62]

        private func crafted(in dir: URL) throws -> URL {
            let zip = dir.appendingPathComponent("crafted.zip")
            try craftedZip64(stating: Self.sizes, at: zip)
            return zip
        }

        /// Listed, its size and the selection's are the most there is; its
        /// entries, whose data isn't there, fail to extract.
        @Test(arguments: [ArchiveEngineType.`7zip`, .xad])
        func anArchiveStatingSizesPastWhatFitsOpens(_ engine: ArchiveEngineType) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await window(on: crafted(in: dir), engine: engine)
            let files = state.entries.values.filter { $0.type == .file }
            #expect(files.count == Self.sizes.count)
            #expect(state.uncompressedSize == .max)

            state.selectedItems = files
            #expect(state.selectedSize == .max)
            #expect(state.inspectorInfo(file: nil)?.size == .max)

            let out = dir.appendingPathComponent("out")
            try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            let extracted = await state.extract(items: files, to: out, smart: false).value
            #expect(extracted.isEmpty)
            #expect(state.error != nil)
        }

        /// The report on it counts its sizes as the most there is.
        @Test func anArchiveStatingSizesPastWhatFitsIsReported() async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let catalog = ArchiveTypeCatalog()
            let store = ArchiveEngineConfigStore(catalog: catalog, defaults: isolatedDefaults())
            let analyzer = ArchiveAnalyzer(catalog: catalog, engineSelector: ArchiveEngineSelector(catalog: catalog, configStore: store))
            let analysis = await analyzer.report(for: try crafted(in: dir))
            #expect(analysis.sections.contains { $0.title.hasPrefix("Engine") && $0.value("Size") == ArchiveAnalyzer.bytes(.max) }, "\(analysis.text)")
        }

        /// A copy of it as another format is refused for want of room, before
        /// anything is written.
        @Test(arguments: [CompressionOptions.Format.sevenZ, .tarGz])
        func aCopyOfAnArchiveStatingSizesPastWhatFitsIsRefused(_ format: CompressionOptions.Format) async throws {
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let state = try await window(on: crafted(in: dir), engine: .`7zip`)
            let copy = dir.appendingPathComponent("copy.\(format.rawValue)")
            await state.save(to: copy, options: .init(format: format))?.value
            #expect(state.saveError != nil)
            #expect(!FileManager.default.fileExists(atPath: copy.path))
        }

        /// A job whose total is the most there is shows its progress and fills
        /// its graph.
        @Test func progressPastWhatFitsIsShown() throws {
            let center = ExtractionProgressCenter()
            let start = Date()
            let job = center.begin(archiveName: "crafted.zip", destination: nil, itemCount: 5, totalBytes: .max)
            for step in 1...4 {
                center.reportEngineProgress(
                    job, completed: Int64.max / 4 * Int64(step), total: .max,
                    at: start.addingTimeInterval(Double(step) / 1000))
            }
            #expect(center.jobs.first { $0.id == job }?.estimatedSecondsRemaining != nil)
            center.finish(job, .done)
            let finished = try #require(center.jobs.first { $0.id == job })
            #expect(finished.fractionCompleted == 1)
            #expect(finished.speedSamples.count == ExtractionJob.maxSpeedSamples + 1)
        }
    }
}
