# DeCloud — Windows installer
# Usage (PowerShell, run as the user who will own the service):
#   powershell -ExecutionPolicy Bypass -File .\setup.ps1
#
# Creates a virtual environment, installs dependencies, generates a
# locked-down .env (8-digit passcode), and registers a logon scheduled
# task so DeCloud starts with your session.

$ErrorActionPreference = 'Stop'
$AppDir = Split-Path -Parent $MyInvocation.MyCommand.Path
Set-Location $AppDir

Write-Host "==============================================" -ForegroundColor Cyan
Write-Host "   DeCloud - Windows Installer" -ForegroundColor Cyan
Write-Host "==============================================" -ForegroundColor Cyan

# Same rule as install.sh: this script registers a per-user logon task and
# writes .env as the current user. An elevated token would pin that to the
# Administrator account instead of the person who will use DeCloud.
$currentIdentity = [Security.Principal.WindowsIdentity]::GetCurrent()
$currentPrincipal = New-Object Security.Principal.WindowsPrincipal($currentIdentity)
if ($currentPrincipal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "X Refusing to run as Administrator." -ForegroundColor Red
    Write-Host "  setup.ps1 uses your account for the logon task. Run it unelevated,"
    Write-Host "  as the user who will own DeCloud."
    exit 1
}

. (Join-Path $AppDir "scripts\install_count.ps1")
$script:DecloudInstallCountStatus = "fail"
$script:DecloudInstallCountChoice = $false
try {
$script:DecloudInstallCountChoice = Get-DecloudInstallCountChoice

# ─── 1. Locate Python ─────────────────────────────────────────
$Python = $null
foreach ($candidate in @('py', 'python', 'python3')) {
    $cmd = Get-Command $candidate -ErrorAction SilentlyContinue
    if ($cmd) {
        $Python = $candidate
        break
    }
}
if (-not $Python) {
    Write-Host "X Python 3.10+ is required." -ForegroundColor Red
    Write-Host "  Install it from the Microsoft Store ('Python 3.12') or python.org,"
    Write-Host "  then run this script again."
    exit 1
}

$Version = & $Python -c "import sys; print(f'{sys.version_info.major}.{sys.version_info.minor}')"
Write-Host "OK Python $Version found" -ForegroundColor Green
if ([version]$Version -lt [version]"3.10") {
    Write-Host "X Python 3.10+ required, found $Version" -ForegroundColor Red
    exit 1
}

# ─── 2. Virtual environment ───────────────────────────────────
if (-not (Test-Path ".venv")) {
    Write-Host "-> Creating virtual environment..."
    & $Python -m venv .venv
}
$VenvPython = Join-Path $AppDir ".venv\Scripts\python.exe"
if (-not (Test-Path $VenvPython)) {
    Write-Host "X venv python not found at $VenvPython" -ForegroundColor Red
    exit 1
}

Write-Host "-> Installing dependencies..."
& $VenvPython -m pip install --upgrade pip | Out-Null
& $VenvPython -m pip install -r requirements.txt

# ─── 3. .env with generated secrets ───────────────────────────
if (-not (Test-Path ".env")) {
    Write-Host "-> Creating .env from template..."
    Copy-Item .env.example .env
    $Secret = & $VenvPython -c "import secrets; print(secrets.token_hex(32))"
    (Get-Content .env -Raw) `
        -replace 'change-me-to-a-random-string', $Secret | Set-Content .env -NoNewline
    Write-Host "OK .env created" -ForegroundColor Green
}

# Generate a passcode whenever .env has none — the template's line is the
# comment "# DECLOUD_PIN=", and a hand-copied .env.example has no PIN either.
# Appending is enough: the .env loader is last-wins.
if (-not (Select-String -Path .env -Pattern '^\s*DECLOUD_PIN=["'']?[^\s"'']' -Quiet)) {
    $Passcode = & $VenvPython -c "import secrets; print(''.join(str(secrets.randbelow(10)) for _ in range(8)))"
    $Raw = Get-Content .env -Raw
    if ($Raw -and -not $Raw.EndsWith("`n")) { Add-Content .env "" }
    Add-Content .env "DECLOUD_PIN=$Passcode"
    Write-Host "OK Access passcode generated" -ForegroundColor Green
}

# ─── 4. Lock .env down to the current user only ────────────────
Write-Host "-> Locking down .env permissions..."
icacls "$AppDir\.env" /inheritance:r /grant:r "$env:USERNAME`:F" | Out-Null

# ─── 5. Scheduled task (starts with logon) ─────────────────────
$TaskName = "DeCloud"
$Action = New-ScheduledTaskAction -Execute $VenvPython `
    -Argument "`"$AppDir\app.py`"" `
    -WorkingDirectory $AppDir
$Trigger = New-ScheduledTaskTrigger -AtLogOn -User $env:USERNAME
$Settings = New-ScheduledTaskSettingsSet -RestartCount 3 -RestartInterval (New-TimeSpan -Minutes 1) -ExecutionTimeLimit (New-TimeSpan -Days 365)
Register-ScheduledTask -TaskName $TaskName -Action $Action -Trigger $Trigger -Settings $Settings -Force | Out-Null
Write-Host "OK Scheduled task '$TaskName' registered (starts at logon)" -ForegroundColor Green

# ─── 6. Start now ──────────────────────────────────────────────
Write-Host "-> Starting DeCloud..."
Start-ScheduledTask -TaskName $TaskName
Start-Sleep -Seconds 3

Write-Host ""
Write-Host "DeCloud is running at http://localhost:8899" -ForegroundColor Green
# Read the passcode from .env so re-runs still print the real value.
$Passcode = ((Get-Content .env | Where-Object { $_ -match '^DECLOUD_PIN=' } | Select-Object -Last 1) -replace '^DECLOUD_PIN=', '')
Write-Host "Access passcode: $Passcode" -ForegroundColor Yellow
Write-Host "  It unlocks a shell on this machine - don't share it." -ForegroundColor Yellow
Write-Host ""
Write-Host "Remote access (optional):" -ForegroundColor Cyan
Write-Host "  1. Install Tailscale: https://tailscale.com/download/windows"
Write-Host "  2. In an elevated PowerShell: tailscale up"
Write-Host "  3. Your devices only (recommended): tailscale serve --bg 8899"
Write-Host "     Public URL instead: tailscale funnel --bg 8899"
Write-Host "     (Funnel is public: anyone can reach the login, and the"
Write-Host "      passcode is all that protects this machine.)"
Write-Host ""
Write-Host "Management: .\decloud.ps1 start|stop|status|restart" -ForegroundColor Cyan
$script:DecloudInstallCountStatus = "success"
} finally {
    Send-DecloudInstallCount -AppDir $AppDir -Status $script:DecloudInstallCountStatus -Choice $script:DecloudInstallCountChoice
}
