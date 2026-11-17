param([Parameter(Mandatory=$true)][string]$ProjectRef)
$ErrorActionPreference = 'Stop'
$projectRoot = Split-Path $PSScriptRoot -Parent
$fontRoot = Join-Path $projectRoot 'supabase/functions/_shared/pdf/fonts'
$manifestFile = Join-Path $projectRoot 'supabase/functions/_shared/pdf/font_manifest.ts'
$manifestText = Get-Content -LiteralPath $manifestFile -Raw
Push-Location -LiteralPath $projectRoot
try {
foreach ($fontName in @('Regular','Semibold','CJK')) {
  $source = "./supabase/functions/_shared/pdf/fonts/EcoDocument-$fontName.ttf"
  $digest = (Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash.ToLowerInvariant()
  if (-not $manifestText.Contains($digest)) { throw "Font manifest does not match $fontName. Rebuild fonts first." }
  $target = "ss:///ecocycle-document-assets/fonts/EcoDocument-$fontName-$($digest.Substring(0,12)).ttf"
  & npx --yes supabase@3.0.0 storage cp $source $target "--remote=$ProjectRef" --content-type font/ttf --cache-control 'max-age=31536000, immutable' --experimental --yes
  if ($LASTEXITCODE -ne 0) { throw "Upload failed: $fontName" }
}
foreach ($license in @('OFL-NotoSans.txt','OFL-NotoSansSC.txt','README.txt')) {
  & npx --yes supabase@3.0.0 storage cp "./supabase/functions/_shared/pdf/fonts/$license" "ss:///ecocycle-document-assets/fonts/$license" "--remote=$ProjectRef" --content-type text/plain --experimental --yes
  if ($LASTEXITCODE -ne 0) { throw "Upload failed: $license" }
}
} finally { Pop-Location }
