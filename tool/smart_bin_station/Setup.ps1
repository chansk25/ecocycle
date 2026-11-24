param(
    [string]$SourceConfig,
    [string]$Port,
    [Nullable[int]]$Front,
    [Nullable[int]]$Inner,
    [switch]$NonInteractive,
    [switch]$CopyForTeammate
)
$ErrorActionPreference = 'Stop'
$base = Join-Path $env:LOCALAPPDATA 'EcoCycle\smart-bin-station'
$privateDir = Join-Path $base 'private'
$destination = Join-Path $privateDir 'station.json'
$setupPrefix = 'EcoCycle-Station-v1:'

function Read-Config([string]$Path) {
    try {
        $data = Get-Content -LiteralPath $Path -Raw -Encoding UTF8 | ConvertFrom-Json
    } catch {
        throw 'Could not read the selected configuration. Select the original private station.json file.'
    }
    if ($data -isnot [pscustomobject] -or !$data.device_token -or !$data.url) {
        throw 'The selected file is missing its bin credential or server address.'
    }
    return $data
}

if ($CopyForTeammate) {
    if (!(Test-Path -LiteralPath $destination -PathType Leaf)) {
        throw 'Run CopyStationSetup.cmd on the computer already configured for this bin.'
    }
    $source = Read-Config $destination
    $transfer = $source | Select-Object url,device_token,empty_cm,full_cm,front,inner
    Add-Type -AssemblyName System.Windows.Forms
    $data = New-Object System.Windows.Forms.DataObject
    $data.SetText($setupPrefix + ($transfer | ConvertTo-Json -Compress))
    $data.SetData('ExcludeClipboardContentFromMonitorProcessing', $false, '1')
    [System.Windows.Forms.Clipboard]::SetDataObject($data, $true, 5, 150)
    Write-Host 'Copied the station setup text. Share it privately with the teammate operating this bin.'
    Write-Host 'It contains the reusable bin credential. Keep it out of Git and public/team channels.'
    return
}

function Read-TransferredConfig {
    $secretText = Read-Host 'Paste the private setup text and press Enter (or press Enter alone to select station.json)' -AsSecureString
    if (!$secretText.Length) { $secretText.Dispose(); return }
    $buffer = [IntPtr]::Zero
    try {
        $buffer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secretText)
        $plain = [Runtime.InteropServices.Marshal]::PtrToStringBSTR($buffer).Trim()
        if (!$plain.StartsWith($setupPrefix, [StringComparison]::Ordinal)) { throw 'Invalid prefix' }
        $decoded = ConvertFrom-Json -InputObject $plain.Substring($setupPrefix.Length)
        if ($decoded -isnot [pscustomobject] -or $decoded.device_token -isnot [string] -or
            $decoded.url -isnot [string] -or !$decoded.device_token -or !$decoded.url) { throw 'Invalid configuration' }
        return $decoded | Select-Object url,device_token,empty_cm,full_cm,front,inner
    } catch {
        throw 'Invalid setup text. Copy the full line with CopyStationSetup.cmd on the configured computer.'
    } finally {
        if ($buffer -ne [IntPtr]::Zero) { [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($buffer) }
        $secretText.Dispose()
    }
}

function Select-ConfigFile {
    Add-Type -AssemblyName System.Windows.Forms
    $dialog = New-Object System.Windows.Forms.OpenFileDialog
    $dialog.Title = 'Select the original bin computer''s private station.json'
    $dialog.Filter = 'Station configuration (*.json)|*.json'
    try {
        if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) {
            throw 'Setup cancelled. No settings were saved.'
        }
        return Read-Config $dialog.FileName
    } finally { $dialog.Dispose() }
}

function Get-Setting([string]$Name, $Supplied, $Default) {
    if ($null -ne $Supplied -and "$Supplied" -ne '') { return $Supplied }
    if (!$NonInteractive) {
        $choice = Read-Host "$Name [$Default]"
        if ($choice.Trim()) { return $choice.Trim() }
    }
    return $Default
}

$pidFile = Join-Path $base 'worker.pid'
if (Test-Path -LiteralPath $pidFile -PathType Leaf) {
    $workerId = 0
    if ([int]::TryParse((Get-Content -LiteralPath $pidFile -Raw).Trim(), [ref]$workerId) -and $workerId -gt 0) {
        $worker = Get-CimInstance Win32_Process -Filter "ProcessId=$workerId"
        if ($worker -and $worker.CommandLine -like '*station.py*' -and
            $worker.CommandLine.IndexOf($destination, [StringComparison]::OrdinalIgnoreCase) -ge 0) {
            throw 'The bin station is running. Run Station.cmd stop on this PC, then run Setup.cmd again.'
        }
    }
}

$existing = if (Test-Path -LiteralPath $destination -PathType Leaf) { Read-Config $destination }
if ($SourceConfig) {
    $settings = Read-Config $SourceConfig
} elseif ($existing) {
    $settings = $existing
} else {
    if ($NonInteractive) { throw 'Provide -SourceConfig with the original private station.json file.' }
    $settings = Read-TransferredConfig
    if (!$settings) { $settings = Select-ConfigFile }
}
if ($existing -and ($settings.device_token -cne $existing.device_token -or
    $settings.url.TrimEnd('/') -ine $existing.url.TrimEnd('/'))) {
    throw 'This PC already has a different station credential or server. The existing configuration was preserved.'
}

$ports = @([System.IO.Ports.SerialPort]::GetPortNames() | Sort-Object)
if ($ports.Count) { Write-Host ('COM ports detected: ' + ($ports -join ', ')) }
else { Write-Host 'No COM port is visible yet. Connect the ESP32 by USB and check Device Manager before starting.' }
$defaultPort = if ($ports.Count -eq 1) { $ports[0] } elseif ($settings.port) { $settings.port } else { 'COM7' }
$portChoice = [string](Get-Setting 'ESP32 port' $Port $defaultPort)
if ($portChoice -notmatch '^COM[1-9][0-9]*$') { throw 'Enter an ESP32 port name such as COM7.' }
$frontDefault = if ($null -eq $settings.front) { 2 } else { $settings.front }
$innerDefault = if ($null -eq $settings.inner) { 0 } else { $settings.inner }
$frontChoice = Get-Setting 'Outside QR camera index' $Front $frontDefault
$innerChoice = Get-Setting 'Inside tray camera index' $Inner $innerDefault
$frontIndex = 0
$innerIndex = 0
if (![int]::TryParse("$frontChoice", [ref]$frontIndex) -or ![int]::TryParse("$innerChoice", [ref]$innerIndex) -or
    $frontIndex -lt 0 -or $innerIndex -lt 0 -or $frontIndex -eq $innerIndex) {
    throw 'Enter two different nonnegative camera indices (for example outside 2, inside 0).'
}
$settings | Add-Member NoteProperty port $portChoice.ToUpperInvariant() -Force
$settings | Add-Member NoteProperty front $frontIndex -Force
$settings | Add-Member NoteProperty inner $innerIndex -Force
$settings | Add-Member NoteProperty stop_file (Join-Path $base 'stop.request') -Force

# Validate the exact candidate with the station's normal parser before committing it.
$python = & (Join-Path $PSScriptRoot 'Resolve-StationPython.ps1') -Install
[IO.Directory]::CreateDirectory($privateDir) | Out-Null
$candidate = Join-Path $privateDir ([Guid]::NewGuid().ToString('N') + '.tmp')
$check = @'
import os, sys
from station import parse_settings
for key in ('ECOCYCLE_DEVICE_TOKEN', 'ECOCYCLE_SUPABASE_URL'):
    os.environ.pop(key, None)
parse_settings(['--config', sys.argv[1]])
import cv2, numpy, onnxruntime, serial, zxingcpp
os.replace(sys.argv[1], sys.argv[2])
'@
try {
    [IO.File]::WriteAllText($candidate, ($settings | ConvertTo-Json -Depth 16), [Text.UTF8Encoding]::new($false))
    Push-Location -LiteralPath $PSScriptRoot
    try {
        & $python -B -c $check $candidate $destination
        if ($LASTEXITCODE -ne 0) { throw 'Station configuration or runtime check failed. See the message above.' }
    } finally { Pop-Location }
} finally {
    if (Test-Path -LiteralPath $candidate) { Remove-Item -LiteralPath $candidate }
}
Write-Host "Saved this PC's station settings for $($settings.port) (outside camera $frontIndex, inside camera $innerIndex)."
Write-Host 'Station.cmd starts the bin. Station.cmd status shows its latest readings.'
Write-Host 'To check cameras, stop the station and run Station.cmd preview. Tab switches cameras and Q exits.'
