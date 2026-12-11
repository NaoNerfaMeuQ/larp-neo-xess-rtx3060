# Registra clocks, energia, temperatura e uso da GPU (nvidia-smi) e da CPU enquanto larp.exe roda.
# Iniciado em segundo plano por series-s.cmd. Grava logs\gpu-monitor-<data>.csv, uma linha a cada 2 s.
# So le contadores do sistema: nao altera nada no jogo nem no driver.
$ErrorActionPreference = 'SilentlyContinue'
$here = Split-Path -Parent $PSScriptRoot
$logs = Join-Path $here 'logs'
New-Item -ItemType Directory -Force $logs | Out-Null
$smi = (Get-Command nvidia-smi.exe -ErrorAction SilentlyContinue).Source
if (-not $smi) { $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe' }
if (-not (Test-Path $smi)) { exit 0 }

# Espera o jogo abrir (ate 5 min); o launcher pode demorar para chegar ao larp.exe.
$deadline = (Get-Date).AddMinutes(5)
while (-not (Get-Process larp -ErrorAction SilentlyContinue)) {
    if ((Get-Date) -gt $deadline) { exit 0 }
    Start-Sleep -Seconds 1
}

$csv = Join-Path $logs ("gpu-monitor-{0}.csv" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
$q = 'clocks.gr,clocks.max.gr,clocks.mem,power.draw,power.limit,temperature.gpu,utilization.gpu,memory.used,memory.total,pstate,clocks_event_reasons.active,clocks_event_reasons.sw_power_cap,clocks_event_reasons.sw_thermal_slowdown,clocks_event_reasons.hw_thermal_slowdown,clocks_event_reasons.hw_power_brake_slowdown,enforced.power.limit'
"hora,cpu_total_pct,gpu_clock_mhz,gpu_clock_max_mhz,mem_clock_mhz,power_w,power_limit_w,temp_c,gpu_util_pct,vram_used_mib,vram_total_mib,pstate,throttle_mask,sw_power_cap,sw_thermal,hw_thermal,hw_power_brake,limite_aplicado_w,zona_termica_c" | Set-Content $csv -Encoding ASCII

while (Get-Process larp -ErrorAction SilentlyContinue) {
    $cpu = [int](Get-CimInstance Win32_PerfFormattedData_Counters_ProcessorInformation -Filter "Name='_Total'").PercentProcessorUtility
    $tz = (Get-CimInstance Win32_PerfFormattedData_Counters_ThermalZoneInformation | Select-Object -First 1).Temperature
    if ($tz) { $tz = [int]$tz - 273 }
    $line = & $smi "--query-gpu=$q" --format=csv,noheader,nounits 2>$null
    if ($line) {
        $clean = ($line -replace '\s*,\s*', ',').Trim()
        ("{0},{1},{2},{3}" -f (Get-Date -Format 'HH:mm:ss'), $cpu, $clean, $tz) | Add-Content $csv -Encoding ASCII
    }
    Start-Sleep -Seconds 1
}

