# =====================================================================
#  Apagado Pro - Programador de apagado / reinicio con interfaz moderna
#  Usa shutdown.exe de Windows (el apagado sigue programado aunque
#  cierres la ventana). Estado guardado en %LOCALAPPDATA%\ApagadoPro
# =====================================================================
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName PresentationFramework, PresentationCore, WindowsBase, System.Windows.Forms, System.Drawing

# ---------- Una sola instancia ----------
# Si ya hay una abierta, se le pide que se muestre al frente y esta segunda copia se cierra sola.
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class ApxFg {
  [DllImport("user32.dll")] public static extern bool AllowSetForegroundWindow(int pid);
  [DllImport("user32.dll")] public static extern bool SetForegroundWindow(IntPtr h);
  [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr h, int cmd);
}
'@
$script:Mutex = New-Object System.Threading.Mutex($false, 'Local\ApagadoPro_SingleInstance')
$script:ShowEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, 'Local\ApagadoPro_Show')
$owned = $false
try { $owned = $script:Mutex.WaitOne(0) } catch [System.Threading.AbandonedMutexException] { $owned = $true }  # la anterior se cerro mal
if (-not $owned) {
    [void][ApxFg]::AllowSetForegroundWindow(-1)   # deja que la ventana abierta pase al frente
    [void]$script:ShowEvent.Set()
    exit
}

# ---------- Icono de encendido (shell32) ----------
Add-Type -TypeDefinition @'
using System; using System.Runtime.InteropServices;
public static class ApxIcon {
  [DllImport("shell32.dll", CharSet=CharSet.Unicode)]
  public static extern int ExtractIconEx(string file, int index, IntPtr[] large, IntPtr[] small, int n);
}
public static class ApxWin {
  public delegate bool EnumProc(IntPtr h, IntPtr l);
  [DllImport("user32.dll")] static extern bool EnumWindows(EnumProc cb, IntPtr l);
  [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr h);
  [DllImport("user32.dll")] static extern int GetWindowTextLength(IntPtr h);
  [DllImport("user32.dll")] static extern IntPtr GetWindow(IntPtr h, uint cmd);
  [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, out uint pid);
  [DllImport("user32.dll")] public static extern bool PostMessage(IntPtr h, uint msg, IntPtr w, IntPtr l);
  // Ventanas principales visibles con titulo: { handle, pid }
  public static System.Collections.Generic.List<long[]> TopWindows() {
    var list = new System.Collections.Generic.List<long[]>();
    EnumWindows(delegate(IntPtr h, IntPtr l) {
      if (IsWindowVisible(h) && GetWindowTextLength(h) > 0 && GetWindow(h, 4) == IntPtr.Zero) {
        uint pid; GetWindowThreadProcessId(h, out pid);
        list.Add(new long[] { h.ToInt64(), pid });
      }
      return true;
    }, IntPtr.Zero);
    return list;
  }
}
'@
$script:AppIcon = $null
try {
    $large = New-Object IntPtr[] 1
    $small = New-Object IntPtr[] 1
    [void][ApxIcon]::ExtractIconEx("$env:windir\System32\shell32.dll", 27, $large, $small, 1)
    if ($large[0] -ne [IntPtr]::Zero) { $script:AppIcon = [System.Drawing.Icon]::FromHandle($large[0]) }
} catch {}
if (-not $script:AppIcon) { $script:AppIcon = [System.Drawing.SystemIcons]::Application }
# Icono propio (assets\icon.ico); el de shell32 queda solo como respaldo
$script:IcoPath = Join-Path $PSScriptRoot 'assets\icon.ico'
$script:PngPath = Join-Path $PSScriptRoot 'assets\icon.png'
if (Test-Path $script:IcoPath) {
    try { $script:AppIcon = New-Object System.Drawing.Icon $script:IcoPath, ([System.Windows.Forms.SystemInformation]::SmallIconSize) } catch {}
}

# ---------- Estado persistente ----------
$StateDir  = Join-Path $env:LOCALAPPDATA 'ApagadoPro'
$StateFile = Join-Path $StateDir 'estado.json'
try { $script:BootTime = (Get-CimInstance Win32_OperatingSystem).LastBootUpTime } catch { $script:BootTime = [datetime]::MinValue }

function Save-State($target, $start, $action) {
    if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
    @{ TargetTicks = $target.Ticks; StartTicks = $start.Ticks; Action = $action } |
        ConvertTo-Json | Set-Content -Path $StateFile -Encoding UTF8
}
function Remove-State { if (Test-Path $StateFile) { Remove-Item $StateFile -Force -ErrorAction SilentlyContinue } }
function Read-State {
    if (-not (Test-Path $StateFile)) { return $null }
    try {
        $s = Get-Content $StateFile -Raw | ConvertFrom-Json
        $target = [datetime]::new([long]$s.TargetTicks)
        $start  = [datetime]::new([long]$s.StartTicks)
    } catch { Remove-State; return $null }
    # Ya paso la hora, o la PC se reinicio despues de programarlo -> ya no hay nada pendiente
    if ($target -le (Get-Date) -or $script:BootTime -gt $start) { Remove-State; return $null }
    [pscustomobject]@{ Target = $target; Start = $start; Action = $s.Action }
}

# ---------- Ajustes ----------
$CfgFile = Join-Path $StateDir 'ajustes.json'
$PrepSeconds = 40   # segundos antes del apagado en que se cierra todo en orden
function Read-Config {
    $c = [ordered]@{ Warn = $true; Sound = $true; Docker = $true; CloseApps = $true }
    if (Test-Path $CfgFile) {
        try {
            $j = Get-Content $CfgFile -Raw | ConvertFrom-Json
            foreach ($k in @($c.Keys)) { if ($null -ne $j.$k) { $c[$k] = [bool]$j.$k } }
        } catch {}
    }
    return [pscustomobject]$c
}
function Save-Config {
    if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
    $script:Cfg | ConvertTo-Json | Set-Content -Path $CfgFile -Encoding UTF8
}
$script:Cfg = Read-Config

function Invoke-ShutdownExe([string]$arguments) {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = "$env:windir\System32\shutdown.exe"
    $psi.Arguments = $arguments
    $psi.CreateNoWindow = $true
    $psi.UseShellExecute = $false
    $p = [System.Diagnostics.Process]::Start($psi)
    $p.WaitForExit()
    return $p.ExitCode
}

# ---------- Interfaz (XAML) ----------
[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Apagado Pro" Width="460" SizeToContent="Height"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        ResizeMode="NoResize" WindowStartupLocation="CenterScreen"
        FontFamily="Segoe UI Variable Display, Segoe UI" UseLayoutRounding="True"
        TextOptions.TextFormattingMode="Display">
  <Window.Resources>
    <SolidColorBrush x:Key="Muted" Color="#8A90A2"/>
    <SolidColorBrush x:Key="Card" Color="#151923"/>
    <SolidColorBrush x:Key="Line" Color="#232938"/>
    <FontFamily x:Key="Icons">Segoe Fluent Icons, Segoe MDL2 Assets</FontFamily>

    <Style x:Key="BtnPrimary" TargetType="Button">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Height" Value="50"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" CornerRadius="13">
              <Border.Background>
                <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                  <GradientStop Color="#7C5CFF" Offset="0"/>
                  <GradientStop Color="#2FB5FF" Offset="1"/>
                </LinearGradientBrush>
              </Border.Background>
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.88"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.72"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.3"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="BtnDanger" TargetType="Button">
      <Setter Property="Foreground" Value="#FF6B85"/>
      <Setter Property="FontSize" Value="15"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Height" Value="50"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" CornerRadius="13" Background="#1C1418" BorderBrush="#4A2430" BorderThickness="1">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#2A1820"/><Setter TargetName="b" Property="BorderBrush" Value="#FF6B85"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.75"/></Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.3"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="BtnChip" TargetType="Button">
      <Setter Property="Foreground" Value="#C9CEDB"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Height" Value="34"/>
      <Setter Property="Margin" Value="3"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" CornerRadius="9" Background="#1B202C" BorderBrush="#262C3C" BorderThickness="1">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="BorderBrush" Value="#7C5CFF"/><Setter TargetName="b" Property="Background" Value="#211F36"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Opacity" Value="0.7"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="BtnTitle" TargetType="Button">
      <Setter Property="Foreground" Value="#8A90A2"/>
      <Setter Property="FontFamily" Value="Segoe Fluent Icons, Segoe MDL2 Assets"/>
      <Setter Property="FontSize" Value="11"/>
      <Setter Property="Width" Value="40"/>
      <Setter Property="Height" Value="32"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" CornerRadius="8" Background="Transparent">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#222837"/><Setter Property="Foreground" Value="White"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="BtnClose" TargetType="Button" BasedOn="{StaticResource BtnTitle}">
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="Button">
            <Border x:Name="b" CornerRadius="8" Background="Transparent">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#E5484D"/><Setter Property="Foreground" Value="White"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="BtnStep" TargetType="RepeatButton">
      <Setter Property="Foreground" Value="#C9CEDB"/>
      <Setter Property="FontFamily" Value="Segoe Fluent Icons, Segoe MDL2 Assets"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="Width" Value="34"/>
      <Setter Property="Height" Value="34"/>
      <Setter Property="Delay" Value="350"/>
      <Setter Property="Interval" Value="70"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RepeatButton">
            <Border x:Name="b" CornerRadius="17" Background="#1F2533">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#2C3347"/><Setter Property="Foreground" Value="White"/></Trigger>
              <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="#7C5CFF"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="Seg" TargetType="RadioButton">
      <Setter Property="Foreground" Value="#8A90A2"/>
      <Setter Property="FontSize" Value="13"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="RadioButton">
            <Border x:Name="b" CornerRadius="9" Background="Transparent" Padding="0,9">
              <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
            </Border>
            <ControlTemplate.Triggers>
              <Trigger Property="IsMouseOver" Value="True"><Setter Property="Foreground" Value="#D5D9E4"/></Trigger>
              <Trigger Property="IsChecked" Value="True"><Setter TargetName="b" Property="Background" Value="#272E40"/><Setter Property="Foreground" Value="White"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="NumBox" TargetType="TextBox">
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="BorderThickness" Value="0"/>
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="CaretBrush" Value="#7C5CFF"/>
      <Setter Property="FontSize" Value="30"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="HorizontalContentAlignment" Value="Center"/>
      <Setter Property="VerticalAlignment" Value="Center"/>
      <Setter Property="SelectionBrush" Value="#7C5CFF"/>
    </Style>

    <Style x:Key="Switch" TargetType="CheckBox">
      <Setter Property="Cursor" Value="Hand"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="CheckBox">
            <Grid Background="Transparent">
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <ContentPresenter VerticalAlignment="Center" Margin="0,0,14,0"/>
              <Border x:Name="track" Grid.Column="1" Width="42" Height="24" CornerRadius="12" Background="#2A3040" VerticalAlignment="Center">
                <Ellipse x:Name="knob" Width="18" Height="18" Fill="#8A90A2" HorizontalAlignment="Left" Margin="3,0,0,0"/>
              </Border>
            </Grid>
            <ControlTemplate.Triggers>
              <Trigger Property="IsChecked" Value="True">
                <Setter TargetName="track" Property="Background" Value="#7C5CFF"/>
                <Setter TargetName="knob" Property="HorizontalAlignment" Value="Right"/>
                <Setter TargetName="knob" Property="Margin" Value="0,0,3,0"/>
                <Setter TargetName="knob" Property="Fill" Value="White"/>
              </Trigger>
              <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.4"/></Trigger>
            </ControlTemplate.Triggers>
          </ControlTemplate>
        </Setter.Value>
      </Setter>
    </Style>

    <Style x:Key="SwTitle" TargetType="TextBlock">
      <Setter Property="Foreground" Value="White"/>
      <Setter Property="FontSize" Value="14"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
    </Style>
    <Style x:Key="SwDesc" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#8A90A2"/>
      <Setter Property="FontSize" Value="12"/>
      <Setter Property="TextWrapping" Value="Wrap"/>
      <Setter Property="Margin" Value="0,3,0,0"/>
    </Style>

    <Style x:Key="Caption" TargetType="TextBlock">
      <Setter Property="Foreground" Value="#8A90A2"/>
      <Setter Property="FontSize" Value="11"/>
      <Setter Property="FontWeight" Value="SemiBold"/>
      <Setter Property="HorizontalAlignment" Value="Center"/>
      <Setter Property="Margin" Value="0,0,0,6"/>
    </Style>
  </Window.Resources>

  <Border Margin="18" CornerRadius="20" Background="#0C0E14" BorderBrush="#20253200" BorderThickness="1">
    <Border.Effect>
      <DropShadowEffect BlurRadius="28" ShadowDepth="0" Opacity="0.55" Color="Black"/>
    </Border.Effect>
    <Border CornerRadius="20" BorderBrush="#1F2433" BorderThickness="1">
      <StackPanel>

        <!-- Barra de titulo -->
        <Grid x:Name="TitleBar" Background="Transparent" Height="52" Margin="18,6,10,0">
          <StackPanel Orientation="Horizontal" VerticalAlignment="Center">
            <Grid Width="28" Height="28">
              <Border x:Name="LogoFallback" CornerRadius="8">
                <Border.Background>
                  <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
                    <GradientStop Color="#7C5CFF" Offset="0"/>
                    <GradientStop Color="#2FB5FF" Offset="1"/>
                  </LinearGradientBrush>
                </Border.Background>
                <TextBlock Text="&#xE7E8;" FontFamily="{StaticResource Icons}" FontSize="14" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
              </Border>
              <Image x:Name="LogoImg" RenderOptions.BitmapScalingMode="HighQuality"/>
            </Grid>
            <TextBlock Text="Apagado Pro" Foreground="White" FontSize="15" FontWeight="SemiBold" Margin="11,0,0,0" VerticalAlignment="Center"/>
          </StackPanel>
          <StackPanel Orientation="Horizontal" HorizontalAlignment="Right" VerticalAlignment="Center">
            <Button x:Name="BtnAjustes" Style="{StaticResource BtnTitle}" Content="&#xE713;" FontSize="13" ToolTip="Ajustes"/>
            <Button x:Name="BtnMin" Style="{StaticResource BtnTitle}" Content="&#xE921;" ToolTip="Minimizar a la bandeja"/>
            <Button x:Name="BtnClose" Style="{StaticResource BtnClose}" Content="&#xE8BB;" ToolTip="Cerrar (el apagado sigue programado)"/>
          </StackPanel>
        </Grid>

        <!-- Anillo de cuenta regresiva -->
        <Grid x:Name="RingBox" Width="250" Height="250" Margin="0,8,0,4">
          <Ellipse Stroke="#181C27" StrokeThickness="14"/>
          <Ellipse Margin="22" Fill="#10131B"/>
          <Path x:Name="Arc" StrokeThickness="14" StrokeStartLineCap="Round" StrokeEndLineCap="Round">
            <Path.Stroke>
              <LinearGradientBrush x:Name="ArcBrush" MappingMode="Absolute" StartPoint="0,0" EndPoint="250,250">
                <GradientStop x:Name="ArcStop1" Color="#7C5CFF" Offset="0"/>
                <GradientStop x:Name="ArcStop2" Color="#2FB5FF" Offset="1"/>
              </LinearGradientBrush>
            </Path.Stroke>
            <Path.Effect>
              <DropShadowEffect x:Name="ArcGlow" BlurRadius="18" ShadowDepth="0" Opacity="0.6" Color="#6C63FF"/>
            </Path.Effect>
          </Path>
          <StackPanel VerticalAlignment="Center" HorizontalAlignment="Center">
            <StackPanel Orientation="Horizontal" HorizontalAlignment="Center">
              <Ellipse x:Name="StatusDot" Width="7" Height="7" Fill="#4B5164" VerticalAlignment="Center" Margin="0,0,7,0"/>
              <TextBlock x:Name="LblStatus" Text="SIN PROGRAMAR" Foreground="#8A90A2" FontSize="11" FontWeight="Bold"/>
            </StackPanel>
            <TextBlock x:Name="LblTime" Text="00:30:00" Foreground="White" FontSize="44" FontWeight="SemiBold"
                       HorizontalAlignment="Center" Margin="0,4,0,2"/>
            <TextBlock x:Name="LblSub" Text="Elige un tiempo abajo" Foreground="#8A90A2" FontSize="13" HorizontalAlignment="Center"/>
          </StackPanel>
        </Grid>

        <!-- Tarjeta de configuracion -->
        <!-- Tarjeta de ajustes (se muestra con el engranaje) -->
        <Border x:Name="CardAjustes" Visibility="Collapsed" Margin="20,14,20,0" Padding="16" CornerRadius="16" Background="{StaticResource Card}" BorderBrush="{StaticResource Line}" BorderThickness="1">
          <StackPanel>
            <TextBlock Text="AVISOS" Style="{StaticResource Caption}" HorizontalAlignment="Left" Margin="0,0,0,10"/>
            <CheckBox x:Name="SwWarn" Style="{StaticResource Switch}">
              <StackPanel>
                <TextBlock Text="Avisarme antes de apagar" Style="{StaticResource SwTitle}"/>
                <TextBlock Text="Una ventana encima de todo a los 5 min y a 1 min, con Posponer y Cancelar." Style="{StaticResource SwDesc}"/>
              </StackPanel>
            </CheckBox>
            <CheckBox x:Name="SwSound" Style="{StaticResource Switch}" Margin="0,14,0,0">
              <StackPanel>
                <TextBlock Text="Sonido en el aviso" Style="{StaticResource SwTitle}"/>
              </StackPanel>
            </CheckBox>

            <Border Height="1" Background="{StaticResource Line}" Margin="0,16"/>

            <TextBlock Text="ANTES DE APAGAR (40 SEGUNDOS ANTES)" Style="{StaticResource Caption}" HorizontalAlignment="Left" Margin="0,0,0,10"/>
            <CheckBox x:Name="SwDocker" Style="{StaticResource Switch}">
              <StackPanel>
                <TextBlock Text="Detener los contenedores de Docker" Style="{StaticResource SwTitle}"/>
                <TextBlock Text="Los apaga en orden para que sus bases de datos no se dañen." Style="{StaticResource SwDesc}"/>
              </StackPanel>
            </CheckBox>
            <CheckBox x:Name="SwClose" Style="{StaticResource Switch}" Margin="0,14,0,0">
              <StackPanel>
                <TextBlock Text="Cerrar los programas con calma" Style="{StaticResource SwTitle}"/>
                <TextBlock Text="Como pulsar la X en cada ventana: VS Code, navegadores y Slack guardan su estado. Si algo tiene cambios sin guardar te preguntará; si no estás, Windows lo cierra igual." Style="{StaticResource SwDesc}"/>
              </StackPanel>
            </CheckBox>
            <Border Margin="0,14,0,0" Padding="12,10" CornerRadius="10" Background="#10141D">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/></Grid.ColumnDefinitions>
                <TextBlock Text="&#xE946;" FontFamily="{StaticResource Icons}" Foreground="#7C8BFF" FontSize="14" VerticalAlignment="Top" Margin="0,1,10,0"/>
                <TextBlock Grid.Column="1" Text="Los servicios de Windows (como MySQL) ya se detienen en orden solos al apagar." Foreground="#C9CEDB" FontSize="12" TextWrapping="Wrap"/>
              </Grid>
            </Border>
            <Button x:Name="BtnListo" Style="{StaticResource BtnChip}" Content="Listo" Height="40" Margin="0,14,0,0"/>
          </StackPanel>
        </Border>

        <Border x:Name="CardConfig" Margin="20,14,20,0" Padding="16" CornerRadius="16" Background="{StaticResource Card}" BorderBrush="{StaticResource Line}" BorderThickness="1">
          <StackPanel>
            <TextBlock Text="ACCIÓN" Style="{StaticResource Caption}" HorizontalAlignment="Left"/>
            <Border Background="#0E1118" CornerRadius="12" Padding="4">
              <UniformGrid Columns="2">
                <RadioButton x:Name="RbApagar" GroupName="act" Style="{StaticResource Seg}" IsChecked="True">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE7E8;" FontFamily="{StaticResource Icons}" Margin="0,1,8,0" VerticalAlignment="Center"/><TextBlock Text="Apagar"/></StackPanel>
                </RadioButton>
                <RadioButton x:Name="RbReiniciar" GroupName="act" Style="{StaticResource Seg}">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE72C;" FontFamily="{StaticResource Icons}" Margin="0,1,8,0" VerticalAlignment="Center"/><TextBlock Text="Reiniciar"/></StackPanel>
                </RadioButton>
              </UniformGrid>
            </Border>

            <TextBlock Text="CUÁNDO" Style="{StaticResource Caption}" HorizontalAlignment="Left" Margin="0,16,0,6"/>
            <Border Background="#0E1118" CornerRadius="12" Padding="4">
              <UniformGrid Columns="2">
                <RadioButton x:Name="RbDentro" GroupName="mode" Style="{StaticResource Seg}" Content="Dentro de..." IsChecked="True"/>
                <RadioButton x:Name="RbHora" GroupName="mode" Style="{StaticResource Seg}" Content="A una hora exacta"/>
              </UniformGrid>
            </Border>

            <!-- Modo: dentro de X tiempo -->
            <StackPanel x:Name="PanelDur" Margin="0,16,0,0">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="14"/><ColumnDefinition/></Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                  <TextBlock Text="HORAS" Style="{StaticResource Caption}"/>
                  <Border Background="#0E1118" CornerRadius="12" Padding="6">
                    <Grid>
                      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <RepeatButton x:Name="HMinus" Grid.Column="0" Style="{StaticResource BtnStep}" Content="&#xE738;"/>
                      <TextBox x:Name="TbHoras" Grid.Column="1" Style="{StaticResource NumBox}" Text="0" MaxLength="3"/>
                      <RepeatButton x:Name="HPlus" Grid.Column="2" Style="{StaticResource BtnStep}" Content="&#xE710;"/>
                    </Grid>
                  </Border>
                </StackPanel>
                <StackPanel Grid.Column="2">
                  <TextBlock Text="MINUTOS" Style="{StaticResource Caption}"/>
                  <Border Background="#0E1118" CornerRadius="12" Padding="6">
                    <Grid>
                      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <RepeatButton x:Name="MMinus" Grid.Column="0" Style="{StaticResource BtnStep}" Content="&#xE738;"/>
                      <TextBox x:Name="TbMinutos" Grid.Column="1" Style="{StaticResource NumBox}" Text="30" MaxLength="2"/>
                      <RepeatButton x:Name="MPlus" Grid.Column="2" Style="{StaticResource BtnStep}" Content="&#xE710;"/>
                    </Grid>
                  </Border>
                </StackPanel>
              </Grid>
              <UniformGrid x:Name="Chips" Columns="6" Margin="-3,10,-3,0">
                <Button Style="{StaticResource BtnChip}" Tag="15"  Content="15m"/>
                <Button Style="{StaticResource BtnChip}" Tag="30"  Content="30m"/>
                <Button Style="{StaticResource BtnChip}" Tag="60"  Content="1h"/>
                <Button Style="{StaticResource BtnChip}" Tag="90"  Content="1h 30"/>
                <Button Style="{StaticResource BtnChip}" Tag="120" Content="2h"/>
                <Button Style="{StaticResource BtnChip}" Tag="180" Content="3h"/>
              </UniformGrid>
            </StackPanel>

            <!-- Modo: a una hora exacta -->
            <StackPanel x:Name="PanelHora" Margin="0,16,0,0" Visibility="Collapsed">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="14"/><ColumnDefinition/></Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                  <TextBlock Text="HORA (0-23)" Style="{StaticResource Caption}"/>
                  <Border Background="#0E1118" CornerRadius="12" Padding="6">
                    <Grid>
                      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <RepeatButton x:Name="CHMinus" Grid.Column="0" Style="{StaticResource BtnStep}" Content="&#xE738;"/>
                      <TextBox x:Name="TbClockH" Grid.Column="1" Style="{StaticResource NumBox}" Text="23" MaxLength="2"/>
                      <RepeatButton x:Name="CHPlus" Grid.Column="2" Style="{StaticResource BtnStep}" Content="&#xE710;"/>
                    </Grid>
                  </Border>
                </StackPanel>
                <StackPanel Grid.Column="2">
                  <TextBlock Text="MINUTO" Style="{StaticResource Caption}"/>
                  <Border Background="#0E1118" CornerRadius="12" Padding="6">
                    <Grid>
                      <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
                      <RepeatButton x:Name="CMMinus" Grid.Column="0" Style="{StaticResource BtnStep}" Content="&#xE738;"/>
                      <TextBox x:Name="TbClockM" Grid.Column="1" Style="{StaticResource NumBox}" Text="00" MaxLength="2"/>
                      <RepeatButton x:Name="CMPlus" Grid.Column="2" Style="{StaticResource BtnStep}" Content="&#xE710;"/>
                    </Grid>
                  </Border>
                </StackPanel>
              </Grid>
            </StackPanel>

            <Border Margin="0,14,0,0" Padding="12,10" CornerRadius="10" Background="#10141D">
              <StackPanel Orientation="Horizontal">
                <TextBlock Text="&#xE823;" FontFamily="{StaticResource Icons}" Foreground="#7C8BFF" FontSize="14" VerticalAlignment="Center" Margin="0,0,10,0"/>
                <TextBlock x:Name="LblPreview" Text="" Foreground="#C9CEDB" FontSize="13" VerticalAlignment="Center" TextWrapping="Wrap"/>
              </StackPanel>
            </Border>
          </StackPanel>
        </Border>

        <!-- Botones -->
        <Grid Margin="20,16,20,0">
          <Grid.ColumnDefinitions><ColumnDefinition Width="3*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="2*"/></Grid.ColumnDefinitions>
          <Button x:Name="BtnProgramar" Grid.Column="0" Style="{StaticResource BtnPrimary}">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE916;" FontFamily="{StaticResource Icons}" Margin="0,1,9,0" VerticalAlignment="Center"/>
              <TextBlock x:Name="LblProgramar" Text="Programar"/>
            </StackPanel>
          </Button>
          <Button x:Name="BtnCancelar" Grid.Column="2" Style="{StaticResource BtnDanger}" IsEnabled="False">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE711;" FontFamily="{StaticResource Icons}" Margin="0,1,8,0" VerticalAlignment="Center"/>
              <TextBlock Text="Cancelar"/>
            </StackPanel>
          </Button>
        </Grid>

        <!-- Pie / mensajes -->
        <TextBlock x:Name="LblToast" Text="Puedes cerrar esta ventana: el apagado sigue programado."
                   Foreground="#5E6578" FontSize="12" HorizontalAlignment="Center" Margin="20,14,20,18" TextWrapping="Wrap" TextAlignment="Center"/>
      </StackPanel>
    </Border>
  </Border>
</Window>
'@

# ---------- Ventana de aviso (aparece encima de todo) ----------
[xml]$xamlWarn = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Apagado Pro - Aviso" Width="420" SizeToContent="Height"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent"
        Topmost="True" ShowInTaskbar="False" ShowActivated="False" ResizeMode="NoResize"
        FontFamily="Segoe UI Variable Display, Segoe UI" UseLayoutRounding="True">
  <Border Margin="16" CornerRadius="18" Background="#0F121A" BorderBrush="#3A2A35" BorderThickness="1">
    <Border.Effect><DropShadowEffect BlurRadius="26" ShadowDepth="0" Opacity="0.6" Color="Black"/></Border.Effect>
    <StackPanel Margin="18,16,14,16">
      <Grid>
        <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
        <Border Width="46" Height="46" CornerRadius="23" VerticalAlignment="Center">
          <Border.Background>
            <LinearGradientBrush StartPoint="0,0" EndPoint="1,1">
              <GradientStop Color="#FF8A3D" Offset="0"/>
              <GradientStop Color="#FF4D6D" Offset="1"/>
            </LinearGradientBrush>
          </Border.Background>
          <TextBlock Text="&#xE7E8;" FontFamily="Segoe Fluent Icons, Segoe MDL2 Assets" FontSize="20" Foreground="White" HorizontalAlignment="Center" VerticalAlignment="Center"/>
        </Border>
        <StackPanel Grid.Column="1" Margin="14,0,0,0" VerticalAlignment="Center">
          <TextBlock x:Name="WarnTitle" Text="Tu PC se apagará en" Foreground="#FF9A7A" FontSize="12" FontWeight="Bold"/>
          <TextBlock x:Name="WarnTime" Text="05:00" Foreground="White" FontSize="32" FontWeight="SemiBold" Margin="0,-2,0,0"/>
        </StackPanel>
        <Button x:Name="BtnWarnHide" Grid.Column="2" Style="{DynamicResource BtnTitle}" Content="&#xE8BB;" VerticalAlignment="Top" ToolTip="Ocultar aviso"/>
      </Grid>
      <TextBlock x:Name="WarnSub" Text="" Foreground="#8A90A2" FontSize="12" TextWrapping="Wrap" Margin="0,10,4,0"/>
      <UniformGrid Columns="3" Margin="-3,10,1,0">
        <Button x:Name="BtnP15" Style="{DynamicResource BtnChip}" Content="+15 min" Height="38"/>
        <Button x:Name="BtnP30" Style="{DynamicResource BtnChip}" Content="+30 min" Height="38"/>
        <Button x:Name="BtnWarnCancel" Style="{DynamicResource BtnDanger}" Content="Cancelar" Height="38" FontSize="13" Margin="3"/>
      </UniformGrid>
    </StackPanel>
  </Border>
</Window>
'@

function Import-Xaml([xml]$doc) {
    $win = [Windows.Markup.XamlReader]::Load((New-Object System.Xml.XmlNodeReader $doc))
    $doc.SelectNodes("//*[@*[local-name()='Name']]") | ForEach-Object {
        $n = $_.Attributes | Where-Object { $_.LocalName -eq 'Name' } | Select-Object -First 1
        if ($n) { Set-Variable -Name $n.Value -Value $win.FindName($n.Value) -Scope Script }
    }
    return $win
}
$window = Import-Xaml $xaml
$script:WarnWin = Import-Xaml $xamlWarn
$script:WarnWin.Resources.MergedDictionaries.Add($window.Resources)
try {
    if (Test-Path $script:IcoPath) {
        $window.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([Uri]$script:IcoPath)
    } else {
        $window.Icon = [System.Windows.Interop.Imaging]::CreateBitmapSourceFromHIcon(
            $script:AppIcon.Handle, [System.Windows.Int32Rect]::Empty,
            [System.Windows.Media.Imaging.BitmapSizeOptions]::FromEmptyOptions())
    }
} catch {}
if (Test-Path $script:PngPath) {
    try {
        $LogoImg.Source = New-Object System.Windows.Media.Imaging.BitmapImage ([Uri]$script:PngPath)
        $LogoFallback.Visibility = 'Collapsed'
    } catch {}
}

# ---------- Utilidades ----------
$script:Culture = [System.Globalization.CultureInfo]::GetCultureInfo('es-ES')
function New-Color([string]$hex) { [System.Windows.Media.ColorConverter]::ConvertFromString($hex) }
function New-Brush([string]$hex) { New-Object System.Windows.Media.SolidColorBrush (New-Color $hex) }

function Get-Int($tb, $default = 0) {
    $v = 0
    if ([int]::TryParse($tb.Text, [ref]$v)) { return $v } else { return $default }
}

function Format-Span([TimeSpan]$ts) {
    if ($ts.TotalSeconds -lt 0) { $ts = [TimeSpan]::Zero }
    $h = [math]::Floor($ts.TotalHours)
    if ($h -ge 24) {
        $d = [math]::Floor($ts.TotalDays)
        return ('{0}d {1:00}:{2:00}:{3:00}' -f $d, $ts.Hours, $ts.Minutes, $ts.Seconds)
    }
    return ('{0:00}:{1:00}:{2:00}' -f $h, $ts.Minutes, $ts.Seconds)
}

function Format-Human([TimeSpan]$ts) {
    $parts = @()
    $h = [math]::Floor($ts.TotalHours)
    if ($h -gt 0) { $parts += "$h h" }
    if ($ts.Minutes -gt 0 -or $h -eq 0) { $parts += "$($ts.Minutes) min" }
    return ($parts -join ' ')
}

function Format-When([datetime]$t) {
    $today = (Get-Date).Date
    $hora = $t.ToString('HH:mm')
    if ($t.Date -eq $today) { return "hoy a las $hora" }
    if ($t.Date -eq $today.AddDays(1)) { return "mañana a las $hora" }
    return ($t.ToString("dddd d 'de' MMMM", $script:Culture) + " a las $hora")
}

function Get-ActionName { if ($RbReiniciar.IsChecked) { 'Reiniciar' } else { 'Apagar' } }

function Get-PlannedTarget {
    $now = Get-Date
    if ($RbDentro.IsChecked) {
        $mins = (Get-Int $TbHoras) * 60 + (Get-Int $TbMinutos)
        if ($mins -lt 1) { return $null }
        return $now.AddMinutes($mins)
    } else {
        $h = [math]::Min(23, (Get-Int $TbClockH))
        $m = [math]::Min(59, (Get-Int $TbClockM))
        $t = $now.Date.AddHours($h).AddMinutes($m)
        if ($t -le $now.AddSeconds(30)) { $t = $t.AddDays(1) }
        return $t
    }
}

# ---------- Anillo ----------
function Set-Ring([double]$f) {
    if ($f -le 0.001) { $Arc.Data = $null; return }
    if ($f -gt 0.9995) { $f = 0.9995 }
    $cx = 125.0; $cy = 125.0; $r = 118.0
    $a = 2 * [math]::PI * $f
    $fig = New-Object System.Windows.Media.PathFigure
    $fig.StartPoint = [System.Windows.Point]::new($cx, $cy - $r)
    $end = [System.Windows.Point]::new($cx + $r * [math]::Sin($a), $cy - $r * [math]::Cos($a))
    $seg = [System.Windows.Media.ArcSegment]::new($end, [System.Windows.Size]::new($r, $r), 0, ($f -gt 0.5),
            [System.Windows.Media.SweepDirection]::Clockwise, $true)
    $fig.Segments.Add($seg)
    $geo = New-Object System.Windows.Media.PathGeometry
    $geo.Figures.Add($fig)
    $Arc.Data = $geo
}

function Set-RingColors([string]$c1, [string]$c2, [string]$glow) {
    $ArcStop1.Color = New-Color $c1
    $ArcStop2.Color = New-Color $c2
    $ArcGlow.Color  = New-Color $glow
}

# ---------- Mensajes temporales ----------
$script:ToastDefault = 'Puedes cerrar esta ventana: el apagado sigue programado.'
$script:ToastTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:ToastTimer.Interval = [TimeSpan]::FromSeconds(5)
$script:ToastTimer.Add_Tick({
    $LblToast.Text = $script:ToastDefault
    $LblToast.Foreground = New-Brush '#5E6578'
    $script:ToastTimer.Stop()
})
function Show-Toast([string]$msg, [string]$color = '#7CE0B0') {
    $LblToast.Text = $msg
    $LblToast.Foreground = New-Brush $color
    $script:ToastTimer.Stop(); $script:ToastTimer.Start()
}

# ---------- Refresco de pantalla ----------
$script:State = Read-State
$script:UrgentMode = $null

function Update-Preview {
    $t = Get-PlannedTarget
    $verbo = if ($RbReiniciar.IsChecked) { 'Se reiniciará' } else { 'Se apagará' }
    if (-not $t) {
        $LblPreview.Text = 'Elige al menos 1 minuto.'
        $BtnProgramar.IsEnabled = $false
    } else {
        $span = $t - (Get-Date)
        $pre = if ($script:State) { 'Si reprogramas: ' + $verbo.ToLower() } else { $verbo }
        $LblPreview.Text = "$pre $(Format-When $t)  ·  en $(Format-Human ($span.Add([TimeSpan]::FromSeconds(30))))"
        $BtnProgramar.IsEnabled = $true
    }
    if (-not $script:State) { Update-Display }
}

function Update-Display {
    $now = Get-Date
    if ($script:State -and $script:State.Target -le $now) { $script:State = $null; Remove-State }

    if ($script:State) {
        $remaining = $script:State.Target - $now
        $total = ($script:State.Target - $script:State.Start).TotalSeconds
        $frac = if ($total -gt 0) { $remaining.TotalSeconds / $total } else { 0 }
        $isRestart = ($script:State.Action -eq 'Reiniciar')
        $LblStatus.Text = if ($isRestart) { 'SE REINICIARÁ EN' } else { 'SE APAGARÁ EN' }
        $LblTime.Text = Format-Span $remaining
        $LblTime.Foreground = New-Brush '#FFFFFF'
        $whenTxt = Format-When $script:State.Target
        $LblSub.Text = $whenTxt.Substring(0,1).ToUpper() + $whenTxt.Substring(1)

        $urgent = $remaining.TotalSeconds -le 300
        if ($script:UrgentMode -ne $urgent) {
            $script:UrgentMode = $urgent
            if ($urgent) { Set-RingColors '#FF8A3D' '#FF4D6D' '#FF5A5A'; $StatusDot.Fill = New-Brush '#FF6B5A'; $LblStatus.Foreground = New-Brush '#FF9A7A' }
            else         { Set-RingColors '#7C5CFF' '#2FB5FF' '#6C63FF'; $StatusDot.Fill = New-Brush '#3DDC97'; $LblStatus.Foreground = New-Brush '#9CE7C4' }
        }
        Set-Ring $frac
        Invoke-Checkpoints $remaining
        $BtnCancelar.IsEnabled = $true
        $LblProgramar.Text = 'Reprogramar'
        $tipTxt = if ($isRestart) { 'reinicio' } else { 'apagado' }
        $script:Tray.Text = "Apagado Pro - $tipTxt en $(Format-Span $remaining)"
    } else {
        $script:UrgentMode = $null
        Set-RingColors '#7C5CFF' '#2FB5FF' '#6C63FF'
        $StatusDot.Fill = New-Brush '#4B5164'
        $LblStatus.Text = 'SIN PROGRAMAR'
        $LblStatus.Foreground = New-Brush '#8A90A2'
        $t = Get-PlannedTarget
        if ($t) { $LblTime.Text = Format-Span (($t - $now).Add([TimeSpan]::FromSeconds(0.5))) } else { $LblTime.Text = '00:00:00' }
        $LblTime.Foreground = New-Brush '#4E5568'
        $LblSub.Text = 'Elige un tiempo y pulsa Programar'
        Set-Ring 0
        $BtnCancelar.IsEnabled = $false
        $LblProgramar.Text = 'Programar'
        $script:Tray.Text = 'Apagado Pro - sin apagado programado'
    }
}

# ---------- Acciones ----------
function Reset-Checkpoints {
    $script:Warned5 = $false
    $script:Warned1 = $false
    $script:Prepared = $false
    if ($script:WarnWin) { $script:WarnWin.Hide() }
}
Reset-Checkpoints

# Programa en Windows (reemplaza cualquier apagado anterior). Devuelve $true si funciono.
function Set-Schedule([datetime]$target, [datetime]$start, [string]$action) {
    $secs = [int][math]::Ceiling(($target - (Get-Date)).TotalSeconds)
    if ($secs -lt 1) { $secs = 1 }
    if ($secs -gt 315360000) { Show-Toast 'El máximo que permite Windows es 10 años.' '#FF8A8A'; return $false }
    $flag = if ($action -eq 'Reiniciar') { '/r' } else { '/s' }
    $verbo = if ($action -eq 'Reiniciar') { 'se reiniciara' } else { 'se apagara' }

    [void](Invoke-ShutdownExe '/a')   # quita cualquier apagado anterior (1116 = no habia ninguno)
    $comment = "Apagado Pro: tu PC $verbo $(Format-When $target)."
    $code = Invoke-ShutdownExe "$flag /t $secs /c `"$comment`""
    if ($code -ne 0) {
        Show-Toast "Windows rechazó la orden (código $code)." '#FF8A8A'
        return $false
    }
    $script:State = [pscustomobject]@{ Target = $target; Start = $start; Action = $action }
    Save-State $target $start $action
    Reset-Checkpoints
    $script:UrgentMode = $null
    Update-Display
    return $true
}

function Start-Schedule {
    $target = Get-PlannedTarget
    if (-not $target) { return }
    $action = Get-ActionName
    if (Set-Schedule $target (Get-Date) $action) {
        $accion = if ($action -eq 'Reiniciar') { 'Reinicio' } else { 'Apagado' }
        Show-Toast "$accion programado para $(Format-When $target)."
    }
}

function Move-Schedule([int]$mins) {
    if (-not $script:State) { return }
    $new = $script:State.Target.AddMinutes($mins)
    if ($new -lt (Get-Date).AddMinutes(1)) { $new = (Get-Date).AddMinutes($mins) }
    if (Set-Schedule $new $script:State.Start $script:State.Action) {
        Show-Toast "Pospuesto $mins min: ahora será $(Format-When $new)."
        if ($script:TrayHidden) {
            $script:Tray.ShowBalloonTip(3000, 'Apagado Pro', "Pospuesto $mins min. Nueva hora: $(Format-When $new).", [System.Windows.Forms.ToolTipIcon]::Info)
        }
    }
}

# ---------- Aviso y cierre en orden ----------
function Update-Warn([TimeSpan]$rem) {
    if (-not $script:State) { return }
    $isR = ($script:State.Action -eq 'Reiniciar')
    $WarnTitle.Text = if ($isR) { 'TU PC SE REINICIARÁ EN' } else { 'TU PC SE APAGARÁ EN' }
    if ($rem.TotalSeconds -lt 0) { $rem = [TimeSpan]::Zero }
    $WarnTime.Text = if ($rem.TotalHours -lt 1) { '{0:00}:{1:00}' -f $rem.Minutes, $rem.Seconds } else { Format-Span $rem }
    $hayPrep = ($script:Cfg.Docker -or $script:Cfg.CloseApps)
    $cuando = Format-When $script:State.Target
    if ($script:Prepared) {
        $WarnSub.Text = "Cerrando programas en orden... Se apaga $cuando."
    } elseif ($hayPrep) {
        $WarnSub.Text = "Será $cuando. $PrepSeconds segundos antes se cerrarán los programas en orden. Guarda lo que estés haciendo."
    } else {
        $WarnSub.Text = "Será $cuando. Guarda lo que estés haciendo."
    }
}

function Show-Warn {
    Update-Warn ($script:State.Target - (Get-Date))
    $script:WarnWin.Show()
    $script:WarnWin.UpdateLayout()
    $wa = [System.Windows.SystemParameters]::WorkArea
    $script:WarnWin.Left = $wa.Right - $script:WarnWin.ActualWidth
    $script:WarnWin.Top  = $wa.Bottom - $script:WarnWin.ActualHeight
    $script:WarnWin.Topmost = $false; $script:WarnWin.Topmost = $true
    if ($script:Cfg.Sound) { [System.Media.SystemSounds]::Exclamation.Play() }
}

function Invoke-Checkpoints([TimeSpan]$rem) {
    $s = $rem.TotalSeconds
    if ($script:Cfg.Warn) {
        if ($s -le 60 -and -not $script:Warned1) { $script:Warned1 = $true; $script:Warned5 = $true; Show-Warn }
        elseif ($s -le 300 -and -not $script:Warned5) { $script:Warned5 = $true; Show-Warn }
    }
    if ($s -le $PrepSeconds -and -not $script:Prepared -and ($script:Cfg.Docker -or $script:Cfg.CloseApps)) {
        $script:Prepared = $true
        Start-Prep
    }
    if ($script:WarnWin.IsVisible) { Update-Warn $rem }
}

$script:NoCerrar = @('explorer','svchost','dwm','sihost','ctfmon','ShellExperienceHost','SearchHost','SearchApp',
    'StartMenuExperienceHost','TextInputHost','ApplicationFrameHost','LockApp','Docker Desktop','SystemSettings')

function Close-AppWindows {
    $n = 0
    foreach ($w in [ApxWin]::TopWindows()) {
        $wp = [int]$w[1]
        if ($wp -eq $PID) { continue }   # no cerrar Apagado Pro
        try { $name = (Get-Process -Id $wp -ErrorAction Stop).ProcessName } catch { continue }
        if ($script:NoCerrar -contains $name) { continue }
        # WM_CLOSE = lo mismo que pulsar la X de la ventana
        if ([ApxWin]::PostMessage([IntPtr]$w[0], 0x0010, [IntPtr]::Zero, [IntPtr]::Zero)) { $n++ }
    }
    return $n
}

function Start-Prep {
    if ($script:Cfg.Docker -and (Get-Command docker -ErrorAction SilentlyContinue)) {
        try {
            $psi = New-Object System.Diagnostics.ProcessStartInfo
            $psi.FileName = 'powershell.exe'
            $psi.Arguments = '-NoProfile -WindowStyle Hidden -Command "$ids = docker ps -q 2>$null; if ($ids) { docker stop -t 20 $ids }"'
            $psi.CreateNoWindow = $true
            $psi.UseShellExecute = $false
            [void][System.Diagnostics.Process]::Start($psi)
        } catch {}
    }
    if ($script:Cfg.CloseApps) { [void](Close-AppWindows) }
    Show-Toast 'Cerrando programas y Docker en orden antes de apagar...' '#FF9A7A'
}

function Stop-Schedule {
    $code = Invoke-ShutdownExe '/a'
    $script:State = $null
    Remove-State
    Reset-Checkpoints
    Update-Display
    if ($code -eq 0) { Show-Toast 'Apagado cancelado. Tu PC seguirá encendida.' }
    elseif ($code -eq 1116) { Show-Toast 'No había ningún apagado pendiente en Windows.' '#E8C26A' }
    else { Show-Toast "No se pudo cancelar (código $code)." '#FF8A8A' }
}

# ---------- Bandeja del sistema ----------
$script:Tray = New-Object System.Windows.Forms.NotifyIcon
$script:Tray.Icon = $script:AppIcon
$script:Tray.Text = 'Apagado Pro'
$script:Tray.Visible = $true
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miOpen   = $menu.Items.Add('Abrir Apagado Pro')
$miPost   = $menu.Items.Add('Posponer 15 min')
$miCancel = $menu.Items.Add('Cancelar apagado')
[void]$menu.Items.Add('-')
$miExit   = $menu.Items.Add('Salir')
$script:Tray.ContextMenuStrip = $menu
$script:TrayTipShown = $false

$script:TrayHidden = $false
$script:Exiting = $false
function Show-Main {
    $script:TrayHidden = $false
    $window.Show()
    $window.WindowState = 'Normal'
    $h = (New-Object System.Windows.Interop.WindowInteropHelper $window).Handle
    [void][ApxFg]::ShowWindow($h, 9)   # SW_RESTORE
    [void][ApxFg]::SetForegroundWindow($h)
    [void]$window.Activate()
    $window.Topmost = $true; $window.Topmost = $false
}
function Hide-ToTray([string]$msg = 'Sigo aquí en la bandeja. Pasa el mouse para ver el tiempo restante.') {
    $window.Hide()
    $script:TrayHidden = $true
    if (-not $script:TrayTipShown) {
        $script:TrayTipShown = $true
        $script:Tray.ShowBalloonTip(4000, 'Apagado Pro', $msg, [System.Windows.Forms.ToolTipIcon]::Info)
    }
}
# La X: si hay un apagado pendiente, se queda en la bandeja para poder avisar y cerrar todo en orden
function Close-Main {
    if ($script:State -and ($script:Cfg.Warn -or $script:Cfg.Docker -or $script:Cfg.CloseApps)) {
        Hide-ToTray 'Sigo en la bandeja para avisarte y cerrar todo en orden. Para salir del todo: clic derecho en el icono > Salir.'
    } else { Exit-App }
}
function Request-Exit {
    if ($script:State -and ($script:Cfg.Warn -or $script:Cfg.Docker -or $script:Cfg.CloseApps)) {
        $r = [System.Windows.MessageBox]::Show(
            "El apagado sigue programado, pero si sales no habrá aviso previo ni cierre en orden de los programas.`n`n¿Salir de todas formas?",
            'Apagado Pro', 'YesNo', 'Warning')
        if ($r -ne 'Yes') { return }
    }
    Exit-App
}
function Exit-App {
    $script:Exiting = $true
    $script:Ticker.Stop()
    try { $script:WarnWin.Close() } catch {}
    $script:Tray.Visible = $false
    $script:Tray.Dispose()
    try { $script:Mutex.ReleaseMutex() } catch {}
    $script:App.Shutdown()
}

$script:Tray.Add_DoubleClick({ Show-Main })
$script:Tray.Add_MouseClick({ param($s, $e) if ($e.Button -eq [System.Windows.Forms.MouseButtons]::Left) { Show-Main } })
$miOpen.Add_Click({ Show-Main })
$miPost.Add_Click({ Move-Schedule 15 })
$miCancel.Add_Click({ Stop-Schedule })
$miExit.Add_Click({ Request-Exit })
$menu.Add_Opening({ $miCancel.Enabled = [bool]$script:State; $miPost.Enabled = [bool]$script:State })

# ---------- Eventos de la ventana ----------
$TitleBar.Add_MouseLeftButtonDown({ $window.DragMove() })
$BtnMin.Add_Click({ Hide-ToTray })
$BtnClose.Add_Click({ Close-Main })
$window.Add_Closing({ param($s, $e) if (-not $script:Exiting) { $e.Cancel = $true; Close-Main } })

# Ventana de aviso
$BtnWarnHide.Add_Click({ $script:WarnWin.Hide() })
$BtnP15.Add_Click({ Move-Schedule 15 })
$BtnP30.Add_Click({ Move-Schedule 30 })
$BtnWarnCancel.Add_Click({ Stop-Schedule })
$script:WarnWin.Add_MouseLeftButtonDown({ try { $script:WarnWin.DragMove() } catch {} })
$script:WarnWin.Add_Closing({ param($s, $e) if (-not $script:Exiting) { $e.Cancel = $true; $script:WarnWin.Hide() } })

# Ajustes
function Show-Ajustes([bool]$on) {
    $CardAjustes.Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
    $CardConfig.Visibility  = if ($on) { 'Collapsed' } else { 'Visible' }
    $RingBox.Visibility     = if ($on) { 'Collapsed' } else { 'Visible' }
}
$BtnAjustes.Add_Click({ Show-Ajustes ($CardAjustes.Visibility -ne 'Visible') })
$BtnListo.Add_Click({ Show-Ajustes $false })
$SwWarn.IsChecked   = $script:Cfg.Warn
$SwSound.IsChecked  = $script:Cfg.Sound
$SwDocker.IsChecked = $script:Cfg.Docker
$SwClose.IsChecked  = $script:Cfg.CloseApps
$SwSound.IsEnabled  = $script:Cfg.Warn
$SwWarn.Add_Click({   $script:Cfg.Warn = [bool]$SwWarn.IsChecked; $SwSound.IsEnabled = $script:Cfg.Warn; Save-Config })
$SwSound.Add_Click({  $script:Cfg.Sound = [bool]$SwSound.IsChecked; Save-Config })
$SwDocker.Add_Click({ $script:Cfg.Docker = [bool]$SwDocker.IsChecked; Save-Config })
$SwClose.Add_Click({  $script:Cfg.CloseApps = [bool]$SwClose.IsChecked; Save-Config })

$BtnProgramar.Add_Click({ Start-Schedule })
$BtnCancelar.Add_Click({ Stop-Schedule })

$RbDentro.Add_Checked({ $PanelDur.Visibility = 'Visible'; $PanelHora.Visibility = 'Collapsed'; Update-Preview })
$RbHora.Add_Checked({   $PanelDur.Visibility = 'Collapsed'; $PanelHora.Visibility = 'Visible'; Update-Preview })
$RbApagar.Add_Checked({ Update-Preview })
$RbReiniciar.Add_Checked({ Update-Preview })

# Solo numeros en las cajas
foreach ($tb in @($TbHoras, $TbMinutos, $TbClockH, $TbClockM)) {
    $tb.Add_PreviewTextInput({ param($s, $e) $e.Handled = ($e.Text -notmatch '^\d+$') })
    $tb.Add_TextChanged({ Update-Preview })
    $tb.Add_GotKeyboardFocus({ param($s, $e) $s.SelectAll() })
    $tb.Add_PreviewMouseWheel({
        param($s, $e)
        $delta = if ($e.Delta -gt 0) { 1 } else { -1 }
        switch ($s.Name) {
            'TbHoras'   { Step-Duration (60 * $delta) }
            'TbMinutos' { Step-Duration (5 * $delta) }
            'TbClockH'  { Step-Clock (60 * $delta) }
            'TbClockM'  { Step-Clock (5 * $delta) }
        }
        $e.Handled = $true
    })
}
$TbMinutos.Add_LostKeyboardFocus({ Normalize-Duration })
$TbHoras.Add_LostKeyboardFocus({ Normalize-Duration })
$TbClockH.Add_LostKeyboardFocus({ Set-Clock ((Get-Int $TbClockH) * 60 + (Get-Int $TbClockM)) })
$TbClockM.Add_LostKeyboardFocus({ Set-Clock ((Get-Int $TbClockH) * 60 + (Get-Int $TbClockM)) })

function Set-Duration([int]$mins) {
    if ($mins -lt 0) { $mins = 0 }
    if ($mins -gt 999 * 60 + 59) { $mins = 999 * 60 + 59 }
    $TbHoras.Text = [string][math]::Floor($mins / 60)
    $TbMinutos.Text = '{0:00}' -f ($mins % 60)
}
function Normalize-Duration { Set-Duration ((Get-Int $TbHoras) * 60 + (Get-Int $TbMinutos)) }
function Step-Duration([int]$delta) {
    $cur = (Get-Int $TbHoras) * 60 + (Get-Int $TbMinutos)
    if ([math]::Abs($delta) -eq 5) {
        # redondea al multiplo de 5 mas cercano en la direccion del paso
        if ($delta -gt 0) { $cur = [math]::Floor($cur / 5) * 5 + 5 } else { $cur = [math]::Ceiling($cur / 5) * 5 - 5 }
        Set-Duration $cur
    } else { Set-Duration ($cur + $delta) }
}
function Set-Clock([int]$mins) {
    $mins = (($mins % 1440) + 1440) % 1440
    $TbClockH.Text = '{0:00}' -f [math]::Floor($mins / 60)
    $TbClockM.Text = '{0:00}' -f ($mins % 60)
}
function Step-Clock([int]$delta) {
    $cur = (Get-Int $TbClockH) * 60 + (Get-Int $TbClockM)
    if ([math]::Abs($delta) -eq 5) {
        if ($delta -gt 0) { $cur = [math]::Floor($cur / 5) * 5 + 5 } else { $cur = [math]::Ceiling($cur / 5) * 5 - 5 }
        Set-Clock $cur
    } else { Set-Clock ($cur + $delta) }
}

$HPlus.Add_Click({ Step-Duration 60 })
$HMinus.Add_Click({ Step-Duration -60 })
$MPlus.Add_Click({ Step-Duration 5 })
$MMinus.Add_Click({ Step-Duration -5 })
$CHPlus.Add_Click({ Step-Clock 60 })
$CHMinus.Add_Click({ Step-Clock -60 })
$CMPlus.Add_Click({ Step-Clock 5 })
$CMMinus.Add_Click({ Step-Clock -5 })

foreach ($chip in $Chips.Children) {
    $chip.Add_Click({
        param($s, $e)
        $RbDentro.IsChecked = $true
        Set-Duration ([int]$s.Tag)
    })
}

# Atajos: Enter = programar, Esc = minimizar
$window.Add_KeyDown({
    param($s, $e)
    if ($e.Key -eq 'Return' -and $BtnProgramar.IsEnabled) { Normalize-Duration; Start-Schedule; $e.Handled = $true }
    elseif ($e.Key -eq 'Escape') { Hide-ToTray; $e.Handled = $true }
})

# ---------- Valores iniciales ----------
$def = (Get-Date).AddHours(1)
$defMins = $def.Hour * 60 + [math]::Ceiling($def.Minute / 5) * 5
Set-Clock $defMins
if ($script:State) {
    if ($script:State.Action -eq 'Reiniciar') { $RbReiniciar.IsChecked = $true }
}

$script:Ticker = New-Object System.Windows.Threading.DispatcherTimer
$script:Ticker.Interval = [TimeSpan]::FromMilliseconds(500)
$script:Ticker.Add_Tick({
    if ($script:ShowEvent.WaitOne(0)) { Show-Main }   # alguien abrio el acceso directo otra vez
    Update-Preview
    if ($script:State) { Update-Display }
})

Update-Preview
Update-Display
$script:Ticker.Start()

$script:App = New-Object System.Windows.Application
$script:App.ShutdownMode = 'OnExplicitShutdown'
# Un error inesperado no debe cerrar la app: se muestra abajo y se sigue
$script:App.Add_DispatcherUnhandledException({
    param($s, $e)
    $e.Handled = $true
    try { Show-Toast ("Error: " + $e.Exception.Message) '#FF8A8A' } catch {}
})
$window.Add_ContentRendered({ $window.Topmost = $true; [void]$window.Activate(); $window.Topmost = $false })
$window.Show()
[void]$script:App.Run()

