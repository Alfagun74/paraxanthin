<#
.SYNOPSIS
    Caffeine clone with a tray icon. No admin rights needed.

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
    .\CaffeineClone.ps1

.EXAMPLE
    .\CaffeineClone.ps1 -IntervalSeconds 30 -Key F24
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
$mutex = New-Object System.Threading.Mutex($false, 'Local\CaffeineClonePS')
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

public static class CaffeineClone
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

    $flags = [CaffeineClone]::ES_CONTINUOUS -bor [CaffeineClone]::ES_SYSTEM_REQUIRED
    if (-not $NoDisplayWake) {
        $flags = $flags -bor [CaffeineClone]::ES_DISPLAY_REQUIRED
    }
    [void][CaffeineClone]::SetThreadExecutionState([uint32]$flags)

    if (-not $SkipInject) {
        if ([CaffeineClone]::IdleMilliseconds() -ge $script:idleThresholdMs) {
            if (-not [CaffeineClone]::PressKey([uint16]$script:virtualKey)) {
                Write-Log 'warning: SendInput failed'
            }
        }
    }
}

function New-CaffeineIcon {
    $size = 32
    $bmp = New-Object System.Drawing.Bitmap($size, $size)
    try {
        $g = [System.Drawing.Graphics]::FromImage($bmp)
        try {
            $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
            $g.Clear([System.Drawing.Color]::Transparent)
            $brush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::FromArgb(255, 22, 82, 42))
            try { $g.FillEllipse($brush, 0, 0, $size - 1, $size - 1) } finally { $brush.Dispose() }
            $font = New-Object System.Drawing.Font('Segoe UI', [float]20, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
            try {
                $fmt = New-Object System.Drawing.StringFormat
                try {
                    $fmt.Alignment = [System.Drawing.StringAlignment]::Center
                    $fmt.LineAlignment = [System.Drawing.StringAlignment]::Center
                    $rect = [System.Drawing.RectangleF]::new(0, 0, [float]$size, [float]$size)
                    $g.DrawString('C', $font, [System.Drawing.Brushes]::White, $rect, $fmt)
                }
                finally { $fmt.Dispose() }
            }
            finally { $font.Dispose() }
        }
        finally { $g.Dispose() }
        $handle = $bmp.GetHicon()
    }
    finally { $bmp.Dispose() }
    $script:iconHandle = $handle
    return [System.Drawing.Icon]::FromHandle($handle)
}

function Stop-Caffeine {
    if ($script:cleanedUp) { return }
    $script:cleanedUp = $true

    if ($script:timer) {
        try { $script:timer.Stop(); $script:timer.Dispose() } catch { }
    }
    if ($script:notify) {
        try { $script:notify.Visible = $false; $script:notify.Dispose() } catch { }
    }
    try { [void][CaffeineClone]::SetThreadExecutionState([uint32][CaffeineClone]::ES_CONTINUOUS) } catch { }
    if ($script:iconHandle -ne [IntPtr]::Zero) {
        try { [void][CaffeineClone]::DestroyIcon($script:iconHandle) } catch { }
        $script:iconHandle = [IntPtr]::Zero
    }
}

# --- tray UI ----------------------------------------------------------------
$notify = New-Object System.Windows.Forms.NotifyIcon
$notify.Icon = New-CaffeineIcon
$notify.Text = "Caffeine clone - every ${IntervalSeconds}s ($Key)"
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
        [void][CaffeineClone]::SetThreadExecutionState([uint32][CaffeineClone]::ES_CONTINUOUS)
    }
    $notify.Text = if ($script:enabled) { "Caffeine clone - every ${IntervalSeconds}s ($Key)" } else { 'Caffeine clone - paused' }
})

$exitItem = New-Object System.Windows.Forms.ToolStripMenuItem('Exit')
$exitItem.add_Click({
    Stop-Caffeine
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
    Stop-Caffeine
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
    Stop-Caffeine
    try { $mutex.ReleaseMutex() } catch { }
    Write-Log 'stopped'
}
