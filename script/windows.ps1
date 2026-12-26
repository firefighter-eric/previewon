[CmdletBinding()]
param(
    [ValidateSet('x64','arm64')][string]$Arch = 'x64',
    [switch]$Installer,
    [switch]$NoRestore,
    [switch]$Run,
    [switch]$SelfTest
)
$ErrorActionPreference = 'Stop'
function Assert-PreviewOnArchitecture([string]$Path, [string]$Cpu) {
    $stream = [IO.File]::OpenRead($Path)
    $reader = [IO.BinaryReader]::new($stream)
    try {
        $stream.Position = 0x3c
        $stream.Position = $reader.ReadInt32()
        $expected = if ($Cpu -eq 'arm64') { 0xaa64 } else { 0x8664 }
        if ($reader.ReadUInt32() -ne 0x4550 -or $reader.ReadUInt16() -ne $expected) {
            throw "Unexpected architecture for $Path. Expected $Cpu."
        }
    }
    finally { $reader.Dispose() }
}
$root = Split-Path $PSScriptRoot -Parent
$originalFlags = $env:RUSTFLAGS
Push-Location $root
try {
    $rid = "win-$Arch"
    $target = if ($Arch -eq 'x64') { 'x86_64-pc-windows-msvc' } else { 'aarch64-pc-windows-msvc' }
    $cache = Join-Path $root '.cache/windows'
    $out = Join-Path $cache $rid
    $dist = Join-Path $root 'dist'
    $file = "PreviewOn-Windows-$Arch"
    $exe = Join-Path $dist "$file.exe"
    New-Item -ItemType Directory -Force -Path $dist,$out | Out-Null
    $env:DOTNET_CLI_TELEMETRY_OPTOUT = '1'
    $env:DOTNET_GENERATE_ASPNET_CERTIFICATE = 'false'
    $env:DOTNET_NOLOGO = '1'
    $env:DOTNET_CLI_UI_LANGUAGE = 'en'
    $env:RUSTFLAGS = "$env:RUSTFLAGS -C target-feature=+crt-static"
    $targetDir = if ($env:CARGO_TARGET_DIR) { [IO.Path]::GetFullPath($env:CARGO_TARGET_DIR) } else { Join-Path $root 'target' }
    $kernel = "$targetDir/$target/release/previewon_ffi.dll"
    cargo build --release --locked --offline -p previewon-ffi --target $target
    if ($LASTEXITCODE) { throw "Rust build failed for $target" }
    Assert-PreviewOnArchitecture $kernel $Arch
    if (!$NoRestore) {
        dotnet restore apps/windows/PreviewOn.sln --locked-mode -m:1 -p:Platform=x64
        if ($LASTEXITCODE) { throw 'NuGet restore failed' }
    }
    $assets = Get-Content apps/windows/PreviewOn/obj/project.assets.json -Raw | ConvertFrom-Json
    $packages = $assets.project.restore.packagesPath
    & "$PSScriptRoot/windows-notices.ps1" -Cache $cache -Packages $packages -Rid $rid
    $options = @('-c', 'Release', '--no-restore', '-r', $rid, '-m:1', '-p:UseSharedCompilation=false',
        "-p:KernelPath=$kernel", "-p:Notices=$cache/notices-$rid.zip", "-p:BaseOutputPath=$cache/build/$Arch/")
    $native = $env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -and $Arch -eq 'arm64' -or $Arch -eq 'x64' -and $env:PROCESSOR_ARCHITECTURE -eq 'AMD64'
    if ($native) {
        cargo test --locked --offline --workspace
        if ($LASTEXITCODE) { throw 'Rust tests failed' }
        # Keep the framework-dependent test host away from app-local hostfxr.dll.
        dotnet build apps/windows/PreviewOn.Tests -c Release --no-restore -r $rid -m:1 -p:UseSharedCompilation=false "-p:KernelPath=$kernel" "-p:BaseOutputPath=$cache/checks/$Arch/"
        if ($LASTEXITCODE) { throw 'Test build failed' }
        $test = Get-ChildItem "$cache/checks/$Arch/Release" -Recurse -Filter PreviewOn.Tests.dll |
            Where-Object { $_.Directory.Name -eq $rid } | Select-Object -First 1
        if (!$test) { throw 'Cannot find test executable' }
        dotnet $test.FullName
        if ($LASTEXITCODE) { throw 'Windows integration tests failed' }
    }
    dotnet publish apps/windows/PreviewOn @options -o $out
    if ($LASTEXITCODE) { throw 'Windows publish failed' }
    Assert-PreviewOnArchitecture "$out/PreviewOn.exe" $Arch
    $build = "$cache/build/$Arch/Release/net10.0-windows10.0.26100.0/$rid"
    foreach ($name in 'previewon_ffi.dll','pdfium.dll','Microsoft.ui.xaml.dll') {
        Assert-PreviewOnArchitecture "$build/$name" $Arch
    }
    if (!(Test-Path -LiteralPath "$build/resources.pri")) { throw 'Missing WinUI resources.pri' }
    Copy-Item -LiteralPath "$out/PreviewOn.exe" -Destination $exe -Force
    if ($SelfTest -and $native) {
        $app = Start-Process -FilePath $exe -ArgumentList '--self-test' -WorkingDirectory $dist -WindowStyle Hidden -PassThru
        if (!$app.WaitForExit(60000)) { throw 'EXE smoke test timed out' }
        if ($app.ExitCode -ne 0) { throw "EXE smoke test failed at stage $($app.ExitCode)" }
        Write-Host 'Bundled EXE smoke test passed.'
    }
    $outputs = @($exe)
    if ($Installer) {
        $setup = Join-Path $dist "$file-Setup.exe"
        makensis.exe /V2 /INPUTCHARSET UTF8 "/DARCH=$Arch" "/DSOURCE=$exe" "/DOUTPUT=$setup" "$root/apps/windows/installer/PreviewOn.nsi"
        if ($LASTEXITCODE) { throw 'NSIS packaging failed' }
        $outputs += $setup
    }
    $outputs | ForEach-Object {
        $checksum = (Get-FileHash -LiteralPath $_).Hash.ToLowerInvariant()
        "$checksum  $(Split-Path $_ -Leaf)"
    } | Set-Content -Encoding ascii -LiteralPath "$dist/$file.sha256"
    Get-Item -LiteralPath $outputs | Select-Object FullName, Length
    if ($Run -and $native) { Start-Process -FilePath $exe }
}
finally {
    $env:RUSTFLAGS = $originalFlags
    Pop-Location
}
