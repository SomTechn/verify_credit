// ================== Visor de fotos y documentos dentro de la app (14-dic-2026) ==================
// Pedido de Somar: las fotos y documentos (por ejemplo los que manda el cliente por WhatsApp) se abren ahí mismo, sin salir de la app.
// Uso: cualquier enlace o elemento con data-visor="<url>" (y opcional data-visor-tipo="img|pdf|video|audio|otro", data-visor-nombre)
// se abre en el visor. Con varios en la misma conversación o lista (data-visor-grupo) se pasa con las flechas o el teclado.
// Fotos (15-dic-2026, pedido de Somar): acercar y alejar con la rueda del mouse, los botones − / + o pellizcando en el celular;
// tocar la foto alterna entre ajustada y 2.5x en ese punto; arrastrar para moverla (no se sale del borde); Girar la ajusta de nuevo.
// Teclado: + / − / 0 (ajustar). Soltar el mouse después de arrastrar ya no cierra el visor.
(function(){
  const css = `
.vz-w{position:fixed;inset:0;z-index:300;background:rgba(8,12,20,.97);display:flex;flex-direction:column}
.vz-top{display:flex;align-items:center;flex-wrap:wrap;gap:8px;padding:10px 14px;color:#fff;font:600 calc(14px + var(--fs,0px)) Inter,sans-serif}
.vz-top .vz-n{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.vz-b{background:rgba(255,255,255,.12);color:#fff;border:0;border-radius:8px;padding:8px 12px;font:600 calc(13px + var(--fs,0px)) Inter,sans-serif;cursor:pointer;display:inline-flex;align-items:center;gap:6px;text-decoration:none}
.vz-b:hover{background:rgba(255,255,255,.22)}
.vz-c{flex:1;min-height:0;display:flex;align-items:center;justify-content:center;position:relative;overflow:hidden}
.vz-c.foto{touch-action:none;cursor:zoom-in}.vz-c.foto.zoom{cursor:grab}.vz-c.foto.arr{cursor:grabbing}
.vz-c img.vz-img{position:absolute;left:50%;top:50%;max-width:none;max-height:none;user-select:none;-webkit-user-drag:none;transform-origin:center center}
.vz-c img.vz-img.an{transition:transform .18s ease-out}
.vz-zm{display:inline-flex;align-items:center;gap:2px}.vz-zm .vz-b{padding:8px 11px;min-width:38px;justify-content:center}
.vz-zp{min-width:52px;text-align:center;color:#cfd6e4;font:600 calc(12px + var(--fs,0px)) Inter,sans-serif}
.vz-c iframe{width:min(1000px,96%);height:100%;border:0;background:#fff;border-radius:6px}
.vz-c video{max-width:96%;max-height:100%}
.vz-otro{background:#fff;border-radius:10px;padding:24px 28px;text-align:center;font:500 calc(14px + var(--fs,0px)) Inter,sans-serif;color:#1f2a44;max-width:360px}
.vz-nav{position:absolute;top:50%;transform:translateY(-50%);background:rgba(255,255,255,.15);color:#fff;border:0;width:44px;height:44px;border-radius:50%;font-size:calc(24px + var(--fs,0px));cursor:pointer}
.vz-nav:hover{background:rgba(255,255,255,.3)}.vz-nav.p{left:14px}.vz-nav.s{right:14px}
@media (max-width:600px){.vz-top{gap:6px;padding:8px 10px}.vz-top .vz-n{flex-basis:100%}.vz-b{padding:7px 10px}}
.vz-pie{color:#cfd6e4;text-align:center;font:500 calc(12px + var(--fs,0px)) Inter,sans-serif;padding:6px}
.vz-cu{flex:1;min-height:0;display:flex}
.vz-cu > .vz-c{flex:1;min-width:0}
.vz-lado{flex:none;width:380px;max-width:40%;overflow:auto;background:#fff;color:#1f2a44;border-radius:12px 0 0 12px;padding:14px 16px;font:500 calc(14px + var(--fs,0px)) Inter,sans-serif}
@media (max-width:700px){.vz-cu{flex-direction:column}.vz-lado{width:auto;max-width:none;max-height:48%;border-radius:12px 12px 0 0}}`;
  const st = document.createElement('style'); st.textContent = css; document.head.appendChild(st);
  const tipoDe = (url, t) => {
    if (t) return t;
    const u = String(url || '').split('?')[0].toLowerCase();
    if (/\.(jpe?g|png|gif|webp|heic|bmp)$/.test(u)) return 'img';
    if (/\.pdf$/.test(u)) return 'pdf';
    if (/\.(mp4|mov|webm|3gp)$/.test(u)) return 'video';
    if (/\.(ogg|opus|mp3|m4a|aac|wav|amr)$/.test(u)) return 'audio';
    return 'otro';
  };
  let lista = [], idx = 0, w = null, rot = 0;
  // Zoom de fotos: z = escala sobre el ajuste a la pantalla (1 = ajustada), (x, y) = desplazamiento en px
  const ZMAX = 8;
  let z = 1, px = 0, py = 0, base = 1, img = null, caja = null, movido = false, enFoto = false;
  const ptrs = new Map(); let ini = null;
  const giro = () => rot % 180 !== 0;
  function medidas(){
    if (!img || !caja || !img.naturalWidth) return null;
    const cw = caja.clientWidth, ch = caja.clientHeight, nw = img.naturalWidth, nh = img.naturalHeight;
    const vw = giro() ? nh : nw, vh = giro() ? nw : nh;
    return { cw, ch, nw, nh, vw, vh };
  }
  function ajustarBase(){
    const m = medidas(); if (!m) return;
    base = Math.min((m.cw * .96) / m.vw, (m.ch * .98) / m.vh, 1);   // nunca se agranda más que su tamaño real al ajustar
    img.style.width = m.nw * base + 'px'; img.style.height = m.nh * base + 'px';
  }
  function limitar(){
    const m = medidas(); if (!m) return;
    const dw = m.vw * base * z, dh = m.vh * base * z;
    const lx = Math.max(0, (dw - m.cw) / 2), ly = Math.max(0, (dh - m.ch) / 2);
    px = Math.min(lx, Math.max(-lx, px)); py = Math.min(ly, Math.max(-ly, py));
  }
  function aplicar(anim){
    if (!img) return;
    limitar();
    img.classList.toggle('an', !!anim);
    img.style.transform = `translate(-50%,-50%) translate(${px}px,${py}px) rotate(${rot}deg) scale(${z})`;
    caja.classList.toggle('zoom', z > 1.001);
    const pz = w?.querySelector('.vz-zp'); if (pz) pz.textContent = Math.round(z * base * 100) + '%';
  }
  // Acerca o aleja manteniendo fijo el punto (cx, cy) de la pantalla
  function zoomA(nz, cx, cy, anim){
    nz = Math.min(ZMAX, Math.max(1, nz));
    const r = caja.getBoundingClientRect(), ox = (cx ?? r.left + r.width / 2) - (r.left + r.width / 2), oy = (cy ?? r.top + r.height / 2) - (r.top + r.height / 2);
    px = ox - (ox - px) * nz / z; py = oy - (oy - py) * nz / z; z = nz;
    if (z === 1){ px = 0; py = 0; }
    aplicar(anim);
  }
  const reiniciar = anim => { z = 1; px = 0; py = 0; aplicar(anim); };
  function enlazarFoto(){
    img = w.querySelector('.vz-c img.vz-img'); caja = w.querySelector('.vz-c'); if (!img) return;
    caja.classList.add('foto');
    const listo = () => { ajustarBase(); reiniciar(false); };
    if (img.complete && img.naturalWidth) listo(); else img.onload = listo;
    caja.addEventListener('wheel', e => { e.preventDefault(); zoomA(z * Math.exp(-e.deltaY * (e.ctrlKey ? .01 : .0025)), e.clientX, e.clientY); }, { passive:false });
    caja.addEventListener('pointerdown', e => {
      if (e.target.closest('[data-vz]') || (e.pointerType === 'mouse' && e.button !== 0)) return;
      if (!ptrs.size){ movido = false; enFoto = e.target === img; }
      try { caja.setPointerCapture(e.pointerId); } catch(x){}
      ptrs.set(e.pointerId, { x:e.clientX, y:e.clientY });
      if (ptrs.size === 1) ini = { x:e.clientX, y:e.clientY, px, py };
      else if (ptrs.size === 2){ const [a, b] = [...ptrs.values()]; ini = { d:Math.hypot(a.x - b.x, a.y - b.y), z, mx:(a.x + b.x) / 2, my:(a.y + b.y) / 2, px, py }; }
    });
    caja.addEventListener('pointermove', e => {
      if (!ptrs.has(e.pointerId) || !ini) return;
      ptrs.set(e.pointerId, { x:e.clientX, y:e.clientY });
      if (ptrs.size === 1 && ini.d == null){
        const dx = e.clientX - ini.x, dy = e.clientY - ini.y;
        if (Math.abs(dx) + Math.abs(dy) > 4) movido = true;
        if (z > 1 && movido){ caja.classList.add('arr'); px = ini.px + dx; py = ini.py + dy; aplicar(false); }
      } else if (ptrs.size === 2 && ini.d){
        const [a, b] = [...ptrs.values()], d = Math.hypot(a.x - b.x, a.y - b.y), mx = (a.x + b.x) / 2, my = (a.y + b.y) / 2;
        movido = true; z = ini.z; px = ini.px + (mx - ini.mx); py = ini.py + (my - ini.my);
        zoomA(ini.z * d / ini.d, mx, my);
      }
    });
    const fin = e => {
      if (!ptrs.has(e.pointerId)) return;
      ptrs.delete(e.pointerId); caja.classList.remove('arr');
      if (ptrs.size === 1){ const [a] = [...ptrs.values()]; ini = { x:a.x, y:a.y, px, py }; }   // de pellizcar a arrastrar sin salto
      else if (!ptrs.size){
        // Toque sin arrastrar sobre la foto: alterna entre ajustada y 2.5x en ese punto
        if (!movido && e.type === 'pointerup' && enFoto) zoomA(z > 1.001 ? 1 : 2.5, e.clientX, e.clientY, true);
        ini = null;
      }
    };
    caja.addEventListener('pointerup', fin); caja.addEventListener('pointercancel', fin);
  }
  window.addEventListener('resize', () => { if (w && img){ ajustarBase(); aplicar(false); } });
  const cerrar = () => { if (!w) return; w.remove(); w = null; img = null; caja = null; ptrs.clear(); document.removeEventListener('keydown', tecla, true); };
  const tecla = e => {
    if (!w) return;
    if (e.target.closest?.('.vz-lado') && e.key !== 'Escape') return;   // se escribe en el panel: las flechas y + − no mueven la foto
    if (e.key === 'Escape'){ e.stopPropagation(); e.preventDefault(); cerrar(); }
    else if (e.key === 'ArrowLeft' && lista.length > 1){ e.preventDefault(); ir(-1); }
    else if (e.key === 'ArrowRight' && lista.length > 1){ e.preventDefault(); ir(1); }
    else if (img && (e.key === '+' || e.key === '=')){ e.preventDefault(); zoomA(z * 1.4, null, null, true); }
    else if (img && (e.key === '-' || e.key === '_')){ e.preventDefault(); zoomA(z / 1.4, null, null, true); }
    else if (img && e.key === '0'){ e.preventDefault(); reiniciar(true); }
  };
  const ir = d => { idx = (idx + d + lista.length) % lista.length; rot = 0; pintar(); };
  const e2 = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[c]));
  function pintar(){
    const it = lista[idx], t = tipoDe(it.url, it.tipo), nom = it.nombre || ({ img:'Foto', pdf:'Documento PDF', video:'Video', audio:'Audio' }[t] || 'Archivo');
    let cuerpo;
    img = null; caja = null; ptrs.clear(); ini = null; movido = false; enFoto = false;
    if (t === 'img') cuerpo = `<img class="vz-img" src="${e2(it.url)}" alt="${e2(nom)}" draggable="false">`;
    else if (t === 'pdf') cuerpo = `<iframe src="${e2(it.url)}" title="${e2(nom)}"></iframe>`;
    else if (t === 'video') cuerpo = `<video src="${e2(it.url)}" controls autoplay playsinline></video>`;
    else if (t === 'audio') cuerpo = `<div class="vz-otro"><div style="margin-bottom:10px">${e2(nom)}</div><audio src="${e2(it.url)}" controls autoplay style="width:280px"></audio></div>`;
    else cuerpo = `<div class="vz-otro"><b>${e2(nom)}</b><div style="margin:8px 0 14px;color:#6b7690">Este tipo de archivo no se puede mostrar aquí. Descárguelo para abrirlo.</div><a class="btn pri" href="${e2(it.url)}" download target="_blank" rel="noopener">Descargar</a></div>`;
    w.innerHTML = `<div class="vz-top"><span class="vz-n">${e2(nom)}${lista.length > 1 ? ` · ${idx + 1} de ${lista.length}` : ''}</span>
        ${t === 'img' ? `<span class="vz-zm"><button type="button" class="vz-b" data-vz="zm" title="Alejar (−)" aria-label="Alejar">−</button><span class="vz-zp" aria-live="polite">100%</span><button type="button" class="vz-b" data-vz="zp" title="Acercar (+)" aria-label="Acercar">+</button></span>
          <button type="button" class="vz-b" data-vz="fit" title="Ajustar a la pantalla (0)">Ajustar</button>
          <button type="button" class="vz-b" data-vz="rot" title="Girar">Girar</button>` : ''}
        <a class="vz-b" href="${e2(it.url)}" download target="_blank" rel="noopener" title="Descargar">Descargar</a>
        <button type="button" class="vz-b" data-vz="x" title="Cerrar (Esc)">Cerrar</button></div>
      <div class="vz-cu"><div class="vz-c">${cuerpo}${lista.length > 1 ? '<button type="button" class="vz-nav p" data-vz="p" aria-label="Anterior">&#8249;</button><button type="button" class="vz-nav s" data-vz="s" aria-label="Siguiente">&#8250;</button>' : ''}</div><aside class="vz-lado" hidden></aside></div>
      ${t === 'img' ? '<div class="vz-pie">Toque la foto o use la rueda del mouse para acercar · arrastre para moverla · en el celular, pellizque · Esc para cerrar</div>' : ''}`;
    // Panel a la par del archivo (31-dic-2026, pedido de Somar): la app pone ahí campos para anotar datos del documento
    // (por ejemplo el pago de un comprobante o el nombre e identidad de una cédula). window.visorPanel(item, aside) devuelve true si lo usó.
    const lado = w.querySelector('.vz-lado');
    try { if (typeof window.visorPanel === 'function' && window.visorPanel(it, lado)) lado.hidden = false; } catch(x){ console.error(x); }
    if (t === 'img'){ z = 1; px = 0; py = 0; enlazarFoto(); }
  }
  window.visorAbrir = function(items, inicio = 0){
    lista = (Array.isArray(items) ? items : [items]).filter(x => x && x.url); if (!lista.length) return;
    idx = Math.min(Math.max(inicio, 0), lista.length - 1); rot = 0;
    cerrar(); w = document.createElement('div'); w.className = 'vz-w'; w.setAttribute('role', 'dialog'); w.setAttribute('aria-modal', 'true');
    w.addEventListener('click', e => {
      const b = e.target.closest('[data-vz]');
      if (b){ e.preventDefault(); const k = b.dataset.vz; if (k === 'x') cerrar(); else if (k === 'p') ir(-1); else if (k === 's') ir(1);
        else if (k === 'rot'){ rot = (rot + 90) % 360; ajustarBase(); reiniciar(true); }
        else if (k === 'zp') zoomA(z * 1.4, null, null, true);
        else if (k === 'zm') zoomA(z / 1.4, null, null, true);
        else if (k === 'fit') reiniciar(true);
        return; }
      // Tocar el fondo cierra, pero no al soltar después de arrastrar o pellizcar la foto
      if (movido || enFoto){ movido = false; enFoto = false; return; }
      if (e.target.closest('.vz-lado')) return;
      if (e.target === w || (e.target.classList.contains('vz-c') && !img)) cerrar();
      else if (e.target.classList.contains('vz-c') && img && z <= 1.001) cerrar();
    });
    document.body.appendChild(w); document.addEventListener('keydown', tecla, true); pintar();
  };
  // Cualquier [data-visor] de la página abre el visor (con los demás del mismo grupo para pasar con las flechas)
  document.addEventListener('click', e => {
    const a = e.target.closest('[data-visor]'); if (!a || e.defaultPrevented) return;
    if (e.target.closest('select,option,input,textarea')) return;
    e.preventDefault(); e.stopPropagation();
    const g = a.dataset.visorGrupo, todos = g ? [...document.querySelectorAll(`[data-visor][data-visor-grupo="${CSS.escape(g)}"]`)] : [a];
    visorAbrir(todos.map(x => ({ url:x.dataset.visor, tipo:x.dataset.visorTipo || '', nombre:x.dataset.visorNombre || '', mid:x.dataset.visorMid || '' })), Math.max(todos.indexOf(a), 0));
  }, true);
})();
