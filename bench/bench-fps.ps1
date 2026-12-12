# Junta o relatorio do LarpBench com o log do Neo e mostra o FPS por cena.
# Uso:  powershell -File bench-fps.ps1 -Report mods\bench\bench-AAAAMMDD-HHMMSS.txt -Log logs\play.log
# Os horarios do relatorio sao locais; os do log do Neo sao UTC (terminam em Z). O script converte.
param([Parameter(Mandatory)][string]$Report, [Parameter(Mandatory)][string]$Log)
$stamp = [regex]::Match((Split-Path $Report -Leaf), 'bench-(\d{8})').Groups[1].Value
if (-not $stamp) { throw 'Nome do relatorio inesperado (esperado bench-AAAAMMDD-HHMMSS.txt).' }
$day = [datetime]::ParseExact($stamp, 'yyyyMMdd', $null)
$segs = Select-String -Path $Report -Pattern '=== Segment (\d+)/(\d+).*?(\d\d:\d\d:\d\d) -> (\d\d:\d\d:\d\d)' | ForEach-Object {
    $m = $_.Matches[0].Groups
    $a = [datetime]::SpecifyKind($day.Add([timespan]::Parse($m[3].Value)), 'Local').ToUniversalTime()
    $b = [datetime]::SpecifyKind($day.Add([timespan]::Parse($m[4].Value)), 'Local').ToUniversalTime()
    if ($b -lt $a) { $b = $b.AddDays(1) }
    [pscustomobject]@{ N = [int]$m[1].Value; From = $a; To = $b }
}
$rx = '^(\S+Z)\s.*frame generation: ([\d.]+) presents a second, ([\d.]+) pictures shown; between presents longest ([\d.]+) ms, (\d+) over 50 ms, (\d+) over 100'
$rows = foreach ($l in Get-Content $Log) {
    $m = [regex]::Match($l, $rx)
    if ($m.Success) { [pscustomobject]@{ T = [datetime]::Parse($m.Groups[1].Value).ToUniversalTime(); P = [double]$m.Groups[2].Value; Shown = [double]$m.Groups[3].Value; Worst = [double]$m.Groups[4].Value; O100 = [int]$m.Groups[6].Value } }
}
if (-not $rows) { Write-Host 'Nenhuma linha de geracao de quadros no log (a geracao precisa estar ligada).'; return }
'{0,-6}{1,12}{2,10}{3,14}{4,14}' -f 'Cena', 'presents/s', 'minimo', 'pior (ms)', '>100 ms'
foreach ($s in $segs) {
    $r = $rows | Where-Object { $_.T -ge $s.From -and $_.T -lt $s.To }
    if ($r) { '{0,-6}{1,12:N1}{2,10:N1}{3,14:N0}{4,14}' -f $s.N, ($r | Measure-Object P -Average).Average, ($r | Measure-Object P -Minimum).Minimum, ($r | Measure-Object Worst -Maximum).Maximum, ($r | Measure-Object O100 -Sum).Sum }
}
