#if os(Windows)
import SystemPackage
import Testing
@testable import WindowsPlatform

@Suite struct MsiEnumerationTests {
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
}
#endif
