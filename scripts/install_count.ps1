# Opt-in anonymous install count for setup.ps1.
# Off unless DECLOUD_INSTALL_PING=1. No HTTP call when DECLOUD_INSTALL_PING_URL
# is unset or empty. A failed ping never changes the installer's exit code.

function Test-DecloudInstallCountInteractive {
    if ($env:CI -eq "true" -or $env:CI -eq "1" -or $env:CI -eq "True") { return $false }
    if ($env:GITHUB_ACTIONS -eq "true") { return $false }
    try {
        if ([Console]::IsInputRedirected) { return $false }
    } catch {
        return $false
    }
    try {
        if ($Host -and $Host.Name -and $Host.Name -ne "ConsoleHost") { return $false }
    } catch {
        return $false
    }
    return $true
}

function Get-DecloudInstallCountChoice {
    $flag = $env:DECLOUD_INSTALL_PING
    if ($flag -eq "1") { return $true }
    # Unset and empty fall through to the prompt. Any other value is an opt-out.
    if ($flag -eq "0" -or $flag) { return $false }
    if (-not (Test-DecloudInstallCountInteractive)) { return $false }
    try {
        $reply = Read-Host "Send an anonymous install count (os, arch, version, status)? [y/N]"
    } catch {
        return $false
    }
    if ($reply -match '^(y|Y|yes|YES)$') { return $true }
    return $false
}

function Get-DecloudInstallCountArch {
    $arch = $env:PROCESSOR_ARCHITECTURE
    if ($env:PROCESSOR_ARCHITEW6432) { $arch = $env:PROCESSOR_ARCHITEW6432 }
    switch ($arch) {
        "AMD64" { return "x86_64" }
        "ARM64" { return "aarch64" }
        "X86" { return "i686" }
        default { return $null }
    }
}

function Get-DecloudInstallCountVersion {
    param([string]$AppDir)
    if (-not $AppDir) { return $null }
    $path = Join-Path (Join-Path $AppDir "routes") "version.py"
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    foreach ($line in Get-Content -LiteralPath $path) {
        if ($line -match '^VERSION = "([0-9]{1,6}\.[0-9]{1,6}\.[0-9]{1,6})"$') {
            return $Matches[1]
        }
    }
    return $null
}

function Test-DecloudInstallCountUrl {
    param([string]$Url)
    if ([string]::IsNullOrWhiteSpace($Url)) { return $false }
    if ($Url.Length -gt 256) { return $false }
    if ($Url -notmatch '^https?://([A-Za-z0-9]|\[)') { return $false }
    if ($Url -match '[@\s`''"\\]') { return $false }
    return $true
}

function Invoke-DecloudInstallCountRequest {
    param([string]$Url, [string]$Body)
    try {
        $ProgressPreference = "SilentlyContinue"
        Invoke-WebRequest -UseBasicParsing -Method POST -Uri $Url -Body $Body `
            -ContentType "application/json" -TimeoutSec 3 -UserAgent "decloud-install-count" | Out-Null
    } catch {
        return
    }
}

function Send-DecloudInstallCount {
    param(
        [string]$AppDir,
        [string]$Status,
        [bool]$Choice
    )
    try {
        if (-not $Choice) { return }
        $url = $env:DECLOUD_INSTALL_PING_URL
        if (-not (Test-DecloudInstallCountUrl $url)) { return }
        if ($Status -ne "success" -and $Status -ne "fail") { return }
        # Windows PowerShell 5.1 has no $IsWindows variable. PS 6+ sets it.
        $onWindows = $true
        $isWindowsVar = Get-Variable -Name IsWindows -ErrorAction SilentlyContinue
        if ($isWindowsVar) { $onWindows = [bool]$isWindowsVar.Value }
        if (-not $onWindows) { return }
        $arch = Get-DecloudInstallCountArch
        $version = Get-DecloudInstallCountVersion -AppDir $AppDir
        if (-not $arch -or -not $version) { return }
        $body = '{"os":"windows","arch":"' + $arch + '","version":"' + $version + '","status":"' + $Status + '"}'
        Invoke-DecloudInstallCountRequest -Url $url -Body $body
    } catch {
        return
    }
}
