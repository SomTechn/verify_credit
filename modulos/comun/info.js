// Ícono de información (i): las explicaciones largas quedan detrás de este ícono.
// Pedido de Somar (20-dic-2026): menos texto en pantalla; la explicación se ve al pasar el mouse (PC) o al tocar (celular).
// Uso en plantillas:  ${ii('Texto o HTML de la explicación', 'Título opcional')}
// En HTML fijo:       <span class="ii" role="button" tabindex="0" aria-label="Más información" data-ii="...texto..."></span>
(function () {
  const css = `
.ii{display:inline-flex;align-items:center;justify-content:center;flex:none;position:relative;width:calc(17px + var(--fs,0px));height:calc(17px + var(--fs,0px));
  margin:0 0 0 5px;border-radius:50%;border:1.5px solid currentColor;color:var(--muted,#8796AD);font:700 calc(11px + var(--fs,0px))/1 Georgia,'Times New Roman',serif;
  font-style:italic;vertical-align:middle;cursor:pointer;user-select:none;-webkit-user-select:none;text-transform:none;letter-spacing:0;opacity:.9;
  transition:color .15s,background .15s,opacity .15s;-webkit-tap-highlight-color:transparent}
.ii::before{content:'i'}
.ii::after{content:'';position:absolute;inset:-9px}
.ii:hover,.ii.on{color:var(--brand,#1877F2);opacity:1}
.ii:focus-visible{outline:2px solid var(--brand,#1877F2);outline-offset:2px}
.ii-l{color:rgba(255,255,255,.75)}.ii-l:hover,.ii-l.on{color:#fff}
.ii-pop{position:fixed;z-index:10050;max-width:min(340px,calc(100vw - 24px));background:var(--card,#fff);color:var(--ink,#0A2A66);
  border:1px solid var(--line,#DCE6F5);border-radius:12px;box-shadow:0 10px 30px rgba(10,42,102,.18),0 2px 6px rgba(10,42,102,.08);
  padding:12px 14px;font:500 calc(13px + var(--fs,0px))/1.5 Inter,system-ui,sans-serif;text-align:left;white-space:normal;letter-spacing:0;text-transform:none}
.ii-pop[hidden]{display:none}
.ii-pop .ii-t{font-weight:700;margin:0 26px 4px 0;font-size:calc(13.5px + var(--fs,0px))}
.ii-pop .ii-b{color:var(--ink2,#5B6B82)}.ii-pop .ii-b b,.ii-pop .ii-b strong{color:var(--ink,#0A2A66)}
.ii-pop .ii-b p{margin:0 0 6px}.ii-pop .ii-b p:last-child{margin:0}.ii-pop .ii-b ul{margin:4px 0;padding-left:18px}
.ii-pop .ii-x{position:absolute;top:6px;right:6px;width:28px;height:28px;border:0;background:transparent;color:var(--muted,#8796AD);border-radius:8px;font-size:20px;line-height:1;cursor:pointer}
.ii-pop .ii-x:hover{background:var(--bg,#F7FAFF);color:var(--ink,#0A2A66)}
.ii-pop .ii-ok{display:none}
.ii-bk{position:fixed;inset:0;z-index:10049;background:rgba(10,20,40,.38)}
.ii-bk[hidden]{display:none}
.ii-pop.hoja{left:0!important;right:0!important;bottom:0!important;top:auto!important;max-width:none;width:100%;max-height:70vh;overflow:auto;
  border-radius:16px 16px 0 0;padding:18px 18px calc(16px + env(safe-area-inset-bottom));font-size:calc(14px + var(--fs,0px));animation:iiSube .18s ease-out}
.ii-pop.hoja .ii-t{font-size:calc(15px + var(--fs,0px))}
.ii-pop.hoja .ii-ok{display:block;width:100%;margin-top:14px;padding:11px;border:0;border-radius:10px;background:var(--brand,#1877F2);color:#fff;font:700 calc(14px + var(--fs,0px)) Inter,sans-serif}
@keyframes iiSube{from{transform:translateY(30px);opacity:0}to{transform:none;opacity:1}}
@media print{.ii{display:none!important}}`;
  const st = document.createElement('style'); st.id = 'iiCss'; st.textContent = css;
  (document.head || document.documentElement).appendChild(st);

  const escA = s => String(s ?? '').replace(/&/g, '&amp;').replace(/"/g, '&quot;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
  // html: explicación (puede llevar <b>, <br>, <p>); t: título opcional; cls: clase extra ('ii-l' sobre fondo oscuro)
  window.ii = function (html, t, cls) {
    if (html == null || String(html).trim() === '') return '';
    return `<span class="ii${cls ? ' ' + cls : ''}" role="button" tabindex="0" aria-haspopup="dialog" aria-expanded="false" aria-label="${escA(t ? 'Más información: ' + t : 'Más información')}"${t ? ` data-ii-t="${escA(t)}"` : ''} data-ii="${escA(html)}"></span>`;
  };

  const tactil = () => matchMedia('(hover: none), (pointer: coarse)').matches;
  let pop, bk, actual = null, fijo = false, tHide = 0, tShow = 0;
  function crear() {
    if (pop) return;
    bk = document.createElement('div'); bk.className = 'ii-bk'; bk.hidden = true;
    pop = document.createElement('div'); pop.className = 'ii-pop'; pop.id = 'iiPop'; pop.hidden = true;
    pop.setAttribute('role', 'dialog');
    pop.innerHTML = '<div class="ii-t" id="iiPopT"></div><div class="ii-b" id="iiPopB"></div><button type="button" class="ii-x" aria-label="Cerrar">×</button><button type="button" class="ii-ok">Entendido</button>';
    pop.setAttribute('aria-labelledby', 'iiPopT'); pop.setAttribute('aria-describedby', 'iiPopB');
    document.body.append(bk, pop);
    bk.addEventListener('click', () => cerrar(true));
    pop.querySelector('.ii-x').addEventListener('click', () => cerrar(true));
    pop.querySelector('.ii-ok').addEventListener('click', () => cerrar(true));
    pop.addEventListener('mouseenter', () => clearTimeout(tHide));
    pop.addEventListener('mouseleave', () => { if (!fijo) tHide = setTimeout(() => cerrar(), 180); });
  }
  function titulo(el) {
    if (el.dataset.iiT) return el.dataset.iiT;
    // Sin título propio: el texto del encabezado o etiqueta donde está el ícono
    const p = el.closest('h1,h2,h3,h4,summary,label,legend,.mt-sec,.card-h,.sec-t,th,.lbl') || el.parentElement;
    let tx = '';
    if (p) for (const n of p.childNodes) { if (n === el) break; if (n.nodeType === 3 || (n.nodeType === 1 && !n.classList.contains('ii'))) tx += n.textContent; }
    tx = tx.replace(/\s+/g, ' ').trim().replace(/[:·]$/, '').trim();
    return tx.length > 1 && tx.length < 70 ? tx : 'Información';
  }
  function ubicar(el) {
    const r = el.getBoundingClientRect(), m = 10;
    pop.style.left = '0px'; pop.style.top = '0px';
    const w = pop.offsetWidth, h = pop.offsetHeight, W = innerWidth, H = innerHeight;
    let x = r.left + r.width / 2 - w / 2; x = Math.max(m, Math.min(x, W - w - m));
    let y = r.bottom + 8; if (y + h > H - m && r.top - 8 - h > m) y = r.top - 8 - h;
    y = Math.max(m, Math.min(y, H - h - m));
    pop.style.left = x + 'px'; pop.style.top = y + 'px';
  }
  function abrir(el, pin) {
    crear(); clearTimeout(tHide);
    if (actual && actual !== el) { actual.classList.remove('on'); actual.setAttribute('aria-expanded', 'false'); }
    actual = el; fijo = !!pin;
    const hoja = pin && tactil();
    pop.querySelector('.ii-t').textContent = titulo(el);
    pop.querySelector('.ii-b').innerHTML = el.dataset.ii || '';
    pop.classList.toggle('hoja', hoja); pop.setAttribute('aria-modal', hoja ? 'true' : 'false');
    bk.hidden = !hoja; pop.hidden = false;
    if (!hoja) ubicar(el); else { pop.style.left = pop.style.top = ''; }
    el.classList.add('on'); el.setAttribute('aria-expanded', 'true'); el.setAttribute('aria-controls', 'iiPop');
    if (hoja) pop.querySelector('.ii-ok').focus({ preventScroll: true });
  }
  function cerrar(devolver) {
    clearTimeout(tShow); clearTimeout(tHide);
    if (!pop || pop.hidden) return;
    pop.hidden = true; bk.hidden = true; fijo = false;
    const el = actual; actual = null;
    if (el) { el.classList.remove('on'); el.setAttribute('aria-expanded', 'false'); if (devolver && el.isConnected && !tactil()) el.focus({ preventScroll: true }); }
  }
  window.iiCerrar = cerrar;
  const icono = e => e.target && e.target.closest ? e.target.closest('.ii') : null;
  // Clic o toque: abre fijo (en celular como hoja abajo); otro clic lo cierra. No activa el botón, la etiqueta o el desplegable de alrededor.
  document.addEventListener('click', e => {
    const el = icono(e);
    if (el) {
      e.preventDefault(); e.stopPropagation();
      if (actual === el && fijo) cerrar(); else abrir(el, true);
      return;
    }
    if (pop && !pop.hidden && !pop.contains(e.target)) cerrar();
  }, true);
  document.addEventListener('keydown', e => {
    const el = icono(e);
    if (el && (e.key === 'Enter' || e.key === ' ')) { e.preventDefault(); e.stopPropagation(); if (actual === el && fijo) cerrar(); else abrir(el, true); return; }
    if (e.key === 'Escape' && pop && !pop.hidden) { e.stopPropagation(); cerrar(true); }
  }, true);
  // PC: pasar el mouse muestra la explicación; al salir se cierra (salvo que se haya hecho clic)
  document.addEventListener('mouseover', e => {
    if (tactil()) return;
    const el = icono(e); if (!el || el === actual) { if (el) clearTimeout(tHide); return; }
    if (fijo) return;
    clearTimeout(tShow); tShow = setTimeout(() => abrir(el, false), 120);
  });
  document.addEventListener('mouseout', e => {
    const el = icono(e); if (!el) return;
    clearTimeout(tShow);
    if (el === actual && !fijo) tHide = setTimeout(() => cerrar(), 200);
  });
  document.addEventListener('focusin', e => { const el = icono(e); if (el && !tactil() && el !== actual && !fijo) abrir(el, false); });
  document.addEventListener('focusout', e => { const el = icono(e); if (el && el === actual && !fijo) tHide = setTimeout(() => { if (!pop.contains(document.activeElement)) cerrar(); }, 150); });
  addEventListener('scroll', () => { if (pop && !pop.hidden && !pop.classList.contains('hoja')) { if (actual && actual.isConnected) ubicar(actual); else cerrar(); } }, true);
  addEventListener('resize', () => cerrar());
})();
