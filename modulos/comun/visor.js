// ================== Visor de fotos y documentos dentro de la app (14-dic-2026) ==================
// Pedido de Somar: las fotos y documentos (por ejemplo los que manda el cliente por WhatsApp) se abren ahí mismo, sin salir de la app.
// Uso: cualquier enlace o elemento con data-visor="<url>" (y opcional data-visor-tipo="img|pdf|video|audio|otro", data-visor-nombre)
// se abre en el visor. Con varios en la misma conversación o lista (data-visor-grupo) se pasa con las flechas o el teclado.
(function(){
  const css = `
.vz-w{position:fixed;inset:0;z-index:300;background:rgba(8,12,20,.97);display:flex;flex-direction:column}
.vz-top{display:flex;align-items:center;gap:8px;padding:10px 14px;color:#fff;font:600 calc(14px + var(--fs,0px)) Inter,sans-serif}
.vz-top .vz-n{flex:1;min-width:0;overflow:hidden;text-overflow:ellipsis;white-space:nowrap}
.vz-b{background:rgba(255,255,255,.12);color:#fff;border:0;border-radius:8px;padding:8px 12px;font:600 calc(13px + var(--fs,0px)) Inter,sans-serif;cursor:pointer;display:inline-flex;align-items:center;gap:6px;text-decoration:none}
.vz-b:hover{background:rgba(255,255,255,.22)}
.vz-c{flex:1;min-height:0;display:flex;align-items:center;justify-content:center;position:relative;overflow:auto}
.vz-c img{max-width:96%;max-height:100%;object-fit:contain;transition:transform .15s;cursor:zoom-in;user-select:none}
.vz-c img.z{max-width:none;max-height:none;cursor:zoom-out}
.vz-c iframe{width:min(1000px,96%);height:100%;border:0;background:#fff;border-radius:6px}
.vz-c video{max-width:96%;max-height:100%}
.vz-otro{background:#fff;border-radius:10px;padding:24px 28px;text-align:center;font:500 calc(14px + var(--fs,0px)) Inter,sans-serif;color:#1f2a44;max-width:360px}
.vz-nav{position:absolute;top:50%;transform:translateY(-50%);background:rgba(255,255,255,.15);color:#fff;border:0;width:44px;height:44px;border-radius:50%;font-size:calc(24px + var(--fs,0px));cursor:pointer}
.vz-nav:hover{background:rgba(255,255,255,.3)}.vz-nav.p{left:14px}.vz-nav.s{right:14px}
.vz-pie{color:#cfd6e4;text-align:center;font:500 calc(12px + var(--fs,0px)) Inter,sans-serif;padding:6px}`;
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
  const cerrar = () => { if (!w) return; w.remove(); w = null; document.removeEventListener('keydown', tecla, true); };
  const tecla = e => {
    if (!w) return;
    if (e.key === 'Escape'){ e.stopPropagation(); e.preventDefault(); cerrar(); }
    else if (e.key === 'ArrowLeft' && lista.length > 1){ e.preventDefault(); ir(-1); }
    else if (e.key === 'ArrowRight' && lista.length > 1){ e.preventDefault(); ir(1); }
  };
  const ir = d => { idx = (idx + d + lista.length) % lista.length; rot = 0; pintar(); };
  const e2 = s => String(s ?? '').replace(/[&<>"']/g, c => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[c]));
  function pintar(){
    const it = lista[idx], t = tipoDe(it.url, it.tipo), nom = it.nombre || ({ img:'Foto', pdf:'Documento PDF', video:'Video', audio:'Audio' }[t] || 'Archivo');
    let cuerpo;
    if (t === 'img') cuerpo = `<img src="${e2(it.url)}" alt="${e2(nom)}" style="transform:rotate(${rot}deg)">`;
    else if (t === 'pdf') cuerpo = `<iframe src="${e2(it.url)}" title="${e2(nom)}"></iframe>`;
    else if (t === 'video') cuerpo = `<video src="${e2(it.url)}" controls autoplay playsinline></video>`;
    else if (t === 'audio') cuerpo = `<div class="vz-otro"><div style="margin-bottom:10px">${e2(nom)}</div><audio src="${e2(it.url)}" controls autoplay style="width:280px"></audio></div>`;
    else cuerpo = `<div class="vz-otro"><b>${e2(nom)}</b><div style="margin:8px 0 14px;color:#6b7690">Este tipo de archivo no se puede mostrar aquí. Descárguelo para abrirlo.</div><a class="btn pri" href="${e2(it.url)}" download target="_blank" rel="noopener">Descargar</a></div>`;
    w.innerHTML = `<div class="vz-top"><span class="vz-n">${e2(nom)}${lista.length > 1 ? ` · ${idx + 1} de ${lista.length}` : ''}</span>
        ${t === 'img' ? '<button type="button" class="vz-b" data-vz="rot" title="Girar">Girar</button>' : ''}
        <a class="vz-b" href="${e2(it.url)}" download target="_blank" rel="noopener" title="Descargar">Descargar</a>
        <button type="button" class="vz-b" data-vz="x" title="Cerrar (Esc)">Cerrar</button></div>
      <div class="vz-c">${cuerpo}${lista.length > 1 ? '<button type="button" class="vz-nav p" data-vz="p" aria-label="Anterior">&#8249;</button><button type="button" class="vz-nav s" data-vz="s" aria-label="Siguiente">&#8250;</button>' : ''}</div>
      ${t === 'img' ? '<div class="vz-pie">Toque la foto para acercar · Esc para cerrar</div>' : ''}`;
    const im = w.querySelector('.vz-c img'); if (im) im.onclick = e => { e.stopPropagation(); im.classList.toggle('z'); };
  }
  window.visorAbrir = function(items, inicio = 0){
    lista = (Array.isArray(items) ? items : [items]).filter(x => x && x.url); if (!lista.length) return;
    idx = Math.min(Math.max(inicio, 0), lista.length - 1); rot = 0;
    cerrar(); w = document.createElement('div'); w.className = 'vz-w'; w.setAttribute('role', 'dialog'); w.setAttribute('aria-modal', 'true');
    w.addEventListener('click', e => {
      const b = e.target.closest('[data-vz]');
      if (b){ e.preventDefault(); const k = b.dataset.vz; if (k === 'x') cerrar(); else if (k === 'p') ir(-1); else if (k === 's') ir(1);
        else if (k === 'rot'){ rot = (rot + 90) % 360; const im = w.querySelector('.vz-c img'); if (im) im.style.transform = `rotate(${rot}deg)`; } return; }
      if (e.target === w || e.target.classList.contains('vz-c')) cerrar();
    });
    document.body.appendChild(w); document.addEventListener('keydown', tecla, true); pintar();
  };
  // Cualquier [data-visor] de la página abre el visor (con los demás del mismo grupo para pasar con las flechas)
  document.addEventListener('click', e => {
    const a = e.target.closest('[data-visor]'); if (!a || e.defaultPrevented) return;
    if (e.target.closest('select,option,input,textarea')) return;
    e.preventDefault(); e.stopPropagation();
    const g = a.dataset.visorGrupo, todos = g ? [...document.querySelectorAll(`[data-visor][data-visor-grupo="${CSS.escape(g)}"]`)] : [a];
    visorAbrir(todos.map(x => ({ url:x.dataset.visor, tipo:x.dataset.visorTipo || '', nombre:x.dataset.visorNombre || '' })), Math.max(todos.indexOf(a), 0));
  }, true);
})();
