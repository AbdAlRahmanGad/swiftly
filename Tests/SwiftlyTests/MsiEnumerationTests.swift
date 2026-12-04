#if os(Windows)
import Foundation
import SwiftlyCore
import SystemPackage
import Testing
@testable import WindowsPlatform

@Suite struct MsiEnumerationTests {
    private func makeInstalledSwift(
        toolchainName: String = "6.4.1+Asserts"
    ) throws -> (installed: InstalledSwift, root: FilePath, files: [FilePath]) {
        let root = FilePath(
            FileManager.default.temporaryDirectory
                .appendingPathComponent("swiftly-msi-\(UUID())").path
        )
        let toolchain = root / "Toolchains" / toolchainName
        let runtime = root / "Runtimes" / "6.4.1" / "usr" / "bin"
        let sdk = root / "Platforms" / "6.4.1" / "Windows.sdk"
        let files = [
            toolchain / "usr" / "bin" / "swift.exe",
            runtime / "swiftCore.dll",
            sdk / "SDKSettings.json",
        ]
        for file in files {
            try FileManager.default.createDirectory(
                atPath: file.removingLastComponent().string,
                withIntermediateDirectories: true
            )
            FileManager.default.createFile(atPath: file.string, contents: Data())
        }
        return (
            InstalledSwift(version: "6.4.1", toolchains: [toolchain], sdks: [sdk], runtimes: [runtime]),
            root,
            files
        )
    }

    @Test("Groups MSI products by Swift version")
    func groupsMsiProductsByVersion() throws {
        let oldRuntime = #"C:\Program Files\Swift\Runtimes\6.3.3\usr\bin\swiftCore.dll"#
        let toolchain = #"C:\Program Files\Swift\Toolchains\6.4.1+Asserts"#
        let otherToolchain = #"C:\Program Files\Swift\Toolchains\6.4.1"#
        let compiler = #"\#(toolchain)\usr\bin\swift.exe"#
        let otherCompiler = #"\#(otherToolchain)\usr\bin\swift.exe"#
        let compilerLibrary = #"\#(toolchain)\usr\lib\swiftCore.lib"#
        let sdk = #"C:\Program Files\Swift\Platforms\6.4.1\Windows.sdk"#
        let sdkSettings = #"\#(sdk)\SDKSettings.json"#
        let runtimeBin = #"C:\Program Files\Swift\Runtimes\6.4.1\usr\bin"#
        let runtime = #"\#(runtimeBin)\swiftCore.dll"#
        let readme = #"\#(toolchain)\README.txt"#
        let products = [
            (productCode: "{TOOLS}", version: "6.4.1"),
            (productCode: "{COMPILER}", version: "6.4.1"),
            (productCode: "{SDK}", version: "6.4.1"),
            (productCode: "{RUNTIME}", version: "6.4.1"),
            (productCode: "{OTHER}", version: "6.4.1"),
            (productCode: "{OLD-RUNTIME}", version: "6.3.3"),
        ]
        let paths = [
            "{COMPILER}": [compilerLibrary, compiler, otherCompiler],
            "{SDK}": [sdkSettings],
            "{RUNTIME}": [runtime],
            "{OTHER}": [readme],
            "{OLD-RUNTIME}": [oldRuntime],
        ]

        let result = MsiEnumeration.makeInstalledSwiftProducts(products, paths: paths)

        #expect(result.map(\.version) == ["6.3.3", "6.4.1"])

        let old = try #require(result.first)
        #expect(old.productPaths == ["{OLD-RUNTIME}": [FilePath(oldRuntime)]])
        #expect(old.runtimes == [FilePath(oldRuntime).removingLastComponent()])

        let current = try #require(result.last)
        #expect(current.productPaths.count == products.count - 1)
        #expect(current.productPaths["{TOOLS}"] == [])
        #expect(
            current.productPaths["{COMPILER}"]
                == [FilePath(compiler), FilePath(compilerLibrary), FilePath(otherCompiler)]
        )
        #expect(current.productPaths["{SDK}"] == [FilePath(sdkSettings)])
        #expect(current.productPaths["{RUNTIME}"] == [FilePath(runtime)])
        #expect(current.productPaths["{OTHER}"] == [FilePath(readme)])
        #expect(current.toolchains == [FilePath(otherToolchain), FilePath(toolchain)])
        #expect(current.sdks == [FilePath(sdk)])
        #expect(current.runtimes == [FilePath(runtimeBin)])
    }

    @Test("Finds partial toolchains without exposing unrelated products")
    func findsPartialToolchainsForUninstall() throws {
        let compiler = #"C:\Program Files\Swift\Toolchains\6.4.1+Asserts\usr\bin\swift.exe"#
        let sameVersionReadme = #"C:\Program Files\Swift\Tools\6.4.1\README.txt"#
        let unrelatedReadme = #"C:\Program Files\Swift\Tools\7.0.0\README.txt"#
        let installed = MsiEnumeration.makeInstalledSwiftProducts(
            [
                (productCode: "{COMPILER}", version: "6.4.1"),
                (productCode: "{SAME-VERSION-OTHER}", version: "6.4.1"),
                (productCode: "{UNRELATED}", version: "7.0.0"),
            ],
            paths: [
                "{COMPILER}": [compiler],
                "{SAME-VERSION-OTHER}": [sameVersionReadme],
                "{UNRELATED}": [unrelatedReadme],
            ]
        )

        let partial = try #require(installed.first(where: { $0.version == "6.4.1" }))
        #expect(partial.completeToolchainRoot() == nil)
        #expect(partial.removableProductCodes() == ["{COMPILER}"])

        let unrelated = try #require(installed.first(where: { $0.version == "7.0.0" }))
        #expect(unrelated.removableProductCodes().isEmpty)
        #expect(
            Windows.removableToolchainVersions(from: installed)
                == [try ToolchainVersion(parsing: "6.4.1")]
        )
        #expect(
            Windows.incompleteToolchainVersions(from: installed)
                == [try ToolchainVersion(parsing: "6.4.1")]
        )
    }

    @Test("Classifies Swift component key files")
    func classifiesKeyFiles() {
        let toolchain = #"C:\Program Files\Swift\Toolchains\6.4.1+Asserts"#
        let sdk = #"C:\Program Files\Swift\Platforms\6.4.1\Windows.sdk"#
        let runtimeBin = #"C:\Program Files\Swift\Runtimes\6.4.1\usr\bin"#

        #expect(
            MsiEnumeration.piece(forKeyFile: #"\#(toolchain)\usr\bin\swift.exe"#)
                == .toolchain(FilePath(toolchain))
        )
        #expect(
            MsiEnumeration.piece(forKeyFile: #"\#(sdk)\SDKSettings.json"#)
                == .sdk(FilePath(sdk))
        )
        #expect(
            MsiEnumeration.piece(forKeyFile: #"\#(runtimeBin)\swiftCore.dll"#)
                == .runtime(FilePath(runtimeBin))
        )
        #expect(MsiEnumeration.piece(forKeyFile: #"\#(toolchain)\README.txt"#) == nil)
    }

    @Test("Validates the official layout and required files")
    func validatesCompleteToolchain() throws {
        let complete = try self.makeInstalledSwift()
        defer { try? FileManager.default.removeItem(atPath: complete.root.string) }

        #expect(complete.installed.completeToolchainRoot() == complete.installed.toolchains.first)

        for file in complete.files {
            try FileManager.default.removeItem(atPath: file.string)
            #expect(complete.installed.completeToolchainRoot() == nil)
            FileManager.default.createFile(atPath: file.string, contents: Data())
        }

        let wrongLayout = try self.makeInstalledSwift(toolchainName: "6.4.1+NoAsserts")
        defer { try? FileManager.default.removeItem(atPath: wrongLayout.root.string) }
        #expect(wrongLayout.installed.completeToolchainRoot() == wrongLayout.installed.toolchains.first)
    }
}
#endif
