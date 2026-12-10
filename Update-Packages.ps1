#requires -Version 5.1
[CmdletBinding()]
param([switch]$Write)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'PackageTools.ps1')
$catalog = Read-PackageCatalog
$directory = New-PackageScratch
$changes = @()

try {
    $metadataPath = Join-Path $directory 'dotnet.json'
    [void](Save-VendorFile 'https://builds.dotnet.microsoft.com/dotnet/release-metadata/10.0/releases.json' $metadataPath)
    $metadata = Get-Content -LiteralPath $metadataPath -Raw | ConvertFrom-Json
    if ($metadata.'release-type' -ne 'lts' -or $metadata.'support-phase' -notin 'active','maintenance') {
        throw '.NET 10 is no longer a supported LTS channel. Review the catalog.'
    }
    $desktop = ($metadata.releases | Where-Object 'release-version' -eq $metadata.'latest-release' | Select-Object -First 1).windowsdesktop
    $sdk = $metadata.releases | ForEach-Object { $_.sdks } | Where-Object version -eq $metadata.'latest-sdk' | Select-Object -First 1
    if (!$desktop -or !$sdk) { throw 'No latest .NET Desktop Runtime or SDK in vendor metadata.' }

    foreach ($package in $catalog.packages | Where-Object { $_.id -match '^(vc14-|desktop-10\.0-|sdk-10\.0-)' }) {
        $localPath = Join-Path $directory $package.file
        if ($package.id -like 'vc14-*') {
            $url = Save-VendorFile "https://aka.ms/vc14/vc_redist.$($package.arch).exe" $localPath
            Assert-Publisher $localPath $package.publisher
            $info = [Diagnostics.FileVersionInfo]::GetVersionInfo($localPath)
            if ($info.OriginalFilename -ine "VC_redist.$($package.arch).exe") {
                throw "Unexpected Visual C++ installer architecture for $($package.id)."
            }
            $version = '{0}.{1}.{2}' -f $info.ProductMajorPart, $info.ProductMinorPart, $info.ProductBuildPart
        } else {
            $product = if ($package.kind -eq 'sdk') { $sdk } else { $desktop }
            $version = $product.version
            $entries = @($product.files | Where-Object { $_.rid -eq "win-$($package.arch)" -and $_.name -like '*.exe' })
            if ($entries.Count -ne 1 -or $entries[0].hash -notmatch '^[0-9a-f]{128}$') {
                throw "Missing or ambiguous .NET installer for $($package.id)."
            }
            $entry = $entries[0]
            $url = $entry.url
            if ($package.version -eq $version -and $package.url -eq $url -and !$Write) { continue }
            [void](Save-VendorFile $url $localPath)
            if ((Get-FileHash -LiteralPath $localPath -Algorithm SHA512).Hash -ne $entry.hash) {
                throw "Microsoft SHA-512 does not match for $($package.id)."
            }
            Assert-Publisher $localPath $package.publisher
        }
        if ([version]$version -lt [version]$package.version) {
            throw "Vendor points to an older version for $($package.id): $version."
        }
        $hash = (Get-FileHash -LiteralPath $localPath -Algorithm SHA256).Hash.ToLowerInvariant()
        if ($package.version -eq $version -and $package.url -eq $url -and $package.sha256 -eq $hash) { continue }

        $changes += "- $($package.name): $($package.version) -> $version"
        $package.version = $version
        $package.url = $url
        $package.sha256 = $hash
    }

    if ($changes.Count -gt 0) {
        if ($Write) {
            $json = ($catalog | ConvertTo-Json -Depth 6) + [Environment]::NewLine
            $catalogPath = Join-Path $PSScriptRoot 'packages.json'
            $candidate = Join-Path $PSScriptRoot ('.packages-' + [guid]::NewGuid().ToString('N') + '.tmp')
            try {
                [IO.File]::WriteAllText($candidate, $json, (New-Object Text.UTF8Encoding($false)))
                [IO.File]::Replace($candidate, $catalogPath, [NullString]::Value)
            } finally {
                if (Test-Path -LiteralPath $candidate) { Remove-Item -LiteralPath $candidate -Force }
            }
        }
        $summary = @('## Runtime updates found', '') + $changes
    } else {
        $summary = @('## Runtime packages are current', '', 'Checked Visual C++ v14 and .NET 10 Desktop Runtime and SDK.')
    }
    $summary | Write-Output
    if ($env:GITHUB_STEP_SUMMARY) { Add-Content -LiteralPath $env:GITHUB_STEP_SUMMARY -Value $summary -Encoding utf8 }
} finally {
    Remove-Item -LiteralPath $directory -Recurse -Force -ErrorAction SilentlyContinue
}
