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
        let command = try MacPackerCommand.parseAsRoot(arguments)
        code = await run(command)
    } catch {
        code = parserExit(error)
    }
    // this run's temporary folders (nested and compound archives unpack there)
    try? FileManager.default.removeItem(at: CacheCleaner.launchFolder)
    exit(code)
}

@MainActor
func run(_ command: ParsableCommand) async -> Int32 {
    var command = command
    do {
        if var asyncCommand = command as? AsyncParsableCommand {
            try await asyncCommand.run()
        } else {
            try command.run()
        }
        return ExitStatus.ok
    } catch let failure as CommandFailure {
        // empty when every item already said what went wrong
        if !failure.message.isEmpty { Console.error(failure.message) }
        return failure.code
    } catch where MacPackerCommand.exitCode(for: error) != .failure {
        // help, which runs as a command of its own, and usage errors
        return parserExit(error)
    } catch {
        // a file that could not be written, a folder that could not be made
        Console.error(error.localizedDescription)
        return ExitStatus.fatal
    }
}

/// Help, version and usage errors are ArgumentParser's to word.
func parserExit(_ error: Error) -> Int32 {
    let parserCode = MacPackerCommand.exitCode(for: error).rawValue
    let message = MacPackerCommand.fullMessage(for: error)
    if parserCode == ExitCode.success.rawValue {
        if !message.isEmpty { print(message) }
        return ExitStatus.ok
    }
    if !message.isEmpty { FileHandle.standardError.write(Data((message + "\n").utf8)) }
    // 7-Zip's code for a command-line error, so scripts written for 7z read it alike
    return parserCode == ExitCode.validationFailure.rawValue ? ExitStatus.usage : parserCode
}

RunLoop.main.run()
