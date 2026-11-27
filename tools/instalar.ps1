# Crea (o quita con -Quitar) los accesos directos de Apagado Pro:
#   - Escritorio
#   - Menu Inicio (asi aparece al buscar "Apagado Pro" en Windows)
# Creates (or removes with -Quitar) the Apagado Pro shortcuts: Desktop + Start menu.
param([switch]$Quitar)
$ErrorActionPreference = 'Stop'

$es = [System.Globalization.CultureInfo]::CurrentUICulture.TwoLetterISOLanguageName -eq 'es'
function Msg([string]$esText, [string]$enText) { if ($es) { $esText } else { $enText } }

$root    = Split-Path -Parent $PSScriptRoot
$app     = Join-Path $root 'ApagadoPro.ps1'
$ico     = Join-Path $root 'assets\icon.ico'
$desktop = [Environment]::GetFolderPath('Desktop')
$start   = Join-Path ([Environment]::GetFolderPath('Programs')) 'Apagado Pro.lnk'
$links   = @((Join-Path $desktop 'Apagado Pro.lnk'), $start)

Write-Host ''
Write-Host '  ==========================================' -ForegroundColor DarkCyan
Write-Host '     APAGADO PRO' -ForegroundColor Cyan
Write-Host '  ==========================================' -ForegroundColor DarkCyan
Write-Host ''

if ($Quitar) {
    foreach ($l in $links) {
        if (Test-Path $l) { Remove-Item $l -Force; Write-Host "  [-] $(Msg 'Quitado' 'Removed'): $l" -ForegroundColor Yellow }
    }
    Write-Host ''
    Write-Host "  $(Msg 'Accesos directos eliminados. Ya puedes borrar la carpeta si quieres.' 'Shortcuts removed. You can delete the folder now if you want.')" -ForegroundColor Green
    Write-Host "  $(Msg '(Tus ajustes estan en %LOCALAPPDATA%\ApagadoPro, puedes borrarlos tambien.)' '(Your settings are in %LOCALAPPDATA%\ApagadoPro, you can delete them too.)')" -ForegroundColor DarkGray
    return
}

if (-not (Test-Path $app)) { Write-Host "  [X] $(Msg 'No encuentro ApagadoPro.ps1 en' 'ApagadoPro.ps1 not found in') $root" -ForegroundColor Red; return }

# Archivos descargados de internet (ZIP) vienen marcados como bloqueados
Get-ChildItem -Path $root -Recurse -File | Unblock-File -ErrorAction SilentlyContinue

$ws = New-Object -ComObject WScript.Shell
foreach ($l in $links) {
    $lnk = $ws.CreateShortcut($l)
    $lnk.TargetPath       = "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
    $lnk.Arguments        = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$app`""
    $lnk.WorkingDirectory = $root
    $lnk.IconLocation     = if (Test-Path $ico) { "$ico,0" } else { "$env:windir\System32\shell32.dll,27" }
    $lnk.Description      = Msg 'Programar apagado o reinicio de la PC' 'Schedule a shutdown or restart'
    $lnk.WindowStyle      = 7   # minimizado: evita que se vea la consola un instante
    $lnk.Save()
    Write-Host "  [+] $(Msg 'Creado' 'Created'): $l" -ForegroundColor Green
}

Write-Host ''
Write-Host "  $(Msg 'Listo. Abre "Apagado Pro" desde el Escritorio o buscalo en el menu Inicio.' 'Done. Open "Apagado Pro" from the Desktop or search for it in the Start menu.')" -ForegroundColor Green
Write-Host "  $(Msg 'Si mueves esta carpeta a otro lugar, vuelve a ejecutar Instalar.bat.' 'If you move this folder, run Instalar.bat again.')" -ForegroundColor DarkGray
