<#
.SYNOPSIS
    Draws the paraxanthin logo (assets/logo.png).

.DESCRIPTION
    Deterministic, vector-style mark: white coffee cup and steam on a dark green
    disc, transparent corners. No image libraries beyond System.Drawing.

.EXAMPLE
    powershell -File assets/make-logo.ps1
#>

param(
    [string]$OutFile = (Join-Path $PSScriptRoot 'logo.png'),
    [int]$Size = 1024
)

Add-Type -AssemblyName System.Drawing
$ErrorActionPreference = 'Stop'

function Add-RoundedRect {
    param($Path, [float]$X, [float]$Y, [float]$W, [float]$H, [float]$R)
    $d = $R * 2
    $Path.AddArc($X, $Y, $d, $d, 180, 90)
    $Path.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $Path.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90)
    $Path.AddArc($X, $Y + $H - $d, $d, $d, 90, 90)
    $Path.CloseFigure()
}

$k = $Size / 1024.0
function P([double]$v) { [single]($v * $k) }

$green = [System.Drawing.Color]::FromArgb(255, 22, 82, 42)
$dark = [System.Drawing.Color]::FromArgb(255, 12, 46, 25)
$white = [System.Drawing.Color]::White

$bmp = New-Object System.Drawing.Bitmap($Size, $Size, [System.Drawing.Imaging.PixelFormat]::Format32bppArgb)
$g = [System.Drawing.Graphics]::FromImage($bmp)
$greenBrush = New-Object System.Drawing.SolidBrush($green)
$whiteBrush = New-Object System.Drawing.SolidBrush($white)
$darkPen = New-Object System.Drawing.Pen($dark, (P 20))
$whitePen = New-Object System.Drawing.Pen($white, (P 26))
$whitePen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
$whitePen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round

try {
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.PixelOffsetMode = [System.Drawing.Drawing2D.PixelOffsetMode]::HighQuality
    $g.Clear([System.Drawing.Color]::Transparent)

    # Dark green disc, slightly inset so a platform's circular crop cannot clip it.
    $g.FillEllipse($greenBrush, (P 8), (P 8), (P 1008), (P 1008))
    $g.DrawEllipse($darkPen, (P 34), (P 34), (P 956), (P 956))

    # Two steam curls.
    $steam = @(
        @(430, 400, 350, 310, 470, 290, 410, 180),
        @(610, 400, 690, 310, 560, 290, 620, 180)
    )
    foreach ($s in $steam) {
        $path = New-Object System.Drawing.Drawing2D.GraphicsPath
        $path.AddBezier((P $s[0]), (P $s[1]), (P $s[2]), (P $s[3]), (P $s[4]), (P $s[5]), (P $s[6]), (P $s[7]))
        $g.DrawPath($whitePen, $path)
        $path.Dispose()
    }

    # Handle ring, behind the cup, so the left half hides under the body.
    $ring = New-Object System.Drawing.Drawing2D.GraphicsPath
    $ring.FillMode = [System.Drawing.Drawing2D.FillMode]::Alternate
    $ring.AddEllipse((P 640), (P 430), (P 200), (P 200))
    $ring.AddEllipse((P 700), (P 490), (P 80), (P 80))
    $g.FillPath($whiteBrush, $ring)
    $ring.Dispose()

    # Cup body: straight sides, rounded bottom.
    $cup = New-Object System.Drawing.Drawing2D.GraphicsPath
    $cup.AddLine((P 310), (P 420), (P 714), (P 420))
    $cup.AddLine((P 714), (P 420), (P 714), (P 620))
    $cup.AddArc((P 310), (P 545), (P 404), (P 150), 0, 180)
    $cup.CloseFigure()
    $g.FillPath($whiteBrush, $cup)
    $cup.Dispose()

    # Saucer.
    $saucer = New-Object System.Drawing.Drawing2D.GraphicsPath
    Add-RoundedRect $saucer (P 210) (P 720) (P 604) (P 74) (P 37)
    $g.FillPath($whiteBrush, $saucer)
    $saucer.Dispose()
}
finally {
    $g.Dispose()
    $greenBrush.Dispose()
    $whiteBrush.Dispose()
    $darkPen.Dispose()
    $whitePen.Dispose()
}

$dir = Split-Path -Parent $OutFile
if ($dir -and -not (Test-Path -LiteralPath $dir)) {
    New-Item -ItemType Directory -Path $dir -Force | Out-Null
}
$bmp.Save($OutFile, [System.Drawing.Imaging.ImageFormat]::Png)
$bmp.Dispose()
Write-Output "wrote $OutFile ($Size x $Size)"
