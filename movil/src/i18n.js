// Textos en español e inglés (según el idioma del teléfono).
const es = {
  tagline: 'Controla el apagado de tu PC desde el teléfono',
  paso1: 'En el PC abre Apagado Pro → ⚙ Ajustes → activa “Controlar desde el teléfono”.',
  buscando: 'Buscando tu PC en la red…',
  pcsRed: 'PCs en tu red',
  ninguno: 'No encontré ningún PC. Revisa que estén en la misma red Wi-Fi y que la opción esté activada en el PC.',
  buscarOtraVez: 'Buscar otra vez',
  ipManual: 'Escribir la IP a mano',
  ipPlaceholder: 'Ej. 192.168.1.20',
  conectar: 'Conectar',
  noResponde: 'No responde. Revisa la IP y que Apagado Pro esté abierto en el PC.',
  codigoTitulo: 'Escribe el código',
  codigoSub: 'Aparece en el PC, en Ajustes → Teléfono.',
  codigoMal: 'Código incorrecto. Revísalo en el PC.',
  codigoVencido: 'El código venció. En el PC pulsa “Vincular teléfono” para ver uno nuevo.',
  volver: 'Volver',
  conectado: 'Conectado',
  sinConexion: 'Sin conexión',
  sinConexionTxt: 'No encuentro el PC. ¿Está encendido y con Apagado Pro abierto?',
  reintentar: 'Reintentar',
  desvinculado: 'El PC ya no reconoce este teléfono. Vincúlalo de nuevo.',
  desvincular: 'Desvincular este PC',
  desvincularTxt: 'Para volver a usarlo tendrás que escribir un código nuevo.',
  cancelar: 'Cancelar',
  sinProgramar: 'SIN PROGRAMAR',
  seApagaEn: 'SE APAGARÁ EN',
  seReiniciaEn: 'SE REINICIARÁ EN',
  cerrando: 'CERRANDO PROGRAMAS',
  eligeTiempo: 'Elige un tiempo y pulsa Programar',
  accion: 'Acción', apagar: 'Apagar', reiniciar: 'Reiniciar',
  cuando: 'Cuándo', dentroDe: 'Dentro de…', aLaHora: 'A una hora',
  horas: 'Horas', minutos: 'Minutos', hora: 'Hora',
  programar: 'Programar', reprogramar: 'Reprogramar',
  cancelarApagado: 'Cancelar',
  previewApagar: 'Se apagará {0} · en {1}', previewReiniciar: 'Se reiniciará {0} · en {1}',
  minimo: 'Elige al menos 1 minuto.',
  hoy: 'hoy a las {0}', manana: 'mañana a las {0}', otroDia: '{0} a las {1}',
  okProgramado: 'Listo: {0}.', okPospuesto: 'Pospuesto {0} min.', okCancelado: 'Apagado cancelado.',
  error: 'No se pudo: {0}',
  version: 'Versión {0}',
};
const en = {
  tagline: 'Control your PC shutdown from your phone',
  paso1: 'On the PC open Apagado Pro → ⚙ Settings → turn on “Control from your phone”.',
  buscando: 'Looking for your PC on the network…',
  pcsRed: 'PCs on your network',
  ninguno: "No PC found. Make sure both are on the same Wi-Fi and the option is on in the PC app.",
  buscarOtraVez: 'Search again',
  ipManual: 'Enter the IP manually',
  ipPlaceholder: 'e.g. 192.168.1.20',
  conectar: 'Connect',
  noResponde: 'No answer. Check the IP and that Apagado Pro is open on the PC.',
  codigoTitulo: 'Enter the code',
  codigoSub: 'It shows on the PC, in Settings → Phone.',
  codigoMal: 'Wrong code. Check it on the PC.',
  codigoVencido: 'The code expired. On the PC press “Pair a phone” to get a new one.',
  volver: 'Back',
  conectado: 'Connected',
  sinConexion: 'Offline',
  sinConexionTxt: "Can't find the PC. Is it on, with Apagado Pro open?",
  reintentar: 'Retry',
  desvinculado: "The PC doesn't recognize this phone anymore. Pair it again.",
  desvincular: 'Unpair this PC',
  desvincularTxt: "You'll need a new code to use it again.",
  cancelar: 'Cancel',
  sinProgramar: 'NOT SCHEDULED',
  seApagaEn: 'SHUTTING DOWN IN',
  seReiniciaEn: 'RESTARTING IN',
  cerrando: 'CLOSING APPS',
  eligeTiempo: 'Pick a time and press Schedule',
  accion: 'Action', apagar: 'Shut down', reiniciar: 'Restart',
  cuando: 'When', dentroDe: 'In…', aLaHora: 'At a time',
  horas: 'Hours', minutos: 'Minutes', hora: 'Time',
  programar: 'Schedule', reprogramar: 'Reschedule',
  cancelarApagado: 'Cancel',
  previewApagar: 'Shuts down {0} · in {1}', previewReiniciar: 'Restarts {0} · in {1}',
  minimo: 'Pick at least 1 minute.',
  hoy: 'today at {0}', manana: 'tomorrow at {0}', otroDia: '{0} at {1}',
  okProgramado: 'Done: {0}.', okPospuesto: 'Snoozed {0} min.', okCancelado: 'Shutdown canceled.',
  error: "Couldn't: {0}",
  version: 'Version {0}',
};

// ?lang=es|en fuerza el idioma (lo usan las capturas del README); si no, el del teléfono
const forzado = new URLSearchParams(location.search).get('lang');
export const lang = forzado === 'es' || forzado === 'en' ? forzado
  : (navigator.language || 'es').toLowerCase().startsWith('es') ? 'es' : 'en';
const dict = lang === 'es' ? es : en;

export function t(key, ...args) {
  let s = dict[key] ?? key;
  args.forEach((a, i) => { s = s.replace(`{${i}}`, a); });
  return s;
}

// "hoy a las 23:30" / "mañana a las 7:00" / "sábado 6 de diciembre a las 9:15"
export function cuando(ms) {
  const d = new Date(ms);
  const hora = d.toLocaleTimeString(lang === 'es' ? 'es-ES' : 'en-US', { hour: 'numeric', minute: '2-digit' });
  const hoy = new Date(); hoy.setHours(0, 0, 0, 0);
  const dia = new Date(d); dia.setHours(0, 0, 0, 0);
  const diff = Math.round((dia - hoy) / 86400000);
  if (diff === 0) return t('hoy', hora);
  if (diff === 1) return t('manana', hora);
  const fecha = d.toLocaleDateString(lang === 'es' ? 'es-ES' : 'en-US', { weekday: 'long', day: 'numeric', month: 'long' });
  return t('otroDia', fecha, hora);
}

export function reloj(ms) {
  const s = Math.max(0, Math.floor(ms / 1000));
  const h = Math.floor(s / 3600), m = Math.floor((s % 3600) / 60), x = s % 60;
  const p = (n) => String(n).padStart(2, '0');
  if (h >= 24) return `${Math.floor(h / 24)}d ${p(h % 24)}:${p(m)}:${p(x)}`;
  return `${p(h)}:${p(m)}:${p(x)}`;
}

export function humano(ms) {
  const min = Math.max(0, Math.round(ms / 60000));
  const h = Math.floor(min / 60), m = min % 60;
  return [h ? `${h} h` : '', m || !h ? `${m} min` : ''].filter(Boolean).join(' ');
}

export const capital = (s) => s.charAt(0).toUpperCase() + s.slice(1);
