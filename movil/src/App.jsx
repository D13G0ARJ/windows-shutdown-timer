import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { App as CapApp } from '@capacitor/app';
import {
  Power, RotateCw, Monitor, RefreshCw, ChevronLeft, X, MoreVertical, Clock, Wifi, WifiOff, Minus, Plus, Timer, Link2Off,
} from 'lucide-react';
import { api, descubrir, guardarPc, nombreTelefono, pcGuardado, vibrar } from './api';
import { t, cuando, reloj, humano, capital } from './i18n';

export default function App() {
  const [pc, setPc] = useState(pcGuardado);
  const [aviso, setAviso] = useState(null);

  const salir = useCallback((motivo) => {
    guardarPc(null); setPc(null);
    if (motivo) setAviso(motivo);
  }, []);

  return pc
    ? <Principal pc={pc} setPc={(p) => { guardarPc(p); setPc(p); }} salir={salir} />
    : <Conectar alVincular={(p) => { guardarPc(p); setPc(p); setAviso(null); }} aviso={aviso} />;
}

/* ------------------------------------------------------------------ */
/*  Conectar y vincular                                                 */
/* ------------------------------------------------------------------ */
function Conectar({ alVincular, aviso }) {
  const [pcs, setPcs] = useState([]);
  const [buscando, setBuscando] = useState(true);
  const [elegido, setElegido] = useState(null);
  const [manual, setManual] = useState(false);
  const [ip, setIp] = useState('');
  const [error, setError] = useState(aviso || '');

  const buscar = useCallback(async () => {
    setBuscando(true);
    const r = await descubrir(1600);
    setPcs(r); setBuscando(false);
  }, []);
  useEffect(() => { buscar(); }, [buscar]);

  useEffect(() => {
    const h = CapApp.addListener('backButton', () => {
      if (elegido) setElegido(null); else if (manual) setManual(false); else CapApp.minimizeApp();
    });
    return () => { h.then((x) => x.remove()); };
  }, [elegido, manual]);

  const probarIp = async () => {
    const host = ip.trim();
    if (!host) return;
    setError('');
    try {
      const h = await api.hola({ host, port: 8790 });
      setElegido({ host, port: 8790, id: h.id, name: h.name });
    } catch { setError(t('noResponde')); }
  };

  if (elegido) return <Codigo pc={elegido} volver={() => setElegido(null)} alVincular={alVincular} />;

  return (
    <main className="pantalla conectar">
      <header className="marca">
        <img src="/icon.svg" alt="" width="64" height="64" />
        <h1>Apagado Pro</h1>
        <p>{t('tagline')}</p>
      </header>

      <div className="tarjeta paso">
        <span className="num">1</span>
        <p>{t('paso1')}</p>
      </div>

      <section className="tarjeta">
        <div className="titulo-fila">
          <h2>{t('pcsRed')}</h2>
          <button className="icono" onClick={() => { vibrar(); buscar(); }} aria-label={t('buscarOtraVez')}>
            <RefreshCw size={18} className={buscando ? 'gira' : ''} />
          </button>
        </div>
        {buscando && pcs.length === 0 && <p className="tenue">{t('buscando')}</p>}
        {!buscando && pcs.length === 0 && <p className="tenue">{t('ninguno')}</p>}
        <ul className="lista">
          {pcs.map((p) => (
            <li key={p.id + p.host}>
              <button onClick={() => { vibrar(); setError(''); setElegido(p); }}>
                <Monitor size={22} />
                <span><b>{p.name}</b><small>{p.host}</small></span>
              </button>
            </li>
          ))}
        </ul>
      </section>

      {manual ? (
        <section className="tarjeta">
          <h2>{t('ipManual')}</h2>
          <div className="fila-ip">
            <input inputMode="decimal" placeholder={t('ipPlaceholder')} value={ip}
              onChange={(e) => setIp(e.target.value)} onKeyDown={(e) => e.key === 'Enter' && probarIp()} autoFocus />
            <button className="secundario" onClick={probarIp}>{t('conectar')}</button>
          </div>
        </section>
      ) : (
        <button className="enlace" onClick={() => setManual(true)}>{t('ipManual')}</button>
      )}

      {error && <p className="error">{error}</p>}
    </main>
  );
}

function Codigo({ pc, volver, alVincular }) {
  const [codigo, setCodigo] = useState('');
  const [error, setError] = useState('');
  const [enviando, setEnviando] = useState(false);
  const ref = useRef(null);

  const enviar = async (c) => {
    setEnviando(true); setError('');
    try {
      const r = await api.vincular(pc, c, await nombreTelefono());
      vibrar(true);
      alVincular({ host: pc.host, port: pc.port || 8790, id: r.id, name: r.name, token: r.token });
    } catch (e) {
      setError(e.code === 'badcode' ? t('codigoMal') : e.code === 'nocode' ? t('codigoVencido') : t('noResponde'));
      setCodigo(''); ref.current?.focus();
    } finally { setEnviando(false); }
  };

  return (
    <main className="pantalla codigo">
      <button className="atras" onClick={volver}><ChevronLeft size={20} />{t('volver')}</button>
      <div className="codigo-centro">
        <Monitor size={34} className="acento" />
        <h1>{t('codigoTitulo')}</h1>
        <p className="tenue">{t('codigoSub')}</p>
        <p className="pc-nombre">{pc.name} · {pc.host}</p>
        <label className="casillas" onClick={() => ref.current?.focus()}>
          {[0, 1, 2, 3].map((i) => (
            <span key={i} className={i === codigo.length ? 'activa' : ''}>{codigo[i] || ''}</span>
          ))}
          <input ref={ref} value={codigo} inputMode="numeric" autoFocus maxLength={4} disabled={enviando}
            aria-label={t('codigoTitulo')}
            onChange={(e) => {
              const v = e.target.value.replace(/\D/g, '').slice(0, 4);
              setCodigo(v); vibrar();
              if (v.length === 4) enviar(v);
            }} />
        </label>
        {error && <p className="error">{error}</p>}
      </div>
    </main>
  );
}

/* ------------------------------------------------------------------ */
/*  Pantalla principal                                                  */
/* ------------------------------------------------------------------ */
const CHIPS = [15, 30, 60, 90, 120, 180];

function Principal({ pc, setPc, salir }) {
  const [estado, setEstado] = useState(null);
  const [offset, setOffset] = useState(0);         // reloj del PC - reloj del teléfono
  const [online, setOnline] = useState(true);
  const [ahora, setAhora] = useState(Date.now());
  const [accion, setAccion] = useState('shutdown');
  const [modo, setModo] = useState('in');
  const [mins, setMins] = useState(60);
  const [hora, setHora] = useState(() => {
    const d = new Date(Date.now() + 3600e3); d.setMinutes(Math.ceil(d.getMinutes() / 5) * 5, 0, 0);
    return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`;
  });
  const [ocupado, setOcupado] = useState(false);
  const [toast, setToast] = useState(null);
  const [menu, setMenu] = useState(false);
  const fallos = useRef(0);

  const mostrar = (texto, tipo = 'ok') => {
    setToast({ texto, tipo, id: Date.now() });
  };
  useEffect(() => { if (!toast) return; const h = setTimeout(() => setToast(null), 3200); return () => clearTimeout(h); }, [toast]);

  const aplicar = useCallback((s) => {
    setEstado(s); setOffset(s.now - Date.now()); setOnline(true); fallos.current = 0;
    if (s.pending && s.action) setAccion(s.action);
  }, []);

  // Si el PC cambió de IP, lo vuelve a encontrar por su id
  const reencontrar = useCallback(async () => {
    const r = await descubrir(1500);
    const mismo = r.find((p) => p.id === pc.id);
    if (mismo && mismo.host !== pc.host) { setPc({ ...pc, host: mismo.host, port: mismo.port }); return true; }
    return false;
  }, [pc, setPc]);

  const refrescar = useCallback(async () => {
    try { aplicar(await api.estado(pc)); }
    catch (e) {
      if (e.status === 401) { salir(t('desvinculado')); return; }
      fallos.current++;
      if (fallos.current >= 2) setOnline(false);
      if (fallos.current === 2 || fallos.current % 6 === 0) reencontrar();
    }
  }, [pc, aplicar, salir, reencontrar]);

  useEffect(() => {
    refrescar();
    let h = setInterval(refrescar, 2500);
    const vis = () => { clearInterval(h); if (!document.hidden) { refrescar(); h = setInterval(refrescar, 2500); } };
    document.addEventListener('visibilitychange', vis);
    return () => { clearInterval(h); document.removeEventListener('visibilitychange', vis); };
  }, [refrescar]);

  useEffect(() => { const h = setInterval(() => setAhora(Date.now()), 250); return () => clearInterval(h); }, []);

  useEffect(() => {
    const h = CapApp.addListener('backButton', () => { if (menu) setMenu(false); else CapApp.minimizeApp(); });
    return () => { h.then((x) => x.remove()); };
  }, [menu]);

  const ahoraPc = ahora + offset;
  const pendiente = estado?.pending && estado.target > ahoraPc;
  const resta = pendiente ? estado.target - ahoraPc : 0;
  const total = pendiente ? Math.max(1, estado.target - estado.start) : 1;
  const urgente = pendiente && resta <= 300000;

  const objetivo = useMemo(() => {
    const base = ahoraPc;
    if (modo === 'in') return mins >= 1 ? base + mins * 60000 : null;
    const [h, m] = hora.split(':').map(Number);
    if (Number.isNaN(h)) return null;
    const d = new Date(base); d.setHours(h, m, 0, 0);
    if (d.getTime() <= base + 30000) d.setDate(d.getDate() + 1);
    return d.getTime();
  }, [modo, mins, hora, Math.floor(ahoraPc / 15000)]); // eslint-disable-line

  const ejecutar = async (fn, okTexto) => {
    if (ocupado) return;
    setOcupado(true); vibrar(true);
    try { aplicar(await fn()); if (okTexto) mostrar(typeof okTexto === 'function' ? okTexto() : okTexto); }
    catch (e) {
      if (e.status === 401) salir(t('desvinculado'));
      else mostrar(t('error', e.code || e.message), 'mal');
    } finally { setOcupado(false); }
  };

  const programar = () => {
    if (!objetivo) return;
    const datos = modo === 'in' ? { action: accion, minutes: mins } : { action: accion, at: hora };
    ejecutar(() => api.programar(pc, datos), () => t('okProgramado', cuando(objetivo)));
  };

  const desvincular = async () => {
    try { await api.desvincular(pc); } catch {}
    salir();
  };

  let etiqueta = t('sinProgramar');
  if (pendiente) etiqueta = estado.closing ? t('cerrando') : estado.action === 'restart' ? t('seReiniciaEn') : t('seApagaEn');

  return (
    <main className="pantalla principal">
      <header className="barra">
        <div className="pc">
          <img src="/icon.svg" alt="" width="30" height="30" />
          <div>
            <b>{estado?.name || pc.name}</b>
            <small className={online ? 'en-linea' : 'fuera'}>
              {online ? <Wifi size={12} /> : <WifiOff size={12} />}{online ? t('conectado') : t('sinConexion')}
            </small>
          </div>
        </div>
        <button className="icono" onClick={() => setMenu(true)} aria-label="Menú"><MoreVertical size={20} /></button>
      </header>

      {!online && (
        <div className="banner">
          <WifiOff size={18} />
          <span>{t('sinConexionTxt')}</span>
          <button onClick={() => { vibrar(); fallos.current = 1; refrescar(); reencontrar(); }}>{t('reintentar')}</button>
        </div>
      )}

      <Anillo
        fraccion={pendiente ? resta / total : 0}
        urgente={urgente}
        etiqueta={etiqueta}
        activo={pendiente}
        tiempo={pendiente ? reloj(resta) : modo === 'in' ? reloj(mins * 60000) : objetivo ? reloj(objetivo - ahoraPc + 999) : '00:00:00'}
        sub={pendiente ? capital(cuando(estado.target)) : t('eligeTiempo')}
      />

      {pendiente && (
        <div className="acciones-rapidas">
          <button onClick={() => ejecutar(() => api.posponer(pc, 15), t('okPospuesto', 15))} disabled={ocupado || !online}>+15 min</button>
          <button onClick={() => ejecutar(() => api.posponer(pc, 30), t('okPospuesto', 30))} disabled={ocupado || !online}>+30 min</button>
          <button className="peligro" onClick={() => ejecutar(() => api.cancelar(pc), t('okCancelado'))} disabled={ocupado || !online}>
            <X size={17} />{t('cancelarApagado')}
          </button>
        </div>
      )}

      <section className="tarjeta config">
        <h3>{t('accion')}</h3>
        <div className="segmento">
          <button className={accion === 'shutdown' ? 'on' : ''} onClick={() => { vibrar(); setAccion('shutdown'); }}><Power size={16} />{t('apagar')}</button>
          <button className={accion === 'restart' ? 'on' : ''} onClick={() => { vibrar(); setAccion('restart'); }}><RotateCw size={16} />{t('reiniciar')}</button>
        </div>

        <h3>{t('cuando')}</h3>
        <div className="segmento">
          <button className={modo === 'in' ? 'on' : ''} onClick={() => { vibrar(); setModo('in'); }}>{t('dentroDe')}</button>
          <button className={modo === 'at' ? 'on' : ''} onClick={() => { vibrar(); setModo('at'); }}>{t('aLaHora')}</button>
        </div>

        {modo === 'in' ? (
          <>
            <div className="pasos">
              <Paso etiqueta={t('horas')} valor={Math.floor(mins / 60)}
                menos={() => setMins((v) => Math.max(0, v - 60))} mas={() => setMins((v) => Math.min(999 * 60, v + 60))} />
              <Paso etiqueta={t('minutos')} valor={String(mins % 60).padStart(2, '0')}
                menos={() => setMins((v) => Math.max(0, Math.ceil(v / 5) * 5 - 5))} mas={() => setMins((v) => Math.floor(v / 5) * 5 + 5)} />
            </div>
            <div className="chips">
              {CHIPS.map((c) => (
                <button key={c} className={mins === c ? 'on' : ''} onClick={() => { vibrar(); setMins(c); }}>
                  {c < 60 ? `${c}m` : c % 60 ? `${Math.floor(c / 60)}h${c % 60}` : `${c / 60}h`}
                </button>
              ))}
            </div>
          </>
        ) : (
          <label className="hora">
            <Clock size={20} />
            <input type="time" value={hora} onChange={(e) => setHora(e.target.value)} aria-label={t('hora')} />
          </label>
        )}

        <p className="vista-previa">
          <Timer size={15} />
          {objetivo
            ? t(accion === 'restart' ? 'previewReiniciar' : 'previewApagar', cuando(objetivo), humano(objetivo - ahoraPc + 30000))
            : t('minimo')}
        </p>
      </section>

      <button className="principal-btn" onClick={programar} disabled={!objetivo || ocupado || !online}>
        <Timer size={19} />{pendiente ? t('reprogramar') : t('programar')}
      </button>

      <p className="version">{t('version', __APP_VERSION__)}{estado?.version ? ` · PC ${estado.version}` : ''}</p>

      {toast && <div key={toast.id} className={`toast ${toast.tipo}`}>{toast.texto}</div>}

      {menu && (
        <div className="hoja-fondo" onClick={() => setMenu(false)}>
          <div className="hoja" onClick={(e) => e.stopPropagation()}>
            <div className="agarre" />
            <p className="hoja-pc"><Monitor size={18} />{estado?.name || pc.name} · {pc.host}</p>
            <button className="peligro ancho" onClick={desvincular}><Link2Off size={18} />{t('desvincular')}</button>
            <small className="tenue">{t('desvincularTxt')}</small>
            <button className="secundario ancho" onClick={() => setMenu(false)}>{t('cancelar')}</button>
          </div>
        </div>
      )}
    </main>
  );
}

function Paso({ etiqueta, valor, menos, mas }) {
  const repetir = useRef(null);
  const empezar = (fn) => { vibrar(); fn(); repetir.current = setTimeout(function r() { fn(); repetir.current = setTimeout(r, 80); }, 380); };
  const parar = () => clearTimeout(repetir.current);
  const props = (fn) => ({ onPointerDown: () => empezar(fn), onPointerUp: parar, onPointerLeave: parar, onPointerCancel: parar });
  return (
    <div className="paso-num">
      <small>{etiqueta}</small>
      <div>
        <button {...props(menos)} aria-label="−"><Minus size={18} /></button>
        <b>{valor}</b>
        <button {...props(mas)} aria-label="+"><Plus size={18} /></button>
      </div>
    </div>
  );
}

function Anillo({ fraccion, urgente, etiqueta, tiempo, sub, activo }) {
  const r = 118, c = 2 * Math.PI * r;
  const f = Math.max(0, Math.min(1, fraccion));
  return (
    <div className={`anillo ${urgente ? 'urgente' : ''} ${activo ? 'activo' : ''}`}>
      <svg viewBox="0 0 260 260" aria-hidden="true">
        <defs>
          <linearGradient id="g-normal" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0" stopColor="#7C5CFF" /><stop offset="1" stopColor="#2FB5FF" />
          </linearGradient>
          <linearGradient id="g-urgente" x1="0" y1="0" x2="1" y2="1">
            <stop offset="0" stopColor="#FF8A3D" /><stop offset="1" stopColor="#FF4D6D" />
          </linearGradient>
        </defs>
        <circle cx="130" cy="130" r={r} className="pista" />
        <circle cx="130" cy="130" r="96" className="centro" />
        {f > 0.001 && (
          <circle cx="130" cy="130" r={r} className="arco" stroke={`url(#${urgente ? 'g-urgente' : 'g-normal'})`}
            strokeDasharray={`${c * f} ${c}`} transform="rotate(-90 130 130)" />
        )}
      </svg>
      <div className="anillo-texto">
        <span className="estado"><i />{etiqueta}</span>
        <b>{tiempo}</b>
        <small>{sub}</small>
      </div>
    </div>
  );
}
