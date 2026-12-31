//
//  Inspector.swift
//  Modules
//
//  Created by Claude on 11.12.26.
//

import Combine
import Foundation
import UniformTypeIdentifiers
import tb

private let log = tb.Logger(subsystem: "app.MacPacker", category: "inspector")

/// What the inspector of an archive window says about the selection (#478):
/// one entry, several, or with nothing selected, the archive itself.
public struct InspectorInfo: Equatable, Sendable {
    /// Nil for several entries: the inspector counts them instead.
    public var name: String?
    /// What it is, as Finder says it: "PDF document", "Folder". Nil where
    /// that isn't known, and for several entries.
    public var kind: String?
    /// The archive and the folders it is in, outermost first; for the archive,
    /// the folder on disk.
    public var location: [String] = []
    public var size: Int64?
    public var packedSize: Int64?
    public var modified: Date?
    public var permissions: Int?
    /// What a folder holds, all the way down, and what the archive holds;
    /// for several entries, how many. Nil for a file.
    public var itemCount: Int?
    /// Only for the archive itself, never a selected entry.
    public var archiveComment: String?

    /// The packed size as a part of the size: 0.68 for 68 %.
    public var ratio: Double? {
        guard let size, let packedSize, size > 0, packedSize >= 0 else { return nil }
        return Double(packedSize) / Double(size)
    }
}

/// The archive's file, which the inspector describes with nothing selected.
public struct ArchiveFile: Equatable, Sendable {
    /// As Finder says it: "ZIP archive".
    public let kind: String?
    public let size: Int64
    public let modified: Date?

    public static func at(_ url: URL) async throws -> ArchiveFile {
        try await Sandbox.access(url: url) {
            // a network volume can take its time
            try await runBlocking {
                let values = try url.resourceValues(forKeys: [
                    .fileSizeKey, .contentModificationDateKey, .localizedTypeDescriptionKey
                ])
                return ArchiveFile(
                    kind: values.localizedTypeDescription,
                    size: Int64(values.fileSize ?? 0),
                    modified: values.contentModificationDate
                )
            }
        }
    }
}

extension ArchiveState {

    /// What the inspector says about the selection; with nothing selected,
    /// about the archive, its file as `file` found it. Nil without an archive.
    public func inspectorInfo(file: ArchiveFile?) -> InspectorInfo? {
        guard hasArchive else { return nil }
        switch selectedItems.count {
        case 0:
            return InspectorInfo(
                name: name,
                kind: file?.kind,
                location: url.map { [$0.deletingLastPathComponent().path] } ?? [],
                size: uncompressedSize,
                packedSize: file?.size,
                modified: file?.modified,
                itemCount: itemCount,
                archiveComment: archiveComment
            )
        case 1:
            return inspectorInfo(of: selectedItems[0])
        default:
            let totals = selectedItems.map(totals(of:))
            let parents = Set(selectedItems.map(\.parent))
            return InspectorInfo(
                location: parents.count == 1 ? location(of: selectedItems[0]) : [],
                size: totals.reduce(0) { $0 + $1.size },
                packedSize: totals.reduce(0) { $0 + $1.packed },
                itemCount: selectedItems.count
            )
        }
    }

    private func inspectorInfo(of item: ArchiveItem) -> InspectorInfo {
        let totals = totals(of: item)
        let type = item.isFolder ? .folder : UTType(filenameExtension: (item.name as NSString).pathExtension)
        return InspectorInfo(
            name: item.name,
            // Finder writes "Folder", the type "folder"
            kind: type?.localizedDescription.map { $0.prefix(1).uppercased() + $0.dropFirst() },
            location: location(of: item),
            size: totals.size,
            packedSize: totals.packed,
            modified: item.modificationDate,
            permissions: item.posixPermissions,
            itemCount: item.isFolder ? totals.count : nil
        )
    }

    /// The archive's name, then each folder and archive inside above `item`.
    private func location(of item: ArchiveItem) -> [String] {
        [name ?? ""] + pathUp(from: item).dropFirst().reversed().map(\.name)
    }

    /// A file's sizes, or all a folder holds: not what an archive inside
    /// holds, which its own size already counts.
    private func totals(of item: ArchiveItem) -> (size: Int64, packed: Int64, count: Int) {
        guard item.isFolder else {
            return (Int64(max(0, item.uncompressedSize)), Int64(max(0, item.compressedSize)), 1)
        }
        var totals: (size: Int64, packed: Int64, count: Int) = (0, 0, 0)
        var next = item.children ?? []
        while let id = next.popLast() {
            guard let child = entries[id] else { continue }
            totals.count += 1
            if child.isFolder {
                next += child.children ?? []
            } else {
                totals.size += Int64(max(0, child.uncompressedSize))
                totals.packed += Int64(max(0, child.compressedSize))
            }
        }
        return totals
    }
}

/// What the inspector's Checksums section shows (#478): those of the file
/// selected, or with nothing selected, of the archive's file.
@MainActor
public final class InspectorChecksums: ObservableObject {

    /// Up to this many bytes they are read as soon as something is selected:
    /// unpacked and read in a blink. Bigger ones wait for Calculate.
    ///
    /// ponytail: counts the entry's own size. In a solid 7z a small entry can
    /// need its whole block unpacked; selecting another stops that. Weigh the
    /// block too if clicking through such archives feels busy.
    public static let automaticLimit: Int64 = 10_000_000

    public enum Status: Equatable, Sendable {
        /// Nothing to read: a folder, several entries.
        case none
        /// Too big to read unasked, or it needs a password not given yet.
        case waiting
        /// The part done so far, 0…1.
        case reading(Double)
        case done(FileChecksums)
        case failed
    }

    /// What there is to read: a file of the archive, or the archive's file as
    /// of its last save.
    public enum Subject: Hashable, Sendable {
        case item(ArchiveItem)
        case archive(URL, saves: Int)

        /// Its name, as a checksum list gives it.
        var name: String {
            switch self {
            case .item(let item): item.name
            case .archive(let url, _): url.lastPathComponent
            }
        }
    }

    @Published public private(set) var status: Status = .none
    /// Compare with Clipboard's answer for what shows: nil until it is
    /// clicked, and again once another file shows or the clipboard changes
    /// from here. Never asked unclicked: macOS may ask the user about a read
    /// of the clipboard the user didn't start (`NSPasteboard.AccessBehavior`).
    @Published public var verdict: FileChecksums.Verdict?
    public private(set) var subject: Subject?
    /// Those read so far: selected again, they show at once.
    private var known: [Subject: FileChecksums] = [:]
    private var work: Task<Void, Never>?
    private let state: ArchiveState
    private let limit: Int64

    /// - Parameter automaticLimit: other than the app's for a test, which has
    ///   no file of 10 MB to hand.
    public init(state: ArchiveState, automaticLimit: Int64 = InspectorChecksums.automaticLimit) {
        self.state = state
        limit = automaticLimit
    }

    /// What the selection of `state` has to read: nil for nothing.
    public static func subject(in state: ArchiveState) -> Subject? {
        switch state.selectedItems.count {
        case 0:
            return state.url.map { .archive($0, saves: state.rereadsAfterSave) }
        case 1 where [.file, .archive].contains(state.selectedItems[0].type):
            return .item(state.selectedItems[0])
        default:
            return nil
        }
    }

    /// Shows the checksums of `subject`: those read before at once, a small
    /// file's as soon as they are read. What was being read for another stops.
    @discardableResult
    public func show(_ subject: Subject?) -> Task<Void, Never>? {
        guard subject != self.subject else { return work }
        work?.cancel()
        work = nil
        self.subject = subject
        verdict = nil
        guard let subject else {
            status = .none
            return nil
        }
        if let checksums = known[subject] {
            status = .done(checksums)
            return nil
        }
        status = .waiting
        return read(subject, asking: false)
    }

    /// Compare with Clipboard: whether `text`, the clipboard's, holds one of
    /// the checksums that show, on the line for this file if it is a list.
    public func compare(with text: String) {
        guard case .done(let checksums) = status, let subject else { return }
        verdict = checksums.verdict(on: text, name: subject.name)
    }

    /// Calculate: reads them whatever the size, asking for a password where
    /// one is needed.
    @discardableResult
    public func calculate() -> Task<Void, Never>? {
        guard let subject, status == .waiting || status == .failed else { return nil }
        return read(subject, asking: true)
    }

    /// The section closed, or the window: what is being read is of no use.
    public func stop() {
        work?.cancel()
        work = nil
        subject = nil
        status = .none
        verdict = nil
    }

    private func read(_ subject: Subject, asking: Bool) -> Task<Void, Never> {
        work?.cancel()
        let work = Task { [weak self, state, limit] in
            do {
                if !asking, try await Self.size(of: subject) > limit { return }
                self?.set(.reading(0), for: subject)
                let progress: @Sendable (Double) async -> Void = { @MainActor [weak self] part in
                    guard let self, self.subject == subject, case .reading(let before) = self.status,
                          part > before else { return }
                    self.status = .reading(part)
                }
                let checksums = switch subject {
                case .item(let item): try await state.checksums(of: item, asking: asking, progress: progress)
                case .archive(let url, _): try await FileChecksums.of(url, progress: progress)
                }
                try Task.checkCancellation()
                self?.known[subject] = checksums
                self?.set(.done(checksums), for: subject)
            } catch ArchiveError.passwordCancelled {
                self?.set(.waiting, for: subject)
            } catch {
                // stopped: an engine says so in its own words
                guard !Task.isCancelled else { return }
                log.error("Could not read the checksums", context: ["error": "\(error)"])
                self?.set(.failed, for: subject)
            }
        }
        self.work = work
        return work
    }

    private func set(_ status: Status, for subject: Subject) {
        guard self.subject == subject else { return }
        self.status = status
    }

    /// Bytes to read: those of a file of the archive once unpacked. One that
    /// doesn't say counts as big.
    private static func size(of subject: Subject) async throws -> Int64 {
        switch subject {
        case .item(let item): item.uncompressedSize < 0 ? .max : Int64(item.uncompressedSize)
        case .archive(let url, _): try await ArchiveFile.at(url).size
        }
    }
}
