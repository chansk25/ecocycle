param(
  [Parameter(Mandatory=$true)][string]$SupabaseCli,
  [string]$ProjectRef = 'knhzluuoldxpvipzdmdr',
  [switch]$SendOwnerTest
)
$ErrorActionPreference = 'Stop'
if ($ProjectRef -notmatch '^[a-z]{20}$') { throw 'Invalid project reference.' }
$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot '../..')).Path
$resultDir = Join-Path $PSScriptRoot 'results'
New-Item -ItemType Directory -Force -Path $resultDir | Out-Null
$runId = [guid]::NewGuid().ToString('N')
$envFile = Join-Path $resultDir "$runId-worker.env"
$sqlFile = Join-Path $resultDir "$runId-worker.sql"
$workerBytes = New-Object byte[] 32
$rng = [Security.Cryptography.RandomNumberGenerator]::Create()
$rng.GetBytes($workerBytes)
$rng.Dispose()
$workerKey = [Convert]::ToHexString($workerBytes).ToLowerInvariant()
try {
  "NOTIFICATION_WORKER_KEY=$workerKey" | Set-Content -LiteralPath $envFile -Encoding utf8
  $cliOutput = & $SupabaseCli secrets set --project-ref $ProjectRef --env-file $envFile 2>&1
  if ($LASTEXITCODE -ne 0) { throw 'Worker Edge secret could not be configured.' }
  @"
do `$`$ declare existing uuid; begin
  select id into existing from vault.secrets where name='ecocycle_notification_worker_key';
  if existing is null then
    perform vault.create_secret('$workerKey','ecocycle_notification_worker_key','EcoCycle scheduled notification worker');
  else
    perform vault.update_secret(existing,'$workerKey','ecocycle_notification_worker_key','EcoCycle scheduled notification worker');
  end if;
end `$`$;
select 'Worker authentication configured' as result;
"@ | Set-Content -LiteralPath $sqlFile -Encoding utf8
  $cliOutput = & $SupabaseCli db query --linked --project-ref $ProjectRef --file $sqlFile 2>&1
  if ($LASTEXITCODE -ne 0) { throw 'Worker Vault secret could not be configured.' }
  $cliOutput = & $SupabaseCli db query --linked --project-ref $ProjectRef --file (Join-Path $repoRoot 'supabase/notification_email_schedule.sql') 2>&1
  if ($LASTEXITCODE -ne 0) { throw 'Email schedule could not be installed. Check cron and pg_net extensions.' }
  Write-Output 'Worker authentication and one-minute schedule installed.'
  if ($SendOwnerTest) {
    @'
insert into public.notification(recipient_id,category,event_key,title,body)
select a.user_id,'announcement','email_test','EcoCycle business email test',
 'EcoCycle business notifications are connected. Booking and order emails are now queued separately from Auth OTP emails. This test does not change any booking or order.'
from public.admin a join public.profiles p on p.id=a.user_id
where a.admin_role='owner' and a.status='active' and p.status='active';
select 'Owner test queued' as result;
'@ | Set-Content -LiteralPath $sqlFile -Encoding utf8
    $cliOutput = & $SupabaseCli db query --linked --project-ref $ProjectRef --file $sqlFile 2>&1
    if ($LASTEXITCODE -ne 0) { throw 'Owner test notification could not be queued.' }
    $reply = Invoke-RestMethod -Uri "https://$ProjectRef.supabase.co/functions/v1/notification-email" -Method Post -ContentType 'application/json' -Headers @{ 'x-notification-worker-key' = $workerKey } -Body '{}' -TimeoutSec 110
    $reply | ConvertTo-Json -Depth 5
  }
} finally {
  # Only remove the two exact task-created files; never remove a directory.
  foreach ($taskFile in @($envFile,$sqlFile)) {
    if (Test-Path -LiteralPath $taskFile) { Remove-Item -LiteralPath $taskFile -Force }
  }
  $workerKey = $null
  $cliOutput = $null
}
