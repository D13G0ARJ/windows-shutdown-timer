# Crea (o quita con -Quitar) los accesos directos de Apagado Pro:
#   - Escritorio
#   - Menu Inicio (asi aparece al buscar "Apagado Pro" en Windows)
param([switch]$Quitar)
$ErrorActionPreference = 'Stop'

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
        if (Test-Path $l) { Remove-Item $l -Force; Write-Host "  [-] Quitado: $l" -ForegroundColor Yellow }
    }
    Write-Host ''
    Write-Host '  Accesos directos eliminados. Ya puedes borrar la carpeta si quieres.' -ForegroundColor Green
    Write-Host '  (Tus ajustes estan en %LOCALAPPDATA%\ApagadoPro, puedes borrarlos tambien.)' -ForegroundColor DarkGray
    return
}

if (-not (Test-Path $app)) { Write-Host "  [X] No encuentro ApagadoPro.ps1 en $root" -ForegroundColor Red; return }

# Archivos descargados de internet (ZIP) vienen marcados como bloqueados
Get-ChildItem -Path $root -Recurse -File | Unblock-File -ErrorAction SilentlyContinue

$ws = New-Object -ComObject WScript.Shell
foreach ($l in $links) {
    $lnk = $ws.CreateShortcut($l)
    $lnk.TargetPath       = "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
    $lnk.Arguments        = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$app`""
    $lnk.WorkingDirectory = $root
    $lnk.IconLocation     = if (Test-Path $ico) { "$ico,0" } else { "$env:windir\System32\shell32.dll,27" }
    $lnk.Description      = 'Programar apagado o reinicio de la PC'
    $lnk.WindowStyle      = 7   # minimizado: evita que se vea la consola un instante
    $lnk.Save()
    Write-Host "  [+] Creado: $l" -ForegroundColor Green
}

Write-Host ''
Write-Host '  Listo. Abre "Apagado Pro" desde el Escritorio o buscalo en el menu Inicio.' -ForegroundColor Green
Write-Host '  Si mueves esta carpeta a otro lugar, vuelve a ejecutar Instalar.bat.' -ForegroundColor DarkGray
