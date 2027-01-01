//
//  CommandTests.swift
//  MacPackerCommandLineTests
//
//  Every command and its options, run as the built `macpacker` on the smoke
//  archives and on archives it writes itself. Exit codes: 0 ok, 1 warning,
//  2 error, 7 command-line error, 255 cancelled.
//

import Testing
import Foundation
import Core

private let smokeEntries = ["folder/README.md", "hello world.txt"]

private func json(_ text: String) throws -> Any {
    try JSONSerialization.jsonObject(with: Data(text.utf8))
}

private func paths(listed text: String) throws -> [String] {
    let listing = try #require(try json(text) as? [String: Any])
    return (listing["entries"] as? [[String: Any]] ?? []).compactMap { $0["path"] as? String }
}

struct GeneralCommandTests {

    @Test func helpAndVersion() throws {
        let tool = try Tool()
        #expect(try tool.run("--help").code == 0)
        #expect(try tool.run("extract", "--help").out.contains("--entry"))
        // a build of the package has no release version linked in
        // (scripts/build-command-line-tool.sh links the tag's), and says so as the app does
        let version = try tool.run("--version")
        #expect(version.code == 0)
        #expect(version.out.trimmingCharacters(in: .whitespacesAndNewlines) == "0.0.0-dev")
    }

    // `open`, which started the app, is no command of the tool's (Codex review of #499)
    @Test(arguments: [["bogus"], ["list"], ["extract", "a.zip", "--bogus"], ["create", "a.zip", "f", "--level", "nine"], ["open", "a.zip"]])
    func usageErrorsAre7(args: [String]) throws {
        let result = try Tool().run(args)
        #expect(result.code == 7, "\(args): \(result.err)")
        #expect(!result.err.isEmpty)
    }

    @Test func aMissingArchiveIs2() throws {
        let tool = try Tool()
        for command in ["list", "extract", "test", "info", "delete", "checksum"] {
            let result = try tool.run(command == "delete" ? [command, "missing.zip", "x"] : [command, "missing.zip"])
            #expect(result.code == 2, "\(command)")
            #expect(result.err.contains("missing.zip: no such file"), "\(command): \(result.err)")
        }
    }

    /// A failure Core does not word itself — here a folder that cannot be
    /// made — is an error, 2, with what the system said (PR #480 review: 1,
    /// "warning").
    @Test func anErrorOfTheSystemIs2() throws {
        let tool = try Tool()
        try tool.write("plain.txt", "a file")
        let result = try tool.run("extract", Tool.smoke("zip"), "-o", "plain.txt")
        #expect(result.code == 2)
        #expect(result.err.contains("plain.txt"))
    }

    @Test func quietPrintsNothingButErrors() throws {
        let tool = try Tool()
        let result = try tool.run("extract", Tool.smoke("zip"), "-o", "out", "-q", "--no-progress", "--yes", "-y", "-bd")
        #expect(result.code == 0)
        #expect(result.out.isEmpty)
        #expect(tool.exists("out/smoke/hello world.txt"))
    }
}

struct ListCommandTests {

    @Test(arguments: ["zip", "7z", "tar.gz", "tar.bz2", "tar.lz4"])
    func listsEveryFormat(ext: String) throws {
        let result = try Tool().run("list", Tool.smoke(ext))
        #expect(result.code == 0, "\(result.err)")
        for entry in smokeEntries { #expect(result.out.contains(entry)) }
    }

    @Test func shortFormsAndJson() throws {
        let tool = try Tool()
        #expect(try tool.run("l", Tool.smoke("7z")).out.contains("hello world.txt"))
        #expect(try tool.run("ls", Tool.smoke("zip")).code == 0)
        let listed = try paths(listed: tool.run("list", "--json", Tool.smoke("tar.gz")).out)
        #expect(Set(smokeEntries).isSubset(of: listed))
        let details = try tool.run("l", "-slt", Tool.smoke("zip")).out
        #expect(details.contains("Path = hello world.txt"))
        #expect(details.contains("Size = 13"))
    }

    @Test func hiddenEntriesAndEncodingAndEngine() throws {
        let tool = try Tool()
        try tool.write("in/.DS_Store", "x")
        try tool.write("in/seen.txt", "x")
        #expect(try tool.run("create", "h.zip", "in").code == 0)
        #expect(try paths(listed: tool.run("list", "--json", "h.zip").out).contains("in/.DS_Store"))
        #expect(try !paths(listed: tool.run("list", "--json", "--no-hidden", "h.zip").out).contains("in/.DS_Store"))

        #expect(try tool.run("list", "--encoding", "shiftJIS", Tool.smoke("zip")).code == 0)
        let unknown = try tool.run("list", "--encoding", "klingon", Tool.smoke("zip"))
        #expect(unknown.code == 7)
        #expect(unknown.err.contains("Unknown encoding"))

        let xad = try tool.run("info", "--json", "--engine", "xad", Tool.smoke("zip"))
        #expect(((try json(xad.out) as? [String: Any])?["engine"] as? String)?.hasPrefix("XAD") == true)
        #expect(try tool.run("list", "--engine", "bogus", Tool.smoke("zip")).code == 7)
    }

    @Test func notAnArchiveIs2() throws {
        let tool = try Tool()
        try tool.write("broken.zip", "not an archive")
        #expect(try tool.run("list", "broken.zip").code == 2)
    }

    /// An archive whose entries state sizes past what 64 bits hold — a
    /// crafted one — is listed with each engine that reads its sizes, its
    /// size the most there is.
    @Test(arguments: ["7zip", "xad"])
    func sizesPastWhatFitsAreListed(engine: String) throws {
        let tool = try Tool()
        try craftedZip64(stating: [.max, 1 << 63, 1 << 62, 1 << 62, 1 << 62], at: tool.url("crafted.zip"))
        let listed = try tool.run("list", "--engine", engine, "crafted.zip")
        #expect(listed.code == 0, "\(listed.err)")
        #expect(listed.out.contains("f4.bin"))
        let info = try tool.run("info", "--json", "--engine", engine, "crafted.zip")
        #expect(info.code == 0, "\(info.err)")
        #expect((try json(info.out) as? [String: Any])?["size"] as? Int64 == .max, "\(info.out)")
    }
}

struct ExtractCommandTests {

    @Test func smartWrapsWhatWouldSpillOut() throws {
        let tool = try Tool()
        let result = try tool.run("extract", Tool.smoke("zip"), "-o", "out")
        #expect(result.code == 0, "\(result.err)")
        #expect(result.out.contains("Extracted smoke.zip → smoke"))
        #expect(tool.text("out/smoke/hello world.txt") != nil)
        #expect(tool.text("out/smoke/folder/README.md") != nil)
    }

    @Test func noSmartAndTheShortX() throws {
        let tool = try Tool()
        #expect(try tool.run("extract", "--no-smart", Tool.smoke("7z"), "-o", "a").code == 0)
        #expect(tool.exists("a/hello world.txt") && tool.exists("a/folder/README.md"))
        #expect(try tool.run("x", Tool.smoke("tar.gz"), "-ob").code == 0)
        #expect(tool.exists("b/hello world.txt") && tool.exists("b/folder/README.md"))
    }

    /// x extracts the entries named after the archive, and nothing else
    /// (Codex review of #499: all of it, then the entry tried as an archive).
    @Test func theShortXExtractsTheEntriesNamed() throws {
        let tool = try Tool()
        let result = try tool.run("x", Tool.smoke("zip"), "folder/README.md", "-oout")
        #expect(result.code == 0, "\(result.err)")
        #expect(tool.exists("out/folder/README.md"))
        #expect(!tool.exists("out/hello world.txt"))
    }

    /// With -y, what is there is written over: a file is
    /// replaced, a folder merged into and what else it holds kept. Without,
    /// nothing is (Codex review of #499: -y did nothing).
    @Test func yesWritesOver() throws {
        let tool = try Tool()
        try tool.write("out/hello world.txt", "old")
        try tool.write("out/folder/mine.txt", "mine")
        let result = try tool.run("x", Tool.smoke("zip"), "-y", "-oout")
        #expect(result.code == 0, "\(result.err)")
        #expect(tool.text("out/hello world.txt") != "old")
        #expect(tool.exists("out/folder/README.md"))
        #expect(tool.text("out/folder/mine.txt") == "mine")
        #expect(!tool.exists("out/hello world 2.txt") && !tool.exists("out/folder 2"))
        #expect(result.out.contains("folder, hello world.txt"), "\(result.out)")

        #expect(try tool.run("x", Tool.smoke("zip"), "-oout").code == 0)
        #expect(tool.exists("out/hello world 2.txt") && tool.exists("out/folder 2/README.md"))
    }

    /// The folder smart extraction or --to-folder names is merged into too,
    /// and so is a single entry's.
    @Test func yesMergesIntoTheFolderNamed() throws {
        let tool = try Tool()
        try tool.write("smart/smoke/mine.txt", "mine")
        #expect(try tool.run("extract", Tool.smoke("zip"), "-y", "-o", "smart").code == 0)
        #expect(tool.exists("smart/smoke/hello world.txt") && tool.text("smart/smoke/mine.txt") == "mine")
        #expect(!tool.exists("smart/smoke 2"))

        try tool.write("named/smoke/mine.txt", "mine")
        #expect(try tool.run("extract", "--to-folder", Tool.smoke("zip"), "-y", "-o", "named").code == 0)
        #expect(tool.exists("named/smoke/hello world.txt") && tool.text("named/smoke/mine.txt") == "mine")
        #expect(!tool.exists("named/smoke 2"))

        try tool.write("one/folder/README.md", "old")
        let result = try tool.run("x", Tool.smoke("zip"), "folder/README.md", "-y", "-oone")
        #expect(result.code == 0, "\(result.err)")
        #expect(tool.text("one/folder/README.md") != "old" && !tool.exists("one/folder/README 2.md"))
        #expect(result.out.contains("folder/README.md"), "\(result.out)")
    }

    /// -y replaces a link, never what it points to, and merges into no folder
    /// through one: what is extracted stays in the output folder.
    @Test func yesNeverWritesThroughALink() throws {
        let tool = try Tool()
        try tool.write("outside/kept.txt", "kept")
        try FileManager.default.createDirectory(at: tool.url("out"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: tool.url("out/hello world.txt"), withDestinationURL: tool.url("outside/kept.txt"))
        try FileManager.default.createSymbolicLink(at: tool.url("out/folder"), withDestinationURL: tool.url("outside"))
        let result = try tool.run("x", Tool.smoke("zip"), "-y", "-oout")
        #expect(result.code == 0, "\(result.err)")
        #expect(tool.text("outside/kept.txt") == "kept")
        #expect(try FileManager.default.contentsOfDirectory(atPath: tool.url("outside").path) == ["kept.txt"])
        let type = try FileManager.default.attributesOfItem(atPath: tool.url("out/hello world.txt").path)[.type] as? FileAttributeType
        #expect(type == .typeRegular)
        #expect(tool.exists("out/folder 2/README.md"))
    }

    @Test func hereAndToFolder() throws {
        let tool = try Tool()
        try FileManager.default.copyItem(atPath: Tool.smoke("zip"), toPath: tool.url("copy.zip").path)
        #expect(try tool.run("extract", "--here", tool.url("copy.zip").path).code == 0)
        #expect(tool.exists("copy/hello world.txt"))
        #expect(try tool.run("extract", "--to-folder", "--no-smart", Tool.smoke("zip"), "-o", "out").code == 0)
        #expect(tool.exists("out/smoke/hello world.txt"))
    }

    @Test func severalArchives() throws {
        let tool = try Tool()
        let result = try tool.run("extract", Tool.smoke("zip"), Tool.smoke("tar.bz2"), "-o", "out")
        #expect(result.code == 0)
        #expect(tool.exists("out/smoke/hello world.txt") && tool.exists("out/smoke 2/hello world.txt"))
    }

    /// Entries keep the folders they are in: two `a.txt` side by side are not
    /// one `a.txt` and an `a 2.txt` (PR #480 review).
    @Test func entriesKeepTheirFolders() throws {
        let tool = try Tool()
        try tool.write("in/docs/a.txt", "docs")
        try tool.write("in/src/a.txt", "src")
        try tool.write("in/other.txt", "other")
        #expect(try tool.run("create", "--contents", "x.zip", "in").code == 0)

        let result = try tool.run("x", "x.zip", "-i", "docs/a.txt", "--entry", "src/a.txt", "-o", "out")
        #expect(result.code == 0, "\(result.err)")
        #expect(tool.text("out/docs/a.txt") == "docs")
        #expect(tool.text("out/src/a.txt") == "src")
        #expect(!tool.exists("out/other.txt") && !tool.exists("out/a.txt"))
        #expect(result.out.contains("docs/a.txt, src/a.txt"))

        // a folder, and what is already there is not written over
        #expect(try tool.run("extract", "x.zip", "-i", "docs", "-o", "out").out.contains("docs 2"))
        #expect(try tool.run("extract", "x.zip", "-i", "nope", "-o", "out").code == 2)
    }

    /// An entry's folders are made inside the output folder, never through a
    /// link there (Codex review of #499: out/folder linked elsewhere took
    /// README.md along).
    @Test func anEntryIsNotWrittenThroughALink() throws {
        let tool = try Tool()
        let outside = tool.url("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: tool.url("out"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: tool.url("out/folder"), withDestinationURL: outside)

        let result = try tool.run("extract", Tool.smoke("zip"), "-i", "folder/README.md", "-o", "out")
        #expect(result.code == 2)
        #expect(result.err.contains("folder"), "\(result.err)")
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
    }
}

struct PasswordCommandTests {

    /// An archive with a password, written by the tool itself.
    private func encrypted(_ tool: Tool, _ name: String = "enc.7z", names: Bool = false) throws {
        try tool.write("in/secret.txt", "secret")
        var args = ["create", name, "in", "-p", "right"]
        if names { args.append("--encrypt-names") }
        #expect(try tool.run(args).code == 0)
    }

    @Test(arguments: ["enc.7z", "enc.zip"])
    func extractWithoutWithWrongWithRight(name: String) throws {
        let tool = try Tool()
        try encrypted(tool, name)

        let none = try tool.run("extract", name, "-o", "none")
        #expect(none.code == 2)
        #expect(none.err.contains("password needed"), "\(none.err)")

        let wrong = try tool.run("extract", name, "-o", "wrong", "-p", "wrong")
        #expect(wrong.code == 2)
        #expect(wrong.err.contains("Wrong password"), "\(wrong.err)")
        #expect(!tool.exists("wrong/enc/in/secret.txt") && !tool.exists("wrong/in/secret.txt"))

        #expect(try tool.run("extract", name, "-o", "right", "-p", "right").code == 0)
        #expect(tool.text("right/in/secret.txt") == "secret")

        #expect(try tool.run(["extract", name, "-o", "env"], env: ["MACPACKER_PASSWORD": "right"]).code == 0)
        #expect(tool.text("env/in/secret.txt") == "secret")
    }

    /// One archive's wrong password is not the next one's (PR #480 review: a
    /// plain zip after it was extracted, and reported "Wrong password").
    @Test func eachArchiveHasItsOwnPasswordTrouble() throws {
        let tool = try Tool()
        try encrypted(tool)
        let result = try tool.run(["extract", "enc.7z", Tool.smoke("zip"), "-o", "out"], env: ["MACPACKER_PASSWORD": "wrong"])
        #expect(result.code == 2)
        #expect(result.err.contains("enc.7z: Wrong password"))
        #expect(!result.err.contains("smoke.zip"))
        #expect(result.out.contains("Extracted smoke.zip"))
    }

    /// What is added to an encrypted archive takes its password, so a wrong
    /// one fails and changes nothing (Codex review of #499: the file went in
    /// under the wrong password, and the archive held two).
    @Test(arguments: ["enc.7z", "enc.zip"])
    func addingWithAWrongPasswordChangesNothing(name: String) throws {
        let tool = try Tool()
        try encrypted(tool, name)
        try tool.write("new.txt", "new")
        let before = try Data(contentsOf: tool.url(name))

        let wrong = try tool.run("create", name, "new.txt", "-p", "wrong")
        #expect(wrong.code == 2)
        #expect(wrong.err.contains("Wrong password"), "\(wrong.err)")
        let none = try tool.run("create", name, "new.txt")
        #expect(none.code == 2)
        #expect(none.err.contains("password needed"), "\(none.err)")
        #expect(try Data(contentsOf: tool.url(name)) == before)

        #expect(try tool.run("create", name, "new.txt", "-p", "right").code == 0)
        #expect(try tool.run("extract", name, "--no-smart", "-o", "out", "-p", "right").code == 0)
        #expect(tool.text("out/new.txt") == "new" && tool.text("out/in/secret.txt") == "secret")
    }

    @Test func testListInfoAndDeleteSayWhatIsMissing() throws {
        let tool = try Tool()
        try encrypted(tool, names: true)
        for args in [["test", "enc.7z"], ["list", "enc.7z"], ["info", "enc.7z"], ["delete", "enc.7z", "in"], ["x", "enc.7z", "-i", "in"]] {
            let result = try tool.run(args)
            #expect(result.code == 2, "\(args)")
            #expect(result.err.contains("password needed") || result.out.contains("password needed"), "\(args): \(result.err)")
        }
        let wrong = try tool.run("test", "enc.7z", "-p", "wrong")
        #expect(wrong.code == 2 && wrong.err.contains("Wrong password"), "\(wrong.err)")
        #expect(try tool.run("test", "enc.7z", "-p", "right").out.contains("enc.7z: OK"))
        #expect(try tool.run("list", "enc.7z", "-p", "right").out.contains("in/secret.txt"))
    }

    /// `a -p backup.7z d1 d2` asks for the password: without a terminal
    /// that is an error, and nothing is written (PR #480 review: d1.zip).
    @Test func aBarePNeedsATerminal() throws {
        let tool = try Tool()
        try tool.write("d1/a.txt", "a")
        try tool.write("d2/b.txt", "b")
        let result = try tool.run("a", "-p", "backup.7z", "d1", "d2")
        #expect(result.code == 2)
        #expect(result.err.contains("needs a terminal"))
        #expect(!tool.exists("backup.7z") && !tool.exists("d1.zip"))
    }

    @Test func aNewPasswordIsAskedTwice() throws {
        let tool = try Tool()
        try tool.write("in/secret.txt", "secret")
        let made = try tool.runWithTerminal(["a", "-p", "b.7z", "in"], answers: [
            ("Password for b.7z: ", "typed"), ("Repeat the password: ", "typed")])
        #expect(made.code == 0, "\(made.out)")
        #expect(try tool.run("test", "b.7z", "-p", "typed").code == 0)
        #expect(try tool.run("test", "b.7z").code == 2)

        let mismatch = try tool.runWithTerminal(["create", "--ask-password", "c.7z", "in"], answers: [
            ("Password for c.7z: ", "typed"), ("Repeat the password: ", "tpyed")])
        #expect(mismatch.code == 2)
        #expect(mismatch.out.contains("The passwords do not match"))
        #expect(!tool.exists("c.7z"))
    }

    @Test func aWrongPasswordIsAskedAgainAtATerminal() throws {
        let tool = try Tool()
        try encrypted(tool)
        let result = try tool.runWithTerminal(["extract", "enc.7z", "-o", "out", "-p", "wrong"], answers: [
            ("Wrong password. Password for enc.7z: ", "right")])
        #expect(result.code == 0, "\(result.out)")
        #expect(tool.text("out/in/secret.txt") == "secret")

        let cancelled = try tool.runWithTerminal(["extract", "enc.7z", "-o", "none"], answers: [
            ("Password for enc.7z: ", "")])
        #expect(cancelled.code == 255)
    }
}

struct TestCommandTests {

    @Test func intactArchives() throws {
        let tool = try Tool()
        let result = try tool.run("t", Tool.smoke("zip"), Tool.smoke("7z"), Tool.smoke("tar.gz"))
        #expect(result.code == 0)
        #expect(result.out.contains("smoke.zip: OK") && result.out.contains("smoke.7z: OK"))
        let report = try #require(try json(tool.run("test", "--json", Tool.smoke("zip")).out) as? [[String: Any]])
        #expect(report.first?["result"] as? String == "ok")
    }

    @Test func aDamagedArchiveIs2() throws {
        let tool = try Tool()
        var data = try Data(contentsOf: URL(fileURLWithPath: Tool.smoke("zip")))
        // in the middle of README.md's compressed bytes
        for offset in 120..<140 { data[offset] ^= 0xFF }
        try data.write(to: tool.url("damaged.zip"))
        let result = try tool.run("test", "--json", "damaged.zip")
        #expect(result.code == 2)
        #expect(result.out.contains("\"damaged\"") || result.out.contains("\"error\""), "\(result.out)")
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: Tool.smoke.deletingLastPathComponent().appending(path: "TestArchives/zip/unsupportedMethod.zip").path)))
    func entriesThatCannotBeCheckedAre1() throws {
        let archive = Tool.smoke.deletingLastPathComponent().appending(path: "TestArchives/zip/unsupportedMethod.zip").path
        let result = try Tool().run("test", archive)
        #expect(result.code == 1)
        #expect(result.out.contains("NOT FULLY CHECKED"))
    }
}

struct CreateCommandTests {

    private func prepared() throws -> Tool {
        let tool = try Tool()
        try tool.write("in/a.txt", String(repeating: "compressible ", count: 5000))
        try tool.write("in/sub/b.txt", "b")
        try tool.write("in/.DS_Store", "finder")
        return tool
    }

    @Test func theFormatFollowsTheNameOrTheOption() throws {
        let tool = try prepared()
        #expect(try tool.run("create", "a.zip", "in").out.contains("Created a.zip"))
        #expect(tool.magic("a.zip") == Tool.zipMagic)
        #expect(try tool.run("create", "b.7z", "in").code == 0)
        #expect(tool.magic("b.7z") == Tool.sevenZipMagic)
        #expect(try tool.run("create", "plain", "in").code == 0)
        #expect(tool.magic("plain.zip") == Tool.zipMagic)
        // PR #480 review: these wrote a zip named .zip
        for (index, name) in ["7Z", "7zip", "7ZIP"].enumerated() {
            #expect(try tool.run("create", "--format", name, "f\(index)", "in").code == 0)
            #expect(tool.magic("f\(index).7z") == Tool.sevenZipMagic, "\(name)")
        }
        #expect(try tool.run("a", "-t7z", "g", "in").code == 0)
        #expect(tool.magic("g.7z") == Tool.sevenZipMagic)
        // a tarball by its name, or by the option (#228)
        #expect(try tool.run("create", "t.tar.gz", "in").code == 0)
        #expect(tool.magic("t.tar.gz").hasPrefix("1f8b"))
        #expect(try tool.run("create", "--format", "tgz", "u", "in").code == 0)
        #expect(tool.magic("u.tar.gz").hasPrefix("1f8b"))
    }

    @Test(arguments: [
        ["create", "--format", "rar", "r", "in"],
        ["create", "--format", "7z", "named.zip", "in"],
        ["create", "named.dat", "in"],
        ["create", "--for-windows", "--format", "7z", "w", "in"],
        ["create", "--for-windows", "w.7z", "in"],
        ["create", "--each", "--for-windows", "-t7z", "in"],
        ["create", "-m", "lzma2", "m.zip", "in"],
        ["create", "-m", "bogus", "m.7z", "in"],
        ["create", "--encryption", "bogus", "-p", "pw", "e.zip", "in"],
        ["create", "--dictionary", "lots", "d.7z", "in"],
        ["create", "--volume-size", "0", "v.7z", "in"],
        // Codex review of #499: these crashed the tool
        ["create", "--volume-size", "18446744073709551615g", "v.7z", "in"],
        ["create", "--dictionary", "18014398509481984k", "d.7z", "in"],
        // encryption asked for that would not happen (Codex review of #499)
        ["create", "--encrypt-names", "n.7z", "in"],
        ["a", "-mhe=on", "n.7z", "in"],
        ["create", "--encrypt-names", "-p", "pw", "n.zip", "in"],
        ["create", "--encryption", "aes256", "e.zip", "in"],
        ["create", "-p", "", "e.zip", "in"],
        ["create", "-p", "pässwörd", "u.zip", "in"],
        // a split that would not happen (Codex review of #520): the tool named
        // a first volume that wasn't there
        ["create", "--volume-size", "1m", "v.tar", "in"],
        ["create", "--volume-size", "1m", "v.tar.gz", "in"],
        ["create", "--volume-size", "1m", "v.iso", "in"],
        ["create", "--volume-size", "1m", "v.wim", "in"],
        ["create", "--volume-size", "1m", "v.dmg", "in"],
    ])
    func refusedOptions(args: [String]) throws {
        let tool = try prepared()
        let result = try tool.run(args)
        #expect(result.code == 7, "\(args): \(result.err)")
        let written = try FileManager.default.contentsOfDirectory(atPath: tool.work.path).filter { $0 != "in" }
        #expect(written.isEmpty, "\(args) wrote \(written)")
    }

    @Test func eachInputItsOwnArchive() throws {
        let tool = try prepared()
        try tool.write("c.txt", "c")
        let zips = try tool.run("create", "--each", "-o", "zips", "in", "c.txt")
        #expect(zips.code == 0)
        #expect(tool.magic("zips/in.zip") == Tool.zipMagic && tool.magic("zips/c.zip") == Tool.zipMagic)
        // PR #480 review: these were zips named .7z
        #expect(try tool.run("create", "--each", "--format", "7z", "-o", "7z", "in", "c.txt").code == 0)
        #expect(tool.magic("7z/in.7z") == Tool.sevenZipMagic && tool.magic("7z/c.7z") == Tool.sevenZipMagic)
        // next to each input, without -o; never over what is there
        #expect(try tool.run("create", "--each", "c.txt").code == 0)
        #expect(try tool.run("create", "--each", "c.txt").code == 0)
        #expect(tool.exists("c.zip") && tool.exists("c 2.zip"))
    }

    @Test func contentsLevelMethodAndMacData() throws {
        let tool = try prepared()
        #expect(try tool.run("create", "--contents", "c.zip", "in").code == 0)
        let contents = try paths(listed: tool.run("list", "--json", "c.zip").out)
        #expect(contents.contains("a.txt") && contents.contains("sub/b.txt") && !contents.contains("in"))

        #expect(try tool.run("create", "-l", "0", "store.zip", "in").code == 0)
        #expect(try tool.run("create", "-l", "9", "-m", "deflate", "small.zip", "in").code == 0)
        let size = { (name: String) in (try? FileManager.default.attributesOfItem(atPath: tool.url(name).path)[.size] as? Int) ?? 0 }
        #expect(size("store.zip") > size("small.zip") * 4)

        #expect(try tool.run("create", "--exclude-mac-data", "nomac.zip", "in").code == 0)
        #expect(try !paths(listed: tool.run("list", "--json", "nomac.zip").out).contains("in/.DS_Store"))
        #expect(try tool.run("create", "--for-windows", "win", "in").code == 0)
        #expect(tool.magic("win.zip") == Tool.zipMagic)
        #expect(try !paths(listed: tool.run("list", "--json", "win.zip").out).contains("in/.DS_Store"))
    }

    @Test func sevenZipsSettingsAndEncryption() throws {
        let tool = try prepared()
        for args in [
            ["a", "-mx=9", "-mm=LZMA2", "-md=1m", "-mfb=32", "-ms=on", "s.7z", "in"],
            ["create", "--no-solid", "-m", "bzip2", "n.7z", "in"],
            ["create", "-m", "ppmd", "p.7z", "in"],
            ["create", "-m", "copy", "c.7z", "in"],
            ["create", "--encryption", "zipcrypto", "-p", "pw", "zc.zip", "in"],
            ["create", "--encryption", "aes256", "-p", "pw", "aes.zip", "in"],
            ["create", "-p", "pw", "--encrypt-names", "names.7z", "in"],
        ] {
            #expect(try tool.run(args).code == 0, "\(args)")
            let archive = args[args.count - 2]
            let tested = try tool.run("test", archive, "-p", "pw")
            #expect(tested.code == 0, "\(args): \(tested.err)")
        }
        #expect(try tool.run("list", "names.7z").code == 2)
        #expect(try tool.run("list", "aes.zip").code == 0)
        #expect(try tool.run("test", "aes.zip").code == 2)
    }

    @Test func volumes() throws {
        let tool = try prepared()
        var random = Data(count: 300_000)
        for index in random.indices { random[index] = UInt8.random(in: 0...255) }
        try random.write(to: tool.url("in/random.bin"))
        #expect(try tool.run("create", "--volume-size", "100k", "v.7z", "in").code == 0)
        #expect(tool.exists("v.7z.001") && tool.exists("v.7z.002") && tool.exists("v.7z.003"))
        #expect(try tool.run("test", "v.7z.001").code == 0)
        #expect(try tool.run("a", "-v100k", "w.zip", "in").code == 0)
        #expect(try tool.run("test", "w.zip.001").code == 0)
    }

    /// Adding to an archive that exists goes by the options too (PR #480
    /// review: a password was dropped, and what was added was plain).
    @Test func addingToAnExistingArchive() throws {
        let tool = try prepared()
        try tool.write("more/c.txt", "c")
        #expect(try tool.run("create", "x.zip", "in/a.txt").code == 0)

        let added = try tool.run(["create", "x.zip", "more"], env: ["MACPACKER_PASSWORD": "pw"])
        #expect(added.code == 0)
        #expect(added.out.contains("added 1 item"))
        #expect(try tool.run("test", "x.zip").code == 2)
        #expect(try tool.run("test", "x.zip", "-p", "pw").code == 0)

        // what is encrypted in it is copied only with its password
        #expect(try tool.run("create", "--contents", "x.zip", "in/sub").code == 2)
        #expect(try tool.run("create", "--contents", "-p", "pw", "x.zip", "in/sub").code == 0)
        #expect(try paths(listed: tool.run("list", "--json", "x.zip").out).contains("b.txt"))

        #expect(try tool.run("create", "--format", "7z", "x.zip", "more").code == 7)
        #expect(try tool.run("create", "--volume-size", "10k", "x.zip", "more").code == 7)
        // a tarball takes what is added and stays one (#228)
        try FileManager.default.copyItem(atPath: Tool.smoke("tar.gz"), toPath: tool.url("t.tar.gz").path)
        #expect(try tool.run("create", "t.tar.gz", "more").code == 0)
        #expect(tool.magic("t.tar.gz").hasPrefix("1f8b"), "no longer gzip")
        let listed = try paths(listed: tool.run("list", "--json", "t.tar.gz").out)
        #expect(listed.contains("hello world.txt") && listed.contains { $0.hasSuffix("c.txt") }, "\(listed)")
        #expect(try tool.run("create", "--format", "tar.gz", "t.tar.gz", "more").code == 0)
        #expect(try tool.run("create", "--format", "tar", "t.tar.gz", "more").code == 7)
    }

    /// A name without its extension is the archive with it, and
    /// adds to it when it exists (Codex review of #499: a new backup.zip was
    /// written over the old one).
    @Test func aNameWithoutItsExtensionAddsToTheArchiveWithIt() throws {
        let tool = try prepared()
        try tool.write("new.txt", "new")
        #expect(try tool.run("create", "backup.zip", "in/a.txt").code == 0)
        #expect(try tool.run("a", "backup", "new.txt").code == 0)
        #expect(try paths(listed: tool.run("list", "--json", "backup.zip").out).sorted() == ["a.txt", "new.txt"])

        #expect(try tool.run("create", "b.7z", "in/a.txt").code == 0)
        #expect(try tool.run("a", "-t7z", "b", "new.txt").code == 0)
        #expect(try paths(listed: tool.run("list", "--json", "b.7z").out).sorted() == ["a.txt", "new.txt"])
        #expect(!tool.exists("backup") && !tool.exists("b"))
    }
}

struct DeleteInfoFormatsTests {

    @Test func delete() throws {
        let tool = try Tool()
        try FileManager.default.copyItem(atPath: Tool.smoke("zip"), toPath: tool.url("copy.zip").path)
        let removed = try tool.run("delete", "copy.zip", "hello world.txt")
        #expect(removed.code == 0)
        #expect(removed.out.contains("Removed 1 entry from copy.zip"))
        #expect(try paths(listed: tool.run("list", "--json", "copy.zip").out) == ["folder", "folder/README.md"])
        #expect(try tool.run("d", "copy.zip", "folder").code == 0)
        #expect(try tool.run("rm", "copy.zip", "nope").code == 2)
        // a tarball loses it too, and stays one (#228)
        try FileManager.default.copyItem(atPath: Tool.smoke("tar.gz"), toPath: tool.url("t.tar.gz").path)
        #expect(try tool.run("delete", "t.tar.gz", "hello world.txt").code == 0)
        #expect(tool.magic("t.tar.gz").hasPrefix("1f8b"), "no longer gzip")
        #expect(try paths(listed: tool.run("list", "--json", "t.tar.gz").out) == ["folder", "folder/README.md"])
    }

    @Test func info() throws {
        let tool = try Tool()
        let one = try tool.run("info", Tool.smoke("zip"))
        #expect(one.out.contains("format:") && one.out.contains("files:        2"))
        let both = try #require(try json(tool.run("info", "--json", Tool.smoke("zip"), Tool.smoke("7z")).out) as? [[String: Any]])
        #expect(both.count == 2)
        try tool.write("broken.zip", "not an archive")
        let broken = try tool.run("info", "broken.zip", Tool.smoke("zip"))
        #expect(broken.code == 2)
        #expect(broken.out.contains("smoke.zip"))
    }

    @Test func formats() throws {
        let tool = try Tool()
        let table = try tool.run("i")
        #expect(table.code == 0 && table.out.contains("zip") && table.out.contains("7zip"))
        let all = try #require(try json(tool.run("formats", "--json").out) as? [[String: Any]])
        let writes = Dictionary(uniqueKeysWithValues: all.map { ($0["id"] as? String ?? "", $0["writes"] as? Bool ?? false) })
        #expect(writes["zip"] == true && writes["7zip"] == true)
        #expect(writes["rar"] == false && writes["tar"] == true && writes["iso"] == true)
    }
}

/// `checksum` and its short form `h` (#233).
struct ChecksumCommandTests {

    private static let fox = "The quick brown fox jumps over the lazy dog"
    /// As `shasum`, `md5` and zlib's crc32 give them for `fox`.
    private static let foxChecksums = [
        "crc32": "414fa339",
        "md5": "9e107d9d372bb6826bd81d3542a419d6",
        "sha1": "2fd4e1c67a2d28fced849ee1bb76e7391b93eb12",
        "sha256": "d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592",
        "sha512": "07e547d9586f6a73f73fbac0435ed76951218fb7d0c8d788a309d785436bbb64"
            + "2e93a252a954f23912547d1e8a3b5ed6e1bfd7097821233fa0538f3db854fee6",
    ]

    @Test func printsTheFiveChecksumsOfEachFile() throws {
        let tool = try Tool()
        try tool.write("fox.txt", Self.fox)
        try tool.write("docs/fox copy.txt", Self.fox)
        let result = try tool.run("checksum", "fox.txt", "docs/fox copy.txt")
        #expect(result.code == 0, "\(result.err)")
        let checksums = """
              CRC-32   414fa339
              MD5      9e107d9d372bb6826bd81d3542a419d6
              SHA-1    2fd4e1c67a2d28fced849ee1bb76e7391b93eb12
              SHA-256  d7a8fbb307d7809469ca9abcb0082e4f8d5651e46d3cdb762d02d0bf37c9e592
              SHA-512  07e547d9586f6a73f73fbac0435ed76951218fb7d0c8d788a309d785436bbb642e93a252a954f23912547d1e8a3b5ed6e1bfd7097821233fa0538f3db854fee6
            """
        #expect(result.out == "fox.txt\n\(checksums)\n\ndocs/fox copy.txt\n\(checksums)\n")
    }

    /// One object per file, keyed as the skill says.
    @Test func hPrintsJSON() throws {
        let tool = try Tool()
        try tool.write("fox.txt", Self.fox)
        try tool.write("empty", "")
        let result = try tool.run("h", "fox.txt", "empty", "--json")
        #expect(result.code == 0, "\(result.err)")
        let objects = try #require(try json(result.out) as? [[String: String]])
        #expect(objects.count == 2)
        let file = try #require(objects.first?["file"])
        #expect(URL(fileURLWithPath: file).resolvingSymlinksInPath().path == tool.url("fox.txt").resolvingSymlinksInPath().path)
        #expect(objects[0].filter { $0.key != "file" } == Self.foxChecksums.merging(["result": "ok"]) { $1 })
        #expect(objects.last?["md5"] == "d41d8cd98f00b204e9800998ecf8427e")
    }

    /// A folder has no checksum; the files after it still get theirs.
    @Test func aFolderIsAnError() throws {
        let tool = try Tool()
        try tool.write("fox.txt", Self.fox)
        try tool.write("folder/inside.txt", "x")
        let result = try tool.run("checksum", "folder", "fox.txt")
        #expect(result.code == 2)
        #expect(result.err.contains("folder: is a folder"), "\(result.err)")
        #expect(result.out.contains(Self.foxChecksums["sha256"] ?? "-"))
    }
}

struct SkillCommandTests {

    @Test func showInstallUninstall() throws {
        let tool = try Tool()
        let skill = try tool.run("skill")
        #expect(skill.code == 0 && skill.out.contains("macpacker"))
        #expect(try tool.run("skill", "show").out == skill.out)
        // what tells MacPacker's skill from the user's own: without it, no
        // update of it would be allowed
        #expect(skill.out.contains(AgentSkill.marker))

        // found: the shared folder always, Claude Code by its folder
        try FileManager.default.createDirectory(at: tool.home.appending(path: ".claude"), withIntermediateDirectories: true)
        let installed = try tool.run("skill", "install")
        #expect(installed.code == 0, "\(installed.err)")
        let general = tool.home.appending(path: ".agents/skills/macpacker/SKILL.md")
        let claude = tool.home.appending(path: ".claude/skills/macpacker/SKILL.md")
        #expect(try String(contentsOf: general, encoding: .utf8) == skill.out)
        #expect(FileManager.default.fileExists(atPath: claude.path))

        #expect(try tool.run("skill", "install", "--path", "custom").code == 0)
        #expect(tool.exists("custom/macpacker/SKILL.md"))
        // Codex and Grok Build (formerly Cursor) read the shared folder: no
        // names of their own
        for unknown in ["codex", "cursor", "bogus"] {
            #expect(try tool.run("skill", "install", "--agent", unknown).code == 7, "\(unknown)")
        }

        #expect(try tool.run("skill", "uninstall").code == 0)
        #expect(!FileManager.default.fileExists(atPath: general.deletingLastPathComponent().path))
        #expect(!FileManager.default.fileExists(atPath: claude.deletingLastPathComponent().path))
        #expect(try tool.run("skill", "uninstall", "--path", "custom").code == 0)
        #expect(!tool.exists("custom/macpacker"))
    }

    /// A named agent gets the skill even where it is not found, and only it.
    @Test func aNamedAgentIsInstalledWhereItIsNotFound() throws {
        let tool = try Tool()
        #expect(!FileManager.default.fileExists(atPath: tool.home.appending(path: ".claude").path))
        let installed = try tool.run("skill", "install", "--agent", "claude")
        #expect(installed.code == 0, "\(installed.err)")
        #expect(FileManager.default.fileExists(atPath: tool.home.appending(path: ".claude/skills/macpacker/SKILL.md").path))
        #expect(!FileManager.default.fileExists(atPath: tool.home.appending(path: ".agents").path))
    }

    /// Most Macs match names without case: a project folder `MacPacker` in a
    /// skills folder is where `macpacker` would go (PR #480 review: uninstall
    /// removed all of it).
    @Test func aFolderOfTheSameNameStays() throws {
        let tool = try Tool()
        try tool.write("skills/MacPacker/notes.md", "mine")
        #expect(try tool.run("skill", "install", "--path", "skills").code == 2)
        #expect(try tool.run("skill", "uninstall", "--path", "skills").code == 0)
        try tool.write("skills/MacPacker/SKILL.md", "theirs")
        #expect(try tool.run("skill", "uninstall", "--path", "skills").code == 2)
        #expect(tool.text("skills/MacPacker/notes.md") == "mine")
        #expect(tool.text("skills/MacPacker/SKILL.md") == "theirs")
    }
}

/// --json for what writes: an object per archive, as test --json has them,
/// with the paths as they really are, a taken name's free one and each volume
/// of a split included (Codex review of #499: extract, create and delete had
/// no --json).
struct JSONResultTests {

    private func objects(_ result: Tool.Result) throws -> [[String: Any]] {
        try #require(try? json(result.out) as? [[String: Any]], "\(result.out)\(result.err)")
    }

    /// The paths the tool printed are those of `urls`: the tool's are
    /// /private/var, the tests' /var.
    private func same(_ paths: Any?, _ urls: [URL]) -> Bool {
        let printed = (paths as? [String]) ?? (paths as? String).map { [$0] }
        return printed?.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } == urls.map { $0.resolvingSymlinksInPath().path }
    }

    @Test func extract() throws {
        let tool = try Tool()
        let smoke = URL(fileURLWithPath: Tool.smoke("zip"))
        let first = try objects(tool.run("extract", Tool.smoke("zip"), "-o", "out", "--json"))
        #expect(first.count == 1 && first.first?["result"] as? String == "ok")
        #expect(same(first.first?["archive"], [smoke]))
        #expect(same(first.first?["extracted"], [tool.url("out/smoke")]))
        let second = try objects(tool.run("extract", Tool.smoke("zip"), "-o", "out", "--json"))
        #expect(same(second.first?["extracted"], [tool.url("out/smoke 2")]))
        let entry = try objects(tool.run("x", Tool.smoke("zip"), "folder/README.md", "-oone", "--json"))
        #expect(same(entry.first?["extracted"], [tool.url("one/folder/README.md")]))
    }

    @Test func extractFailing() throws {
        let tool = try Tool()
        try tool.write("a.txt", "a")
        #expect(try tool.run("create", "-p", "right", "enc.7z", "a.txt").code == 0)
        let result = try tool.run("extract", "--json", "-p", "wrong", "enc.7z", Tool.smoke("zip"), "-o", "out")
        #expect(result.code == 2)
        let all = try objects(result)
        #expect(all.map { $0["result"] as? String } == ["error", "ok"])
        #expect(all.first?["error"] as? String == "Wrong password")
        #expect(same(all.first?["archive"], [tool.url("enc.7z")]))
    }

    @Test func create() throws {
        let tool = try Tool()
        var data = Data(count: 300 << 10)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        try data.write(to: tool.url("big.bin"))

        let split = try tool.run("create", "-t7z", "-l", "0", "--volume-size", "100k", "v.7z", "big.bin", "--json")
        #expect(split.code == 0, "\(split.err)")
        let object = try #require(try objects(split).first)
        #expect(object["result"] as? String == "ok")
        #expect(same(object["archive"], [tool.url("v.7z.001")]))
        let volumes = (object["volumes"] as? [String]) ?? []
        #expect(volumes.count > 1)
        #expect(same(volumes, (1...volumes.count).map { tool.url(String(format: "v.7z.%03d", $0)) }))
        // and the line names the first volume, not a v.7z that is not there
        let line = try tool.run("create", "-t7z", "-l", "0", "--volume-size", "100k", "w.7z", "big.bin")
        #expect(line.out.contains("Created w.7z.001"), "\(line.out)")

        #expect(try tool.run("create", "--each", "big.bin").code == 0)
        let each = try objects(tool.run("create", "--each", "big.bin", "--json"))
        #expect(same(each.first?["archive"], [tool.url("big 2.zip")]))
        #expect(each.first?["volumes"] == nil)
    }

    @Test func addAndDelete() throws {
        let tool = try Tool()
        try tool.write("a.txt", "a")
        try tool.write("b.txt", "b")
        #expect(try tool.run("create", "x.zip", "a.txt").code == 0)
        let added = try objects(tool.run("create", "x", "b.txt", "--json"))
        #expect(added.first?["result"] as? String == "ok")
        #expect(same(added.first?["archive"], [tool.url("x.zip")]))
        #expect(added.first?["added"] as? [String] == ["b.txt"])

        let removed = try objects(tool.run("delete", "x.zip", "a.txt", "--json"))
        #expect(removed.first?["result"] as? String == "ok")
        #expect(removed.first?["removed"] as? [String] == ["a.txt"])

        let missing = try tool.run("delete", "x.zip", "nope.txt", "--json")
        #expect(missing.code == 2)
        #expect(try objects(missing).first?["error"] as? String == "No entry nope.txt")

        #expect(try tool.run("create", "-p", "right", "enc.7z", "a.txt").code == 0)
        let wrong = try tool.run("create", "-p", "wrong", "enc.7z", "b.txt", "--json")
        #expect(wrong.code == 2)
        let failed = try objects(wrong)
        #expect(failed.first?["result"] as? String == "error")
        #expect(failed.first?["error"] as? String == "Wrong password")
    }
}

@Suite(.serialized)
struct InterruptTests {

    /// Inputs that take a few seconds to compress: Ctrl-C lands on the first.
    private func slowInputs(_ tool: Tool) throws {
        for name in ["a", "b", "c"] {
            var data = Data(count: 24 << 20)
            data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
            try data.write(to: tool.url("\(name).bin"))
        }
    }

    private func waitUntil(_ what: String, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(30)
        while !condition() {
            #expect(Date() < deadline, "\(what) never happened")
            if Date() >= deadline { return }
            try await Task.sleep(for: .milliseconds(10))
        }
    }

    private func waitFor(_ tool: Tool, _ path: String) async throws {
        try await waitUntil("\(path) appearing") { tool.exists(path) }
    }

    /// Runs `process` to its end, while `meanwhile` acts on it.
    private func run(_ process: Process, of tool: Tool, meanwhile: @escaping @Sendable () async throws -> Void) async throws -> Tool.Result {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Tool.Result, Error>) in
            Task.detached {
                do {
                    let result = try tool.finish(process) { process in
                        try process.run()
                        Task { try await meanwhile() }
                    }
                    continuation.resume(returning: result)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    /// How much the tool has written to stderr: it clears its status line
    /// there each time it takes a Ctrl-C.
    private func stderrSize(_ tool: Tool) -> Int {
        ((try? FileManager.default.contentsOfDirectory(at: tool.root, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("err-") }
            .compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }.reduce(0, +)
    }

    /// Ctrl-C stops the archive being written and removes what it wrote, and
    /// the rest of the batch is not started (PR #480 review: it went on).
    @Test func ctrlCStopsTheBatch() async throws {
        let tool = try Tool()
        try slowInputs(tool)
        let process = tool.process(["create", "--each", "-t7z", "-l", "9", "-o", "out", "a.bin", "b.bin", "c.bin"])
        let result = try await run(process, of: tool) {
            try await self.waitFor(tool, "out/a.7z")
            process.interrupt()
        }
        #expect(result.code == 255)
        #expect(result.err.contains("cancelled"))
        #expect(!tool.exists("out/a.7z"), "half-written archive left behind")
        #expect(!tool.exists("out/b.7z") && !tool.exists("out/c.7z"))
    }

    /// Ctrl-C stops an add as it stops a new archive: the write is called
    /// off and cleans up after itself, and the archive stays as it was (Codex
    /// review of #499: with no job to stop, the tool quit at once and left
    /// its work copy behind). At a terminal, once the progress line shows.
    @Test func ctrlCStopsAnAdd() throws {
        let tool = try Tool()
        try slowInputs(tool)
        #expect(try tool.run("create", "-l", "0", "add.7z", "a.bin").code == 0)
        let before = try Data(contentsOf: tool.url("add.7z"))

        let result = try tool.runWithTerminal(["create", "-l", "9", "add.7z", "b.bin", "c.bin"], answers: [("Compressing add.7z", "\u{03}")])
        #expect(result.code == 255, "\(result.out)")
        #expect(result.out.contains("add.7z: cancelled"), "\(result.out)")
        #expect(try Data(contentsOf: tool.url("add.7z")) == before)
    }

    /// A second Ctrl-C stops the job as the first does, so what it wrote is
    /// still removed; only a third quits at once (Codex review
    /// of #499: the second quit at once and left the archive).
    @Test func aSecondCtrlCStillCleansUp() async throws {
        let tool = try Tool()
        try slowInputs(tool)
        let process = tool.process(["create", "-t7z", "-l", "9", "all", "a.bin", "b.bin", "c.bin"])
        let result = try await run(process, of: tool) {
            try await self.waitFor(tool, "all.7z")
            let before = self.stderrSize(tool)
            process.interrupt()
            // the second only once the first is taken, not merged with it
            try await self.waitUntil("the first Ctrl-C being taken") { self.stderrSize(tool) > before }
            if process.isRunning { process.interrupt() }
        }
        #expect(result.code == 255)
        #expect(!tool.exists("all.7z"), "half-written archive left behind")
    }
}
