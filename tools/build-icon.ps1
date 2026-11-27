# Genera assets\icon.ico (16-256 px) y assets\icon.png a partir del mismo
# dibujo que assets\icon.svg (las rutas usan la misma sintaxis en WPF y SVG).
# Uso:  powershell -ExecutionPolicy Bypass -STA -File tools\build-icon.ps1
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase

$root   = Split-Path -Parent $PSScriptRoot
$assets = Join-Path $root 'assets'
if (-not (Test-Path $assets)) { New-Item -ItemType Directory -Path $assets | Out-Null }

$xamlIcon = @'
<Canvas xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Width="256" Height="256">
  <Rectangle Canvas.Left="8" Canvas.Top="8" Width="240" Height="240" RadiusX="56" RadiusY="56">
    <Rectangle.Fill>
      <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
        <GradientStop Color="#7C5CFF" Offset="0"/>
        <GradientStop Color="#2FB5FF" Offset="1"/>
      </LinearGradientBrush>
    </Rectangle.Fill>
  </Rectangle>
  <Rectangle Canvas.Left="8" Canvas.Top="8" Width="240" Height="240" RadiusX="56" RadiusY="56">
    <Rectangle.Fill>
      <LinearGradientBrush StartPoint="0,0" EndPoint="0,1">
        <GradientStop Color="#38FFFFFF" Offset="0"/>
        <GradientStop Color="#00FFFFFF" Offset="0.55"/>
      </LinearGradientBrush>
    </Rectangle.Fill>
  </Rectangle>
  <Canvas>
    <Canvas.Effect><DropShadowEffect BlurRadius="12" ShadowDepth="4" Direction="270" Color="#1B0F5C" Opacity="0.35"/></Canvas.Effect>
    <Path Data="M173,84.4 A70,70 0 1 1 83,84.4" Stroke="#52FFFFFF" StrokeThickness="20" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
    <Path Data="M173,84.4 A70,70 0 1 1 74.4,183" Stroke="White" StrokeThickness="20" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
    <Path Data="M128,50 L128,126" Stroke="White" StrokeThickness="20" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
  </Canvas>
</Canvas>
'@

function Get-Bitmap([int]$size) {
    $canvas = [Windows.Markup.XamlReader]::Parse($xamlIcon)
    $box = New-Object System.Windows.Controls.Viewbox
    $box.Width = $size; $box.Height = $size
    $box.Child = $canvas
    $box.Measure([System.Windows.Size]::new($size, $size))
    $box.Arrange([System.Windows.Rect]::new(0, 0, $size, $size))
    $box.UpdateLayout()
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $size, $size, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($box)
    # Bgra32 = colores sin premultiplicar (lo que esperan los .ico y .png)
    return New-Object System.Windows.Media.Imaging.FormatConvertedBitmap $rtb, ([System.Windows.Media.PixelFormats]::Bgra32), $null, 0
}

function Get-PngBytes([int]$size) {
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create((Get-Bitmap $size)))
    $ms = New-Object System.IO.MemoryStream
    $enc.Save($ms)
    return ,$ms.ToArray()
}

# Imagen clasica de icono (BITMAPINFOHEADER + BGRA de abajo hacia arriba + mascara AND).
# Se usa en tamanos < 256 porque System.Drawing.Icon (bandeja del sistema) no lee PNG ahi.
function Get-DibBytes([int]$size) {
    $bmp = Get-Bitmap $size
    $stride = $size * 4
    $px = New-Object byte[] ($stride * $size)
    $bmp.CopyPixels($px, $stride, 0)
    $maskStride = [int]([math]::Ceiling($size / 32.0) * 4)
    $ms = New-Object System.IO.MemoryStream
    $w = New-Object System.IO.BinaryWriter $ms
    $w.Write([uint32]40); $w.Write([int32]$size); $w.Write([int32]($size * 2))
    $w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]0)
    $w.Write([uint32]($px.Length + $maskStride * $size))
    $w.Write([int32]0); $w.Write([int32]0); $w.Write([uint32]0); $w.Write([uint32]0)
    for ($y = $size - 1; $y -ge 0; $y--) { $w.Write($px, $y * $stride, $stride) }
    $w.Write((New-Object byte[] ($maskStride * $size)))
    $w.Flush()
    return ,$ms.ToArray()
}

$sizes = 16, 20, 24, 32, 40, 48, 64, 128, 256
$images = foreach ($s in $sizes) { if ($s -ge 256) { ,(Get-PngBytes $s) } else { ,(Get-DibBytes $s) } }
$out = New-Object System.IO.MemoryStream
$bw = New-Object System.IO.BinaryWriter $out
$bw.Write([uint16]0); $bw.Write([uint16]1); $bw.Write([uint16]$sizes.Count)
$offset = 6 + 16 * $sizes.Count
for ($i = 0; $i -lt $sizes.Count; $i++) {
    $s = $sizes[$i]; $len = $images[$i].Length
    $dim = if ($s -ge 256) { 0 } else { $s }
    $bw.Write([byte]$dim); $bw.Write([byte]$dim); $bw.Write([byte]0); $bw.Write([byte]0)
    $bw.Write([uint16]1); $bw.Write([uint16]32); $bw.Write([uint32]$len); $bw.Write([uint32]$offset)
    $offset += $len
}
foreach ($img in $images) { $bw.Write($img) }
$bw.Flush()
[IO.File]::WriteAllBytes((Join-Path $assets 'icon.ico'), $out.ToArray())
[IO.File]::WriteAllBytes((Join-Path $assets 'icon.png'), (Get-PngBytes 256))
"Listo: assets\icon.ico y assets\icon.png"
