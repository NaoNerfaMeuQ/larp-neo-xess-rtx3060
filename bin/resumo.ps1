# resumo.ps1 - resume o ultimo play.log e o gpu-monitor-*.csv em ~30 linhas.
# Roda sozinho quando o jogo fecha (series-s.cmd). Tambem pode ser aberto a mao: resumo.cmd
# Grava logs\resumo.txt (o que se envia para analise) e uma linha em logs\historico.csv.
# So le arquivos de log: nao altera o jogo.
param([string]$Dir = (Split-Path -Parent $PSScriptRoot))
$ErrorActionPreference = 'SilentlyContinue'
$inv = [Globalization.CultureInfo]::InvariantCulture
$logs = Join-Path $Dir 'logs'
$play = Join-Path $logs 'play.log'
if (-not (Test-Path $play)) { Write-Host "play.log nao encontrado em $logs"; exit 1 }

function Read-Shared([string]$p) {
    $fs = [IO.File]::Open($p, 'Open', 'Read', 'ReadWrite'); $sr = New-Object IO.StreamReader($fs)
    try { $sr.ReadToEnd() -split "`r?`n" } finally { $sr.Dispose(); $fs.Dispose() }
}
function Pct($v, [double]$q) { if (-not $v -or $v.Count -eq 0) { return 0 }; $s = @($v | Sort-Object); $s[[int][math]::Min($s.Count - 1, [math]::Floor($q * ($s.Count - 1)))] }
function Avg($v) { if (-not $v -or @($v).Count -eq 0) { return 0 }; ($v | Measure-Object -Average).Average }
function F1($x) { ([double]$x).ToString('0.0', $inv) }
function F0($x) { ([double]$x).ToString('0', $inv) }

$ansi = [regex]'\x1b\[[0-9;]*m'
$lines = Read-Shared $play | ForEach-Object { $ansi.Replace($_, '') }

# --- configuracao e ambiente ---
$cfg = ($lines | Where-Object { $_ -match '^settings\s+.*options set:' } | Select-Object -First 1)
function Opt($name) { if ($cfg -match "[ ,:]$name=([^,;]+)") { $Matches[1].Trim() } else { '?' } }
$gpu = ($lines | Where-Object { $_ -match 'selected high-performance adapter' } | Select-Object -First 1)
$gpuName = if ($gpu -match 'adapter=([^=]+?) vendor') { $Matches[1] } else { '?' }
$swap = ($lines | Where-Object { $_ -match 'swap chain: presenting' } | Select-Object -First 1)
$tearing = if ($swap -match 'tearing=(\w+)') { $Matches[1] } else { '?' }
$disp = if ($swap -match 'width=(\d+) height=(\d+)') { "janela $($Matches[1])x$($Matches[2])" } else { '?' }
$rt = if ($lines | Where-Object { $_ -match 'host ray tracing: on' }) { 'ligado' } elseif ($lines | Where-Object { $_ -match 'host ray tracing: off' }) { 'desligado' } else { '?' }
$dl = ($lines | Where-Object { $_ -match 'DLSS: feature made' } | Select-Object -Last 1)
$render = if ($dl -match 'render=(\S+) output=(\S+)') { "$($Matches[1]) -> $($Matches[2])" } else { '?' }
$fg = if ($lines | Where-Object { $_ -match 'XeSS frame generation: [\d.]+ presents a second' }) { 'XeSS' } elseif ($lines | Where-Object { $_ -match 'FSR frame generation: on' }) { 'FSR' } elseif ($lines | Where-Object { $_ -match 'MVFG frame generation: on' }) { 'MVFG' } elseif ($lines | Where-Object { $_ -match 'DLSS frame generation: on|DLSS-FG.*on' }) { 'DLSS' } else { 'off/?' }
# interruptores Neo ligados nesta sessao (para a coluna perfil): linhas 'neo: ... (LARP_X, ...) on=true'
$exp = 'HEAP_COALESCE|OPT_RECORD_PRIORITY|MEMORY_ORPHANS|HEAP_DIRECT|PAGER_BACKOFF|SYSTEM_HEAP|EVEN_PACING|ASYNC_PIPELINES|TEX_BLOCK_MB|TILED_SHADOW_FIX|POPULATION|COMPILE_RAM_GUARD'
$tags = @($lines | Where-Object { $_ -match '\bon=true\b' -and $_ -match "\b(LARP_(?:NEO_)?(?:$exp))\b" } | ForEach-Object { $Matches[1] -replace '^LARP_(NEO_)?', '' } | Select-Object -Unique)
if ($lines | Where-Object { $_ -match 'driver shader cache working-set trim every' }) { $tags += 'DRIVER_CACHE_TRIM' }
$perfil = if ($tags.Count) { ($tags -join '+').ToLower() } else { 'base' }
$buildLine = ($lines | Where-Object { $_ -match 'build line|LarpCity v' } | Select-Object -First 1)
$ver = (Get-Content (Join-Path $Dir 'BUILD.txt') -TotalCount 1 -ErrorAction SilentlyContinue)
if (-not $ver) { $ver = '?' } elseif ($ver.Length -gt 60) { $ver = $ver.Substring(0, 60) }

# --- quadros ---
$re = '^(\S+?)T(\S+?)Z\s+INFO\s+\S*host:\s+([\d.]+) fps, ([\d.]+) ms/frame \(([\d.]+) ms preparing.*?; ([\d.]+) ms on the GPU.*?\), (\d+) draws/frame(?:.*?about (\d+)% busy)?'
$fr = foreach ($l in $lines) {
    if ($l -match $re) {
        [pscustomobject]@{ T = [datetime]::Parse("$($Matches[1]) $($Matches[2])", $inv); Fps = [double]::Parse($Matches[3], $inv); Prep = [double]::Parse($Matches[5], $inv); Draws = [int]$Matches[7]; Busy = if ($Matches[8]) { [int]$Matches[8] } else { 0 } }
    }
}
$play_fr = @($fr | Where-Object { $_.Draws -ge 300 })
if ($play_fr.Count -lt 3) { Write-Host 'Poucas amostras em jogo no play.log.'; exit 0 }
$t0 = $play_fr[0].T; $t1 = $play_fr[-1].T; $dur = [math]::Round(($t1 - $t0).TotalMinutes + 0.1, 0)
$fpsv = $play_fr | ForEach-Object { $_.Fps }
$third = [math]::Floor($play_fr.Count / 3)
$f1 = Avg ($play_fr | Select-Object -First $third | ForEach-Object { $_.Fps })
$f3 = Avg ($play_fr | Select-Object -Last $third | ForEach-Object { $_.Fps })
$heavy = @($play_fr | Where-Object { $_.Draws -ge 6000 }); $light = @($play_fr | Where-Object { $_.Draws -lt 4000 })

# --- ritmo de quadros (apos entrar em jogo) ---
$n99 = @(); $nlong = @()
foreach ($l in $lines) { if ($l -match '^(\S+?)T(\S+?)Z.*times between presents.*99th ([\d.]+), longest ([\d.]+)') { if ([datetime]::Parse("$($Matches[1]) $($Matches[2])", $inv) -ge $t0) { $n99 += [double]::Parse($Matches[3], $inv); $nlong += [double]::Parse($Matches[4], $inv) } } }
$worst = if ($nlong.Count) { ($nlong | Measure-Object -Maximum).Maximum } else { 0 }
$spikes = @($nlong | Where-Object { $_ -ge 500 }).Count

# --- memoria ---
$vr = @(); $budget = 0
foreach ($l in $lines) { if ($l -match 'in use (\d+) MB of a budget of (\d+) MB') { $vr += [int]$Matches[1]; $budget = [int]$Matches[2] } elseif ($l -match 'card (\d+) MB in use of a budget of (\d+) MB') { $vr += [int]$Matches[1]; $budget = [int]$Matches[2] } }
$vrPlay = @($vr | Where-Object { $_ -gt 2500 })
$vrMed = Pct $vrPlay 0.5; $vrMax = if ($vrPlay.Count) { ($vrPlay | Measure-Object -Maximum).Maximum } else { 0 }
$over = if ($vrPlay.Count) { [math]::Round(100 * @($vrPlay | Where-Object { $_ -gt $budget }).Count / $vrPlay.Count) } else { 0 }
$procMb = @(); $sharedMb = @(); $commitWarn = 0
foreach ($l in $lines) {
    if ($l -match 'memory: process (\d+) MB private and resident') { $procMb += [int]$Matches[1] }
    elseif ($l -match "shared with the card in use (\d+) MB of") { $sharedMb += [int]$Matches[1] }
    elseif ($l -match 'commit headroom fell') { $commitWarn++ }
}
$procMax = if ($procMb.Count) { ($procMb | Measure-Object -Maximum).Maximum } else { $null }
$sharedMax = if ($sharedMb.Count) { ($sharedMb | Measure-Object -Maximum).Maximum } else { $null }
$headMin = $procMax   # coluna ram_min do historico passa a guardar o pico do processo (MB)

# --- engasgos (quadros longos) por minuto, depois de entrar em jogo ---
$xl = @(); foreach ($l in $lines) { if ($l -match '^(\S+?)T(\S+?)Z.*XeSS frame generation: ([\d.]+) presents a second, ([\d.]+) pictures shown; between presents longest ([\d.]+) ms, (\d+) over 50 ms, (\d+) over 100 ms; (\d+) without inputs, (\d+) paused; XeLL waited ([\d.]+) ms a present, longest ([\d.]+)') { $tt = [datetime]::Parse("$($Matches[1]) $($Matches[2])", $inv); if ($tt -ge $t0) { $xl += [pscustomobject]@{ T = $tt; O50 = [int]$Matches[6]; O100 = [int]$Matches[7]; NoIn = [int]$Matches[8]; Paused = [int]$Matches[9]; Xell = [double]::Parse($Matches[10], $inv); Pres = [double]::Parse($Matches[3], $inv); Shown = [double]::Parse($Matches[4], $inv) } } } }
if ($xl.Count -ge 3) {
    $hMin = [math]::Max(0.5, ($xl[-1].T - $xl[0].T).TotalMinutes)
    $h50 = ($xl | Measure-Object O50 -Sum).Sum / $hMin; $h100 = ($xl | Measure-Object O100 -Sum).Sum / $hMin; $hSrc = 'xess'
    $xPres = Avg ($xl | ForEach-Object { $_.Pres }); $xShown = Avg ($xl | ForEach-Object { $_.Shown }); $xNoIn = ($xl | Measure-Object NoIn -Sum).Sum; $xPaused = ($xl | Measure-Object Paused -Sum).Sum; $xXellMax = ($xl | Measure-Object Xell -Maximum).Maximum
} else {
    $hMin = [math]::Max(0.5, ($t1 - $t0).TotalMinutes)
    $h50 = @($nlong | Where-Object { $_ -ge 50 }).Count / $hMin; $h100 = @($nlong | Where-Object { $_ -ge 100 }).Count / $hMin; $hSrc = 'janelas de ~130 quadros (grosso)'
    $xPres = $null
}

# --- pager: recusas por minuto e esperas (LARP_NEO_PAGER_BACKOFF) ---
$pRef = 0.0; $pSecs = 0.0; $pWaits = 0
foreach ($l in $lines) {
    if ($l -match 'streamed memory: (\d+) refusals of [\d.]+ MB in all .* in the last (\d+) s') { $pRef += [double]$Matches[1]; $pSecs += [double]$Matches[2] }
    elseif ($l -match 'refused threads waited.*waits=(\d+)|waits=(\d+).*refused threads waited') { $pWaits += [int]$(if ($Matches[1]) { $Matches[1] } else { $Matches[2] }) }
}
$pPerMin = if ($pSecs -gt 0) { $pRef / ($pSecs / 60) } else { $null }

# --- erros e avisos ---
$errs = @($lines | Where-Object { $_ -match '\sERROR\s' })
$errKinds = $errs | ForEach-Object { if ($_ -match 'ERROR\s+(\S+?):\s+(.{0,70})') { "$($Matches[1]): $($Matches[2])" } } | Group-Object | Sort-Object Count -Descending | Select-Object -First 3
$crash = @($lines | Where-Object { $_ -match 'device removed|unhandled exception|DEVICE_REMOVED' }).Count
$streamline = if ($lines | Where-Object { $_ -match 'Streamline.*not supported|Ignoring plugin' }) { 'sim' } else { 'nao' }
$winWarn = 'nao'; foreach ($l in $lines) { if ($l -match 'frame generation is making .* window.*\(to (\d+)% of their width and (\d+)% of their height\)' -and ([int]$Matches[1] -lt 99 -or [int]$Matches[2] -lt 99)) { $winWarn = 'sim' } }
$ended = if ($lines | Where-Object { $_ -match 'did not finish suspending' }) { 'fechou devagar' } elseif ($lines | Where-Object { $_ -match 'title: ending' }) { 'normal' } else { 'sem fim registrado (travou/fechado a forca?)' }

# --- monitor de GPU/CPU ---
# o csv do monitor desta sessao: o mais recente que terminou entre o inicio do jogo e 15 min depois do fim
$t0u = [datetime]::SpecifyKind($t0, 'Utc'); $t1u = [datetime]::SpecifyKind($t1, 'Utc').AddMinutes(15)
$mon = Get-ChildItem $logs -Filter 'gpu-monitor-*.csv' | Where-Object { $_.LastWriteTimeUtc -ge $t0u -and $_.LastWriteTimeUtc -le $t1u } | Sort-Object LastWriteTime -Descending | Select-Object -First 1
$monTxt = @(); $thermPct = $null; $clkMed = $null; $tMax = $null; $clkDrop = $null; $cpuMed = $null; $pwMed = $null
if ($mon) {
    $rows = Import-Csv $mon.FullName | Where-Object { $_.gpu_util_pct -match '^\d+$' -and [int]$_.gpu_util_pct -ge 50 }
    if ($rows.Count -ge 10) {
        $clk = $rows | ForEach-Object { [double]$_.gpu_clock_mhz }; $tmp = $rows | ForEach-Object { [double]$_.temp_c }; $pw = $rows | ForEach-Object { [double]$_.power_w }
        $cpu = $rows | Where-Object { $_.cpu_total_pct -match '^\d+' } | ForEach-Object { [double]$_.cpu_total_pct }
        $clkMed = Pct $clk 0.5; $tMax = ($tmp | Measure-Object -Maximum).Maximum; $pwMed = Pct $pw 0.5; $cpuMed = Pct $cpu 0.5
        $thermPct = [math]::Round(100 * @($rows | Where-Object { $_.sw_thermal -eq 'Active' -or $_.hw_thermal -eq 'Active' }).Count / $rows.Count)
        $pwrPct = [math]::Round(100 * @($rows | Where-Object { $_.sw_power_cap -eq 'Active' }).Count / $rows.Count)
        $k = [math]::Floor($rows.Count / 3)
        $c1 = Avg ($clk | Select-Object -First $k); $c3 = Avg ($clk | Select-Object -Last $k)
        $clkDrop = [math]::Round($c1 - $c3)
        $monTxt = @("GPU    : clock mediana $(F0 $clkMed) MHz (inicio $(F0 $c1) -> fim $(F0 $c3)), potencia $(F0 $pwMed) W, temp max $(F0 $tMax) C",
                    "         throttling termico em $thermPct% do tempo, por energia $pwrPct%  | CPU mediana $(F0 $cpuMed)%")
    }
}

# --- teto de energia da GPU (quedas sustentadas para <56 W com a GPU em carga) ---
$capTxt = @(); $capFlag = $null
if ($mon -and $rows.Count -ge 30) {
    $all = Import-Csv $mon.FullName
    $hasLim = ($all | Select-Object -First 1).PSObject.Properties.Name -contains 'limite_aplicado_w'
    $hasTz  = ($all | Select-Object -First 1).PSObject.Properties.Name -contains 'zona_termica_c'
    $segs = @(); $state = 'alto'; $run = 0; $startIdx = 0
    for ($i = 0; $i -lt $all.Count; $i++) {
        $u = 0; [void][int]::TryParse($all[$i].gpu_util_pct, [ref]$u)
        if ($u -lt 50) { continue }
        $w = 0.0; [void][double]::TryParse($all[$i].power_w, [Globalization.NumberStyles]::Float, $inv, [ref]$w)
        $low = ($w -gt 0 -and $w -lt 56)
        if ($low) { if ($run -eq 0) { $startIdx = $i }; $run++ } else { if ($state -eq 'baixo' -and $run -eq 0) { } ; if ($run -gt 0 -and $run -lt 20) { } ; $run = 0 }
        if ($state -eq 'alto' -and $run -ge 20) { $state = 'baixo'; $segs += ,@('queda', $startIdx) }
        elseif ($state -eq 'baixo' -and -not $low) { $nonlow = 0; for ($j = $i; $j -lt [math]::Min($all.Count, $i + 20); $j++) { $w2 = 0.0; [void][double]::TryParse($all[$j].power_w, [Globalization.NumberStyles]::Float, $inv, [ref]$w2); if ($w2 -ge 56) { $nonlow++ } }; if ($nonlow -ge 15) { $state = 'alto'; $segs += ,@('volta', $i) } }
    }
    if ($segs.Count -gt 0) {
        $capFlag = (@($segs | Where-Object { $_[0] -eq 'queda' }).Count)
        $parts = foreach ($sg in $segs) {
            $r0 = $all[$sg[1]]
            $extra = "GPU $($r0.temp_c) C"
            if ($hasTz -and $r0.zona_termica_c) { $extra += ", zona termica $($r0.zona_termica_c) C" }
            "$($sg[0]) $($r0.hora) ($extra)"
        }
        $capTxt += "TETO   : $capFlag queda(s) de energia para ~45 W: " + ($parts -join ' | ')
        if ($hasLim) { $lm = $all | ForEach-Object { $x = 0.0; if ([double]::TryParse($_.limite_aplicado_w, [Globalization.NumberStyles]::Float, $inv, [ref]$x)) { $x } }; if ($lm) { $capTxt += "         limite aplicado pelo driver: min $(F0 (($lm | Measure-Object -Minimum).Minimum)) W, max $(F0 (($lm | Measure-Object -Maximum).Maximum)) W" } }
    }
}

# --- diagnostico automatico ---
$flags = New-Object System.Collections.Generic.List[string]
$fpsMean = Avg $fpsv
if ($fpsMean -lt 24) { $flags.Add("FPS base medio $(F1 $fpsMean) (<24)") }
if ($f1 - $f3 -ge 2.5) { $flags.Add("FPS cai ao longo da sessao ($(F1 $f1) -> $(F1 $f3))") }
if ($heavy.Count -ge 3 -and (Avg ($heavy | ForEach-Object { $_.Prep })) -ge 14) { $flags.Add("cenas pesadas limitadas pela CPU (preparo $(F1 (Avg ($heavy | ForEach-Object { $_.Prep }))) ms)") }
if ($budget -gt 0 -and $vrMax -gt $budget) { $flags.Add("VRAM acima do orcamento em $over% das amostras (max $vrMax de $budget MB)") }
if ($commitWarn -gt 0) { $flags.Add("aviso de margem de commit baixa $commitWarn vez(es)") }
if ($h100 -ge 5) { $flags.Add("engasgos: $(F1 $h100) quadros >100 ms por minuto") }
if ($errs.Count -gt 0) { $flags.Add("$($errs.Count) linhas ERROR no log") }
if ($crash -gt 0) { $flags.Add("device removed/crash registrado") }
if ($worst -ge 1500) { $flags.Add("pico de frame de $(F0 $worst) ms") }
if ($null -ne $thermPct -and $thermPct -ge 30) { $flags.Add("GPU em throttling termico ($thermPct%)") }
if ($null -ne $clkDrop -and $clkDrop -ge 100) { $flags.Add("clock da GPU cai $clkDrop MHz ao longo da sessao") }
if ($capFlag) { $flags.Add("teto de energia da GPU (~45 W) acionado $capFlag vez(es): o FPS cai nessas fases") }
if ($tearing -eq 'true') { $flags.Add('swap chain com tearing=true') }
if ($winWarn -eq 'sim') { $flags.Add('aviso: imagem de FG maior que a janela (use borderless/ajuste a saida)') }

# --- saida ---
$o = New-Object System.Collections.Generic.List[string]
$o.Add("== RESUMO $(Get-Date -Format 'yyyy-MM-dd HH:mm') | $(Split-Path -Leaf $Dir) | $ver")
$o.Add("Config : $gpuName | saida/render $render | DLSS modo $(Opt 'upscaler_mode') | FG $fg $(Opt 'frame_generation') | textura $(Opt 'texture_detail') | sync $(Opt 'sync_interval')")
$o.Add("         RT $rt | tela $disp | tearing $tearing | fim: $ended")
$o.Add("Jogo   : $dur min em jogo | FPS base media $(F1 $fpsMean) (p10 $(F1 (Pct $fpsv 0.1)), min $(F1 (($fpsv | Measure-Object -Minimum).Minimum))) | 1/3 inicio $(F1 $f1) -> 1/3 fim $(F1 $f3)")
$o.Add("         cenas leves(<4000 draws) $(F1 (Avg ($light | ForEach-Object { $_.Fps }))) fps | pesadas(>=6000) $(F1 (Avg ($heavy | ForEach-Object { $_.Fps }))) fps, preparo CPU $(F1 (Avg ($heavy | ForEach-Object { $_.Prep }))) ms")
$o.Add("Ritmo  : 99o percentil medio $(F0 (Avg $n99)) ms | pior frame $(F0 $worst) ms | picos >=500 ms: $spikes")
$o.Add("Engasgos: $(F1 $h100) quadros >100 ms/min (principal) | >50 ms: $(F1 $h50)/min (a 20 fps um quadro normal ja dura ~48 ms) (fonte: $hSrc)$(if ($null -ne $xPres) { " | XeSS: $(F1 $xPres) presents/s -> $(F1 $xShown) mostrados, $xNoIn sem entradas, $xPaused pausados, XeLL max $(F1 $xXellMax) ms" })")
$o.Add("Memoria: VRAM mediana $vrMed MB, max $vrMax MB (orcamento $budget) | RAM do processo max $(if ($null -ne $procMax) { "$procMax MB" } else { 'n/d' }), compartilhada com a placa max $(if ($null -ne $sharedMax) { "$sharedMax MB" } else { 'n/d' })")
$o.Add("Pager  : $(if ($null -ne $pPerMin) { "$(F0 ($pPerMin / 1000)) mil recusas/min" } else { 'sem linha de recusas' }) | esperas do recuo (LARP_NEO_PAGER_BACKOFF): $pWaits | perfil: $perfil")
$o.Add("Erros  : $($errs.Count) ERROR$(if ($errKinds) { ' -> ' + (($errKinds | ForEach-Object { "$($_.Count)x $($_.Name)" }) -join ' | ') })")
foreach ($m in $monTxt) { $o.Add($m) }
if (-not $mon -or $monTxt.Count -eq 0) { $o.Add('GPU    : sem dados do monitor (csv ausente ou curto)') }
foreach ($c in $capTxt) { $o.Add($c) }
# --- blocos ao vivo (neo-live.txt): cada mudanca de chave abre um bloco; compara fps, engasgos e recusas dentro da mesma sessao ---
$ev = @(); foreach ($l in $lines) { if ($l -match '^(\S+?)T(\S+?)Z.*neo live: pager=(\w+) dxcache=(\w+)') { $ev += [pscustomobject]@{ T = [datetime]::Parse("$($Matches[1]) $($Matches[2])", $inv); Pager = $Matches[3]; Dx = $Matches[4] } } }
if ($ev.Count -ge 2) {
    $pr = @(); foreach ($l in $lines) { if ($l -match '^(\S+?)T(\S+?)Z.*streamed memory: (\d+) refusals of [\d.]+ MB in all .* in the last (\d+) s') { $pr += [pscustomobject]@{ T = [datetime]::Parse("$($Matches[1]) $($Matches[2])", $inv); N = [double]$Matches[3]; S = [double]$Matches[4] } } }
    $o.Add("Blocos ao vivo (cada linha = um trecho com a mesma combinacao; so conta o que veio depois de entrar em jogo):")
    for ($i = 0; $i -lt $ev.Count; $i++) {
        $b0 = [datetime]::MinValue; $b1 = $t1
        $b0 = $ev[$i].T; if ($i + 1 -lt $ev.Count) { $b1 = $ev[$i + 1].T }
        if ($b0 -lt $t0) { $b0 = $t0 }
        $mins = ($b1 - $b0).TotalMinutes
        if ($mins -lt 0.5) { continue }
        $fb = @($play_fr | Where-Object { $_.T -ge $b0 -and $_.T -lt $b1 }); if ($fb.Count -lt 3) { continue }
        $hb = @($fb | Where-Object { $_.Draws -ge 6000 })
        $xb = @($xl | Where-Object { $_.T -ge $b0 -and $_.T -lt $b1 })
        $e100 = if ($xb.Count) { (($xb | Measure-Object O100 -Sum).Sum) / $mins } else { $null }
        $rb = @($pr | Where-Object { $_.T -ge $b0 -and $_.T -lt $b1 }); $rr = if ($rb.Count) { (($rb | Measure-Object N -Sum).Sum) / ((($rb | Measure-Object S -Sum).Sum) / 60) } else { $null }
        $o.Add(("  {0} -> {1}  pager={2} dxcache={3} | {4} min | fps {5} (pesadas {6}, preparo {7} ms) | >100 ms/min {8} | recusas {9} mil/min" -f $b0.ToString('HH:mm:ss'), $b1.ToString('HH:mm:ss'), $ev[$i].Pager, $ev[$i].Dx, (F1 $mins), (F1 (Avg ($fb | ForEach-Object { $_.Fps }))), $(if ($hb.Count -ge 3) { F1 (Avg ($hb | ForEach-Object { $_.Fps })) } else { 'n/d' }), $(if ($hb.Count -ge 3) { F1 (Avg ($hb | ForEach-Object { $_.Prep })) } else { 'n/d' }), $(if ($null -ne $e100) { F1 $e100 } else { 'n/d' }), $(if ($null -ne $rr) { F0 ($rr / 1000) } else { 'n/d' })))
    }
}
# --- densidade da cidade (LARP_NEO_POPULATION): cada mudanca fica no log; mostra quando e quanto ---
$pp = @(); foreach ($l in $lines) { if ($l -match '^(\S+?)T(\S+?)Z.*neo population: crowd=([\d.]+) traffic=([\d.]+)') { $pp += ("{0} multidao {1} transito {2}" -f ([datetime]::Parse("$($Matches[1]) $($Matches[2])", $inv)).ToString('HH:mm:ss'), $Matches[3], $Matches[4]) } }
if ($pp.Count) { $o.Add("Cidade : " + ($pp -join ' | ') + "   (horas do log, UTC)") }
# --- janela do cronometro (F8 inicia, F7 para; ou cronometro-iniciar.cmd / cronometro-parar.cmd): so conta o que ficou dentro dela ---
$tm = @(); foreach ($l in $lines) { if ($l -match '^(\S+?)T(\S+?)Z.*neo timer: (start|stop)') { $tm += [pscustomobject]@{ T = [datetime]::Parse("$($Matches[1]) $($Matches[2])", $inv); K = $Matches[3] } } }
if ($tm.Count -ge 1) {
    $prW = @(); foreach ($l in $lines) { if ($l -match '^(\S+?)T(\S+?)Z.*streamed memory: (\d+) refusals of [\d.]+ MB in all .* in the last (\d+) s') { $prW += [pscustomobject]@{ T = [datetime]::Parse("$($Matches[1]) $($Matches[2])", $inv); N = [double]$Matches[3]; S = [double]$Matches[4] } } }
    $o.Add("Janela do cronometro (so o que ficou entre o inicio e o fim):")
    $w0 = $null; $nw = 0
    for ($i = 0; $i -le $tm.Count; $i++) {
        $isEnd = ($i -eq $tm.Count)
        if (-not $isEnd -and $tm[$i].K -eq 'start') { if ($null -eq $w0) { $w0 = $tm[$i].T }; if ($i + 1 -lt $tm.Count -and $tm[$i + 1].K -eq 'start') { $w0 = $null; continue }; continue }
        if ($null -eq $w0) { continue }
        $w1 = if ($isEnd) { $t1 } else { $tm[$i].T }
        $mins = ($w1 - $w0).TotalMinutes
        $fw = @($play_fr | Where-Object { $_.T -ge $w0 -and $_.T -lt $w1 })
        if ($fw.Count -ge 3 -and $mins -ge 0.3) {
            $nw++
            $hw = @($fw | Where-Object { $_.Draws -ge 6000 })
            $xw = @($xl | Where-Object { $_.T -ge $w0 -and $_.T -lt $w1 })
            $e100w = if ($xw.Count) { (($xw | Measure-Object O100 -Sum).Sum) / $mins } else { $null }
            $rw = @($prW | Where-Object { $_.T -ge $w0 -and $_.T -lt $w1 }); $rrw = if ($rw.Count) { (($rw | Measure-Object N -Sum).Sum) / ((($rw | Measure-Object S -Sum).Sum) / 60) } else { $null }
            $sw = @($lines | Where-Object { $_ -match 'sessionwatch: session watch' } | Where-Object { $_ -match '^(\S+?)T(\S+?)Z' -and ([datetime]::Parse("$($Matches[1]) $($Matches[2])", $inv) -ge $w0) -and ([datetime]::Parse("$($Matches[1]) $($Matches[2])", $inv) -lt $w1) })
            $freeHeap = $null; $cardUse = $null
            if ($sw.Count) { $last = $sw[-1]; if ($last -match "free in the streamed textures' heaps (\d+)") { $freeHeap = $Matches[1] }; if ($last -match "the card's own in use (\d+)") { $cardUse = $Matches[1] } }
            $o.Add(("  {0} -> {1} | {2} min | fps {3} (p10 {4}, pesadas {5}, preparo {6} ms) | >100 ms/min {7} | recusas {8} mil/min | VRAM no fim {9} MB, livre nos heaps de textura {10} MB" -f $w0.ToString('HH:mm:ss'), $w1.ToString('HH:mm:ss'), (F1 $mins), (F1 (Avg ($fw | ForEach-Object { $_.Fps }))), (F1 (Pct ($fw | ForEach-Object { $_.Fps }) 0.10)), $(if ($hw.Count -ge 3) { F1 (Avg ($hw | ForEach-Object { $_.Fps })) } else { 'n/d' }), $(if ($hw.Count -ge 3) { F1 (Avg ($hw | ForEach-Object { $_.Prep })) } else { 'n/d' }), $(if ($null -ne $e100w) { F1 $e100w } else { 'n/d' }), $(if ($null -ne $rrw) { F0 ($rrw / 1000) } else { 'n/d' }), $(if ($cardUse) { $cardUse } else { 'n/d' }), $(if ($freeHeap) { $freeHeap } else { 'n/d' })))
        }
        $w0 = $null
    }
    if ($nw -eq 0) { $o.Add('  (o cronometro foi acionado, mas nao ha amostras suficientes entre o inicio e o fim)') }
}
$o.Add("ALERTAS: $(if ($flags.Count) { $flags -join '; ' } else { 'nenhum' })")

# --- comparacao com a rodada anterior ---
$hist = Join-Path $logs 'historico.csv'
$inicio = $t0.ToString('yyyy-MM-dd HH:mm:ss', $inv)
$row = [pscustomobject][ordered]@{ inicio = $inicio; perfil = $perfil; data = (Get-Date -Format 'yyyy-MM-dd HH:mm'); pasta = (Split-Path -Leaf $Dir); min = $dur; fps = F1 $fpsMean; p99 = F0 (Avg $n99); pior_ms = F0 $worst; engasgos100_min = F1 $h100; recusas_mil_min = $(if ($null -ne $pPerMin) { F0 ($pPerMin / 1000) } else { '' }); vram_max = $vrMax; ram_proc_max = $headMin; erros = $errs.Count; clock = $(if ($null -ne $clkMed) { F0 $clkMed } else { '' }); temp_max = $(if ($null -ne $tMax) { F0 $tMax } else { '' }); termico_pct = $thermPct; render = $render; dlss = (Opt 'upscaler_mode') }
$cols = @($row.PSObject.Properties.Name)
$old = @(); if (Test-Path $hist) { if (-not (Test-Path "$hist.antigo")) { Copy-Item $hist "$hist.antigo" }; $old = @(Import-Csv $hist) }
$prev = $old | Where-Object { $_.inicio -ne $inicio } | Select-Object -Last 1
if ($prev) { $o.Add("Vs ant.: fps $($prev.fps) -> $(F1 $fpsMean) | p99 $($prev.p99) -> $(F0 (Avg $n99)) ms | engasgos>100ms/min $(if ($prev.engasgos100_min) { $prev.engasgos100_min } else { 'n/d' }) -> $(F1 $h100) | VRAM max $($prev.vram_max) -> $vrMax | erros $($prev.erros) -> $($errs.Count)") }
$keep = @($old | Where-Object { $_.inicio -ne $inicio } | ForEach-Object { $r = $_; $n = [ordered]@{}; foreach ($c in $cols) { $n[$c] = $r.$c }; [pscustomobject]$n })
(@($keep) + $row) | Export-Csv $hist -NoTypeInformation -Encoding UTF8

$txt = $o -join "`r`n"
Set-Content -Path (Join-Path $logs 'resumo.txt') -Value $txt -Encoding UTF8
Write-Host ''
Write-Host $txt
Write-Host ''
Write-Host "Salvo em: $(Join-Path $logs 'resumo.txt')  (e historico em historico.csv)"
