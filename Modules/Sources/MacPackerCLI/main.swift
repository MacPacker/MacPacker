//
//  main.swift
//  macpacker — the MacPacker command-line tool
//
//  Core runs on the main actor and reports through Combine and the main queue,
//  as it does in the app. So the command runs in a main-actor task while the
//  main run loop spins, and the process exits from inside that task.
//

import ArgumentParser
import Core
import Foundation

let arguments = SevenZipSyntax.rewrite(Array(CommandLine.arguments.dropFirst()))

Task { @MainActor in
    let code: Int32
    do {
        var command = try MacPackerCommand.parseAsRoot(arguments)
        if var asyncCommand = command as? AsyncParsableCommand {
            try await asyncCommand.run()
        } else {
            try command.run()
        }
        code = ExitStatus.ok
    } catch let failure as CLIFailure {
        // empty when every item already said what went wrong
        if !failure.message.isEmpty { Terminal.error(failure.message) }
        code = failure.code
    } catch {
        // help, version and usage errors are ArgumentParser's to word
        let parserCode = MacPackerCommand.exitCode(for: error).rawValue
        let message = MacPackerCommand.fullMessage(for: error)
        if parserCode == ExitCode.success.rawValue {
            if !message.isEmpty { print(message) }
            code = ExitStatus.ok
        } else {
            if !message.isEmpty { FileHandle.standardError.write(Data((message + "\n").utf8)) }
            // 7-Zip's code for a command-line error, so scripts written for 7z read it alike
            code = parserCode == ExitCode.validationFailure.rawValue ? ExitStatus.usage : parserCode
        }
    }
    // this run's temporary folders (nested and compound archives unpack there)
    try? FileManager.default.removeItem(at: CacheCleaner.launchFolder)
    exit(code)
}

RunLoop.main.run()
