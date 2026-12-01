import SwiftlyCore
import SystemPackage
import WinSDK

/// The user's persistent Path: the `Path` value under `HKEY_CURRENT_USER\Environment`, which
/// Windows adds after the machine's Path for every new process.
///
/// It's edited the way rustup edits it. The value is read without expanding `%VAR%` references and
/// written back as `REG_EXPAND_SZ`, so entries such as `%USERPROFILE%\bin` survive. A `Path` that
/// isn't a string is left alone. Not `setx`, which cuts values at 1024 characters, and not .NET's
/// `SetEnvironmentVariable`, which expands every entry and stores `REG_SZ`.
public struct UserPath: Sendable {
    /// The key under `HKEY_CURRENT_USER`.
    let subKey: String
    /// Whether to tell running programs, Explorer among them, that the environment changed.
    let broadcast: Bool

    public static let current = UserPath(subKey: "Environment", broadcast: true)

    /// Puts `directory` first on the user's Path, unless an entry already names it.
    /// Returns whether the Path changed. Terminals that are already open keep their old Path.
    public func prepend(_ directory: FilePath) throws -> Bool {
        guard let value = Self.prepending(directory, to: try self.read(), expand: Self.expand) else {
            return false
        }
        try self.write(value)
        if self.broadcast {
            Self.broadcastChange()
        }
        return true
    }

    /// `value` with `directory` as its first entry, or nil if one of its entries, after expanding
    /// `%VAR%` references, is the same path as `directory`.
    static func prepending(_ directory: FilePath, to value: String, expand: (String) -> String) -> String? {
        if value.split(separator: ";").contains(where: { FilePath(expand(String($0))) == directory }) {
            return nil
        }
        return value.isEmpty ? directory.string : directory.string + ";" + value
    }

    // MARK: - Registry

    private static let name = "Path"

    /// The raw value, without expanding `%VAR%` references, or "" if there's no Path value.
    func read() throws -> String {
        try self.withKey { key in
            var type: DWORD = 0
            var size: DWORD = 0
            var status = Self.name.withCString(encodedAs: UTF16.self) { RegQueryValueExW(key, $0, nil, &type, nil, &size) }
            if status == ERROR_FILE_NOT_FOUND {
                return ""
            }
            guard status == ERROR_SUCCESS else {
                throw Self.error("read", status)
            }
            guard type == REG_SZ || type == REG_EXPAND_SZ else {
                throw SwiftlyError(message: "Your user Path in the registry isn't a text value, so swiftly left it alone.")
            }
            var buffer = [WCHAR](repeating: 0, count: Int(size) / MemoryLayout<WCHAR>.size + 1)
            status = buffer.withUnsafeMutableBytes { bytes in
                Self.name.withCString(encodedAs: UTF16.self) {
                    RegQueryValueExW(key, $0, nil, &type, bytes.baseAddress?.assumingMemoryBound(to: BYTE.self), &size)
                }
            }
            guard status == ERROR_SUCCESS else {
                throw Self.error("read", status)
            }
            return String(decoding: buffer.prefix { $0 != 0 }, as: UTF16.self)
        }
    }

    /// Stores `value` as `REG_EXPAND_SZ`.
    func write(_ value: String) throws {
        try self.withKey { key in
            let data = Array(value.utf16) + [0]
            let status = data.withUnsafeBytes { bytes in
                Self.name.withCString(encodedAs: UTF16.self) {
                    RegSetValueExW(
                        key, $0, 0, DWORD(REG_EXPAND_SZ),
                        bytes.baseAddress?.assumingMemoryBound(to: BYTE.self), DWORD(bytes.count)
                    )
                }
            }
            guard status == ERROR_SUCCESS else {
                throw Self.error("update", status)
            }
        }
    }

    /// The registry type the Path is stored as, or nil if there's no Path value.
    func storedType() throws -> DWORD? {
        try self.withKey { key in
            var type: DWORD = 0
            let status = Self.name.withCString(encodedAs: UTF16.self) { RegQueryValueExW(key, $0, nil, &type, nil, nil) }
            return status == ERROR_SUCCESS ? type : nil
        }
    }

    private func withKey<R>(_ body: (HKEY) throws -> R) throws -> R {
        var key: HKEY?
        let status = self.subKey.withCString(encodedAs: UTF16.self) {
            RegCreateKeyExW(Self.currentUser, $0, 0, nil, 0, REGSAM(KEY_QUERY_VALUE | KEY_SET_VALUE), nil, &key, nil)
        }
        guard status == ERROR_SUCCESS, let key else {
            throw Self.error("open", status)
        }
        defer { RegCloseKey(key) }
        return try body(key)
    }

    /// `HKEY_CURRENT_USER`, a macro Swift doesn't import: `(HKEY)(ULONG_PTR)(LONG)0x80000001`.
    static var currentUser: HKEY? {
        HKEY(bitPattern: Int(Int32(bitPattern: 0x8000_0001)))
    }

    private static func error(_ action: String, _ status: LSTATUS) -> SwiftlyError {
        SwiftlyError(message: "Couldn't \(action) your user Path in the registry (error \(status)).")
    }

    private static func expand(_ entry: String) -> String {
        entry.withCString(encodedAs: UTF16.self) { source in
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
    }

    /// Tells running programs that the environment changed, so terminals started from Explorer
    /// afterwards get the new Path. Programs that don't answer within 5 seconds are skipped.
    private static func broadcastChange() {
        "Environment".withCString(encodedAs: UTF16.self) { environment in
            _ = SendMessageTimeoutW(
                HWND(bitPattern: 0xFFFF), // HWND_BROADCAST
                UINT(WM_SETTINGCHANGE), 0, LPARAM(Int(bitPattern: environment)),
                UINT(SMTO_ABORTIFHUNG), 5000, nil
            )
        }
    }
}
