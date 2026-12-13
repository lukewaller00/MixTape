<#
.SYNOPSIS
    One-command APK installer and launcher for BurnDrop on a connected Google Pixel (or Android device/emulator) over ADB.

.DESCRIPTION
    Locates adb and the compiled BurnDrop APK, verifies a connected and authorized Android device,
    prints device metadata (model, Android version, API level, UWB capability), installs the APK
    with `adb install -r`, launches `com.burndrop.burndrop/.MainActivity`, and optionally streams
    filtered `adb logcat` output for crash/diagnostic monitoring.

.PARAMETER ApkPath
    Path to the APK to install. Defaults to `<repo>\build\app\outputs\flutter-apk\app-debug.apk`.

.PARAMETER DeviceSerial
    Optional adb device serial (required only if multiple Android devices are attached).

.PARAMETER Build
    Runs `flutter build apk --debug` before installing.

.PARAMETER GrantPermissions
    Passes `-g` to `adb install -r` to pre-grant runtime permissions (useful for automated smoke tests).

.PARAMETER ClearData
    Clears existing app data (`pm clear com.burndrop.burndrop`) prior to launch to test fresh-install onboarding.

.PARAMETER Logcat
    Streams filtered `adb logcat` output (BurnDrop / Flutter / Fatal errors) after launching the app.

.EXAMPLE
    .\scripts\install_pixel.ps1
    Installs and launches the pre-built debug APK on your plugged-in Google Pixel.

.EXAMPLE
    .\scripts\install_pixel.ps1 -Build -Logcat
    Rebuilds the debug APK, installs it, launches BurnDrop, and tails filtered logcat output.
#>
[CmdletBinding()]
param(
    [string]$ApkPath,
    [string]$DeviceSerial,
    [switch]$Build,
    [switch]$GrantPermissions,
    [switch]$ClearData,
    [switch]$Logcat
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$PackageName = 'com.burndrop.burndrop'
$ActivityName = 'com.burndrop.burndrop/.MainActivity'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path

if ([string]::IsNullOrWhiteSpace($ApkPath)) {
    $ApkPath = Join-Path $RepoRoot 'build\app\outputs\flutter-apk\app-debug.apk'
}

function Write-Step([string]$Message) {
    Write-Host "`n==> $Message" -ForegroundColor Cyan
}

function Resolve-AdbPath {
    $cmd = Get-Command adb -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }

    $sdkRoots = @($env:ANDROID_HOME, $env:ANDROID_SDK_ROOT)
    if (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $sdkRoots += (Join-Path $env:LOCALAPPDATA 'Android\Sdk')
    }

    foreach ($root in $sdkRoots) {
        if (-not [string]::IsNullOrWhiteSpace($root)) {
            $candidate = Join-Path $root 'platform-tools\adb.exe'
            if (Test-Path $candidate) { return $candidate }
        }
    }
    throw "Could not find adb.exe. Install Android SDK Platform-Tools or add platform-tools to PATH."
}

function Resolve-FlutterPath {
    $cmd = Get-Command flutter -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    if (Test-Path 'E:\flutter\bin\flutter.bat') { return 'E:\flutter\bin\flutter.bat' }
    throw "Could not find flutter on PATH."
}

$Adb = Resolve-AdbPath
Write-Host "BurnDrop Pixel Installer" -ForegroundColor White
Write-Host "  ADB : $Adb" -ForegroundColor DarkGray

if ($Build) {
    Write-Step "Building debug APK (flutter build apk --debug)..."
    $Flutter = Resolve-FlutterPath
    Push-Location $RepoRoot
    try {
        & $Flutter build apk --debug
        if ($LASTEXITCODE -ne 0) {
            throw "flutter build apk --debug failed with exit code $LASTEXITCODE."
        }
    } finally {
        Pop-Location
    }
}

if (-not (Test-Path $ApkPath)) {
    throw "APK not found at '$ApkPath'. Run 'flutter build apk --debug' or re-run this script with -Build."
}

$ApkInfo = Get-Item $ApkPath
$ApkSizeMB = [math]::Round($ApkInfo.Length / 1MB, 2)
$ApkSha256 = (Get-FileHash -Path $ApkInfo.FullName -Algorithm SHA256).Hash.ToLowerInvariant()

Write-Host "  APK : $($ApkInfo.FullName)" -ForegroundColor DarkGray
Write-Host "  Size: $ApkSizeMB MB ($($ApkInfo.Length) bytes)" -ForegroundColor DarkGray
Write-Host "  SHA256: $ApkSha256" -ForegroundColor DarkGray

Write-Step "Checking connected Android / Google Pixel devices..."
$RawDevices = & $Adb devices -l
if ($LASTEXITCODE -ne 0) {
    throw "adb devices failed with exit code $LASTEXITCODE."
}

$DeviceLines = $RawDevices | Where-Object { $_ -and ($_ -notmatch '^List of devices attached') -and ($_ -notmatch '^\*') }
if (-not $DeviceLines -or @($DeviceLines).Count -eq 0) {
    Write-Host "No Android devices detected via ADB." -ForegroundColor Yellow
    Write-Host @"
Pixel USB Debugging Checklist:
  1. Connect your Google Pixel to this PC using a data-capable USB-C cable.
  2. On the Pixel: Settings -> About phone -> tap 'Build number' 7 times to enable Developer options.
  3. Go to Settings -> System -> Developer options -> enable 'USB debugging'.
  4. Unlock your Pixel and tap 'Allow' on the 'Allow USB debugging?' RSA prompt.
  5. Re-run: .\scripts\install_pixel.ps1
"@ -ForegroundColor Gray
    exit 1
}

$ParsedDevices = foreach ($line in $DeviceLines) {
    $trimmed = $line.Trim()
    if ($trimmed -match '^(\S+)\s+(\S+)(.*)$') {
        $serial = $Matches[1]
        $state = $Matches[2]
        $meta = $Matches[3].Trim()
        $model = ''
        if ($meta -match 'model:(\S+)') { $model = $Matches[1] }
        [PSCustomObject]@{
            Serial = $serial
            State  = $state
            Model  = $model
            Raw    = $trimmed
        }
    }
}

$Unauthorized = @($ParsedDevices | Where-Object { $_.State -eq 'unauthorized' })
if ($Unauthorized.Count -gt 0) {
    Write-Host "Found unauthorized device(s): $($Unauthorized.Serial -join ', ')" -ForegroundColor Yellow
    Write-Host "Unlock your Google Pixel and tap 'Allow' on the USB Debugging RSA authorization prompt, then re-run." -ForegroundColor Yellow
}

$ReadyDevices = @($ParsedDevices | Where-Object { $_.State -eq 'device' })
if ($ReadyDevices.Count -eq 0) {
    throw "No authorized online devices found. Current adb output:`n$($DeviceLines -join "`n")"
}

$TargetDevice = $null
if (-not [string]::IsNullOrWhiteSpace($DeviceSerial)) {
    $TargetDevice = $ReadyDevices | Where-Object { $_.Serial -eq $DeviceSerial } | Select-Object -First 1
    if (-not $TargetDevice) {
        throw "Requested device serial '$DeviceSerial' is not online. Available: $($ReadyDevices.Serial -join ', ')"
    }
} elseif ($ReadyDevices.Count -eq 1) {
    $TargetDevice = $ReadyDevices[0]
} else {
    $PixelDevices = @($ReadyDevices | Where-Object { $_.Model -match 'Pixel' })
    if ($PixelDevices.Count -eq 1) {
        $TargetDevice = $PixelDevices[0]
        Write-Host "Multiple devices attached; auto-selected Google Pixel: $($TargetDevice.Serial) ($($TargetDevice.Model))" -ForegroundColor Yellow
    } else {
        Write-Host "Multiple Android devices are attached:" -ForegroundColor Yellow
        $ReadyDevices | ForEach-Object { Write-Host "  - $($_.Serial) ($($_.Model))" }
        throw "Specify a target device with -DeviceSerial <serial>."
    }
}

$Serial = $TargetDevice.Serial
$Model = (& $Adb -s $Serial shell getprop ro.product.model).Trim()
$AndroidVer = (& $Adb -s $Serial shell getprop ro.build.version.release).Trim()
$SdkLevel = (& $Adb -s $Serial shell getprop ro.build.version.sdk).Trim()
$HasUwb = ((& $Adb -s $Serial shell pm has-feature android.hardware.uwb 2>$null) -join '').Trim()

Write-Host "  Target  : $Model ($Serial)" -ForegroundColor Green
Write-Host "  Android : $AndroidVer (API $SdkLevel)" -ForegroundColor Green
Write-Host "  UWB HW  : $(if ($HasUwb -eq 'true') { 'Supported (Tier 1 UWB available)' } else { 'Not reported (Tier 2 BLE RSSI + Radar/QR active)' })" -ForegroundColor Green

$SdkInt = 0
if ([int]::TryParse($SdkLevel, [ref]$SdkInt) -and $SdkInt -lt 26) {
    throw "Device API level ($SdkLevel) is below BurnDrop's minimum supported Android API 26 (Android 8.0)."
}

Write-Step "Installing BurnDrop APK onto $Model..."
$InstallArgs = @('-s', $Serial, 'install', '-r')
if ($GrantPermissions) {
    $InstallArgs += '-g'
}
$InstallArgs += $ApkInfo.FullName

& $Adb @InstallArgs
if ($LASTEXITCODE -ne 0) {
    throw "adb install failed with exit code $LASTEXITCODE."
}

if ($ClearData) {
    Write-Step "Clearing app data for fresh-install state..."
    & $Adb -s $Serial shell pm clear $PackageName | Out-Null
}

if ($Logcat) {
    & $Adb -s $Serial logcat -c
}

Write-Step "Launching $ActivityName..."
$StartOut = & $Adb -s $Serial shell am start -W -n $ActivityName
if ($LASTEXITCODE -ne 0) {
    throw "Failed to launch $ActivityName.`n$($StartOut -join "`n")"
}
$StartOut | ForEach-Object { Write-Host "  $_" -ForegroundColor DarkGray }

Start-Sleep -Seconds 1
$AppPid = ((& $Adb -s $Serial shell pidof $PackageName 2>$null) -join '').Trim()
if (-not [string]::IsNullOrWhiteSpace($AppPid)) {
    Write-Host "`nBurnDrop is running on $Model (PID: $AppPid)!" -ForegroundColor Green
} else {
    Write-Host "`nLaunch command succeeded, but process PID was not detected yet. Check -Logcat if the app did not appear." -ForegroundColor Yellow
}

Write-Host @"

Quick Pixel Verification Flow:
  1. Tap 'Load Sample Albums' on the empty CD Shelf to synthesize 4 playable WAV albums + cover art.
  2. Scroll the A-Z Spine Scrubber (Analog Drift -> Bjorkholm Trio -> The Midnight Press -> Zero Signal).
  3. Open Settings (gear icon) and toggle 'Ignore leading "The "' to watch 'The Midnight Press' move M <-> T.
  4. Tap any album and play a track to test the mini-player, spinning-disc Now Playing screen, and lock-screen MediaSession.
  5. Tap 'Burn Copy' (or 'Receive CD' on the home shelf) to test proximity lock-on, Nearby Radar, and Burn Code (QR).
"@ -ForegroundColor Gray

if ($Logcat) {
    Write-Step "Streaming filtered logcat (Ctrl+C to stop)..."
    & $Adb -s $Serial logcat -v time AndroidRuntime:E flutter:V BurnTransportPlugin:V BurnBleTransport:V BurnTransferFGS:V BurnMdns:V BurnOffGridP2p:V BurnProximity:V *:S
}
