param([ValidateSet('start','stop','status','aim','preview','read-card','calibrate-tray','calibrate-tray-led-off')][string]$Action = 'start')
$ErrorActionPreference = 'Stop'
$base = Join-Path $env:LOCALAPPDATA 'EcoCycle\smart-bin-station'
$config = Join-Path $base 'private\station.json'
$entry = Join-Path $PSScriptRoot 'station.py'
$pidFile = Join-Path $base 'worker.pid'
$log = Join-Path $base 'station.log'

if (!(Test-Path -LiteralPath $config -PathType Leaf)) {
    if ($Action -in 'stop','status') {
        Write-Output 'Station stopped. Run Station.cmd to set up this PC.'
        return
    }
    Write-Host 'First use on this PC. Starting Smart Bin setup.'
    & (Join-Path $PSScriptRoot 'Setup.ps1')
    if (!(Test-Path -LiteralPath $config -PathType Leaf)) { throw 'Setup did not save a station configuration.' }
}
$settings = Get-Content -Raw -LiteralPath $config | ConvertFrom-Json
$stopFile = $settings.stop_file
if (!$stopFile -or ![IO.Path]::IsPathRooted($stopFile)) { throw 'Set an absolute stop_file in the station config.' }
$previewFile = $stopFile + '.preview'
$running = $null
if (Test-Path -LiteralPath $pidFile) {
    $workerId = 0
    if ([int]::TryParse((Get-Content -Raw -LiteralPath $pidFile).Trim(), [ref]$workerId)) {
        $processInfo = Get-CimInstance Win32_Process -Filter "ProcessId=$workerId" -ErrorAction SilentlyContinue
        if ($processInfo -and $processInfo.CommandLine -and
            $processInfo.CommandLine -match '[\\/]station\.py"?(?:\s|$)' -and
            $processInfo.CommandLine.IndexOf($config,[StringComparison]::OrdinalIgnoreCase) -ge 0) {
            $running = Get-Process -Id $workerId -ErrorAction SilentlyContinue
        }
    }
}
if ($Action -eq 'status') {
    if ($running) { Write-Output "Station running (PID $($running.Id))" } else { Write-Output 'Station stopped' }
    if (Test-Path -LiteralPath $log) { Get-Content -Tail 8 -LiteralPath $log }
    return
}
if ($Action -eq 'start' -and $running) { Write-Output "Station already running (PID $($running.Id))"; return }
if ($Action -notin 'stop','aim') {
    $python = & (Join-Path $PSScriptRoot 'Resolve-StationPython.ps1') -Install
}
if ($Action -eq 'preview') {
    if ($running) { throw 'Run Station.cmd stop before previewing both cameras.' }
    & $python $entry --config $config --preview
    if ($LASTEXITCODE -ne 0) { throw 'Camera preview failed. Check the camera indices in Setup.cmd and close other camera apps.' }
    return
}
if ($Action -in 'calibrate-tray','calibrate-tray-led-off') {
    $calibrationArgs = @()
    if ($Action -eq 'calibrate-tray-led-off') {
        Write-Host 'Keep the camera and tray in the same position as your saved calibration.'
        if ((Read-Host 'Station idle, tray empty, and hands clear? Type EMPTY') -cne 'EMPTY') {
            Write-Host 'Calibration cancelled.'
            return
        }
        $calibrationArgs = @('--ambient-only','--confirmed-empty')
    }
    if ($running) { & $PSCommandPath stop }
    try {
        & $python (Join-Path $PSScriptRoot 'tray_check.py') --config $config @calibrationArgs
        $calibrationResult = $LASTEXITCODE
    } finally {
        if ($running) { & $PSCommandPath start }
    }
    if ($calibrationResult -ne 0) {
        if ($Action -eq 'calibrate-tray-led-off') {
            Write-Host 'LED-off reference was not saved. Any existing calibration is still available.'
        } else {
            Write-Host 'Empty tray calibration was not saved.'
        }
        exit $calibrationResult
    }
    return
}
if ($Action -eq 'read-card') {
    if ($running) { & $PSCommandPath stop }
    try {
        $serialPort = if ($settings.port) { $settings.port } else { 'COM7' }
        & $python $entry --read-card --port $serialPort
        if ($LASTEXITCODE -ne 0) { throw 'No card was read. Check the reader and try again.' }
    } finally {
        if ($running) { & $PSCommandPath start }
    }
    return
}
if ($Action -eq 'aim') {
    if (!$running) { & $PSCommandPath start }
    [IO.File]::WriteAllText($previewFile, 'preview')
    Write-Output 'Opening the front camera on this computer. Press Q in the camera window to close it.'
    return
}
if ($Action -eq 'stop') {
    if (!$running) { Write-Output 'Station already stopped'; return }
    [IO.File]::WriteAllText($stopFile, 'stop')
    if (!$running.WaitForExit(30000)) { throw 'Stop requested. Allow the current tray action to finish, then check status.' }
    Write-Output 'Station stopped'
    return
}
if (Test-Path -LiteralPath $stopFile) { Remove-Item -LiteralPath $stopFile }
if (Test-Path -LiteralPath $previewFile) { Remove-Item -LiteralPath $previewFile }
$worker = Start-Process -FilePath $python -ArgumentList @('-u',"`"$entry`"",'--config',"`"$config`"") -WindowStyle Hidden -PassThru -RedirectStandardError $log -RedirectStandardOutput (Join-Path $base 'stdout.log')
[IO.File]::WriteAllText($pidFile, [string]$worker.Id)
if ($worker.WaitForExit(1500)) { throw "Station could not stay running. Check $log" }
Write-Output "Station started (PID $($worker.Id)). Log: $log"
