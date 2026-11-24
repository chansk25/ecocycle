param(
  [int]$Port = 49675,
  [string]$OutputDirectory = 'F:/StudioProjects1/EcoCycle_Local_Artifacts/browser-gps-2026-11-24',
  [string]$AppUrl = '',
  [switch]$BuildPreview,
  [switch]$SkipBuild
)
$ErrorActionPreference = 'Stop'
$repository = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$destination = [System.IO.Path]::GetFullPath($OutputDirectory)
if ($destination.StartsWith($repository.TrimEnd('\') + '\', [System.StringComparison]::OrdinalIgnoreCase) -or $destination -eq $repository) {
  throw 'Preview builds must be outside the repository. Choose the EcoCycle_Local_Artifacts folder.'
}
$webRoot = Join-Path $destination 'web'
$nodeCommand = Get-Command node -ErrorAction SilentlyContinue
$nodePath = if ($nodeCommand) { $nodeCommand.Source } else { 'C:/Program Files/nodejs/node.exe' }
if (-not (Test-Path -LiteralPath $nodePath)) { throw 'Node.js 22 or newer is required.' }
$majorVersion = [int]((& $nodePath --version).TrimStart('v').Split('.')[0])
if ($majorVersion -lt 22) { throw 'Update Node.js to version 22 or newer for the built-in WebSocket client.' }
Push-Location $repository
try {
  if ($BuildPreview -and -not $SkipBuild) {
    New-Item -ItemType Directory -Path $destination -Force | Out-Null
    flutter build web --release --target tool/qa/navigation_demo_preview.dart --base-href /app/ --output $webRoot
    if ($LASTEXITCODE -ne 0) { throw 'Flutter preview build failed.' }
  }
  Write-Host 'Keep this window open. Paste your EcoCycle app address in the test browser.'
  $serverArguments = @('--port', $Port, '--web-root', $webRoot)
  if ($AppUrl) { $serverArguments += @('--app-url', $AppUrl) }
  & $nodePath (Join-Path $PSScriptRoot 'browser_gps/server.mjs') @serverArguments
} finally { Pop-Location }
