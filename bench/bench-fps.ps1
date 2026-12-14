# Joins the LarpBench report with the Neo log and prints FPS per scene (and per route across repeats).
# Junta o relatorio do LarpBench com o log do Neo e mostra o FPS por cena (e por rota entre repeticoes).
# Usage / Uso:
#   powershell -ExecutionPolicy Bypass -File bench-fps.ps1 -Report mods\bench\bench-YYYYMMDD-HHMMSS.txt [-Log logs\play.log]
# Without -Log it reads logs\play.log and logs\play.log.err (the Neo writes to one or both).
# Report times are local; log times are UTC (end with Z). The script converts.
# It reads, in this order of preference, per 5 s log line:
#   "NN.N fps, NN.N ms/frame ..."                      (every Neo build, frame generation off)
#   "frame generation: N presents a second ..."        (frame generation on)
param([Parameter(Mandatory)][string]$Report, [string[]]$Log)
$ErrorActionPreference = 'Stop'
if (-not $Log) {
    $dir = Join-Path (Split-Path (Split-Path $Report -Parent) -Parent) '..\logs'
    $Log = @('play.log', 'play.log.err') | ForEach-Object { Join-Path $dir $_ } | Where-Object { Test-Path -LiteralPath $_ -PathType Leaf }
}
if (-not $Log) { throw 'No Neo log found; pass -Log <path>.' }
$stamp = [regex]::Match((Split-Path $Report -Leaf), 'bench-(\d{8})').Groups[1].Value
if (-not $stamp) { throw 'Unexpected report name (expected bench-YYYYMMDD-HHMMSS.txt).' }
# The report dates only the first segment. Advance the local day both inside a
# segment and between segments before converting each boundary to UTC.
$lastEnd = [datetime]::ParseExact($stamp, 'yyyyMMdd', [cultureinfo]::InvariantCulture)
$segs = Select-String -LiteralPath $Report -Pattern '=== Segment (\d+)/(\d+) \(([^)]*)\).*?(\d\d:\d\d:\d\d) -> (\d\d:\d\d:\d\d)' | ForEach-Object {
    $m = $_.Matches[0].Groups
    $a = $lastEnd.Date.Add([timespan]::Parse($m[4].Value))
    # Only a large backwards jump suggests midnight, not a small overlap.
    if (($lastEnd - $a).TotalHours -gt 12) { $a = $a.AddDays(1) }
    $b = $a.Date.Add([timespan]::Parse($m[5].Value))
    if ($b -lt $a) { $b = $b.AddDays(1) }
    $lastEnd = $b
    $route = ($m[3].Value -split ' run ')[0]
    [pscustomobject]@{ N = [int]$m[1].Value; Of = [int]$m[2].Value; Name = $m[3].Value; Route = $route; From = $a.ToUniversalTime(); To = $b.ToUniversalTime() }
}
if (-not $segs) { throw 'No "=== Segment" lines in the report.' }
$settings = Select-String -LiteralPath $Report -Pattern '^Settings:' | Select-Object -First 1
if ($settings) { Write-Host $settings.Line }

$rxFps = '^(\S+Z)\s.*?\s([\d.]+) fps, ([\d.]+) ms/frame'
$rxFg  = '^(\S+Z)\s.*frame generation: ([\d.]+) presents a second, ([\d.]+) pictures shown; between presents longest ([\d.]+) ms'
$rows = foreach ($f in $Log) {
    foreach ($l in Get-Content -LiteralPath $f) {
        $l = $l -replace '\x1b\[[0-9;]*m', ''
        $m = [regex]::Match($l, $rxFps)
        if ($m.Success) {
            [pscustomobject]@{ T = [datetime]::Parse($m.Groups[1].Value).ToUniversalTime(); Fps = [double]$m.Groups[2].Value; Ms = [double]$m.Groups[3].Value; Src = 'fps' }
            continue
        }
        $m = [regex]::Match($l, $rxFg)
        if ($m.Success) {
            $p = [double]$m.Groups[2].Value
            [pscustomobject]@{ T = [datetime]::Parse($m.Groups[1].Value).ToUniversalTime(); Fps = $p; Ms = $(if ($p -gt 0) { 1000 / $p } else { 0 }); Src = 'fg' }
        }
    }
}
if (-not $rows) { Write-Host 'No fps lines found in the log.'; return }
# Prefer one source across all segments. Menu FPS outside their windows
# must not hide frame-generation records from the benchmark itself.
$src = 'fg'
$bySegment = @{}
foreach ($s in $segs) {
    $inside = @($rows | Where-Object { $_.T -ge $s.From -and $_.T -lt $s.To })
    if (-not $inside.Count) { continue }
    if ($inside.Src -contains 'fps') { $src = 'fps' }
    $bySegment[$s.N] = $inside
}
if (-not $bySegment.Count) { Write-Host 'No log lines inside the report windows (is the log the right session?).'; return }
Write-Host ("Source: {0}" -f $(if ($src -eq 'fps') { 'game fps lines (every 5 s)' } else { 'frame generation presents/s' }))
Write-Host 'Note: the log has 5 s averages, so "min 5s" and "worst 5s ms" are the slowest 5 s window, not a per-frame 1% low.'
''
$fmt = '{0,-4}{1,-26}{2,8}{3,10}{4,11}{5,13}{6,8}'
Write-Host ($fmt -f 'Seg', 'Route', 'fps avg', 'min 5s', 'ms avg', 'worst 5s ms', 'lines')
$res = foreach ($s in $segs) {
    $r = $bySegment[$s.N] | Where-Object Src -eq $src | Sort-Object T -Unique
    if ($r) {
        $o = [pscustomobject]@{
            N = $s.N; Name = $s.Name; Route = $s.Route
            Fps = ($r | Measure-Object Fps -Average).Average; Min = ($r | Measure-Object Fps -Minimum).Minimum
            Ms = ($r | Measure-Object Ms -Average).Average; Worst = ($r | Measure-Object Ms -Maximum).Maximum; Count = @($r).Count
        }
        Write-Host ($fmt -f $o.N, $o.Name, ('{0:N1}' -f $o.Fps), ('{0:N1}' -f $o.Min), ('{0:N1}' -f $o.Ms), ('{0:N1}' -f $o.Worst), $o.Count)
        $o
    }
}
''
"Overall: {0:N1} fps average over {1} segments" -f ($res | Measure-Object Fps -Average).Average, @($res).Count
$byRoute = $res | Group-Object Route
if (($byRoute | Where-Object { $_.Count -gt 1 })) {
    ''
    'Per route across repeats (mean +- spread = max - min):'
    foreach ($g in $byRoute) {
        $v = $g.Group | Measure-Object Fps -Average -Minimum -Maximum
        '{0,-14}{1,7:N1} fps   spread {2,5:N1}   ({3} runs)' -f $g.Name, $v.Average, ($v.Maximum - $v.Minimum), $g.Count
    }
    'A large spread means the runs are not comparable (different scene, shader compiling, or thermal throttling).'
}
