#if os(Windows)
import SwiftlyCore
import SystemPackage
import WinSDK

/// The user's Path: the `Path` value under `HKEY_CURRENT_USER\Environment`, which Windows adds after
/// the machine's Path for every new process.
///
/// It's edited the way rustup edits it: read without expanding `%VAR%` references and written back as
/// `REG_EXPAND_SZ`, so entries such as `%USERPROFILE%\bin` stay as they are. Not `setx`, which cuts
/// values at 1024 characters, and not .NET's `SetEnvironmentVariable`, which expands every entry.
public struct UserPath: Sendable {
    /// The key under `HKEY_CURRENT_USER` that holds the `Path` value.
    let subKey: String

    public static let current = UserPath(subKey: "Environment")

    /// Puts `directory` first on the user's Path, unless an entry already names it, and returns
    /// whether the Path changed. Terminals that are already open keep their old Path.
    public func prepend(_ directory: FilePath) throws -> Bool {
        let value = try self.read()
        let entries = value.split(separator: ";").map { Self.expand(String($0)) }
        if entries.contains(where: { Self.isSameDirectory($0, directory) }) {
            return false
        }
        try self.write(value.isEmpty ? directory.string : directory.string + ";" + value)
        Self.broadcastChange()
        return true
    }

    /// The value as stored, with `%VAR%` references unexpanded, or "" if there's no Path value.
    func read() throws -> String {
        let flags = DWORD(RRF_RT_REG_SZ | RRF_RT_REG_EXPAND_SZ | RRF_NOEXPAND)
        var size: DWORD = 0
        var status = RegGetValueW(Self.currentUser, Self.wide(self.subKey), Self.valueName, flags, nil, nil, &size)
        var buffer: [WCHAR] = []
        while status == ERROR_SUCCESS || status == ERROR_MORE_DATA {
            buffer = [WCHAR](repeating: 0, count: Int(size) / MemoryLayout<WCHAR>.size + 1)
            size = DWORD(buffer.count * MemoryLayout<WCHAR>.size)
            status = RegGetValueW(Self.currentUser, Self.wide(self.subKey), Self.valueName, flags, nil, &buffer, &size)
            if status == ERROR_SUCCESS {
                return String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
            }
        }
        if status == ERROR_FILE_NOT_FOUND {
            return ""
        }
        if status == ERROR_UNSUPPORTED_TYPE {
            throw SwiftlyError(message: "Your user Path in the registry isn't a text value, so swiftly left it alone.")
        }
        throw Self.error("read", status)
    }

    /// Stores `value` as `REG_EXPAND_SZ`, creating the key if it's missing.
    func write(_ value: String) throws {
        let data = Self.wide(value)
        let status = RegSetKeyValueW(
            Self.currentUser, Self.wide(self.subKey), Self.valueName, DWORD(REG_EXPAND_SZ),
            data, DWORD(data.count * MemoryLayout<WCHAR>.size)
        )
        guard status == ERROR_SUCCESS else {
            throw Self.error("update", status)
        }
    }

    /// Whether two Path entries name the same directory: FilePath drops a trailing backslash and treats
    /// both slashes alike, and file names on Windows compare without regard to case.
    static func isSameDirectory(_ entry: String, _ directory: FilePath) -> Bool {
        CompareStringOrdinal(
            Self.wide(FilePath(entry).string), -1, Self.wide(directory.string), -1, true
        ) == CSTR_EQUAL
    }

    /// Tells running programs, Explorer among them, that the environment changed, so programs started
    /// from Explorer afterwards get the new Path.
    static func broadcastChange() {
        let area = Self.wide("Environment")
        area.withUnsafeBufferPointer { area in
            _ = SendMessageTimeoutW(
                HWND(bitPattern: 0xFFFF), UINT(WM_SETTINGCHANGE), 0, LPARAM(Int(bitPattern: area.baseAddress)),
                UINT(SMTO_ABORTIFHUNG), 5000, nil
            )
        }
    }

    private static func expand(_ entry: String) -> String {
        let source = Self.wide(entry)
        let size = ExpandEnvironmentStringsW(source, nil, 0)
        guard size > 0 else {
            return entry
        }
        var buffer = [WCHAR](repeating: 0, count: Int(size))
        guard ExpandEnvironmentStringsW(source, &buffer, size) > 0 else {
            return entry
        }
        return String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
    }

    private static let valueName = Self.wide("Path")

    private static func wide(_ string: String) -> [WCHAR] {
        Array(string.utf16) + [0]
    }

    /// `HKEY_CURRENT_USER`, a macro Swift doesn't import: `(HKEY)(ULONG_PTR)(LONG)0x80000001`.
    private static var currentUser: HKEY? {
        HKEY(bitPattern: Int(Int32(bitPattern: 0x8000_0001)))
    }

    private static func error(_ action: String, _ status: LSTATUS) -> SwiftlyError {
        SwiftlyError(message: "Couldn't \(action) your user Path in the registry (error \(status)).")
    }
}
#endif
