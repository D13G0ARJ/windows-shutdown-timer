<p align="center">
  <img src="assets/icon.svg" width="104" alt="Ícono de Apagado Pro">
</p>

<h1 align="center">Apagado Pro</h1>

<p align="center">
  Programador de apagado y reinicio para Windows, con una interfaz moderna.<br>
  Cuenta regresiva en vivo, avisos con posponer antes de apagar, y cierre ordenado de tus programas y contenedores de Docker.
</p>

<p align="center">
  <a href="https://github.com/D13G0ARJ/windows-shutdown-timer/releases/latest/download/ApagadoPro.zip"><b>⬇ Descargar para Windows</b></a>
  &nbsp;·&nbsp;
  <a href="https://github.com/D13G0ARJ/windows-shutdown-timer/releases/latest/download/ApagadoPro.apk"><b>📱 App para Android</b></a>
  &nbsp;·&nbsp;
  <a href="README.md">Read in English</a>
</p>

<p align="center">
  <img src="assets/screenshots/es-counting.png" width="300" alt="Cuenta regresiva">
  <img src="assets/screenshots/es-settings.png" width="300" alt="Ajustes">
</p>
<p align="center">
  <img src="assets/screenshots/es-alert.png" width="420" alt="Aviso antes de apagar">
</p>

No necesitas instalar dependencias: es un script de PowerShell con interfaz WPF, y los dos vienen con Windows. No necesita permisos de administrador.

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
| **Una sola copia** | Si ya está abierta, al abrirla otra vez se muestra la ventana existente, aunque esté en la bandeja. |
| **Control desde el teléfono** | App opcional para Android: programa, pospone y cancela desde el teléfono en la misma red Wi-Fi. Más abajo está cómo. |
| **Español / inglés** | Usa el idioma de Windows. Lo puedes cambiar en Ajustes. |
| **Atajos de teclado** | `Enter` programa y `Esc` la manda a la bandeja. |

## Control desde el teléfono (Android)

<p align="center">
  <img src="assets/screenshots/es-phone-app.png" width="260" alt="App de Android">
  <img src="assets/screenshots/es-phone.png" width="300" alt="Código de vinculación en el PC">
</p>

1. En el PC: **⚙ Ajustes → activa “Controlar desde el teléfono”**. Windows pide permiso una sola vez para crear una regla del firewall (solo redes privadas).
2. **[Descarga `ApagadoPro.apk`](https://github.com/D13G0ARJ/windows-shutdown-timer/releases/latest/download/ApagadoPro.apk)** en el teléfono e instálala (Android puede pedirte permitir instalar apps desde el navegador).
3. Abre la app: encuentra el PC en tu Wi-Fi (o escribe su IP). En el PC pulsa **Vincular teléfono** y escribe el código de 4 cifras.

El teléfono y el PC hablan directamente por tu red local (puertos 8790/8791); nada pasa por internet. El código vence a los 3 minutos y cada teléfono vinculado recibe su propia llave, que puedes anular con **Desvincular todos**. Al apagar la opción se cierran los puertos.

## Instalación

1. **[Descarga `ApagadoPro.zip`](https://github.com/D13G0ARJ/windows-shutdown-timer/releases/latest/download/ApagadoPro.zip)** y descomprímelo donde quieras que se quede, por ejemplo en `Documentos\ApagadoPro`.
2. **Doble clic en `Instalar.bat`.** Crea el acceso directo **Apagado Pro**, con su ícono, en el **Escritorio** y en el **menú Inicio**, así también lo encuentras al buscarlo en Windows. Además desbloquea los archivos descargados.
3. Abre **Apagado Pro**.

> Si después mueves la carpeta a otro lugar, vuelve a ejecutar `Instalar.bat` para que los accesos directos apunten a la nueva ubicación.

**Para quitarlo:** doble clic en **`Desinstalar.bat`** (borra los accesos directos) y luego borra la carpeta.

**`Cancelar apagado (rapido).bat`** cancela cualquier apagado programado sin abrir la interfaz.

Requisitos: Windows 10 u 11 con Windows PowerShell 5.1, que viene incluido.

## Cómo funciona

- El apagado lo programa Windows con `shutdown.exe /s` (o `/r`) y `/t <segundos>`. Por eso **sigue programado aunque cierres la app**.
- Para posponer, la app cancela el apagado (`shutdown /a`) y lo vuelve a programar con la nueva hora.
- Windows no permite consultar si hay un apagado pendiente. Por eso la app guarda la hora objetivo en `%LOCALAPPDATA%\ApagadoPro\estado.json` y la descarta si ya pasó o si la PC se reinició después de programarla.
- El aviso y el cierre en orden **los hace la app**, así que tiene que estar abierta, aunque sea minimizada en la bandeja. Si cierras la ventana con un apagado pendiente, la app se queda en la bandeja. Para salir del todo: clic derecho en el icono > **Salir**.

## Notas

- Cuando hay un tiempo de espera, Windows **fuerza el cierre** de las aplicaciones al apagar. Por eso existe el cierre en orden: les da 40 segundos para cerrarse bien antes de eso.
- Los servicios de Windows (MySQL, SQL Server, etc.) los detiene Windows en orden por su cuenta.
- Si cancelas desde fuera con `shutdown -a`, la app no se entera y seguirá mostrando la cuenta regresiva. Usa el botón **Cancelar** o `Cancelar apagado (rapido).bat`, que también borran el estado guardado.
- El aviso aparece encima de ventanas normales y de juegos en *ventana sin bordes*. Los juegos en pantalla completa exclusiva lo pueden tapar.

## Estructura

```
ApagadoPro.ps1                  La aplicación (interfaz WPF + lógica + textos ES/EN)
Instalar.bat / Desinstalar.bat  Crean / quitan los accesos directos
Abrir Apagado Pro.bat           Abre la app sin instalar nada
Cancelar apagado (rapido).bat   Cancela el apagado al instante
assets/icon.svg                 Ícono original (vectorial)
assets/icon.ico, icon.png       Ícono para Windows, generado desde el SVG
assets/screenshots/             Capturas del README (ES y EN)
movil/                          App de Android (Capacitor + React)
tools/instalar.ps1              Lógica de Instalar/Desinstalar
tools/build-icon.ps1            Regenera icon.ico e icon.png
tools/build-android-icons.ps1   Imágenes del ícono de Android
```

### Desarrollo

```powershell
# Regenerar las capturas del README (en este modo nunca se llama a shutdown.exe)
powershell -ExecutionPolicy Bypass -STA -File ApagadoPro.ps1 -Lang es -Screenshots assets\screenshots
powershell -ExecutionPolicy Bypass -STA -File ApagadoPro.ps1 -Lang en -Screenshots assets\screenshots

# Regenerar el ícono después de editar assets/icon.svg (y su copia en tools/build-icon.ps1)
powershell -ExecutionPolicy Bypass -STA -File tools\build-icon.ps1
```

App de Android (necesita Node.js y Android Studio):

```powershell
cd movil
npm install
npm run android          # compila la parte web y la copia a android/
cd android; .\gradlew assembleRelease
```

Para agregar otro idioma, copia el bloque `es` o `en` de `$script:Strings` dentro de `ApagadoPro.ps1` y tradúcelo.

## Licencia

[MIT](LICENSE)
