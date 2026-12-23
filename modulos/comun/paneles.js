// Paneles que se ajustan con el mouse (23-dic-2026, Somar: "quiero que esos paneles se puedan ajustar con el mouse").
// Una barrita entre dos paneles: se arrastra para cambiar el ancho, doble clic vuelve al tamaño normal.
// El ancho queda guardado en este equipo (localStorage) para la próxima vez.
const Paneles = (() => {
  const LS = 'vc_paneles';
  const leer = () => { try { return JSON.parse(localStorage.getItem(LS) || '{}'); } catch(e){ return {}; } };
  const guardar = (k, v) => { const o = leer(); if (v == null) delete o[k]; else o[k] = Math.round(v); try { localStorage.setItem(LS, JSON.stringify(o)); } catch(e){} };
  const div = clave => `<div class="pn-div" data-pn="${clave}" role="separator" aria-orientation="vertical" aria-label="Ajustar el ancho de los paneles" tabindex="0" title="Arrastre para ajustar el ancho · doble clic para volver al tamaño normal"><i></i></div>`;
  // op: { cont: elemento donde se pone la variable CSS, v: nombre de la variable ('--x'), panel: elemento cuyo ancho cambia,
  //       lado: 'izq' si el panel está a la izquierda del divisor, 'der' si está a la derecha; min y max en px (max puede ser función) }
  function enlazar(d, op){
    if (!d || d._pn) return; d._pn = true;
    const clave = d.dataset.pn, maxPx = () => typeof op.max === 'function' ? op.max() : (op.max || 9999);
    const poner = w => { const x = Math.max(op.min || 160, Math.min(maxPx(), w)); op.cont.style.setProperty(op.v, x + 'px'); return x; };
    const g = leer()[clave]; if (g) poner(g);
    let x0 = 0, w0 = 0, ult = null;
    const mover = e => { const dx = e.clientX - x0; ult = poner(op.lado === 'izq' ? w0 + dx : w0 - dx); };
    const soltar = () => { document.removeEventListener('pointermove', mover); document.removeEventListener('pointerup', soltar);
      document.body.classList.remove('pn-arrastrando'); d.classList.remove('on'); if (ult != null) guardar(clave, ult); };
    d.addEventListener('pointerdown', e => { if (e.button !== 0) return; e.preventDefault(); x0 = e.clientX; w0 = op.panel.getBoundingClientRect().width; ult = null;
      document.body.classList.add('pn-arrastrando'); d.classList.add('on');
      document.addEventListener('pointermove', mover); document.addEventListener('pointerup', soltar); });
    d.addEventListener('dblclick', () => { op.cont.style.removeProperty(op.v); guardar(clave, null); });
    d.addEventListener('keydown', e => { if (e.key !== 'ArrowLeft' && e.key !== 'ArrowRight') return; e.preventDefault();
      const w = op.panel.getBoundingClientRect().width, paso = (e.key === 'ArrowRight') === (op.lado === 'izq') ? 24 : -24; guardar(clave, poner(w + paso)); });
  }
  return { div, enlazar };
})();
