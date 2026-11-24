# Prints only the usable interpreter path to the output stream. First-time setup is opt-in.
param([switch]$Install)
$ErrorActionPreference = 'Stop'
$base = Join-Path $env:LOCALAPPDATA 'EcoCycle\smart-bin-station'
$requirements = Join-Path $PSScriptRoot 'requirements-win-x64.lock'
$bundled = Join-Path $PSScriptRoot 'runtime\python.exe'
$legacy = Join-Path $base 'venv\Scripts\python.exe'

function Get-StationHash([string]$File, [switch]$TextFile) {
    $sha = [Security.Cryptography.SHA256]::Create()
    try {
        if ($TextFile) {
            # git clone and git archive may use different newlines for the same wheel lock.
            $content = [IO.File]::ReadAllText($File).Replace("`r`n", "`n")
            $bytes = $sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($content))
        } else {
            $stream = [IO.File]::OpenRead($File)
            try { $bytes = $sha.ComputeHash($stream) } finally { $stream.Dispose() }
        }
        return [BitConverter]::ToString($bytes).Replace('-', '')
    } finally { $sha.Dispose() }
}

function Test-Interpreter([string]$File) {
    if (!(Test-Path -LiteralPath $File -PathType Leaf)) { return $false }
    try {
        & $File -I -B -c 'import sys, serial, cv2, numpy, zxingcpp, onnxruntime; assert sys.version_info >= (3,11) and sys.maxsize > 2**32' 2>$null
        return ($LASTEXITCODE -eq 0)
    } catch {
        return $false
    }
}

foreach ($python in @($bundled, $legacy)) {
    if (Test-Interpreter $python) { return $python }
}
$lockHash = (Get-StationHash $requirements -TextFile).Substring(0,12)
$environment = Join-Path $base "runtimes\py311-$lockHash"
$python = Join-Path $environment 'Scripts\python.exe'
$ready = Join-Path $environment 'station.ready'
if ((Test-Path -LiteralPath $ready) -and (Test-Interpreter $python)) { return $python }
if (!$Install) { return }

$arch = if ($env:PROCESSOR_ARCHITEW6432) { $env:PROCESSOR_ARCHITEW6432 } else { $env:PROCESSOR_ARCHITECTURE }
if ($arch -ne 'AMD64') { throw 'Automatic station setup requires an x64 Windows PC.' }
[IO.Directory]::CreateDirectory($base) | Out-Null
try {
    $installLock = [IO.File]::Open((Join-Path $base 'bootstrap.lock'), 'OpenOrCreate', 'Write', 'None')
} catch [IO.IOException] {
    throw 'Another setup is already preparing this station. Wait for that window to finish and try again.'
}
$tag = [Guid]::NewGuid().ToString('N')
$zip = Join-Path $base "uv-$tag.zip"
$uv = Join-Path $base "uv-$tag.exe"
try {
    # uv carries a checksummed Python release manifest. All wheels are checked against the repo lock.
    $ProgressPreference = 'SilentlyContinue'
    Write-Host 'Preparing Python and the webcam/AI libraries for this Windows account. First startup requires internet.'
    $url = 'https://github.com/astral-sh/uv/releases/download/0.13.9/uv-x86_64-pc-windows-msvc.zip'
    [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
    Invoke-WebRequest -UseBasicParsing -Uri $url -OutFile $zip
    $expected = 'edd61f7f5728a56cc62455386661860bdfc7bab65872f39b0c25bdcc1d8e1beb'
    if ((Get-StationHash $zip) -ne $expected) { throw 'uv download checksum mismatch.' }
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $archive = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
        [IO.Compression.ZipFileExtensions]::ExtractToFile($archive.GetEntry('uv.exe'), $uv)
    } finally { $archive.Dispose() }

    $pythonHome = Join-Path $base 'python'
    & $uv python install 3.11.15 --install-dir $pythonHome --no-bin --no-registry --no-config --no-progress | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Could not download the station Python runtime from GitHub. Reconnect and run Station.cmd again.' }
    $basePython = Join-Path $pythonHome 'cpython-3.11.15-windows-x86_64-none\python.exe'
    & $uv venv $environment --python $basePython --no-project --allow-existing --no-python-downloads --no-config --no-progress | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Could not create the station Python environment.' }
    & $uv pip sync $requirements --python $python --require-hashes --only-binary ':all:' --default-index 'https://pypi.org/simple' --no-config --no-progress | Out-Host
    if ($LASTEXITCODE -ne 0) { throw 'Could not install the checked station wheels. Check the connection to PyPI and run Station.cmd again.' }
    if (!(Test-Interpreter $python)) {
        throw 'Native libraries could not load. Install the Microsoft Visual C++ x64 Redistributable (https://aka.ms/vs/17/release/vc_redist.x64.exe), then run Station.cmd again.'
    }
    [IO.File]::WriteAllText($ready, $lockHash)
    return $python
} finally {
    foreach ($temporaryFile in @($uv, $zip)) {
        if (Test-Path -LiteralPath $temporaryFile -PathType Leaf) { Remove-Item -LiteralPath $temporaryFile -Force }
    }
    $installLock.Dispose()
}
