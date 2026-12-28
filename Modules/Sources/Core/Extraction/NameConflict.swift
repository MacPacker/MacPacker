//
//  NameConflict.swift
//  Modules
//

import Foundation

/// An item in the destination that has the name of one to be extracted, for
/// the user to decide about before anything is written (#494).
public struct NameConflict: Equatable, Sendable {
    /// What becomes of it: Finder's choices.
    public enum Choice: Sendable {
        /// The extracted item goes beside it, under the next free name.
        case keepBoth
        /// The extracted item takes its place, and it goes to the Trash.
        case replace
        /// The extracted folder's items go into it. Where both have one of the
        /// same name the newer one stays, as in Finder.
        case merge
    }

    /// The user's answer. It is about the item that was there when they were
    /// asked, and about the one item that was to be extracted: no other.
    public struct Answer: Sendable {
        let conflict: NameConflict
        let choice: Choice

        public init(_ conflict: NameConflict, _ choice: Choice) {
            self.conflict = conflict
            self.choice = choice
        }
    }

    /// Tells an item from another one that has taken its name since. Not by
    /// its inode, which some file systems make up anew. A folder's own date
    /// changes with what is put into it.
    struct Identity: Equatable, Sendable {
        let type: FileAttributeType?
        let created: Date?
        let modified: Date?
        let size: Int?

        /// Nil when nothing is there. lstat, as `SmartExtraction.freeName`: a
        /// broken symlink has the name too.
        init?(of url: URL) {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
            type = attributes[.type] as? FileAttributeType
            created = attributes[.creationDate] as? Date
            let isFolder = type == .typeDirectory
            modified = isFolder ? nil : attributes[.modificationDate] as? Date
            size = isFolder ? nil : attributes[.size] as? Int
        }
    }

    /// How the item that is there compares to the one in the archive. Finder
    /// tells it of folders, and of an item that is copied alone.
    public enum Age: Sendable {
        case older, newer, unknown
    }

    public let name: String
    /// Both are folders, and neither is a package: these can be merged.
    public let areFolders: Bool
    public let existing: Age
    /// The selected item to be extracted; nil for one of a whole archive, and
    /// for the folder smart extraction makes.
    let itemID: UUID?
    let identity: Identity

    /// The conflict for an item called `name`, or nil while that name is free
    /// in `directory`.
    init?(name: String, itemID: UUID? = nil, isFolder: Bool, date: Date?, isOnlyOne: Bool, in directory: URL) {
        let there = directory.appending(component: name)
        guard let identity = Identity(of: there),
              let attributes = try? FileManager.default.attributesOfItem(atPath: there.path) else { return nil }
        self.name = name
        self.itemID = itemID
        self.identity = identity
        areFolders = isFolder && attributes[.type] as? FileAttributeType == .typeDirectory
            && !SmartExtraction.isPackage(name)
        existing = if areFolders || isOnlyOne, let date, let existingDate = attributes[.modificationDate] as? Date {
            // a zip's dates are two seconds apart
            if abs(existingDate.timeIntervalSince(date)) <= 2 { .unknown }
            else if existingDate < date { .older } else { .newer }
        } else {
            .unknown
        }
    }
}
