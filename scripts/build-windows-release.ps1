<#
.SYNOPSIS
Builds a release swiftly.exe for Windows with the Swift runtime and Foundation
linked in statically, checks that it imports no Swift DLLs, and copies it to
a staging folder for the swiftly MSI.

.DESCRIPTION
Needs a Swift 6.4 or newer toolchain whose Windows SDK ships
usr\lib\swift_static (Windows.sdk does since 6.4.0). The resulting exe still
needs the Visual C++ 2015-2022 runtime (vcruntime140.dll and friends), which
the MSI has to make sure is present.

.PARAMETER Toolchain
The toolchain's usr\bin folder. Defaults to the first swift.exe on Path.

.PARAMETER ScratchPath
SwiftPM scratch directory for this build. Kept apart from .build so a
static release build doesn't fight a debug build over the same build DB.

.PARAMETER OutDir
Where the deployable files are copied.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File scripts\build-windows-release.ps1 `
    -Toolchain "$env:LOCALAPPDATA\Programs\Swift\Toolchains\6.4.0+Asserts\usr\bin"
#>
[CmdletBinding()]
param(
    [string]$Toolchain,
    [string]$ScratchPath = '.build\static',
    [string]$OutDir = '.build\windows-dist'
)

$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
Push-Location $repo
try {
    if ($Toolchain) {
        # The first swift on Path may be a proxy (swiftly's, or a probe that
        # enforces .swift-version), so put the chosen toolchain in front.
        $env:Path = "$Toolchain;$env:Path"
    }
    $swift = (Get-Command swift.exe).Source
    $bin = Split-Path -Parent $swift
    Write-Host "Using $swift"
    & $swift --version
    if ($LASTEXITCODE -ne 0) { throw 'swift --version failed' }

    # --static-swift-stdlib on its own only reaches the link step with the
    # default build system (Swift Build): the objects are still compiled
    # against the DLL runtime's modules, so the exe ends up importing
    # swiftCore.dll, Foundation.dll and the rest through their import
    # libraries (or fails on __imp__Block_copy). -Xswiftc -static-stdlib makes
    # every compile use the SDK's swift_static modules too (swift-driver adds
    # -use-static-resource-dir), so the Swift runtime, Foundation, dispatch,
    # BlocksRuntime and ICU all link in from usr\lib\swift_static.
    $buildArgs = @(
        'build', '-c', 'release',
        '--product', 'swiftly',
        '--static-swift-stdlib',
        '--scratch-path', $ScratchPath,
        '-Xswiftc', '-static-stdlib'
    )
    Write-Host "swift $($buildArgs -join ' ')"
    & $swift @buildArgs
    if ($LASTEXITCODE -ne 0) { throw "swift build failed ($LASTEXITCODE)" }

    $products = Join-Path $ScratchPath 'out\Products\Release-windows-x86_64'
    $exe = Join-Path $products 'swiftly.exe'
    if (-not (Test-Path $exe)) { throw "No exe at $exe" }

    # Refuse an exe that still needs a Swift runtime DLL.
    $readobj = Join-Path $bin 'llvm-readobj.exe'
    $imports = & $readobj --coff-imports $exe |
        Select-String -Pattern '^\s*Name:\s*(\S+\.dll)' |
        ForEach-Object { $_.Matches[0].Groups[1].Value } |
        Sort-Object -Unique
    Write-Host 'Imported DLLs:'
    $imports | ForEach-Object { Write-Host "  $_" }
    $swiftDlls = '^(swift.*|Foundation.*|_Foundation.*|FoundationEssentials|FoundationInternationalization|FoundationNetworking|FoundationXML|_FoundationICU|_FoundationCollections|dispatch|BlocksRuntime|libcurl|libxml2|zlib1|brotli.*)\.dll$'
    $bad = $imports | Where-Object { $_ -match $swiftDlls }
    if ($bad) { throw "swiftly.exe still imports Swift DLLs: $($bad -join ', ')" }

    # The link embeds DWARF (-debug:dwarf), about 14 MB. Ship a stripped copy
    # and keep the unstripped exe in the scratch dir for debugging.
    New-Item -ItemType Directory -Force $OutDir | Out-Null
    $out = Join-Path $OutDir 'swiftly.exe'
    & (Join-Path $bin 'llvm-strip.exe') --strip-debug -o $out $exe
    if ($LASTEXITCODE -ne 0) { throw "llvm-strip failed ($LASTEXITCODE)" }
    $out = Resolve-Path $out
    Write-Host "Deployable: $out ($([math]::Round((Get-Item $out).Length / 1MB, 1)) MB)"
} finally {
    Pop-Location
}
