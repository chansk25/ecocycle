param([ValidateSet('start','stop','status','aim','read-card','calibrate-tray')][string]$Action = 'start')
$ErrorActionPreference = 'Stop'
$base = Join-Path $env:LOCALAPPDATA 'EcoCycle\smart-bin-station'
$config = Join-Path $base 'private\station.json'
$python = Join-Path $base 'venv\Scripts\python.exe'
$entry = Join-Path $PSScriptRoot 'station.py'
$pidFile = Join-Path $base 'worker.pid'
$log = Join-Path $base 'station.log'

if (!(Test-Path -LiteralPath $config)) { throw "Create the private station config first: $config" }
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
            $processInfo.CommandLine.Contains($entry) -and $processInfo.CommandLine.Contains($config)) {
            $running = Get-Process -Id $workerId -ErrorAction SilentlyContinue
        }
    }
}
if ($Action -eq 'status') {
    if ($running) { Write-Output "Station running (PID $($running.Id))" } else { Write-Output 'Station stopped' }
    if (Test-Path -LiteralPath $log) { Get-Content -Tail 8 -LiteralPath $log }
    return
}
if ($Action -eq 'calibrate-tray') {
    if ($running) { & $PSCommandPath stop }
    try {
        & $python (Join-Path $PSScriptRoot 'tray_check.py') --config $config
        if ($LASTEXITCODE -ne 0) { throw 'Empty tray calibration was not saved.' }
    } finally {
        if ($running) { & $PSCommandPath start }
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
if ($running) { Write-Output "Station already running (PID $($running.Id))"; return }
if (!(Test-Path -LiteralPath $python)) { throw "Install the station Python environment first: $python" }
if (Test-Path -LiteralPath $stopFile) { Remove-Item -LiteralPath $stopFile }
if (Test-Path -LiteralPath $previewFile) { Remove-Item -LiteralPath $previewFile }
$worker = Start-Process -FilePath $python -ArgumentList @('-u',"`"$entry`"",'--config',"`"$config`"") -WindowStyle Hidden -PassThru -RedirectStandardError $log -RedirectStandardOutput (Join-Path $base 'stdout.log')
[IO.File]::WriteAllText($pidFile, [string]$worker.Id)
if ($worker.WaitForExit(1500)) { throw "Station could not stay running. Check $log" }
Write-Output "Station started (PID $($worker.Id)). Log: $log"
