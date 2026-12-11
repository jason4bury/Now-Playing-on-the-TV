<#
.SYNOPSIS
    Draws Now Playing on the TV's icon: a white TV with a music note on its screen, on a solid rounded tile in the app's colour.

.DESCRIPTION
    Writes assets\Now-Playing-on-the-TV.ico (16, 20, 24, 32, 40, 48, 64 and 256 pixels, each drawn at its own
    size so small ones stay sharp) and assets\Now-Playing-on-the-TV.png (256 pixels, for the README and About box).
    The tile fills the whole square, so the taskbar icon is full size and solid. Run it again with -Colour when
    the app's colour changes ($script:AccentColour in src\Now-Playing-on-the-TV.ps1).

.EXAMPLE
    .\tools\Make-Icon.ps1 -Colour '#0E7490'

.NOTES
    Copyright (c) 2026 Jason Rhodes - MIT licence (see LICENSE)
#>

#Requires -Version 5.1
[CmdletBinding()]
param(
    [ValidatePattern('^#[0-9A-Fa-f]{6}$')][string]$Colour = '#0E7490',
    [string]$OutDir
)

$ErrorActionPreference = 'Stop'
if (-not $OutDir) { $OutDir = Join-Path (Split-Path -Parent (Split-Path -Parent $MyInvocation.MyCommand.Path)) 'assets' }
Add-Type -AssemblyName System.Drawing

function New-RoundRect([single]$X, [single]$Y, [single]$W, [single]$H, [single]$R) {
    $p = New-Object Drawing.Drawing2D.GraphicsPath
    if ($R -le 0.5) { $p.AddRectangle((New-Object Drawing.RectangleF $X, $Y, $W, $H)); return $p }
    $d = 2 * $R
    $p.AddArc($X, $Y, $d, $d, 180, 90); $p.AddArc($X + $W - $d, $Y, $d, $d, 270, 90)
    $p.AddArc($X + $W - $d, $Y + $H - $d, $d, $d, 0, 90); $p.AddArc($X, $Y + $H - $d, $d, $d, 90, 90); $p.CloseFigure()
    return $p
}

function New-IconImage([int]$Size) {
    $bmp = New-Object Drawing.Bitmap $Size, $Size, ([Drawing.Imaging.PixelFormat]::Format32bppArgb)
    $g = [Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = 'AntiAlias'; $g.InterpolationMode = 'HighQualityBicubic'; $g.PixelOffsetMode = 'HighQuality'
    $g.Clear([Drawing.Color]::Transparent)
    $s = [single]$Size
    $base = [Drawing.ColorTranslator]::FromHtml($Colour)
    $top  = [Drawing.Color]::FromArgb(255, [Math]::Min(255, $base.R + 34), [Math]::Min(255, $base.G + 40), [Math]::Min(255, $base.B + 40))
    $dark = [Drawing.Color]::FromArgb(255, [int]($base.R * 0.55), [int]($base.G * 0.55), [int]($base.B * 0.55))
    $small = $Size -le 24

    # The tile: the whole square, rounded corners (less rounded when tiny, so the corners stay filled).
    $r = if ($small) { $s * 0.16 } else { $s * 0.2 }
    $brush = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF 0, 0, $s, $s), $top, $base, 90.0
    $g.FillPath($brush, (New-RoundRect 0 0 $s $s $r))

    # The TV: a white rounded body with a screen inside it, on a little stand.
    if ($small) { $tx = $s * 0.10; $ty = $s * 0.16; $tw = $s * 0.80; $th = $s * 0.58; $bez = [Math]::Max(1.5, $s * 0.09) }
    else { $tx = $s * 0.14; $ty = $s * 0.19; $tw = $s * 0.72; $th = $s * 0.50; $bez = $s * 0.05 }
    $g.FillPath([Drawing.Brushes]::White, (New-RoundRect ([single]$tx) ([single]$ty) ([single]$tw) ([single]$th) ([single]($s * 0.07))))
    $sx = $tx + $bez; $sy = $ty + $bez; $sw = $tw - 2 * $bez; $sh = $th - 2 * $bez
    $screen = New-Object Drawing.Drawing2D.LinearGradientBrush (New-Object Drawing.RectangleF ([single]$sx), ([single]$sy), ([single]$sw), ([single]$sh)), $dark, ([Drawing.Color]::FromArgb(255, [int]($base.R * 0.8), [int]($base.G * 0.8), [int]($base.B * 0.8))), 90.0
    $g.FillPath($screen, (New-RoundRect ([single]$sx) ([single]$sy) ([single]$sw) ([single]$sh) ([single]($s * 0.035))))
    # The stand: a neck and a foot.
    $neckW = $s * 0.12; $footW = $s * 0.40; $footH = [Math]::Max(1.5, $s * 0.07)
    $ny = $ty + $th
    $g.FillRectangle([Drawing.Brushes]::White, [single]($s / 2 - $neckW / 2), [single]($ny - 1), [single]$neckW, [single]($s * 0.08 + 1))
    $g.FillPath([Drawing.Brushes]::White, (New-RoundRect ([single]($s / 2 - $footW / 2)) ([single]($ny + $s * 0.075)) ([single]$footW) ([single]$footH) ([single]($footH / 2))))

    # The music note on the screen: a white quaver (two notes joined, when there's room).
    $cx = $sx + $sw / 2; $cy = $sy + $sh / 2
    $hr = if ($small) { $sh * 0.20 } else { $sh * 0.15 }             # note head radius (across)
    $stemW = [Math]::Max(1.2, $s * 0.035)
    $white = [Drawing.Brushes]::White
    if ($small) {
        $hx = $cx - $hr * 0.4; $hy = $cy + $sh * 0.20
        $g.FillEllipse($white, [single]($hx - $hr), [single]($hy - $hr * 0.8), [single](2 * $hr), [single](1.6 * $hr))
        $stemX = $hx + $hr - $stemW; $stemTop = $sy + $sh * 0.10
        $g.FillRectangle($white, [single]$stemX, [single]$stemTop, [single]$stemW, [single]($hy - $stemTop))
        $g.FillRectangle($white, [single]$stemX, [single]$stemTop, [single]($hr * 1.3), [single]([Math]::Max(1.2, $sh * 0.16)))
    } else {
        $gap = $sw * 0.22
        $h1x = $cx - $gap / 2 - $hr * 0.3; $h2x = $cx + $gap / 2 + $hr * 0.5
        $h1y = $cy + $sh * 0.22; $h2y = $cy + $sh * 0.15
        foreach ($h in @(@($h1x, $h1y), @($h2x, $h2y))) {
            $st = $g.Save()
            $g.TranslateTransform([single]$h[0], [single]$h[1]); $g.RotateTransform(-20)
            $g.FillEllipse($white, [single](-$hr * 1.15), [single](-$hr * 0.82), [single](2.3 * $hr), [single](1.64 * $hr))
            $g.Restore($st)
        }
        $s1 = $h1x + $hr * 1.0 - $stemW; $s2 = $h2x + $hr * 1.0 - $stemW
        $t1 = $sy + $sh * 0.20; $t2 = $t1 - $sh * 0.07
        $g.FillRectangle($white, [single]$s1, [single]$t1, [single]$stemW, [single]($h1y - $t1))
        $g.FillRectangle($white, [single]$s2, [single]$t2, [single]$stemW, [single]($h2y - $t2))
        $beam = New-Object Drawing.Drawing2D.GraphicsPath
        $bh = $sh * 0.11
        $beam.AddPolygon([Drawing.PointF[]]@(
                (New-Object Drawing.PointF ([single]$s1), ([single]$t1)),
                (New-Object Drawing.PointF ([single]($s2 + $stemW)), ([single]$t2)),
                (New-Object Drawing.PointF ([single]($s2 + $stemW)), ([single]($t2 + $bh))),
                (New-Object Drawing.PointF ([single]$s1), ([single]($t1 + $bh)))))
        $g.FillPath($white, $beam)
    }
    $g.Dispose()
    return $bmp
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 256
$pngs = foreach ($sz in $sizes) {
    $img = New-IconImage $sz
    $ms = New-Object IO.MemoryStream
    $img.Save($ms, [Drawing.Imaging.ImageFormat]::Png)
    if ($sz -eq 256) { $img.Save((Join-Path $OutDir 'Now-Playing-on-the-TV.png'), [Drawing.Imaging.ImageFormat]::Png) }
    $img.Dispose()
    , $ms.ToArray()
}
# An .ico with a PNG for every size (Windows Vista and later read these).
$out = New-Object IO.MemoryStream
$bw = New-Object IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $sz = $sizes[$i]; $len = $pngs[$i].Length
    $bw.Write([byte]($sz % 256)); $bw.Write([byte]($sz % 256)); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($pn in $pngs) { $bw.Write($pn) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $OutDir 'Now-Playing-on-the-TV.ico'), $out.ToArray())
Write-Output "Now-Playing-on-the-TV.ico ($($sizes -join ', ') px) and Now-Playing-on-the-TV.png in $OutDir, colour $Colour"
