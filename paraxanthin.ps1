<#
.SYNOPSIS
    paraxanthin. Keeps the display awake and Teams presence green.

.DESCRIPTION
    Injects an unused key (F15 by default) so the Windows input-idle timer stays
    low (Teams presence stays green), and holds ES_DISPLAY_REQUIRED so the screen
    does not dim or sleep. Lives in the notification area, not in a window:
    right-click the tray icon and choose Exit to stop it.

.PARAMETER IntervalSeconds
    Seconds between checks. Keep it below the shortest idle/presence timeout.
    Default 60.

.PARAMETER Key
    Unused key to inject: F15 or F24. Neither exists on normal keyboards and
    both are unassigned in normal apps.

.PARAMETER NoDisplayWake
    Only reset input idle. Let Windows dim/sleep the display as configured.

.PARAMETER LogPath
    Optional file for start/stop/error lines. Useful when launched hidden.

.PARAMETER SelfTest
    Builds the tray UI, runs one tick, cleans up, and exits. For verification.

.EXAMPLE
    .\paraxanthin.ps1

.EXAMPLE
    .\paraxanthin.ps1 -IntervalSeconds 30 -Key F24
#>

[CmdletBinding()]
param(
    [ValidateRange(10, 3600)]
    [int]$IntervalSeconds = 60,

    [ValidateSet('F15', 'F24')]
    [string]$Key = 'F15',

    [switch]$NoDisplayWake,

    [string]$LogPath,

    [switch]$SelfTest
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# --- one instance per session ----------------------------------------------
$mutex = New-Object System.Threading.Mutex($false, 'Local\paraxanthin')
try {
    $acquired = $mutex.WaitOne(0)
}
catch [System.Threading.AbandonedMutexException] {
    # Previous instance was killed without cleaning up. Take ownership.
    $acquired = $true
}
if (-not $acquired) { exit 0 }

function Write-Log {
    param([string]$Message)
    if ($LogPath) {
        try {
            $line = '{0} {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Message
            Add-Content -LiteralPath $LogPath -Value $line -ErrorAction Stop
        }
        catch { }
    }
}

# WinForms tray icon needs an STA thread. powershell.exe 5.1 is STA by default,
# but pwsh 7 needs -STA, so fail clearly instead of half-working.
if ([System.Threading.Thread]::CurrentThread.GetApartmentState() -ne [System.Threading.ApartmentState]::STA) {
    Write-Log 'error: must run in an STA thread (powershell.exe -STA)'
    try { $mutex.ReleaseMutex() } catch { }
    exit 1
}

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing

Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;

public static class Paraxanthin
{
    public const uint ES_CONTINUOUS = 0x80000000;
    public const uint ES_SYSTEM_REQUIRED = 0x00000001;
    public const uint ES_DISPLAY_REQUIRED = 0x00000002;

    [DllImport("kernel32.dll", SetLastError = true)]
    public static extern uint SetThreadExecutionState(uint esFlags);

    [StructLayout(LayoutKind.Sequential)]
    private struct LASTINPUTINFO
    {
        public uint cbSize;
        public uint dwTime;
    }

    [DllImport("user32.dll")]
    private static extern bool GetLastInputInfo(ref LASTINPUTINFO plii);

    [DllImport("kernel32.dll")]
    private static extern uint GetTickCount();

    public static uint IdleMilliseconds()
    {
        LASTINPUTINFO lii = new LASTINPUTINFO();
        lii.cbSize = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO));
        if (!GetLastInputInfo(ref lii)) return 0;
        return unchecked(GetTickCount() - lii.dwTime);
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct MOUSEINPUT
    {
        public int dx;
        public int dy;
        public uint mouseData;
        public uint dwFlags;
        public uint time;
        public IntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct KEYBDINPUT
    {
        public ushort wVk;
        public ushort wScan;
        public uint dwFlags;
        public uint time;
        public IntPtr dwExtraInfo;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct HARDWAREINPUT
    {
        public uint uMsg;
        public ushort wParamL;
        public ushort wParamH;
    }

    [StructLayout(LayoutKind.Explicit)]
    private struct InputUnion
    {
        [FieldOffset(0)] public MOUSEINPUT mi;
        [FieldOffset(0)] public KEYBDINPUT ki;
        [FieldOffset(0)] public HARDWAREINPUT hi;
    }

    [StructLayout(LayoutKind.Sequential)]
    private struct INPUT
    {
        public uint type;
        public InputUnion U;
    }

    [DllImport("user32.dll", SetLastError = true)]
    private static extern uint SendInput(uint nInputs, INPUT[] pInputs, int cbSize);

    [DllImport("user32.dll", SetLastError = true)]
    public static extern bool DestroyIcon(IntPtr hIcon);

    // One down+up key injection. Resets the OS input-idle timer, so Windows
    // screensaver/lock and apps that read idle time (Teams presence) see activity.
    public static bool PressKey(ushort virtualKey)
    {
        INPUT[] inputs = new INPUT[2];
        inputs[0].type = 1; // INPUT_KEYBOARD
        inputs[0].U.ki.wVk = virtualKey;
        inputs[0].U.ki.dwFlags = 0;
        inputs[1].type = 1;
        inputs[1].U.ki.wVk = virtualKey;
        inputs[1].U.ki.dwFlags = 2; // KEYEVENTF_KEYUP
        return SendInput(2, inputs, Marshal.SizeOf(typeof(INPUT))) == 2;
    }
}
'@

$script:virtualKey = switch ($Key) {
    'F15' { 0x7E }
    'F24' { 0x87 }
}
# Only inject when the user is actually idle. If they are typing or moving the
# mouse, the idle timer is already low and no fake key is needed.
$script:idleThresholdMs = [int][Math]::Min(15000, $IntervalSeconds * 1000)
$script:enabled = $true
$script:cleanedUp = $false
$script:iconHandle = [IntPtr]::Zero
$script:notify = $null
$script:timer = $null

function Invoke-Tick {
    param([switch]$SkipInject)
    if (-not $script:enabled) { return }

    $flags = [Paraxanthin]::ES_CONTINUOUS -bor [Paraxanthin]::ES_SYSTEM_REQUIRED
    if (-not $NoDisplayWake) {
        $flags = $flags -bor [Paraxanthin]::ES_DISPLAY_REQUIRED
    }
    [void][Paraxanthin]::SetThreadExecutionState([uint32]$flags)

    if (-not $SkipInject) {
        if ([Paraxanthin]::IdleMilliseconds() -ge $script:idleThresholdMs) {
            if (-not [Paraxanthin]::PressKey([uint16]$script:virtualKey)) {
                Write-Log 'warning: SendInput failed'
            }
        }
    }
}

function New-ParaxanthinIcon {
    $s = 32
    $bmp = New-Object System.Drawing.Bitmap($s, $s)
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        $green = $null
        $white = $null
        try {
            $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
            $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
            $g.Clear([System.Drawing.Color]::Transparent)
            $green = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 22, 82, 42))
            $white = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)

            $g.FillEllipse($green, 0, 0, $s - 1, $s - 1)

            # Handle ring, drawn first so the cup body covers its left side.
            $ring = New-Object System.Drawing.Drawing2D.GraphicsPath
            try {
                $ring.FillMode = [System.Drawing.Drawing2D.FillMode]::Alternate
                $ring.AddEllipse(20, 12.5, 7, 7)
                $ring.AddEllipse(22.6, 15.1, 1.8, 1.8)
                $g.FillPath($white, $ring)
            }
            finally { $ring.Dispose() }

            # Cup body: straight sides, rounded bottom.
            $cup = New-Object System.Drawing.Drawing2D.GraphicsPath
            try {
                $cup.AddLine(8.5, 12.5, 23, 12.5)
                $cup.AddLine(23, 12.5, 23, 19)
                $cup.AddArc(8.5, 16, 14.5, 6, 0, 180)
                $cup.CloseFigure()
                $g.FillPath($white, $cup)
            }
            finally { $cup.Dispose() }

            # Saucer.
            $g.FillEllipse($white, 5, 22.5, 22, 4)
        }
        finally {
            if ($white) { $white.Dispose() }
            if ($green) { $green.Dispose() }
            $g.Dispose()
        }
        $handle = $bmp.GetHicon()
    }
    finally { $bmp.Dispose() }
    $script:iconHandle = $handle
    return [System.Drawing.Icon]::FromHandle($handle)
}

function Stop-Paraxanthin {
    if ($script:cleanedUp) { return }
    $script:cleanedUp = $true

    if ($script:timer) {
        try { $script:timer.Stop(); $script:timer.Dispose() } catch { }
    }
    if ($script:notify) {
        try { $script:notify.Visible = $false; $script:notify.Dispose() } catch { }
    }
    try { [void][Paraxanthin]::SetThreadExecutionState([uint32][Paraxanthin]::ES_CONTINUOUS) } catch { }
    if ($script:iconHandle -ne [IntPtr]::Zero) {
        try { [void][Paraxanthin]::DestroyIcon($script:iconHandle) } catch { }
        $script:iconHandle = [IntPtr]::Zero
    }
}

# --- tray UI ----------------------------------------------------------------
$notify = New-Object System.Windows.Forms.NotifyIcon
$notify.Icon = New-ParaxanthinIcon
$notify.Text = "paraxanthin - every ${IntervalSeconds}s ($Key)"
$notify.Visible = $true

$menu = New-Object System.Windows.Forms.ContextMenuStrip
$statusItem = New-Object System.Windows.Forms.ToolStripMenuItem("Every ${IntervalSeconds}s, key $Key")
$statusItem.Enabled = $false

$pauseItem = New-Object System.Windows.Forms.ToolStripMenuItem('Keep awake')
$pauseItem.CheckOnClick = $true
$pauseItem.Checked = $true
$pauseItem.add_Click({
    $script:enabled = $pauseItem.Checked
    if (-not $script:enabled) {
        [void][Paraxanthin]::SetThreadExecutionState([uint32][Paraxanthin]::ES_CONTINUOUS)
    }
    $notify.Text = if ($script:enabled) { "paraxanthin - every ${IntervalSeconds}s ($Key)" } else { 'paraxanthin - paused' }
})

$exitItem = New-Object System.Windows.Forms.ToolStripMenuItem('Exit')
$exitItem.add_Click({
    Stop-Paraxanthin
    [System.Windows.Forms.Application]::Exit()
})

$null = $menu.Items.Add($statusItem)
$null = $menu.Items.Add($pauseItem)
$null = $menu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$null = $menu.Items.Add($exitItem)
$notify.ContextMenuStrip = $menu

$timer = New-Object System.Windows.Forms.Timer
$timer.Interval = $IntervalSeconds * 1000
$timer.add_Tick({ Invoke-Tick })
$script:timer = $timer
$script:notify = $notify

Write-Log ("started: interval={0}s key={1} displayWake={2}" -f $IntervalSeconds, $Key, (-not $NoDisplayWake))

if ($SelfTest) {
    Invoke-Tick -SkipInject
    Write-Output 'selftest: ok'
    Stop-Paraxanthin
    try { $mutex.ReleaseMutex() } catch { }
    exit 0
}

$timer.Start()
try {
    [System.Windows.Forms.Application]::Run()
}
catch {
    Write-Log ("error: {0}" -f $_.Exception.Message)
}
finally {
    Stop-Paraxanthin
    try { $mutex.ReleaseMutex() } catch { }
    Write-Log 'stopped'
}
