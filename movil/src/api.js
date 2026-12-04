// Comunicación con Apagado Pro en el PC (HTTP en la red local, puerto 8790).
import { Capacitor, registerPlugin } from '@capacitor/core';
import { Haptics, ImpactStyle } from '@capacitor/haptics';

const Nativo = registerPlugin('ApagadoPro');
export const esNativo = Capacitor.isNativePlatform();

const CLAVE = 'apagadopro.pc';
export function pcGuardado() {
  try { return JSON.parse(localStorage.getItem(CLAVE)); } catch { return null; }
}
export function guardarPc(pc) {
  if (pc) localStorage.setItem(CLAVE, JSON.stringify(pc)); else localStorage.removeItem(CLAVE);
}

async function pedir(pc, metodo, ruta, cuerpo, ms = 4500) {
  const ctl = new AbortController();
  const reloj = setTimeout(() => ctl.abort(), ms);
  try {
    const r = await fetch(`http://${pc.host}:${pc.port || 8790}${ruta}`, {
      method: metodo,
      headers: { 'Content-Type': 'application/json', ...(pc.token ? { 'X-Token': pc.token } : {}) },
      body: cuerpo ? JSON.stringify(cuerpo) : undefined,
      signal: ctl.signal,
    });
    const j = await r.json().catch(() => ({}));
    if (!r.ok) { const e = new Error(j.error || `HTTP ${r.status}`); e.status = r.status; e.code = j.error; throw e; }
    return j;
  } finally { clearTimeout(reloj); }
}

export const api = {
  hola: (pc) => pedir(pc, 'GET', '/api/hello', null, 2500),
  vincular: (pc, code, device) => pedir(pc, 'POST', '/api/pair', { code, device }),
  estado: (pc) => pedir(pc, 'GET', '/api/status'),
  programar: (pc, datos) => pedir(pc, 'POST', '/api/schedule', datos),
  posponer: (pc, minutes) => pedir(pc, 'POST', '/api/snooze', { minutes }),
  cancelar: (pc) => pedir(pc, 'POST', '/api/cancel'),
  desvincular: (pc) => pedir(pc, 'POST', '/api/unpair'),
};

// Busca PCs con Apagado Pro en la red (difusión UDP desde el plugin nativo).
export async function descubrir(ms = 1500) {
  if (!esNativo) return [];
  try { return (await Nativo.discover({ timeout: ms })).pcs || []; } catch { return []; }
}

export async function nombreTelefono() {
  if (!esNativo) return 'Navegador';
  try { return (await Nativo.deviceName()).name || 'Android'; } catch { return 'Android'; }
}

export function vibrar(fuerte = false) {
  if (esNativo) Haptics.impact({ style: fuerte ? ImpactStyle.Medium : ImpactStyle.Light }).catch(() => {});
}
