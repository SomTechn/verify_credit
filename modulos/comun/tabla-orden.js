// VerifyCredit · Ordenar tablas por columna (para todas las tablas de la app).
// Clic en el encabezado de una columna: 1.º ordena, 2.º invierte, 3.º vuelve al orden original.
// Funciona solo: detecta las tablas nuevas y, si la tabla se vuelve a dibujar, mantiene el orden elegido.
// - Una tabla se excluye con class="no-orden" (o si ya trae su propio orden: <th data-hs>).
// - Una celda puede indicar su valor para ordenar con data-orden="...".
// - Las filas de total (class con "tot" o que dicen "Total") quedan al final; las de saldo inicial (class con "ini") al inicio.
// - Las filas de grupo (una sola celda que ocupa todo el ancho) separan secciones: se ordena dentro de cada sección.
(function(){
  'use strict';
  const MESES = { ene:0, feb:1, mar:2, abr:3, may:4, jun:5, jul:6, ago:7, sep:8, set:8, oct:9, nov:10, dic:11 };
  const GUARDADO = new Map();   // clave de la tabla -> { col, dir }
  let pausa = false;

  // ---------- estilos ----------
  const css = document.createElement('style');
  css.textContent = `
table[data-to="1"] th.to-c{cursor:pointer;user-select:none;-webkit-user-select:none;white-space:nowrap}
table[data-to="1"] th.to-c:hover{background:rgba(0,0,0,.04)}
table[data-to="1"] th.to-c::after{content:'';display:inline-block;width:0;height:0;margin-left:5px;vertical-align:middle;border-left:4px solid transparent;border-right:4px solid transparent;border-top:5px solid currentColor;opacity:.18}
table[data-to="1"] th.to-c.to-asc::after{border-top:0;border-bottom:5px solid currentColor;opacity:.85}
table[data-to="1"] th.to-c.to-desc::after{opacity:.85}`;
  (document.head || document.documentElement).appendChild(css);

  // ---------- estructura de la tabla ----------
  const celdas = tr => Array.from(tr.children).filter(c => c.tagName === 'TD' || c.tagName === 'TH');
  const ancho = tr => celdas(tr).reduce((a, c) => a + (c.colSpan || 1), 0);
  const filasDe = t => Array.from(t.rows);
  const esFilaEncabezado = tr => { const cs = celdas(tr); return cs.length > 1 && cs.every(c => c.tagName === 'TH'); };

  function estructura(t){
    const filas = filasDe(t);
    let cab = null, cuerpos = [];
    if (t.tHead && t.tHead.rows.length){
      cab = t.tHead.rows[t.tHead.rows.length - 1];
      cuerpos = Array.from(t.tBodies).map(b => Array.from(b.rows)).filter(x => x.length);
    } else {
      const i = filas.findIndex(esFilaEncabezado);
      if (i < 0) return null;
      cab = filas[i];
      // filas que siguen al encabezado, en la misma sección (tbody) y fuera del pie
      const sec = cab.parentNode;
      const despues = new Set(filas.slice(i + 1));
      cuerpos = [Array.from(sec.children).filter(r => r.tagName === 'TR' && despues.has(r))];
    }
    if (!cab) return null;
    const n = ancho(cab);
    return { cab, n, cuerpos };
  }

  // columnas que se pueden ordenar (posición real considerando colspan)
  function columnas(cab){
    const out = []; let pos = 0;
    celdas(cab).forEach(th => {
      const span = th.colSpan || 1;
      const txt = (th.textContent || '').trim();
      const ok = th.tagName === 'TH' && span === 1 && txt && !th.querySelector('input,select,textarea,button') && !th.hasAttribute('data-hs') && !th.classList.contains('no-orden');
      out.push({ th, pos, ok });
      pos += span;
    });
    return out;
  }

  function celdaEn(tr, pos){
    let p = 0;
    for (const c of celdas(tr)){ const s = c.colSpan || 1; if (pos >= p && pos < p + s) return s === 1 ? c : null; p += s; }
    return null;
  }

  // ---------- lectura de valores ----------
  function textoDe(c){
    if (!c) return '';
    if (c.hasAttribute('data-orden')) return c.getAttribute('data-orden');
    const ctl = c.querySelector('input:not([type=checkbox]):not([type=radio]),select,textarea');
    if (ctl && !(c.textContent || '').trim()) return ctl.value || '';
    return (c.innerText || c.textContent || '').replace(/\s+/g, ' ').trim();
  }
  const vacio = s => !s || /^[—–\-·]+$/.test(s) || /^(n\/a|sin dato|ninguno)$/i.test(s);

  function hora(s){
    const m = s.match(/(\d{1,2}):(\d{2})(?::(\d{2}))?\s*(a\.?\s*m\.?|p\.?\s*m\.?)?/i);
    if (!m) return null;
    let h = +m[1]; const mi = +m[2];
    if (m[4]){ const pm = /^p/i.test(m[4]); if (pm && h < 12) h += 12; if (!pm && h === 12) h = 0; }
    return h * 60 + mi;
  }
  function fecha(s){
    const año = new Date().getFullYear();
    let m = s.match(/\b(\d{4})-(\d{2})-(\d{2})\b/);
    if (m) return Date.UTC(+m[1], +m[2] - 1, +m[3]) / 6e4 + (hora(s.slice(m.index + 10)) || 0);
    m = s.match(/\b(\d{1,2})(?:\s+de\s+|[\s\-\/.]+)(ene|feb|mar|abr|may|jun|jul|ago|sept?|set|oct|nov|dic)[a-z]*\.?(?:,?\s*(?:de\s+)?(\d{4}))?/i);
    if (m){
      const k = m[2].toLowerCase().slice(0, 3);
      return Date.UTC(m[3] ? +m[3] : año, MESES[k], +m[1]) / 6e4 + (hora(s.slice(m.index + m[0].length)) || 0);
    }
    m = s.match(/(?:^|[^\d])(\d{1,2})\/(\d{1,2})(?:\/(\d{2,4}))?(?![\d\/])/);
    if (m && +m[2] >= 1 && +m[2] <= 12 && +m[1] >= 1 && +m[1] <= 31){
      let y = m[3] ? +m[3] : año; if (y < 100) y += 2000;
      return Date.UTC(y, +m[2] - 1, +m[1]) / 6e4 + (hora(s.slice(m.index + m[0].length)) || 0);
    }
    return null;
  }
  function duracion(s){
    if (!/^(\s*-?\d+(?:[.,]\d+)?\s*(d|días?|h|hrs?|horas?|min|m|minutos?|s|seg)\.?\s*)+$/i.test(s)) return null;
    let t = 0; const re = /(-?\d+(?:[.,]\d+)?)\s*(d|días?|h|hrs?|horas?|min|m|minutos?|s|seg)/gi; let m;
    while ((m = re.exec(s))){
      const v = parseFloat(m[1].replace(',', '.')), u = m[2].toLowerCase();
      t += u[0] === 'd' ? v * 1440 : u[0] === 'h' ? v * 60 : u[0] === 's' ? v / 60 : v;
    }
    return t;
  }
  function numero(s){
    const m = s.match(/^[^\dA-Za-zÁÉÍÓÚáéíóúñÑ]*(?:L|HNL|Lps?\.?|\$|US\$)?\s*([+\-−]?)\s*(\d[\d,]*(?:\.\d+)?)/);
    if (!m) return null;
    const v = parseFloat(m[2].replace(/,/g, ''));
    return isNaN(v) ? null : ((m[1] === '-' || m[1] === '−' || /^\s*\(/.test(s)) ? -v : v);
  }

  // decide cómo leer la columna (fecha, hora, duración, número o texto) según la mayoría de sus valores
  function lector(textos){
    const llenos = textos.filter(s => !vacio(s));
    if (!llenos.length) return { tipo:'t', f: s => s };
    const mayoria = f => llenos.filter(s => f(s) != null).length >= Math.ceil(llenos.length * 0.8);
    if (mayoria(fecha)) return { tipo:'n', f: fecha };
    if (mayoria(duracion)) return { tipo:'n', f: duracion };
    if (llenos.every(s => /^\d{1,2}:\d{2}/.test(s))) return { tipo:'n', f: hora };
    if (mayoria(numero)) return { tipo:'n', f: numero };
    return { tipo:'t', f: s => s };
  }

  // ---------- filas: grupos, anexos, totales ----------
  const esTotal = tr => /(^|[\s\-_])(tot|total|totales|resumen)([\s\-_]|$)|-tot\b/i.test(tr.className) || celdas(tr).slice(0, 2).some(c => /^total(es)?\b/i.test((c.textContent || '').trim()));
  const esInicio = tr => /(^|[\s\-_])ini([\s\-_]|$)|-ini\b/i.test(tr.className);
  const unaCelda = (tr, n) => { const cs = celdas(tr); return cs.length === 1 && (cs[0].colSpan || 1) > 1; };

  // separa las filas en secciones y, dentro de cada una, en bloques (fila principal + sus filas de detalle)
  function secciones(filas, n){
    const secs = []; let actual = { sep:null, bloques:[], ini:[], fin:[] };
    const gruposArriba = filas.length && unaCelda(filas[0], n);
    filas.forEach(tr => {
      if (gruposArriba && unaCelda(tr, n)){ if (actual.sep || actual.bloques.length || actual.ini.length || actual.fin.length) secs.push(actual); actual = { sep:tr, bloques:[], ini:[], fin:[] }; return; }
      if (esTotal(tr)){ actual.fin.push(tr); return; }
      if (esInicio(tr) && !actual.bloques.length){ actual.ini.push(tr); return; }
      if (!gruposArriba && unaCelda(tr, n) && actual.bloques.length){ actual.bloques[actual.bloques.length - 1].push(tr); return; }
      actual.bloques.push([tr]);
    });
    secs.push(actual);
    return secs;
  }

  function claveDe(t, cab){
    return (t.className || '') + '|' + celdas(cab).map(c => (c.textContent || '').trim()).join('¦');
  }

  // ---------- ordenar ----------
  function ordenar(t, col, dir){
    const e = estructura(t); if (!e) return;
    pausa = true;
    e.cuerpos.forEach(filas => {
      if (!t.__toOriginal) t.__toOriginal = new WeakMap();
      filas.forEach((tr, i) => { if (!t.__toOriginal.has(tr)) t.__toOriginal.set(tr, i); });
      const secs = secciones(filas, e.n);
      const padre = filas[0].parentNode;
      secs.forEach(sec => {
        if (!sec.bloques.length) return;
        const textos = sec.bloques.map(b => textoDe(celdaEn(b[0], col)));
        const lec = lector(textos);
        const items = sec.bloques.map((b, i) => {
          const s = textos[i], v = vacio(s) ? null : lec.f(s);
          return { b, v: v == null && lec.tipo === 'n' ? null : (lec.tipo === 'n' ? v : s), o: t.__toOriginal.get(b[0]) ?? i };
        });
        if (dir === 0) items.sort((a, b) => a.o - b.o);
        else items.sort((a, b) => {
          if (a.v == null && b.v == null) return a.o - b.o;
          if (a.v == null) return 1; if (b.v == null) return -1;
          const r = lec.tipo === 'n' ? a.v - b.v : String(a.v).localeCompare(String(b.v), 'es', { numeric:true, sensitivity:'base' });
          return r ? r * dir : a.o - b.o;
        });
        // reubica: [separador][inicio][bloques ordenados][totales]
        const ancla = sec.fin[0] || (() => { const ult = sec.bloques[sec.bloques.length - 1]; return ult[ult.length - 1].nextSibling; })();
        const frag = document.createDocumentFragment();
        items.forEach(it => it.b.forEach(tr => frag.appendChild(tr)));
        padre.insertBefore(frag, sec.fin[0] || ancla);
      });
    });
    // indicadores
    columnas(e.cab).forEach(c => { c.th.classList.remove('to-asc', 'to-desc'); c.th.removeAttribute('aria-sort'); if (c.ok && c.pos === col && dir){ c.th.classList.add(dir > 0 ? 'to-asc' : 'to-desc'); c.th.setAttribute('aria-sort', dir > 0 ? 'ascending' : 'descending'); } });
    t.__toCol = col; t.__toDir = dir;
    obs.takeRecords(); pausa = false;
  }

  // ---------- preparar tablas ----------
  function preparar(t){
    if (t.getAttribute('data-to')) return;
    const e = estructura(t);
    const filas = e ? e.cuerpos.reduce((a, x) => a + x.length, 0) : 0;
    if (!e || t.classList.contains('no-orden') || t.querySelector('th[data-hs]') || filas < 2){ t.setAttribute('data-to', '0'); return; }
    const cols = columnas(e.cab).filter(c => c.ok);
    if (!cols.length){ t.setAttribute('data-to', '0'); return; }
    t.setAttribute('data-to', '1');
    cols.forEach(c => { c.th.classList.add('to-c'); if (!c.th.title) c.th.title = 'Ordenar por ' + (c.th.textContent || '').trim().toLowerCase(); });
    t.__toClave = claveDe(t, e.cab);
    const g = GUARDADO.get(t.__toClave);
    if (g && g.dir) ordenar(t, g.col, g.dir);
  }

  function revisar(){
    document.querySelectorAll('table:not([data-to])').forEach(preparar);
    // tablas ya preparadas a las que les cambiaron las filas: volver a aplicar el orden elegido
    pendientes.forEach(t => {
      if (!t.isConnected) return;
      if (t.getAttribute('data-to') === '0'){ t.removeAttribute('data-to'); preparar(t); return; }
      const g = GUARDADO.get(t.__toClave);
      if (g && g.dir){ t.__toOriginal = null; ordenar(t, g.col, g.dir); }
    });
    pendientes.clear();
  }

  // clic en encabezado
  document.addEventListener('click', ev => {
    const th = ev.target.closest && ev.target.closest('th.to-c');
    if (!th || ev.target.closest('input,select,textarea,button,a')) return;
    const t = th.closest('table'); if (!t || t.getAttribute('data-to') !== '1') return;
    const e = estructura(t); if (!e || th.parentNode !== e.cab) return;
    const c = columnas(e.cab).find(x => x.th === th); if (!c || !c.ok) return;
    ev.preventDefault(); ev.stopPropagation();
    // 1.er clic: textos de A a Z, números y fechas de mayor a menor; 2.º invierte; 3.º orden original
    let dir;
    if (t.__toCol !== c.pos || !t.__toDir){
      const textos = e.cuerpos.flat().filter(tr => !esTotal(tr) && !unaCelda(tr, e.n)).map(tr => textoDe(celdaEn(tr, c.pos)));
      dir = lector(textos).tipo === 'n' ? -1 : 1;
    } else {
      const primero = t.__toPrimero;
      dir = t.__toDir === primero ? -primero : 0;
    }
    if (t.__toCol !== c.pos || !t.__toDir) t.__toPrimero = dir;
    ordenar(t, c.pos, dir);
    if (t.__toClave) GUARDADO.set(t.__toClave, { col:c.pos, dir });
  }, true);

  // observa los cambios de pantalla
  const pendientes = new Set();
  let programado = false;
  const obs = new MutationObserver(recs => {
    if (pausa) return;
    let hay = false;
    for (const r of recs){
      const t = r.target.closest ? r.target.closest('table') : null;
      if (t && t.getAttribute('data-to')) pendientes.add(t);
      if (r.addedNodes.length) hay = true;
    }
    if ((hay || pendientes.size) && !programado){ programado = true; requestAnimationFrame(() => { programado = false; revisar(); }); }
  });
  const iniciar = () => { obs.observe(document.body, { childList:true, subtree:true }); revisar(); };
  if (document.body) iniciar(); else document.addEventListener('DOMContentLoaded', iniciar);
})();
