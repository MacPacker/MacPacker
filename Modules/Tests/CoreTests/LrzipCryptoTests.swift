//
//  LrzipCryptoTests.swift
//  Modules
//
//  lrzip's MD5, AES and SHA-512 come from Apple's CommonCrypto, not from the
//  copies lrzip carries (CLrzip/commoncrypto.c). Neither program holds their
//  code; the MD5 lrzip keeps is the one CryptoKit finds, and a wrong one stops
//  it; the files lrzip 0.651 and 0.7.3 locked open with their password; and
//  what each program locks opens again, in lrzip 0.7's format and in 0.6's.
//

import CryptoKit
import Foundation
import Testing
import Swift7zip
@testable import Core

extension AllCoreTests {
    @Suite struct LrzipCryptoTests {

        /// `path` in the test archives.
        private func fixture(_ path: String) -> URL {
            let parts = path.split(separator: "/", maxSplits: 1)
            return Bundle.module.url(forResource: String(parts[0]), withExtension: nil, subdirectory: "TestArchives")!
                .appendingPathComponent(String(parts[1]))
        }

        /// Neither program holds lrzip's copies of GNU's MD5 or PolarSSL's AES
        /// and SHA-512, which define these, and both call CommonCrypto.
        @Test(arguments: [CompressionOptions.LrzipVersion.v07, .v06])
        func neitherProgramHoldsLrzipsOwnCrypto(_ version: CompressionOptions.LrzipVersion) throws {
            _ = builtLrzip
            let program = try #require(version == .v07 ? builtLrzip : builtLrzip06)
            let lines = try run("/usr/bin/nm", [program.path]).split(separator: "\n").map { $0.split(separator: " ") }
            let defined = Set(lines.filter { $0.count == 3 }.map { String($0[2]) })
            let called = Set(lines.filter { $0.count == 2 && $0[0] == "U" }.map { String($0[1]) })
            for copied in ["_md5_process_block", "_fillbuf", "_sha4_process", "_sha4_padding", "_aes_gen_tables", "_FSb"] {
                #expect(!defined.contains(copied), "lrzip \(version.rawValue) holds \(copied)")
            }
            for function in ["_CC_MD5_Init", "_CC_SHA512_Init", "_CCCrypt", "_CCCryptorCreate"] {
                #expect(called.contains(function), "lrzip \(version.rawValue) doesn't call \(function)")
            }
        }

        /// The MD5 lrzip keeps of what it compressed is the one CryptoKit finds
        /// in what it decompresses, and a wrong one stops it.
        @Test(.enabled(if: testArchivesAvailable))
        func theChecksumLrzipKeepsIsMD5() throws {
            _ = builtLrzip
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let archive = dir.appendingPathComponent("defaultArchive.tar.lrz")
            try FileManager.default.copyItem(at: fixture("defaultArchives/defaultArchive.tar.lrz"), to: archive)
            let out = dir.appendingPathComponent("out.tar")

            let said = try lrzip(["-f", "-d", "-H", "-o", out.path, archive.path])
            let md5 = Insecure.MD5.hash(data: try Data(contentsOf: out)).map { String(format: "%02x", $0) }.joined()
            #expect(said.contains("MD5: \(md5)"), "\(said)")

            // the MD5 is the file's last 16 bytes
            var bytes = try Data(contentsOf: archive)
            bytes[bytes.count - 1] ^= 0xFF
            try bytes.write(to: archive)
            #expect(try lrzip(["-f", "-d", "-o", out.path, archive.path], fails: true).contains("MD5 CHECK FAILED"))
        }

        /// The default tar, locked with the password `password` by lrzip
        /// itself, opens to that tar, and not with another password: by lrzip
        /// 0.651, in 0.6's format (AES-128-CBC), and by 0.7.3, in 0.7's
        /// (AES-256-GCM, its key from PBKDF2 with HMAC-SHA512). A key or a hash
        /// that is wrong the same way when locking and unlocking shows only here.
        @Test(.enabled(if: testArchivesAvailable), arguments: ["lrzip/password.tar.lrz", "lrzip/password_v07.tar.lrz"])
        func whatLrzipLockedOpensWithItsPassword(_ path: String) throws {
            _ = builtLrzip
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let locked = fixture(path)
            let out = dir.appendingPathComponent("out.tar")

            try lrzip(["-q", "-f", "-c", "-d", "--encrypt=password", "-o", out.path, locked.path])
            #expect(try Data(contentsOf: out) == Data(contentsOf: fixture("defaultArchives/defaultArchive.tar")))
            try lrzip(["-q", "-f", "-d", "--encrypt=wrong", "-o", out.path, locked.path], fails: true)
        }

        /// What each program locks opens again with its password and not with
        /// another: lrzip 0.7's format (AES-GCM, header byte 22 is 3), and 0.6's
        /// (AES-CBC, 1), which 0.660 writes and 0.7.3 with --legacy-encrypt.
        /// The file is no whole number of AES blocks, as lrzip's ciphertext
        /// stealing handles it, and `-c` checks the MD5 of what is written.
        @Test(arguments: [
            (CompressionOptions.LrzipVersion.v07, [String](), UInt8(3)),
            (.v07, ["--legacy-encrypt"], 1),
            (.v06, [], 1),
        ])
        func whatAProgramLocksOpensWithItsPassword(
            _ version: CompressionOptions.LrzipVersion, _ format: [String], _ flag: UInt8
        ) throws {
            _ = builtLrzip
            let dir = try makeTempDir()
            defer { try? FileManager.default.removeItem(at: dir) }
            let original = dir.appendingPathComponent("noise.bin")
            try Data((0..<100_003).map { UInt8(truncatingIfNeeded: ($0 &* 2_654_435_761) >> 13) }).write(to: original)
            let locked = dir.appendingPathComponent("noise.bin.lrz")
            let out = dir.appendingPathComponent("out.bin")

            try lrzip(["-q", "-f", "--encrypt=password"] + format + ["-o", locked.path, original.path], version: version)
            #expect(try Data(contentsOf: locked)[22] == flag)
            try lrzip(["-q", "-f", "-c", "-d", "--encrypt=password", "-o", out.path, locked.path])
            #expect(try Data(contentsOf: out) == Data(contentsOf: original))
            try lrzip(["-q", "-f", "-d", "--encrypt=wrong", "-o", out.path, locked.path], fails: true)
        }
    }
}
