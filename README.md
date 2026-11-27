<p align="center">
  <img src="assets/icon.svg" width="112" alt="Icono de Apagado Pro">
</p>

<h1 align="center">Apagado Pro</h1>

<p align="center">
  Programador de apagado y reinicio para Windows, con una interfaz moderna.<br>
  Cuenta regresiva en vivo, avisos antes de apagar con opción de posponer, y cierre ordenado<br>
  de tus programas y contenedores de Docker antes de que la PC se apague.
</p>

No necesitas instalar dependencias: es un script de PowerShell con interfaz WPF, y los dos vienen con Windows.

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

1. **Descarga el proyecto.** En esta página: botón verde **Code** → **Download ZIP**, y descomprímelo donde quieras que se quede (por ejemplo en `Documentos\ApagadoPro`). O con git:
   ```powershell
   git clone https://github.com/D13G0ARJ/windows-shutdown-timer.git
   ```
2. **Doble clic en `Instalar.bat`.** Crea el acceso directo **Apagado Pro**, con su ícono, en el **Escritorio** y en el **menú Inicio**, así también lo encuentras al buscarlo en Windows. Además desbloquea los archivos si los bajaste como ZIP.
3. Abre **Apagado Pro** desde el Escritorio o el menú Inicio.

> Si después mueves la carpeta a otro lugar, vuelve a ejecutar `Instalar.bat` para que los accesos directos apunten a la nueva ubicación.

Para quitarlo: doble clic en **`Desinstalar.bat`** (borra los accesos directos) y luego borra la carpeta.

Si ya está abierta, al abrirla otra vez se muestra la ventana existente aunque esté escondida en la bandeja. Nunca se abren dos copias.

**`Cancelar apagado (rapido).bat`** cancela cualquier apagado programado sin abrir la interfaz.

## Archivos

```
ApagadoPro.ps1                  La aplicación (interfaz WPF + lógica)
Instalar.bat                    Crea los accesos directos (Escritorio + menú Inicio)
Desinstalar.bat                 Quita los accesos directos
Abrir Apagado Pro.bat           Abre la app sin instalar nada
Cancelar apagado (rapido).bat   Cancela el apagado al instante
assets/icon.svg                 Ícono original (vectorial)
assets/icon.ico, icon.png       Ícono para Windows, generado desde el SVG
tools/instalar.ps1              Lógica de Instalar/Desinstalar
tools/build-icon.ps1            Regenera icon.ico e icon.png
```

Si modificas el ícono, edita `assets/icon.svg` y su copia en `tools/build-icon.ps1` (usan las mismas rutas), y ejecuta:

```powershell
powershell -ExecutionPolicy Bypass -STA -File tools\build-icon.ps1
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

