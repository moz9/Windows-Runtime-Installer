#requires -Version 5.1
[CmdletBinding()]
param([string]$OutputDirectory)

$ErrorActionPreference = 'Stop'
if (!$OutputDirectory) { $OutputDirectory = Join-Path $PSScriptRoot 'dist' }
. (Join-Path $PSScriptRoot 'PackageTools.ps1')
$stage = New-PackageScratch
try {
    $compiler = Join-Path $env:SystemRoot 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (!(Test-Path -LiteralPath $compiler -PathType Leaf)) {
        throw 'The 64-bit .NET Framework C# compiler is required to build Install.exe.'
    }
    $launcher = Join-Path $stage 'Install.exe'
    $source = Join-Path $PSScriptRoot 'Launcher\Program.cs'
    $manifest = Join-Path $PSScriptRoot 'Launcher\Install.manifest'
    & $compiler /nologo /target:winexe /platform:x64 /optimize+ /codepage:65001 `
        /reference:System.Windows.Forms.dll /reference:System.Drawing.dll `
        "/win32manifest:$manifest" "/out:$launcher" $source | ForEach-Object { Write-Host $_ }
    if ($LASTEXITCODE -ne 0) { throw "Install.exe compilation failed with exit code $LASTEXITCODE." }

    $files = 'Install.ps1', 'PackageTools.ps1', 'packages.json', 'README.md', 'LICENSE' |
        ForEach-Object { Join-Path $PSScriptRoot $_ }
    [void][IO.Directory]::CreateDirectory($OutputDirectory)
    $archive = Join-Path $OutputDirectory 'Windows-Runtime-Installer.zip'
    Compress-Archive -LiteralPath ($files + $launcher) -DestinationPath $archive -CompressionLevel Optimal -Force
    $digest = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
    Set-Content -LiteralPath ("$archive.sha256") -Value "$digest  Windows-Runtime-Installer.zip" -Encoding ascii
    Write-Output $archive
} finally {
    Remove-Item -LiteralPath $stage -Recurse -Force -ErrorAction SilentlyContinue
}
