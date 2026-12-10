#requires -Version 5.1
[CmdletBinding()]
param([string]$OutputDirectory)

$ErrorActionPreference = 'Stop'
if (!$OutputDirectory) { $OutputDirectory = Join-Path $PSScriptRoot 'dist' }
$files = 'Install.cmd', 'Install.ps1', 'PackageTools.ps1', 'packages.json', 'README.md', 'LICENSE' |
    ForEach-Object { Join-Path $PSScriptRoot $_ }
[void][IO.Directory]::CreateDirectory($OutputDirectory)
$archive = Join-Path $OutputDirectory 'Windows-Runtime-Installer.zip'
Compress-Archive -LiteralPath $files -DestinationPath $archive -CompressionLevel Optimal -Force
$digest = (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash.ToLowerInvariant()
Set-Content -LiteralPath ("$archive.sha256") -Value "$digest  Windows-Runtime-Installer.zip" -Encoding ascii
Write-Output $archive
