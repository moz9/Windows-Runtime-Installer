#requires -Version 5.1
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'PackageTools.ps1')
$catalog = Read-PackageCatalog
$expected = @(
    'vc2005-x86','vc2005-x64','vc2008-x86','vc2008-x64','vc2010-x86','vc2010-x64',
    'vc2012-x86','vc2012-x64','vc2013-x86','vc2013-x64','vc14-x86','vc14-x64',
    'net481','net35','directx','xna','openal','desktop-8.0-x86','desktop-8.0-x64',
    'desktop-10.0-x86','desktop-10.0-x64','sdk-10.0-x64'
)
if (Compare-Object $expected $catalog.packages.id) { throw 'Unexpected installation package list.' }

$installer = Join-Path $PSScriptRoot 'Install.ps1'
$powershell = Join-Path $PSHOME 'powershell.exe'
$build = [Environment]::OSVersion.Version.Build
$net35Id = if ($build -lt 28000) { 'netfx3' } else { 'net35' }
$fullPlan = (& $powershell -NoProfile -File $installer -Plan | Out-String)
if ($LASTEXITCODE -ne 0 -or $fullPlan -notmatch 'sdk-10\.0-x64' -or $fullPlan -notmatch "(?m)^$net35Id\s") {
    throw 'Full plan did not include both the SDK and the build-specific .NET 3.5 package.'
}
$runtimePlan = (& $powershell -NoProfile -File $installer -Plan -RuntimeOnly | Out-String)
if ($LASTEXITCODE -ne 0 -or $runtimePlan -match 'sdk-10\.0-x64' -or $runtimePlan -notmatch 'desktop-10\.0-x64') {
    throw 'Runtime-only plan did not retain the runtime and exclude the SDK.'
}

$directory = New-PackageScratch
try {
    $buildScript = Join-Path $directory 'Build-Release.ps1'
    $releaseFiles = 'Install.cmd','Install.ps1','PackageTools.ps1','packages.json','README.md','LICENSE'
    foreach ($file in $releaseFiles + 'Build-Release.ps1') {
        Copy-Item -LiteralPath (Join-Path $PSScriptRoot $file) -Destination $directory
    }
    $archive = & $buildScript
    if ($archive -ne (Join-Path $directory 'dist\Windows-Runtime-Installer.zip')) { throw 'Unexpected ZIP location.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $zip = [IO.Compression.ZipFile]::OpenRead($archive)
    try {
        if (Compare-Object $releaseFiles $zip.Entries.FullName) { throw 'ZIP has unexpected contents.' }
    } finally {
        $zip.Dispose()
    }
    $digest = (Get-Content -LiteralPath "$archive.sha256" -Raw).Split(' ')[0]
    if ($digest -ne (Get-FileHash -LiteralPath $archive -Algorithm SHA256).Hash) { throw 'ZIP checksum mismatch.' }
    Write-Output 'Catalog, both installation plans, ZIP contents and SHA-256 are valid.'
} finally {
    Remove-Item -LiteralPath $directory -Recurse -Force -ErrorAction SilentlyContinue
}
