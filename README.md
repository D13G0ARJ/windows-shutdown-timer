# ⏻ Apagado Pro

Programador de apagado y reinicio para Windows, con una interfaz moderna. Cuenta regresiva en vivo, avisos antes de apagar con opción de posponer, y cierre ordenado de tus programas y contenedores de Docker antes de que la PC se apague.

No hay que instalar nada: es un solo script de PowerShell que usa WPF, y los dos vienen con Windows.

---

## Funciones

| | |
|---|---|
| **Cuenta regresiva en vivo** | Un anillo que se va vaciando, con el tiempo restante (`01:23:45`) y la hora exacta del apagado. En los últimos 5 minutos el anillo pasa a naranja/rojo. |
| **Apagar o reiniciar** | Se elige con un selector. |
| **Dentro de X tiempo** | Horas y minutos con botones − / + (si los mantienes presionados avanzan rápido), con la rueda del mouse o escribiendo. Atajos: 15m, 30m, 1h, 1h 30, 2h y 3h. |
| **A una hora exacta** | Por ejemplo `23:30`. Si esa hora ya pasó, se programa para mañana. |
| **Aviso antes de apagar** | A los 5 minutos y a 1 minuto aparece una ventana encima de todo, con **+15 min**, **+30 min** y **Cancelar**. Puede sonar o no. |
| **Cierre en orden** | 40 segundos antes del apagado: detiene los contenedores de Docker (`docker stop`) y cierra cada ventana como si pulsaras su X. Así VS Code, los navegadores, Slack y otros guardan su estado. |
| **Bandeja del sistema** | Si pasas el mouse por el icono, ves el tiempo restante. Con clic derecho: Abrir, Posponer 15 min, Cancelar y Salir. |
| **Recuerda el apagado** | Si cierras y vuelves a abrir la app, sigue mostrando la cuenta regresiva. |
| **Atajos de teclado** | `Enter` programa y `Esc` la manda a la bandeja. |

## Requisitos

- Windows 10 u 11
- Windows PowerShell 5.1 (viene incluido)
- No necesita permisos de administrador

## Instalación y uso

1. Descarga o clona el repositorio:
   ```powershell
   git clone https://github.com/D13G0ARJ/windows-shutdown-timer.git
   ```
2. Doble clic en **`Abrir Apagado Pro.bat`**.

Para tener un acceso directo en el Escritorio con el icono de encendido, ejecuta esto una vez en PowerShell desde la carpeta del proyecto:

```powershell
$ws  = New-Object -ComObject WScript.Shell
$lnk = $ws.CreateShortcut("$env:USERPROFILE\Desktop\Apagado Pro.lnk")
$lnk.TargetPath   = "$env:windir\System32\WindowsPowerShell\v1.0\powershell.exe"
$lnk.Arguments    = "-NoProfile -ExecutionPolicy Bypass -STA -WindowStyle Hidden -File `"$PWD\ApagadoPro.ps1`""
$lnk.IconLocation = "$env:windir\System32\shell32.dll,27"
$lnk.WindowStyle  = 7
$lnk.Save()
```

**`Cancelar apagado (rapido).bat`** cancela cualquier apagado programado sin abrir la interfaz.

## Archivos

```
ApagadoPro.ps1                  La aplicación (interfaz WPF + lógica)
Abrir Apagado Pro.bat           Lanzador (abre la app sin ventana de consola)
Cancelar apagado (rapido).bat   Cancela el apagado al instante
```

La app guarda sus datos en `%LOCALAPPDATA%\ApagadoPro\`:

- `estado.json`: el apagado pendiente (hora objetivo, hora de inicio, acción)
- `ajustes.json`: tus preferencias (avisos, sonido, Docker, cierre de programas)

## Cómo funciona

- El apagado lo programa Windows con `shutdown.exe /s` (o `/r`) y `/t <segundos>`. Por eso **sigue programado aunque cierres la app**.
- Para posponer, la app cancela el apagado (`shutdown /a`) y lo vuelve a programar con la nueva hora.
- Windows no permite consultar si hay un apagado pendiente. Por eso la app guarda la hora objetivo en `estado.json` y la descarta si ya pasó o si la PC se reinició después de programarla.
- El aviso y el cierre en orden **los hace la app**, así que tiene que estar abierta, aunque sea minimizada en la bandeja. Si cierras la ventana con un apagado pendiente, la app se queda en la bandeja. Para salir del todo: clic derecho en el icono > **Salir**.

## Notas

- Cuando hay un tiempo de espera, Windows **fuerza el cierre** de las aplicaciones al apagar. Por eso existe el cierre en orden: les da 40 segundos para cerrarse bien antes de eso.
- Los servicios de Windows (MySQL, SQL Server, etc.) los detiene Windows en orden por su cuenta al apagar.
- Si cancelas desde fuera con `shutdown -a`, la app no se entera y seguirá mostrando la cuenta regresiva. Usa el botón **Cancelar** o `Cancelar apagado (rapido).bat`, que también borran el estado guardado.
- El aviso aparece encima de ventanas normales y de juegos en *ventana sin bordes*. Los juegos en pantalla completa exclusiva lo pueden tapar.

## Licencia

MIT

