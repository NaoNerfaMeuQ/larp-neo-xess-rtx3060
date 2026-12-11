# LarpCity Neo (the experimental C++ edition; not the regular LarpCity build).
# Starts the game with the program in this folder, in its window, and waits for it to end. Started by
# series-x.cmd (the game sees an Xbox Series X) and series-s.cmd (which passes -SeriesS); both hand on
# -Intro, which keeps the game's intro video.
#
# The game's folder is read from game-dir.txt (configure.cmd writes it), the frame-rate cap and the
# stream budget from options.ini, both in the package's folder, at each launch. The shader cache, the
# game's saves and settings, and the log stay there too: cache\, data\, logs\play.log (written anew at
# each launch).
param([switch]$Intro, [switch]$SeriesS, [string]$Pacing = '1', [string]$SystemHeap = '0', [string]$NoFg = '0')
$ErrorActionPreference = 'Stop'
$bin = $PSScriptRoot
$here = Split-Path -Parent $bin

# bin\ has to be this package's: bin\package.txt (written by the packer) names the build BUILD.txt names. A bin\
# copied over from another test mixes a launcher, a program and options that do not go together.
$stamp = Join-Path $bin 'package.txt'
$buildTxt = Join-Path $here 'BUILD.txt'
if ((Test-Path -LiteralPath $stamp) -and (Test-Path -LiteralPath $buildTxt)) {
    $binBuild = ((Get-Content -LiteralPath $stamp -TotalCount 1) -replace '^\uFEFF', '').Trim()
    $ownLine = Get-Content -LiteralPath $buildTxt | Where-Object { $_ -match '^\s*Build: ' } | Select-Object -First 1
    $ownBuild = if ($ownLine) { (($ownLine -replace '^\s*Build:\s*', '').Trim() -split ' ')[0] } else { '' }
    if ($binBuild -and $ownBuild -and $binBuild -ne $ownBuild) {
        throw "bin\ is from another test (bin\package.txt: $binBuild, BUILD.txt: $ownBuild): extract the zip into an empty folder"
    }
}

$gameFile = Join-Path $here 'game-dir.txt'
if (-not (Test-Path $gameFile)) { throw 'no game-dir.txt: run configure.cmd first' }
$gameDir = (Get-Content $gameFile -TotalCount 1).Trim()
$title = Join-Path $gameDir 'game_scarlett_master.exe'
if (-not (Test-Path $title)) { throw "no game at ${title}: run configure.cmd again" }

# options.ini: `key = value` lines, `;` starts a comment. A key left out keeps the value below.
$ini = Join-Path $here 'options.ini'
$opt = @{ pipeline_misses = 'worker'; graphics_mode = 'default'; preload_threads = 'high'; frame_rate = '60'; stream_budget = 'default' }
if (Test-Path $ini) {
    foreach ($line in Get-Content $ini) {
        $t = ($line -replace '[;#].*$', '').Trim()
        if (-not $t) { continue }
        $k, $v = $t -split '=', 2 | ForEach-Object { $_.Trim().ToLowerInvariant() }
        if ($null -eq $v -or -not $opt.ContainsKey($k)) {
            Write-Warning "${ini}: not an option of this package, left out: $line"
            continue
        }
        $opt[$k] = $v
    }
}
if ($opt['frame_rate'] -notin '30', '40', '60') {
    throw "${ini}: frame_rate is 30, 40 or 60, not $($opt['frame_rate'])"
}
if ($opt['stream_budget'] -notmatch '^(default|[1-9][0-9]{0,6})$') {
    throw "${ini}: stream_budget is default or a number of MB (as 2000), not $($opt['stream_budget'])"
}

# Only these switches: none taken over from the shell this is started in.
Get-ChildItem env:LARP_* | ForEach-Object { Remove-Item "env:$($_.Name)" }
$env:LARP_CACHE_DIR = Join-Path $here 'cache'
$env:LARP_XESS_PATH = Join-Path $bin 'xess'
if ($Pacing -eq '1') { $env:LARP_EVEN_PACING = '1' }
if ($SystemHeap -eq '1') { $env:LARP_SYSTEM_HEAP = '1' }
$env:LARP_SESSION_WATCH = '1'
if ($NoFg -eq '1') { $env:LARP_FRAME_GENERATION = 'off' }
$env:LARP_DATA_DIR = Join-Path $here 'data'
$env:LARP_FRAME_RATE = $opt['frame_rate']
# preload_threads: how many threads compile pipelines. high is what the regular build's launchers ask for
# (LARP_PRELOAD_THREADS=high: 3/4 of the threads, at most 24); auto leaves it to the program, which takes
# fewer on a PC with 32 GB of memory or less.
if ($opt['preload_threads'] -notin 'high', 'auto') {
    throw "${ini}: preload_threads is high or auto, not $($opt['preload_threads'])"
}
if ($opt['preload_threads'] -eq 'high') { $env:LARP_PRELOAD_THREADS = 'high' }
Write-Host "options.ini: pipeline workers (preload_threads) $($opt['preload_threads'])"
# graphics_mode: default changes nothing. low and lowest are bundles of defaults for weak cards, which the
# program applies (LARP_GRAPHICS_MODE; README-NEO, "Low-end mode"). With a mode on, the values this file
# ships with count as not chosen, so that the mode's own take their place: frame_rate = 60 (the mode caps
# at 30 unless the menu or settings.ini names a cap), and preload_threads = high (the program's own count).
# Any other value of yours is passed on as always.
if ($opt['graphics_mode'] -notin 'default', 'low', 'lowest') {
    throw "${ini}: graphics_mode is default, low or lowest, not $($opt['graphics_mode'])"
}
if ($opt['graphics_mode'] -ne 'default') {
    $env:LARP_GRAPHICS_MODE = $opt['graphics_mode']
    $env:LARP_NEO_PAGER_PARK = '1'
    $env:LARP_NEO_COMPILE_RAM_GUARD = '1'
    $env:LARP_XMA_PRIORITY = '0'
    if ($opt['frame_rate'] -eq '60') { Remove-Item env:LARP_FRAME_RATE }
    if ($opt['preload_threads'] -eq 'high') { Remove-Item env:LARP_PRELOAD_THREADS }
}
Write-Host "options.ini: graphics mode (graphics_mode) $($opt['graphics_mode'])"
# pipeline_misses: a graphics pipeline that is not made yet when it is first drawn in play. worker: a pipeline
# worker makes it while that draw is left out for a frame or two (LARP_ASYNC_PIPELINES=1, upstream larp #2673);
# wait: the frame waits until it is made, as before (a freeze of up to seconds).
if ($opt['pipeline_misses'] -notin 'worker', 'wait') {
    throw "${ini}: pipeline_misses is worker or wait, not $($opt['pipeline_misses'])"
}
if ($opt['pipeline_misses'] -eq 'worker') { $env:LARP_ASYNC_PIPELINES = '1' }
Write-Host "options.ini: pipelines not made at their first draw (pipeline_misses) $($opt['pipeline_misses'])"
$env:LARP_DLSS_PATH = Join-Path $bin 'dlss'
$env:LARP_FSR_PATH = Join-Path $bin 'fsr'
$env:LARP_DS_TRIGGERS = '1'
$env:LARP_PROMPTS = 'auto'
$env:LARP_TRAINER = '1'
# Optional: uncomment to enable MFGUnlocker (DLSS FG on RTX 30-series) or HDR10 output:
# $env:LARP_MFG_UNLOCKER = '1'
# $env:LARP_HDR = '1'
# Optional: uncomment for a minidump beside a crash file (logs\crash-....dmp, some MB; not the whole memory):
# $env:LARP_MINIDUMP = '1'

$logs = Join-Path $here 'logs'
New-Item -ItemType Directory -Force $env:LARP_CACHE_DIR, $env:LARP_DATA_DIR, $logs | Out-Null
$log = Join-Path $logs 'play.log'
Set-Location $here
$args_ = @('run', "`"$title`"", '--execute')
if ($SeriesS) { $args_ += @('--console', 'series-s') }
if ($opt['stream_budget'] -ne 'default') { $args_ += @('--stream-budget', $opt['stream_budget']) }
$args_ += '--'
if (-not $Intro) { $args_ += '-skipToIIS' }
# LarpCity Neo's banner: which edition this is, before anything else is said.
Write-Host 'LarpCity Neo - Test 5 (neo-t5), Windows NVIDIA - EXPERIMENTAL C++ edition'
Write-Host 'This is NOT the regular LarpCity build (those are at github.com/larpcity/larp/releases).'
Write-Host 'Neo problems: github.com/larpcity/larpcity-neo/issues'
Write-Host "game: $title, as an Xbox Series $(if ($SeriesS) { 'S' } else { 'X' })"
Write-Host "options.ini: $($opt['frame_rate']) frames a second, stream budget $($opt['stream_budget'])"
Write-Host "log:  $log"
$started = Get-Date
$p = Start-Process -FilePath (Join-Path $bin 'larp.exe') -ArgumentList $args_ -NoNewWindow -PassThru `
    -RedirectStandardOutput $log -RedirectStandardError "$log.err"
$null = $p.Handle
$p.WaitForExit()
Get-Content "$log.err" | Add-Content $log
Remove-Item -LiteralPath "$log.err"
# What ended the run, if it did not end well: the first line of the crash file larp.exe wrote this run
# (logs\crash-*.txt). Nothing here may stop the launcher.
if ($p.ExitCode -ne 0) {
    try {
        $crash = Get-ChildItem -LiteralPath $logs -Filter 'crash-*.txt' -ErrorAction Stop |
            Where-Object { $_.LastWriteTime -ge $started } | Sort-Object LastWriteTime | Select-Object -Last 1
        if ($crash) { Write-Host (Get-Content -LiteralPath $crash.FullName -TotalCount 1 -Encoding UTF8) }
        else { Write-Host ('larp ended with exit code 0x{0:X8} and left no crash file - see logs\play.log' -f $p.ExitCode) }
    } catch { }
}
Write-Host "exit $($p.ExitCode)"
exit $p.ExitCode
