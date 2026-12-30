//
//  SizeArithmeticTests.swift
//  CoreTests
//
//  Sizes.swift, which every sum and share of the sizes an archive states goes
//  through, and the scan that holds the sources to it.
//

import Foundation
import Testing
@testable import Core

extension AllCoreTests {
    struct SizeArithmeticTests {

        @Test func sumsStopAtTheMostThereIs() {
            #expect(Int64.max.addingClamped(1) == .max)
            #expect(Int64.min.addingClamped(-1) == .min)
            #expect(Int64(40).addingClamped(2) == 42)
            #expect(UInt64.max.addingClamped(1) == .max)
            // an unknown size, -1 as an entry keeps it, counts as none
            #expect([Int64.max, 1, -1].sizeSum { $0 } == .max)
            #expect([3, -1, 4].sizeSum { $0 } == 7)
            #expect([UInt64.max, .max].sizeSum { $0 } == .max)
            #expect([Int]().sizeSum { $0 } == 0)
        }

        @Test func aShareIsWorkedOutAtDoubleWidth() {
            #expect(Int64.max.scaled(1, of: 2) == Int64.max / 2)
            #expect(Int64.max.scaled(420, of: 420) == .max)
            #expect(Int64(1000).scaled(1, of: 3) == 333)
            // a part past the whole is the whole, a whole of 0 nothing
            #expect(Int64(10).scaled(5, of: 2) == 10)
            #expect(Int64(10).scaled(1, of: 0) == 0)
            #expect(UInt64.max.scaled(50, of: 100) == UInt64.max / 2)
        }

        @Test func aPartOfAWholeIsFrom0To1() {
            #expect(Int64.max.fraction(of: Int64.max) == 1)
            #expect(UInt64.max.fraction(of: UInt64(1)) == 1)
            #expect(Int64(1).fraction(of: Int64(4)) == 0.25)
            #expect(Int64(5).fraction(of: Int64(0)) == 0)
            #expect(Int64(-5).fraction(of: Int64(10)) == 0)
        }

        @Test func aRateIsHeldWithinInt64() {
            #expect(Int64(saturating: .infinity) == .max)
            #expect(Int64(saturating: -.infinity) == .min)
            #expect(Int64(saturating: .nan) == 0)
            #expect(Int64(saturating: 1e30) == .max)
            #expect(Int64(saturating: 0x1p63) == .max)
            #expect(Int64(saturating: -0x1p63) == .min)
            #expect(Int64(saturating: 1234.9) == 1234)
        }

        /// The status bar's size of the selection: folders, of no known size,
        /// count as none, and sizes past what fits as the most there is.
        @MainActor @Test func theSelectionsSizeIsClamped() {
            let state = ArchiveState(catalog: ArchiveTypeCatalog(), engineSelector: catalogEngines())
            state.selectedItems = [
                ArchiveItem(name: "a", type: .file, uncompressedSize: 3),
                ArchiveItem(name: "f", type: .directory),
                ArchiveItem(name: "b", type: .file, uncompressedSize: 4),
            ]
            #expect(state.selectedSize == 7)
            state.selectedItems += [ArchiveItem(name: "c", type: .file, uncompressedSize: .max)]
            #expect(state.selectedSize == .max)
        }

        /// The sizes an archive states are added and multiplied only through
        /// Sizes.swift: with `+`, `+=`, `*` or `reduce`, a crafted archive
        /// ends the app. Lines that name an entry's size and do either are
        /// listed here.
        // ponytail: a scan of lines, not of types: a size kept in a variable of
        // another name slips past it. A size type of its own if that ever bites.
        @Test func archiveSizesAreAddedOnlyThroughSizes() throws {
            let root = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            let size = try Regex(#"(?:^|[^A-Za-z0-9_])(?:uncompressed|compressed|packed|unpacked)Size|\.size(?![A-Za-z0-9_.(])(?!\s*=[^=])"#)
            let arithmetic = try Regex(#"\+=|\*=|\s\+\s|\s\*\s|reduce\("#)
            let safe = try Regex(#"addingClamped|sizeSum|scaled\(|fraction\(of:|clamping:"#)
            var found: [String] = []
            for folder in ["Modules/Sources", "MacPacker", "FinderExtension", "QuickLookExtension"] {
                let files = FileManager.default.enumerator(at: root.appending(path: folder), includingPropertiesForKeys: nil)
                while let file = files?.nextObject() as? URL {
                    guard file.pathExtension == "swift", !file.path.contains("/vendor/") else { continue }
                    for (index, line) in try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n").enumerated() {
                        let code = line.trimmingCharacters(in: .whitespaces)
                        guard !code.hasPrefix("//"), code.contains(size), code.contains(arithmetic), !code.contains(safe)
                        else { continue }
                        found.append("\(file.path.dropFirst(root.path.count + 1)):\(index + 1): \(code)")
                    }
                }
            }
            #expect(found.isEmpty, "\(found.joined(separator: "\n"))")
        }
    }
}
