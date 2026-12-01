#if os(Windows)
import Foundation
@testable import Swiftly
@testable import SwiftlyCore
import SystemPackage
import Testing
@testable import WindowsPlatform
import WinSDK

@Suite struct UserPathTests {
    let bin = FilePath("C:\\Users\\me\\AppData\\Local\\swiftly\\bin")

    @Test func prependsWhenMissing() {
        #expect(UserPath.prepending(self.bin, to: "C:\\tools;%USERPROFILE%\\bin", expand: { $0 })
            == "\(self.bin);C:\\tools;%USERPROFILE%\\bin")
        #expect(UserPath.prepending(self.bin, to: "", expand: { $0 }) == self.bin.string)
    }

    @Test func leavesThePathAloneWhenAnEntryNamesTheDirectory() {
        // GIVEN: the directory already there, as is, with a trailing backslash, or through a variable
        let expand = { (entry: String) in entry.replacingOccurrences(of: "%LOCALAPPDATA%", with: "C:\\Users\\me\\AppData\\Local") }

        // THEN: nothing changes
        #expect(UserPath.prepending(self.bin, to: "C:\\tools;\(self.bin)", expand: expand) == nil)
        #expect(UserPath.prepending(self.bin, to: "\(self.bin)\\;C:\\tools", expand: expand) == nil)
        #expect(UserPath.prepending(self.bin, to: "%LOCALAPPDATA%\\swiftly\\bin;C:\\tools", expand: expand) == nil)
    }

    @Test func registryRoundTripKeepsVariablesAndTheExpandType() throws {
        // GIVEN: a Path in a scratch key, so the real user Path isn't touched
        let scratch = "Software\\swiftly-tests\\\(UUID().uuidString)"
        defer {
            _ = "Software\\swiftly-tests".withCString(encodedAs: UTF16.self) { RegDeleteTreeW(UserPath.currentUser, $0) }
        }
        let path = UserPath(subKey: scratch, broadcast: false)
        #expect(try path.read() == "")
        try path.write("%USERPROFILE%\\bin")

        // WHEN: swiftly's bin directory is put first, twice
        let first = try path.prepend(self.bin)
        let second = try path.prepend(self.bin)

        // THEN: it's added once, the variable stays unexpanded, and the value stays REG_EXPAND_SZ
        #expect(first)
        #expect(!second)
        #expect(try path.read() == "\(self.bin);%USERPROFILE%\\bin")
        #expect(try path.storedType() == DWORD(REG_EXPAND_SZ))
    }
}

@Suite struct WindowsEnvScriptTests {
    @Test(.testHome()) func envScriptsPutTheBinDirectoryFirstOnce() async throws {
        // GIVEN: a fresh account
        try? await fs.remove(atPath: Swiftly.currentPlatform.swiftlyConfigFile(SwiftlyTests.ctx))

        // WHEN: swiftly init writes the environment scripts
        try await SwiftlyTests.runCommand(Init.self, ["init", "--assume-yes", "--skip-install"])

        let home = Swiftly.currentPlatform.swiftlyHomeDir(SwiftlyTests.ctx)
        let bin = Swiftly.currentPlatform.swiftlyBinDir(SwiftlyTests.ctx).string
        let start = "C:\\Windows\\system32;\(bin);C:\\Windows"

        // THEN: running each one in its shell leaves the bin directory first and nowhere else
        let fromPowerShell = try self.path(after: "WindowsPowerShell\\v1.0\\powershell.exe", [
            "-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass",
            "-Command", ". '\(home / "env.ps1")'; $env:Path",
        ], path: start)
        #expect(fromPowerShell == "\(bin);C:\\Windows\\system32;C:\\Windows")

        let fromCmd = try self.path(after: "cmd.exe", [
            "/d", "/v:on", "/c", "call", "\(home / "env.bat")", "&&", "echo", "!Path!",
        ], path: start)
        #expect(fromCmd == "\(bin);C:\\Windows\\system32;C:\\Windows")

        // AND: both set the SWIFTLY_* variables
        for script in ["env.ps1", "env.bat"] {
            let contents = try String(contentsOf: home / script, encoding: .utf8)
            #expect(contents.contains("SWIFTLY_HOME_DIR"))
            #expect(contents.contains("SWIFTLY_TOOLCHAINS_DIR"))
            #expect(contents.contains(home.string))
        }
    }

    /// Runs `executable` with `Path` set to `path` and returns the last line it prints.
    private func path(after executable: String, _ arguments: [String], path: String) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "C:\\Windows\\System32\\\(executable)")
        process.arguments = arguments
        var environment = ProcessInfo.processInfo.environment.filter { $0.key.lowercased() != "path" }
        environment["Path"] = path
        process.environment = environment
        let output = Pipe()
        process.standardOutput = output
        try process.run()
        process.waitUntilExit()
        let text = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return text.split(whereSeparator: \.isNewline).last.map(String.init) ?? ""
    }
}
#endif
