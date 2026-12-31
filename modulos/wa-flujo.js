// =====================================================================================================
// VerifyCredit · WhatsApp · Flujo de mensajes por hora y por día (pedido de Somar 30-dic-2026)
// Se abre desde la bandeja de créditos (administrador y gerencia) y desde la de cobro (quien supervisa los números).
// Los números salen de la función wa_flujo de la base: una sola consulta agregada cuando se abre la vista o se cambia
// el período/bandeja. No se actualiza sola, para no sumar carga a la base en hora pico (caída del 29-dic-2026).
// Usa del index: S, rpc, $, esc, ico, ii, dialogo, cbFilaFlechas, calVe, cbbSup, CBB, TZ, hmTxt, fechaDM, fechaDMY,
// diaSemana, fechaDiaDMY; de graficos.js: grMontar, grPaso, grSvg, grBarra, grTextoX, tipChart.
// =====================================================================================================

const WFL = { per:'7d', canal:'creditos', num:'', datos:null, cargando:false, err:null, w:null, seq:0, mapa:'r' };
const WFL_PER = [['hoy','Hoy'], ['ayer','Ayer'], ['7d','Últimos 7 días'], ['30d','Últimos 30 días'], ['mes','Este mes'], ['ant','Mes anterior']];
const WFL_SEM = [[1,'Lun'], [2,'Mar'], [3,'Mié'], [4,'Jue'], [5,'Vie'], [6,'Sáb'], [0,'Dom']];
const wflN = n => Number(n || 0).toLocaleString('es-HN');
const wflN1 = n => n == null ? '—' : (n >= 10 ? Math.round(n) : Math.round(n * 10) / 10).toLocaleString('es-HN');
const wflH = h => `${h % 12 || 12}${h < 12 ? 'a' : 'p'}`;
const wflHora = h => `${hmTxt(h * 60)} a ${hmTxt(h * 60 + 59)}`;
const wflVeCred = () => typeof calVe === 'function' && calVe();
const wflVeCob = () => typeof cbbSup === 'function' && cbbSup();
const wflVe = () => wflVeCred() || wflVeCob();

function wflRango(){
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone:TZ }), d = new Date(hoy + 'T12:00'), f = x => x.toLocaleDateString('en-CA');
  const menos = n => { const a = new Date(d); a.setDate(a.getDate() - n); return f(a); };
  if (WFL.per === 'hoy') return [hoy, hoy];
  if (WFL.per === 'ayer') return [menos(1), menos(1)];
  if (WFL.per === '7d') return [menos(6), hoy];
  if (WFL.per === '30d') return [menos(29), hoy];
  if (WFL.per === 'mes') return [hoy.slice(0, 8) + '01', hoy];
  return [f(new Date(d.getFullYear(), d.getMonth() - 1, 1, 12)), f(new Date(d.getFullYear(), d.getMonth(), 0, 12))];
}
// Días del período hasta hoy (los que ya pasaron o están corriendo)
function wflDias(a, b){
  const hoy = new Date().toLocaleDateString('en-CA', { timeZone:TZ }), out = [], x = new Date(a + 'T12:00'), fin = b < hoy ? b : hoy;
  while (x.toLocaleDateString('en-CA') <= fin){ out.push(x.toLocaleDateString('en-CA')); x.setDate(x.getDate() + 1); }
  return out;
}

function wflAbrir(canal){
  if (!wflVe()) return;
  WFL.canal = canal === 'cobro' ? (wflVeCob() ? 'cobro' : 'creditos') : (wflVeCred() ? 'creditos' : 'cobro');
  WFL.datos = null; WFL.err = null;
  WFL.w = dialogo('<div id="wflC" class="wfl"></div>', { pantalla:'Mensajes de WhatsApp por hora y día' });
  WFL.w.querySelector('.dlg-in')?.classList.add('wfl-in');   // a todo el ancho de la pantalla
  WFL.w.addEventListener('click', e => {
    const p = e.target.closest('[data-wflper]'); if (p){ if (WFL.per !== p.dataset.wflper){ WFL.per = p.dataset.wflper; wflCargar(); } return; }
    const c = e.target.closest('[data-wflcan]'); if (c){ if (WFL.canal !== c.dataset.wflcan){ WFL.canal = c.dataset.wflcan; WFL.num = ''; wflCargar(); } return; }
    const m = e.target.closest('[data-wflmapa]'); if (m){ WFL.mapa = m.dataset.wflmapa; wflPintar(); }
  });
  WFL.w.addEventListener('change', e => { if (e.target.id === 'wflNum'){ WFL.num = e.target.value; wflCargar(); } });
  wflCargar();
}
async function wflCargar(){
  const seq = ++WFL.seq; WFL.cargando = true; wflPintar();
  try {
    const [a, b] = wflRango();
    const d = await rpc('wa_flujo', { p_desde:a, p_hasta:b, p_canal:WFL.canal === 'ambas' ? null : WFL.canal, p_proyecto:WFL.canal === 'cobro' && WFL.num ? WFL.num : null });
    if (seq !== WFL.seq) return;
    WFL.datos = { ...d, desde:a, hasta:b }; WFL.err = null;
  } catch(e){ if (seq !== WFL.seq) return; WFL.err = e.message || String(e); }
  WFL.cargando = false; wflPintar();
}

// Resume las celdas [dia, hora, canal, recibidos, personas, bot]
function wflResumen(D){
  const dias = wflDias(D.desde, D.hasta), porDia = {}, porHora = {}, sem = {};
  dias.forEach(k => porDia[k] = { r:0, p:0, b:0 });
  let r = 0, p = 0, b = 0;
  (D.h || []).forEach(([dia, h, , cr, cp, cb]) => {
    r += cr; p += cp; b += cb;
    const x = porDia[dia] ||= { r:0, p:0, b:0 }; x.r += cr; x.p += cp; x.b += cb;
    const y = porHora[h] ||= { r:0, p:0, b:0 }; y.r += cr; y.p += cp; y.b += cb;
    const w = new Date(dia + 'T12:00').getDay(), z = (sem[w] ||= {})[h] ||= { r:0, e:0 }; z.r += cr; z.e += cp + cb;
  });
  const nDias = Math.max(1, dias.length), cli = {}; (D.d || []).forEach(([k, n]) => cli[k] = n);
  const hs = Object.keys(porHora).map(Number), h0 = Math.min(7, ...hs), h1 = Math.max(19, ...hs);
  const horas = Array.from({ length:h1 - h0 + 1 }, (_, i) => h0 + i);
  const pico = horas.reduce((m, h) => (porHora[h]?.r || 0) > (porHora[m]?.r || 0) ? h : m, horas[0]);
  const diaTop = dias.reduce((m, k) => (porDia[k]?.r || 0) > (porDia[m]?.r || 0) ? k : m, dias[0]);
  const nSem = {}; dias.forEach(k => { const w = new Date(k + 'T12:00').getDay(); nSem[w] = (nSem[w] || 0) + 1; });
  return { dias, porDia, porHora, sem, nSem, r, p, b, nDias, cli, horas, pico, diaTop };
}

function wflPintar(){
  const box = WFL.w?.querySelector('#wflC'); if (!box) return;
  const fila = (id, html) => `<div class="bd-navw cb-fw wfl-fw" id="${id}W"><button type="button" class="bd-f izq" data-f="-1" aria-label="Anterior" hidden>${ico('chevL')}</button><div class="cb-fila" id="${id}">${html}</div><button type="button" class="bd-f der" data-f="1" aria-label="Siguiente" hidden>${ico('chevR')}</button></div>`;
  const chip = (attr, k, t, on) => `<button type="button" class="wfl-ch${on ? ' on' : ''}" ${attr}="${k}" aria-pressed="${on}">${t}</button>`;
  const cans = [...(wflVeCred() ? [['creditos','Créditos']] : []), ...(wflVeCob() ? [['cobro','Cobro']] : []), ...(wflVeCred() && wflVeCob() ? [['ambas','Las dos']] : [])];
  const gest = WFL.canal === 'cobro' && typeof CBB !== 'undefined' && (CBB.gest || []).length > 1 ? CBB.gest : null;
  const top = `<div class="wfl-top">
      ${fila('wflPer', WFL_PER.map(([k, t]) => chip('data-wflper', k, t, WFL.per === k)).join(''))}
      <div class="wfl-top2">${cans.length > 1 ? fila('wflCan', cans.map(([k, t]) => chip('data-wflcan', k, t, WFL.canal === k)).join('')) : ''}
        ${gest ? `<label class="sr" for="wflNum">Gestor</label><select id="wflNum" class="wfl-sel"><option value="">Todos los gestores</option>${gest.map(g => `<option value="${esc(g.proyecto)}"${WFL.num === g.proyecto ? ' selected' : ''}>${esc(g.gestor || 'Sin gestor')} · ${esc(g.numero || 'sin número')}</option>`).join('')}</select>` : ''}
        <span class="wfl-rango small muted">${WFL.datos ? (WFL.datos.desde === WFL.datos.hasta ? esc(fechaDiaDMY(WFL.datos.desde)) : `${esc(fechaDMY(WFL.datos.desde))} al ${esc(fechaDMY(WFL.datos.hasta))}`) : ''}${WFL.cargando && WFL.datos ? ' · actualizando…' : ''}</span>
        ${ii('Cuenta los mensajes de los chats de WhatsApp en hora de Honduras. <b>Recibidos</b>: los que escriben los clientes (u otros números, como empleados). <b>Enviados</b>: los de las personas de la oficina y los del bot. Las notas internas no cuentan. Los números se calculan al abrir esta pantalla o al cambiar el período; no se actualizan solos.', 'Mensajes por hora y día')}</div>
    </div>`;
  const enlazar = () => box.querySelectorAll('.wfl-fw').forEach(w => cbFilaFlechas(w));
  if (WFL.err){ box.innerHTML = top + `<div class="alert warn">${esc(WFL.err)}</div>`; enlazar(); return; }
  if (!WFL.datos){ box.innerHTML = top + '<div class="empty">Cargando…</div>'; enlazar(); return; }
  const R = wflResumen(WFL.datos), varios = R.dias.length > 1, e = R.p + R.b;
  const kpi = (l, v, s, info) => `<div class="kpi"><div class="l">${l}${info || ''}</div><div class="v">${v}</div><div class="s small muted">${s || ''}</div></div>`;
  const kpis = `<div class="kpis wfl-kpis">
    ${kpi('Recibidos', wflN(R.r), `${wflN(WFL.datos.n)} número${WFL.datos.n === 1 ? '' : 's'} distinto${WFL.datos.n === 1 ? '' : 's'}`)}
    ${kpi('Enviados', wflN(e), `${wflN(R.p)} de personas · ${wflN(R.b)} del bot`)}
    ${varios ? kpi('Recibidos por día', wflN1(R.r / R.nDias), `promedio de ${R.nDias} días`) : kpi('Recibidos por hora', wflN1(R.r / Math.max(1, Object.keys(R.porHora).length)), 'promedio de las horas con mensajes')}
    ${kpi('Hora con más mensajes', R.r ? hmTxt(R.pico * 60) : '—', R.r ? (varios ? wflN1((R.porHora[R.pico]?.r || 0) / R.nDias) + ' recibidos por día en esa hora' : wflN(R.porHora[R.pico]?.r || 0) + ' recibidos en esa hora') : '')}
    ${varios ? kpi('Día con más mensajes', R.porDia[R.diaTop]?.r ? esc(fechaDM(R.diaTop)) : '—', R.porDia[R.diaTop]?.r ? `${esc(diaSemana(R.diaTop))} · ${wflN(R.porDia[R.diaTop].r)} recibidos` : '') : ''}
  </div>`;
  const ley = `<span class="wfl-ley"><i style="background:var(--s1)"></i>Recibidos<i style="background:var(--s2)"></i>Enviados</span>`;
  const hora = `<div class="card wfl-card"><div class="wfl-ch-h"><b>Por hora del día</b>${varios ? ii('Cada barra es el total del período en esa hora. Al pasar el mouse o tocar la barra sale el promedio por día.', 'Por hora del día') : ''}${ley}</div>
    <div class="chart" id="wflHora"></div></div>`;
  const dia = varios ? `<div class="card wfl-card"><div class="wfl-ch-h"><b>Por día</b>${ley}</div><div class="chart" id="wflDia"></div></div>` : '';
  const mapa = R.dias.length >= 7 ? wflMapaHTML(R) : '';
  box.innerHTML = top + kpis + (R.r + e ? `<div class="wfl-graf">${hora}${dia}</div>${mapa}` : '<div class="empty">No hubo mensajes en este período.</div>');
  enlazar();
  if (!(R.r + e)) return;
  wflBarras2($('#wflHora'), R.horas.map(h => { const x = R.porHora[h] || { r:0, p:0, b:0 };
    return { l:wflH(h), a:x.r, b:x.p + x.b, tip:`<b>${wflHora(h)}</b><br>Recibidos ${wflN(x.r)}${varios ? ` (${wflN1(x.r / R.nDias)} por día)` : ''}<br>Enviados ${wflN(x.p + x.b)}${varios ? ` (${wflN1((x.p + x.b) / R.nDias)} por día)` : ''}${x.b ? `<br><span class="muted">${wflN(x.b)} del bot</span>` : ''}` }; }), 'Mensajes por hora del día');
  if (varios) wflBarras2($('#wflDia'), R.dias.map(k => { const x = R.porDia[k] || { r:0, p:0, b:0 };
    return { l:fechaDM(k), a:x.r, b:x.p + x.b, tip:`<b>${esc(fechaDiaDMY(k))}</b><br>Recibidos ${wflN(x.r)}${R.cli[k] ? ` de ${wflN(R.cli[k])} número${R.cli[k] === 1 ? '' : 's'}` : ''}<br>Enviados ${wflN(x.p + x.b)}${x.b ? ` (${wflN(x.b)} del bot)` : ''}` }; }), 'Mensajes por día');
}

// Mapa de calor: día de la semana × hora, promedio por día de ese tipo en el período
function wflMapaHTML(R){
  const k = WFL.mapa === 'e' ? 'e' : 'r', val = (w, h) => R.nSem[w] ? ((R.sem[w] || {})[h]?.[k] || 0) / R.nSem[w] : 0;
  const max = Math.max(0.0001, ...WFL_SEM.flatMap(([w]) => R.horas.map(h => val(w, h))));
  const col = k === 'r' ? '--s1' : '--s2';
  const celda = (w, t, h) => { const v = val(w, h), p = v / max;
    return `<td title="${esc(t)} ${esc(wflHora(h))}: ${wflN1(v)} ${k === 'r' ? 'recibidos' : 'enviados'} en promedio" style="${v ? `background:color-mix(in srgb,var(${col}) ${Math.round(8 + p * 82)}%,transparent);${p > .55 ? 'color:#fff;' : ''}` : ''}">${v ? wflN1(v) : ''}</td>`; };
  return `<div class="card wfl-card"><div class="wfl-ch-h"><b>Día de la semana y hora</b>${ii('Promedio de mensajes por día: por ejemplo, la casilla Lun · 9a es el promedio de los lunes de este período entre las 9:00 y las 9:59. Entre más oscura, más mensajes.', 'Día de la semana y hora')}
      <span class="wfl-mch">${[['r','Recibidos'], ['e','Enviados']].map(([x, t]) => `<button type="button" class="wfl-ch${k === x ? ' on' : ''}" data-wflmapa="${x}">${t}</button>`).join('')}</span></div>
    <div class="wfl-mapa"><table><thead><tr><th></th>${R.horas.map(h => `<th>${wflH(h)}</th>`).join('')}</tr></thead><tbody>
      ${WFL_SEM.filter(([w]) => R.nSem[w]).map(([w, t]) => `<tr><th>${t}</th>${R.horas.map(h => celda(w, t, h)).join('')}</tr>`).join('')}
    </tbody></table></div></div>`;
}

// Barras dobles (recibidos y enviados): [{ l, a, b, tip }]
function wflBarras2(el, data, aria){
  if (!el) return;
  grMontar(el, () => {
    const n = data.length, pl = 34, etq = data.map(d => d.l);
    const g = grPaso(el, n, 30, etq, 0, pl), step = g.step, eje = g.eje, W = g.W, x0 = g.ox;
    const pt = 10, plot = 170, H = pt + plot + eje.pb, y0 = pt + plot, bw = Math.max(3, Math.min(20, step / 2 - 3));
    const max = Math.max(1, ...data.flatMap(d => [d.a, d.b])), y = v => pt + plot * (1 - v / max);
    const pts = [];
    let s = grSvg(W, H, aria);
    [...new Set([0, Math.round(max / 2), max])].forEach(t => s += `<line x1="${pl}" x2="${W}" y1="${y(t)}" y2="${y(t)}" stroke="var(--line)"/><text x="${pl - 6}" y="${y(t) + 4}" font-size="11" text-anchor="end" fill="var(--muted)">${wflN(t)}</text>`);
    data.forEach((d, i) => {
      const cx = x0 + step * i + step / 2;
      s += grBarra(cx - bw - 1, y0, y(d.a), bw, 'var(--s1)') + grBarra(cx + 1, y0, y(d.b), bw, 'var(--s2)');
      s += grTextoX(etq[i], cx, y0, eje);
      s += `<rect data-i="${i}" x="${x0 + step * i}" y="0" width="${step}" height="${y0}" fill="transparent"/>`;
      pts.push({ x:cx, y:Math.min(y(d.a), y(d.b)) - 4 });
    });
    s += `</svg><div class="tip hidden"></div>`;
    el.innerHTML = s; tipChart(el, el.querySelectorAll('rect[data-i]'), data, pts);
  });
}
