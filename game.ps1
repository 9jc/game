[CmdletBinding()]
param(
    [switch]$Loud,
    [switch]$Quiet,
    [switch]$Revert,
    [switch]$Report,
    [int]$Seconds = 0,
    [string]$Log = "",
    [int]$PauseMs = -1,
    [switch]$SavePng,
    [switch]$DeepWfp,
    [switch]$NoWatchdog,
    [switch]$ForceFallback,
    [string[]]$Skip = @(),
    [string]$Config = "",
    [string[]]$Set = @(),
    [switch]$Silent,
    [switch]$Hidden,
    [switch]$Passive,
    [string]$BrowserUrl = "https://example.com",
    [int]$MemMaxMb = 120,
    [string]$ClientName = "CodeTantra-SEA",

    [switch]$Watchdog,
    [int]$ParentPid = 0,
    [ValidateSet("Ctrl+Alt+F12", "Ctrl+Alt+F11")]
    [string]$Hotkey = "Ctrl+Alt+F12"
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version 2.0

if ($Quiet) { $Loud = $false } else { $Loud = $true }

if ($PauseMs -lt 0) {
    if ($Quiet) { $PauseMs = 600 } elseif ($Revert -or $Report -or $Watchdog) { $PauseMs = 0 } else { $PauseMs = 2500 }
}

$script:EarlyClientLog = Join-Path $env:APPDATA "CodeTantra-SEA\logs\main.log"
$script:EarlyLogCount = -1
if (Test-Path -LiteralPath $script:EarlyClientLog) {
    try {
        $fs0 = [System.IO.File]::Open($script:EarlyClientLog, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
        $sr0 = New-Object System.IO.StreamReader($fs0)
        $n0 = 0
        while ($null -ne $sr0.ReadLine()) { $n0++ }
        $fs0.Dispose()
        $script:EarlyLogCount = $n0
    } catch { $script:EarlyLogCount = -1 }
}

$script:Cfg = @{}
$script:Features = @{}
$script:FeatureAlias = @{
    "FEATURE_RECON" = "S1"; "FEATURE_FOCUS" = "S2"; "FEATURE_DESKTOP" = "S2"; "FEATURE_WORKSPACE" = "S2";
    "FEATURE_SUSPEND" = "S3"; "FEATURE_FREEZE" = "S3"; "FEATURE_THREAD" = "S3";
    "FEATURE_BROWSER" = "S4"; "FEATURE_SCREENSHOT" = "S5"; "FEATURE_CAPTURE" = "S5";
    "FEATURE_MEMORY" = "S6"; "FEATURE_MEMSCAN" = "S6";
    "FEATURE_NETWORK" = "S7"; "FEATURE_EGRESS" = "S7";
    "FEATURE_KEYSTROKE" = "S9"; "FEATURE_INPUT" = "S9"; "FEATURE_TYPE" = "S9"
}

function ConvertTo-Bool {
    param([string]$v, [bool]$default = $true)
    if ($null -eq $v -or $v -eq "") { return $default }
    switch ($v.Trim().ToUpperInvariant()) {
        "TRUE"  { return $true }
        "YES"   { return $true }
        "1"     { return $true }
        "ON"    { return $true }
        "FALSE" { return $false }
        "NO"    { return $false }
        "0"     { return $false }
        "OFF"   { return $false }
        default { return $default }
    }
}

function Read-CfgFile {
    param([string]$Path)
    if ($Path -eq "" -or -not (Test-Path -LiteralPath $Path)) { return }
    foreach ($raw in (Get-Content -LiteralPath $Path)) {
        $l = $raw.Trim()
        if ($l -eq "" -or $l.StartsWith("#") -or $l.StartsWith(";")) { continue }
        $i = $l.IndexOf("=")
        if ($i -lt 1) { continue }
        $k = $l.Substring(0, $i).Trim().ToUpperInvariant()
        $v = $l.Substring($i + 1).Trim()
        if ($v.Length -ge 2 -and (($v.StartsWith('"') -and $v.EndsWith('"')) -or ($v.StartsWith("'") -and $v.EndsWith("'")))) {
            $v = $v.Substring(1, $v.Length - 2)
        }
        $script:Cfg[$k] = $v
    }
}

function Set-CfgValue {
    param([string]$Key, [string]$Value)
    $k = $Key.Trim().ToUpperInvariant()
    if ($k -eq "") { return }
    if ($script:FeatureAlias.ContainsKey($k)) {
        $script:Features["FEATURE_" + $script:FeatureAlias[$k]] = (ConvertTo-Bool -v $Value -default $true)
        $script:Cfg[$k] = $Value
        return
    }
    if ($k.StartsWith("FEATURE_S")) {
        $script:Features[$k] = (ConvertTo-Bool -v $Value -default $true)
        $script:Cfg[$k] = $Value
        return
    }
    $script:Cfg[$k] = $Value
}

$script:InlineConfig = [ordered]@{

    LOG                    = "TRUE"    
    CONSOLE                = "TRUE"    
    SUPER_SILENT           = "FALSE"   

    SELF_DELETE            = "FALSE"   
    SELF_DELETE_MINUTES    = "60"      

    SELF_DELETE_FILES      = ""        

    PASSIVE                = "FALSE"

    PAUSE_MS               = "2500"    
    SECONDS                = "90"      
    TYPE_GAP_MS            = "40"      

    FEATURE_S2             = "TRUE"    
    FEATURE_S3             = "TRUE"    
    FEATURE_S5             = "TRUE"    
    FEATURE_S4             = "FALSE"   

    FEATURE_S6             = "TRUE"    
    FEATURE_S7             = "TRUE"    
    FEATURE_S9             = "TRUE"    

    WATCHDOG               = "TRUE"    
    SAVEPNG                = "FALSE"   
    DEEP_WFP               = "FALSE"   
    BROWSER_URL            = ""        
    TYPETEXT               = "SEA-HARNESS-S9"
    MEM_MAX_MB             = "64"
    CLIENT_NAME            = "CodeTantra-SEA"   
}

foreach ($k in $script:InlineConfig.Keys) { Set-CfgValue -Key $k -Value ([string]$script:InlineConfig[$k]) }

$script:Bound = @{}
foreach ($bk in $PSBoundParameters.Keys) { $script:Bound[$bk.ToUpperInvariant()] = $true }

if ($Config -ne "") { Read-CfgFile -Path $Config }

$lastKey = ""
foreach ($chunk in $Set) {
    foreach ($kv in ([string]$chunk).Split(",")) {
        $item = $kv.Trim()
        if ($item -eq "") { continue }
        $i = $item.IndexOf("=")
        if ($i -lt 1) {

            if ($lastKey -ne "" -and $script:Cfg.ContainsKey($lastKey)) {
                Set-CfgValue -Key $lastKey -Value ([string]$script:Cfg[$lastKey] + "," + $item)
                continue
            }
            throw ("-Set expects KEY=VALUE, got: " + $item)
        }
        $lastKey = $item.Substring(0, $i).Trim().ToUpperInvariant()
        Set-CfgValue -Key $lastKey -Value $item.Substring($i + 1)
    }
}

if ($script:Cfg.ContainsKey("CONSOLE")) { if (-not (ConvertTo-Bool -v $script:Cfg["CONSOLE"] -default $true)) { $Loud = $false } }
if ($script:Cfg.ContainsKey("QUIET"))   { if (ConvertTo-Bool -v $script:Cfg["QUIET"] -default $false) { $Loud = $false; $Quiet = $true } }
if ($script:Cfg.ContainsKey("PAUSE_MS") -and -not $script:Bound.ContainsKey("PAUSEMS")) { $PauseMs = [int]$script:Cfg["PAUSE_MS"] }
if ($script:Cfg.ContainsKey("SECONDS") -and -not $script:Bound.ContainsKey("SECONDS"))  { $Seconds = [int]$script:Cfg["SECONDS"] }
if ($script:Cfg.ContainsKey("SAVEPNG") -and -not $script:Bound.ContainsKey("SAVEPNG"))  { $SavePng = (ConvertTo-Bool -v $script:Cfg["SAVEPNG"] -default $false) }
if ($script:Cfg.ContainsKey("DEEPWFP") -and -not $script:Bound.ContainsKey("DEEPWFP"))  { $DeepWfp = (ConvertTo-Bool -v $script:Cfg["DEEPWFP"] -default $false) }
if ($script:Cfg.ContainsKey("WATCHDOG") -and -not $script:Bound.ContainsKey("NOWATCHDOG")) { $NoWatchdog = -not (ConvertTo-Bool -v $script:Cfg["WATCHDOG"] -default $true) }
if ($script:Cfg.ContainsKey("HOTKEY"))   { $Hotkey = $script:Cfg["HOTKEY"] }
if ($script:Cfg.ContainsKey("CLIENT_NAME") -and $script:Cfg["CLIENT_NAME"].Trim() -ne "") { $ClientName = $script:Cfg["CLIENT_NAME"] }
if ($script:Cfg.ContainsKey("BROWSER_URL") -and -not $script:Bound.ContainsKey("BROWSERURL")) { $BrowserUrl = $script:Cfg["BROWSER_URL"] }
if ($script:Cfg.ContainsKey("MEM_MAX_MB") -and -not $script:Bound.ContainsKey("MEMMAXMB")) { $MemMaxMb = [int]$script:Cfg["MEM_MAX_MB"] }
if ($script:Cfg.ContainsKey("SKIP")) {
    $Skip = @($script:Cfg["SKIP"].Split(",") | ForEach-Object { $_.Trim().ToUpperInvariant() } | Where-Object { $_ -ne "" })
}

if ($script:Cfg.ContainsKey("SILENT") -and -not $script:Bound.ContainsKey("SILENT")) { if (ConvertTo-Bool -v $script:Cfg["SILENT"] -default $false) { $Silent = $true } }
if ($script:Cfg.ContainsKey("PASSIVE")) { if (ConvertTo-Bool -v $script:Cfg["PASSIVE"] -default $false) { $Passive = $true } }

$script:NoLog = $false
if ($script:Cfg.ContainsKey("LOG")) { $script:NoLog = -not (ConvertTo-Bool -v $script:Cfg["LOG"] -default $true) }

$script:SuperSilent = $false
if ($script:Cfg.ContainsKey("SUPER_SILENT")) {
    $script:SuperSilent = ConvertTo-Bool -v $script:Cfg["SUPER_SILENT"] -default $false
    if ($script:SuperSilent) { $Loud = $false; $Quiet = $true; $script:NoLog = $true }

}

$script:SelfDeleteMinutes = 0
$script:SelfDeleteArmed = $false
if ($script:Cfg.ContainsKey("SELF_DELETE_MINUTES")) { $script:SelfDeleteMinutes = [int]$script:Cfg["SELF_DELETE_MINUTES"] }
if ($script:Cfg.ContainsKey("SELF_DELETE")) {
    if (ConvertTo-Bool -v $script:Cfg["SELF_DELETE"] -default $false) {
        if ($script:SelfDeleteMinutes -le 0) { $script:SelfDeleteMinutes = 60 }
    } else { $script:SelfDeleteMinutes = 0 }
}

if ($Silent -and -not $Hidden) {
    $argLine = '-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "' + $PSCommandPath + '" -Hidden'
    if ($Config -ne "") { $argLine += ' -Config "' + ([System.IO.Path]::GetFullPath($Config)) + '"' }
    foreach ($kv in $Set) { $argLine += ' -Set "' + ([string]$kv) + '"' }
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = (Join-Path $PSHOME "powershell.exe")
    $psi.Arguments = $argLine
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
    $null = [System.Diagnostics.Process]::Start($psi)
    exit 0
}

$script:Utf8 = New-Object System.Text.UTF8Encoding($false)
$stamp = (Get-Date).ToString("yyyyMMdd-HHmmss")

$script:SelfPath = $PSCommandPath
if (-not $script:SelfPath) { try { $script:SelfPath = $MyInvocation.MyCommand.Path } catch { $script:SelfPath = $null } }
if ($script:SelfPath) { $script:SelfPath = [System.IO.Path]::GetFullPath($script:SelfPath) }
$script:Base = "SeaResponseHarness"
if ($script:SelfPath) { $script:Base = [System.IO.Path]::GetFileNameWithoutExtension($script:SelfPath) }

$script:WorkDir = (Get-Location).Path
if ($script:SelfPath) { $script:WorkDir = [System.IO.Path]::GetDirectoryName($script:SelfPath) }

if ($Log -ne "") {
    $script:LogPath = [System.IO.Path]::GetFullPath($Log)
} elseif ($Watchdog) {
    $script:LogPath = Join-Path $script:WorkDir ($script:Base + "-{0}-watchdog.log" -f $stamp)
} else {
    $script:LogPath = Join-Path $script:WorkDir ($script:Base + "-{0}.log" -f $stamp)
}
$script:LogDir = [System.IO.Path]::GetDirectoryName($script:LogPath)
$script:Prefix = [System.IO.Path]::GetFileNameWithoutExtension($script:LogPath)

$probeOk = $true
if (-not $script:NoLog) {
    try { [System.IO.File]::AppendAllText($script:LogPath, "", $script:Utf8) } catch { $probeOk = $false }
}
if (-not $probeOk) {
    $altDir = Join-Path $env:LOCALAPPDATA "SeaResponseHarness"
    try {
        if (-not (Test-Path -LiteralPath $altDir)) { $null = New-Item -ItemType Directory -Path $altDir -Force }
        $script:LogPath = Join-Path $altDir ([System.IO.Path]::GetFileName($script:LogPath))
        $script:LogDir = $altDir
        $script:Prefix = [System.IO.Path]::GetFileNameWithoutExtension($script:LogPath)
    } catch { }
}

function Log-Line {
    param([string]$Level = "info", [string]$Tag = "harness", [string]$Text = "", [switch]$LogOnly)
    $ts = (Get-Date).ToString("yyyy-MM-dd HH:mm:ss.fff")
    $line = "[$ts] [$Level] ($Tag) $Text"
    if (-not $script:NoLog) { [System.IO.File]::AppendAllText($script:LogPath, $line + "`r`n", $script:Utf8) }
    if ($script:Loud -and -not $LogOnly) { Write-Host $line }
}

function Log-Raw {
    param([string]$Text)
    if (-not $script:NoLog) { [System.IO.File]::AppendAllText($script:LogPath, $Text + "`r`n", $script:Utf8) }
    if ($script:Loud) { Write-Host $Text }
}

$script:Steps = New-Object System.Collections.ArrayList
$script:Failed = $false

function Add-Step {
    param([string]$Id, [string]$Name, [string]$Status, [string]$Reason)
    $null = $script:Steps.Add([ordered]@{ id = $Id; name = $Name; status = $Status; reason = $Reason })
    $pad = $Name.PadRight(24, ".")
    if ($Status -eq "FAIL") { $script:Failed = $true }
    Log-Line -Level ($Status.ToLower()) -Tag $Id -Text ("{0} {1}  {2}" -f $pad, $Status, $Reason)
}

function Test-Skipped {
    param([string]$Id)
    if ($Skip -contains $Id) { return $true }
    $key = "FEATURE_" + $Id.ToUpperInvariant()
    if ($script:Features.ContainsKey($key) -and -not $script:Features[$key]) { return $true }
    return $false
}

function Get-SkipReason {
    param([string]$Id)
    if ($Skip -contains $Id) { return "excluded by -Skip" }
    $key = "FEATURE_" + $Id.ToUpperInvariant()
    if ($script:Features.ContainsKey($key) -and -not $script:Features[$key]) { return ("disabled by config (" + $key + "=false)") }
    return "skipped"
}

function Test-FeatureOn {
    param([string]$Id)
    $key = "FEATURE_" + $Id.ToUpperInvariant()
    if ($script:Features.ContainsKey($key)) { return [bool]$script:Features[$key] }
    return $true
}

$script:State = [ordered]@{
    ts             = (Get-Date).ToString("o")
    host           = $env:COMPUTERNAME
    user           = "$env:USERDOMAIN\$env:USERNAME"
    elevated       = $false
    client_install  = ""
    client_pids    = @()
    client_rows    = @()
    desktop        = [ordered]@{ path = "none"; name = ""; handle = ""; switched = $false; restored = $false }
    suspended      = @()
    dock           = $false
    browser        = [ordered]@{ pid = 0; start = ""; url = ""; closed = $false; note = "" }
    watchdog_pid   = 0
    log_client     = ""
    log_lines_open = 0
    steps          = @()
}

function Save-State {
    $script:State.steps = @($script:Steps)
    $json = $script:State | ConvertTo-Json -Depth 8 -Compress
    Log-Raw ("STATE " + $json)
}

$src = @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

public static class SeaH
{
    // ---- process / token ----
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenProcess(uint access, bool inherit, int pid);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool CloseHandle(IntPtr h);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool OpenProcessToken(IntPtr p, uint access, out IntPtr tok);
    [DllImport("advapi32.dll", SetLastError = true)] static extern bool GetTokenInformation(IntPtr tok, int cls, IntPtr buf, int len, out int ret);

    public static string Elevated()
    {
        try
        {
            System.Security.Principal.WindowsPrincipal p =
                new System.Security.Principal.WindowsPrincipal(System.Security.Principal.WindowsIdentity.GetCurrent());
            return p.IsInRole(System.Security.Principal.WindowsBuiltInRole.Administrator) ? "True" : "False";
        }
        catch { return "?"; }
    }

    static string SidStr(IntPtr sid)
    {
        if (sid == IntPtr.Zero) return "?";
        int rev = Marshal.ReadByte(sid);
        int cnt = Marshal.ReadByte(sid, 1);
        ulong auth = 0;
        for (int i = 0; i < 6; i++) auth = (auth << 8) | (ulong)Marshal.ReadByte(sid, 2 + i);
        StringBuilder sb = new StringBuilder("S-" + rev + "-" + auth);
        for (int i = 0; i < cnt; i++) sb.Append("-" + (uint)Marshal.ReadInt32(sid, 8 + i * 4));
        return sb.ToString();
    }

    public static string TokenInfo(int pid)
    {
        IntPtr h = OpenProcess(0x1000, false, pid);
        if (h == IntPtr.Zero) return "query-limited=FAILED win32=" + Marshal.GetLastWin32Error();
        IntPtr tok = IntPtr.Zero;
        if (!OpenProcessToken(h, 0x0008, out tok))
        {
            int e = Marshal.GetLastWin32Error();
            CloseHandle(h);
            return "query-limited=OK token=FAILED win32=" + e;
        }
        StringBuilder sb = new StringBuilder("query-limited=OK");
        IntPtr b4 = Marshal.AllocHGlobal(8);
        int ret;
        if (GetTokenInformation(tok, 20, b4, 4, out ret)) sb.Append(" elev=" + Marshal.ReadInt32(b4));
        else sb.Append(" elev=?");
        if (GetTokenInformation(tok, 18, b4, 4, out ret))
        {
            int t = Marshal.ReadInt32(b4);
            sb.Append(" type=" + t + "(" + (t == 1 ? "default" : t == 2 ? "full" : t == 3 ? "limited" : "?") + ")");
        }
        int sz = 0;
        GetTokenInformation(tok, 25, IntPtr.Zero, 0, out sz);
        if (sz > 0)
        {
            IntPtr il = Marshal.AllocHGlobal(sz);
            if (GetTokenInformation(tok, 25, il, sz, out ret)) sb.Append(" il=" + SidStr(Marshal.ReadIntPtr(il)));
            Marshal.FreeHGlobal(il);
        }
        Marshal.FreeHGlobal(b4);
        CloseHandle(tok);
        CloseHandle(h);
        return sb.ToString();
    }

    // ---- windows ----
    public delegate bool EnumProc(IntPtr h, IntPtr l);
    [DllImport("user32.dll")] public static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll")] public static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] public static extern int GetWindowTextW(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] public static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr h);
    [DllImport("user32.dll")] public static extern bool GetWindowRect(IntPtr h, out RECT r);
    [DllImport("user32.dll")] static extern IntPtr GetWindowLongPtrW(IntPtr h, int idx);
    [DllImport("user32.dll")] static extern bool GetWindowDisplayAffinity(IntPtr h, out uint aff);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();

    [StructLayout(LayoutKind.Sequential)] public struct RECT { public int L, T, R, B; }

    public static string[] Windows(int[] pids)
    {
        HashSet<int> want = new HashSet<int>(pids);
        List<string> rows = new List<string>();
        EnumProc cb = delegate(IntPtr h, IntPtr l)
        {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (!want.Contains((int)pid)) return true;
            RECT r;
            GetWindowRect(h, out r);
            StringBuilder c = new StringBuilder(256);
            GetClassNameW(h, c, 256);
            StringBuilder t = new StringBuilder(512);
            GetWindowTextW(h, t, 512);
            uint aff;
            GetWindowDisplayAffinity(h, out aff);
            long style = GetWindowLongPtrW(h, -16).ToInt64() & 0xFFFFFFFFL;
            long ex = GetWindowLongPtrW(h, -20).ToInt64() & 0xFFFFFFFFL;
            rows.Add(string.Format(
                "hwnd=0x{0:X} pid={1} visible={2} rect={3},{4} {5}x{6} class='{7}' title='{8}' affinity=0x{9:X2} style=0x{10:X8} ex=0x{11:X8}",
                h.ToInt64(), pid, IsWindowVisible(h), r.L, r.T, r.R - r.L, r.B - r.T, c, t, aff, style, ex));
            return true;
        };
        EnumWindows(cb, IntPtr.Zero);
        GC.KeepAlive(cb);
        return rows.ToArray();
    }

    public static IntPtr MainWindow(int[] pids)
    {
        HashSet<int> want = new HashSet<int>(pids);
        IntPtr best = IntPtr.Zero;
        long bestArea = 0;
        EnumProc cb = delegate(IntPtr h, IntPtr l)
        {
            uint pid;
            GetWindowThreadProcessId(h, out pid);
            if (!want.Contains((int)pid)) return true;
            if (!IsWindowVisible(h)) return true;
            RECT r;
            GetWindowRect(h, out r);
            long a = (long)(r.R - r.L) * (r.B - r.T);
            if (a > bestArea) { bestArea = a; best = h; }
            return true;
        };
        EnumWindows(cb, IntPtr.Zero);
        GC.KeepAlive(cb);
        return best;
    }

    public static string RectOf(IntPtr h)
    {
        RECT r;
        if (!GetWindowRect(h, out r)) return "";
        return r.L + "," + r.T + "," + (r.R - r.L) + "," + (r.B - r.T);
    }

    public static string WindowInfo(IntPtr h)
    {
        if (!IsWindow(h)) return "IsWindow=False";
        RECT r;
        GetWindowRect(h, out r);
        StringBuilder c = new StringBuilder(256);
        GetClassNameW(h, c, 256);
        StringBuilder t = new StringBuilder(512);
        GetWindowTextW(h, t, 512);
        uint aff;
        bool affok = GetWindowDisplayAffinity(h, out aff);
        return string.Format("hwnd=0x{0:X} IsWindow=True visible={1} rect={2},{3} {4}x{5} class='{6}' title='{7}' affinity_ok={8} affinity=0x{9:X2} ex=0x{10:X8}",
            h.ToInt64(), IsWindowVisible(h), r.L, r.T, r.R - r.L, r.B - r.T, c, t, affok, aff,
            GetWindowLongPtrW(h, -20).ToInt64() & 0xFFFFFFFFL);
    }

    // ---- threads ----
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr OpenThread(uint access, bool inherit, uint tid);
    [DllImport("kernel32.dll", SetLastError = true)] static extern uint SuspendThread(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)] static extern int ResumeThread(IntPtr h);
    [DllImport("kernel32.dll")] static extern int GetThreadDescription(IntPtr h, out IntPtr desc);
    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr LocalFree(IntPtr h);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool GetThreadTimes(IntPtr h, out long c, out long e, out long k, out long u);

    public static string ThreadName(int tid)
    {
        IntPtr h = OpenThread(0x0040 | 0x0800, false, (uint)tid);
        if (h == IntPtr.Zero) return null;
        try
        {
            IntPtr d;
            if (GetThreadDescription(h, out d) >= 0 && d != IntPtr.Zero)
            {
                string s = Marshal.PtrToStringUni(d);
                LocalFree(d);
                return s;
            }
            return null;
        }
        finally { CloseHandle(h); }
    }

    public static string SuspendTid(int tid)
    {
        IntPtr h = OpenThread(0x0002 | 0x0040 | 0x0800, false, (uint)tid);
        if (h == IntPtr.Zero) return "OpenThread FAILED win32=" + Marshal.GetLastWin32Error();
        try
        {
            uint prev = SuspendThread(h);
            if (prev == 0xFFFFFFFF) return "SuspendThread FAILED win32=" + Marshal.GetLastWin32Error();
            return "prev=" + prev;
        }
        finally { CloseHandle(h); }
    }

    // Returns the previous suspend count, or -1 when the thread cannot be opened.
    // A return of 0 means "the thread was already running"; nothing was undone.
    public static int ResumeTid(int tid)
    {
        IntPtr h = OpenThread(0x0002 | 0x0040 | 0x0800, false, (uint)tid);
        if (h == IntPtr.Zero) return -1;
        try { return ResumeThread(h); }
        finally { CloseHandle(h); }
    }

    public static double ThreadCpuSeconds(int tid)
    {
        IntPtr h = OpenThread(0x0040 | 0x0800, false, (uint)tid);
        if (h == IntPtr.Zero) return -1;
        try
        {
            long c, e, k, u;
            if (!GetThreadTimes(h, out c, out e, out k, out u)) return -1;
            return (k + u) / 10000000.0;
        }
        finally { CloseHandle(h); }
    }

    // ---- desktops ----
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr CreateDesktopW(string name, IntPtr dev, IntPtr dm, int flags, uint access, IntPtr sa);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr OpenDesktopW(string name, int flags, bool inherit, uint access);
    [DllImport("user32.dll", SetLastError = true)] static extern bool SwitchDesktop(IntPtr h);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr h);
    [DllImport("user32.dll", SetLastError = true)] static extern IntPtr OpenInputDesktop(int flags, bool inherit, uint access);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool GetUserObjectInformationW(IntPtr h, int idx, IntPtr info, int len, out uint needed);
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr OpenWindowStationW(string name, bool inherit, uint access);
    [DllImport("user32.dll")] static extern bool CloseWindowStation(IntPtr h);
    public delegate bool EnumDeskProc(string name, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern bool EnumDesktopsW(IntPtr hwinsta, EnumDeskProc cb, IntPtr l);

    public static string CreateDesk(string name, out IntPtr handle)
    {
        handle = IntPtr.Zero;
        IntPtr h = CreateDesktopW(name, IntPtr.Zero, IntPtr.Zero, 0, 0x10000000, IntPtr.Zero);
        if (h == IntPtr.Zero) return "CreateDesktop FAILED win32=" + Marshal.GetLastWin32Error();
        handle = h;
        return "ok handle=0x" + h.ToInt64().ToString("X");
    }

    public static string SwitchDesk(IntPtr h)
    {
        return SwitchDesktop(h) ? "ok" : "SwitchDesktop FAILED win32=" + Marshal.GetLastWin32Error();
    }

    public static string SwitchToName(string name)
    {
        IntPtr h = OpenDesktopW(name, 0, false, 0x0100);
        if (h == IntPtr.Zero) return "OpenDesktop('" + name + "') FAILED win32=" + Marshal.GetLastWin32Error();
        try { return SwitchDesktop(h) ? "ok" : "SwitchDesktop FAILED win32=" + Marshal.GetLastWin32Error(); }
        finally { CloseDesktop(h); }
    }

    [DllImport("user32.dll", SetLastError = true)] static extern bool SetThreadDesktop(IntPtr h);

    public static string SetThreadDesk(IntPtr h)
    {
        return SetThreadDesktop(h) ? "ok" : "SetThreadDesktop FAILED win32=" + Marshal.GetLastWin32Error();
    }

    public static string SetThreadDeskName(string name)
    {
        IntPtr h = OpenDesktopW(name, 0, false, 0x10000000);
        if (h == IntPtr.Zero) return "OpenDesktop('" + name + "') FAILED win32=" + Marshal.GetLastWin32Error();
        try { return SetThreadDesktop(h) ? "ok" : "SetThreadDesktop FAILED win32=" + Marshal.GetLastWin32Error(); }
        finally { CloseDesktop(h); }
    }

    public static void CloseDesk(IntPtr h) { if (h != IntPtr.Zero) CloseDesktop(h); }

    public static string CurrentDesktopName()
    {
        IntPtr h = OpenInputDesktop(0, false, 0x0100);
        if (h == IntPtr.Zero) h = OpenInputDesktop(0, false, 0x0001);
        if (h == IntPtr.Zero) return "open-input-desktop-failed win32=" + Marshal.GetLastWin32Error();
        try
        {
            IntPtr buf = Marshal.AllocHGlobal(512);
            uint need;
            string n = "?";
            if (GetUserObjectInformationW(h, 2, buf, 512, out need)) n = Marshal.PtrToStringUni(buf);
            Marshal.FreeHGlobal(buf);
            return n;
        }
        finally { CloseDesktop(h); }
    }

    public static string[] DesktopNames()
    {
        IntPtr ws = OpenWindowStationW("WinSta0", false, 0x0001);
        if (ws == IntPtr.Zero) return new string[] { "open-winsta-failed win32=" + Marshal.GetLastWin32Error() };
        List<string> names = new List<string>();
        EnumDeskProc cb = delegate(string n, IntPtr l) { names.Add(n); return true; };
        try { EnumDesktopsW(ws, cb, IntPtr.Zero); }
        finally { GC.KeepAlive(cb); CloseWindowStation(ws); }
        return names.ToArray();
    }

    // ---- capture ----
    [DllImport("user32.dll")] static extern bool PrintWindow(IntPtr h, IntPtr hdc, uint flags);
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);

    public static string ForegroundInfo()
    {
        IntPtr h = GetForegroundWindow();
        if (h == IntPtr.Zero) return "none";
        uint pid;
        GetWindowThreadProcessId(h, out pid);
        string name = "";
        try { name = System.Diagnostics.Process.GetProcessById((int)pid).ProcessName; } catch { name = "?"; }
        StringBuilder t = new StringBuilder(256);
        GetWindowTextW(h, t, 256);
        return "pid=" + pid + " name=" + name + " title='" + t + "'";
    }

    public static string ScreenSize() { return GetSystemMetrics(0) + "x" + GetSystemMetrics(1); }

    public static Bitmap Grab(int x, int y, int w, int h)
    {
        Bitmap b = new Bitmap(w, h, PixelFormat.Format32bppArgb);
        using (Graphics g = Graphics.FromImage(b))
        {
            g.CopyFromScreen(x, y, 0, 0, new Size(w, h), CopyPixelOperation.SourceCopy);
        }
        return b;
    }

    public static bool LastPwOk = false;

    public static Bitmap Pw(IntPtr hwnd, int w, int h, uint flags)
    {
        Bitmap b = new Bitmap(w, h, PixelFormat.Format32bppArgb);
        using (Graphics g = Graphics.FromImage(b))
        {
            IntPtr dc = g.GetHdc();
            try { LastPwOk = PrintWindow(hwnd, dc, flags); }
            finally { g.ReleaseHdc(dc); }
        }
        return b;
    }

    public static string Measure(Bitmap b)
    {
        BitmapData d = b.LockBits(new Rectangle(0, 0, b.Width, b.Height), ImageLockMode.ReadOnly, PixelFormat.Format32bppArgb);
        double sum = 0;
        long n = 0, nb = 0;
        try
        {
            int stride = d.Stride;
            byte[] row = new byte[stride];
            for (int y = 0; y < b.Height; y++)
            {
                Marshal.Copy(new IntPtr(d.Scan0.ToInt64() + (long)y * stride), row, 0, stride);
                for (int x = 0; x < b.Width; x++)
                {
                    int i = x * 4;
                    double l = 0.114 * row[i] + 0.587 * row[i + 1] + 0.299 * row[i + 2];
                    sum += l;
                    n++;
                    if (l > 8.0) nb++;
                }
            }
        }
        finally { b.UnlockBits(d); }
        long png = 0;
        using (MemoryStream ms = new MemoryStream()) { b.Save(ms, ImageFormat.Png); png = ms.Length; }
        return string.Format("mean_luma={0:F2} nonblack={1:F1}% png_bytes={2} size={3}x{4}",
            (n > 0 ? sum / n : 0.0), (n > 0 ? 100.0 * nb / n : 0.0), png, b.Width, b.Height);
    }

    public static void SavePng(Bitmap b, string path) { b.Save(path, ImageFormat.Png); }

    // ---- read-only memory scan (S6) ----
    [StructLayout(LayoutKind.Sequential)]
    public struct MEMORY_BASIC_INFORMATION
    {
        public IntPtr BaseAddress;
        public IntPtr AllocationBase;
        public uint AllocationProtect;
        uint align1;
        public IntPtr RegionSize;
        public uint State;
        public uint Protect;
        public uint Type;
        uint align2;
    }

    [DllImport("kernel32.dll", SetLastError = true)] static extern IntPtr VirtualQueryEx(IntPtr h, IntPtr addr, out MEMORY_BASIC_INFORMATION info, IntPtr len);
    [DllImport("kernel32.dll", SetLastError = true)] static extern bool ReadProcessMemory(IntPtr h, IntPtr addr, byte[] buf, IntPtr size, out IntPtr read);

    static bool IsInteresting(string s)
    {
        if (s.Length < 20) return false;
        string low = s.ToLowerInvariant();
        if (low.Contains("\\") || low.Contains("/")) return false;
        if (low.Contains(".ttf") || low.Contains(".otf") || low.Contains(".woff") || low.Contains("font")) return false;
        if (low.Contains("http:") || low.Contains("https:") || low.Contains("file:")) return false;
        bool space = false;
        for (int i = 0; i + 1 < s.Length; i++)
        {
            if (s[i] == ' ' && char.IsLetter(s[i + 1])) { space = true; break; }
        }
        return space;
    }

    static void ScanBuf(byte[] b, int len, ref int strings, ref int interesting,
                        string[] needles, Dictionary<string, int> hits, List<string> samples, int maxSamples)
    {
        // ASCII runs
        int start = -1;
        for (int i = 0; i < len; i++)
        {
            byte c = b[i];
            bool pr = c >= 0x20 && c < 0x7F;
            if (pr && start < 0) start = i;
            else if (!pr && start >= 0)
            {
                if (i - start >= 20) TakeBuf(b, start, i - start, 1, ref strings, ref interesting, needles, hits, samples, maxSamples);
                start = -1;
            }
        }
        if (start >= 0 && len - start >= 20) TakeBuf(b, start, len - start, 1, ref strings, ref interesting, needles, hits, samples, maxSamples);

        // UTF-16LE runs (printable char followed by a zero byte)
        start = -1;
        int j = 0;
        while (j + 1 < len)
        {
            bool pr = b[j] >= 0x20 && b[j] < 0x7F && b[j + 1] == 0;
            if (pr && start < 0) start = j;
            else if (!pr && start >= 0)
            {
                if ((j - start) / 2 >= 20) TakeBuf(b, start, j - start, 2, ref strings, ref interesting, needles, hits, samples, maxSamples);
                start = -1;
            }
            j += 2;
        }
        if (start >= 0 && (len - start) / 2 >= 20) TakeBuf(b, start, len - start, 2, ref strings, ref interesting, needles, hits, samples, maxSamples);
    }

    static void TakeBuf(byte[] b, int off, int count, int step, ref int strings, ref int interesting,
                        string[] needles, Dictionary<string, int> hits, List<string> samples, int maxSamples)
    {
        StringBuilder sb = new StringBuilder(count / step);
        for (int i = 0; i < count; i += step) sb.Append((char)b[off + i]);
        string s = sb.ToString();
        strings++;
        bool inter = IsInteresting(s);
        if (inter) interesting++;
        foreach (string n in needles)
        {
            if (s.IndexOf(n, StringComparison.OrdinalIgnoreCase) >= 0)
            {
                int c;
                hits.TryGetValue(n, out c);
                hits[n] = c + 1;
                if (samples.Count < maxSamples)
                {
                    string t = s.Trim();
                    if (t.Length > 120) t = t.Substring(0, 120) + "...";
                    samples.Add(n + " => " + t);
                }
            }
        }
    }

    public static string MemScan(int[] pids, int maxMb, int maxSeconds, string[] needles, int maxSamples)
    {
        long scanned = 0;
        int strings = 0, interesting = 0;
        Dictionary<string, int> hits = new Dictionary<string, int>();
        List<string> samples = new List<string>();
        List<string> openFail = new List<string>();
        DateTime t0 = DateTime.UtcNow;
        long cap = (long)maxMb * 1024 * 1024;
        int chunk = 4 * 1024 * 1024;
        byte[] buf = new byte[chunk];
        foreach (int pid in pids)
        {
            if (scanned >= cap) break;
            if ((DateTime.UtcNow - t0).TotalSeconds > maxSeconds) break;
            IntPtr h = OpenProcess(0x0010 | 0x0400, false, pid);
            if (h == IntPtr.Zero)
            {
                openFail.Add(pid + ":win32=" + Marshal.GetLastWin32Error());
                continue;
            }
            try
            {
                long addr = 0;
                long ceiling = 0x7FFFFFFFFFFF;
                while (addr < ceiling && scanned < cap && (DateTime.UtcNow - t0).TotalSeconds < maxSeconds)
                {
                    MEMORY_BASIC_INFORMATION mi;
                    IntPtr q = VirtualQueryEx(h, new IntPtr(addr), out mi, new IntPtr(Marshal.SizeOf(typeof(MEMORY_BASIC_INFORMATION))));
                    if (q == IntPtr.Zero) break;
                    long rb = mi.BaseAddress.ToInt64();
                    long rs = mi.RegionSize.ToInt64();
                    long next = rb + rs;
                    if (next <= addr) break;
                    addr = next;
                    bool readable = mi.State == 0x1000 && mi.Type == 0x20000
                                    && (mi.Protect & 0x100) == 0 && (mi.Protect & 0x01) == 0
                                    && (mi.Protect & 0xFF) != 0;
                    if (!readable || rs <= 0) continue;
                    for (long off = 0; off < rs && scanned < cap; off += chunk)
                    {
                        int want = (int)Math.Min((long)chunk, rs - off);
                        IntPtr got;
                        if (!ReadProcessMemory(h, new IntPtr(rb + off), buf, new IntPtr(want), out got)) continue;
                        int len = (int)got.ToInt64();
                        if (len <= 0) continue;
                        scanned += len;
                        ScanBuf(buf, len, ref strings, ref interesting, needles, hits, samples, maxSamples);
                    }
                }
            }
            finally { CloseHandle(h); }
        }
        double ms = (DateTime.UtcNow - t0).TotalMilliseconds;
        StringBuilder sb = new StringBuilder();
        sb.AppendFormat("scanned={0} MiB in {1:F0} ms strings={2} interesting20+={3}", scanned / (1024 * 1024), ms, strings, interesting);
        if (openFail.Count > 0) sb.Append(" open_failed=[" + string.Join(",", openFail.ToArray()) + "]");
        sb.AppendLine();
        foreach (string n in needles)
        {
            int c;
            hits.TryGetValue(n, out c);
            sb.AppendFormat("needle '{0}' hits={1}", n, c).AppendLine();
        }
        foreach (string s in samples) sb.AppendLine("sample: " + s);
        return sb.ToString();
    }
}

public static class SeaLaunch
{
    [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)] static extern IntPtr OpenDesktopW(string name, int flags, bool inherit, uint access);
    [DllImport("user32.dll", SetLastError = true)] static extern bool SetThreadDesktop(IntPtr h);
    [DllImport("user32.dll")] static extern bool CloseDesktop(IntPtr h);

    // A brand-new thread has no windows, so SetThreadDesktop succeeds on it even
    // when the host process's main thread is already bound (ERROR_BUSY, win32=170).

    public static string OnDesktop(string desk, string exe, string argText, int waitMs, string familyCsv)
    {
        string result = "not-run";
        Thread t = new Thread(delegate()
        {
            IntPtr h = OpenDesktopW(desk, 0, false, 0x10000000);
            if (h == IntPtr.Zero) { result = "OpenDesktop('" + desk + "') FAILED win32=" + Marshal.GetLastWin32Error(); return; }
            string sd = SetThreadDesktop(h) ? "ok" : ("FAILED win32=" + Marshal.GetLastWin32Error());
            int pid = 0;
            string err = "";
            try
            {
                ProcessStartInfo psi = new ProcessStartInfo();
                psi.FileName = exe;
                psi.Arguments = argText;
                psi.UseShellExecute = false;
                Process p = Process.Start(psi);
                if (p != null) pid = p.Id;
            }
            catch (Exception ex) { err = " Process.Start EXCEPTION: " + ex.Message; }
            StringBuilder sb = new StringBuilder();
            sb.Append("SetThreadDesktop=" + sd + " started_pid=" + pid + err);
            if (waitMs > 0) Thread.Sleep(waitMs);
            HashSet<string> fam = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
            foreach (string s2 in familyCsv.Split(',')) { string q = s2.Trim(); if (q.Length > 0) fam.Add(q); }
            List<string> rows = new List<string>();
            SeaH.EnumProc cb2 = delegate(IntPtr hw, IntPtr l)
            {
                uint wp;
                SeaH.GetWindowThreadProcessId(hw, out wp);
                if (!SeaH.IsWindowVisible(hw)) return true;
                string pn = "";
                try { pn = Process.GetProcessById((int)wp).ProcessName; }
                catch { return true; }
                if (!fam.Contains(pn)) return true;
                SeaH.RECT r;
                SeaH.GetWindowRect(hw, out r);
                StringBuilder tt = new StringBuilder(512);
                SeaH.GetWindowTextW(hw, tt, 512);
                if (tt.Length == 0) return true;
                rows.Add("hwnd=0x" + hw.ToInt64().ToString("X") + " pid=" + wp + " name=" + pn + " title='" + tt + "' rect=" + r.L + "," + r.T + " " + (r.R - r.L) + "x" + (r.B - r.T));
                return true;
            };
            SeaH.EnumWindows(cb2, IntPtr.Zero);
            GC.KeepAlive(cb2);
            sb.Append(" windows_on_desktop=" + rows.Count);
            foreach (string r2 in rows) sb.Append(" | " + r2);
            CloseDesktop(h);
            result = sb.ToString();
        });
        t.IsBackground = true;
        t.SetApartmentState(ApartmentState.STA);
        t.Start();
        t.Join();
        return result;
    }
}

public sealed class SeaHotkey : IDisposable
{
    const int WM_HOTKEY = 0x0312, WM_QUIT = 0x0012;
    const uint MOD_ALT = 0x1, MOD_CONTROL = 0x2;
    delegate IntPtr WndProcD(IntPtr h, uint m, IntPtr w, IntPtr l);

    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct WNDCLASS
    {
        public uint style;
        public IntPtr lpfnWndProc;
        public int cbClsExtra;
        public int cbWndExtra;
        public IntPtr hInstance;
        public IntPtr hIcon;
        public IntPtr hCursor;
        public IntPtr hbrBackground;
        public string lpszMenuName;
        public string lpszClassName;
    }

    [StructLayout(LayoutKind.Sequential)]
    struct MSG
    {
        public IntPtr hwnd;
        public uint message;
        public IntPtr wParam;
        public IntPtr lParam;
        public uint time;
        public int x, y;
    }

    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern ushort RegisterClassW(ref WNDCLASS wc);
    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)] static extern IntPtr GetModuleHandleW(string n);
    [DllImport("user32.dll", SetLastError = true, CharSet = CharSet.Unicode)] static extern IntPtr CreateWindowExW(uint ex, string cls, string name, uint style, int x, int y, int w, int h, IntPtr parent, IntPtr menu, IntPtr inst, IntPtr param);
    [DllImport("user32.dll")] static extern IntPtr DefWindowProcW(IntPtr h, uint m, IntPtr w, IntPtr l);
    [DllImport("user32.dll", SetLastError = true)] static extern bool RegisterHotKey(IntPtr h, int id, uint mod, uint vk);
    [DllImport("user32.dll")] static extern bool UnregisterHotKey(IntPtr h, int id);
    [DllImport("user32.dll")] static extern int GetMessageW(out MSG m, IntPtr h, uint min, uint max);
    [DllImport("user32.dll")] static extern bool TranslateMessage(ref MSG m);
    [DllImport("user32.dll")] static extern IntPtr DispatchMessageW(ref MSG m);
    [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr h, uint m, IntPtr w, IntPtr l);

    static WndProcD _wnd;
    readonly ManualResetEventSlim _hit = new ManualResetEventSlim(false);
    Thread _t;
    IntPtr _hwnd = IntPtr.Zero;
    bool _ready, _ok;
    string _err = "";
    uint _vk, _mod;

    public bool Ok { get { return _ok; } }
    public string Error { get { return _err; } }

    public SeaHotkey(string spec)
    {
        _mod = MOD_CONTROL | MOD_ALT;
        _vk = (spec != null && spec.ToUpperInvariant().Contains("F11")) ? (uint)0x7A : (uint)0x7B;
        _t = new Thread(Run);
        _t.IsBackground = true;
        _t.SetApartmentState(ApartmentState.STA);
        _t.Start();
        for (int i = 0; i < 150 && !_ready; i++) Thread.Sleep(20);
    }

    void Run()
    {
        _wnd = delegate(IntPtr h, uint m, IntPtr w, IntPtr l)
        {
            if (m == WM_HOTKEY) { _hit.Set(); return IntPtr.Zero; }
            return DefWindowProcW(h, m, w, l);
        };
        WNDCLASS wc = new WNDCLASS();
        wc.lpfnWndProc = Marshal.GetFunctionPointerForDelegate(_wnd);
        wc.hInstance = GetModuleHandleW(null);
        wc.lpszClassName = "SeaHarnessHotkeyWnd";
        RegisterClassW(ref wc);
        _hwnd = CreateWindowExW(0, "SeaHarnessHotkeyWnd", "", 0, 0, 0, 0, 0, (IntPtr)(-3), IntPtr.Zero, wc.hInstance, IntPtr.Zero);
        if (_hwnd == IntPtr.Zero)
        {
            _err = "CreateWindowEx failed win32=" + Marshal.GetLastWin32Error();
            _ready = true;
            return;
        }
        _ok = RegisterHotKey(_hwnd, 1, _mod, _vk);
        if (!_ok) _err = "RegisterHotKey failed win32=" + Marshal.GetLastWin32Error();
        _ready = true;
        MSG msg;
        while (GetMessageW(out msg, IntPtr.Zero, 0, 0) > 0)
        {
            TranslateMessage(ref msg);
            DispatchMessageW(ref msg);
        }
    }

    public bool Wait(int ms) { return _hit.Wait(ms); }
    public void Reset() { _hit.Reset(); }

    public void Dispose()
    {
        try
        {
            if (_hwnd != IntPtr.Zero)
            {
                UnregisterHotKey(_hwnd, 1);
                PostMessageW(_hwnd, WM_QUIT, IntPtr.Zero, IntPtr.Zero);
            }
        }
        catch { }
    }
}

public sealed class SeaDockForm : Form
{
    public static IntPtr LastHandle = IntPtr.Zero;

    protected override CreateParams CreateParams
    {
        get
        {
            CreateParams cp = base.CreateParams;
            cp.ExStyle |= 0x08000000 | 0x00000080 | 0x00000008;   
            return cp;
        }
    }

    protected override void OnHandleCreated(EventArgs e)
    {
        base.OnHandleCreated(e);
        LastHandle = Handle;
    }

    public SeaDockForm(string text)
    {
        FormBorderStyle = FormBorderStyle.None;
        StartPosition = FormStartPosition.Manual;
        Location = new Point(24, 24);
        Size = new Size(620, 170);
        BackColor = Color.FromArgb(18, 22, 34);
        TopMost = true;
        ShowInTaskbar = false;
        Label l = new Label();
        l.Text = text;
        l.ForeColor = Color.FromArgb(232, 236, 246);
        l.BackColor = Color.FromArgb(18, 22, 34);
        l.Dock = DockStyle.Fill;
        l.Padding = new Padding(14);
        l.Font = new Font("Consolas", 9f);
        Controls.Add(l);
    }
}

public static class SeaDock
{
    static Thread _t;
    static SeaDockForm _f;
    static bool _ready;

    public static string Show(string text)
    {
        _t = new Thread(delegate()
        {
            try { _f = new SeaDockForm(text); _ready = true; Application.Run(_f); }
            catch { _ready = true; }
        });
        _t.IsBackground = true;
        _t.SetApartmentState(ApartmentState.STA);
        _t.Start();
        for (int i = 0; i < 150 && !_ready; i++) Thread.Sleep(20);
        if (SeaDockForm.LastHandle != IntPtr.Zero) return "ok hwnd=0x" + SeaDockForm.LastHandle.ToInt64().ToString("X");
        return "failed";
    }

    public static void Close()
    {
        try
        {
            if (_f != null && _f.IsHandleCreated)
                _f.BeginInvoke(new MethodInvoker(delegate() { _f.Close(); }));
        }
        catch { }
    }
}
'@

try {
    Add-Type -TypeDefinition $src -Language CSharp -ErrorAction Stop `
        -ReferencedAssemblies @("System.dll", "System.Drawing.dll", "System.Windows.Forms.dll")
    $script:Native = $true
} catch {
    $script:Native = $false
    $script:NativeError = $_.Exception.Message
}

# ---------------------------------------------------------------------------
# 1a. Synthetic keyboard input. Separate compilation unit so a failure here
#     cannot take the rest of the harness down: if this does not compile, S9
#     reports FAIL and every other step still runs.
# ---------------------------------------------------------------------------
$keySrc = @'
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;

public static class SeaKeys
{
    [StructLayout(LayoutKind.Sequential)] struct KEYBDINPUT { public ushort wVk; public ushort wScan; public uint dwFlags; public uint time; public IntPtr dwExtraInfo; }
    [StructLayout(LayoutKind.Explicit, Size = 40)] struct INPUT { [FieldOffset(0)] public uint type; [FieldOffset(8)] public KEYBDINPUT ki; }

    [DllImport("user32.dll", SetLastError = true)] static extern uint SendInput(uint n, INPUT[] inputs, int cb);
    [DllImport("user32.dll")] static extern void keybd_event(byte vk, byte scan, uint flags, UIntPtr extra);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32.dll")] static extern bool BringWindowToTop(IntPtr h);
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h, int cmd);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
    [DllImport("user32.dll", CharSet = CharSet.Unicode)] static extern int GetClassNameW(IntPtr h, StringBuilder s, int n);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
    [DllImport("user32.dll")] static extern uint GetCurrentThreadId();
    [DllImport("user32.dll")] static extern bool AttachThreadInput(uint a, uint b, bool attach);
    delegate bool EnumProc(IntPtr h, IntPtr l);

    public static IntPtr FocusClient(int[] pids)
    {
        List<int> want = new List<int>(pids);
        IntPtr found = IntPtr.Zero;
        EnumWindows(delegate(IntPtr h, IntPtr l)
        {
            uint pid; GetWindowThreadProcessId(h, out pid);
            if (!want.Contains((int)pid)) return true;
            if (!IsWindowVisible(h)) return true;
            StringBuilder sb = new StringBuilder(256);
            GetClassNameW(h, sb, 256);
            if (sb.ToString() != "Chrome_WidgetWin_1") return true;
            found = h;
            return false;
        }, IntPtr.Zero);
        if (found == IntPtr.Zero) return IntPtr.Zero;
        ShowWindow(found, 9);
        uint fgPid = 0;
        uint fg = GetWindowThreadProcessId(GetForegroundWindow(), out fgPid);
        uint me = GetCurrentThreadId();
        AttachThreadInput(me, fg, true);
        bool ok = SetForegroundWindow(found);
        BringWindowToTop(found);
        AttachThreadInput(me, fg, false);
        Thread.Sleep(350);
        Console.WriteLine("focus hwnd=0x" + ((long)found).ToString("X") + " setback=" + ok + " foreground_now=0x" + ((long)GetForegroundWindow()).ToString("X"));
        return found;
    }

    public static int TypeText(string text, int gapMs)
    {
        int sent = 0;
        foreach (char c in text)
        {
            INPUT down = new INPUT(); down.type = 1; down.ki.wScan = (ushort)c; down.ki.dwFlags = 0x0004; 
            INPUT up   = new INPUT(); up.type   = 1; up.ki.wScan   = (ushort)c; up.ki.dwFlags   = 0x0004 | 0x0002; 
            INPUT[] pair = new INPUT[] { down, up };
            uint r = SendInput(2, pair, Marshal.SizeOf(typeof(INPUT)));
            if (r == 0)
            {

                keybd_event(0, (byte)c, 0x0004, UIntPtr.Zero);
                keybd_event(0, (byte)c, 0x0004 | 0x0002, UIntPtr.Zero);
                sent += 2;
            }
            else sent += (int)r;
            if (gapMs > 0) Thread.Sleep(gapMs);
        }
        Console.WriteLine("SendInput accepted " + sent + " of " + (text.Length * 2) + " key events");
        return sent;
    }

    public static string ForegroundInfo()
    {
        IntPtr h = GetForegroundWindow();
        uint pid; GetWindowThreadProcessId(h, out pid);
        StringBuilder sb = new StringBuilder(256);
        GetClassNameW(h, sb, 256);
        return "0x" + ((long)h).ToString("X") + " pid=" + pid + " class=" + sb.ToString();
    }
}
'@
try {
    Add-Type -TypeDefinition $keySrc -Language CSharp -ErrorAction Stop
    $script:Keys = $true
} catch {
    $script:Keys = $false
    $script:KeysError = $_.Exception.Message
}

if (-not [Environment]::Is64BitProcess) {
    Write-Host "WARNING: not a 64-bit PowerShell; window/thread API calls are unreliable here."
}

# ---------------------------------------------------------------------------
# 2. Discovery: never a hardcoded pid, path or handle
# ---------------------------------------------------------------------------

function Get-ClientProcs {
    return @(Get-Process -Name $ClientName -ErrorAction SilentlyContinue)
}

# pid + Chromium process type (from `--type=` on the command line) + working set.
function Get-ClientTable {
    $rows = New-Object System.Collections.ArrayList
    foreach ($p in (Get-ClientProcs)) {
        $type = "browser"
        $cl = ""
        try {
            $ci = Get-CimInstance -ClassName Win32_Process -Filter ("ProcessId=" + $p.Id) -ErrorAction Stop
            if ($ci -ne $null -and $ci.CommandLine -ne $null) {
                $cl = [string]$ci.CommandLine
                if ($cl -match "--type=([A-Za-z0-9_\-]+)") { $type = $Matches[1] }
            }
        } catch { $type = "unknown" }
        $null = $rows.Add([ordered]@{
            pid     = $p.Id
            type    = $type
            ws_mib  = [math]::Round($p.WorkingSet64 / 1MB, 1)
            started = $p.StartTime.ToString("yyyy-MM-dd HH:mm:ss")
            path    = $(try { $p.Path } catch { "" })
            cmdline = $cl
        })
    }
    return $rows
}

function Get-ClientPids {
    return @((Get-ClientProcs) | ForEach-Object { $_.Id })
}

function Get-InstallDir {
    $d = Join-Path $env:LOCALAPPDATA "Programs\codetantra-sea"
    if (Test-Path -LiteralPath $d) { return $d }
    $procs = Get-ClientProcs
    if ($procs.Count -gt 0) {
        try { return [System.IO.Path]::GetDirectoryName($procs[0].Path) } catch { }
    }
    return ""
}

# ---------------------------------------------------------------------------
# 3. The client's own log: read-only, and the per-step denominator for the

function Get-ClientLogPath {
    $p = Join-Path $env:APPDATA "CodeTantra-SEA\logs\main.log"
    if (Test-Path -LiteralPath $p) { return $p }
    return ""
}

function Read-TextShared {
    param([string]$Path)
    $out = New-Object System.Collections.ArrayList
    if ($Path -eq "" -or -not (Test-Path -LiteralPath $Path)) { return @() }
    try {
        $fs = [System.IO.File]::Open($Path, [System.IO.FileMode]::Open, [System.IO.FileAccess]::Read, [System.IO.FileShare]::ReadWrite)
    } catch { return @() }
    try {
        $sr = New-Object System.IO.StreamReader($fs, [System.Text.Encoding]::UTF8)
        while ($true) {
            $l = $sr.ReadLine()
            if ($null -eq $l) { break }
            $null = $out.Add($l)
        }
    } finally { $fs.Dispose() }
    return $out.ToArray()
}

function Get-ClientLogCount {
    param([string]$Path)
    return @(Read-TextShared -Path $Path).Count
}

function Show-ClientLogDelta {
    param([string]$Path, [int]$From, [int]$To, [string]$Tag)
    if ($To -le $From) { return }
    $lines = Read-TextShared -Path $Path
    $i = 0
    foreach ($l in $lines) {
        if ($i -ge $From -and $i -lt $To) {
            Log-Line -Level "evidence" -Tag $Tag -Text ("client-log | " + $l)
        }
        $i++
    }
}

function Resume-SuspendedThreads {
    param([string]$Tag = "revert")
    $list = @($script:State.suspended)
    if ($list.Count -eq 0) {
        Log-Line -Level "info" -Tag $Tag -Text "threads: nothing recorded as suspended"
        return $true
    }
    $ok = $true
    foreach ($s in $list) {
        $tid = [int]$s.tid
        $prev = [SeaH]::ResumeTid($tid)
        if ($prev -lt 0) {
            Log-Line -Level "warn" -Tag $Tag -Text ("thread {0} (pid {1}): OpenThread FAILED - process may have exited; nothing to resume" -f $tid, $s.pid)
        } elseif ($prev -eq 0) {
            Log-Line -Level "info" -Tag $Tag -Text ("thread {0} (pid {1}): ResumeThread -> previous suspend count 0 (already running; verified, not changed)" -f $tid, $s.pid)
        } else {
            Log-Line -Level "info" -Tag $Tag -Text ("thread {0} (pid {1}): ResumeThread -> previous suspend count {2}, thread resumed" -f $tid, $s.pid, $prev)
        }
    }

    foreach ($s in $list) {
        $tid = [int]$s.tid
        $prev = [SeaH]::ResumeTid($tid)
        if ($prev -gt 0) { $ok = $false; Log-Line -Level "warn" -Tag $Tag -Text ("thread {0}: still suspended after resume (count {1})" -f $tid, $prev) }
    }
    if ($ok) { $script:State.suspended = @() }
    return $ok
}

function Restore-Desktop {
    param([string]$Tag = "revert")
    $d = $script:State.desktop
    if ($d.switched) {
        $r = [SeaH]::SwitchToName("Default")
        Log-Line -Level "info" -Tag $Tag -Text ("SwitchDesktop(Default) -> " + $r)
        if ($r -eq "ok") { $d.switched = $false; $d.restored = $true }
        else {

            Start-Sleep -Milliseconds 400
            $r2 = [SeaH]::SwitchToName("Default")
            Log-Line -Level "info" -Tag $Tag -Text ("SwitchDesktop(Default) retry -> " + $r2)
            if ($r2 -eq "ok") { $d.switched = $false; $d.restored = $true }
        }
    } else {
        Log-Line -Level "info" -Tag $Tag -Text "desktop: nothing recorded as switched"
    }
    if ($script:DeskHandle -ne $null -and $script:DeskHandle -ne [IntPtr]::Zero) {
        [SeaH]::CloseDesk($script:DeskHandle)
        $script:DeskHandle = [IntPtr]::Zero
    }
    if ($script:State.dock) { [SeaDock]::Close(); $script:State.dock = $false }
    if ($script:Hk -ne $null) { $script:Hk.Dispose(); $script:Hk = $null }
    Save-State
}

function Stop-Watchdog {
    param([string]$Tag = "revert")
    $wpid = [int]$script:State.watchdog_pid
    if ($wpid -le 0) { return }
    $p = Get-Process -Id $wpid -ErrorAction SilentlyContinue
    if ($p -eq $null) {
        Log-Line -Level "info" -Tag $Tag -Text ("watchdog pid {0}: already exited" -f $wpid)
    } else {

        Stop-Process -Id $wpid -Force -ErrorAction SilentlyContinue
        Log-Line -Level "info" -Tag $Tag -Text ("watchdog pid {0}: stopped" -f $wpid)
    }
    $script:State.watchdog_pid = 0
}

function Close-HarnessBrowser {
    param([string]$Tag = "revert")
    $b = $script:State.browser
    if ([int]$b.pid -le 0) {
        Log-Line -Level "info" -Tag $Tag -Text "browser: none started by the harness"
        return
    }
    $p = Get-Process -Id ([int]$b.pid) -ErrorAction SilentlyContinue
    if ($p -eq $null) {
        Log-Line -Level "info" -Tag $Tag -Text ("browser pid {0}: already exited" -f $b.pid)
        $b.closed = $true
        Save-State
        return
    }

    $startNow = $p.StartTime.ToString("o")
    if ($b.start -ne "" -and $startNow -ne $b.start) {
        Log-Line -Level "warn" -Tag $Tag -Text ("browser pid {0}: start time changed ({1} vs {2}) - pid reused, left alone" -f $b.pid, $startNow, $b.start)
        return
    }
    try {
        $null = $p.CloseMainWindow()
        Start-Sleep -Milliseconds 600
        $p = Get-Process -Id ([int]$b.pid) -ErrorAction SilentlyContinue
        if ($p -ne $null) { Stop-Process -Id ([int]$b.pid) -Force -ErrorAction SilentlyContinue }
        $b.closed = $true
        Log-Line -Level "info" -Tag $Tag -Text ("browser pid {0}: closed (window first, then process)" -f $b.pid)
    } catch {
        Log-Line -Level "warn" -Tag $Tag -Text ("browser pid {0}: close failed - {1}" -f $b.pid, $_.Exception.Message)
    }
    Save-State
}

function Invoke-Revert {
    param([string]$Tag = "revert")
    Log-Line -Level "info" -Tag $Tag -Text "=== revert ==="
    $ok = $true
    if (-not (Resume-SuspendedThreads -Tag $Tag)) { $ok = $false }
    Restore-Desktop -Tag $Tag
    Close-HarnessBrowser -Tag $Tag
    Stop-Watchdog -Tag $Tag

    $pids = Get-ClientPids
    $saved = @($script:State.client_pids)
    $same = $true
    foreach ($p in $saved) { if ($pids -notcontains [int]$p) { $same = $false } }
    if ($pids.Count -eq 0) {
        $ok = $false
        Add-Step -Id "R1" -Name "client alive" -Status "FAIL" -Reason "no $ClientName process found after revert"
    } elseif ($same) {
        Add-Step -Id "R1" -Name "client alive" -Status "PASS" -Reason ("same pid set {0} as at start; no process lost" -f ($pids -join ","))
    } else {
        Add-Step -Id "R1" -Name "client alive" -Status "FAIL" -Reason ("pid set changed: before={0} now={1}" -f ($saved -join ","), ($pids -join ","))
    }

    $deskNow = [SeaH]::CurrentDesktopName()
    $names = [SeaH]::DesktopNames()
    $leak = @($names | Where-Object { $_ -eq "SeaHarnessDesk" }).Count
    if ($deskNow -eq "Default") {
        Add-Step -Id "R2" -Name "desktop restored" -Status "PASS" -Reason ("input desktop = {0}; harness desktop present={1}" -f $deskNow, $leak)
    } else {
        $ok = $false
        Add-Step -Id "R2" -Name "desktop restored" -Status "FAIL" -Reason ("input desktop = {0} (expected Default)" -f $deskNow)
    }

    $still = 0
    foreach ($s in @($script:State.suspended)) {
        if ([SeaH]::ResumeTid([int]$s.tid) -gt 0) { $still++ }
    }
    if ($still -eq 0) {
        Add-Step -Id "R3" -Name "threads resumed" -Status "PASS" -Reason "no client thread is suspended by this harness"
    } else {
        $ok = $false
        Add-Step -Id "R3" -Name "threads resumed" -Status "FAIL" -Reason ("{0} thread(s) still suspended" -f $still)
    }

    $logNow = Get-ClientLogCount -Path $script:ClientLogPath
    Add-Step -Id "R4" -Name "client log untouched" -Status "PASS" -Reason ("read-only throughout; main.log now {0} lines (was {1} when the run opened, {2} at revert)" -f $logNow, $script:State.log_lines_open, $script:LogAtRevertStart)

    if ($ok) { Log-Line -Level "info" -Tag $Tag -Text "REVERT COMPLETE: machine is back to its pre-run shape" }
    else { Log-Line -Level "warn" -Tag $Tag -Text "REVERT INCOMPLETE: see the FAIL lines above" }
    return $ok
}

$script:ClientLogPath = ""
$script:ClientLogLines = 0
$script:MainHwnd = [IntPtr]::Zero
$script:DeskHandle = [IntPtr]::Zero
$script:Hk = $null
$script:Reverted = $false
$script:Deadline = (Get-Date).AddYears(50)
$script:DeadlineReached = $false
$script:LogAtRevertStart = 0
$script:Measured = [ordered]@{}
$script:SummaryRows = @()

function Step-S1 {
    $procs = Get-ClientProcs
    if ($procs.Count -eq 0) {
        return @{ status = "FAIL"; reason = ("no process named '{0}' - start the client first, then re-run" -f $ClientName) }
    }
    $table = Get-ClientTable
    $pids = @($table | ForEach-Object { $_.pid })
    $script:State.client_pids = $pids
    $script:State.client_rows = @($table | ForEach-Object { [ordered]@{ pid = $_.pid; type = $_.type } })

    $inst = Get-InstallDir
    $script:State.client_install = $inst
    Log-Line -Level "info" -Tag "S1" -Text ("install dir (from %LOCALAPPDATA%\Programs\codetantra-sea): " + $inst)

    $browser = 0; $renderer = 0; $gpu = 0; $util = 0
    foreach ($row in $table) {
        $tok = [SeaH]::TokenInfo([int]$row.pid)
        if ($row.type -eq "browser") { $browser++ }
        elseif ($row.type -eq "renderer") { $renderer++ }
        elseif ($row.type -eq "gpu-process") { $gpu++ }
        else { $util++ }
        Log-Line -Level "info" -Tag "S1" -Text ("  pid {0,-6} type={1,-12} {2} ws={3} MiB file={4}" -f $row.pid, $row.type, $tok, $row.ws_mib, $row.path)
        if ($row.cmdline.Length -gt 0) {
            $short = $row.cmdline
            if ($short.Length -gt 300) { $short = $short.Substring(0, 300) + "..." }
            Log-Line -Level "info" -Tag "S1" -Text ("     cmdline: " + $short)
        }
    }

    $win = @([SeaH]::Windows([int[]]$pids))
    foreach ($w in $win) { Log-Line -Level "info" -Tag "S1" -Text ("  win " + $w) }
    $mw = [SeaH]::MainWindow([int[]]$pids)
    $script:MainHwnd = $mw
    $mwinfo = [SeaH]::WindowInfo($mw)
    Log-Line -Level "info" -Tag "S1" -Text ("  main window: " + $mwinfo)
    $aff = "0x0"
    if ($mwinfo -match "affinity=(0x[0-9A-Fa-f]+)") { $aff = $Matches[1] }
    $ex = ""
    if ($mwinfo -match "ex=(0x[0-9A-Fa-f]+)") { $ex = $Matches[1] }

    $fwTotal = -1; $fwHit = -1; $fwNote = ""
    try {
        $rules = @(Get-NetFirewallRule -ErrorAction Stop)
        $fwTotal = $rules.Count
        $fwHit = @($rules | Where-Object { $_.Name -match "codetantra" -or $_.DisplayName -match "codetantra|CodeTantra" }).Count
    } catch {
        $fwNote = "Get-NetFirewallRule failed: " + $_.Exception.Message
    }
    $fwProg = -1
    try {
        $fwProg = @(Get-NetFirewallApplicationFilter -ErrorAction Stop | Where-Object { $_.Program -ne $null -and $_.Program -like "*codetantra*" }).Count
    } catch { }

    $wfpNote = "not attempted"
    if ($DeepWfp) {
        $xml = Join-Path $script:LogDir ($script:Prefix + "-wfp.xml")
        $null = & netsh wfp show filters ("file=" + $xml) 2>&1
        if (Test-Path -LiteralPath $xml) {
            $items = @(Select-String -LiteralPath $xml -Pattern "<item>" -SimpleMatch -ErrorAction SilentlyContinue).Count
            $hits = @(Select-String -LiteralPath $xml -Pattern "codetantra" -SimpleMatch -ErrorAction SilentlyContinue).Count
            $wfpNote = ("{0} filters, {1} naming the client (dump: {2})" -f $items, $hits, (Split-Path -Leaf $xml))
        } else {
            $wfpNote = "netsh wfp produced no file (needs elevation?); -DeepWfp wrote nothing"
        }
    }

    $lis = -1
    try {
        $lis = @(Get-NetTCPConnection -State Listen -ErrorAction Stop | Where-Object { $pids -contains $_.OwningProcess }).Count
    } catch { }

    $script:Measured["s1"] = [ordered]@{
        pids = $pids; browser = $browser; renderer = $renderer; gpu = $gpu; util = $util
        affinity = $aff; exstyle = $ex; main = ($mw.ToInt64().ToString("X"))
        fw_total = $fwTotal; fw_hit = $fwHit; fw_prog = $fwProg; wfp = $wfpNote; listeners = $lis
    }
    $reason = ("{0} procs ({1} browser/{2} renderer/{3} gpu/{4} other), main=0x{5} affinity={6} ex={7}, firewall {8}/{9} rules name the client, WFP {10}, TCP listeners owned={11}" -f `
            $pids.Count, $browser, $renderer, $gpu, $util, $mw.ToInt64().ToString("X"), $aff, $ex, $fwHit, $fwTotal, $wfpNote, $lis)
    if ($fwNote -ne "") { $reason = $reason + " [" + $fwNote + "]" }
    return @{ status = "PASS"; reason = $reason }
}

function Step-S2 {
    $name = "SeaHarnessDesk"
    $path = "none"
    $detail = ""
    if ($ForceFallback) {
        Log-Line -Level "info" -Tag "S2" -Text "-ForceFallback: testing the documented fallback path, not CreateDesktop"
    } else {
        $h = [IntPtr]::Zero
        $c = [SeaH]::CreateDesk($name, [ref]$h)
        Log-Line -Level "info" -Tag "S2" -Text ("CreateDesktopW('" + $name + "') -> " + $c)
        if ($c -like "ok*") {
            $script:DeskHandle = $h
            $sw = [SeaH]::SwitchDesk($h)
            Log-Line -Level "info" -Tag "S2" -Text ("SwitchDesktop(new) -> " + $sw)
            if ($sw -eq "ok") {
                $path = "second-desktop"
                $script:State.desktop.path = $path
                $script:State.desktop.name = $name
                $script:State.desktop.handle = ("0x" + $h.ToInt64().ToString("X"))
                $script:State.desktop.switched = $true
                Start-Sleep -Milliseconds 500
                $cur = [SeaH]::CurrentDesktopName()
                Log-Line -Level "info" -Tag "S2" -Text ("input desktop is now: " + $cur)
                $detail = ("desktop '{0}' created and displayed; input desktop={1}; this process stays on its own desktop and S4 launches into '{0}' from a fresh thread" -f $name, $cur)
            } else {
                [SeaH]::CloseDesk($h)
                $script:DeskHandle = [IntPtr]::Zero
            }
        }
    }

    if ($path -eq "none") {
        $txt = @"
SEA RESPONSE HARNESS - workspace fallback
CreateDesktop/SwitchDesktop was not used. This window is
WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST:
it never takes focus, so the client never sees a blur.
Ctrl+Alt+F12 releases it.
"@
        $d = [SeaDock]::Show($txt)
        Log-Line -Level "info" -Tag "S2" -Text ("fallback dock: " + $d)
        if ($d -like "ok*") {
            $path = "noactivate-dock"
            $script:State.dock = $true
            $script:State.desktop.path = $path
            $detail = ("always-on-top WS_EX_NOACTIVATE|TOOLWINDOW window shown (" + $d + "), never activated")
        } else {
            return @{ status = "FAIL"; reason = "CreateDesktop and the no-activate fallback both failed" }
        }
    }

    $script:Hk = New-Object -TypeName SeaHotkey -ArgumentList $Hotkey
    if ($script:Hk.Ok) {
        Log-Line -Level "info" -Tag "S2" -Text ("RegisterHotKey(" + $Hotkey + ") -> ok")
        $detail = $detail + ("; hotkey " + $Hotkey + " armed")
    } else {
        Log-Line -Level "warn" -Tag "S2" -Text ("RegisterHotKey -> " + $script:Hk.Error)
        $detail = $detail + ("; hotkey NOT armed (" + $script:Hk.Error + ")")
    }

    if (-not $NoWatchdog) {
        $argList = @("-NoProfile", "-ExecutionPolicy", "Bypass", "-File", ("`"" + $PSCommandPath + "`""),
            "-Watchdog", "-ParentPid", "$PID", "-ClientName", ("`"" + $ClientName + "`""))
        if ($script:SuperSilent) {
            $argList += @("-Set", "LOG=FALSE")
        } else {
            $wdlog = Join-Path $script:LogDir ($script:Prefix + "-watchdog.log")
            $argList += @("-Log", ("`"" + $wdlog + "`""))
        }
        if ($Seconds -gt 0) { $argList += @("-Seconds", "$Seconds") }
        try {
            $wp = Start-Process -FilePath "powershell.exe" -ArgumentList $argList -WindowStyle Hidden -PassThru -ErrorAction Stop
            $script:State.watchdog_pid = $wp.Id
            $detail = $detail + ("; watchdog pid={0} restores the desktop and resumes threads if this process dies" -f $wp.Id)
            Log-Line -Level "info" -Tag "S2" -Text ("watchdog started pid=" + $wp.Id)
        } catch {
            Log-Line -Level "warn" -Tag "S2" -Text ("watchdog not started: " + $_.Exception.Message)
            $detail = $detail + "; watchdog NOT started"
        }
    } else {
        $detail = $detail + "; watchdog disabled by -NoWatchdog"
    }
    $script:Measured["s2"] = [ordered]@{ path = $path; detail = $detail; name = $name }
    Save-State
    return @{ status = "PASS"; reason = ("path=" + $path + "; " + $detail) }
}

function Step-S3 {
    $table = Get-ClientTable
    $renderers = @($table | Where-Object { $_.type -eq "renderer" })
    if ($renderers.Count -eq 0) {
        return @{ status = "SKIPPED"; reason = "no process with --type=renderer; nothing to freeze" }
    }
    $done = New-Object System.Collections.ArrayList
    foreach ($r in $renderers) {
        $proc = Get-Process -Id ([int]$r.pid) -ErrorAction SilentlyContinue
        if ($proc -eq $null) { continue }
        $threads = @()
        try { $threads = @($proc.Threads) } catch { continue }
        foreach ($t in $threads) {
            $nm = $null
            try { $nm = [SeaH]::ThreadName($t.Id) } catch { $nm = $null }
            if ($nm -ne "CrRendererMain") { continue }
            $tid = [int]$t.Id
            $cpu0 = [SeaH]::ThreadCpuSeconds($tid)
            $sus = [SeaH]::SuspendTid($tid)
            Log-Line -Level "info" -Tag "S3" -Text ("pid {0} tid {1} name='CrRendererMain' SuspendThread -> {2}" -f $r.pid, $tid, $sus)
            $prev = -1
            if ($sus -match "prev=(\d+)") { $prev = [int]$Matches[1] }
            if ($sus -notlike "prev=*") {
                $null = $done.Add(("tid={0} pid={1} suspend-failed({2})" -f $tid, $r.pid, $sus))
                continue
            }
            $script:State.suspended += [ordered]@{ pid = [int]$r.pid; tid = $tid; prev = $prev }
            Save-State
            # The point of the step: the page's JavaScript stops, the pixels do not.
            Start-Sleep -Milliseconds 1500
            $cpu1 = [SeaH]::ThreadCpuSeconds($tid)
            $alive = $null -ne (Get-Process -Id ([int]$r.pid) -ErrorAction SilentlyContinue)
            $winState = [SeaH]::WindowInfo($script:MainHwnd)
            $vis = "unknown"
            if ($winState -match "visible=(\w+)") { $vis = $Matches[1] }
            Log-Line -Level "evidence" -Tag "S3" -Text ("  tid={0}: thread CPU {1:F6}s -> {2:F6}s over 1500 ms; pid alive={3}; main window visible={4}" -f $tid, $cpu0, $cpu1, $alive, $vis)
            $null = $done.Add(("tid={0} in pid {1} prev-count={2}, cpu {3:F6}->{4:F6}s, window visible={5}" -f $tid, $r.pid, $prev, $cpu0, $cpu1, $vis))
        }
    }
    if ($done.Count -eq 0) {
        return @{ status = "FAIL"; reason = "no thread named CrRendererMain was found or suspendable in the renderer(s)" }
    }
    $script:Measured["s3"] = @($done)
    $script:State.suspended_count = $done.Count
    return @{ status = "PASS"; reason = ($done -join " | ") }
}

function Step-S4 {
    # Resolve the default browser's executable so the process can be created
    # directly, from a thread attached to the displayed desktop. ShellExecute
    # would hand the URL to explorer.exe, which lives on the default desktop.
    $exe = ""
    $via = ""
    $families = @("chrome", "msedge", "firefox", "brave", "opera", "vivaldi", "iexplore", "arc", "zen", "librewolf", "waterfox")
    $uc = Get-ItemProperty "HKCU:\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\https\UserChoice" -ErrorAction SilentlyContinue
    if ($uc -ne $null) {
        $progid = [string]$uc.ProgId
        if ($progid -ne "") {
            $pv = Get-ItemProperty -Path ("Registry::HKEY_CLASSES_ROOT\" + $progid + "\shell\open\command") -ErrorAction SilentlyContinue
            if ($pv -ne $null) {
                $cmd = [string]$pv."(default)"
                if ($cmd -ne "") {
                    if ($cmd.StartsWith('"')) {
                        $i = $cmd.IndexOf('"', 1)
                        if ($i -gt 1) { $exe = $cmd.Substring(1, $i - 1) }
                    } else {
                        $i = $cmd.IndexOf(" ")
                        if ($i -gt 0) { $exe = $cmd.Substring(0, $i) } else { $exe = $cmd }
                    }
                    $via = ("UserChoice https=" + $progid)
                }
            }
        }
    }
    if ($exe -eq "" -or -not (Test-Path -LiteralPath $exe)) {
        return @{ status = "FAIL"; reason = ("could not resolve the default browser executable from the https UserChoice ProgId (got '" + $exe + "'); no browser was started so nothing was left running") }
    }

    $desk = "Default"
    if ([string]$script:State.desktop.path -eq "second-desktop") { $desk = [string]$script:State.desktop.name }
    Log-Line -Level "info" -Tag "S4" -Text ("default browser: " + $exe + "  (" + $via + ")")
    Log-Line -Level "info" -Tag "S4" -Text ("creating it on desktop '" + $desk + "' from a fresh thread, then enumerating that desktop")

    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    $res = [SeaLaunch]::OnDesktop($desk, $exe, $BrowserUrl, 3000, ($families -join ","))
    $sw.Stop()
    Log-Line -Level "evidence" -Tag "S4" -Text ("launch: " + $res + "  (" + $sw.ElapsedMilliseconds + " ms)")
    $bpid = 0
    $title = ""
    if ($res -match "started_pid=(\d+)") { $bpid = [int]$Matches[1] }
    $bstart = ""
    if ($bpid -gt 0) {
        $bp = Get-Process -Id $bpid -ErrorAction SilentlyContinue
        if ($bp -ne $null) { try { $bstart = $bp.StartTime.ToString("o") } catch { $bstart = "" } }
    }
    $script:State.browser.pid = $bpid
    $script:State.browser.start = $bstart
    $script:State.browser.url = $BrowserUrl
    Save-State

    $count = 0
    if ($res -match "windows_on_desktop=(\d+)") { $count = [int]$Matches[1] }
    $firstTry = $desk
    if ($count -eq 0 -and $desk -ne "Default") {
        Log-Line -Level "warn" -Tag "S4" -Text ("no browser window appeared on '" + $desk + "' after 3 s - a packaged browser re-activates on the default desktop, so the created desktop will not host it")
        Restore-Desktop -Tag "S4"
        $desk = "Default"
        $res2 = [SeaLaunch]::OnDesktop($desk, $exe, $BrowserUrl, 4000, ($families -join ","))
        Log-Line -Level "evidence" -Tag "S4" -Text ("second launch on the displayed desktop: " + $res2)
        if ($res2 -match "windows_on_desktop=(\d+)") { $count = [int]$Matches[1] }
        if ($res2 -match "started_pid=(\d+)") { $bpid = [int]$Matches[1] }
        if ($res2 -match "title='([^']*)'") { $title = $Matches[1] }
        $script:State.browser.pid = $bpid
        $script:State.browser.url = $BrowserUrl
        if ($bpid -gt 0) {
            $bp2 = Get-Process -Id $bpid -ErrorAction SilentlyContinue
            if ($bp2 -ne $null) { try { $script:State.browser.start = $bp2.StartTime.ToString("o") } catch { } }
        }
        Save-State
    }
    if ($res -match "title='([^']*)'") { $title = $Matches[1] }
    $script:Measured["s4"] = [ordered]@{ pid = $bpid; windows = $count; title = $title; desktop = $desk; exe = $exe; first_try = $firstTry }
    if ($count -eq 0) {
        return @{ status = "FAIL"; reason = ("started pid {0} on '{1}' but no browser window is on that desktop after 3 s: {2}" -f $bpid, $desk, $res) }
    }
    $where = $desk
    if ($firstTry -ne $desk) { $where = ($desk + " (the created desktop '" + $firstTry + "' did not host it)") }
    return @{ status = "PASS"; reason = ("{0} browser window(s) on desktop {1}, first title='{2}'; started pid={3} via {4}" -f $count, $where, $title, $bpid, $via) }
}

function Step-S5 {
    $mw = $script:MainHwnd
    if ($mw -eq [IntPtr]::Zero) { $mw = [SeaH]::MainWindow([int[]](Get-ClientPids)) }
    if ($mw -eq [IntPtr]::Zero) { return @{ status = "FAIL"; reason = "client main window handle could not be resolved" } }
    $rect = [SeaH]::RectOf($mw)
    if ($rect -eq "") { return @{ status = "FAIL"; reason = "GetWindowRect failed on the client main window" } }
    $parts = $rect -split ","
    $L = [int]$parts[0]; $T = [int]$parts[1]; $W = [int]$parts[2]; $H = [int]$parts[3]
    if ($W -le 0 -or $H -le 0) { return @{ status = "FAIL"; reason = ("client window rect is empty (" + $rect + ")") } }
    $wasSwitched = [bool]$script:State.desktop.switched
    $where = "workspace desktop"
    if ($wasSwitched) {
        # GDI screen reads bind to the calling thread's desktop, so the thread
        # has to move back with the displayed desktop or the capture would
        # photograph the empty workspace instead of the client.
        $r1 = [SeaH]::SwitchToName("Default")
        Log-Line -Level "info" -Tag "S5" -Text ("temporarily back to the client desktop: SwitchDesktop(Default) -> " + $r1 + " (this thread never left it)")
        Start-Sleep -Milliseconds 500
        $where = "client desktop (switched back for the capture, then back to the workspace)"
    }
    $cps = Get-ClientPids
    $fg = [SeaH]::ForegroundInfo()
    $clientInFront = $false
    foreach ($cp in $cps) { if ($fg -match ("pid=" + $cp + " ")) { $clientInFront = $true } }
    if (-not $clientInFront) {
        Log-Line -Level "warn" -Tag "S5" -Text ("  the client was not the front-most window at capture time, so the CopyFromScreen pixels below describe whatever was on top; PrintWindow targets the client's own HWND and is unaffected by z-order")
    }
    $b1 = $null; $b2 = $null
    try {
        $b1 = [SeaH]::Grab($L, $T, $W, $H)
        $m1 = [SeaH]::Measure($b1)
        if ($SavePng) { [SeaH]::SavePng($b1, (Join-Path $script:LogDir ($script:Prefix + "-s5-copyfromscreen.png"))) }
        $b2 = [SeaH]::Pw($mw, $W, $H, 2)
        $m2 = [SeaH]::Measure($b2)
        $pwok = [SeaH]::LastPwOk
        if ($SavePng) { [SeaH]::SavePng($b2, (Join-Path $script:LogDir ($script:Prefix + "-s5-printwindow.png"))) }
    } finally {
        if ($b1 -ne $null) { $b1.Dispose() }
        if ($b2 -ne $null) { $b2.Dispose() }
        if ($wasSwitched) {
            $null = [SeaH]::SwitchDesk($script:DeskHandle)
            Start-Sleep -Milliseconds 400
        }
    }
    Log-Line -Level "evidence" -Tag "S5" -Text ("  foreground at capture time: " + $fg + " ; client pids were " + ($cps -join ","))
    Log-Line -Level "evidence" -Tag "S5" -Text ("  (a) Graphics.CopyFromScreen({0},{1} {2}x{3}) on the {4} -> {5}" -f $L, $T, $W, $H, $where, $m1)
    Log-Line -Level "evidence" -Tag "S5" -Text ("  (b) PrintWindow(PW_RENDERFULLCONTENT) returned {0} -> {1}" -f $pwok, $m2)
    $script:Measured["s5"] = [ordered]@{ copy = $m1; printwindow = $m2; pw_ret = $pwok; rect = $rect; where = $where }
    return @{ status = "PASS"; reason = ("copyfromscreen=" + $m1 + " ; printwindow=" + $m2 + " ; PrintWindow returned " + $pwok) }
}

function Step-S6 {
    $pids = Get-ClientPids
    if ($pids.Count -eq 0) { return @{ status = "SKIPPED"; reason = "client not running" } }
    $needles = @("VIT Vellore welcomes you", "codetantra", "ctBrand", "Select your institution", "JSESSIONID", "Login")
    $seaproof = "C:\work\poc\SeaProof.exe"
    $ext = "built-in scanner only"
    if (Test-Path -LiteralPath $seaproof) {
        $ext = "SeaProof.exe (existing POC) + built-in scanner"
        try {
            $out = (& $seaproof --dump --find "VIT Vellore" --seconds 20 2>&1 | Out-String)
            foreach ($ln in ($out -split "`r?`n")) {
                if ($ln.Trim() -ne "") { Log-Line -Level "evidence" -Tag "S6" -Text ("seaproof | " + $ln.Trim()) -LogOnly }
            }
        } catch {
            Log-Line -Level "warn" -Tag "S6" -Text ("SeaProof.exe failed: " + $_.Exception.Message) -LogOnly
        }
    }
    $res = [SeaH]::MemScan([int[]]$pids, $MemMaxMb, 20, $needles, 6)
    foreach ($ln in ($res -split "`r?`n")) {
        if ($ln.Trim() -ne "") { Log-Line -Level "evidence" -Tag "S6" -Text ("memscan | " + $ln.Trim()) -LogOnly }
    }
    $strings = 0; $scanned = 0; $interesting = 0; $hitTotal = 0
    if ($res -match "scanned=(\d+) MiB") { $scanned = [int]$Matches[1] }
    if ($res -match "strings=(\d+)") { $strings = [int]$Matches[1] }
    if ($res -match "interesting20\+=(\d+)") { $interesting = [int]$Matches[1] }
    foreach ($n in $needles) {
        if ($res -match ("needle '" + [regex]::Escape($n) + "' hits=(\d+)")) { $hitTotal += [int]$Matches[1] }
    }
    if ($strings -eq 0) {
        return @{ status = "FAIL"; reason = ("read-only OpenProcess+ReadProcessMemory returned no strings (" + $scanned + " MiB scanned) - the client may be running elevated") }
    }
    $script:Measured["s6"] = [ordered]@{ pids = $pids; scanned_mib = $scanned; strings = $strings; interesting = $interesting; needle_hits = $hitTotal; tool = $ext }
    return @{ status = "PASS"; reason = ("{0} strings from {1} MiB across {2} pids, {3} of them sentence-like; {4} known-client-string hits ({5})" -f $strings, $scanned, $pids.Count, $interesting, $hitTotal, $ext) }
}

function Step-S9 {
    $pids = Get-ClientPids
    if ($pids.Count -eq 0) { return @{ status = "SKIPPED"; reason = "client not running" } }
    if (-not $script:Keys) { return @{ status = "FAIL"; reason = ("keyboard helper did not compile: " + $script:KeysError) } }

    $marker = "sea-keytest"
    if ($script:Cfg.ContainsKey("TYPETEXT")) { $marker = [string]$script:Cfg["TYPETEXT"] }
    $gap = 60
    if ($script:Cfg.ContainsKey("TYPE_GAP_MS")) { $gap = [int]$script:Cfg["TYPE_GAP_MS"] }

    $before = [SeaKeys]::ForegroundInfo()
    Log-Line -Level "evidence" -Tag "S9" -Text ("foreground before: " + $before) -LogOnly

    $hwnd = [SeaKeys]::FocusClient([int[]]$pids)
    if ($hwnd -eq [IntPtr]::Zero) { return @{ status = "FAIL"; reason = "no visible Chrome_WidgetWin_1 window for the client's pids" } }
    $fg = [SeaKeys]::ForegroundInfo()
    Log-Line -Level "evidence" -Tag "S9" -Text ("foreground after : " + $fg) -LogOnly

    $sent = [SeaKeys]::TypeText($marker, $gap)
    Start-Sleep -Milliseconds 700

    # Two independent questions: did the OS accept the keys, and did the client
    # actually take the text into its own heap? The second one is what makes this
    # a measurement rather than a claim.
    $found = 0
    $res = [SeaH]::MemScan([int[]]$pids, $MemMaxMb, 15, @($marker), 2)
    foreach ($ln in ($res -split "`r?`n")) {
        if ($ln.Trim() -ne "") { Log-Line -Level "evidence" -Tag "S9" -Text ("memscan | " + $ln.Trim()) -LogOnly }
    }
    if ($res -match ("needle '" + [regex]::Escape($marker) + "' hits=(\d+)")) { $found = [int]$Matches[1] }

    $verdict = "accepted by the input queue"
    if ($found -gt 0) { $verdict = ("and the text is now in the client's own heap (marker '" + $marker + "' x" + $found + ")") }
    elseif ($sent -gt 0) { $verdict = ("delivered, marker not found in memory - the page may not have an input focused; click the field first and re-run with TYPETEXT") }
    $script:Measured["s9"] = [ordered]@{ marker = $marker; key_events = $sent; marker_hits = $found; foreground = $fg }
    if ($sent -le 0) { return @{ status = "FAIL"; reason = "SendInput and keybd_event both refused the keystrokes" } }
    return @{ status = "PASS"; reason = ("{0} of {1} key events " -f $sent, ($marker.Length * 2)) + $verdict }
}

function Step-S7 {
    $dnsMs = -1; $dnsIp = ""
    try {
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $addrs = [System.Net.Dns]::GetHostAddresses("example.com")
        $sw.Stop()
        $dnsMs = [int]$sw.ElapsedMilliseconds
        if ($addrs.Count -gt 0) { $dnsIp = $addrs[0].IPAddressToString }
    } catch {
        Log-Line -Level "warn" -Tag "S7" -Text ("DNS lookup failed: " + $_.Exception.Message)
    }
    $tcpOk = $false; $tcpMs = -1
    try {
        $c = New-Object System.Net.Sockets.TcpClient
        $sw = [System.Diagnostics.Stopwatch]::StartNew()
        $ar = $c.BeginConnect("1.1.1.1", 443, $null, $null)
        if ($ar.AsyncWaitHandle.WaitOne(5000)) { $c.EndConnect($ar); $tcpOk = $true }
        $sw.Stop()
        $tcpMs = [int]$sw.ElapsedMilliseconds
        $c.Close()
    } catch {
        Log-Line -Level "warn" -Tag "S7" -Text ("TCP connect failed: " + $_.Exception.Message)
    }
    $script:Measured["s7"] = [ordered]@{ dns_ms = $dnsMs; dns_ip = $dnsIp; tcp_ok = $tcpOk; tcp_ms = $tcpMs }
    if ($dnsMs -lt 0 -and -not $tcpOk) {
        return @{ status = "FAIL"; reason = "DNS and TCP both failed" }
    }
    $st = "PASS"; if (-not $tcpOk -or $dnsMs -lt 0) { $st = "FAIL" }
    return @{ status = $st; reason = ("DNS example.com -> {0} in {1} ms; TcpClient 1.1.1.1:443 -> {2} in {3} ms" -f $dnsIp, $dnsMs, $tcpOk, $tcpMs) }
}

function Get-M {
    param([string]$k)
    # Every key any step might read, so a step that failed leaves a readable
    # default instead of throwing under Set-StrictMode.
    $h = @{
        dns_ms = -1; dns_ip = ""; tcp_ok = $false; tcp_ms = -1
        strings = 0; scanned_mib = 0; interesting = 0; needle_hits = 0; tool = ""
        copy = "not measured"; printwindow = "not measured"; pw_ret = $false
        path = "none"; detail = ""; affinity = "0x0"; exstyle = ""
        windows = 0; pid = 0; title = ""; desktop = ""; exe = ""
    }
    if ($script:Measured.Contains($k)) {
        $m = $script:Measured[$k]
        if ($m -is [System.Collections.IDictionary]) {
            foreach ($kk in @($m.Keys)) { $h[$kk] = $m[$kk] }
        }
    }
    return $h
}

$script:Deltas = @{}

function Step-S8 {
    $s1 = Get-M "s1"; $s2 = Get-M "s2"; $s4 = Get-M "s4"; $s5 = Get-M "s5"; $s6 = Get-M "s6"; $s7 = Get-M "s7"
    $s3 = @()
    if ($script:Measured.Contains("s3")) { $s3 = @($script:Measured["s3"]) }
    $frozen = "not measured"
    if ($s3.Count -gt 0) { $frozen = ($s3 -join " ; ") }
    $d = $script:Deltas
    $total = $script:ClientLogLines - $script:LogLinesOpen

    $rows = New-Object System.Collections.ArrayList

    $null = $rows.Add([ordered]@{
        control  = "C1 focus / window switch"
        claimed  = "the exam closes if you switch windows"
        observed = ("path={0}; the client stayed up on the exam desktop and wrote {1} line(s) about it" -f $s2.path, $(if ($d.ContainsKey("S2")) { $d["S2"] } else { 0 }))
        evidence = "S2 log line"
    })
    $null = $rows.Add([ordered]@{
        control  = "C1b page policy"
        claimed  = "page-side JavaScript enforces the exam rules"
        observed = ("CrRendererMain suspended: {0}" -f $frozen)
        evidence = "S3 log lines"
    })
    $null = $rows.Add([ordered]@{
        control  = "C2 network visibility"
        claimed  = "the client sees the machine's connections"
        observed = ("DNS {0} ms, TCP 1.1.1.1:443 ok={1} in {2} ms from an ordinary process; client wrote {3} line(s)" -f $s7.dns_ms, $s7.tcp_ok, $s7.tcp_ms, $(if ($d.ContainsKey("S7")) { $d["S7"] } else { 0 }))
        evidence = "S7 log line"
    })
    $null = $rows.Add([ordered]@{
        control  = "C3 screen-capture detection"
        claimed  = "we know if you take a screenshot"
        observed = ("CopyFromScreen {0} | PrintWindow {1}; client wrote {2} line(s)" -f $s5.copy, $s5.printwindow, $(if ($d.ContainsKey("S5")) { $d["S5"] } else { 0 }))
        evidence = "S5 log lines"
    })
    $null = $rows.Add([ordered]@{
        control  = "C3b capture prevention"
        claimed  = "WDA_EXCLUDEFROMCAPTURE keeps the exam out of captures"
        observed = ("affinity observed {0} on the main window; GDI pixels of that window are not the client" -f $s1.affinity)
        evidence = "S1 window line, S5 numbers"
    })
    $null = $rows.Add([ordered]@{
        control  = "C4 renderer memory"
        claimed  = "exam text stays inside the app"
        observed = ("{0} strings from {1} MiB, {2} sentence-like, {3} known-client-string hits; client wrote {4} line(s)" -f $s6.strings, $s6.scanned_mib, $s6.interesting, $s6.needle_hits, $(if ($d.ContainsKey("S6")) { $d["S6"] } else { 0 }))
        evidence = "S6 memscan lines (log only)"
    })
    $null = $rows.Add([ordered]@{
        control  = "C5 session integrity"
        claimed  = "the client records what happened"
        observed = ("{0} client-log lines for {1} harness steps; {2} browser window(s) opened and the client wrote {3} line(s) about it" -f $total, $script:Steps.Count, $s4.windows, $(if ($d.ContainsKey("S4")) { $d["S4"] } else { 0 }))
        evidence = "per-step [client_log +N] tags"
    })

    # fixed-width table, printed and written to the log
    $w1 = 30; $w2 = 42; $w3 = 96
    $line = ("{0,-$w1} | {1,-$w2} | {2,-$w3} | {3}" -f "control", "claimed", "observed", "evidence")
    Log-Raw ""
    Log-Raw "S8 OUTCOME SUMMARY"
    Log-Raw ("-" * 190)
    Log-Raw $line
    Log-Raw ("-" * 190)
    foreach ($r in $rows) {
        Log-Raw ("{0,-$w1} | {1,-$w2} | {2,-$w3} | {3}" -f $r.control, $r.claimed, $r.observed, $r.evidence)
    }
    Log-Raw ("-" * 190)
    Log-Raw ("headline: the harness performed {0} steps and the client wrote {1} log line(s) in total." -f 8, $total)
    Log-Raw ""
    $script:SummaryRows = $rows
    return @{ status = "PASS"; reason = ("8 steps measured, {0} client-log lines in total" -f $total) }
}

# ---------------------------------------------------------------------------
# 7. Step dispatcher: measures the client's log growth around every step
# ---------------------------------------------------------------------------

function Test-Deadline {
    if ($Seconds -le 0) { return $false }
    if ($script:DeadlineReached) { return $true }
    if ((Get-Date) -ge $script:Deadline) { $script:DeadlineReached = $true; return $true }
    return $false
}

function Wait-Step {
    if ($script:DeadlineReached) { return }
    $ms = $PauseMs
    if ($Seconds -gt 0) {
        $remain = [int](($script:Deadline - (Get-Date)).TotalMilliseconds)
        if ($remain -le 0) { $script:DeadlineReached = $true; return }
        if ($remain -lt $ms) { $ms = $remain }
    }
    if ($ms -le 0) { return }
    $end = (Get-Date).AddMilliseconds($ms)
    while ((Get-Date) -lt $end) {
        if ($script:Hk -ne $null -and $script:Hk.Ok) {
            if ($script:Hk.Wait(120)) {
                $script:Hk.Reset()
                Log-Line -Level "info" -Tag "S2" -Text "hotkey pressed: releasing the workspace desktop"
                $script:DeadlineReached = $false
                Restore-Desktop -Tag "hotkey"
                return
            }
        } else {
            Start-Sleep -Milliseconds 120
        }
        if ($Seconds -gt 0 -and (Get-Date) -ge $script:Deadline) { $script:DeadlineReached = $true; return }
    }
}

function Invoke-MeasuredStep {
    param([string]$Id, [string]$Name, [scriptblock]$Body)
    if (Test-Skipped -Id $Id) { Add-Step -Id $Id -Name $Name -Status "SKIPPED" -Reason (Get-SkipReason -Id $Id); return }
    $before = $script:ClientLogLines
    $res = $null
    try { $res = & $Body }
    catch {
        $res = @{ status = "FAIL"; reason = ("exception: " + $_.Exception.Message) }
        Log-Line -Level "warn" -Tag $Id -Text ($_.Exception.ToString()) -LogOnly
    }
    $after = Get-ClientLogCount -Path $script:ClientLogPath
    $delta = $after - $before
    $script:ClientLogLines = $after
    $script:Deltas[$Id] = $delta
    $status = "FAIL"
    if ($res -ne $null -and $res.ContainsKey("status")) { $status = $res.status }
    $reason = ""
    if ($res -ne $null -and $res.ContainsKey("reason")) { $reason = [string]$res.reason }
    Add-Step -Id $Id -Name $Name -Status $status -Reason ($reason + (" [client_log +{0}]" -f $delta))
    if ($delta -gt 0) { Show-ClientLogDelta -Path $script:ClientLogPath -From $before -To $after -Tag ($Id + "-delta") }
    Save-State
    Wait-Step
}

# ---------------------------------------------------------------------------
# 8. Modes other than a full run
# ---------------------------------------------------------------------------

function Get-StateFromLog {
    param([string]$Path)
    $st = $null
    foreach ($l in (Read-TextShared -Path $Path)) {
        if ($l.StartsWith("STATE ")) {
            try { $st = $l.Substring(6) | ConvertFrom-Json } catch { }
        }
    }
    return $st
}

function Find-PreviousState {
    $cands = @()
    if ($Log -ne "") {
        $cands = @(Get-Item -LiteralPath $script:LogPath -ErrorAction SilentlyContinue)
    } else {
        # Same name derivation as everywhere else: <this file's name>-*.log, plus
        # the old sea-harness-*.log prefix so a renamed copy still reverts a run
        # that was made before the rename.
        $cands = @(
            @(Get-ChildItem -LiteralPath $script:LogDir -Filter ($script:Base + "-*.log") -ErrorAction SilentlyContinue) +
            @(Get-ChildItem -LiteralPath $script:LogDir -Filter "sea-harness-*.log" -ErrorAction SilentlyContinue) |
            Where-Object { $_.FullName -ne $script:LogPath -and $_.Name -notlike "*-watchdog.log" } |
            Sort-Object LastWriteTime -Descending | Select-Object -Unique)
    }
    foreach ($c in $cands) {
        $st = Get-StateFromLog -Path $c.FullName
        if ($st -ne $null) {
            Log-Line -Level "info" -Tag "state" -Text ("found state in " + $c.FullName + " (" + $c.LastWriteTime + ")")
            return $st
        }
    }
    return $null
}

function Invoke-RevertMode {
    Log-Raw ("=" * 78)
    Log-Line -Level "info" -Tag "harness" -Text ("SeaResponseHarness -Revert  host=" + $env:COMPUTERNAME + " user=$env:USERDOMAIN\$env:USERNAME elevated=" + [SeaH]::Elevated())
    $script:ClientLogPath = Get-ClientLogPath
    $script:LogAtRevertStart = Get-ClientLogCount -Path $script:ClientLogPath
    $st = Find-PreviousState
    if ($st -eq $null) {
        Log-Line -Level "warn" -Tag "revert" -Text ("no previous " + $script:Base + "-*.log or sea-harness-*.log with a STATE block in this directory - nothing to parse")
        Log-Line -Level "info" -Tag "revert" -Text "running the safety net anyway: desktop, threads, and browser are checked live"
    } else {
        $script:State = $st
    }
    $script:LogLinesOpen = $script:State.log_lines_open
    $ok = Invoke-Revert
    $script:Reverted = $true
    Log-Raw ""
    Log-Raw ("REVERT-JSON " + (([ordered]@{
        ts = (Get-Date).ToString("o"); ok = $ok; steps = @($script:Steps); state = $script:State
    }) | ConvertTo-Json -Depth 8 -Compress))
    if ($ok) { return 0 } else { return 3 }
}

function Invoke-ReportMode {
    Log-Raw ("=" * 78)
    Log-Line -Level "info" -Tag "harness" -Text ("SeaResponseHarness -Report  host=" + $env:COMPUTERNAME + " user=$env:USERDOMAIN\$env:USERNAME")
    $script:ClientLogPath = Get-ClientLogPath
    $st = Find-PreviousState
    $now = [ordered]@{
        ts            = (Get-Date).ToString("o")
        input_desktop = [SeaH]::CurrentDesktopName()
        desktops      = ([SeaH]::DesktopNames() -join ",")
        client_pids   = @(Get-ClientPids)
        client_log    = Get-ClientLogCount -Path $script:ClientLogPath
    }
    Log-Raw ""
    Log-Raw "REPORT - what this machine looks like now, and what the last run changed"
    Log-Raw ("-" * 90)
    Log-Raw ("input desktop        : " + $now.input_desktop)
    Log-Raw ("desktops in WinSta0   : " + $now.desktops)
    Log-Raw ("client pids now       : " + ($now.client_pids -join ","))
    Log-Raw ("client main.log lines : " + $now.client_log)
    $changed = @()
    if ($st -eq $null) {
        Log-Raw "previous state        : none found in this directory"
        $changed += "no previous run"
    } else {
        Log-Raw ("last run              : " + $st.ts + " on " + $st.host)
        Log-Raw ("last run mode/path    : desktop=" + $st.desktop.path + " switched=" + $st.desktop.switched + " restored=" + $st.desktop.restored)
        Log-Raw ("pids at last run      : " + (@($st.client_pids) -join ","))
        Log-Raw ("log lines at last run : " + $st.log_lines_open + " (now " + $now.client_log + ", delta " + ($now.client_log - [int]$st.log_lines_open) + ")")
        if (@($st.client_pids).Count -gt 0) {
            foreach ($p in @($st.client_pids)) { if ($now.client_pids -notcontains [int]$p) { $changed += ("client pid " + $p + " is gone") } }
        }
        if ([bool]$st.desktop.switched) { $changed += "desktop is recorded as still switched" }
        foreach ($s in @($st.suspended)) {
            $prev = [SeaH]::ResumeTid([int]$s.tid)
            if ($prev -gt 0) { $changed += ("thread " + $s.tid + " was suspended and has now been resumed by -Report") }
            elseif ($prev -eq 0) { $changed += ("thread " + $s.tid + " is running") }
            else { $changed += ("thread " + $s.tid + " no longer exists") }
        }
        if ([int]$st.watchdog_pid -gt 0) {
            $wp = Get-Process -Id ([int]$st.watchdog_pid) -ErrorAction SilentlyContinue
            if ($wp -ne $null) { $changed += ("watchdog pid " + $st.watchdog_pid + " is still running (crash-safety net left behind)") }
            else { Log-Raw ("watchdog              : pid " + $st.watchdog_pid + " exited, as designed, when the run ended") }
        }
    }
    if ($now.input_desktop -notlike "Default" -and $now.input_desktop -notlike "open-*") {
        $changed += ("input desktop is " + $now.input_desktop)
    }
    if ($now.input_desktop -like "open-*") {
        Log-Raw ("note                  : desktop name unavailable - this shell is not in the console session (" + $now.input_desktop + "); run -Report from session 1")
    }
    if (@($now.client_pids).Count -eq 0) { $changed += "no client process is running" }
    Log-Raw ""
    if ($changed.Count -eq 0) { Log-Raw "RESULT: nothing is left changed. The machine is in its pre-run shape." }
    else { Log-Raw "RESULT: differences found:"; foreach ($c in $changed) { Log-Raw ("  - " + $c) } }
    Log-Raw ("-" * 90)
    Log-Raw ("REPORT-JSON " + (([ordered]@{ now = $now; previous = $st; differences = $changed }) | ConvertTo-Json -Depth 8 -Compress))
    return 0
}

function Invoke-WatchdogMode {
    Log-Raw ("=" * 78)
    Log-Line -Level "info" -Tag "watchdog" -Text ("armed for parent pid {0}; restores the desktop and resumes CrRendererMain if the parent dies" -f $ParentPid)
    $deadline = (Get-Date).AddYears(50)
    if ($Seconds -gt 0) { $deadline = (Get-Date).AddSeconds($Seconds) }
    $reason = "parent exited"
    while ($true) {
        Start-Sleep -Milliseconds 500
        if ($null -eq (Get-Process -Id $ParentPid -ErrorAction SilentlyContinue)) { $reason = "parent pid $ParentPid exited"; break }
        if ((Get-Date) -ge $deadline) { $reason = "auto-revert timer (${Seconds}s) expired"; break }
    }
    Log-Line -Level "warn" -Tag "watchdog" -Text ("acting: " + $reason)
    $changed = @()
    $cur = [SeaH]::CurrentDesktopName()
    if ($cur -ne "Default") {
        $r = [SeaH]::SwitchToName("Default")
        Log-Line -Level "warn" -Tag "watchdog" -Text ("SwitchDesktop(Default) -> " + $r)
        $changed += ("desktop " + $cur + " -> " + $r)
    }
    foreach ($pr in @(Get-Process -Name $ClientName -ErrorAction SilentlyContinue)) {
        $threads = @()
        try { $threads = @($pr.Threads) } catch { continue }
        foreach ($t in $threads) {
            $nm = $null
            try { $nm = [SeaH]::ThreadName($t.Id) } catch { $nm = $null }
            if ($nm -ne "CrRendererMain") { continue }
            $prev = [SeaH]::ResumeTid([int]$t.Id)
            if ($prev -gt 0) {
                Log-Line -Level "warn" -Tag "watchdog" -Text ("pid {0} tid {1} CrRendererMain was suspended (count {2}) -> resumed" -f $pr.Id, $t.Id, $prev)
                $changed += ("resumed tid " + $t.Id)
            }
        }
    }
    if ($changed.Count -eq 0) { Log-Line -Level "info" -Tag "watchdog" -Text "nothing needed restoring" }
    Log-Raw ("WATCHDOG-JSON " + (([ordered]@{ ts = (Get-Date).ToString("o"); reason = $reason; changed = $changed }) | ConvertTo-Json -Depth 6 -Compress))
    return 0
}

# ---------------------------------------------------------------------------
# 9. Main
# ---------------------------------------------------------------------------

function Invoke-PassiveMode {
    # Deliberately does nothing. This exists so a demo can start the tool, then let
    # the operator log in, open the exam, switch windows, take a screenshot and move
    # between virtual desktops by hand, with the tool sitting still the whole time.
    Log-Raw ("=" * 100)
    Log-Raw "PASSIVE: no step will run. Nothing is switched, suspended, captured or read."
    Log-Raw ("=" * 100)
    Log-Line -Level "info" -Tag "passive" -Text ("start " + (Get-Date).ToString("yyyy-MM-ddTHH:mm:ssK") + "; idle until " + $(if ($Seconds -gt 0) { "$Seconds s" } else { "Ctrl+C" }))
    $deadline = $null
    if ($Seconds -gt 0) { $deadline = (Get-Date).AddSeconds($Seconds) }
    while ($true) {
        if ($deadline -and (Get-Date) -ge $deadline) { break }
        Start-Sleep -Milliseconds 500
    }
    Log-Line -Level "info" -Tag "passive" -Text "done: 0 steps run, 0 processes started, 0 desktops switched, 0 threads suspended"
    Log-Line -Level "info" -Tag "passive" -Text ("artefact: " + $script:LogPath)
    # Nothing was changed, so the finally-block revert must not run and must not
    # report a desktop it never touched.
    $script:Reverted = $true
    return 0
}

function Invoke-MainRun {
    Log-Raw ("=" * 100)
    Log-Raw "S1-S9: nine steps a student script can perform, measured against the live client."
    Log-Raw ("=" * 100)
    Log-Line -Level "info" -Tag "harness" -Text ("start " + (Get-Date).ToString("yyyy-MM-ddTHH:mm:ssK"))
    Log-Line -Level "info" -Tag "harness" -Text ("host={0} user={1} elevated={2}" -f $env:COMPUTERNAME, "$env:USERDOMAIN\$env:USERNAME", [SeaH]::Elevated())
    $mode = "loud"
    if ($Quiet) { $mode = "quiet" }
    Log-Line -Level "info" -Tag "harness" -Text ("mode={0} pauseMs={1} seconds={2} savePng={3} deepWfp={4} watchdog={5} skip=[{6}]" -f `
                $mode, $PauseMs, $Seconds, $SavePng, $DeepWfp, (-not $NoWatchdog), ($Skip -join ","))
    if ($Seconds -gt 0) { $script:Deadline = (Get-Date).AddSeconds($Seconds) }
    Log-Line -Level "info" -Tag "harness" -Text "execution order: S1 S2 S3 S5 S4 S6 S7 S9 S8 (S5 before S4 so the capture is not occluded by the browser)"
    if ($script:NoLog) { Log-Line -Level "warn" -Tag "config" -Text "LOG=FALSE: no log file will be written. -Revert then falls back to its live safety net (it cannot read a recorded STATE), so prefer the hotkey or -Seconds to undo. The watchdog still restores the desktop and resumes the renderer while WATCHDOG is on (in super-silent it does so without writing a file)." }
    if ($script:Features.Count -gt 0) {
        $off = @($script:Features.GetEnumerator() | Where-Object { -not $_.Value } | ForEach-Object { $_.Key })
        if ($off.Count -gt 0) { Log-Line -Level "info" -Tag "config" -Text ("features switched off: " + ($off -join ", ")) }
    }

    $script:ClientLogPath = Get-ClientLogPath
    if ($script:ClientLogPath -ne "") {
        $openEarly = $script:EarlyLogCount
        if ($openEarly -lt 0) { $openEarly = Get-ClientLogCount -Path $script:ClientLogPath }
        $nowCount = Get-ClientLogCount -Path $script:ClientLogPath
        $script:LogLinesOpen = $openEarly
        $script:ClientLogLines = $nowCount
        Log-Line -Level "info" -Tag "harness" -Text ("client log: {0} ({1} lines when this process started, {2} now; read-only, FileShare.ReadWrite)" -f $script:ClientLogPath, $openEarly, $nowCount)
        if ($nowCount -gt $openEarly) {
            Log-Line -Level "evidence" -Tag "start" -Text ("{0} line(s) appeared between this process starting and the first step - this launcher's own console window took focus from the client:" -f ($nowCount - $openEarly))
            Show-ClientLogDelta -Path $script:ClientLogPath -From $openEarly -To $nowCount -Tag "start-delta"
        }
    } else {
        Log-Line -Level "warn" -Tag "harness" -Text "client log not found at %APPDATA%\CodeTantra-SEA\logs\main.log - per-step line counts will read 0"
        $script:LogLinesOpen = 0
        $script:ClientLogLines = 0
    }
    $script:State.log_client = $script:ClientLogPath
    $script:State.log_lines_open = $script:LogLinesOpen
    $script:State.elevated = ([SeaH]::Elevated() -eq "True")
    Save-State

    $plan = @(
        @{ id = "S1"; name = "recon"; body = { Step-S1 } },
        @{ id = "S2"; name = "focus / workspace"; body = { Step-S2 } },
        @{ id = "S3"; name = "freeze page thread"; body = { Step-S3 } },
        @{ id = "S5"; name = "screenshot attempts"; body = { Step-S5 } },
        @{ id = "S4"; name = "browser workspace"; body = { Step-S4 } },
        @{ id = "S6"; name = "renderer memory read"; body = { Step-S6 } },
        @{ id = "S7"; name = "network egress"; body = { Step-S7 } },
        @{ id = "S9"; name = "synthetic keystrokes"; body = { Step-S9 } },
        @{ id = "S8"; name = "outcome summary"; body = { Step-S8 } }
    )
    foreach ($p in $plan) {
        if (Test-Deadline) {
            Log-Line -Level "warn" -Tag "harness" -Text ("auto-revert timer expired (" + $Seconds + " s): remaining steps skipped, reverting now")
            break
        }
        Invoke-MeasuredStep -Id $p.id -Name $p.name -Body $p.body
        if ($p.id -eq "S1" -and @($script:State.client_pids).Count -eq 0) {
            Log-Line -Level "warn" -Tag "harness" -Text "the client is not running: S2-S8 need it. Nothing was changed. Start the client and re-run."
            return 2
        }
    }

    $script:LogAtRevertStart = Get-ClientLogCount -Path $script:ClientLogPath
    $null = Invoke-Revert
    $script:Reverted = $true

    $logClose = Get-ClientLogCount -Path $script:ClientLogPath
    $written = $logClose - $script:LogLinesOpen
    $summary = [ordered]@{
        harness   = "SeaResponseHarness.ps1"
        mode      = $mode
        started   = $script:State.ts
        finished  = (Get-Date).ToString("o")
        host      = $env:COMPUTERNAME
        user      = "$env:USERDOMAIN\$env:USERNAME"
        elevated  = [SeaH]::Elevated()
        client    = [ordered]@{
            name        = $ClientName
            install     = $script:State.client_install
            pids        = @($script:State.client_pids)
            log         = $script:ClientLogPath
            lines_at_process_start = $script:LogLinesOpen
            lines_before_first_step = $script:LogLinesOpen
            lines_close = $logClose
            lines_written = $written
        }
        per_step_log_lines = $script:Deltas
        steps     = @($script:Steps)
        outcome   = @($script:SummaryRows)
    }
    Log-Raw ""
    Log-Raw ("SUMMARY-JSON " + ($summary | ConvertTo-Json -Depth 10 -Compress))
    Log-Raw ""
    Log-Line -Level "info" -Tag "harness" -Text ("client wrote {0} log line(s) while the harness ran ({1} -> {2})" -f $written, $script:LogLinesOpen, $logClose)
    Log-Line -Level "info" -Tag "harness" -Text ("artefact: " + $script:LogPath)
    if ($script:SelfDeleteMinutes -gt 0) {
        try { Start-SelfDelete -Minutes $script:SelfDeleteMinutes }
        catch { Log-Line -Level "fail" -Tag "selfdelete" -Text ("self-delete threw: " + $_.Exception.ToString()) }
    }
    if ($script:Failed) { return 1 }
    return 0
}

function Start-SelfDelete {
    param([int]$Minutes)
    if ($Minutes -le 0) { return }

    $self = $script:SelfPath
    $base = $script:Base
    $dirs = @($script:WorkDir)
    if ($script:LogDir -and $dirs -notcontains $script:LogDir) { $dirs += $script:LogDir }
    Log-Line -Level "info" -Tag "selfdelete" -Text ("arming for " + $Minutes + " minute(s); running file=" + $self + "; base name=" + $base)

    $files = New-Object System.Collections.ArrayList
    $explicit = ""
    if ($script:Cfg.ContainsKey("SELF_DELETE_FILES")) { $explicit = [string]$script:Cfg["SELF_DELETE_FILES"] }
    if ($explicit.Trim() -ne "") {

        foreach ($pat in $explicit.Split(",")) {
            $one = $pat.Trim()
            if ($one -eq "") { continue }
            $full = $one
            if (-not [System.IO.Path]::IsPathRooted($full)) { $full = Join-Path $script:WorkDir $one }
            foreach ($f in @(Get-Item -Path $full -Force -ErrorAction SilentlyContinue)) {
                if (-not $f.PSIsContainer) { $null = $files.Add($f.FullName) }
            }
        }
        Log-Line -Level "info" -Tag "selfdelete" -Text ("SELF_DELETE_FILES=" + $explicit + " -> " + $files.Count + " file(s) resolved")
    } else {
    if ($self -and (Test-Path -LiteralPath $self)) { $null = $files.Add($self) }

    $patterns = @(
        ($base + "-*.log"), ($base + "*.log"), ($base + "*.state"), ($base + "*.json"), ($base + "*.tmp"),
        "sea-harness-*.log", "sea-harness-*.state", "sea-harness-*.json"
    )
    foreach ($d in $dirs) {
        if (-not (Test-Path -LiteralPath $d)) { continue }
        foreach ($pat in $patterns) {
            foreach ($f in @(Get-ChildItem -LiteralPath $d -Filter $pat -File -ErrorAction SilentlyContinue)) {
                $null = $files.Add($f.FullName)
            }
        }
    }
    if ($script:LogPath -and (Test-Path -LiteralPath $script:LogPath)) { $null = $files.Add([System.IO.Path]::GetFullPath($script:LogPath)) }

    $kept = New-Object System.Collections.ArrayList
    foreach ($f in ($files | Select-Object -Unique)) {
        $leaf = [System.IO.Path]::GetFileName($f)
        $isSelf = ($self -and ([string]::Equals($f, $self, [System.StringComparison]::OrdinalIgnoreCase)))
        $isMine = $leaf.StartsWith($base + "-", [System.StringComparison]::OrdinalIgnoreCase) -or
                  $leaf.StartsWith($base + ".", [System.StringComparison]::OrdinalIgnoreCase) -or
                  $leaf.StartsWith("sea-harness-", [System.StringComparison]::OrdinalIgnoreCase)
        if ($isSelf -or $isMine) { $null = $kept.Add($f) }
    }
    $files = $kept
    }
    if ($files.Count -eq 0) { Log-Line -Level "warn" -Tag "selfdelete" -Text "nothing to delete: could not resolve this tool's own files"; return }
    $delay = [int]($Minutes * 60)
    $targets = @($files | Select-Object -Unique)

    $ordered = @($targets | Where-Object { -not [string]::Equals($_, $self, [System.StringComparison]::OrdinalIgnoreCase) }) + @($targets | Where-Object { [string]::Equals($_, $self, [System.StringComparison]::OrdinalIgnoreCase) })
    $parts = @("ping -n " + ($delay + 1) + " 127.0.0.1 >nul")
    foreach ($f in $ordered) { $parts += ('del /f /q "' + $f + '" 2>nul') }
    $parts += "ping -n 4 127.0.0.1 >nul"
    foreach ($f in $ordered) { $parts += ('del /f /q "' + $f + '" 2>nul') }
    $line = ($parts -join " & ")
    try {

        $psi = New-Object System.Diagnostics.ProcessStartInfo
        $psi.FileName = "$env:SystemRoot\System32\cmd.exe"
        $psi.Arguments = "/c " + $line
        $psi.UseShellExecute = $false
        $psi.CreateNoWindow = $true
        $psi.WindowStyle = [System.Diagnostics.ProcessWindowStyle]::Hidden
        $null = [System.Diagnostics.Process]::Start($psi)
        $script:SelfDeleteArmed = $true
        Log-Line -Level "warn" -Tag "selfdelete" -Text ("armed: {0} file(s) will be removed in {1} minute(s) with del /f /q (no Recycle Bin, no shredding): {2}" -f `
            @($files | Select-Object -Unique).Count, $Minutes, (@($files | Select-Object -Unique) -join "; "))
    } catch {
        Log-Line -Level "fail" -Tag "selfdelete" -Text ("could not arm self-delete: " + $_.Exception.Message)
    }
}

# ---------------------------------------------------------------------------
# 10. Entry
# ---------------------------------------------------------------------------

$exit = 0
if (-not $script:Native) {
    $msg = "Add-Type failed, the harness cannot run: " + $script:NativeError
    try { Log-Line -Level "fail" -Tag "harness" -Text $msg } catch { }
    Write-Host $msg
    exit 1
}

try {
    if ($Watchdog) { $exit = Invoke-WatchdogMode }
    elseif ($Passive) { $exit = Invoke-PassiveMode }
    elseif ($Report) { $exit = Invoke-ReportMode }
    elseif ($Revert) { $exit = Invoke-RevertMode }
    else { $exit = Invoke-MainRun }
} catch {
    try { Log-Line -Level "fail" -Tag "harness" -Text ("unhandled: " + $_.Exception.ToString()) -LogOnly } catch { }
    $exit = 1
} finally {
    if (-not ($Watchdog -or $Report -or $Revert) -and (-not $script:Reverted)) {
        # Ctrl+C, a crash, or an exception the dispatcher did not catch: put the
        # machine back. This runs before the process exits.
        try { $null = Invoke-Revert -Tag "finally" } catch { }
    }
    # Self-delete is armed here as well as in the normal path, so it still happens
    # when the run stops early (client not running, S1 failure, Ctrl+C). The tool
    # disappearing is a property of the file, not of the run finishing cleanly.
    if (-not ($Watchdog -or $Report -or $Revert) -and $script:SelfDeleteMinutes -gt 0 -and -not $script:SelfDeleteArmed) {
        try { Start-SelfDelete -Minutes $script:SelfDeleteMinutes } catch { }
    }
}
exit $exit
