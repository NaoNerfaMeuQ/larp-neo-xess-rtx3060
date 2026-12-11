# wsmap.ps1 - quanto da memoria do jogo esta DE FATO na RAM (e quanto so reservada ou no arquivo de paginacao), por tipo de regiao.
# So consulta o Windows (VirtualQueryEx e QueryWorkingSetEx); nao le o conteudo da memoria nem altera o processo.
# Rode com o jogo aberto, de preferencia no fim de uma janela do cronometro: liberar-ram.cmd / wsmap.cmd. Grava logs\wsmap-<hora>.txt.
param([string]$Nome = 'larp', [int]$ProcId = 0, [int]$Topo = 14)
$ErrorActionPreference = 'Stop'
Add-Type -TypeDefinition @'
using System; using System.Collections.Generic; using System.Runtime.InteropServices;
public static class WsMap {
  [StructLayout(LayoutKind.Sequential)] struct MBI { public IntPtr Base, AllocBase; public uint AllocProt; public ushort Pad1, Pad2; public UIntPtr Size; public uint State, Protect, Type, Pad3; }
  [StructLayout(LayoutKind.Sequential)] struct WSEX { public IntPtr Addr; public UIntPtr Attr; }
  [DllImport("kernel32.dll")] static extern IntPtr OpenProcess(uint a, bool i, int pid);
  [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
  [DllImport("kernel32.dll")] static extern UIntPtr VirtualQueryEx(IntPtr h, IntPtr a, out MBI m, UIntPtr len);
  [DllImport("kernel32.dll", EntryPoint="K32QueryWorkingSetEx")] static extern bool QueryWorkingSetEx(IntPtr h, [In, Out] WSEX[] b, uint cb);
  public class Row { public ulong Base, Size, Resident; public uint Type, Protect; }
  public static List<Row> Scan(int pid) {
    IntPtr h = OpenProcess(0x0400 | 0x0010, false, pid);
    if (h == IntPtr.Zero) throw new Exception("OpenProcess falhou: " + Marshal.GetLastWin32Error());
    var rows = new List<Row>();
    try {
      ulong addr = 0; MBI m; WSEX[] buf = new WSEX[16384];
      while (VirtualQueryEx(h, (IntPtr)(long)addr, out m, (UIntPtr)Marshal.SizeOf(typeof(MBI))) != UIntPtr.Zero) {
        ulong b = (ulong)(long)m.Base, sz = (ulong)m.Size;
        if (m.State == 0x1000) {
          var r = new Row { Base = b, Size = sz, Type = m.Type, Protect = m.Protect };
          ulong pages = sz / 4096, done = 0;
          while (done < pages) {
            uint n = (uint)Math.Min((ulong)buf.Length, pages - done);
            for (uint i = 0; i < n; i++) { buf[i].Addr = (IntPtr)(long)(b + (done + i) * 4096); buf[i].Attr = UIntPtr.Zero; }
            if (!QueryWorkingSetEx(h, buf, n * (uint)Marshal.SizeOf(typeof(WSEX)))) break;
            for (uint i = 0; i < n; i++) if (((ulong)buf[i].Attr & 1) != 0) r.Resident += 4096;
            done += n;
          }
          rows.Add(r);
        }
        ulong next = b + sz; if (next <= addr) break; addr = next;
      }
    } finally { CloseHandle(h); }
    return rows;
  }
}
'@
if ($ProcId -eq 0) { $p = Get-Process -Name $Nome -ErrorAction SilentlyContinue | Sort-Object WorkingSet64 -Descending | Select-Object -First 1; if (-not $p) { Write-Host "Processo '$Nome' nao esta rodando."; return }; $ProcId = $p.Id } else { $p = Get-Process -Id $ProcId }
$t0 = Get-Date
$rows = [WsMap]::Scan($ProcId)
$seg = ((Get-Date) - $t0).TotalSeconds
$tipo = @{ 0x20000 = 'privada'; 0x40000 = 'mapeada'; 0x1000000 = 'imagem' }
function Mb($b) { [math]::Round($b / 1MB) }
$o = New-Object System.Collections.Generic.List[string]
$o.Add("wsmap $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss') | $($p.Name) pid $ProcId | consulta em $([math]::Round($seg,1)) s | working set segundo o Windows: $(Mb $p.WorkingSet64) MB")
$o.Add("")
$o.Add(("{0,-34} {1,10} {2,10} {3,8}" -f 'Tipo / protecao', 'confirmada', 'na RAM', 'regioes'))
$grp = $rows | Group-Object { $k = $tipo[[int]$_.Type]; if (-not $k) { 'outra' }; $pr = if (($_.Protect -band 0x400) -ne 0) { 'escrita combinada' } elseif (($_.Protect -band 0xF0) -ne 0) { 'executavel' } else { 'dados' }; "$k, $pr" }
foreach ($g in ($grp | Sort-Object { ($_.Group | Measure-Object Resident -Sum).Sum } -Descending)) {
  $c = ($g.Group | Measure-Object Size -Sum).Sum; $r = ($g.Group | Measure-Object Resident -Sum).Sum
  $o.Add(("{0,-34} {1,7} MB {2,7} MB {3,8}" -f $g.Name, (Mb $c), (Mb $r), $g.Count))
}
$tc = ($rows | Measure-Object Size -Sum).Sum; $tr = ($rows | Measure-Object Resident -Sum).Sum
$o.Add(("{0,-34} {1,7} MB {2,7} MB" -f 'TOTAL', (Mb $tc), (Mb $tr)))
$o.Add("")
$o.Add("Maiores na RAM (regioes contiguas):")
$runs = New-Object System.Collections.Generic.List[object]
foreach ($r in ($rows | Sort-Object Base)) {
  $last = if ($runs.Count) { $runs[$runs.Count - 1] } else { $null }
  if ($last -and ($last.Base + $last.Size) -eq $r.Base -and $last.Type -eq $r.Type -and $last.Protect -eq $r.Protect) { $last.Size += $r.Size; $last.Resident += $r.Resident }
  else { $runs.Add([pscustomobject]@{ Base = [uint64]$r.Base; Size = [uint64]$r.Size; Resident = [uint64]$r.Resident; Type = $r.Type; Protect = $r.Protect }) }
}
foreach ($r in ($runs | Sort-Object Resident -Descending | Select-Object -First $Topo)) {
  $o.Add(("  0x{0:x} {1,6} MB na RAM de {2,6} MB  {3}, prot {4:x}" -f $r.Base, (Mb $r.Resident), (Mb $r.Size), $tipo[[int]$r.Type], $r.Protect))
}
$os = Get-CimInstance Win32_OperatingSystem
$o.Add("")
$o.Add("RAM do PC: $([math]::Round($os.TotalVisibleMemorySize/1MB,1)) GB no total, $([math]::Round($os.FreePhysicalMemory/1MB,2)) GB livres agora")
$logs = Join-Path (Split-Path -Parent $PSScriptRoot) 'logs'; New-Item -ItemType Directory -Force -Path $logs | Out-Null
$f = Join-Path $logs ("wsmap-{0}.txt" -f (Get-Date -Format 'yyyyMMdd-HHmmss'))
Set-Content -Path $f -Value ($o -join "`r`n") -Encoding UTF8
Write-Host ($o -join "`r`n"); Write-Host ""; Write-Host "Salvo em $f"
