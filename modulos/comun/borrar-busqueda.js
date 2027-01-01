// Buscadores: una x a la derecha para borrar el texto (pedido de Somar, 22-dic-2026).
// Se aplica sola a todo campo de búsqueda (placeholder o etiqueta que empieza con "Buscar", type="search" o data-busca), también a los que se pintan después.
(function(){
  const SEL = ['input[placeholder^="Buscar" i]', 'input[aria-label^="Buscar" i]', 'input[type=search]', 'input[data-busca]']
    .map(x => x + ':not([type=date]):not([type=number]):not([data-cbi])').join(', ');
  const css = document.createElement('style');
  css.textContent = `.qx-w{position:relative;display:flex;align-items:center;flex:1 1 auto;min-width:0}
.qx-w>input{flex:1 1 auto;min-width:0;width:100%;padding-right:32px !important}
.qx{position:absolute;right:2px;top:50%;transform:translateY(-50%);width:28px;height:28px;border:0;border-radius:50%;background:transparent;color:var(--muted,#8a94a6);display:none;align-items:center;justify-content:center;cursor:pointer;padding:0}
.qx span{width:20px;height:20px;border-radius:50%;background:var(--line,#dfe4ec);color:var(--ink2,#3b4a63);display:flex;align-items:center;justify-content:center;font:700 15px/1 Inter,sans-serif}
.qx:hover span{background:var(--ink2,#3b4a63);color:#fff}
.qx-w.qx-on .qx{display:flex}
input[type=search]::-webkit-search-cancel-button{-webkit-appearance:none;display:none}`;
  document.head.appendChild(css);

  const sync = i => { const w = i.parentElement; if (w && w.classList.contains('qx-w')) w.classList.toggle('qx-on', !!i.value && !i.disabled && !i.readOnly); };
  function poner(i){
    if (i.dataset.qx || !i.parentElement) return;
    i.dataset.qx = '1';
    // 1-ene-2027: sin autocompletar del navegador ni corrector/sugerencias del teclado, que metían palabras que no se escribieron
    [['autocomplete', 'off'], ['autocorrect', 'off'], ['autocapitalize', 'off'], ['spellcheck', 'false']].forEach(([k, v]) => { if (!i.hasAttribute(k)) i.setAttribute(k, v); });
    // Mover el campo dentro del contenedor le quita el foco. Muchas pantallas vuelven a pintar el buscador en cada tecla
    // y le devuelven el foco; si aquí no se devuelve otra vez, el cursor se pierde tras la primera letra (arreglo 22-dic-2026).
    const foco = document.activeElement === i; let a = null, z = null, dir;
    if (foco){ try { a = i.selectionStart; z = i.selectionEnd; dir = i.selectionDirection; } catch(e){} }
    const w = document.createElement('span'); w.className = 'qx-w';
    i.parentElement.insertBefore(w, i); w.appendChild(i);
    if (foco && document.activeElement !== i){ try { i.focus({ preventScroll:true }); if (a != null) i.setSelectionRange(a, z, dir || 'none'); } catch(e){} }
    const b = document.createElement('button'); b.type = 'button'; b.className = 'qx'; b.tabIndex = -1;
    b.setAttribute('aria-label', 'Borrar búsqueda'); b.title = 'Borrar'; b.innerHTML = '<span>×</span>';
    b.addEventListener('pointerdown', e => e.preventDefault());
    b.addEventListener('click', e => { e.preventDefault(); e.stopPropagation(); i.value = '';
      ['input', 'keyup', 'search', 'change'].forEach(t => i.dispatchEvent(new Event(t, { bubbles:true })));
      sync(i); i.focus(); });
    w.appendChild(b); sync(i);
  }
  const revisar = n => { if (n.nodeType !== 1) return; if (n.matches && n.matches(SEL)) poner(n); n.querySelectorAll && n.querySelectorAll(SEL).forEach(poner); };
  document.addEventListener('input', e => { if (e.target.matches && e.target.matches(SEL)){ poner(e.target); sync(e.target); } }, true);
  const arrancar = () => { revisar(document.body);
    new MutationObserver(ms => { for (const m of ms) m.addedNodes.forEach(revisar); }).observe(document.body, { childList:true, subtree:true }); };
  if (document.body) arrancar(); else document.addEventListener('DOMContentLoaded', arrancar);
})();
