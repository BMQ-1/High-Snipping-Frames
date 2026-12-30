# High Snipping Frames - 1-Click Updater
param(
    [switch]$Force,
    [switch]$Elevated
)

$ErrorActionPreference = "Stop"
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$RepoApiUrl  = "https://api.github.com/repos/BMQ-1/High-Snipping-Frames/releases/latest"
$InstallDir  = Join-Path $env:ProgramFiles "SnippingToolHighFPS"
$InstalledExe = Join-Path $InstallDir "HighSnippingFramesGUI.exe"
$LocalExe    = Join-Path (Split-Path -Parent $PSScriptRoot) "bin\HighSnippingFramesGUI.exe"

function Normalize-Version([string]$Raw) {
    if (-not $Raw) { return [version]"0.0.0.0" }
    $clean = $Raw.Trim().TrimStart('v', 'V') -replace '[^0-9\.]', ''
    if (-not $clean) { return [version]"0.0.0.0" }
    $parts = $clean.Split('.') | Where-Object { $_ -ne '' }
    while ($parts.Count -lt 4) { $parts += '0' }
    return [version](($parts[0..3]) -join '.')
}

Write-Host "=====================================================" -ForegroundColor Cyan
Write-Host "  High Snipping Frames - Updater" -ForegroundColor Cyan
Write-Host "=====================================================" -ForegroundColor Cyan

# Determine installed version
$currentRaw = "0.0.0.0"
if (Test-Path $InstalledExe) {
    $currentRaw = (Get-Item $InstalledExe).VersionInfo.ProductVersion
} elseif (Test-Path $LocalExe) {
    $currentRaw = (Get-Item $LocalExe).VersionInfo.ProductVersion
}
$currentVer = Normalize-Version $currentRaw

# Fetch latest release info from GitHub
Write-Host "Checking GitHub for the latest release..." -ForegroundColor Gray
try {
    $release = Invoke-RestMethod -Uri $RepoApiUrl -Headers @{ "User-Agent" = "HighSnippingFrames-Updater" } -TimeoutSec 15
} catch {
    Write-Host "[ERROR] Could not reach GitHub Releases: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
}

$latestTag = $release.tag_name
$latestVer = Normalize-Version $latestTag
$releaseTitle = if ($release.name) { $release.name } else { $latestTag }

Write-Host "  Installed : v$($currentVer.Major).$($currentVer.Minor).$($currentVer.Build)" -ForegroundColor Gray
Write-Host "  Latest    : $latestTag ($releaseTitle)" -ForegroundColor Gray
Write-Host ""

if (-not $Force -and $currentVer -ge $latestVer) {
    Write-Host "[OK] You are already on the latest version ($latestTag)!" -ForegroundColor Green
    exit 0
}

# Find ZIP release asset
$zipAsset = $release.assets | Where-Object { $_.name -like "*.zip" } | Select-Object -First 1
if (-not $zipAsset) {
    Write-Host "[ERROR] No release ZIP asset found for $latestTag." -ForegroundColor Red
    exit 1
}

# Self-elevate only when an update actually needs to be installed
$principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) {
    Write-Host "Update available ($latestTag)! Requesting Administrator privileges..." -ForegroundColor Yellow
    $forceArg = if ($Force) { " -Force" } else { "" }
    $argList = "-NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" -Elevated$forceArg"
    $p = Start-Process -FilePath "powershell.exe" -ArgumentList $argList -Verb RunAs -Wait -PassThru
    exit $p.ExitCode
}

$tempDir = Join-Path $env:TEMP ("HighSnippingFrames_Update_" + [guid]::NewGuid().ToString("N").Substring(0, 8))
$zipPath = Join-Path $tempDir $zipAsset.name
$extractDir = Join-Path $tempDir "extracted"

try {
    New-Item -ItemType Directory -Path $extractDir -Force | Out-Null
    Write-Host "Downloading $($zipAsset.name)..." -ForegroundColor Cyan
    Invoke-WebRequest -Uri $zipAsset.browser_download_url -OutFile $zipPath -UseBasicParsing -Headers @{ "User-Agent" = "HighSnippingFrames-Updater" }

    Write-Host "Extracting update..." -ForegroundColor Cyan
    Expand-Archive -Path $zipPath -DestinationPath $extractDir -Force

    $extractedInstall = Join-Path $extractDir "scripts\install.ps1"
    if (-not (Test-Path $extractedInstall)) {
        $sub = Get-ChildItem -Path $extractDir -Directory | Select-Object -First 1
        if ($sub) {
            $extractedInstall = Join-Path $sub.FullName "scripts\install.ps1"
        }
    }
    if (-not (Test-Path $extractedInstall)) {
        throw "Could not find scripts\install.ps1 inside downloaded release archive."
    }

    Write-Host "Installing $latestTag (preserving your settings)..." -ForegroundColor Cyan
    & $extractedInstall -Elevated

    Write-Host ""
    Write-Host "[OK] Updated to $latestTag successfully!" -ForegroundColor Green
} catch {
    Write-Host "[ERROR] Update failed: $($_.Exception.Message)" -ForegroundColor Red
    exit 1
} finally {
    if (Test-Path $tempDir) {
        Remove-Item -Path $tempDir -Recurse -Force -ErrorAction SilentlyContinue
    }
}
