# Run with powershell -NoProfile -File .\bench\test-bench-fps.ps1 or pwsh.
# Only synthetic reports and Neo log lines are used.
$ErrorActionPreference = 'Stop'
$inv = [cultureinfo]::InvariantCulture
$start = [datetime]::ParseExact('20261231-235950', 'yyyyMMdd-HHmmss', $inv)
function Stamp([int]$seconds) {
    $start.AddSeconds($seconds).ToUniversalTime().ToString("yyyy-MM-dd'T'HH:mm:ss.fff'Z'", $inv)
}

$dir = [IO.Directory]::CreateDirectory((Join-Path ([IO.Path]::GetTempPath()) ([guid]::NewGuid().ToString()))).FullName
$report = Join-Path $dir 'bench-20261231-235950.txt'
$log = Join-Path $dir 'play.log'
function Check([string[]]$lines, [string]$source, [int]$average) {
    [IO.File]::WriteAllLines($log, $lines)
    $text = & "$PSScriptRoot\bench-fps.ps1" -Report $report -Log $log 6>&1 | Out-String -Width 200
    $expected = 'Overall: {0:N1} fps average over 2 segments' -f $average
    if (-not $text.Contains("Source: $source") -or -not $text.Contains($expected)) {
        throw "Expected $source / $expected. Got $text"
    }
}

try {
    [IO.File]::WriteAllLines($report, [string[]]@(
        '=== Segment 1/2 (route-1.txt run 1/2) ===  23:59:50 -> 23:59:58'
        '=== Segment 2/2 (route-1.txt run 2/2) ===  00:00:02 -> 00:00:10'
    ))
    # Same time of day as the second run, but 24 hours early.
    Check @(
        "$(Stamp -86386) INFO gpu: 94.0 fps, 10.6 ms/frame"
        "$(Stamp 3) INFO gpu: 10.0 fps, 100.0 ms/frame"
        "$(Stamp 14) INFO gpu: 30.0 fps, 33.3 ms/frame"
    ) 'game fps lines' 20
    # A menu sample at the exclusive end of the first run must not select game FPS.
    Check @(
        "$(Stamp 3) INFO gpu: XeSS frame generation: 40.0 presents a second, 80.0 pictures shown; between presents longest 35.0 ms"
        "$(Stamp 8) INFO gpu: 90.0 fps, 11.1 ms/frame"
        "$(Stamp 14) INFO gpu: XeSS frame generation: 60.0 presents a second, 120.0 pictures shown; between presents longest 26.0 ms"
    ) 'frame generation presents/s' 50
    'bench-fps checks passed'
} finally {
    [IO.File]::Delete($report)
    [IO.File]::Delete($log)
    [IO.Directory]::Delete($dir)
}
