// =====================================================================================================
// VerifyCredit · Gráficos comunes (barras, línea, colocado contra meta, creadas/desembolsadas por día)
// Se dibujan a escala 1:1 con el ancho real de la pantalla para que el texto siempre mida 11-12 px.
// Reglas para que todas las etiquetas se lean:
//   - Nunca se esconden etiquetas: si no caben, el gráfico se hace más ancho y se desplaza de lado.
//   - Las etiquetas del eje que son largas se inclinan; los valores que no caben se alternan en dos alturas.
//   - La ventanita de detalle se coloca sobre la barra tocada, sin salirse del gráfico, y se cierra al tocar fuera.
// Usa del index: esc.
// =====================================================================================================

const GR = { ctx: null, fuente: '' };
// Ancho real del texto (canvas con la fuente de la app)
function grTxtW(t, fs = 11, peso = 400){
  if (!GR.ctx){ GR.ctx = document.createElement('canvas').getContext('2d');
    GR.fuente = (getComputedStyle(document.body).fontFamily || 'Inter, system-ui, sans-serif'); }
  GR.ctx.font = `${peso} ${fs}px ${GR.fuente}`;
  return Math.ceil(GR.ctx.measureText(String(t ?? '')).width);
}
// Ancho disponible del contenedor
const grAncho = el => Math.max(260, Math.floor(el.clientWidth || el.parentElement?.clientWidth || 340));
// Vuelve a dibujar cuando cambia el ancho (giro del celular, ventana más chica)
const GR_RO = typeof ResizeObserver === 'function' ? new ResizeObserver(es => es.forEach(e => {
  const el = e.target, w = Math.round(e.contentRect.width);
  if (el._grDibujar && el.isConnected && Math.abs(w - (el._grW || 0)) > 8) el._grDibujar();
})) : null;
function grMontar(el, dibujar){
  el._grDibujar = () => { el._grW = grAncho(el); dibujar(); };
  el._grDibujar();
  if (GR_RO && !el._grObs){ el._grObs = true; GR_RO.observe(el); }
}

// Eje X: decide si las etiquetas van rectas o inclinadas y cuánto espacio piden abajo
function grEjeX(etqs, step){
  const lw = Math.max(0, ...etqs.map(t => grTxtW(t)));
  if (lw <= step - 6) return { rot: false, pb: 24, lw };
  const lwc = Math.min(lw, 110);                       // las muy largas se recortan con "…"
  return { rot: true, pb: Math.ceil(16 + lwc * 0.64 + 6), lw: lwc };
}
function grRecorta(t, max){
  t = String(t ?? ''); if (grTxtW(t) <= max) return t;
  while (t.length > 1 && grTxtW(t + '…') > max) t = t.slice(0, -1);
  return t + '…';
}
function grTextoX(t, cx, y0, eje){
  if (!eje.rot) return `<text x="${cx}" y="${y0 + 16}" font-size="11" text-anchor="middle" fill="var(--muted)">${esc(t)}</text>`;
  return `<text transform="translate(${cx + 4},${y0 + 12}) rotate(-40)" font-size="11" text-anchor="end" fill="var(--muted)">${esc(grRecorta(t, eje.lw))}</text>`;
}
// Márgenes para que la primera etiqueta inclinada y los valores de las orillas no se corten
function grMargen(step, eje, vw){
  const izq = Math.max(0, eje.rot ? Math.ceil(eje.lw * 0.77) - step / 2 + 6 : 0, vw / 2 - step / 2 + 3);
  return { izq: Math.ceil(izq), der: Math.ceil(Math.max(0, vw / 2 - step / 2 + 3)) };
}
// Paso entre barras: llena el ancho disponible sin bajar del mínimo, dejando los márgenes
function grPaso(el, n, minStep, etqs, vw, fijo = 0){
  let step = Math.max((grAncho(el) - fijo) / n, minStep), eje = grEjeX(etqs, step), m = grMargen(step, eje, vw);
  step = Math.max((grAncho(el) - fijo - m.izq - m.der) / n, minStep); eje = grEjeX(etqs, step); m = grMargen(step, eje, vw);
  return { step, eje, ox: m.izq + fijo, W: Math.ceil(fijo + m.izq + m.der + step * n) };
}
// Montos compactos cuando no caben completos encima de la barra (L 431,472 -> L 431k)
function grCompacto(t){
  const m = String(t ?? '').match(/^(L\s?)?(-?[\d,]+(\.\d+)?)$/); if (!m) return t;
  const v = +m[2].replace(/,/g, ''), a = Math.abs(v), pre = m[1] ? 'L ' : '';
  if (a >= 1e6) return pre + (v / 1e6).toLocaleString('es-HN', { maximumFractionDigits: 1 }) + 'M';
  if (a >= 1e4) return pre + Math.round(v / 1e3) + 'k';
  if (a >= 1e3) return pre + (v / 1e3).toLocaleString('es-HN', { maximumFractionDigits: 1 }) + 'k';
  return t;
}
// Valores encima de las barras: los cortos se alternan si no caben; los montos largos se compactan y abren espacio
function grValores(el, data){
  const n = data.length, ancho = grAncho(el) - 20, w = (ts, fs) => Math.max(0, ...ts.map(t => grTxtW(t, fs, 600)));
  let ts = data.map(d => d.t), fs = 11, vw = w(ts, fs);
  if ((vw + 6) * n > ancho && vw > 40){ ts = ts.map(grCompacto); vw = w(ts, fs); }
  if ((vw + 6) * n > ancho){ fs = 10; vw = w(ts, fs); }
  return { ts, vw, fs, minStep: Math.max(26, vw + 6) };
}
// SVG a escala real (sin achicarse)
const grSvg = (W, H, aria) => `<svg class="gr" width="${W}" height="${H}" viewBox="0 0 ${W} ${H}" role="img"${aria ? ` aria-label="${esc(aria)}"` : ''} style="width:${W}px;height:${H}px;max-width:none;max-height:none;min-width:0">`;
const grBarra = (x, y0, top, bw, col, extra = '') => { const h = y0 - top; if (h <= 0) return ''; const r = Math.min(4, h / 2, bw / 2);
  return `<path d="M${x},${y0} v${-(h - r)} q0,${-r} ${r},${-r} h${bw - 2 * r} q${r},0 ${r},${r} v${h - r} z" fill="${col}"${extra}/>`; };

// Ventanita de detalle. puntos[i] = { x, y } en px dentro del SVG (x centro, y parte de arriba de la barra)
function tipChart(el, rects, data, puntos){
  const tip = el.querySelector('.tip'); if (!tip) return;
  const ocultar = () => { tip.classList.add('hidden'); el._grSel = null; };
  rects.forEach(rc => {
    const show = ev => {
      const i = +rc.dataset.i, d = data[i]; if (!d?.tip) return;
      // En celular el toque manda "mouseenter" y "click" juntos: solo un segundo toque en la misma barra la cierra
      if (ev?.type === 'click' && el._grSel === i && !tip.classList.contains('hidden') && Date.now() - (el._grT || 0) > 450) return ocultar();
      if (el._grSel !== i || tip.classList.contains('hidden')) el._grT = Date.now();
      el._grSel = i;
      const svg = el.querySelector('svg'), sx = svg ? svg.getBoundingClientRect().left - el.getBoundingClientRect().left + el.scrollLeft : 0;
      const b = rc.getBoundingClientRect(), p = el.getBoundingClientRect();
      const x = puntos?.[i] ? sx + puntos[i].x : b.left - p.left + el.scrollLeft + b.width / 2;
      const yTop = puntos?.[i] ? puntos[i].y : 30;
      tip.innerHTML = d.tip; tip.classList.remove('hidden');
      const tw = tip.offsetWidth, th = tip.offsetHeight, sl = el.scrollLeft, cw = el.clientWidth;
      tip.style.left = Math.min(Math.max(x, sl + tw / 2 + 4), sl + cw - tw / 2 - 4) + 'px';
      tip.style.top = Math.max(yTop - 8, th + 4) + 'px';
    };
    rc.addEventListener('pointerdown', e => { el._grToque = e.pointerType !== 'mouse'; }, { passive: true });
    rc.addEventListener('mouseenter', show); rc.addEventListener('click', show);
    rc.addEventListener('mouseleave', () => { if (!el._grToque) ocultar(); });   // con el dedo se cierra tocando fuera
  });
  if (!el._grTipFuera){ el._grTipFuera = true;
    document.addEventListener('pointerdown', e => { if (!el.contains(e.target)) { el.querySelector('.tip')?.classList.add('hidden'); el._grSel = null; } }, { passive: true });
    el.addEventListener('scroll', () => { el.querySelector('.tip')?.classList.add('hidden'); el._grSel = null; }, { passive: true }); }
}

// ---------------------------------------------------------------- Barras: [{ l, v, t, tip }]
function graficoBarras(el, data){
  if (!el) return;
  if (!data.length || data.every(d => !d.v)) return el.innerHTML = '<div class="muted small">Sin datos en el período</div>';
  grMontar(el, () => {
    const n = data.length, { ts, vw, fs, minStep } = grValores(el, data);
    const { step, eje, ox, W } = grPaso(el, n, minStep, data.map(d => d.l), vw);
    const alterna = false;
    const pt = alterna ? 34 : 20, plot = 150, H = pt + plot + eje.pb;
    const max = Math.max(...data.map(d => d.v), 1), y0 = pt + plot, y = v => pt + plot * (1 - v / max), bw = Math.max(8, Math.min(34, step * 0.56));
    const pts = [];
    let s = grSvg(W, H);
    data.forEach((d, i) => {
      const cx = ox + step * i + step / 2, top = y(d.v);
      s += grBarra(cx - bw / 2, y0, top, bw, 'var(--s1)');
      if (d.v) s += `<text x="${cx}" y="${top - 6 - (alterna && i % 2 ? 13 : 0)}" font-size="${fs}" font-weight="600" text-anchor="middle" fill="var(--ink)">${esc(ts[i])}</text>`;
      s += grTextoX(d.l, cx, y0, eje);
      s += `<rect data-i="${i}" x="${ox + step * i}" y="0" width="${step}" height="${y0}" fill="transparent"/>`;
      pts.push({ x: cx, y: Math.min(top, y0) - (d.v ? 18 + (alterna && i % 2 ? 13 : 0) : 0) });
    });
    s += `<line x1="0" x2="${W}" y1="${y0}" y2="${y0}" stroke="var(--line)"/></svg><div class="tip hidden"></div>`;
    el.innerHTML = s; tipChart(el, el.querySelectorAll('rect[data-i]'), data, pts);
  });
}

// ---------------------------------------------------------------- Línea: [{ l, v, t, tip }]
function graficoLinea(el, data){
  if (!el) return;
  if (!data.length) return el.innerHTML = '<div class="muted small">Sin desembolsos en el período</div>';
  grMontar(el, () => {
    const n = data.length, { ts, vw, fs, minStep } = grValores(el, data);
    const { step, eje, ox, W } = grPaso(el, n, minStep, data.map(d => d.l), vw);
    const alterna = false, pt = alterna ? 36 : 24, plot = 140, H = pt + plot + eje.pb;
    const max = Math.max(...data.map(d => d.v), 1), y0 = pt + plot, x = i => ox + step * i + step / 2, y = v => pt + (plot - 8) * (1 - v / max);
    const pts = [];
    let s = grSvg(W, H) + `<path d="${data.map((d, i) => (i ? 'L' : 'M') + x(i) + ',' + y(d.v)).join(' ')}" fill="none" stroke="var(--s1)" stroke-width="2" stroke-linejoin="round"/>`;
    data.forEach((d, i) => {
      const dy = alterna && i % 2 ? 13 : 0;
      s += `<circle cx="${x(i)}" cy="${y(d.v)}" r="4" fill="var(--s1)" stroke="var(--card)" stroke-width="2"/>`;
      s += `<text x="${x(i)}" y="${y(d.v) - 10 - dy}" font-size="${fs}" font-weight="600" text-anchor="middle" fill="var(--ink)">${esc(ts[i])}</text>`;
      s += grTextoX(d.l, x(i), y0, eje);
      s += `<rect data-i="${i}" x="${ox + step * i}" y="0" width="${step}" height="${y0}" fill="transparent"/>`;
      pts.push({ x: x(i), y: y(d.v) - 22 - dy });
    });
    s += `</svg><div class="tip hidden"></div>`;
    el.innerHTML = s; tipChart(el, el.querySelectorAll('rect[data-i]'), data, pts);
  });
}

// ---------------------------------------------------------------- Colocado por día contra la meta: [{ d, c, m, n, hoy }]
function stGrafMeta(el, filas){
  if (!el) return;
  if (!filas.length) return el.innerHTML = '<div class="muted small">Sin días en el período</div>';
  grMontar(el, () => {
    const n = filas.length, etq = filas.map(f => `${+f.d.slice(8)}/${+f.d.slice(5, 7)}`);
    const { step, eje, ox, W } = grPaso(el, n, 30, etq, 0);
    const pt = 16, plot = 170, H = pt + plot + eje.pb, y0 = pt + plot, bw = Math.max(8, Math.min(26, step * 0.6));
    const max = Math.max(...filas.map(f => Math.max(f.c, f.m)), 1), y = v => pt + plot * (1 - v / max);
    const pts = [];
    let s = grSvg(W, H, 'Colocado por día contra la meta');
    [0.25, 0.5, 0.75, 1].forEach(t => { s += `<line x1="0" x2="${W}" y1="${y(max * t)}" y2="${y(max * t)}" stroke="var(--line)" stroke-dasharray="3 4"/>`; });
    filas.forEach((f, i) => {
      const cx = ox + step * i + step / 2, lg = f.m ? f.c / f.m * 100 : null, col = f.m ? stSem(lg) : 'var(--s1)';
      s += grBarra(cx - bw / 2, y0, y(f.c), bw, col, f.hoy ? ' opacity=".55"' : '');
      if (f.m) s += `<line x1="${cx - bw / 2 - 4}" x2="${cx + bw / 2 + 4}" y1="${y(f.m)}" y2="${y(f.m)}" stroke="var(--ink)" stroke-width="2.5" stroke-linecap="round"/>`;
      s += grTextoX(etq[i], cx, y0, eje);
      s += `<rect data-i="${i}" x="${ox + step * i}" y="0" width="${step}" height="${y0}" fill="transparent"/>`;
      pts.push({ x: cx, y: Math.min(y(f.c), f.m ? y(f.m) : y0) - 4 });
    });
    s += `<line x1="0" x2="${W}" y1="${y0}" y2="${y0}" stroke="var(--line)"/></svg><div class="tip hidden"></div>`;
    el.innerHTML = s;
    tipChart(el, el.querySelectorAll('rect[data-i]'), filas.map(f => ({ tip: `${fDate(f.d + 'T12:00')}${f.hoy ? ' · hoy' : ''}<br>Colocado ${L(Math.round(f.c))} · ${f.n} desembolso(s)<br>Meta ${f.m ? L(f.m) : 'sin meta'}${f.m ? ' · ' + Math.round(f.c / f.m * 100) + '%' : ''}` })), pts);
  });
}

// ---------------------------------------------------------------- Creadas y desembolsadas por día: [{ dia, creadas, desembolsadas }]
function graficoDias(el, data){
  if (!el) return;
  if (!data.length) return el.innerHTML = '<div class="muted small">Sin datos</div>';
  grMontar(el, () => {
    const n = data.length, pl = 30, etq = data.map(d => `${d.dia.slice(8)}/${d.dia.slice(5, 7)}`);
    const g = grPaso(el, n, 30, etq, 0, pl), step = g.step, eje = g.eje, W = g.W, x0 = g.ox;
    const pt = 10, plot = 170, H = pt + plot + eje.pb, y0 = pt + plot, bw = Math.max(3, Math.min(14, step / 2 - 3));
    const max = Math.max(1, ...data.flatMap(d => [d.creadas, d.desembolsadas])), y = v => pt + plot * (1 - v / max);
    const pts = [];
    let s = grSvg(W, H, 'Solicitudes creadas y desembolsadas por día');
    [...new Set([0, Math.round(max / 2), max])].forEach(t => s += `<line x1="${pl}" x2="${W}" y1="${y(t)}" y2="${y(t)}" stroke="var(--line)"/><text x="${pl - 6}" y="${y(t) + 4}" font-size="11" text-anchor="end" fill="var(--muted)">${t}</text>`);
    data.forEach((d, i) => {
      const cx = x0 + step * i + step / 2;
      s += grBarra(cx - bw - 1, y0, y(d.creadas), bw, 'var(--s1)') + grBarra(cx + 1, y0, y(d.desembolsadas), bw, 'var(--s2)');
      s += grTextoX(etq[i], cx, y0, eje);
      s += `<rect data-i="${i}" x="${x0 + step * i}" y="0" width="${step}" height="${y0}" fill="transparent"/>`;
      pts.push({ x: cx, y: y(Math.max(d.creadas, d.desembolsadas)) - 4 });
    });
    s += `<line x1="${pl}" x2="${W}" y1="${y0}" y2="${y0}" stroke="var(--muted)"/></svg><div class="tip hidden"></div>`;
    el.innerHTML = s;
    tipChart(el, el.querySelectorAll('rect[data-i]'), data.map(d => ({ tip: `<b>${fDate(d.dia + 'T12:00')}</b><br>Creadas: ${d.creadas}<br>Desembolsadas: ${d.desembolsadas}` })), pts);
  });
}
