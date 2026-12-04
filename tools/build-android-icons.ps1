# Genera las imagenes de 1024 px que usa @capacitor/assets para el icono de Android:
#   movil/assets/icon-only.png        icono completo (Android antiguo)
#   movil/assets/icon-background.png  fondo con degradado (icono adaptable)
#   movil/assets/icon-foreground.png  simbolo blanco dentro de la zona segura (icono adaptable)
# Uso:  powershell -ExecutionPolicy Bypass -STA -File tools\build-android-icons.ps1
#       luego, en movil:  npx capacitor-assets generate --android
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase
$out = Join-Path (Split-Path -Parent $PSScriptRoot) 'movil\assets'
if (-not (Test-Path $out)) { New-Item -ItemType Directory -Path $out | Out-Null }

$fondo = @'
<Rectangle xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Width="256" Height="256">
  <Rectangle.Fill>
    <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
      <GradientStop Color="#7C5CFF" Offset="0"/>
      <GradientStop Color="#2FB5FF" Offset="1"/>
    </LinearGradientBrush>
  </Rectangle.Fill>
</Rectangle>
'@
# Mismo simbolo que assets/icon.svg, centrado y reducido a la zona segura del icono adaptable (~60 %)
$simbolo = @'
<Canvas xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" Width="256" Height="256">
  <Canvas>
    <Canvas.RenderTransform><TransformGroup><TranslateTransform X="-128" Y="-129"/><ScaleTransform ScaleX="0.62" ScaleY="0.62"/><TranslateTransform X="128" Y="128"/></TransformGroup></Canvas.RenderTransform>
    <Canvas.Effect><DropShadowEffect BlurRadius="12" ShadowDepth="4" Direction="270" Color="#1B0F5C" Opacity="0.35"/></Canvas.Effect>
    <Path Data="M173,84.4 A70,70 0 1 1 83,84.4" Stroke="#52FFFFFF" StrokeThickness="20" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
    <Path Data="M173,84.4 A70,70 0 1 1 74.4,183" Stroke="White" StrokeThickness="20" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
    <Path Data="M128,50 L128,126" Stroke="White" StrokeThickness="20" StrokeStartLineCap="Round" StrokeEndLineCap="Round"/>
  </Canvas>
</Canvas>
'@

function Save-Png([string[]]$layers, [string]$file, [int]$size = 1024) {
    $grid = New-Object System.Windows.Controls.Grid
    $grid.Width = 256; $grid.Height = 256
    foreach ($l in $layers) { [void]$grid.Children.Add([Windows.Markup.XamlReader]::Parse($l)) }
    $box = New-Object System.Windows.Controls.Viewbox
    $box.Width = $size; $box.Height = $size; $box.Child = $grid
    $box.Measure([System.Windows.Size]::new($size, $size)); $box.Arrange([System.Windows.Rect]::new(0, 0, $size, $size)); $box.UpdateLayout()
    $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap $size, $size, 96, 96, ([System.Windows.Media.PixelFormats]::Pbgra32)
    $rtb.Render($box)
    $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
    $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
    $fs = [IO.File]::Create((Join-Path $out $file)); $enc.Save($fs); $fs.Close()
}

Save-Png @($fondo) 'icon-background.png'
Save-Png @($simbolo) 'icon-foreground.png'
Save-Png @($fondo, $simbolo) 'icon-only.png'
"Listo: movil\assets\icon-only.png, icon-background.png, icon-foreground.png"
