// swiftly's proxy on Windows: one small .exe that swiftly copies to bin\swift.exe, bin\swiftc.exe
// and so on, the way mise ships mise-shim.exe beside mise.exe.
//
// It knows nothing about toolchains. It starts the swiftly.exe in its own folder with its own path
// as argv[0], which puts swiftly in proxy mode for that tool, as a symbolic link does on Linux and
// macOS. Selection, Path and exit codes all stay in swiftly.
//
// Standard library and WinSDK only, so it stays small and starts fast.

import WinSDK

let stubVersion = 1

/// How swiftly recognizes a stub of any version in its bin directory, so an outdated one is
/// refreshed instead of being mistaken for someone else's program. It must stay in the binary
/// unchanged; it's printed below so the optimizer keeps it. Matches `proxyStubMarker` in SwiftlyCore.
let stubMarker = "swiftly-proxy-stub-7f3c1e9a"

func die(_ message: String) -> Never {
    var bytes = Array("swiftly-stub: \(message)\n".utf8)
    var written: DWORD = 0
    WriteFile(GetStdHandle(STD_ERROR_HANDLE), &bytes, DWORD(bytes.count), &written, nil)
    exit(1)
}

/// The path of this .exe, null-terminated. For a copy it's the copy's own path, which names the tool.
func ownPath() -> [WCHAR] {
    var buffer = [WCHAR](repeating: 0, count: Int(PATHCCH_MAX_CCH))
    let length = GetModuleFileNameW(nil, &buffer, DWORD(buffer.count))
    guard length > 0, Int(length) < buffer.count else {
        die("couldn't read its own path: error \(GetLastError())")
    }
    return buffer
}

/// Quotes one argument by the MSVC C runtime's rules: backslashes only escape when a quote follows.
/// Foundation's Process does this too, but the stub avoids Foundation to stay small.
func quote(_ argument: String) -> String {
    if !argument.isEmpty && !argument.contains(where: { " \t\n\u{0B}\"".contains($0) }) {
        return argument
    }
    var out = "\""
    var backslashes = 0
    for character in argument {
        if character == "\\" {
            backslashes += 1
        } else if character == "\"" {
            out += String(repeating: "\\", count: backslashes * 2 + 1) + "\""
            backslashes = 0
        } else {
            out += String(repeating: "\\", count: backslashes) + String(character)
            backslashes = 0
        }
    }
    return out + String(repeating: "\\", count: backslashes * 2) + "\""
}

/// Windows has no exec, so start swiftly as a child, wait for it and return its exit code.
func run(_ executable: [WCHAR], _ arguments: [String]) -> DWORD {
    // Ctrl+C reaches swiftly and the tool too. Don't end the stub before them: return TRUE and wait.
    // A handler, not SetConsoleCtrlHandler(nil, TRUE), which the child would inherit.
    SetConsoleCtrlHandler({ _ in true }, true)

    var commandLine = Array(arguments.map(quote).joined(separator: " ").utf16) + [0]
    var startup = STARTUPINFOW()
    startup.cb = DWORD(MemoryLayout<STARTUPINFOW>.size)
    var info = PROCESS_INFORMATION()
    guard CreateProcessW(executable, &commandLine, nil, nil, true, 0, nil, nil, &startup, &info) else {
        die("couldn't start \(String(decoding: executable.prefix { $0 != 0 }, as: UTF16.self)): error \(GetLastError())")
    }
    CloseHandle(info.hThread)

    WaitForSingleObject(info.hProcess, INFINITE)
    var code: DWORD = 1
    GetExitCodeProcess(info.hProcess, &code)
    CloseHandle(info.hProcess)
    return code
}

let path = ownPath()
let pathString = String(decoding: path.prefix { $0 != 0 }, as: UTF16.self)

// Run as itself (the template in swiftly's home), say what it is.
let fileName = String(decodingCString: PathFindFileNameW(path), as: UTF16.self)
if fileName.lowercased() == "swiftly-stub.exe" {
    print("swiftly-stub \(stubVersion) (\(stubMarker)): copies of this file run the swiftly.exe beside them for the tool they're named after")
    exit(0)
}

var swiftly = path
let capacity = swiftly.count
let swiftlyName = Array("swiftly.exe".utf16) + [0]
guard PathCchRemoveFileSpec(&swiftly, capacity) >= 0,
      PathCchAppendEx(&swiftly, capacity, swiftlyName, ULONG(PATHCCH_ALLOW_LONG_PATHS.rawValue)) >= 0
else {
    die("couldn't find the folder of \(pathString)")
}

guard GetFileAttributesW(swiftly) != INVALID_FILE_ATTRIBUTES else {
    die("swiftly.exe not found at \(String(decoding: swiftly.prefix { $0 != 0 }, as: UTF16.self))")
}

exit(Int32(bitPattern: run(swiftly, [pathString] + CommandLine.arguments.dropFirst())))
