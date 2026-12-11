# cron.ps1 start|stop: aciona o cronometro do jogo (a linha timer=... de bin\neo-live.txt; o jogo le a cada segundo).
param([Parameter(Mandatory)][ValidateSet('start','stop')][string]$Action)
$f = Join-Path $PSScriptRoot 'neo-live.txt'
$lines = @(); if (Test-Path $f) { $lines = @(Get-Content $f | Where-Object { $_ -notmatch '^\s*timer\s*=' }) }
$lines += "timer=${Action}:$([DateTimeOffset]::UtcNow.ToUnixTimeMilliseconds())"
Set-Content -Path $f -Value $lines -Encoding ASCII
Write-Host "Cronometro: $Action (o jogo le em ate 1 s)."
Start-Sleep -Seconds 2
