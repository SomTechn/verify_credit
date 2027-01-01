// Listas de chats que no se mueven bajo el dedo (31-dic-2026, Somar: "cuando se va desplazando entre los chats y caen
// nuevos como que se mueve para arriba los chats y uno por error abre otro chat que no es").
// - foto(): antes de repintar, anota qué chats se ven y a qué altura de la lista está cada uno.
// - poner(): después de repintar, deja el chat que se estaba viendo en el mismo lugar de la pantalla aunque hayan subido
//   chats arriba (antes se volvía al mismo número de píxeles y la lista se corría). Devuelve los chats que subieron arriba
//   de lo que se ve, para el aviso «N chats nuevos» que lleva arriba.
// - ocupada(): la persona está tocando o desplazando la lista (o una fila de chips que se desliza de lado); el repintado
//   espera un momento para no cambiarle el chat que va a tocar ni cortarle el desplazamiento.
// La lista se marca con data-lq="nombre"; cada chat lleva su clave (p. ej. data-wa) y su hora del último mensaje (data-v).
const ListaQuieta = (() => {
  const ARRIBA = 6;          // px: se considera que está arriba del todo
  const ESPERA = 450;        // ms después de soltar o de desplazar
  const est = {};
  const st = n => est[n] || (est[n] = { toque:false, ult:0 });
  const lq = e => e?.target?.closest?.('[data-lq]')?.dataset.lq;
  // 31-dic-2026 (Somar: «al deslizar los chips de filtro como que se regresa»): las filas que se deslizan de lado
  // (chips de filtro, pestañas, tablas anchas) cuentan como 'fila': mientras el dedo está en una o se está deslizando,
  // el repintado espera, porque al dibujarla de nuevo se cortaba el deslizamiento y la fila volvía al inicio.
  const filaDe = el => { for (let e = el; e && e.nodeType === 1 && e !== document.body; e = e.parentElement){
    if (e.scrollWidth > e.clientWidth + 1){ const o = getComputedStyle(e).overflowX; if (o === 'auto' || o === 'scroll') return e; } } return null; };
  const xs = new WeakMap();
  document.addEventListener('pointerdown', e => { const n = lq(e); if (n){ st(n).toque = true; st(n).ult = Date.now(); }
    if (filaDe(e.target)){ st('fila').toque = true; st('fila').ult = Date.now(); } }, true);
  const soltar = () => { for (const k in est) if (est[k].toque){ est[k].toque = false; est[k].ult = Date.now(); } };
  document.addEventListener('pointerup', soltar, true);
  document.addEventListener('pointercancel', soltar, true);
  document.addEventListener('scroll', e => { const t = e.target, n = t?.dataset?.lq; if (n) st(n).ult = Date.now();
    if (t?.nodeType === 1 && (xs.get(t) || 0) !== t.scrollLeft){ xs.set(t, t.scrollLeft); st('fila').ult = Date.now(); } }, true);
  document.addEventListener('wheel', e => { const n = lq(e); if (n) st(n).ult = Date.now(); }, { capture:true, passive:true });
  const ocup = n => { const s = est[n]; return !!s && (s.toque || Date.now() - s.ult < ESPERA); };
  const ocupada = n => ocup(n) || ocup('fila');   // ocupada('fila') = solo las filas que se deslizan de lado

  const sel = (el, attr, k) => el.querySelector(`[${attr}="${CSS.escape(k)}"]`);
  // Solo funciona con la lista visible (oculta no tiene posición)
  function foto(el, attr, vAttr = 'data-v'){
    if (!el || !el.offsetParent) return null;
    const r0 = el.getBoundingClientRect(), anclas = [], orden = [];
    el.querySelectorAll(`[${attr}]`).forEach(it => {
      const k = it.getAttribute(attr); orden.push(k);
      if (anclas.length >= 8) return;
      const r = it.getBoundingClientRect();
      if (r.bottom > r0.top + 1 && r.top < r0.bottom - 1) anclas.push({ k, off:r.top - r0.top, v:it.getAttribute(vAttr) || '' });
    });
    return { top:el.scrollTop, anclas, orden };
  }
  function poner(el, f, attr, vAttr = 'data-v'){
    if (!el || !f || !el.offsetParent) return null;
    if (f.top <= ARRIBA){ el.scrollTop = 0; return []; }   // arriba del todo: los nuevos entran arriba, como en WhatsApp
    el.scrollTop = f.top;
    // El chat de referencia es el primero que se veía y no cambió (el que recibió un mensaje subió, no sirve)
    let a = f.anclas.find(x => { const it = sel(el, attr, x.k); return it && (it.getAttribute(vAttr) || '') === x.v; })
         || f.anclas.find(x => sel(el, attr, x.k));
    if (!a) return [];
    const it = sel(el, attr, a.k);
    el.scrollTop += it.getBoundingClientRect().top - el.getBoundingClientRect().top - a.off;
    // Los que quedaron arriba de ese chat y antes no estaban arriba
    const antes = new Set(f.orden.slice(0, Math.max(0, f.orden.indexOf(a.k)))), nuevos = [];
    for (const x of el.querySelectorAll(`[${attr}]`)){ const k = x.getAttribute(attr); if (k === a.k) break; if (!antes.has(k)) nuevos.push(k); }
    return nuevos;
  }
  // Cuántos de los anotados siguen arriba sin verse; los que ya se vieron salen de la cuenta
  function arriba(el, set, attr){
    if (!el || !set?.size) return 0;
    if (el.scrollTop <= ARRIBA){ set.clear(); return 0; }
    const top = el.getBoundingClientRect().top; let n = 0;
    for (const k of [...set]){ const it = sel(el, attr, k); if (it && it.getBoundingClientRect().bottom <= top + 1) n++; else set.delete(k); }
    return n;
  }
  const avisoHtml = () => `<div class="lq-sticky"><button type="button" class="lq-nuevos" data-lqn hidden></button></div>`;
  function aviso(el, n){
    const b = el?.querySelector('[data-lqn]'); if (!b) return;
    b.hidden = !n; if (n) b.innerHTML = `${typeof ico === 'function' ? ico('chevU', 'sm') : '↑'}<span>${n === 1 ? '1 chat nuevo' : n + ' chats nuevos'}</span>`;
  }
  return { ARRIBA, ocupada, foto, poner, arriba, aviso, avisoHtml };
})();
