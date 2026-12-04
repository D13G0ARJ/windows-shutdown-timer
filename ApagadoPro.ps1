# =====================================================================
#  Apagado Pro - Programador de apagado / reinicio con interfaz moderna
#  Usa shutdown.exe de Windows (el apagado sigue programado aunque
#  cierres la ventana). Estado guardado en %LOCALAPPDATA%\ApagadoPro
#
#  Parametros (opcionales):
#    -Lang es|en          fuerza el idioma (si no, usa el de Ajustes / Windows)
#    -Screenshots <dir>   genera las capturas del README en <dir> y se cierra.
#                         En este modo NUNCA se llama a shutdown.exe.
# =====================================================================
param(
    [ValidateSet('', 'es', 'en')][string]$Lang = '',
    [string]$Screenshots = ''
)
$ErrorActionPreference = 'Stop'
$AppVersion = '1.1.0'
$script:ShotMode = [bool]$Screenshots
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
$instName = if ($script:ShotMode) { 'ApagadoPro_Shots' } else { 'ApagadoPro' }
$script:Mutex = New-Object System.Threading.Mutex($false, "Local\$($instName)_SingleInstance")
$script:ShowEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, "Local\$($instName)_Show")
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
# ---------- Servidor para la app del telefono ----------
# HTTP minimo (TcpListener: no necesita permisos de administrador) + descubrimiento por UDP.
# Los hilos de red solo encolan pedidos; la interfaz los atiende en su propio hilo (ver Invoke-ApiQueue).
Add-Type -TypeDefinition @'
using System; using System.Collections.Concurrent; using System.IO; using System.Net; using System.Net.Sockets;
using System.Text; using System.Threading;
public class ApxRequest {
  public string Method = "", Path = "", Body = "", Token = "", Remote = "";
  public int Status = 200; public string Response = "{}";
  public ManualResetEventSlim Done = new ManualResetEventSlim(false);
}
public static class ApxServer {
  public static ConcurrentQueue<ApxRequest> Queue = new ConcurrentQueue<ApxRequest>();
  public static volatile string Discovery = "{}";
  public static volatile string Error = null;
  public static volatile bool Running = false;
  static TcpListener tcp; static UdpClient udp;

  public static bool Start(int port, int udpPort) {
    if (Running) return true;
    Error = null;
    try { tcp = new TcpListener(IPAddress.Any, port); tcp.Start(); }
    catch (Exception e) { Error = "TCP " + port + ": " + e.Message; return false; }
    try { udp = new UdpClient(new IPEndPoint(IPAddress.Any, udpPort)); }
    catch (Exception e) { Error = "UDP " + udpPort + ": " + e.Message; }
    Running = true;
    new Thread(AcceptLoop) { IsBackground = true }.Start();
    if (udp != null) new Thread(UdpLoop) { IsBackground = true }.Start();
    return true;
  }
  public static void Stop() {
    Running = false;
    try { if (tcp != null) tcp.Stop(); } catch {}
    try { if (udp != null) udp.Close(); } catch {}
    tcp = null; udp = null;
  }
  static void UdpLoop() {
    var u = udp;
    while (Running && u != null) {
      try {
        var ep = new IPEndPoint(IPAddress.Any, 0);
        var data = u.Receive(ref ep);
        if (Encoding.ASCII.GetString(data).Trim() == "APAGADOPRO?") {
          var r = Encoding.UTF8.GetBytes(Discovery);
          u.Send(r, r.Length, ep);
        }
      } catch { if (!Running) break; }
    }
  }
  static void AcceptLoop() {
    var t = tcp;
    while (Running && t != null) {
      TcpClient c;
      try { c = t.AcceptTcpClient(); } catch { if (!Running) break; continue; }
      ThreadPool.QueueUserWorkItem(_ => Handle(c));
    }
  }
  static void Handle(TcpClient c) {
    try {
      c.ReceiveTimeout = 5000; c.SendTimeout = 5000;
      var s = c.GetStream();
      var head = new MemoryStream(); int b, n = 0;
      // cabeceras hasta \r\n\r\n (maximo 8 KB)
      while (head.Length < 8192 && (b = s.ReadByte()) != -1) {
        head.WriteByte((byte)b);
        n = (b == '\r' || b == '\n') ? n + 1 : 0;
        if (n == 4) break;
      }
      var lines = Encoding.ASCII.GetString(head.ToArray()).Split(new[] { "\r\n" }, StringSplitOptions.None);
      var first = lines[0].Split(' ');
      if (first.Length < 2) { c.Close(); return; }
      var req = new ApxRequest { Method = first[0].ToUpperInvariant(), Path = first[1].Split('?')[0] };
      req.Remote = ((IPEndPoint)c.Client.RemoteEndPoint).Address.ToString();
      int len = 0;
      foreach (var l in lines) {
        int i = l.IndexOf(':'); if (i < 0) continue;
        var k = l.Substring(0, i).Trim().ToLowerInvariant(); var v = l.Substring(i + 1).Trim();
        if (k == "content-length") int.TryParse(v, out len);
        else if (k == "x-token") req.Token = v;
      }
      if (len > 16384) len = 16384;
      var body = new byte[len]; int got = 0;
      while (got < len) { int r = s.Read(body, got, len - got); if (r <= 0) break; got += r; }
      req.Body = Encoding.UTF8.GetString(body, 0, got);
      if (req.Method == "OPTIONS") { Write(s, 204, ""); c.Close(); return; }
      Queue.Enqueue(req);
      if (!req.Done.Wait(6000)) { req.Status = 503; req.Response = "{\"error\":\"busy\"}"; }
      Write(s, req.Status, req.Response);
    } catch {}
    try { c.Close(); } catch {}
  }
  static void Write(Stream s, int status, string json) {
    var body = Encoding.UTF8.GetBytes(json ?? "");
    var txt = status == 200 ? "OK" : status == 204 ? "No Content" : status == 401 ? "Unauthorized" : status == 404 ? "Not Found" : "Error";
    var h = "HTTP/1.1 " + status + " " + txt + "\r\n" +
            "Content-Type: application/json; charset=utf-8\r\n" +
            "Access-Control-Allow-Origin: *\r\n" +
            "Access-Control-Allow-Headers: Content-Type, X-Token\r\n" +
            "Access-Control-Allow-Methods: GET, POST, OPTIONS\r\n" +
            "Cache-Control: no-store\r\nConnection: close\r\n" +
            "Content-Length: " + body.Length + "\r\n\r\n";
    var hb = Encoding.ASCII.GetBytes(h);
    s.Write(hb, 0, hb.Length); s.Write(body, 0, body.Length); s.Flush();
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
$StateDir  = if ($script:ShotMode) { Join-Path $env:TEMP 'ApagadoPro_shots' } else { Join-Path $env:LOCALAPPDATA 'ApagadoPro' }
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
    $c = [ordered]@{ Warn = $true; Sound = $true; Docker = $true; CloseApps = $true; Remote = $false; Lang = 'auto' }
    if ((Test-Path $CfgFile) -and -not $script:ShotMode) {
        try {
            $j = Get-Content $CfgFile -Raw | ConvertFrom-Json
            foreach ($k in @($c.Keys)) {
                if ($null -eq $j.$k) { continue }
                if ($k -eq 'Lang') { if (@('auto', 'es', 'en') -contains [string]$j.Lang) { $c.Lang = [string]$j.Lang } }
                else { $c[$k] = [bool]$j.$k }
            }
        } catch {}
    }
    return [pscustomobject]$c
}
function Save-Config {
    if ($script:ShotMode) { return }
    if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
    $script:Cfg | ConvertTo-Json | Set-Content -Path $CfgFile -Encoding UTF8
}
$script:Cfg = Read-Config

# ---------- Idioma ----------
$script:Strings = @{
  es = @{
    culture = 'es-ES'; time_fmt = 'HH:mm'; date_fmt = "dddd d 'de' MMMM"
    when_today = 'hoy a las {0}'; when_tomorrow = 'mañana a las {0}'; when_other = '{0} a las {1}'
    tip_settings = 'Ajustes'; tip_min = 'Minimizar a la bandeja'; tip_close = 'Cerrar (el apagado sigue programado)'
    status_idle = 'SIN PROGRAMAR'; status_s = 'SE APAGARÁ EN'; status_r = 'SE REINICIARÁ EN'
    sub_idle = 'Elige un tiempo y pulsa Programar'
    sec_alerts = 'AVISOS'
    sw_warn = 'Avisarme antes de apagar'
    sw_warn_d = 'Una ventana encima de todo a los 5 min y a 1 min, con Posponer y Cancelar.'
    sw_sound = 'Sonido en el aviso'
    sec_before = 'ANTES DE APAGAR (40 SEGUNDOS ANTES)'
    sw_docker = 'Detener los contenedores de Docker'
    sw_docker_d = 'Los apaga en orden para que sus bases de datos no se dañen.'
    sw_close = 'Cerrar los programas con calma'
    sw_close_d = 'Como pulsar la X en cada ventana: VS Code, navegadores y Slack guardan su estado. Si algo tiene cambios sin guardar te preguntará; si no estás, Windows lo cierra igual.'
    info_services = 'Los servicios de Windows (como MySQL) ya se detienen en orden solos al apagar.'
    sec_lang = 'IDIOMA'; lang_auto = 'Automático'
    btn_done = 'Listo'
    sec_action = 'ACCIÓN'; act_s = 'Apagar'; act_r = 'Reiniciar'
    sec_when = 'CUÁNDO'; mode_in = 'Dentro de...'; mode_at = 'A una hora exacta'
    lbl_hours = 'HORAS'; lbl_minutes = 'MINUTOS'; lbl_hour = 'HORA (0-23)'; lbl_minute = 'MINUTO'
    btn_schedule = 'Programar'; btn_reschedule = 'Reprogramar'; btn_cancel = 'Cancelar'
    toast_default = 'Puedes cerrar esta ventana: el apagado sigue programado.'
    warn_win = 'Apagado Pro - Aviso'; tip_hide_warn = 'Ocultar aviso'
    preview_s = 'Se apagará'; preview_r = 'Se reiniciará'; preview_if = 'Si reprogramas: {0}'
    preview_fmt = '{0} {1}  ·  en {2}'; preview_min = 'Elige al menos 1 minuto.'
    err_max = 'El máximo que permite Windows es 10 años.'
    comment_s = 'Apagado Pro: tu PC se apagará {0}.'; comment_r = 'Apagado Pro: tu PC se reiniciará {0}.'
    err_rejected = 'Windows rechazó la orden (código {0}).'
    ok_s = 'Apagado programado para {0}.'; ok_r = 'Reinicio programado para {0}.'
    postponed = 'Pospuesto {0} min: ahora será {1}.'; postponed_tray = 'Pospuesto {0} min. Nueva hora: {1}.'
    warn_title_s = 'TU PC SE APAGARÁ EN'; warn_title_r = 'TU PC SE REINICIARÁ EN'
    warn_sub_prepared = 'Cerrando programas en orden... Será {0}.'
    warn_sub_prep = 'Será {0}. {1} segundos antes se cerrarán los programas en orden. Guarda lo que estés haciendo.'
    warn_sub = 'Será {0}. Guarda lo que estés haciendo.'
    toast_prep = 'Cerrando programas y Docker en orden antes de apagar...'
    cancel_ok = 'Apagado cancelado. Tu PC seguirá encendida.'
    cancel_none = 'No había ningún apagado pendiente en Windows.'
    cancel_err = 'No se pudo cancelar (código {0}).'
    tray_open = 'Abrir Apagado Pro'; tray_snooze = 'Posponer 15 min'; tray_cancel = 'Cancelar apagado'; tray_exit = 'Salir'
    tray_hidden = 'Sigo aquí en la bandeja. Pasa el mouse para ver el tiempo restante.'
    tray_hidden_pending = 'Sigo en la bandeja para avisarte y cerrar todo en orden. Para salir del todo: clic derecho en el icono > Salir.'
    tray_tip_s = 'Apagado Pro - apagado en {0}'; tray_tip_r = 'Apagado Pro - reinicio en {0}'; tray_tip_idle = 'Apagado Pro - sin apagado programado'
    exit_confirm = "El apagado sigue programado, pero si sales no habrá aviso previo ni cierre en orden de los programas.`n`n¿Salir de todas formas?"
    sec_phone = 'TELÉFONO'
    sw_remote = 'Controlar desde el teléfono'
    sw_remote_d = 'Programa, pospone y cancela con la app Apagado Pro para Android, en tu misma red Wi-Fi.'
    remote_info = 'Este PC: {0}  ·  {1}'
    phones_none = 'Ningún teléfono vinculado todavía.'; phones_n = 'Teléfonos vinculados: {0}'
    pair_title = 'CÓDIGO PARA EL TELÉFONO'; pair_sub = 'Escríbelo en la app del teléfono. Vence en {0}.'
    btn_pair = 'Vincular teléfono'; btn_unpair_all = 'Desvincular todos'
    paired = 'Teléfono vinculado: {0}'; unpaired_all = 'Se desvincularon todos los teléfonos.'
    remote_scheduled = 'Programado desde {0} para {1}.'; remote_canceled = 'Cancelado desde {0}.'
    remote_err = 'No se pudo abrir la conexión: {0}'
    fw_denied = 'Sin el permiso del firewall el teléfono no podrá conectarse. Apaga y enciende esta opción para pedirlo otra vez.'
  }
  en = @{
    culture = 'en-US'; time_fmt = 'h:mm tt'; date_fmt = 'dddd, MMMM d'
    when_today = 'today at {0}'; when_tomorrow = 'tomorrow at {0}'; when_other = '{0} at {1}'
    tip_settings = 'Settings'; tip_min = 'Minimize to tray'; tip_close = 'Close (the shutdown stays scheduled)'
    status_idle = 'NOT SCHEDULED'; status_s = 'SHUTTING DOWN IN'; status_r = 'RESTARTING IN'
    sub_idle = 'Pick a time and press Schedule'
    sec_alerts = 'ALERTS'
    sw_warn = 'Warn me before shutting down'
    sw_warn_d = 'A window on top of everything at 5 min and 1 min, with Snooze and Cancel.'
    sw_sound = 'Play a sound with the alert'
    sec_before = 'BEFORE SHUTDOWN (40 SECONDS BEFORE)'
    sw_docker = 'Stop Docker containers'
    sw_docker_d = "Stops them cleanly so their databases don't get corrupted."
    sw_close = 'Close apps gracefully'
    sw_close_d = "Like clicking the X on every window: VS Code, browsers and Slack save their state. Anything with unsaved changes will ask you; if you're away, Windows closes it anyway."
    info_services = 'Windows services (like MySQL) are already stopped cleanly by Windows at shutdown.'
    sec_lang = 'LANGUAGE'; lang_auto = 'Automatic'
    btn_done = 'Done'
    sec_action = 'ACTION'; act_s = 'Shut down'; act_r = 'Restart'
    sec_when = 'WHEN'; mode_in = 'In...'; mode_at = 'At a set time'
    lbl_hours = 'HOURS'; lbl_minutes = 'MINUTES'; lbl_hour = 'HOUR (0-23)'; lbl_minute = 'MINUTE'
    btn_schedule = 'Schedule'; btn_reschedule = 'Reschedule'; btn_cancel = 'Cancel'
    toast_default = 'You can close this window: the shutdown stays scheduled.'
    warn_win = 'Apagado Pro - Alert'; tip_hide_warn = 'Hide alert'
    preview_s = 'Shuts down'; preview_r = 'Restarts'; preview_if = 'If rescheduled: {0}'
    preview_fmt = '{0} {1}  ·  in {2}'; preview_min = 'Pick at least 1 minute.'
    err_max = 'Windows allows at most 10 years.'
    comment_s = 'Apagado Pro: your PC will shut down {0}.'; comment_r = 'Apagado Pro: your PC will restart {0}.'
    err_rejected = 'Windows rejected the command (code {0}).'
    ok_s = 'Shutdown scheduled for {0}.'; ok_r = 'Restart scheduled for {0}.'
    postponed = 'Snoozed {0} min: now {1}.'; postponed_tray = 'Snoozed {0} min. New time: {1}.'
    warn_title_s = 'YOUR PC WILL SHUT DOWN IN'; warn_title_r = 'YOUR PC WILL RESTART IN'
    warn_sub_prepared = 'Closing apps gracefully... It happens {0}.'
    warn_sub_prep = 'It happens {0}. Apps will be closed gracefully {1} seconds before. Save your work.'
    warn_sub = 'It happens {0}. Save your work.'
    toast_prep = 'Closing apps and Docker gracefully before shutdown...'
    cancel_ok = 'Shutdown canceled. Your PC will stay on.'
    cancel_none = 'There was no pending shutdown in Windows.'
    cancel_err = 'Could not cancel (code {0}).'
    tray_open = 'Open Apagado Pro'; tray_snooze = 'Snooze 15 min'; tray_cancel = 'Cancel shutdown'; tray_exit = 'Exit'
    tray_hidden = 'Still here in the tray. Hover over the icon to see the time left.'
    tray_hidden_pending = "I'm in the tray to warn you and close everything cleanly. To quit completely: right-click the icon > Exit."
    tray_tip_s = 'Apagado Pro - shutdown in {0}'; tray_tip_r = 'Apagado Pro - restart in {0}'; tray_tip_idle = 'Apagado Pro - nothing scheduled'
    exit_confirm = "The shutdown stays scheduled, but if you exit there will be no alert and apps won't be closed gracefully.`n`nExit anyway?"
    sec_phone = 'PHONE'
    sw_remote = 'Control from your phone'
    sw_remote_d = 'Schedule, snooze and cancel with the Apagado Pro Android app, on the same Wi-Fi network.'
    remote_info = 'This PC: {0}  ·  {1}'
    phones_none = 'No phone paired yet.'; phones_n = 'Paired phones: {0}'
    pair_title = 'CODE FOR YOUR PHONE'; pair_sub = 'Enter it in the phone app. Expires in {0}.'
    btn_pair = 'Pair a phone'; btn_unpair_all = 'Unpair all'
    paired = 'Phone paired: {0}'; unpaired_all = 'All phones were unpaired.'
    remote_scheduled = 'Scheduled from {0} for {1}.'; remote_canceled = 'Canceled from {0}.'
    remote_err = 'Could not open the connection: {0}'
    fw_denied = "Without the firewall permission your phone can't connect. Turn this option off and on to ask again."
  }
}
$script:LangCode = if ($Lang) { $Lang }
    elseif ($script:Cfg.Lang -ne 'auto') { $script:Cfg.Lang }
    elseif ([System.Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'es') { 'es' }
    else { 'en' }
$script:S = $script:Strings[$script:LangCode]
function T([string]$key) { $v = $script:S[$key]; if ($null -eq $v) { $key } else { $v } }
# Reemplaza {{clave}} en el XAML por el texto del idioma (escapado para XML)
function Expand-Strings([string]$src) {
    [regex]::Replace($src, '\{\{(\w+)\}\}', [System.Text.RegularExpressions.MatchEvaluator]{
        param($m) [System.Security.SecurityElement]::Escape((T $m.Groups[1].Value))
    })
}

function Invoke-ShutdownExe([string]$arguments) {
    if ($script:ShotMode) { return 0 }   # modo capturas: jamas tocar el apagado real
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
$xamlSrc = @'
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

    <!-- Barra de desplazamiento fina (Ajustes) -->
    <Style TargetType="ScrollBar">
      <Setter Property="Width" Value="6"/>
      <Setter Property="MinWidth" Value="6"/>
      <Setter Property="Background" Value="Transparent"/>
      <Setter Property="Template">
        <Setter.Value>
          <ControlTemplate TargetType="ScrollBar">
            <Track x:Name="PART_Track" IsDirectionReversed="True">
              <Track.Thumb>
                <Thumb>
                  <Thumb.Template>
                    <ControlTemplate TargetType="Thumb">
                      <Border CornerRadius="3" Background="#2E3446"/>
                    </ControlTemplate>
                  </Thumb.Template>
                </Thumb>
              </Track.Thumb>
            </Track>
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
            <Button x:Name="BtnAjustes" Style="{StaticResource BtnTitle}" Content="&#xE713;" FontSize="13" ToolTip="{{tip_settings}}"/>
            <Button x:Name="BtnMin" Style="{StaticResource BtnTitle}" Content="&#xE921;" ToolTip="{{tip_min}}"/>
            <Button x:Name="BtnClose" Style="{StaticResource BtnClose}" Content="&#xE8BB;" ToolTip="{{tip_close}}"/>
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
              <TextBlock x:Name="LblStatus" Text="{{status_idle}}" Foreground="#8A90A2" FontSize="11" FontWeight="Bold"/>
            </StackPanel>
            <TextBlock x:Name="LblTime" Text="00:30:00" Foreground="White" FontSize="44" FontWeight="SemiBold"
                       HorizontalAlignment="Center" Margin="0,4,0,2"/>
            <TextBlock x:Name="LblSub" Text="{{sub_idle}}" Foreground="#8A90A2" FontSize="13" HorizontalAlignment="Center"/>
          </StackPanel>
        </Grid>

        <!-- Tarjeta de configuracion -->
        <!-- Tarjeta de ajustes (se muestra con el engranaje) -->
        <ScrollViewer x:Name="ScrollAjustes" Visibility="Collapsed" Margin="20,14,12,0" MaxHeight="560"
                      VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Disabled">
        <Border x:Name="CardAjustes" Margin="0,0,8,0" Padding="16" CornerRadius="16" Background="{StaticResource Card}" BorderBrush="{StaticResource Line}" BorderThickness="1">
          <StackPanel>
            <TextBlock Text="{{sec_alerts}}" Style="{StaticResource Caption}" HorizontalAlignment="Left" Margin="0,0,0,10"/>
            <CheckBox x:Name="SwWarn" Style="{StaticResource Switch}">
              <StackPanel>
                <TextBlock Text="{{sw_warn}}" Style="{StaticResource SwTitle}"/>
                <TextBlock Text="{{sw_warn_d}}" Style="{StaticResource SwDesc}"/>
              </StackPanel>
            </CheckBox>
            <CheckBox x:Name="SwSound" Style="{StaticResource Switch}" Margin="0,14,0,0">
              <StackPanel>
                <TextBlock Text="{{sw_sound}}" Style="{StaticResource SwTitle}"/>
              </StackPanel>
            </CheckBox>

            <Border Height="1" Background="{StaticResource Line}" Margin="0,16"/>

            <TextBlock Text="{{sec_before}}" Style="{StaticResource Caption}" HorizontalAlignment="Left" Margin="0,0,0,10"/>
            <CheckBox x:Name="SwDocker" Style="{StaticResource Switch}">
              <StackPanel>
                <TextBlock Text="{{sw_docker}}" Style="{StaticResource SwTitle}"/>
                <TextBlock Text="{{sw_docker_d}}" Style="{StaticResource SwDesc}"/>
              </StackPanel>
            </CheckBox>
            <CheckBox x:Name="SwClose" Style="{StaticResource Switch}" Margin="0,14,0,0">
              <StackPanel>
                <TextBlock Text="{{sw_close}}" Style="{StaticResource SwTitle}"/>
                <TextBlock Text="{{sw_close_d}}" Style="{StaticResource SwDesc}"/>
              </StackPanel>
            </CheckBox>
            <Border Margin="0,14,0,0" Padding="12,10" CornerRadius="10" Background="#10141D">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition Width="Auto"/><ColumnDefinition/></Grid.ColumnDefinitions>
                <TextBlock Text="&#xE946;" FontFamily="{StaticResource Icons}" Foreground="#7C8BFF" FontSize="14" VerticalAlignment="Top" Margin="0,1,10,0"/>
                <TextBlock Grid.Column="1" Text="{{info_services}}" Foreground="#C9CEDB" FontSize="12" TextWrapping="Wrap"/>
              </Grid>
            </Border>
            <Border Height="1" Background="{StaticResource Line}" Margin="0,16"/>

            <TextBlock Text="{{sec_phone}}" Style="{StaticResource Caption}" HorizontalAlignment="Left" Margin="0,0,0,10"/>
            <CheckBox x:Name="SwRemote" Style="{StaticResource Switch}">
              <StackPanel>
                <TextBlock Text="{{sw_remote}}" Style="{StaticResource SwTitle}"/>
                <TextBlock Text="{{sw_remote_d}}" Style="{StaticResource SwDesc}"/>
              </StackPanel>
            </CheckBox>
            <StackPanel x:Name="PanelRemote" Visibility="Collapsed" Margin="0,12,0,0">
              <Border Padding="12,10" CornerRadius="10" Background="#10141D">
                <StackPanel>
                  <TextBlock x:Name="LblRemoteInfo" Foreground="#C9CEDB" FontSize="12" TextWrapping="Wrap"/>
                  <TextBlock x:Name="LblPhones" Foreground="#8A90A2" FontSize="12" TextWrapping="Wrap" Margin="0,3,0,0"/>
                </StackPanel>
              </Border>
              <Border x:Name="PanelCodigo" Visibility="Collapsed" Margin="0,10,0,0" Padding="14,12" CornerRadius="12" Background="#16142A" BorderBrush="#3A2F7A" BorderThickness="1">
                <StackPanel>
                  <TextBlock Text="{{pair_title}}" Style="{StaticResource Caption}"/>
                  <TextBlock x:Name="LblCodigo" Text="0 0 0 0" Foreground="White" FontSize="40" FontWeight="SemiBold" HorizontalAlignment="Center"/>
                  <TextBlock x:Name="LblCodigoSub" Foreground="#A9A3D9" FontSize="12" HorizontalAlignment="Center" TextWrapping="Wrap" TextAlignment="Center" Margin="0,2,0,0"/>
                </StackPanel>
              </Border>
              <UniformGrid Columns="2" Margin="-3,8,-3,0">
                <Button x:Name="BtnVincular" Style="{StaticResource BtnChip}" Content="{{btn_pair}}" Height="38"/>
                <Button x:Name="BtnDesvincular" Style="{StaticResource BtnChip}" Content="{{btn_unpair_all}}" Height="38"/>
              </UniformGrid>
            </StackPanel>
            <TextBlock x:Name="LblRemoteErr" Visibility="Collapsed" Foreground="#FF8A8A" FontSize="12" TextWrapping="Wrap" Margin="0,8,0,0"/>

            <Border Height="1" Background="{StaticResource Line}" Margin="0,16"/>

            <TextBlock Text="{{sec_lang}}" Style="{StaticResource Caption}" HorizontalAlignment="Left" Margin="0,0,0,8"/>
            <Border Background="#0E1118" CornerRadius="12" Padding="4">
              <UniformGrid Columns="3">
                <RadioButton x:Name="RbLangAuto" GroupName="lang" Style="{StaticResource Seg}" Content="{{lang_auto}}"/>
                <RadioButton x:Name="RbLangEs" GroupName="lang" Style="{StaticResource Seg}" Content="Español"/>
                <RadioButton x:Name="RbLangEn" GroupName="lang" Style="{StaticResource Seg}" Content="English"/>
              </UniformGrid>
            </Border>

            <Grid Margin="0,14,0,0">
              <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="Auto"/></Grid.ColumnDefinitions>
              <Button x:Name="BtnListo" Style="{StaticResource BtnChip}" Content="{{btn_done}}" Height="40" Margin="0"/>
              <TextBlock x:Name="LblVersion" Grid.Column="1" Text="" Foreground="#4E5568" FontSize="11" VerticalAlignment="Center" Margin="14,0,2,0"/>
            </Grid>
          </StackPanel>
        </Border>
        </ScrollViewer>

        <Border x:Name="CardConfig" Margin="20,14,20,0" Padding="16" CornerRadius="16" Background="{StaticResource Card}" BorderBrush="{StaticResource Line}" BorderThickness="1">
          <StackPanel>
            <TextBlock Text="{{sec_action}}" Style="{StaticResource Caption}" HorizontalAlignment="Left"/>
            <Border Background="#0E1118" CornerRadius="12" Padding="4">
              <UniformGrid Columns="2">
                <RadioButton x:Name="RbApagar" GroupName="act" Style="{StaticResource Seg}" IsChecked="True">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE7E8;" FontFamily="{StaticResource Icons}" Margin="0,1,8,0" VerticalAlignment="Center"/><TextBlock Text="{{act_s}}"/></StackPanel>
                </RadioButton>
                <RadioButton x:Name="RbReiniciar" GroupName="act" Style="{StaticResource Seg}">
                  <StackPanel Orientation="Horizontal"><TextBlock Text="&#xE72C;" FontFamily="{StaticResource Icons}" Margin="0,1,8,0" VerticalAlignment="Center"/><TextBlock Text="{{act_r}}"/></StackPanel>
                </RadioButton>
              </UniformGrid>
            </Border>

            <TextBlock Text="{{sec_when}}" Style="{StaticResource Caption}" HorizontalAlignment="Left" Margin="0,16,0,6"/>
            <Border Background="#0E1118" CornerRadius="12" Padding="4">
              <UniformGrid Columns="2">
                <RadioButton x:Name="RbDentro" GroupName="mode" Style="{StaticResource Seg}" Content="{{mode_in}}" IsChecked="True"/>
                <RadioButton x:Name="RbHora" GroupName="mode" Style="{StaticResource Seg}" Content="{{mode_at}}"/>
              </UniformGrid>
            </Border>

            <!-- Modo: dentro de X tiempo -->
            <StackPanel x:Name="PanelDur" Margin="0,16,0,0">
              <Grid>
                <Grid.ColumnDefinitions><ColumnDefinition/><ColumnDefinition Width="14"/><ColumnDefinition/></Grid.ColumnDefinitions>
                <StackPanel Grid.Column="0">
                  <TextBlock Text="{{lbl_hours}}" Style="{StaticResource Caption}"/>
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
                  <TextBlock Text="{{lbl_minutes}}" Style="{StaticResource Caption}"/>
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
                  <TextBlock Text="{{lbl_hour}}" Style="{StaticResource Caption}"/>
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
                  <TextBlock Text="{{lbl_minute}}" Style="{StaticResource Caption}"/>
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
              <TextBlock x:Name="LblProgramar" Text="{{btn_schedule}}"/>
            </StackPanel>
          </Button>
          <Button x:Name="BtnCancelar" Grid.Column="2" Style="{StaticResource BtnDanger}" IsEnabled="False">
            <StackPanel Orientation="Horizontal">
              <TextBlock Text="&#xE711;" FontFamily="{StaticResource Icons}" Margin="0,1,8,0" VerticalAlignment="Center"/>
              <TextBlock Text="{{btn_cancel}}"/>
            </StackPanel>
          </Button>
        </Grid>

        <!-- Pie / mensajes -->
        <TextBlock x:Name="LblToast" Text="{{toast_default}}"
                   Foreground="#5E6578" FontSize="12" HorizontalAlignment="Center" Margin="20,14,20,18" TextWrapping="Wrap" TextAlignment="Center"/>
      </StackPanel>
    </Border>
  </Border>
</Window>
'@
[xml]$xaml = Expand-Strings $xamlSrc

# ---------- Ventana de aviso (aparece encima de todo) ----------
$xamlWarnSrc = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="{{warn_win}}" Width="420" SizeToContent="Height"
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
          <TextBlock x:Name="WarnTitle" Text="{{warn_title_s}}" Foreground="#FF9A7A" FontSize="12" FontWeight="Bold"/>
          <TextBlock x:Name="WarnTime" Text="05:00" Foreground="White" FontSize="32" FontWeight="SemiBold" Margin="0,-2,0,0"/>
        </StackPanel>
        <Button x:Name="BtnWarnHide" Grid.Column="2" Style="{DynamicResource BtnTitle}" Content="&#xE8BB;" VerticalAlignment="Top" ToolTip="{{tip_hide_warn}}"/>
      </Grid>
      <TextBlock x:Name="WarnSub" Text="" Foreground="#8A90A2" FontSize="12" TextWrapping="Wrap" Margin="0,10,4,0"/>
      <UniformGrid Columns="3" Margin="-3,10,1,0">
        <Button x:Name="BtnP15" Style="{DynamicResource BtnChip}" Content="+15 min" Height="38"/>
        <Button x:Name="BtnP30" Style="{DynamicResource BtnChip}" Content="+30 min" Height="38"/>
        <Button x:Name="BtnWarnCancel" Style="{DynamicResource BtnDanger}" Content="{{btn_cancel}}" Height="38" FontSize="13" Margin="3"/>
      </UniformGrid>
    </StackPanel>
  </Border>
</Window>
'@
[xml]$xamlWarn = Expand-Strings $xamlWarnSrc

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
$script:Culture = [System.Globalization.CultureInfo]::GetCultureInfo((T 'culture'))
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
    $hora = $t.ToString((T 'time_fmt'), $script:Culture)
    if ($t.Date -eq $today) { return ((T 'when_today') -f $hora) }
    if ($t.Date -eq $today.AddDays(1)) { return ((T 'when_tomorrow') -f $hora) }
    return ((T 'when_other') -f $t.ToString((T 'date_fmt'), $script:Culture), $hora)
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
$script:ToastDefault = T 'toast_default'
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
    $verbo = if ($RbReiniciar.IsChecked) { T 'preview_r' } else { T 'preview_s' }
    if (-not $t) {
        $LblPreview.Text = T 'preview_min'
        $BtnProgramar.IsEnabled = $false
    } else {
        $span = $t - (Get-Date)
        $pre = if ($script:State) { (T 'preview_if') -f $verbo.ToLower() } else { $verbo }
        $LblPreview.Text = (T 'preview_fmt') -f $pre, (Format-When $t), (Format-Human ($span.Add([TimeSpan]::FromSeconds(30))))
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
        $LblStatus.Text = if ($isRestart) { T 'status_r' } else { T 'status_s' }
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
        $LblProgramar.Text = T 'btn_reschedule'
        $tipKey = if ($isRestart) { 'tray_tip_r' } else { 'tray_tip_s' }
        $script:Tray.Text = (T $tipKey) -f (Format-Span $remaining)
    } else {
        $script:UrgentMode = $null
        Set-RingColors '#7C5CFF' '#2FB5FF' '#6C63FF'
        $StatusDot.Fill = New-Brush '#4B5164'
        $LblStatus.Text = T 'status_idle'
        $LblStatus.Foreground = New-Brush '#8A90A2'
        $t = Get-PlannedTarget
        if ($t) { $LblTime.Text = Format-Span (($t - $now).Add([TimeSpan]::FromSeconds(0.5))) } else { $LblTime.Text = '00:00:00' }
        $LblTime.Foreground = New-Brush '#4E5568'
        $LblSub.Text = T 'sub_idle'
        Set-Ring 0
        $BtnCancelar.IsEnabled = $false
        $LblProgramar.Text = T 'btn_schedule'
        $script:Tray.Text = T 'tray_tip_idle'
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
    if ($secs -gt 315360000) { Show-Toast (T 'err_max') '#FF8A8A'; return $false }
    $flag = if ($action -eq 'Reiniciar') { '/r' } else { '/s' }
    $commentKey = if ($action -eq 'Reiniciar') { 'comment_r' } else { 'comment_s' }

    [void](Invoke-ShutdownExe '/a')   # quita cualquier apagado anterior (1116 = no habia ninguno)
    $comment = ((T $commentKey) -f (Format-When $target)).Replace('"', "'")
    $code = Invoke-ShutdownExe "$flag /t $secs /c `"$comment`""
    if ($code -ne 0) {
        Show-Toast ((T 'err_rejected') -f $code) '#FF8A8A'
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
        $okKey = if ($action -eq 'Reiniciar') { 'ok_r' } else { 'ok_s' }
        Show-Toast ((T $okKey) -f (Format-When $target))
    }
}

function Move-Schedule([int]$mins) {
    if (-not $script:State) { return }
    $new = $script:State.Target.AddMinutes($mins)
    if ($new -lt (Get-Date).AddMinutes(1)) { $new = (Get-Date).AddMinutes($mins) }
    if (Set-Schedule $new $script:State.Start $script:State.Action) {
        Show-Toast ((T 'postponed') -f $mins, (Format-When $new))
        if ($script:TrayHidden) {
            $script:Tray.ShowBalloonTip(3000, 'Apagado Pro', ((T 'postponed_tray') -f $mins, (Format-When $new)), [System.Windows.Forms.ToolTipIcon]::Info)
        }
    }
}

# ---------- Aviso y cierre en orden ----------
function Update-Warn([TimeSpan]$rem) {
    if (-not $script:State) { return }
    $isR = ($script:State.Action -eq 'Reiniciar')
    $WarnTitle.Text = if ($isR) { T 'warn_title_r' } else { T 'warn_title_s' }
    if ($rem.TotalSeconds -lt 0) { $rem = [TimeSpan]::Zero }
    $WarnTime.Text = if ($rem.TotalHours -lt 1) { '{0:00}:{1:00}' -f $rem.Minutes, $rem.Seconds } else { Format-Span $rem }
    $hayPrep = ($script:Cfg.Docker -or $script:Cfg.CloseApps)
    $cuando = Format-When $script:State.Target
    if ($script:Prepared) {
        $WarnSub.Text = (T 'warn_sub_prepared') -f $cuando
    } elseif ($hayPrep) {
        $WarnSub.Text = (T 'warn_sub_prep') -f $cuando, $PrepSeconds
    } else {
        $WarnSub.Text = (T 'warn_sub') -f $cuando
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
    if ($script:Cfg.Sound -and -not $script:ShotMode) { [System.Media.SystemSounds]::Exclamation.Play() }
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
    Show-Toast (T 'toast_prep') '#FF9A7A'
}

function Stop-Schedule {
    $code = Invoke-ShutdownExe '/a'
    $script:State = $null
    Remove-State
    Reset-Checkpoints
    Update-Display
    if ($code -eq 0) { Show-Toast (T 'cancel_ok') }
    elseif ($code -eq 1116) { Show-Toast (T 'cancel_none') '#E8C26A' }
    else { Show-Toast ((T 'cancel_err') -f $code) '#FF8A8A' }
}

# ---------- Control desde el telefono ----------
$ApiPort = 8790; $UdpPort = 8791          # Mando usa 8787/8788: no chocan
$FwRuleName = 'Apagado Pro (telefono)'
$PhonesFile = Join-Path $StateDir 'telefonos.json'
$script:PairCode = $null; $script:PairExpires = [datetime]::MinValue; $script:PairFails = 0

function Read-Phones {
    $p = [pscustomobject]@{ PcId = ''; Devices = @() }
    if (Test-Path $PhonesFile) {
        try {
            $j = Get-Content $PhonesFile -Raw | ConvertFrom-Json
            if ($j.PcId) { $p.PcId = [string]$j.PcId }
            $p.Devices = @($j.Devices | Where-Object { $_ -and $_.token })
        } catch {}
    }
    if (-not $p.PcId) { $p.PcId = [guid]::NewGuid().ToString('N').Substring(0, 12) }
    return $p
}
function Save-Phones {
    if ($script:ShotMode) { return }
    if (-not (Test-Path $StateDir)) { New-Item -ItemType Directory -Path $StateDir -Force | Out-Null }
    [pscustomobject]@{ PcId = $script:Phones.PcId; Devices = @($script:Phones.Devices) } |
        ConvertTo-Json -Depth 4 | Set-Content -Path $PhonesFile -Encoding UTF8
}
$script:Phones = Read-Phones
$script:PcName = $env:COMPUTERNAME
if ($script:ShotMode) { $script:PcName = if ($script:LangCode -eq 'es') { 'MI-PC' } else { 'MY-PC' } }   # capturas: sin datos reales

function Get-LocalIPs {
    if ($script:ShotMode) { return @('192.168.1.20') }
    try {
        @(Get-NetIPAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object {
            $_.IPAddress -notlike '127.*' -and $_.IPAddress -notlike '169.254.*' -and
            $_.InterfaceAlias -notmatch 'vEthernet|WSL|VPN|Loopback|Bluetooth|Tailscale|ZeroTier' -and
            $_.PrefixOrigin -ne 'WellKnown'
        } | Select-Object -ExpandProperty IPAddress)
    } catch { @() }
}

function ConvertTo-UnixMs([datetime]$d) { ([DateTimeOffset]$d).ToUnixTimeMilliseconds() }

function Get-StatusObject {
    $o = [ordered]@{
        app = 'apagadopro'; version = $AppVersion; id = $script:Phones.PcId; name = $script:PcName
        now = ConvertTo-UnixMs (Get-Date); pending = $false
        settings = [ordered]@{ warn = $script:Cfg.Warn; docker = $script:Cfg.Docker; closeApps = $script:Cfg.CloseApps }
    }
    if ($script:State) {
        $o.pending = $true
        $o.action = if ($script:State.Action -eq 'Reiniciar') { 'restart' } else { 'shutdown' }
        $o.target = ConvertTo-UnixMs $script:State.Target
        $o.start = ConvertTo-UnixMs $script:State.Start
        $o.closing = [bool]$script:Prepared
    }
    return $o
}

function Set-Reply($req, $obj, [int]$status = 200) {
    $req.Status = $status
    $req.Response = ($obj | ConvertTo-Json -Compress -Depth 5)
}

function Invoke-Api($req) {
    $body = $null
    if ($req.Body) { try { $body = $req.Body | ConvertFrom-Json } catch {} }
    $path = $req.Path.TrimEnd('/')

    if ($path -eq '/api/hello') {
        Set-Reply $req ([ordered]@{ app = 'apagadopro'; version = $AppVersion; id = $script:Phones.PcId; name = $script:PcName }); return
    }
    if ($req.Method -eq 'POST' -and $path -eq '/api/pair') {
        if (-not $script:PairCode -or (Get-Date) -gt $script:PairExpires) { Set-Reply $req @{ error = 'nocode' } 403; return }
        if ([string]$body.code -ne $script:PairCode) {
            $script:PairFails++
            if ($script:PairFails -ge 5) { Stop-Pairing }   # demasiados intentos: hay que pedir otro codigo
            Set-Reply $req @{ error = 'badcode' } 403; return
        }
        $name = ([string]$body.device).Trim(); if (-not $name) { $name = 'Android' }
        if ($name.Length -gt 40) { $name = $name.Substring(0, 40) }
        $token = [guid]::NewGuid().ToString('N') + [guid]::NewGuid().ToString('N')
        $script:Phones.Devices = @($script:Phones.Devices) + [pscustomobject]@{ name = $name; token = $token; added = (Get-Date).ToString('s') }
        Save-Phones
        Stop-Pairing
        Update-RemoteUI
        Show-Toast ((T 'paired') -f $name)
        Set-Reply $req ([ordered]@{ token = $token; id = $script:Phones.PcId; name = $script:PcName; version = $AppVersion }); return
    }

    $dev = $null
    if ($req.Token) { $dev = @($script:Phones.Devices) | Where-Object { $_.token -eq $req.Token } | Select-Object -First 1 }
    if (-not $dev) { Set-Reply $req @{ error = 'unauthorized' } 401; return }

    switch ("$($req.Method) $path") {
        'GET /api/status' { Set-Reply $req (Get-StatusObject) }
        'POST /api/schedule' {
            $action = if ($body.action -eq 'restart') { 'Reiniciar' } else { 'Apagar' }
            $now = Get-Date; $target = $null
            if ($body.at -and ([string]$body.at -match '^(\d{1,2}):(\d{2})$')) {
                $h = [int]$Matches[1]; $m = [int]$Matches[2]
                if ($h -le 23 -and $m -le 59) {
                    $target = $now.Date.AddHours($h).AddMinutes($m)
                    if ($target -le $now.AddSeconds(30)) { $target = $target.AddDays(1) }
                }
            } elseif ($body.minutes) {
                $mins = [int]$body.minutes
                if ($mins -ge 1 -and $mins -le (999 * 60 + 59)) { $target = $now.AddMinutes($mins) }
            }
            if (-not $target) { Set-Reply $req @{ error = 'badtime' } 400; return }
            $ok = @(Set-Schedule $target $now $action)[-1] -eq $true
            if ($ok) {
                if ($action -eq 'Reiniciar') { $RbReiniciar.IsChecked = $true } else { $RbApagar.IsChecked = $true }
                Show-Toast ((T 'remote_scheduled') -f $dev.name, (Format-When $target))
                Set-Reply $req (Get-StatusObject)
            } else { Set-Reply $req @{ error = 'windows' } 500 }
        }
        'POST /api/snooze' {
            $mins = [int]$body.minutes
            if (-not $script:State) { Set-Reply $req @{ error = 'nothing' } 409; return }
            if ($mins -lt 1 -or $mins -gt 240) { Set-Reply $req @{ error = 'badtime' } 400; return }
            Move-Schedule $mins
            Set-Reply $req (Get-StatusObject)
        }
        'POST /api/cancel' {
            Stop-Schedule
            Show-Toast ((T 'remote_canceled') -f $dev.name)
            Set-Reply $req (Get-StatusObject)
        }
        'POST /api/unpair' {
            $script:Phones.Devices = @(@($script:Phones.Devices) | Where-Object { $_.token -ne $req.Token })
            Save-Phones; Update-RemoteUI
            Set-Reply $req @{ ok = $true }
        }
        default { Set-Reply $req @{ error = 'notfound' } 404 }
    }
}

# Atiende en el hilo de la interfaz los pedidos que dejo el servidor
function Invoke-ApiQueue {
    $req = $null
    while ([ApxServer]::Queue.TryDequeue([ref]$req)) {
        try { Invoke-Api $req }
        catch { $req.Status = 500; $req.Response = (@{ error = $_.Exception.Message } | ConvertTo-Json -Compress) }
        finally { $req.Done.Set() }
    }
}

function Update-Discovery {
    [ApxServer]::Discovery = ([ordered]@{ apagadopro = 1; id = $script:Phones.PcId; name = $script:PcName; port = $ApiPort; version = $AppVersion } | ConvertTo-Json -Compress)
}

function Test-FirewallRule {
    try { return [bool](Get-NetFirewallRule -DisplayName $FwRuleName -ErrorAction Stop) } catch { return $false }
}
# Pide permiso de administrador (UAC) una sola vez para abrir los puertos en redes privadas
function Add-FirewallRule {
    $cmd = "New-NetFirewallRule -DisplayName '$FwRuleName' -Direction Inbound -Action Allow -Protocol TCP -LocalPort $ApiPort -Profile Private,Domain | Out-Null; " +
           "New-NetFirewallRule -DisplayName '$FwRuleName' -Direction Inbound -Action Allow -Protocol UDP -LocalPort $UdpPort -Profile Private,Domain | Out-Null"
    try {
        Start-Process powershell.exe -Verb RunAs -WindowStyle Hidden -Wait -ArgumentList "-NoProfile -ExecutionPolicy Bypass -Command `"$cmd`""
    } catch { return $false }   # el usuario dijo que no
    return (Test-FirewallRule)
}

function Start-Remote {
    Update-Discovery
    if (-not [ApxServer]::Start($ApiPort, $UdpPort)) {
        $LblRemoteErr.Text = (T 'remote_err') -f [ApxServer]::Error
        $LblRemoteErr.Visibility = 'Visible'
        return $false
    }
    $LblRemoteErr.Visibility = 'Collapsed'
    return $true
}
function Stop-Remote { [ApxServer]::Stop(); Stop-Pairing }

function Start-Pairing {
    $script:PairCode = '{0:D4}' -f (Get-Random -Minimum 0 -Maximum 10000)
    $script:PairExpires = (Get-Date).AddMinutes(3)
    $script:PairFails = 0
    $LblCodigo.Text = ($script:PairCode.ToCharArray() -join ' ')
    $PanelCodigo.Visibility = 'Visible'
    Update-PairingUI
}
function Stop-Pairing {
    $script:PairCode = $null
    if ($PanelCodigo) { $PanelCodigo.Visibility = 'Collapsed' }
}
function Update-PairingUI {
    if (-not $script:PairCode) { return }
    $left = $script:PairExpires - (Get-Date)
    if ($left.TotalSeconds -le 0) { Stop-Pairing; return }
    $LblCodigoSub.Text = (T 'pair_sub') -f ('{0}:{1:00}' -f [math]::Floor($left.TotalMinutes), $left.Seconds)
}

function Update-RemoteUI {
    $on = [bool]$script:Cfg.Remote
    $PanelRemote.Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
    $ips = Get-LocalIPs
    $ipTxt = if ($ips.Count) { $ips -join ', ' } else { '?' }
    $LblRemoteInfo.Text = (T 'remote_info') -f $script:PcName, $ipTxt
    $n = @($script:Phones.Devices).Count
    $LblPhones.Text = if ($n) { (T 'phones_n') -f $n } else { T 'phones_none' }
    $BtnDesvincular.IsEnabled = ($n -gt 0)
}

# ---------- Bandeja del sistema ----------
$script:Tray = New-Object System.Windows.Forms.NotifyIcon
$script:Tray.Icon = $script:AppIcon
$script:Tray.Text = 'Apagado Pro'
$script:Tray.Visible = -not $script:ShotMode
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$miOpen   = $menu.Items.Add((T 'tray_open'))
$miPost   = $menu.Items.Add((T 'tray_snooze'))
$miCancel = $menu.Items.Add((T 'tray_cancel'))
[void]$menu.Items.Add('-')
$miExit   = $menu.Items.Add((T 'tray_exit'))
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
function Hide-ToTray([string]$msg = (T 'tray_hidden')) {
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
        Hide-ToTray (T 'tray_hidden_pending')
    } else { Exit-App }
}
function Request-Exit {
    if ($script:State -and ($script:Cfg.Warn -or $script:Cfg.Docker -or $script:Cfg.CloseApps)) {
        $r = [System.Windows.MessageBox]::Show((T 'exit_confirm'), 'Apagado Pro', 'YesNo', 'Warning')
        if ($r -ne 'Yes') { return }
    }
    Exit-App
}
function Exit-App([switch]$Restart) {
    $script:Exiting = $true
    $script:Ticker.Stop()
    try { $script:ApiTimer.Stop(); [ApxServer]::Stop() } catch {}
    try { $script:WarnWin.Close() } catch {}
    $script:Tray.Visible = $false
    $script:Tray.Dispose()
    try { $script:Mutex.ReleaseMutex() } catch {}
    if ($Restart) {
        # se vuelve a abrir (p. ej. al cambiar de idioma); el apagado pendiente se retoma del estado guardado
        Start-Process powershell.exe -ArgumentList "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$PSCommandPath`""
    }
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
    $ScrollAjustes.Visibility = if ($on) { 'Visible' } else { 'Collapsed' }
    if ($on) { $ScrollAjustes.ScrollToTop() }
    $CardConfig.Visibility  = if ($on) { 'Collapsed' } else { 'Visible' }
    $RingBox.Visibility     = if ($on) { 'Collapsed' } else { 'Visible' }
}
$BtnAjustes.Add_Click({ Show-Ajustes ($ScrollAjustes.Visibility -ne 'Visible') })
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

# Telefono
$SwRemote.IsChecked = $script:Cfg.Remote
$SwRemote.Add_Click({
    if ($SwRemote.IsChecked) {
        if (-not (Test-FirewallRule)) {
            if (-not (Add-FirewallRule)) {
                $LblRemoteErr.Text = T 'fw_denied'; $LblRemoteErr.Visibility = 'Visible'
            }
        }
        $script:Cfg.Remote = $true; Save-Config
        if (Start-Remote) { Update-RemoteUI; if (@($script:Phones.Devices).Count -eq 0) { Start-Pairing } }
        Save-Phones   # guarda el id del PC
    } else {
        $script:Cfg.Remote = $false; Save-Config
        Stop-Remote
        $LblRemoteErr.Visibility = 'Collapsed'
    }
    Update-RemoteUI
})
$BtnVincular.Add_Click({ Start-Pairing })
$BtnDesvincular.Add_Click({
    $script:Phones.Devices = @(); Save-Phones; Stop-Pairing; Update-RemoteUI
    Show-Toast (T 'unpaired_all')
})

# Idioma: se guarda y la app se reabre en el idioma nuevo
$LblVersion.Text = "v$AppVersion"
switch ($script:Cfg.Lang) { 'es' { $RbLangEs.IsChecked = $true } 'en' { $RbLangEn.IsChecked = $true } default { $RbLangAuto.IsChecked = $true } }
function Set-Language([string]$code) {
    if ($script:Cfg.Lang -eq $code) { return }
    $script:Cfg.Lang = $code
    Save-Config
    Exit-App -Restart
}
$RbLangAuto.Add_Click({ Set-Language 'auto' })
$RbLangEs.Add_Click({ Set-Language 'es' })
$RbLangEn.Add_Click({ Set-Language 'en' })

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

# Pedidos del telefono: se revisan cada 100 ms
$script:ApiTimer = New-Object System.Windows.Threading.DispatcherTimer
$script:ApiTimer.Interval = [TimeSpan]::FromMilliseconds(100)
$script:ApiTimer.Add_Tick({ Invoke-ApiQueue; Update-PairingUI })
$script:ApiTimer.Start()
if ($script:Cfg.Remote -and -not $script:ShotMode) { [void](Start-Remote) }
Update-RemoteUI

$script:App = New-Object System.Windows.Application
$script:App.ShutdownMode = 'OnExplicitShutdown'
# Un error inesperado no debe cerrar la app: se muestra abajo y se sigue
$script:App.Add_DispatcherUnhandledException({
    param($s, $e)
    $e.Handled = $true
    try { Show-Toast ("Error: " + $e.Exception.Message) '#FF8A8A' } catch {}
})
if ($script:ShotMode) {
    # ---------- Modo capturas (README): estados de ejemplo, sin tocar el apagado real ----------
    if (-not (Test-Path $Screenshots)) { New-Item -ItemType Directory -Path $Screenshots -Force | Out-Null }
    function Save-Shot($win, [string]$name) {
        $el = $win.Content
        $el.UpdateLayout()
        $m = $el.Margin
        $w = [int]($el.ActualWidth + $m.Left + $m.Right); $h = [int]($el.ActualHeight + $m.Top + $m.Bottom)
        $rtb = New-Object System.Windows.Media.Imaging.RenderTargetBitmap ($w * 2), ($h * 2), 192, 192, ([System.Windows.Media.PixelFormats]::Pbgra32)
        $rtb.Render($el)
        $enc = New-Object System.Windows.Media.Imaging.PngBitmapEncoder
        $enc.Frames.Add([System.Windows.Media.Imaging.BitmapFrame]::Create($rtb))
        $fs = [IO.File]::Create((Join-Path $Screenshots "$($script:LangCode)-$name.png")); $enc.Save($fs); $fs.Close()
    }
    $window.Add_ContentRendered({
        $script:ShotStep = 0
        $script:ShotTimer = New-Object System.Windows.Threading.DispatcherTimer
        $script:ShotTimer.Interval = [TimeSpan]::FromMilliseconds(700)
        $script:ShotTimer.Add_Tick({
            $script:ShotStep++
            switch ($script:ShotStep) {
                1 { Set-Duration 90 }
                2 { Save-Shot $window 'main'
                    $script:State = [pscustomobject]@{ Target = (Get-Date).AddMinutes(83).AddSeconds(12); Start = (Get-Date).AddMinutes(-37); Action = 'Apagar' }
                    Reset-Checkpoints; $script:UrgentMode = $null; Update-Display }
                3 { Save-Shot $window 'counting'
                    $script:Cfg.Remote = $true; $SwRemote.IsChecked = $true; Update-RemoteUI
                    Start-Pairing; $script:PairCode = '4821'; $LblCodigo.Text = '4 8 2 1'
                    Show-Ajustes $true }
                4 { Save-Shot $window 'settings'
                    $ScrollAjustes.ScrollToVerticalOffset(($SwRemote.TranslatePoint([System.Windows.Point]::new(0, 0), $CardAjustes)).Y - 40) }
                5 { Save-Shot $window 'phone'; Show-Ajustes $false
                    $script:State = [pscustomobject]@{ Target = (Get-Date).AddSeconds(272); Start = (Get-Date).AddMinutes(-30); Action = 'Apagar' }
                    Reset-Checkpoints; $script:UrgentMode = $null; Update-Display }
                6 { Save-Shot $script:WarnWin 'alert'; Save-Shot $window 'urgent' }
                default { $script:ShotTimer.Stop(); $script:State = $null; Exit-App }
            }
        })
        $script:ShotTimer.Start()
    })
} else {
    $window.Add_ContentRendered({ $window.Topmost = $true; [void]$window.Activate(); $window.Topmost = $false })
}
$window.Show()
[void]$script:App.Run()

