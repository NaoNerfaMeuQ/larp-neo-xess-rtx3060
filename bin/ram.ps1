# ram.ps1 - lista os programas da sua sessao que mais usam RAM e deixa voce escolher quais fechar, antes de abrir o jogo.
# Mostra tambem os que ficam em segundo plano (sem janela) depois de "fechados". Nao fecha nada sem a sua confirmacao.
# Uso: liberar-ram.cmd  (ou: powershell -File bin\ram.ps1 [-SoListar] [-Minimo 60])
param([switch]$SoListar, [int]$Minimo = 60)
$ErrorActionPreference = 'SilentlyContinue'
$here = Split-Path -Parent $PSScriptRoot
$logs = Join-Path $here 'logs'
$mySession = (Get-Process -Id $PID).SessionId

# Nunca listados: o Windows, o driver, o antivirus, o proprio jogo e esta janela.
$protegidos = @('explorer','dwm','csrss','winlogon','wininit','sihost','ctfmon','taskhostw','fontdrvhost','smss','lsass','services',
  'RuntimeBroker','ShellExperienceHost','StartMenuExperienceHost','SearchHost','SearchApp','TextInputHost','ApplicationFrameHost',
  'SystemSettings','audiodg','MsMpEng','NisSrv','SecurityHealthSystray','SecurityHealthService','MpDefenderCoreService',
  'nvcontainer','NVDisplay.Container','NVIDIA Overlay','nvsphelper64','larp','game_scarlett_master','powershell','pwsh','cmd','conhost',
  'WindowsTerminal','OpenConsole','Memory Compression','Registry','System','Idle','dllhost','LockApp','smartscreen','WmiPrvSE','spoolsv','svchost','Taskmgr')
$avisos = @{
  claude = 'e o app do Claude: fechar encerra esta conversa'
  brave = 'pode ter abas e downloads abertos'; chrome = 'pode ter abas e downloads abertos'; msedge = 'pode ter abas e downloads abertos'; firefox = 'pode ter abas abertas'
  Antigravity = 'editor: salve o que estiver aberto'; Code = 'editor: salve o que estiver aberto'
  AMDRSServ = 'servico do driver AMD (fechar pode afetar o painel; nao e necessario para o jogo)'
  'OCControl.Service' = 'servico do fabricante do notebook (ventilacao/perfil de energia; prefira deixar)'
  DbgX = 'WinDbg (esta com o dump aberto?)'; 'DbgX.Shell' = 'WinDbg (esta com o dump aberto?)'
}

function Livre() { $o = Get-CimInstance Win32_OperatingSystem; [math]::Round($o.FreePhysicalMemory / 1MB, 2) }
function Coletar() {
  Get-Process | Where-Object { $_.SessionId -eq $mySession -and $_.Id -ne $PID -and ($protegidos -notcontains $_.Name) } |
    Group-Object Name | ForEach-Object {
      $mb = [int]((($_.Group | Measure-Object WorkingSet64 -Sum).Sum) / 1MB)
      $win = @($_.Group | Where-Object { $_.MainWindowHandle -ne 0 }).Count
      [pscustomobject]@{ Nome = $_.Name; Proc = $_.Count; MB = $mb; Janela = $win; Procs = $_.Group }
    } | Where-Object { $_.MB -ge $Minimo } | Sort-Object MB -Descending
}

$os = Get-CimInstance Win32_OperatingSystem
$total = [math]::Round($os.TotalVisibleMemorySize / 1MB, 1); $antes = Livre
Write-Host ""
Write-Host ("RAM: {0} GB no total, {1} GB livres agora." -f $total, $antes)
$lista = @(Coletar)
if ($lista.Count -eq 0) { Write-Host "Nenhum programa da sua sessao passa de $Minimo MB."; if (-not $SoListar) { Start-Sleep 2 }; return }
Write-Host ""
Write-Host (" {0,3}  {1,-26} {2,5} {3,8}   {4}" -f 'No', 'Programa', 'Proc.', 'RAM(MB)', 'Estado / aviso')
for ($i = 0; $i -lt $lista.Count; $i++) {
  $p = $lista[$i]
  $estado = if ($p.Janela -gt 0) { "com janela ($($p.Janela))" } else { '2o PLANO (sem janela)' }
  if ($avisos.ContainsKey($p.Nome)) { $estado += " - " + $avisos[$p.Nome] }
  Write-Host (" {0,3}  {1,-26} {2,5} {3,8}   {4}" -f ($i + 1), $p.Nome, $p.Proc, $p.MB, $estado)
}
$soma = ($lista | Measure-Object MB -Sum).Sum
Write-Host ""
Write-Host ("Soma listada: {0} MB. Servicos do Windows, driver, antivirus e o jogo nao aparecem." -f $soma)
if ($SoListar) { return }

Write-Host ""
Write-Host "Digite os numeros a fechar, separados por virgula (ex.: 1,3,4)."
Write-Host "  f = todos os de 2o plano sem aviso   |   Enter ou q = nao fechar nada"
$r = (Read-Host "Fechar").Trim()
if ($r -eq '' -or $r -eq 'q') { Write-Host "Nada fechado."; Start-Sleep 1; return }
$escolha = @()
if ($r -eq 'f') { $escolha = @($lista | Where-Object { $_.Janela -eq 0 -and -not $avisos.ContainsKey($_.Nome) }) }
else { foreach ($t in ($r -split '[,; ]+')) { $n = 0; if ([int]::TryParse($t, [ref]$n) -and $n -ge 1 -and $n -le $lista.Count) { $escolha += $lista[$n - 1] } } }
$escolha = @($escolha | Select-Object -Unique)
if ($escolha.Count -eq 0) { Write-Host "Nada valido escolhido."; Start-Sleep 1; return }
Write-Host ""
Write-Host "Vou fechar: $((($escolha | ForEach-Object { "$($_.Nome) ($($_.MB) MB)" }) -join ', '))"
$aviso = @($escolha | Where-Object { $avisos.ContainsKey($_.Nome) })
foreach ($a in $aviso) { Write-Host "  atencao: $($a.Nome) $($avisos[$a.Nome])" }
if ((Read-Host "Confirma? (s/n)").Trim().ToLower() -ne 's') { Write-Host "Nada fechado."; Start-Sleep 1; return }

# Primeiro o pedido educado (fecha a janela, o programa salva e sai); o que sobrar depois de 5 s e encerrado.
foreach ($e in $escolha) { foreach ($p in $e.Procs) { [void]$p.CloseMainWindow() } }
Start-Sleep -Seconds 5
$restou = @()
foreach ($e in $escolha) {
  $vivos = @(Get-Process -Name $e.Nome | Where-Object { $_.SessionId -eq $mySession })
  if ($vivos.Count -gt 0) { $vivos | Stop-Process -Force; $restou += $e.Nome }
}
Start-Sleep -Seconds 5
$voltou = @(); foreach ($e in $escolha) { if (@(Get-Process -Name $e.Nome | Where-Object { $_.SessionId -eq $mySession }).Count -gt 0) { $voltou += $e.Nome } }
$depois = Livre
Write-Host ""
Write-Host ("RAM livre: {0} GB -> {1} GB (+{2} GB)." -f $antes, $depois, [math]::Round($depois - $antes, 2))
if ($restou.Count) { Write-Host "Encerrados a forca (nao saiam sozinhos): $($restou -join ', ')" }
if ($voltou.Count) { Write-Host "VOLTARAM sozinhos (algo os reabre; feche pela bandeja ou desative a inicializacao): $($voltou -join ', ')" }
New-Item -ItemType Directory -Force -Path $logs | Out-Null
$linha = "{0} | livre {1} -> {2} GB | fechados: {3} | forca: {4} | voltaram: {5}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $antes, $depois, (($escolha | ForEach-Object Nome) -join ','), ($restou -join ','), ($voltou -join ',')
Add-Content -Path (Join-Path $logs 'ram-antes.txt') -Value $linha -Encoding UTF8
Write-Host "Anotado em logs\ram-antes.txt."
Start-Sleep -Seconds 2
