<#
.SYNOPSIS
  Finds the Windows 11 kernel handle leak caused by UAC file virtualization (luafv.sys),
  names the programs that trigger it, and can start a program without triggering it.

.DESCRIPTION
  On affected builds, every start of a 32-bit program without an application manifest leaves
  File handles open in the System process (PID 4). Only a reboot releases them.

  Nothing here needs administrator rights, and nothing is installed or changed permanently.

  Exit codes: 0 finished (read the result); 1 PowerShell stopped with an error, such as a
  mistyped parameter; 3 the read-only check is incomplete (something could not be read).
  -Run returns the exit code of the program it started.

.EXAMPLE
  .\LuafvLeak.ps1                                  Read-only check of this PC.
.EXAMPLE
  .\LuafvLeak.ps1 -SelfTest                        Prove it with tiny generated programs.
.EXAMPLE
  .\LuafvLeak.ps1 -Watch 120                       Which programs trigger it, for 120 seconds.
.EXAMPLE
  .\LuafvLeak.ps1 -Inspect C:\Tools\old.exe        Would this program trigger it?
.EXAMPLE
  .\LuafvLeak.ps1 -Run C:\Tools\old.exe -Arguments '/x "a b"'
                                                   Run it with virtualization off, for that run only.
                                                   Programs that it starts are not covered.
#>
[CmdletBinding(DefaultParameterSetName = 'Check', SupportsShouldProcess = $true)]
param(
    [Parameter(ParameterSetName = 'SelfTest', Mandatory = $true)][switch]$SelfTest,
    [Parameter(ParameterSetName = 'SelfTest')][ValidateRange(5, 100)][int]$Count = 10,
    [Parameter(ParameterSetName = 'SelfTest')][ValidateRange(3, 25)][int]$Rounds = 5,
    [Parameter(ParameterSetName = 'Watch', Mandatory = $true)][ValidateRange(1, 86400)][int]$Watch,
    [Parameter(ParameterSetName = 'Inspect', Mandatory = $true)][string]$Inspect,
    [Parameter(ParameterSetName = 'Run', Mandatory = $true)][string]$Run,
    [Parameter(ParameterSetName = 'Run')][string]$Arguments = '',
    [Parameter(ParameterSetName = 'Load', Mandatory = $true)][switch]$LoadOnly
)
$ErrorActionPreference = 'Stop'
if ([IntPtr]::Size -ne 8) { throw 'Use 64-bit PowerShell.' }

if (-not ('LuafvLeak.Native' -as [type])) {
    Add-Type -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

namespace LuafvLeak {
  public class Proc { public int Pid; public long Created; public string Name; }

  public static class Native {
    const int INFO_LENGTH_MISMATCH = unchecked((int)0xC0000004);
    // FILE_READ_DATA (list directory) | SYNCHRONIZE: the access mask of every leaked handle.
    const uint LEAK_ACCESS = 0x00100001;
    const int TokenVirtualizationEnabled = 24;

    [DllImport("ntdll.dll")] static extern int NtQuerySystemInformation(int cls, IntPtr buf, int len, out int ret);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(int access, bool inherit, int pid);
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr h);
    [DllImport("kernel32.dll")] static extern uint ResumeThread(IntPtr h);
    [DllImport("kernel32.dll")] static extern bool TerminateProcess(IntPtr h, uint code);
    [DllImport("kernel32.dll")] static extern uint WaitForSingleObject(IntPtr h, uint ms);
    [DllImport("kernel32.dll")] static extern bool GetExitCodeProcess(IntPtr h, out int code);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool QueryFullProcessImageNameW(IntPtr h, int flags, StringBuilder name, ref int size);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    static extern bool CreateProcessW(string app, StringBuilder cmd, IntPtr pa, IntPtr ta, bool inherit, uint flags,
      IntPtr env, string dir, ref STARTUPINFO si, out PROCESS_INFORMATION pi);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr h, int access, out IntPtr token);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(IntPtr t, int cls, out int val, int len, out int ret);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool SetTokenInformation(IntPtr t, int cls, ref int val, int len);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct STARTUPINFO {
      public int cb; public string r1, desktop, title; public int x, y, xs, ys, xc, yc, fill, flags;
      public short show, r2; public IntPtr r3, stdIn, stdOut, stdErr;
    }
    [StructLayout(LayoutKind.Sequential)] struct PROCESS_INFORMATION { public IntPtr hProcess, hThread; public int pid, tid; }

    static IntPtr Query(int cls) {
      int size = 4 << 20;
      while (true) {
        IntPtr buf = Marshal.AllocHGlobal(size);
        int ret, st = NtQuerySystemInformation(cls, buf, size, out ret);
        if (st == 0) return buf;
        Marshal.FreeHGlobal(buf);
        if (st != INFO_LENGTH_MISMATCH) throw new Exception("NtQuerySystemInformation(" + cls + ") failed: 0x" + st.ToString("X8"));
        size = checked(Math.Max(size * 2, ret + (1 << 20)));
      }
    }

    // SystemExtendedHandleInformation (64): 16-byte header, then 40 bytes per handle.
    static Dictionary<int, long> HandlesByType(long pid, bool leakMaskOnly) {
      IntPtr buf = Query(64);
      try {
        long n = Marshal.ReadInt64(buf);
        var found = new Dictionary<int, long>();
        for (long i = 0; i < n; i++) {
          IntPtr e = new IntPtr(buf.ToInt64() + 16 + i * 40);
          if (Marshal.ReadInt64(e, 8) != pid) continue;
          if (leakMaskOnly && (uint)Marshal.ReadInt32(e, 24) != LEAK_ACCESS) continue;
          int type = (ushort)Marshal.ReadInt16(e, 30);
          long c; found.TryGetValue(type, out c); found[type] = c + 1;
        }
        return found;
      } finally { Marshal.FreeHGlobal(buf); }
    }

    static int fileType = -1;
    // The index of the File type changes between builds, so it is learnt from our own handles.
    static int FileType() {
      if (fileType >= 0) return fileType;
      long me = System.Diagnostics.Process.GetCurrentProcess().Id;
      var before = HandlesByType(me, false);
      var open = new List<FileStream>();
      string f = Path.Combine(Environment.SystemDirectory, "ntdll.dll");
      try {
        for (int i = 0; i < 200; i++) open.Add(new FileStream(f, FileMode.Open, FileAccess.Read, FileShare.ReadWrite | FileShare.Delete));
        foreach (var kv in HandlesByType(me, false)) {
          long b; before.TryGetValue(kv.Key, out b);
          if (kv.Value - b >= 150) { fileType = kv.Key; break; }
        }
      } finally { foreach (var s in open) s.Dispose(); }
      if (fileType < 0) throw new Exception("Could not identify the File handle type.");
      return fileType;
    }

    /// File handles held by System with the leak's access mask.
    public static long LeakedHandles() { long c; HandlesByType(4, true).TryGetValue(FileType(), out c); return c; }

    /// Live bytes in the "Luaf" pool tag (paged + nonpaged).
    public static long LuafPoolBytes() {
      IntPtr buf = Query(22);
      try {
        int n = Marshal.ReadInt32(buf); var tag = new byte[4];
        for (int i = 0; i < n; i++) {
          IntPtr e = new IntPtr(buf.ToInt64() + 8 + i * 40L);
          Marshal.Copy(e, tag, 0, 4);
          if (Encoding.ASCII.GetString(tag) == "Luaf") return Marshal.ReadInt64(e, 16) + Marshal.ReadInt64(e, 32);
        }
        return 0;
      } finally { Marshal.FreeHGlobal(buf); }
    }

    public static List<Proc> Processes() {
      IntPtr buf = Query(5);
      try {
        var list = new List<Proc>(); IntPtr p = buf;
        while (true) {
          int next = Marshal.ReadInt32(p);
          IntPtr name = Marshal.ReadIntPtr(p, 64);
          list.Add(new Proc {
            Pid = (int)Marshal.ReadInt64(p, 80), Created = Marshal.ReadInt64(p, 32),
            Name = name == IntPtr.Zero ? "" : Marshal.PtrToStringUni(name, Marshal.ReadInt16(p, 56) / 2)
          });
          if (next == 0) return list;
          p = new IntPtr(p.ToInt64() + next);
        }
      } finally { Marshal.FreeHGlobal(buf); }
    }

    /// 1 = virtualized, 0 = not, -1 = no access or already gone.
    public static int Virtualized(int pid, out string path) {
      path = null;
      IntPtr h = OpenProcess(0x1000, false, pid), t;
      if (h == IntPtr.Zero) return -1;
      try {
        var sb = new StringBuilder(1024); int len = sb.Capacity;
        if (QueryFullProcessImageNameW(h, 0, sb, ref len)) path = sb.ToString();
        if (!OpenProcessToken(h, 8, out t)) return -1;
        try { int v, r; return GetTokenInformation(t, TokenVirtualizationEnabled, out v, 4, out r) ? v : -1; }
        finally { CloseHandle(t); }
      } finally { CloseHandle(h); }
    }

    /// Starts suspended, turns virtualization off in that process's own token, resumes, waits.
    public static int Run(string exe, string args) {
      var si = new STARTUPINFO(); si.cb = Marshal.SizeOf(typeof(STARTUPINFO));
      PROCESS_INFORMATION pi;
      var cmd = new StringBuilder("\"" + exe + "\"" + (string.IsNullOrEmpty(args) ? "" : " " + args));
      if (!CreateProcessW(exe, cmd, IntPtr.Zero, IntPtr.Zero, true, 4, IntPtr.Zero, Environment.CurrentDirectory, ref si, out pi))
        throw new Win32Exception(Marshal.GetLastWin32Error());
      try {
        IntPtr t; int off = 0;
        // Fail closed: running it anyway would leak while claiming it did not.
        if (!OpenProcessToken(pi.hProcess, 0x80 | 8, out t)) { int e = Marshal.GetLastWin32Error(); TerminateProcess(pi.hProcess, 1); throw new Win32Exception(e); }
        bool ok = SetTokenInformation(t, TokenVirtualizationEnabled, ref off, 4); int err = Marshal.GetLastWin32Error();
        CloseHandle(t);
        if (!ok) { TerminateProcess(pi.hProcess, 1); throw new Win32Exception(err); }
        ResumeThread(pi.hThread);
        WaitForSingleObject(pi.hProcess, 0xFFFFFFFF);
        int code; GetExitCodeProcess(pi.hProcess, out code); return code;
      } finally { CloseHandle(pi.hThread); CloseHandle(pi.hProcess); }
    }

    /// Reads the PE headers: is it a program Windows would virtualize?
    public static string Inspect(string file) {
      byte[] b = File.ReadAllBytes(file);
      if (b.Length < 64 || b[0] != 'M' || b[1] != 'Z') throw new Exception("Not a Windows program: " + file);
      int pe = BitConverter.ToInt32(b, 60);
      if (pe <= 0 || pe + 24 > b.Length || BitConverter.ToUInt32(b, pe) != 0x4550) throw new Exception("Not a Windows program: " + file);
      if (BitConverter.ToUInt16(b, pe + 4) != 0x14C) return "64-bit";
      int opt = pe + 24, sections = opt + BitConverter.ToUInt16(b, pe + 20), n = BitConverter.ToUInt16(b, pe + 6);
      uint clr = BitConverter.ToUInt32(b, opt + 96 + 14 * 8);
      if (clr != 0) for (int i = 0; i < n; i++) {
        int s = sections + i * 40; uint va = BitConverter.ToUInt32(b, s + 12), raw = BitConverter.ToUInt32(b, s + 16), at = BitConverter.ToUInt32(b, s + 20);
        if (clr < va || clr >= va + raw) continue;
        // .NET "Any CPU" files carry a 32-bit header but run as 64-bit unless a 32-bit flag is set.
        if ((BitConverter.ToUInt32(b, (int)(at + clr - va) + 16) & 0x2) == 0) return "64-bit";
      }
      return Encoding.ASCII.GetString(b).IndexOf("requestedExecutionLevel", StringComparison.OrdinalIgnoreCase) >= 0 ? "32-bit with manifest" : "32-bit without manifest";
    }
  }
}
'@
}

function New-TestProgram {
    param([Parameter(Mandatory = $true)][string]$Folder)
    $csc = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319\csc.exe'
    if (-not (Test-Path -LiteralPath $csc)) { throw 'The C# compiler that ships with Windows (.NET Framework 4) was not found.' }
    $source = Join-Path $Folder 'empty.cs'; $manifest = Join-Path $Folder 'app.manifest'
    'class P { static int Main(string[] a) { if (a.Length > 0) System.Console.Write(string.Join("|", a)); return a.Length; } }' | Set-Content -LiteralPath $source -Encoding ASCII
    '<?xml version="1.0"?><assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0"><trustInfo xmlns="urn:schemas-microsoft-com:asm.v3"><security><requestedPrivileges><requestedExecutionLevel level="asInvoker" uiAccess="false"/></requestedPrivileges></security></trustInfo></assembly>' | Set-Content -LiteralPath $manifest -Encoding ASCII
    $made = [ordered]@{ Without = 'x86', '/nowin32manifest'; With = 'x86', "/win32manifest:$manifest"; X64 = 'x64', '/nowin32manifest'; AnyCpu = 'anycpu', '/nowin32manifest' }
    $out = @{}
    foreach ($k in $made.Keys) {
        $exe = Join-Path $Folder "$k.exe"
        & $csc /nologo "/platform:$($made[$k][0])" $made[$k][1] "/out:$exe" $source | Out-Null
        if ($LASTEXITCODE -ne 0) { throw "Could not build $k.exe" }
        $out[$k] = $exe
    }
    $out
}

function Measure-Leak {
    param([Parameter(Mandatory = $true)][scriptblock]$Action, [int]$Times = 20)
    $before = [LuafvLeak.Native]::LeakedHandles()
    for ($i = 0; $i -lt $Times; $i++) { & $Action | Out-Null }
    Start-Sleep -Milliseconds 1200
    [LuafvLeak.Native]::LeakedHandles() - $before
}

if ($LoadOnly) { return }

switch ($PSCmdlet.ParameterSetName) {
    'Inspect' {
        $file = (Resolve-Path -LiteralPath $Inspect).ProviderPath
        $kind = [LuafvLeak.Native]::Inspect($file)
        [pscustomobject]@{ File = $file; Kind = $kind; TriggersLeak = ($kind -eq '32-bit without manifest') }
    }
    'Run' {
        $file = (Get-Command -Name $Run -CommandType Application -ErrorAction Stop | Select-Object -First 1).Source
        if ($PSCmdlet.ShouldProcess($file, 'Start with UAC file virtualization off, for this run only')) {
            exit [LuafvLeak.Native]::Run($file, $Arguments)
        }
    }
    'SelfTest' {
        $dir = Join-Path ([IO.Path]::GetTempPath()) ('luafv-leak-' + [guid]::NewGuid().ToString('N'))
        if (-not $PSCmdlet.ShouldProcess("$Rounds rounds of $Count starts of small generated programs", 'Measure (on an affected PC this leaves about 2 handles per start until reboot)')) { return }
        New-Item -ItemType Directory -Path $dir | Out-Null
        try {
            $p = New-TestProgram -Folder $dir
            $cases = [ordered]@{
                WithManifest            = { & $p.With }
                WithoutManifest         = { & $p.Without }
                WithoutManifestUsingRun = { [LuafvLeak.Native]::Run($p.Without, '') }
            }
            $got = @{}; foreach ($k in $cases.Keys) { $got[$k] = New-Object Collections.ArrayList }
            # Other programs may leak at the same time (a Git fetch, for example): interleave and use medians.
            for ($r = 0; $r -lt $Rounds; $r++) { foreach ($k in $cases.Keys) { [void]$got[$k].Add((Measure-Leak $cases[$k] $Count)) } }
            $m = @{}; foreach ($k in $cases.Keys) { $m[$k] = @($got[$k] | Sort-Object)[[math]::Floor($Rounds / 2)] }
            [pscustomobject]@{
                StartsPerRound = $Count; Rounds = $Rounds
                WithManifest = $m.WithManifest; WithoutManifest = $m.WithoutManifest; WithoutManifestUsingRun = $m.WithoutManifestUsingRun
                Affected = (($m.WithoutManifest - $m.WithManifest) -ge $Count)
            }
        } finally { Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue }
    }
    'Watch' {
        $start = [LuafvLeak.Native]::LeakedHandles(); $seen = @{}; $hits = @{}
        foreach ($x in [LuafvLeak.Native]::Processes()) { $seen["$($x.Pid)/$($x.Created)"] = $true }
        Write-Host "Watching for $Watch s. Use the PC as usual."
        $clock = [Diagnostics.Stopwatch]::StartNew()
        while ($clock.Elapsed.TotalSeconds -lt $Watch) {
            foreach ($x in [LuafvLeak.Native]::Processes()) {
                $key = "$($x.Pid)/$($x.Created)"
                if ($seen.ContainsKey($key)) { continue }
                $seen[$key] = $true; $path = $null
                if ([LuafvLeak.Native]::Virtualized($x.Pid, [ref]$path) -eq 1) {
                    $id = if ($path) { $path } else { $x.Name }
                    $hits[$id] = 1 + [int]$hits[$id]
                }
            }
            Start-Sleep -Milliseconds 25
        }
        $grew = [LuafvLeak.Native]::LeakedHandles() - $start
        $hits.GetEnumerator() | Sort-Object Value -Descending | ForEach-Object { [pscustomobject]@{ Starts = $_.Value; Program = $_.Key } }
        Write-Host "Leaked handles in that time: $grew"
        if (-not $hits.Count) { Write-Host 'No virtualized program started. Very short-lived ones can be missed.' }
    }
    default {
        # Each reading stands alone: a locked-down session can refuse one and allow the rest.
        $missing = [ordered]@{}
        function Read-Part {
            param([string]$Name, [scriptblock]$From)
            try { & $From }
            catch { $missing[$Name] = $_.Exception.Message.Trim(); $null }
        }
        $windows = Read-Part 'Windows' {
            $cv = Get-ItemProperty 'HKLM:\SOFTWARE\Microsoft\Windows NT\CurrentVersion'
            "$($cv.DisplayVersion) $($cv.CurrentBuild).$($cv.UBR)"
        }
        $driver = Read-Part 'LuafvVersion' {
            $sys = Join-Path $env:WINDIR 'System32\drivers\luafv.sys'
            if (Test-Path -LiteralPath $sys) { (Get-Item -LiteralPath $sys).VersionInfo.ProductVersion } else { 'not present' }
        }
        $boot = Read-Part 'HoursSinceBoot' { (Get-CimInstance Win32_OperatingSystem).LastBootUpTime }
        $leaked = Read-Part 'MatchingHandles' { [LuafvLeak.Native]::LeakedHandles() }
        $pool = Read-Part 'LuafPoolMB' { [math]::Round([LuafvLeak.Native]::LuafPoolBytes() / 1MB, 1) }
        $hours = if ($null -ne $boot) { [math]::Max(0.1, ((Get-Date) - $boot).TotalHours) }
        $verdict = if ($null -ne $leaked -and $leaked -ge 1000) {
            'Likely affected. Confirm with -SelfTest (it leaks a little on an affected PC), then find the program with -Watch 120.'
        } elseif ($missing.Count) {
            'Unknown: the check is incomplete. This does not mean your PC is fine.'
        } else {
            'No clear sign yet. Confirm with -SelfTest (it leaks a little on an affected PC).'
        }
        $unknown = 'unknown'
        [pscustomobject]@{
            Windows = if ($null -ne $windows) { $windows } else { $unknown }
            LuafvVersion = if ($null -ne $driver) { $driver } else { $unknown }
            HoursSinceBoot = if ($null -ne $hours) { [math]::Round($hours, 1) } else { $unknown }
            MatchingHandles = if ($null -ne $leaked) { $leaked } else { $unknown }
            PerHour = if ($null -ne $leaked -and $null -ne $hours) { [math]::Round($leaked / $hours) } else { $unknown }
            LuafPoolMB = if ($null -ne $pool) { $pool } else { $unknown }
            Verdict = $verdict
        }
        if ($missing.Count) {
            Write-Host 'Could not read:'
            foreach ($k in $missing.Keys) { Write-Host "  $k : $($missing[$k])" }
            Write-Host 'The other values above were read. Try again from a normal PowerShell window.'
            exit 3
        }
    }
}
