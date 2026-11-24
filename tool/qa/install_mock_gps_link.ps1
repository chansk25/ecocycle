param([switch]$SkipBuild, [switch]$Uninstall)
$ErrorActionPreference = 'Stop'
$repository = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$handler = Join-Path $PSScriptRoot 'browser_gps/launch_link.mjs'
$registryPath = 'HKCU:\Software\Classes\ecocycle-mock-gps'
$nodeCommand = Get-Command node -ErrorAction SilentlyContinue
$nodePath = if ($nodeCommand) { $nodeCommand.Source } else { 'C:\Program Files\nodejs\node.exe' }
if (-not (Test-Path -LiteralPath $nodePath)) { throw 'Install Node.js 22 or newer first.' }
if ([int]((& $nodePath --version).TrimStart('v').Split('.')[0]) -lt 22) { throw 'Node.js 22 or newer is required.' }
$command = '"' + $nodePath + '" "' + $handler + '" "%1"'
if (Test-Path -LiteralPath $registryPath) {
  $previous = (Get-Item -LiteralPath "$registryPath\shell\open\command").GetValue('')
  if ($previous -ne $command) { throw 'Another installation owns this URL handler. It has not been changed.' }
}
if ($Uninstall) {
  if (Test-Path -LiteralPath $registryPath) { Remove-Item -LiteralPath $registryPath -Recurse }
  Write-Host 'Removed only the EcoCycle Mock GPS link handler.'
  exit
}
$webRoot = 'F:\StudioProjects1\EcoCycle_Local_Artifacts\browser-gps-2026-11-24\web'
if (-not $SkipBuild) {
  $flutterRoot = Join-Path $env:USERPROFILE 'flutter'
  $dart = Join-Path $flutterRoot 'bin/cache/dart-sdk/bin/dart.exe'
  $snapshot = Join-Path $flutterRoot 'bin/cache/flutter_tools.snapshot'
  if (-not (Test-Path -LiteralPath $snapshot)) { throw 'Flutter was not found in your user folder. Prepare the external preview build, then use -SkipBuild.' }
  Push-Location $repository
  try {
    & $dart $snapshot build web --release --target tool/qa/navigation_demo_preview.dart --base-href /app/ --output $webRoot
    if ($LASTEXITCODE -ne 0) { throw 'The demo website build failed. No URL handler was installed.' }
  } finally { Pop-Location }
}
if (-not (Test-Path -LiteralPath (Join-Path $webRoot 'index.html'))) { throw 'The demo website build is missing.' }
New-Item -Path "$registryPath\shell\open\command" -Force | Out-Null
Set-Item -LiteralPath $registryPath -Value 'URL:EcoCycle Mock GPS'
New-ItemProperty -LiteralPath $registryPath -Name 'URL Protocol' -Value '' -PropertyType String -Force | Out-Null
Set-Item -LiteralPath "$registryPath\shell\open\command" -Value $command
Write-Host 'Ready. Click Mock GPS demo in EcoCycle; it starts the service and opens the selected bin website.'
