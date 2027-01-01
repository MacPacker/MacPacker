//
//  ParsingTests.swift
//  MacPackerCommandLineTests
//
//  What the tool reads from its command line, in-process: the short forms, every
//  option of every command, sizes, the format to write, the password prompt.
//

import Testing
import Foundation
import ArgumentParser
import Core
import Swift7zip
@testable import MacPackerCommandLine

struct CommandLineSyntaxTests {

    @Test(arguments: [
        (["x", "a.7z", "-oOut", "-pSecret", "-y"], ["extract", "--no-smart", "a.7z", "--output", "Out", "--password", "Secret", "--yes"]),
        (["e", "a.7z"], ["extract", "--flat", "a.7z"]),
        (["l", "a.rar", "-slt"], ["list", "a.rar", "--details"]),
        (["t", "a.zip", "-bd"], ["test", "a.zip", "--no-progress"]),
        (["d", "a.zip", "docs/a.txt"], ["delete", "a.zip", "docs/a.txt"]),
        (["i"], ["formats"]),
        (["h", "a.iso", "b.txt", "-bd"], ["checksum", "a.iso", "b.txt", "--no-progress"]),
        (["a", "-tzip", "-mx=9", "backup.zip", "Documents", "-r"], ["create", "--format", "zip", "--level", "9", "backup.zip", "Documents"]),
        (["a", "-mx9", "-mm=LZMA2", "-md=64m", "-mfb=64", "b.7z", "f"], ["create", "--level", "9", "--method", "lzma2", "--dictionary", "64m", "--word-size", "64", "b.7z", "f"]),
        (["a", "-m0=Deflate", "-mem=AES256", "b.zip", "f"], ["create", "--method", "deflate", "--encryption", "aes256", "b.zip", "f"]),
        (["a", "-mhe=on", "-ms=on", "-v100m", "b.7z", "f"], ["create", "--encrypt-names", "--solid", "--volume-size", "100m", "b.7z", "f"]),
        (["a", "-mhe", "-ms=off", "b.7z", "f"], ["create", "--encrypt-names", "--no-solid", "b.7z", "f"]),
        // x: what follows the archive are its entries (Codex review of #499)
        (["x", "a.zip", "docs/a.txt", "src", "-oOut"], ["extract", "--no-smart", "a.zip", "--entry", "docs/a.txt", "--entry", "src", "--output", "Out"]),
        (["x", "-o", "Out", "a.zip", "docs/a.txt"], ["extract", "--no-smart", "-o", "Out", "a.zip", "--entry", "docs/a.txt"]),
        (["x", "a.zip", "--engine", "xad", "b.txt"], ["extract", "--no-smart", "a.zip", "--engine", "xad", "--entry", "b.txt"]),
        // after `--` nothing is a switch
        (["x", "a.7z", "--", "-oOut"], ["extract", "--no-smart", "a.7z", "--", "-oOut"]),
        // the long forms stay as they are
        (["extract", "-p", "pw", "a.zip"], ["extract", "-p", "pw", "a.zip"]),
        (["create", "--format", "7z", "b", "f"], ["create", "--format", "7z", "b", "f"]),
        (["list", "--json", "a.zip"], ["list", "--json", "a.zip"]),
    ])
    func rewrites(args: [String], expected: [String]) {
        #expect(CommandLineSyntax.rewrite(args) == expected)
    }

    /// A bare -p asks for the password wherever it is; the archive after it
    /// is not the password (PR #480 review: `a -p backup.7z d1 d2` made d1.zip).
    @Test(arguments: [
        ["a", "-p", "backup.7z", "d1", "d2"],
        ["a", "backup.7z", "-p", "d1"],
        ["x", "-p", "a.7z"],
        ["t", "a.7z", "-p"],
    ])
    func aBarePInTheShortFormAsksForThePassword(args: [String]) {
        let rewritten = CommandLineSyntax.rewrite(args)
        #expect(rewritten.contains("--ask-password"))
        #expect(!rewritten.contains("-p") && !rewritten.contains("--password"))
    }

    @Test func aBarePAtTheEndOfTheLongFormAsksToo() {
        #expect(CommandLineSyntax.rewrite(["extract", "a.7z", "-p"]) == ["extract", "a.7z", "--ask-password"])
    }
}

struct OptionParsingTests {

    private func parse<C: ParsableCommand>(_ args: [String], as type: C.Type) throws -> C {
        let command = try MacPackerCommand.parseAsRoot(CommandLineSyntax.rewrite(args))
        return try #require(command as? C, "\(args) parsed as \(Swift.type(of: command))")
    }

    @Test func list() throws {
        let list = try parse(["list", "a.zip", "--details", "--json", "--no-hidden", "--encoding", "shiftJIS",
                              "-p", "pw", "--engine", "xad", "-q", "--no-progress", "-y"], as: List.self)
        #expect(list.archive == "a.zip")
        #expect(list.details && list.json && list.noHidden)
        #expect(list.encoding == "shiftJIS")
        #expect(list.passwordOptions.password == "pw")
        #expect(list.engineOptions.engine == "xad")
        // -y is always --yes
        #expect(list.output.quiet && list.output.noProgress && list.output.yes)
        #expect(try parse(["ls", "a.zip"], as: List.self).archive == "a.zip")
    }

    @Test func extract() throws {
        let extract = try parse(["extract", "a.zip", "b.7z", "-o", "Out", "--no-smart", "--ask-password", "--yes"], as: Extract.self)
        #expect(extract.archives == ["a.zip", "b.7z"])
        #expect(extract.output == "Out")
        #expect(!extract.smart)
        #expect(extract.passwordOptions.askPassword)
        #expect(extract.outputOptions.yes)
        let entries = try parse(["x", "a.zip", "-i", "docs/a.txt", "--entry", "src/a.txt"], as: Extract.self)
        #expect(entries.entries == ["docs/a.txt", "src/a.txt"])
        #expect(try parse(["extract", "a.zip", "--here"], as: Extract.self).here)
        #expect(try parse(["extract", "a.zip", "--to-folder"], as: Extract.self).toFolder)
    }

    @Test(arguments: [
        (["extract"], "Missing expected argument"),
        (["e", "a.zip"], "not supported yet"),
        (["extract", "a.zip", "--here", "-o", "Out"], "exclude each other"),
        (["extract", "a.zip", "b.zip", "-i", "x"], "exactly one archive"),
        (["extract", "a.zip", "-i", "x", "--to-folder"], "exclude each other"),
        (["create", "only.zip"], "Name the archive, then the files"),
        (["create", "--each"], "Missing expected argument"),
        (["create", "a.zip", "f", "g", "--contents"], "one folder"),
        (["create", "--each", "f", "--contents"], "one folder"),
        (["create", "a.zip", "f", "-l", "10"], "0 to 9"),
        (["checksum"], "Missing expected argument"),
    ])
    func refused(args: [String], message: String) {
        #expect {
            _ = try MacPackerCommand.parseAsRoot(CommandLineSyntax.rewrite(args))
        } throws: { error in
            MacPackerCommand.message(for: error).contains(message)
        }
    }

    @Test func test() throws {
        // in the short form the password is glued on: `-p pw` asks, and pw is an archive
        let test = try parse(["t", "a.zip", "b.zip", "--json", "-ppw", "--engine", "7zip"], as: Test.self)
        #expect(test.archives == ["a.zip", "b.zip"])
        #expect(test.json)
        #expect(test.engineOptions.engine == "7zip")
        #expect(test.passwordOptions.password == "pw")
    }

    @Test func create() throws {
        let create = try parse(["create", "b.7z", "f", "g", "-t", "7z", "-l", "9", "-m", "lzma2", "--encryption", "aes256",
                                "--encrypt-names", "--solid", "--dictionary", "64m", "--word-size", "64", "--volume-size", "100m",
                                "--exclude-mac-data", "-p", "pw"], as: Create.self)
        #expect(create.paths == ["b.7z", "f", "g"])
        #expect(create.format == "7z")
        #expect(create.level == 9)
        #expect(create.method == "lzma2")
        #expect(create.encryption == "aes256")
        #expect(create.encryptNames)
        #expect(create.solid == true)
        #expect(create.dictionary == "64m")
        #expect(create.wordSize == 64)
        #expect(create.volumeSize == "100m")
        #expect(create.excludeMacData)
        #expect(create.passwordOptions.password == "pw")
        let each = try parse(["add", "--each", "-o", "Out", "f", "g", "--for-windows", "--no-solid"], as: Create.self)
        #expect(each.each && each.forWindows)
        #expect(each.output == "Out")
        #expect(each.solid == false)
        #expect(try parse(["compress", "b.zip", "folder", "--contents"], as: Create.self).contents)
    }

    @Test func delete() throws {
        let delete = try parse(["rm", "a.zip", "docs/a.txt", "src", "-p", "pw"], as: Delete.self)
        #expect(delete.archive == "a.zip")
        #expect(delete.entries == ["docs/a.txt", "src"])
    }

    @Test func infoFormatsSkill() throws {
        let info = try parse(["info", "a.zip", "b.7z", "--json", "--engine", "xad"], as: Info.self)
        #expect(info.archives == ["a.zip", "b.7z"] && info.json)
        #expect(try parse(["formats", "--json"], as: Formats.self).json)
        let install = try parse(["skill", "install", "--agent", "general", "--agent", "claude"], as: Skill.Install.self)
        #expect(install.agents == ["general", "claude"])
        #expect(try parse(["skill", "uninstall", "--path", "x"], as: Skill.Uninstall.self).path == "x")
    }

    @Test func checksum() throws {
        let checksum = try parse(["checksum", "a.iso", "b.txt", "--json", "-q", "--no-progress"], as: Checksum.self)
        #expect(checksum.files == ["a.iso", "b.txt"])
        #expect(checksum.json && checksum.output.quiet && checksum.output.noProgress)
        #expect(try parse(["h", "a.iso"], as: Checksum.self).files == ["a.iso"])
    }
}

struct ValueTests {

    @Test(arguments: [
        ("100m", UInt64(100) << 20), ("4g", UInt64(4) << 30), ("64k", UInt64(64) << 10),
        ("700M", UInt64(700) << 20), ("10mb", UInt64(10) << 20), ("1048576", UInt64(1_048_576)),
    ])
    func sizes(text: String, bytes: UInt64) {
        #expect(Format.size(text) == bytes)
    }

    @Test(arguments: ["", "m", "1.5g", "ten", "-1", "18446744073709551615g", "18014398509481984k"])
    func notSizes(text: String) {
        #expect(Format.size(text) == nil)
    }

    @Test func theFormatToWrite() throws {
        let catalog = ArchiveTypeCatalog()
        func format(_ name: String?, _ archive: String? = nil, forWindows: Bool = false) throws -> CompressionOptions.Format {
            try Create.format(named: name, archive: archive.map { URL(fileURLWithPath: $0) }, forWindows: forWindows, catalog: catalog)
        }
        // any case, by extension or by the catalog's id
        for name in ["7z", "7Z", "7zip", "7ZIP"] { #expect(try format(name) == .sevenZ, "\(name)") }
        for name in ["zip", "ZIP", "Zip"] { #expect(try format(name) == .zip, "\(name)") }
        #expect(try format(nil, "b.7z") == .sevenZ)
        #expect(try format(nil, "b.ZIP") == .zip)
        #expect(try format(nil, "b") == .newArchive)
        #expect(try format(nil) == .newArchive)
        #expect(try format(nil, forWindows: true) == .zip)
        #expect(try format("7z", "b.dat") == .sevenZ)
        #expect(try format("zip", "b.zip", forWindows: true) == .zip)
        // a tarball by its compound name, its short one, or the archive's (#228)
        for name in ["tar.gz", "TGZ"] { #expect(try format(name) == .tarGz, "\(name)") }
        #expect(try format("tar") == .tar)
        #expect(try format(nil, "b.tar.gz") == .tarGz)
        #expect(try format(nil, "b.TGZ") == .tarGz)
        #expect(try format("tar.zst", "b.tar.zst") == .tarZst)
    }

    @Test(arguments: [
        ("rar", nil, false), ("lzh", nil, false), ("gz", nil, false),
        ("tar.gz", "b.tar.xz", false), (nil, "b.gz", false),
        ("7z", "b.zip", false), ("zip", "b.7z", false),
        (nil, "b.dat", false), (nil, "b.rar", false),
        ("7z", nil, true), (nil, "b.7z", true),
    ] as [(String?, String?, Bool)])
    func formatsNotWritten(name: String?, archive: String?, forWindows: Bool) {
        #expect {
            try Create.format(named: name, archive: archive.map { URL(fileURLWithPath: $0) }, forWindows: forWindows, catalog: ArchiveTypeCatalog())
        } throws: { ($0 as? CommandFailure)?.code == ExitStatus.usage }
    }
}

@MainActor
struct PasswordTests {

    private func reader(_ replies: [String?]) -> (String) throws -> String? {
        var replies = replies
        return { _ in replies.isEmpty ? nil : replies.removeFirst() }
    }

    @Test func aNewPasswordIsTypedTwice() throws {
        #expect(try PasswordPrompt.askNew(for: "b.7z", interactive: true, read: reader(["pw", "pw"])) == "pw")
        #expect {
            try PasswordPrompt.askNew(for: "b.7z", interactive: true, read: reader(["pw", "wp"]))
        } throws: { ($0 as? CommandFailure)?.message == "The passwords do not match." }
        #expect {
            try PasswordPrompt.askNew(for: "b.7z", interactive: true, read: reader(["pw", nil]))
        } throws: { ($0 as? CommandFailure)?.code == ExitStatus.cancelled }
    }

    @Test func askingNeedsATerminal() {
        #expect {
            try PasswordPrompt.ask(for: "a.7z", interactive: false, read: reader(["pw"]))
        } throws: { ($0 as? CommandFailure)?.code == ExitStatus.fatal }
    }

    /// getpass(3) cut a password at 128 characters without a word.
    @Test func aLongPasswordIsKeptWholeOrRefused() throws {
        let long = String(repeating: "x", count: PasswordPrompt.limit)
        #expect(try PasswordPrompt.accept(long) == long)
        #expect(try PasswordPrompt.accept("") == nil)
        #expect(throws: CommandFailure.self) { try PasswordPrompt.accept(long + "x") }
    }

    @Test func missingAndWrongAreTwoThingsAndPerArchive() async {
        let url = URL(fileURLWithPath: "/a.7z")
        let none = PasswordTries(given: nil, interactive: false)
        #expect(await none.provider(ArchivePasswordRequest(url: url, attempt: 1)) == nil)
        #expect(none.failure?.hasPrefix("password needed") == true)
        #expect(none.explain(.cancelled) == .failed(none.failure!))
        #expect(none.explain(.done) == .done)
        none.reset()
        #expect(none.failure == nil)
        #expect(none.explain(.cancelled) == .cancelled)

        let wrong = PasswordTries(given: "pw", interactive: false)
        #expect(await wrong.provider(ArchivePasswordRequest(url: url, attempt: 1)) == "pw")
        #expect(wrong.failure == nil)
        #expect(await wrong.provider(ArchivePasswordRequest(url: url, attempt: 2)) == nil)
        #expect(wrong.failure == "Wrong password")
    }
}
