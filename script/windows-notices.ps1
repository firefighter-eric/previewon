param(
    [Parameter(Mandatory)][string]$Cache,
    [Parameter(Mandatory)][string]$Packages,
    [Parameter(Mandatory)][string]$Rid
)
$ErrorActionPreference = 'Stop'
$archive = Join-Path $Cache 'pdfium-win-x64-8230.tgz'
$hash = '87E9E231C61305FB571CD18E2FA19F9D95A2F3604BD2214A82153DA9BFAEBDFA'
# The versioned upstream archive includes the PDFium dependencies' notices
# omitted by the Win32 NuGet package. Both Windows builds use the same revision.
if (!(Test-Path -LiteralPath $archive)) {
    Invoke-WebRequest 'https://github.com/bblanchon/pdfium-binaries/releases/download/chromium%2F8230/pdfium-win-x64.tgz' -OutFile $archive -UseBasicParsing
}
if ((Get-FileHash -LiteralPath $archive).Hash -ne $hash) { throw 'PDFium archive hash mismatch' }
$dir = Join-Path $Cache "notices-$Rid"
New-Item -ItemType Directory -Force -Path $dir | Out-Null
tar.exe -xf $archive -C $dir LICENSE licenses
if ($LASTEXITCODE) { throw 'PDFium notices extraction failed' }
$lock = Get-Content "$PSScriptRoot/../apps/windows/PreviewOn/packages.lock.json" -Raw | ConvertFrom-Json
$versions = $lock.dependencies.'net10.0-windows10.0.26100'
$runtime = $versions.'Microsoft.NET.ILLink.Tasks'.resolved
$win = $versions.'Microsoft.WindowsAppSDK.Runtime'.resolved
$dotnet = Join-Path $Packages "microsoft.netcore.app.runtime.$Rid/$runtime"
$app = Join-Path $Packages "microsoft.windowsappsdk.runtime/$win"
Copy-Item -LiteralPath "$dotnet/LICENSE.TXT" -Destination "$dir/dotnet-license.txt"
Copy-Item -LiteralPath "$dotnet/THIRD-PARTY-NOTICES.TXT" -Destination "$dir/dotnet-notices.txt"
Copy-Item -LiteralPath "$app/license.txt" -Destination "$dir/windows-app-sdk-license.txt"
Copy-Item -LiteralPath "$app/NOTICE.txt" -Destination "$dir/windows-app-sdk-notices.txt"
Copy-Item -LiteralPath "$Packages/microsoft.windowsappsdk.winui/$win/NOTICE.txt" -Destination "$dir/winui-notices.txt"
Copy-Item -LiteralPath "$PSScriptRoot/../apps/windows/installer/PDFsharp-LICENSE.txt" -Destination $dir
foreach ($package in 'System.Drawing.Common','Microsoft.Win32.SystemEvents','Microsoft.Extensions.DependencyInjection.Abstractions','Microsoft.Extensions.Logging.Abstractions','System.Security.Cryptography.Pkcs') {
    $version = $versions.$package.resolved
    foreach ($text in @("THIRD-PARTY-NOTICES.TXT", "LICENSE.TXT")) {
        $path = "$Packages/$package/$version/$text"
        if (Test-Path -LiteralPath $path) { Copy-Item -LiteralPath $path -Destination "$dir/$package-$text" }
    }
}
Compress-Archive -Path "$dir/*" -DestinationPath "$Cache/notices-$Rid.zip" -Force
