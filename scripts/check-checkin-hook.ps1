# Confirm the global machine-checkin hook is installed, or install it.
# Idempotent and fast when already installed. Never uses -Force.
# Exit 0 installed or skipped on CI; 2 hooksPath conflict; 3 unclear machine name; 1 error.

[CmdletBinding()]
param(
    [string]$CheckinsDir,
    [string]$Dest
)

$ErrorActionPreference = "Stop"

if (-not $CheckinsDir) { $CheckinsDir = Join-Path $env:USERPROFILE ".checkins" }
if (-not $Dest) {
    if ($env:GITHOOKS_PATH) { $Dest = $env:GITHOOKS_PATH }
    else { $Dest = Join-Path $env:USERPROFILE ".githooks" }
}

function Get-ConfigValue([string]$key) {
    $out = git config --global --get $key 2>$null
    if ($LASTEXITCODE -ne 0) { return "" }
    return [string]$out.Trim()
}

function Test-HookInstalled {
    $path = Get-ConfigValue "core.hooksPath"
    $machine = Get-ConfigValue "checkin.machine"
    if (-not $path -or -not $machine) { return $false }
    $absPath = $path
    $absDest = $Dest
    if (Test-Path $path) { $absPath = (Resolve-Path $path).Path }
    if (Test-Path $Dest) { $absDest = (Resolve-Path $Dest).Path }
    if ($absPath -ne $absDest) { return $false }
    return (Test-Path (Join-Path $path "commit-msg")) -and (Test-Path (Join-Path $path "_lib.sh"))
}

if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
    Write-Error "git is not on PATH"
    exit 1
}

if (Test-HookInstalled) {
    Write-Host "Check-in hook already installed."
    Write-Host "  core.hooksPath  = $(Get-ConfigValue 'core.hooksPath')"
    Write-Host "  checkin.machine = $(Get-ConfigValue 'checkin.machine')"
    exit 0
}

$existing = Get-ConfigValue "core.hooksPath"
if ($existing) {
    Write-Warning "check-in hook is not fully installed, and core.hooksPath is already set to: $existing"
    Write-Warning "Refusing to run install.ps1 -Force. Ask Dan whether to replace that hooks path."
    exit 2
}

if ($env:CI -eq "true" -or $env:GITHUB_ACTIONS) {
    Write-Host "Check-in hook is not installed. This looks like CI; not changing global git config."
    exit 0
}

$machine = $env:CHECKIN_MACHINE
if (-not $machine) { $machine = Get-ConfigValue "checkin.machine" }
if (-not $machine) { $machine = $env:COMPUTERNAME }
$unclear = @("localhost", "ubuntu", "fedora", "debian", "windows", "laptop", "desktop")
if (-not $machine -or $machine -like "DESKTOP-*" -or $machine -like "TRA-*" -or $machine -like "grok-bot-vm-*" -or $unclear -contains $machine.ToLower()) {
    Write-Warning "check-in hook is not installed, and the machine name '$machine' is unclear."
    Write-Warning "Ask Dan for a short stable name, then re-run with `$env:CHECKIN_MACHINE set."
    exit 3
}

Write-Host "Installing check-in hook for machine '$machine'..."
if (Test-Path (Join-Path $CheckinsDir ".git")) {
    git -C $CheckinsDir fetch -q origin
    git -C $CheckinsDir pull -q --ff-only origin main
} else {
    git clone -q "https://github.com/fishdan/checkins.git" $CheckinsDir
}

$installer = Join-Path $CheckinsDir "install.ps1"
if (-not (Test-Path $installer)) {
    Write-Error "$installer is missing. If fishdan/checkins PR #1 is not merged yet, the installer is not on main."
    exit 1
}

# Never pass -Force.
& $installer -Machine $machine -Dest $Dest
Write-Host "Check-in hook installed for machine '$machine'."
exit 0
