#requires -Version 5.1
[CmdletBinding(DefaultParameterSetName = 'Install')]
param(
    [Parameter(ParameterSetName = 'Plan')][switch]$Plan,
    [Parameter(ParameterSetName = 'Verify')][switch]$VerifyDownloads,
    [Parameter(ParameterSetName = 'Install')][Parameter(ParameterSetName = 'Plan')][switch]$RuntimeOnly,
    [Parameter(ParameterSetName = 'Install')][switch]$PauseAtEnd
)

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'PackageTools.ps1')

function Get-InstallPlan {
    param($Catalog, [int]$Build)

    foreach ($package in $Catalog.packages) {
        if ($package.kind -eq 'net35' -and $Build -lt 28000) {
            [pscustomobject]@{ id = 'netfx3'; name = '.NET Framework 3.5 (Windows NetFx3 feature)'; kind = 'feature' }
        } elseif ($package.kind -ne 'sdk' -or !$RuntimeOnly) {
            $package
        }
    }
}

function Test-ComponentPresent {
    param($Package)

    switch ($Package.kind) {
        'net481' {
            $netfx = Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v4\Full' Release -ErrorAction SilentlyContinue
            return $netfx -ge 533320
        }
        'net35' {
            $netfx = Get-ItemPropertyValue 'HKLM:\SOFTWARE\Microsoft\NET Framework Setup\NDP\v3.5' Install -ErrorAction SilentlyContinue
            return $netfx -eq 1
        }
        'msi' {
            $key = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\{D69C8EDE-BBC5-436B-8E0E-C5A6D311CF4F}'
            return (Test-Path -LiteralPath $key)
        }
        { $_ -in 'desktop','sdk' } {
            $homePath = if ($Package.arch -eq 'x86') { ${env:ProgramFiles(x86)} } else { $env:ProgramFiles }
            $component = if ($_ -eq 'sdk') { 'dotnet\sdk' } else { 'dotnet\shared\Microsoft.WindowsDesktop.App' }
            $target = [version]$Package.version
            foreach ($folder in Get-ChildItem -LiteralPath (Join-Path $homePath $component) -Directory -ErrorAction SilentlyContinue) {
                if ($folder.Name -match '^\d+\.\d+\.\d+$') {
                    $installed = [version]$folder.Name
                    if ($installed.Major -eq $target.Major -and $installed.Minor -eq $target.Minor -and $installed -ge $target) {
                        return $true
                    }
                }
            }
        }
        { $Package.id -like 'vc14-*' } {
            foreach ($root in 'HKLM:\SOFTWARE\Microsoft', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft') {
                $key = Join-Path $root "VisualStudio\14.0\VC\Runtimes\$($Package.arch)"
                $vc = Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue
                if ($vc -and $vc.Installed -eq 1 -and $vc.Version -match '^v?(\d+\.\d+\.\d+)') {
                    if ([version]$Matches[1] -ge [version]$Package.version) { return $true }
                }
            }
        }
        { $Package.id -match '^vc(2005|2008|2010|2012|2013)-' } {
            $year = $Package.id.Split('-')[0].Substring(2)
            foreach ($root in 'HKLM:\SOFTWARE\Microsoft', 'HKLM:\SOFTWARE\WOW6432Node\Microsoft') {
                if ($year -eq '2005') {
                    $architecture = if ($root -like '*WOW6432Node*') { 'x86' } else { 'x64' }
                    if ($architecture -ne $Package.arch) { continue }
                }
                $apps = Get-ItemProperty (Join-Path $root 'Windows\CurrentVersion\Uninstall\*') -ErrorAction SilentlyContinue
                foreach ($app in $apps) {
                    $name = $app.PSObject.Properties['DisplayName']
                    $displayVersion = $app.PSObject.Properties['DisplayVersion']
                    if (!$name -or !$displayVersion -or $displayVersion.Value -notmatch '^\d+\.\d+\.\d+(\.\d+)?$') { continue }
                    if ($name.Value -like "Microsoft Visual C++ $year*Redistributable*" -and
                        ($year -eq '2005' -or $name.Value -match "\b$($Package.arch)\b") -and
                        [version]$displayVersion.Value -ge [version]$Package.version) {
                        return $true
                    }
                }
            }
        }
    }
    return $false
}

function Invoke-InstallerProcess {
    param([string]$Path, [string]$Arguments, [string]$Directory)

    $process = Start-Process -FilePath $Path -ArgumentList $Arguments -WorkingDirectory $Directory -WindowStyle Hidden -Wait -PassThru
    return $process.ExitCode
}

function Install-Package {
    param($Package, [string]$Directory)

    if ($Package.kind -eq 'feature') {
        $feature = Get-WindowsOptionalFeature -Online -FeatureName NetFx3
        if ($feature.State -eq 'Enabled') { return 0 }
        if ($feature.State -eq 'EnablePending') { return 3010 }
        $result = Enable-WindowsOptionalFeature -Online -FeatureName NetFx3 -All -NoRestart
        if ($result.RestartNeeded) { return 3010 }
        return 0
    }

    $path = Get-VerifiedInstaller $Package $Directory
    $msiexec = Join-Path $env:SystemRoot 'System32\msiexec.exe'
    switch ($Package.kind) {
        'vc2005' {
            $extract = Join-Path $Directory ($Package.id + '-files')
            [void][IO.Directory]::CreateDirectory($extract)
            $exitCode = Invoke-InstallerProcess $path ('/Q /C /T:"{0}"' -f $extract) $Directory
            if ($exitCode -ne 0) { throw "Visual C++ unpack failed with exit code $exitCode." }
            $msi = Join-Path $extract 'vcredist.msi'
            if (!(Test-Path -LiteralPath $msi -PathType Leaf)) { throw 'Visual C++ unpack did not produce vcredist.msi.' }
            return (Invoke-InstallerProcess $msiexec ('/i "{0}" /qn /norestart REBOOT=ReallySuppress' -f $msi) $extract)
        }
        'directx' {
            $extract = Join-Path $Directory 'directx-files'
            [void][IO.Directory]::CreateDirectory($extract)
            $exitCode = Invoke-InstallerProcess $path ('/Q /C /T:"{0}"' -f $extract) $Directory
            if ($exitCode -ne 0) { throw "DirectX unpack failed with exit code $exitCode." }
            $setup = Join-Path $extract 'DXSETUP.exe'
            if (!(Test-Path -LiteralPath $setup -PathType Leaf)) { throw 'DirectX unpack did not produce DXSETUP.exe.' }
            return (Invoke-InstallerProcess $setup '/silent' $extract)
        }
        'msi' { return (Invoke-InstallerProcess $msiexec ('/i "{0}" /qn /norestart REBOOT=ReallySuppress' -f $path) $Directory) }
        'openal' { return (Invoke-InstallerProcess $path '/s' $Directory) }
        { $_ -in 'net35','net481','vcLegacy' } { return (Invoke-InstallerProcess $path '/q /norestart' $Directory) }
        default { return (Invoke-InstallerProcess $path '/install /quiet /norestart' $Directory) }
    }
}

function Start-RuntimeInstaller {
    $build = [Environment]::OSVersion.Version.Build
    $catalog = Read-PackageCatalog
    if ($Plan) {
        Write-Host "Plan for Windows build $build. No changes will be made."
        Get-InstallPlan $catalog $build | Select-Object id, name | Format-Table -AutoSize | Out-Host
        return 0
    }
    if ($VerifyDownloads) {
        $directory = New-PackageScratch
        try {
            foreach ($package in $catalog.packages) {
                [void](Get-VerifiedInstaller $package $directory)
                Write-Host "Verified $($package.id)"
            }
        } finally {
            Remove-Item -LiteralPath $directory -Recurse -Force -ErrorAction SilentlyContinue
        }
        return 0
    }

    $product = Get-ItemPropertyValue 'HKLM:\SYSTEM\CurrentControlSet\Control\ProductOptions' ProductType
    if ($build -lt 19045 -or $product -ne 'WinNT' -or
        [Runtime.InteropServices.RuntimeInformation]::OSArchitecture -ne 'X64' -or ![Environment]::Is64BitProcess) {
        throw 'Requires Windows 10 22H2 or Windows 11 on x64, with 64-bit Windows PowerShell.'
    }
    $identity = [Security.Principal.WindowsIdentity]::GetCurrent()
    $user = New-Object Security.Principal.WindowsPrincipal($identity)
    if (!$user.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
        $arguments = '-NoLogo -NoProfile -ExecutionPolicy Bypass -File "{0}"' -f $PSCommandPath
        if ($RuntimeOnly) { $arguments += ' -RuntimeOnly' }
        if ($PauseAtEnd) { $arguments += ' -PauseAtEnd' }
        $process = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $arguments -Verb RunAs -Wait -PassThru
        return $process.ExitCode
    }

    $mutex = New-Object Threading.Mutex($false, 'Global\WindowsRuntimeInstaller')
    $ownsMutex = $false
    $directory = $null
    $logging = $false
    try {
        try { $ownsMutex = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $ownsMutex = $true }
        if (!$ownsMutex) { throw 'Windows Runtime Installer is already running.' }
        $directory = New-PackageScratch -ForInstall
        $logRoot = Join-Path ([Environment]::GetFolderPath('LocalApplicationData')) 'WindowsRuntimeInstaller\Logs'
        [void][IO.Directory]::CreateDirectory($logRoot)
        $log = Join-Path $logRoot ('install-{0:yyyyMMdd-HHmmss}-{1}.log' -f (Get-Date), $PID)
        Start-Transcript -LiteralPath $log | Out-Null
        $logging = $true
        Write-Host "Log: $log"
        $failed = 0
        $restart = $false
        $packages = @(Get-InstallPlan $catalog $build)
        $step = 0
        foreach ($package in $packages) {
            $step++
            try {
                Write-Host "`n[$step/$($packages.Count)] $($package.name)"
                if (Test-ComponentPresent $package) {
                    Write-Host 'Already installed.'
                    continue
                }
                $exitCode = Install-Package $package $directory
                if ($exitCode -eq 1641) {
                    Write-Host 'The vendor installer initiated a restart. Rerun after Windows starts.'
                    return 1641
                }
                if ($exitCode -eq 3010) { $restart = $true }
                if ($exitCode -in 0,3010) {
                    Write-Host "Completed (exit $exitCode)."
                } elseif ($exitCode -in 1638,-2147023258 -and (Test-ComponentPresent $package)) {
                    Write-Host 'Already installed.'
                } else {
                    throw "Installer exit code $exitCode."
                }
            } catch {
                $failed++
                Write-Host "FAILED: $($_.Exception.Message)" -ForegroundColor Red
            }
        }
        Write-Host "`nFinished. Failed components: $failed."
        if ($restart) { Write-Host 'Restart Windows when convenient to finish setup.' }
        if ($failed) { return 1 }
        if ($restart) { return 3010 }
        return 0
    } finally {
        if ($logging) { Stop-Transcript | Out-Null }
        if ($directory) { Remove-Item -LiteralPath $directory -Recurse -Force -ErrorAction SilentlyContinue }
        if ($ownsMutex) { $mutex.ReleaseMutex() }
        $mutex.Dispose()
    }
}

$startedElevated = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
    [Security.Principal.WindowsBuiltInRole]::Administrator
)
try {
    $exitCode = Start-RuntimeInstaller
} catch {
    Write-Host "FAILED: $($_.Exception.Message)" -ForegroundColor Red
    $exitCode = 1
    $startedElevated = $true
}
if ($PauseAtEnd -and $startedElevated) {
    [void](Read-Host 'Press Enter to close')
}
exit $exitCode
