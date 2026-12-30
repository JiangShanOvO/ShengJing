Add-Type -AssemblyName System.Drawing
$root = 'D:\录音\android\app\src\main\res'
$styles = @(
  @{ id='sky';     top='#6AD5FF'; bottom='#0E7BF2'; glyph='#FFFFFF'; accent='#FF7A1A'; fg='ic_launcher_foreground'; legacy='ic_launcher' },
  @{ id='ink';     top='#23334A'; bottom='#0A111B'; glyph='#EAF6FF'; accent='#4FD8FF'; fg='ic_launcher_fg_ink'; legacy='ic_launcher_ink' },
  @{ id='amber';   top='#FFB65C'; bottom='#F06712'; glyph='#FFF9F1'; accent='#2A3547'; fg='ic_launcher_fg_amber'; legacy='ic_launcher_amber' },
  @{ id='celadon'; top='#66D6CB'; bottom='#128C8B'; glyph='#FFFFFF'; accent='#FF7A1A'; fg='ic_launcher_fg_celadon'; legacy='ic_launcher_celadon' }
)
$dens = @{ 'mdpi'=1.0; 'hdpi'=1.5; 'xhdpi'=2.0; 'xxhdpi'=3.0; 'xxxhdpi'=4.0 }

function HexBrush([string]$hex) {
  $c = [System.Drawing.ColorTranslator]::FromHtml($hex)
  return New-Object System.Drawing.SolidBrush $c
}

function Draw-Glyph($g, [double]$cx, [double]$cy, [double]$R, [string]$glyphHex, [string]$accentHex) {
  $s = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
  $g.SmoothingMode = $s
  $ringPen = New-Object System.Drawing.Pen ([System.Drawing.ColorTranslator]::FromHtml($glyphHex)), ($R * 0.075)
  $ringPen.Color = [System.Drawing.Color]::FromArgb(72, $ringPen.Color)
  $g.DrawEllipse($ringPen, [float]($cx-$R), [float]($cy-$R), [float]($R*2), [float]($R*2))
  $barPen = New-Object System.Drawing.Pen ([System.Drawing.ColorTranslator]::FromHtml($glyphHex)), ([float]($R * 0.155))
  $barPen.StartCap = [System.Drawing.Drawing2D.LineCap]::Round
  $barPen.EndCap = [System.Drawing.Drawing2D.LineCap]::Round
  $hs = @(0.22, 0.42, 0.60, 0.40, 0.20)
  for ($i=0; $i -lt 5; $i++) {
    $x = $cx + (-0.42 + $i * 0.21) * $R
    $half = $hs[$i] * $R
    $g.DrawLine($barPen, [float]$x, [float]($cy-$half), [float]$x, [float]($cy+$half))
  }
  $dot = HexBrush $accentHex
  $dr = $R * 0.14
  $g.FillEllipse($dot, [float]($cx + 0.56*$R - $dr), [float]($cy - 0.58*$R - $dr), [float]($dr*2), [float]($dr*2))
  $ringPen.Dispose(); $barPen.Dispose(); $dot.Dispose()
}

foreach ($st in $styles) {
  foreach ($d in $dens.GetEnumerator()) {
    $scale = $d.Value
    $dir = Join-Path $root ("mipmap-" + $d.Key)
    if (!(Test-Path $dir)) { New-Item -ItemType Directory -Path $dir | Out-Null }
    # legacy launcher icon (full-bleed rounded square)
    $sz = [int](48 * $scale)
    $bmp = New-Object System.Drawing.Bitmap $sz, $sz
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $g.Clear([System.Drawing.Color]::Transparent)
    $rect = New-Object System.Drawing.Rectangle 0, 0, $sz, $sz
    $brush = New-Object System.Drawing.Drawing2D.LinearGradientBrush $rect, ([System.Drawing.ColorTranslator]::FromHtml($st.top)), ([System.Drawing.ColorTranslator]::FromHtml($st.bottom)), 45.0
    $path = New-Object System.Drawing.Drawing2D.GraphicsPath
    $r = [float]($sz * 0.22); $w=$sz-1; $d2=$r*2
    $path.AddArc(0,0,$d2,$d2,180,90); $path.AddArc($w-$d2,0,$d2,$d2,270,90); $path.AddArc($w-$d2,$w-$d2,$d2,$d2,0,90); $path.AddArc(0,$w-$d2,$d2,$d2,90,90); $path.CloseFigure()
    $g.FillPath($brush, $path)
    Draw-Glyph $g ($sz/2.0) ($sz/2.0) ($sz*0.36) $st.glyph $st.accent
    $out = Join-Path $dir ($st.legacy + '.png')
    $bmp.Save($out, [System.Drawing.Imaging.ImageFormat]::Png)
    $g.Dispose(); $bmp.Dispose(); $brush.Dispose(); $path.Dispose()

    # adaptive foreground (transparent, 108dp canvas, glyph inside safe zone; legacy glyph ~54% of canvas)
    $fsz = [int](108 * $scale)
    $fbmp = New-Object System.Drawing.Bitmap $fsz, $fsz
    $fg = [System.Drawing.Graphics]::FromImage($fbmp)
    $fg.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
    $fg.Clear([System.Drawing.Color]::Transparent)
    Draw-Glyph $fg ($fsz/2.0) ($fsz/2.0) ($fsz*0.37) $st.glyph $st.accent
    $fout = Join-Path $dir ($st.fg + '.png')
    $fbmp.Save($fout, [System.Drawing.Imaging.ImageFormat]::Png)
    $fg.Dispose(); $fbmp.Dispose()
  }
  # adaptive background drawable
  $bgName = if ($st.id -eq 'sky') { 'ic_launcher_background' } else { 'ic_launcher_background_' + $st.id }
  $xml = @"
<?xml version="1.0" encoding="utf-8"?>
<shape xmlns:android="http://schemas.android.com/apk/res/android" android:shape="rectangle">
    <gradient
        android:angle="315"
        android:startColor="$($st.top)"
        android:endColor="$($st.bottom)"
        android:type="linear" />
</shape>
"@
  Set-Content -Path (Join-Path $root ("drawable\" + $bgName + ".xml")) -Value $xml -Encoding UTF8
  # adaptive icon xml
  $adaptiveName = if ($st.id -eq 'sky') { 'ic_launcher' } else { 'ic_launcher_' + $st.id }
  $adaptive = @"
<?xml version="1.0" encoding="utf-8"?>
<adaptive-icon xmlns:android="http://schemas.android.com/apk/res/android">
    <background android:drawable="@drawable/$bgName" />
    <foreground android:drawable="@mipmap/$($st.fg)" />
</adaptive-icon>
"@
  Set-Content -Path (Join-Path $root ("mipmap-anydpi-v26\" + $adaptiveName + ".xml")) -Value $adaptive -Encoding UTF8
}
Write-Output 'icons generated'
Get-ChildItem $root -Recurse -Filter 'ic_launcher*.png' | Measure-Object | Select-Object -ExpandProperty Count