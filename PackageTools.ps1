Set-StrictMode -Version 2

function Read-PackageCatalog {
    $catalog = Get-Content -LiteralPath (Join-Path $PSScriptRoot 'packages.json') -Raw | ConvertFrom-Json
    if ($catalog.schemaVersion -ne 1 -or $catalog.packages.Count -eq 0) {
        throw 'Unsupported or empty package catalog.'
    }
    $ids = @{}
    $files = @{}
    foreach ($package in $catalog.packages) {
        if ($package.id -notmatch '^[a-z0-9][a-z0-9.-]+$' -or
            $package.file -notmatch '^[a-z0-9][a-z0-9.-]+\.(exe|msi|zip)$' -or
            $package.sha256 -notmatch '^[0-9a-f]{64}$' -or
            $package.kind -notin 'vc2005','vcLegacy','vcBundle','net481','net35','directx','msi','openal','desktop','sdk' -or
            $ids.ContainsKey($package.id) -or $files.ContainsKey($package.file)) {
            throw "Invalid or duplicate package: $($package.id)"
        }
        $ids[$package.id] = $true
        $files[$package.file] = $true
    }
    return $catalog
}

function New-PackageScratch {
    param([switch]$ForInstall)

    $parent = [IO.Path]::GetTempPath()
    if ($ForInstall) {
        $parent = Join-Path $env:SystemRoot 'Temp'
    }
    $directory = Join-Path $parent ('windows-runtime-' + [guid]::NewGuid().ToString('N'))
    if ($ForInstall) {
        $security = New-Object Security.AccessControl.DirectorySecurity
        $security.SetAccessRuleProtection($true, $false)
        foreach ($sid in 'S-1-5-18', 'S-1-5-32-544') {
            $rule = New-Object Security.AccessControl.FileSystemAccessRule (
                (New-Object Security.Principal.SecurityIdentifier($sid)),
                'FullControl', 'ContainerInherit,ObjectInherit', 'None', 'Allow'
            )
            $security.AddAccessRule($rule)
        }
        [void][IO.Directory]::CreateDirectory($directory, $security)
    } else {
        [void][IO.Directory]::CreateDirectory($directory)
    }
    return $directory
}

function Save-VendorFile {
    param([uri]$Uri, [string]$Path)

    $allowedHosts = @('aka.ms', 'go.microsoft.com', 'download.microsoft.com',
        'download.visualstudio.microsoft.com', 'builds.dotnet.microsoft.com',
        'dotnetcli.blob.core.windows.net', 'openal.org')
    if (!$Uri.IsAbsoluteUri -or $Uri.Scheme -ne 'https' -or
        $Uri.Host -notin $allowedHosts -or $Uri.UserInfo -or !$Uri.IsDefaultPort) {
        throw "Unexpected vendor URL: $Uri"
    }

    $startInfo = New-Object Diagnostics.ProcessStartInfo
    $startInfo.FileName = Join-Path $env:SystemRoot 'System32\curl.exe'
    $startInfo.Arguments = ('-q --fail --silent --show-error --location --max-redirs 8 ' +
        '--proto =https --proto-redir =https --connect-timeout 20 --max-time 900 ' +
        '--retry 2 --output "{0}" --write-out %{{url_effective}} "{1}"') -f $Path, $Uri.AbsoluteUri
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $true
    $startInfo.RedirectStandardError = $true
    $download = [Diagnostics.Process]::Start($startInfo)
    try {
        $stdout = $download.StandardOutput.ReadToEndAsync()
        $stderr = $download.StandardError.ReadToEndAsync()
        $download.WaitForExit()
        $finalUrl = $stdout.GetAwaiter().GetResult().Trim()
        $detail = $stderr.GetAwaiter().GetResult().Trim()
        if ($download.ExitCode -ne 0) {
            throw "Download failed (curl $($download.ExitCode)): $Uri. $detail"
        }
    } finally {
        $download.Dispose()
    }
    $final = [uri]$finalUrl
    if ($final.Scheme -ne 'https' -or $final.Host -notin $allowedHosts -or
        $final.UserInfo -or !$final.IsDefaultPort) {
        throw "Unexpected download destination: $final"
    }
    return $final.AbsoluteUri
}

function Assert-Publisher {
    param([string]$Path, [string]$Publisher)

    $signature = Get-AuthenticodeSignature -LiteralPath $Path
    if ($signature.Status -ne 'Valid') {
        throw "Invalid Authenticode signature ($($signature.Status)): $([IO.Path]::GetFileName($Path))"
    }
    $actual = $signature.SignerCertificate.GetNameInfo('SimpleName', $false)
    if ($actual -cne $Publisher) {
        throw "Unexpected signer for $([IO.Path]::GetFileName($Path)): $actual"
    }
}

function Get-VerifiedInstaller {
    param($Package, [string]$Directory)

    $file = Join-Path $Directory $Package.file
    [void](Save-VendorFile $Package.url $file)
    if ((Get-FileHash -LiteralPath $file -Algorithm SHA256).Hash -ne $Package.sha256) {
        throw "SHA-256 mismatch: $($Package.file)"
    }
    if ($Package.kind -eq 'openal') {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        $zip = [IO.Compression.ZipFile]::OpenRead($file)
        try {
            $entry = $zip.GetEntry('oalinst.exe')
            if ($null -eq $entry) { throw 'The OpenAL download is missing oalinst.exe.' }
            $file = Join-Path $Directory 'oalinst.exe'
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $file, $false)
        } finally {
            $zip.Dispose()
        }
    }
    Assert-Publisher $file $Package.publisher
    return $file
}
