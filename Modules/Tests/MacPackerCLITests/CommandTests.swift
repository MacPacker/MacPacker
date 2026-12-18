//
//  CommandTests.swift
//  MacPackerCLITests
//
//  Every command and its options, run as the built `macpacker` on the smoke
//  archives and on archives it writes itself. Exit codes are 7-Zip's: 0 ok,
//  1 warning, 2 error, 7 command-line error, 255 cancelled.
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
        let cli = try CLI()
        #expect(try cli.run("--help").code == 0)
        #expect(try cli.run("extract", "--help").out.contains("--entry"))
        // a build of the package has no release version linked in
        // (scripts/build-cli.sh links the tag's), and says so as the app does
        let version = try cli.run("--version")
        #expect(version.code == 0)
        #expect(version.out.trimmingCharacters(in: .whitespacesAndNewlines) == "0.0.0-dev")
    }

    // `open`, which started the app, is no command of the tool's (Codex review of #499)
    @Test(arguments: [["bogus"], ["list"], ["extract", "a.zip", "--bogus"], ["create", "a.zip", "f", "--level", "nine"], ["open", "a.zip"]])
    func usageErrorsAre7(args: [String]) throws {
        let result = try CLI().run(args)
        #expect(result.code == 7, "\(args): \(result.err)")
        #expect(!result.err.isEmpty)
    }

    @Test func aMissingArchiveIs2() throws {
        let cli = try CLI()
        for command in ["list", "extract", "test", "info", "delete"] {
            let result = try cli.run(command == "delete" ? [command, "missing.zip", "x"] : [command, "missing.zip"])
            #expect(result.code == 2, "\(command)")
            #expect(result.err.contains("missing.zip: no such file"), "\(command): \(result.err)")
        }
    }

    /// A failure Core does not word itself — here a folder that cannot be
    /// made — is an error, 2, with what the system said (PR #480 review: 1,
    /// "warning").
    @Test func anErrorOfTheSystemIs2() throws {
        let cli = try CLI()
        try cli.write("plain.txt", "a file")
        let result = try cli.run("extract", CLI.smoke("zip"), "-o", "plain.txt")
        #expect(result.code == 2)
        #expect(result.err.contains("plain.txt"))
    }

    @Test func quietPrintsNothingButErrors() throws {
        let cli = try CLI()
        let result = try cli.run("extract", CLI.smoke("zip"), "-o", "out", "-q", "--no-progress", "--yes", "-y", "-bd")
        #expect(result.code == 0)
        #expect(result.out.isEmpty)
        #expect(cli.exists("out/smoke/hello world.txt"))
    }
}

struct ListCommandTests {

    @Test(arguments: ["zip", "7z", "tar.gz", "tar.bz2", "tar.lz4"])
    func listsEveryFormat(ext: String) throws {
        let result = try CLI().run("list", CLI.smoke(ext))
        #expect(result.code == 0, "\(result.err)")
        for entry in smokeEntries { #expect(result.out.contains(entry)) }
    }

    @Test func sevenZipsFormsAndJson() throws {
        let cli = try CLI()
        #expect(try cli.run("l", CLI.smoke("7z")).out.contains("hello world.txt"))
        #expect(try cli.run("ls", CLI.smoke("zip")).code == 0)
        let listed = try paths(listed: cli.run("list", "--json", CLI.smoke("tar.gz")).out)
        #expect(Set(smokeEntries).isSubset(of: listed))
        let details = try cli.run("l", "-slt", CLI.smoke("zip")).out
        #expect(details.contains("Path = hello world.txt"))
        #expect(details.contains("Size = 13"))
    }

    @Test func hiddenEntriesAndEncodingAndEngine() throws {
        let cli = try CLI()
        try cli.write("in/.DS_Store", "x")
        try cli.write("in/seen.txt", "x")
        #expect(try cli.run("create", "h.zip", "in").code == 0)
        #expect(try paths(listed: cli.run("list", "--json", "h.zip").out).contains("in/.DS_Store"))
        #expect(try !paths(listed: cli.run("list", "--json", "--no-hidden", "h.zip").out).contains("in/.DS_Store"))

        #expect(try cli.run("list", "--encoding", "shiftJIS", CLI.smoke("zip")).code == 0)
        let unknown = try cli.run("list", "--encoding", "klingon", CLI.smoke("zip"))
        #expect(unknown.code == 7)
        #expect(unknown.err.contains("Unknown encoding"))

        let xad = try cli.run("info", "--json", "--engine", "xad", CLI.smoke("zip"))
        #expect(((try json(xad.out) as? [String: Any])?["engine"] as? String)?.hasPrefix("XAD") == true)
        #expect(try cli.run("list", "--engine", "bogus", CLI.smoke("zip")).code == 7)
    }

    @Test func notAnArchiveIs2() throws {
        let cli = try CLI()
        try cli.write("broken.zip", "not an archive")
        #expect(try cli.run("list", "broken.zip").code == 2)
    }
}

struct ExtractCommandTests {

    @Test func smartWrapsWhatWouldSpillOut() throws {
        let cli = try CLI()
        let result = try cli.run("extract", CLI.smoke("zip"), "-o", "out")
        #expect(result.code == 0, "\(result.err)")
        #expect(result.out.contains("Extracted smoke.zip → smoke"))
        #expect(cli.text("out/smoke/hello world.txt") != nil)
        #expect(cli.text("out/smoke/folder/README.md") != nil)
    }

    @Test func noSmartAndSevenZipsX() throws {
        let cli = try CLI()
        #expect(try cli.run("extract", "--no-smart", CLI.smoke("7z"), "-o", "a").code == 0)
        #expect(cli.exists("a/hello world.txt") && cli.exists("a/folder/README.md"))
        #expect(try cli.run("x", CLI.smoke("tar.gz"), "-ob").code == 0)
        #expect(cli.exists("b/hello world.txt") && cli.exists("b/folder/README.md"))
    }

    /// 7z x extracts the entries named after the archive, and nothing else
    /// (Codex review of #499: all of it, then the entry tried as an archive).
    @Test func sevenZipsXExtractsTheEntriesNamed() throws {
        let cli = try CLI()
        let result = try cli.run("x", CLI.smoke("zip"), "folder/README.md", "-oout")
        #expect(result.code == 0, "\(result.err)")
        #expect(cli.exists("out/folder/README.md"))
        #expect(!cli.exists("out/hello world.txt"))
    }

    /// With -y, as in 7-Zip's, what is there is written over: a file is
    /// replaced, a folder merged into and what else it holds kept. Without,
    /// nothing is (Codex review of #499: -y did nothing).
    @Test func yesWritesOver() throws {
        let cli = try CLI()
        try cli.write("out/hello world.txt", "old")
        try cli.write("out/folder/mine.txt", "mine")
        let result = try cli.run("x", CLI.smoke("zip"), "-y", "-oout")
        #expect(result.code == 0, "\(result.err)")
        #expect(cli.text("out/hello world.txt") != "old")
        #expect(cli.exists("out/folder/README.md"))
        #expect(cli.text("out/folder/mine.txt") == "mine")
        #expect(!cli.exists("out/hello world 2.txt") && !cli.exists("out/folder 2"))
        #expect(result.out.contains("folder, hello world.txt"), "\(result.out)")

        #expect(try cli.run("x", CLI.smoke("zip"), "-oout").code == 0)
        #expect(cli.exists("out/hello world 2.txt") && cli.exists("out/folder 2/README.md"))
    }

    /// The folder smart extraction or --to-folder names is merged into too,
    /// and so is a single entry's.
    @Test func yesMergesIntoTheFolderNamed() throws {
        let cli = try CLI()
        try cli.write("smart/smoke/mine.txt", "mine")
        #expect(try cli.run("extract", CLI.smoke("zip"), "-y", "-o", "smart").code == 0)
        #expect(cli.exists("smart/smoke/hello world.txt") && cli.text("smart/smoke/mine.txt") == "mine")
        #expect(!cli.exists("smart/smoke 2"))

        try cli.write("named/smoke/mine.txt", "mine")
        #expect(try cli.run("extract", "--to-folder", CLI.smoke("zip"), "-y", "-o", "named").code == 0)
        #expect(cli.exists("named/smoke/hello world.txt") && cli.text("named/smoke/mine.txt") == "mine")
        #expect(!cli.exists("named/smoke 2"))

        try cli.write("one/folder/README.md", "old")
        let result = try cli.run("x", CLI.smoke("zip"), "folder/README.md", "-y", "-oone")
        #expect(result.code == 0, "\(result.err)")
        #expect(cli.text("one/folder/README.md") != "old" && !cli.exists("one/folder/README 2.md"))
        #expect(result.out.contains("folder/README.md"), "\(result.out)")
    }

    /// -y replaces a link, never what it points to, and merges into no folder
    /// through one: what is extracted stays in the output folder.
    @Test func yesNeverWritesThroughALink() throws {
        let cli = try CLI()
        try cli.write("outside/kept.txt", "kept")
        try FileManager.default.createDirectory(at: cli.url("out"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: cli.url("out/hello world.txt"), withDestinationURL: cli.url("outside/kept.txt"))
        try FileManager.default.createSymbolicLink(at: cli.url("out/folder"), withDestinationURL: cli.url("outside"))
        let result = try cli.run("x", CLI.smoke("zip"), "-y", "-oout")
        #expect(result.code == 0, "\(result.err)")
        #expect(cli.text("outside/kept.txt") == "kept")
        #expect(try FileManager.default.contentsOfDirectory(atPath: cli.url("outside").path) == ["kept.txt"])
        let type = try FileManager.default.attributesOfItem(atPath: cli.url("out/hello world.txt").path)[.type] as? FileAttributeType
        #expect(type == .typeRegular)
        #expect(cli.exists("out/folder 2/README.md"))
    }

    @Test func hereAndToFolder() throws {
        let cli = try CLI()
        try FileManager.default.copyItem(atPath: CLI.smoke("zip"), toPath: cli.url("copy.zip").path)
        #expect(try cli.run("extract", "--here", cli.url("copy.zip").path).code == 0)
        #expect(cli.exists("copy/hello world.txt"))
        #expect(try cli.run("extract", "--to-folder", "--no-smart", CLI.smoke("zip"), "-o", "out").code == 0)
        #expect(cli.exists("out/smoke/hello world.txt"))
    }

    @Test func severalArchives() throws {
        let cli = try CLI()
        let result = try cli.run("extract", CLI.smoke("zip"), CLI.smoke("tar.bz2"), "-o", "out")
        #expect(result.code == 0)
        #expect(cli.exists("out/smoke/hello world.txt") && cli.exists("out/smoke 2/hello world.txt"))
    }

    /// Entries keep the folders they are in: two `a.txt` side by side are not
    /// one `a.txt` and an `a 2.txt` (PR #480 review).
    @Test func entriesKeepTheirFolders() throws {
        let cli = try CLI()
        try cli.write("in/docs/a.txt", "docs")
        try cli.write("in/src/a.txt", "src")
        try cli.write("in/other.txt", "other")
        #expect(try cli.run("create", "--contents", "x.zip", "in").code == 0)

        let result = try cli.run("x", "x.zip", "-i", "docs/a.txt", "--entry", "src/a.txt", "-o", "out")
        #expect(result.code == 0, "\(result.err)")
        #expect(cli.text("out/docs/a.txt") == "docs")
        #expect(cli.text("out/src/a.txt") == "src")
        #expect(!cli.exists("out/other.txt") && !cli.exists("out/a.txt"))
        #expect(result.out.contains("docs/a.txt, src/a.txt"))

        // a folder, and what is already there is not written over
        #expect(try cli.run("extract", "x.zip", "-i", "docs", "-o", "out").out.contains("docs 2"))
        #expect(try cli.run("extract", "x.zip", "-i", "nope", "-o", "out").code == 2)
    }

    /// An entry's folders are made inside the output folder, never through a
    /// link there (Codex review of #499: out/folder linked elsewhere took
    /// README.md along).
    @Test func anEntryIsNotWrittenThroughALink() throws {
        let cli = try CLI()
        let outside = cli.url("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: cli.url("out"), withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: cli.url("out/folder"), withDestinationURL: outside)

        let result = try cli.run("extract", CLI.smoke("zip"), "-i", "folder/README.md", "-o", "out")
        #expect(result.code == 2)
        #expect(result.err.contains("folder"), "\(result.err)")
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
    }
}

struct PasswordCommandTests {

    /// An archive with a password, written by the tool itself.
    private func encrypted(_ cli: CLI, _ name: String = "enc.7z", names: Bool = false) throws {
        try cli.write("in/secret.txt", "secret")
        var args = ["create", name, "in", "-p", "right"]
        if names { args.append("--encrypt-names") }
        #expect(try cli.run(args).code == 0)
    }

    @Test(arguments: ["enc.7z", "enc.zip"])
    func extractWithoutWithWrongWithRight(name: String) throws {
        let cli = try CLI()
        try encrypted(cli, name)

        let none = try cli.run("extract", name, "-o", "none")
        #expect(none.code == 2)
        #expect(none.err.contains("password needed"), "\(none.err)")

        let wrong = try cli.run("extract", name, "-o", "wrong", "-p", "wrong")
        #expect(wrong.code == 2)
        #expect(wrong.err.contains("Wrong password"), "\(wrong.err)")
        #expect(!cli.exists("wrong/enc/in/secret.txt") && !cli.exists("wrong/in/secret.txt"))

        #expect(try cli.run("extract", name, "-o", "right", "-p", "right").code == 0)
        #expect(cli.text("right/in/secret.txt") == "secret")

        #expect(try cli.run(["extract", name, "-o", "env"], env: ["MACPACKER_PASSWORD": "right"]).code == 0)
        #expect(cli.text("env/in/secret.txt") == "secret")
    }

    /// One archive's wrong password is not the next one's (PR #480 review: a
    /// plain zip after it was extracted, and reported "Wrong password").
    @Test func eachArchiveHasItsOwnPasswordTrouble() throws {
        let cli = try CLI()
        try encrypted(cli)
        let result = try cli.run(["extract", "enc.7z", CLI.smoke("zip"), "-o", "out"], env: ["MACPACKER_PASSWORD": "wrong"])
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
        let cli = try CLI()
        try encrypted(cli, name)
        try cli.write("new.txt", "new")
        let before = try Data(contentsOf: cli.url(name))

        let wrong = try cli.run("create", name, "new.txt", "-p", "wrong")
        #expect(wrong.code == 2)
        #expect(wrong.err.contains("Wrong password"), "\(wrong.err)")
        let none = try cli.run("create", name, "new.txt")
        #expect(none.code == 2)
        #expect(none.err.contains("password needed"), "\(none.err)")
        #expect(try Data(contentsOf: cli.url(name)) == before)

        #expect(try cli.run("create", name, "new.txt", "-p", "right").code == 0)
        #expect(try cli.run("extract", name, "--no-smart", "-o", "out", "-p", "right").code == 0)
        #expect(cli.text("out/new.txt") == "new" && cli.text("out/in/secret.txt") == "secret")
    }

    @Test func testListInfoAndDeleteSayWhatIsMissing() throws {
        let cli = try CLI()
        try encrypted(cli, names: true)
        for args in [["test", "enc.7z"], ["list", "enc.7z"], ["info", "enc.7z"], ["delete", "enc.7z", "in"], ["x", "enc.7z", "-i", "in"]] {
            let result = try cli.run(args)
            #expect(result.code == 2, "\(args)")
            #expect(result.err.contains("password needed") || result.out.contains("password needed"), "\(args): \(result.err)")
        }
        let wrong = try cli.run("test", "enc.7z", "-p", "wrong")
        #expect(wrong.code == 2 && wrong.err.contains("Wrong password"), "\(wrong.err)")
        #expect(try cli.run("test", "enc.7z", "-p", "right").out.contains("enc.7z: OK"))
        #expect(try cli.run("list", "enc.7z", "-p", "right").out.contains("in/secret.txt"))
    }

    /// 7z's `a -p backup.7z d1 d2` asks for the password: without a terminal
    /// that is an error, and nothing is written (PR #480 review: d1.zip).
    @Test func sevenZipsBarePNeedsATerminal() throws {
        let cli = try CLI()
        try cli.write("d1/a.txt", "a")
        try cli.write("d2/b.txt", "b")
        let result = try cli.run("a", "-p", "backup.7z", "d1", "d2")
        #expect(result.code == 2)
        #expect(result.err.contains("needs a terminal"))
        #expect(!cli.exists("backup.7z") && !cli.exists("d1.zip"))
    }

    @Test func aNewPasswordIsAskedTwice() throws {
        let cli = try CLI()
        try cli.write("in/secret.txt", "secret")
        let made = try cli.runWithTerminal(["a", "-p", "b.7z", "in"], answers: [
            ("Password for b.7z: ", "typed"), ("Repeat the password: ", "typed")])
        #expect(made.code == 0, "\(made.out)")
        #expect(try cli.run("test", "b.7z", "-p", "typed").code == 0)
        #expect(try cli.run("test", "b.7z").code == 2)

        let mismatch = try cli.runWithTerminal(["create", "--ask-password", "c.7z", "in"], answers: [
            ("Password for c.7z: ", "typed"), ("Repeat the password: ", "tpyed")])
        #expect(mismatch.code == 2)
        #expect(mismatch.out.contains("The passwords do not match"))
        #expect(!cli.exists("c.7z"))
    }

    @Test func aWrongPasswordIsAskedAgainAtATerminal() throws {
        let cli = try CLI()
        try encrypted(cli)
        let result = try cli.runWithTerminal(["extract", "enc.7z", "-o", "out", "-p", "wrong"], answers: [
            ("Wrong password. Password for enc.7z: ", "right")])
        #expect(result.code == 0, "\(result.out)")
        #expect(cli.text("out/in/secret.txt") == "secret")

        let cancelled = try cli.runWithTerminal(["extract", "enc.7z", "-o", "none"], answers: [
            ("Password for enc.7z: ", "")])
        #expect(cancelled.code == 255)
    }
}

struct TestCommandTests {

    @Test func intactArchives() throws {
        let cli = try CLI()
        let result = try cli.run("t", CLI.smoke("zip"), CLI.smoke("7z"), CLI.smoke("tar.gz"))
        #expect(result.code == 0)
        #expect(result.out.contains("smoke.zip: OK") && result.out.contains("smoke.7z: OK"))
        let report = try #require(try json(cli.run("test", "--json", CLI.smoke("zip")).out) as? [[String: Any]])
        #expect(report.first?["result"] as? String == "ok")
    }

    @Test func aDamagedArchiveIs2() throws {
        let cli = try CLI()
        var data = try Data(contentsOf: URL(fileURLWithPath: CLI.smoke("zip")))
        // in the middle of README.md's compressed bytes
        for offset in 120..<140 { data[offset] ^= 0xFF }
        try data.write(to: cli.url("damaged.zip"))
        let result = try cli.run("test", "--json", "damaged.zip")
        #expect(result.code == 2)
        #expect(result.out.contains("\"damaged\"") || result.out.contains("\"error\""), "\(result.out)")
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: CLI.smoke.deletingLastPathComponent().appending(path: "TestArchives/zip/unsupportedMethod.zip").path)))
    func entriesThatCannotBeCheckedAre1() throws {
        let archive = CLI.smoke.deletingLastPathComponent().appending(path: "TestArchives/zip/unsupportedMethod.zip").path
        let result = try CLI().run("test", archive)
        #expect(result.code == 1)
        #expect(result.out.contains("NOT FULLY CHECKED"))
    }
}

struct CreateCommandTests {

    private func prepared() throws -> CLI {
        let cli = try CLI()
        try cli.write("in/a.txt", String(repeating: "compressible ", count: 5000))
        try cli.write("in/sub/b.txt", "b")
        try cli.write("in/.DS_Store", "finder")
        return cli
    }

    @Test func theFormatFollowsTheNameOrTheOption() throws {
        let cli = try prepared()
        #expect(try cli.run("create", "a.zip", "in").out.contains("Created a.zip"))
        #expect(cli.magic("a.zip") == CLI.zipMagic)
        #expect(try cli.run("create", "b.7z", "in").code == 0)
        #expect(cli.magic("b.7z") == CLI.sevenZipMagic)
        #expect(try cli.run("create", "plain", "in").code == 0)
        #expect(cli.magic("plain.zip") == CLI.zipMagic)
        // PR #480 review: these wrote a zip named .zip
        for (index, name) in ["7Z", "7zip", "7ZIP"].enumerated() {
            #expect(try cli.run("create", "--format", name, "f\(index)", "in").code == 0)
            #expect(cli.magic("f\(index).7z") == CLI.sevenZipMagic, "\(name)")
        }
        #expect(try cli.run("a", "-t7z", "g", "in").code == 0)
        #expect(cli.magic("g.7z") == CLI.sevenZipMagic)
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
    ])
    func refusedOptions(args: [String]) throws {
        let cli = try prepared()
        let result = try cli.run(args)
        #expect(result.code == 7, "\(args): \(result.err)")
        let written = try FileManager.default.contentsOfDirectory(atPath: cli.work.path).filter { $0 != "in" }
        #expect(written.isEmpty, "\(args) wrote \(written)")
    }

    @Test func eachInputItsOwnArchive() throws {
        let cli = try prepared()
        try cli.write("c.txt", "c")
        let zips = try cli.run("create", "--each", "-o", "zips", "in", "c.txt")
        #expect(zips.code == 0)
        #expect(cli.magic("zips/in.zip") == CLI.zipMagic && cli.magic("zips/c.zip") == CLI.zipMagic)
        // PR #480 review: these were zips named .7z
        #expect(try cli.run("create", "--each", "--format", "7z", "-o", "7z", "in", "c.txt").code == 0)
        #expect(cli.magic("7z/in.7z") == CLI.sevenZipMagic && cli.magic("7z/c.7z") == CLI.sevenZipMagic)
        // next to each input, without -o; never over what is there
        #expect(try cli.run("create", "--each", "c.txt").code == 0)
        #expect(try cli.run("create", "--each", "c.txt").code == 0)
        #expect(cli.exists("c.zip") && cli.exists("c 2.zip"))
    }

    @Test func contentsLevelMethodAndMacData() throws {
        let cli = try prepared()
        #expect(try cli.run("create", "--contents", "c.zip", "in").code == 0)
        let contents = try paths(listed: cli.run("list", "--json", "c.zip").out)
        #expect(contents.contains("a.txt") && contents.contains("sub/b.txt") && !contents.contains("in"))

        #expect(try cli.run("create", "-l", "0", "store.zip", "in").code == 0)
        #expect(try cli.run("create", "-l", "9", "-m", "deflate", "small.zip", "in").code == 0)
        let size = { (name: String) in (try? FileManager.default.attributesOfItem(atPath: cli.url(name).path)[.size] as? Int) ?? 0 }
        #expect(size("store.zip") > size("small.zip") * 4)

        #expect(try cli.run("create", "--exclude-mac-data", "nomac.zip", "in").code == 0)
        #expect(try !paths(listed: cli.run("list", "--json", "nomac.zip").out).contains("in/.DS_Store"))
        #expect(try cli.run("create", "--for-windows", "win", "in").code == 0)
        #expect(cli.magic("win.zip") == CLI.zipMagic)
        #expect(try !paths(listed: cli.run("list", "--json", "win.zip").out).contains("in/.DS_Store"))
    }

    @Test func sevenZipsSettingsAndEncryption() throws {
        let cli = try prepared()
        for args in [
            ["a", "-mx=9", "-mm=LZMA2", "-md=1m", "-mfb=32", "-ms=on", "s.7z", "in"],
            ["create", "--no-solid", "-m", "bzip2", "n.7z", "in"],
            ["create", "-m", "ppmd", "p.7z", "in"],
            ["create", "-m", "copy", "c.7z", "in"],
            ["create", "--encryption", "zipcrypto", "-p", "pw", "zc.zip", "in"],
            ["create", "--encryption", "aes256", "-p", "pw", "aes.zip", "in"],
            ["create", "-p", "pw", "--encrypt-names", "names.7z", "in"],
        ] {
            #expect(try cli.run(args).code == 0, "\(args)")
            let archive = args[args.count - 2]
            let tested = try cli.run("test", archive, "-p", "pw")
            #expect(tested.code == 0, "\(args): \(tested.err)")
        }
        #expect(try cli.run("list", "names.7z").code == 2)
        #expect(try cli.run("list", "aes.zip").code == 0)
        #expect(try cli.run("test", "aes.zip").code == 2)
    }

    @Test func volumes() throws {
        let cli = try prepared()
        var random = Data(count: 300_000)
        for index in random.indices { random[index] = UInt8.random(in: 0...255) }
        try random.write(to: cli.url("in/random.bin"))
        #expect(try cli.run("create", "--volume-size", "100k", "v.7z", "in").code == 0)
        #expect(cli.exists("v.7z.001") && cli.exists("v.7z.002") && cli.exists("v.7z.003"))
        #expect(try cli.run("test", "v.7z.001").code == 0)
        #expect(try cli.run("a", "-v100k", "w.zip", "in").code == 0)
        #expect(try cli.run("test", "w.zip.001").code == 0)
    }

    /// Adding to an archive that exists goes by the options too (PR #480
    /// review: a password was dropped, and what was added was plain).
    @Test func addingToAnExistingArchive() throws {
        let cli = try prepared()
        try cli.write("more/c.txt", "c")
        #expect(try cli.run("create", "x.zip", "in/a.txt").code == 0)

        let added = try cli.run(["create", "x.zip", "more"], env: ["MACPACKER_PASSWORD": "pw"])
        #expect(added.code == 0)
        #expect(added.out.contains("added 1 item"))
        #expect(try cli.run("test", "x.zip").code == 2)
        #expect(try cli.run("test", "x.zip", "-p", "pw").code == 0)

        // what is encrypted in it is copied only with its password
        #expect(try cli.run("create", "--contents", "x.zip", "in/sub").code == 2)
        #expect(try cli.run("create", "--contents", "-p", "pw", "x.zip", "in/sub").code == 0)
        #expect(try paths(listed: cli.run("list", "--json", "x.zip").out).contains("b.txt"))

        #expect(try cli.run("create", "--format", "7z", "x.zip", "more").code == 7)
        #expect(try cli.run("create", "--volume-size", "10k", "x.zip", "more").code == 7)
        try FileManager.default.copyItem(atPath: CLI.smoke("tar.gz"), toPath: cli.url("t.tar.gz").path)
        #expect(try cli.run("create", "t.tar.gz", "more").code == 2)
    }

    /// A name without its extension is the archive with it, as in 7z a, and
    /// adds to it when it exists (Codex review of #499: a new backup.zip was
    /// written over the old one).
    @Test func aNameWithoutItsExtensionAddsToTheArchiveWithIt() throws {
        let cli = try prepared()
        try cli.write("new.txt", "new")
        #expect(try cli.run("create", "backup.zip", "in/a.txt").code == 0)
        #expect(try cli.run("a", "backup", "new.txt").code == 0)
        #expect(try paths(listed: cli.run("list", "--json", "backup.zip").out).sorted() == ["a.txt", "new.txt"])

        #expect(try cli.run("create", "b.7z", "in/a.txt").code == 0)
        #expect(try cli.run("a", "-t7z", "b", "new.txt").code == 0)
        #expect(try paths(listed: cli.run("list", "--json", "b.7z").out).sorted() == ["a.txt", "new.txt"])
        #expect(!cli.exists("backup") && !cli.exists("b"))
    }
}

struct DeleteInfoFormatsTests {

    @Test func delete() throws {
        let cli = try CLI()
        try FileManager.default.copyItem(atPath: CLI.smoke("zip"), toPath: cli.url("copy.zip").path)
        let removed = try cli.run("delete", "copy.zip", "hello world.txt")
        #expect(removed.code == 0)
        #expect(removed.out.contains("Removed 1 entry from copy.zip"))
        #expect(try paths(listed: cli.run("list", "--json", "copy.zip").out) == ["folder", "folder/README.md"])
        #expect(try cli.run("d", "copy.zip", "folder").code == 0)
        #expect(try cli.run("rm", "copy.zip", "nope").code == 2)
        try FileManager.default.copyItem(atPath: CLI.smoke("tar.gz"), toPath: cli.url("t.tar.gz").path)
        #expect(try cli.run("delete", "t.tar.gz", "hello world.txt").code == 2)
    }

    @Test func info() throws {
        let cli = try CLI()
        let one = try cli.run("info", CLI.smoke("zip"))
        #expect(one.out.contains("format:") && one.out.contains("files:        2"))
        let both = try #require(try json(cli.run("info", "--json", CLI.smoke("zip"), CLI.smoke("7z")).out) as? [[String: Any]])
        #expect(both.count == 2)
        try cli.write("broken.zip", "not an archive")
        let broken = try cli.run("info", "broken.zip", CLI.smoke("zip"))
        #expect(broken.code == 2)
        #expect(broken.out.contains("smoke.zip"))
    }

    @Test func formats() throws {
        let cli = try CLI()
        let table = try cli.run("i")
        #expect(table.code == 0 && table.out.contains("zip") && table.out.contains("7zip"))
        let all = try #require(try json(cli.run("formats", "--json").out) as? [[String: Any]])
        let writes = Dictionary(uniqueKeysWithValues: all.map { ($0["id"] as? String ?? "", $0["writes"] as? Bool ?? false) })
        #expect(writes["zip"] == true && writes["7zip"] == true)
        #expect(writes["rar"] == false && writes["tar"] == false)
    }
}

struct SkillCommandTests {

    @Test func showInstallUninstall() throws {
        let cli = try CLI()
        let skill = try cli.run("skill")
        #expect(skill.code == 0 && skill.out.contains("macpacker"))
        #expect(try cli.run("skill", "show").out == skill.out)
        // what tells MacPacker's skill from the user's own: without it, no
        // update of it would be allowed
        #expect(skill.out.contains(AgentSkill.marker))

        // found: the shared folder always, Claude Code by its folder
        try FileManager.default.createDirectory(at: cli.home.appending(path: ".claude"), withIntermediateDirectories: true)
        let installed = try cli.run("skill", "install")
        #expect(installed.code == 0, "\(installed.err)")
        let general = cli.home.appending(path: ".agents/skills/macpacker/SKILL.md")
        let claude = cli.home.appending(path: ".claude/skills/macpacker/SKILL.md")
        #expect(try String(contentsOf: general, encoding: .utf8) == skill.out)
        #expect(FileManager.default.fileExists(atPath: claude.path))

        #expect(try cli.run("skill", "install", "--path", "custom").code == 0)
        #expect(cli.exists("custom/macpacker/SKILL.md"))
        // Codex and Grok Build (formerly Cursor) read the shared folder: no
        // names of their own
        for unknown in ["codex", "cursor", "bogus"] {
            #expect(try cli.run("skill", "install", "--agent", unknown).code == 7, "\(unknown)")
        }

        #expect(try cli.run("skill", "uninstall").code == 0)
        #expect(!FileManager.default.fileExists(atPath: general.deletingLastPathComponent().path))
        #expect(!FileManager.default.fileExists(atPath: claude.deletingLastPathComponent().path))
        #expect(try cli.run("skill", "uninstall", "--path", "custom").code == 0)
        #expect(!cli.exists("custom/macpacker"))
    }

    /// A named agent gets the skill even where it is not found, and only it.
    @Test func aNamedAgentIsInstalledWhereItIsNotFound() throws {
        let cli = try CLI()
        #expect(!FileManager.default.fileExists(atPath: cli.home.appending(path: ".claude").path))
        let installed = try cli.run("skill", "install", "--agent", "claude")
        #expect(installed.code == 0, "\(installed.err)")
        #expect(FileManager.default.fileExists(atPath: cli.home.appending(path: ".claude/skills/macpacker/SKILL.md").path))
        #expect(!FileManager.default.fileExists(atPath: cli.home.appending(path: ".agents").path))
    }

    /// Most Macs match names without case: a project folder `MacPacker` in a
    /// skills folder is where `macpacker` would go (PR #480 review: uninstall
    /// removed all of it).
    @Test func aFolderOfTheSameNameStays() throws {
        let cli = try CLI()
        try cli.write("skills/MacPacker/notes.md", "mine")
        #expect(try cli.run("skill", "install", "--path", "skills").code == 2)
        #expect(try cli.run("skill", "uninstall", "--path", "skills").code == 0)
        try cli.write("skills/MacPacker/SKILL.md", "theirs")
        #expect(try cli.run("skill", "uninstall", "--path", "skills").code == 2)
        #expect(cli.text("skills/MacPacker/notes.md") == "mine")
        #expect(cli.text("skills/MacPacker/SKILL.md") == "theirs")
    }
}

/// --json for what writes: an object per archive, as test --json has them,
/// with the paths as they really are, a taken name's free one and each volume
/// of a split included (Codex review of #499: extract, create and delete had
/// no --json).
struct JSONResultTests {

    private func objects(_ result: CLI.Result) throws -> [[String: Any]] {
        try #require(try? json(result.out) as? [[String: Any]], "\(result.out)\(result.err)")
    }

    /// The paths the tool printed are those of `urls`: the tool's are
    /// /private/var, the tests' /var.
    private func same(_ paths: Any?, _ urls: [URL]) -> Bool {
        let printed = (paths as? [String]) ?? (paths as? String).map { [$0] }
        return printed?.map { URL(fileURLWithPath: $0).resolvingSymlinksInPath().path } == urls.map { $0.resolvingSymlinksInPath().path }
    }

    @Test func extract() throws {
        let cli = try CLI()
        let smoke = URL(fileURLWithPath: CLI.smoke("zip"))
        let first = try objects(cli.run("extract", CLI.smoke("zip"), "-o", "out", "--json"))
        #expect(first.count == 1 && first.first?["result"] as? String == "ok")
        #expect(same(first.first?["archive"], [smoke]))
        #expect(same(first.first?["extracted"], [cli.url("out/smoke")]))
        let second = try objects(cli.run("extract", CLI.smoke("zip"), "-o", "out", "--json"))
        #expect(same(second.first?["extracted"], [cli.url("out/smoke 2")]))
        let entry = try objects(cli.run("x", CLI.smoke("zip"), "folder/README.md", "-oone", "--json"))
        #expect(same(entry.first?["extracted"], [cli.url("one/folder/README.md")]))
    }

    @Test func extractFailing() throws {
        let cli = try CLI()
        try cli.write("a.txt", "a")
        #expect(try cli.run("create", "-p", "right", "enc.7z", "a.txt").code == 0)
        let result = try cli.run("extract", "--json", "-p", "wrong", "enc.7z", CLI.smoke("zip"), "-o", "out")
        #expect(result.code == 2)
        let all = try objects(result)
        #expect(all.map { $0["result"] as? String } == ["error", "ok"])
        #expect(all.first?["error"] as? String == "Wrong password")
        #expect(same(all.first?["archive"], [cli.url("enc.7z")]))
    }

    @Test func create() throws {
        let cli = try CLI()
        var data = Data(count: 300 << 10)
        data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        try data.write(to: cli.url("big.bin"))

        let split = try cli.run("create", "-t7z", "-l", "0", "--volume-size", "100k", "v.7z", "big.bin", "--json")
        #expect(split.code == 0, "\(split.err)")
        let object = try #require(try objects(split).first)
        #expect(object["result"] as? String == "ok")
        #expect(same(object["archive"], [cli.url("v.7z.001")]))
        let volumes = (object["volumes"] as? [String]) ?? []
        #expect(volumes.count > 1)
        #expect(same(volumes, (1...volumes.count).map { cli.url(String(format: "v.7z.%03d", $0)) }))
        // and the line names the first volume, not a v.7z that is not there
        let line = try cli.run("create", "-t7z", "-l", "0", "--volume-size", "100k", "w.7z", "big.bin")
        #expect(line.out.contains("Created w.7z.001"), "\(line.out)")

        #expect(try cli.run("create", "--each", "big.bin").code == 0)
        let each = try objects(cli.run("create", "--each", "big.bin", "--json"))
        #expect(same(each.first?["archive"], [cli.url("big 2.zip")]))
        #expect(each.first?["volumes"] == nil)
    }

    @Test func addAndDelete() throws {
        let cli = try CLI()
        try cli.write("a.txt", "a")
        try cli.write("b.txt", "b")
        #expect(try cli.run("create", "x.zip", "a.txt").code == 0)
        let added = try objects(cli.run("create", "x", "b.txt", "--json"))
        #expect(added.first?["result"] as? String == "ok")
        #expect(same(added.first?["archive"], [cli.url("x.zip")]))
        #expect(added.first?["added"] as? [String] == ["b.txt"])

        let removed = try objects(cli.run("delete", "x.zip", "a.txt", "--json"))
        #expect(removed.first?["result"] as? String == "ok")
        #expect(removed.first?["removed"] as? [String] == ["a.txt"])

        let missing = try cli.run("delete", "x.zip", "nope.txt", "--json")
        #expect(missing.code == 2)
        #expect(try objects(missing).first?["error"] as? String == "No entry nope.txt")

        #expect(try cli.run("create", "-p", "right", "enc.7z", "a.txt").code == 0)
        let wrong = try cli.run("create", "-p", "wrong", "enc.7z", "b.txt", "--json")
        #expect(wrong.code == 2)
        let failed = try objects(wrong)
        #expect(failed.first?["result"] as? String == "error")
        #expect(failed.first?["error"] as? String == "Wrong password")
    }
}

@Suite(.serialized)
struct InterruptTests {

    /// Inputs that take a few seconds to compress: Ctrl-C lands on the first.
    private func slowInputs(_ cli: CLI) throws {
        for name in ["a", "b", "c"] {
            var data = Data(count: 24 << 20)
            data.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
            try data.write(to: cli.url("\(name).bin"))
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

    private func waitFor(_ cli: CLI, _ path: String) async throws {
        try await waitUntil("\(path) appearing") { cli.exists(path) }
    }

    /// Runs `process` to its end, while `meanwhile` acts on it.
    private func run(_ process: Process, of cli: CLI, meanwhile: @escaping @Sendable () async throws -> Void) async throws -> CLI.Result {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<CLI.Result, Error>) in
            Task.detached {
                do {
                    let result = try cli.finish(process) { process in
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
    private func stderrSize(_ cli: CLI) -> Int {
        ((try? FileManager.default.contentsOfDirectory(at: cli.root, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .filter { $0.lastPathComponent.hasPrefix("err-") }
            .compactMap { try? $0.resourceValues(forKeys: [.fileSizeKey]).fileSize }.reduce(0, +)
    }

    /// Ctrl-C stops the archive being written and removes what it wrote, and
    /// the rest of the batch is not started (PR #480 review: it went on).
    @Test func ctrlCStopsTheBatch() async throws {
        let cli = try CLI()
        try slowInputs(cli)
        let process = cli.process(["create", "--each", "-t7z", "-l", "9", "-o", "out", "a.bin", "b.bin", "c.bin"])
        let result = try await run(process, of: cli) {
            try await self.waitFor(cli, "out/a.7z")
            process.interrupt()
        }
        #expect(result.code == 255)
        #expect(result.err.contains("cancelled"))
        #expect(!cli.exists("out/a.7z"), "half-written archive left behind")
        #expect(!cli.exists("out/b.7z") && !cli.exists("out/c.7z"))
    }

    /// Ctrl-C stops an add as it stops a new archive: the write is called
    /// off and cleans up after itself, and the archive stays as it was (Codex
    /// review of #499: with no job to stop, the tool quit at once and left
    /// its work copy behind). At a terminal, once the progress line shows.
    @Test func ctrlCStopsAnAdd() throws {
        let cli = try CLI()
        try slowInputs(cli)
        #expect(try cli.run("create", "-l", "0", "add.7z", "a.bin").code == 0)
        let before = try Data(contentsOf: cli.url("add.7z"))

        let result = try cli.runWithTerminal(["create", "-l", "9", "add.7z", "b.bin", "c.bin"], answers: [("Compressing add.7z", "\u{03}")])
        #expect(result.code == 255, "\(result.out)")
        #expect(result.out.contains("add.7z: cancelled"), "\(result.out)")
        #expect(try Data(contentsOf: cli.url("add.7z")) == before)
    }

    /// A second Ctrl-C stops the job as the first does, so what it wrote is
    /// still removed; only a third quits at once, as in 7-Zip (Codex review
    /// of #499: the second quit at once and left the archive).
    @Test func aSecondCtrlCStillCleansUp() async throws {
        let cli = try CLI()
        try slowInputs(cli)
        let process = cli.process(["create", "-t7z", "-l", "9", "all", "a.bin", "b.bin", "c.bin"])
        let result = try await run(process, of: cli) {
            try await self.waitFor(cli, "all.7z")
            let before = self.stderrSize(cli)
            process.interrupt()
            // the second only once the first is taken, not merged with it
            try await self.waitUntil("the first Ctrl-C being taken") { self.stderrSize(cli) > before }
            if process.isRunning { process.interrupt() }
        }
        #expect(result.code == 255)
        #expect(!cli.exists("all.7z"), "half-written archive left behind")
    }
}
