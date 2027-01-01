// Buscadores quietos (1-ene-2027, Somar con video del celular: "Corrijamos eso en los buscadores mira, también pasa que se escriben cosas raras").
//
// Problema: muchas pantallas vuelven a pintar todo (innerHTML) en cada tecla del buscador y luego le devuelven el foco a un
// campo NUEVO. En Android, al perder el foco aunque sea un instante, el teclado se reinicia: vuelve a las letras si se estaba
// escribiendo con números, y la palabra que el teclado iba armando (sugerencias, tildes, corrector) queda a medias y se mete
// repetida o cortada ("cosas raras").
//
// Arreglo para todos los buscadores a la vez: cuando se pinta un contenedor que tiene adentro el buscador donde se está
// escribiendo, y lo nuevo trae el mismo buscador (mismo id), ese campo NO se cambia: se cambia todo lo que está alrededor.
// El campo sigue siendo el mismo, con su foco, su cursor y lo que el teclado está armando; solo se le copian los atributos nuevos.
// Si la forma de la pantalla cambió (no se puede ubicar el campo en lo nuevo), se pinta como siempre.
(function(){
  const SEL = ['input[placeholder^="Buscar" i]', 'input[aria-label^="Buscar" i]', 'input[type=search]', 'input[data-busca]'].join(', ');
  const d = Object.getOwnPropertyDescriptor(Element.prototype, 'innerHTML');
  if (!d || !d.set || !d.get) return;
  const poner = d.set, cssEsc = (typeof CSS !== 'undefined' && CSS.escape) ? CSS.escape : (x => String(x).replace(/[^\w-]/g, '\\$&'));

  const esBuscador = a => !!a && a.tagName === 'INPUT' && !/^(date|number|checkbox|radio|range|color|file)$/i.test(a.type) && a.matches(SEL);
  const clave = a => a.id ? '#' + cssEsc(a.id) : a.dataset.hf ? `input[data-hf="${cssEsc(a.dataset.hf)}"]` : null;
  const marca = a => a.id ? `id="${a.id}"` : `data-hf="${a.dataset.hf}"`;

  // Copia los atributos de lo nuevo al elemento que se queda (sin tocar el value del campo ni las marcas propias)
  function atributos(viejo, nuevo, guardar){
    for (const at of [...viejo.attributes]) if (!nuevo.hasAttribute(at.name) && !guardar.includes(at.name)) viejo.removeAttribute(at.name);
    for (const at of [...nuevo.attributes]) if (at.name !== 'value' && viejo.getAttribute(at.name) !== at.value) viejo.setAttribute(at.name, at.value);
  }
  // Deja en «vivo» los hijos de «nuevoPadre», pero en el lugar de «nuevoHijo» queda «queda» (que nunca se mueve)
  function hijos(vivo, queda, nuevoPadre, nuevoHijo){
    const l = [...nuevoPadre.childNodes], i = l.indexOf(nuevoHijo);
    for (const c of [...vivo.childNodes]) if (c !== queda) vivo.removeChild(c);
    const antes = document.createDocumentFragment(), despues = document.createDocumentFragment();
    l.slice(0, i).forEach(c => antes.appendChild(c));
    l.slice(i + 1).forEach(c => despues.appendChild(c));
    vivo.insertBefore(antes, queda); vivo.appendChild(despues);
  }

  function conservar(cont, html){
    const a = document.activeElement;
    if (!esBuscador(a) || a === cont || !cont.isConnected || !cont.contains(a)) return false;
    const k = clave(a); if (!k || !String(html).includes(marca(a))) return false;
    const t = document.createElement('template'); poner.call(t, html);
    const n = t.content.querySelector(k); if (!n || n.tagName !== 'INPUT') return false;
    // El campo puede estar envuelto por la x de borrar (modulos/comun/borrar-busqueda.js): se queda el envoltorio completo
    const P = a.parentElement && a.parentElement.classList.contains('qx-w') ? a.parentElement : a;
    const vivos = [], nuevos = [];
    for (let e = P; e && e !== cont; e = e.parentElement) vivos.unshift(e);
    for (let e = n; e; e = e.parentElement) nuevos.unshift(e);
    if (vivos[0] && vivos[0].parentElement !== cont) return false;
    if (vivos.length !== nuevos.length) return false;
    for (let i = 0; i < vivos.length - 1; i++) if (vivos[i].tagName !== nuevos[i].tagName) return false;
    let pv = cont, pn = t.content;
    for (let i = 0; i < vivos.length; i++){
      hijos(pv, vivos[i], pn, nuevos[i]);
      if (i < vivos.length - 1) atributos(vivos[i], nuevos[i], []);
      pv = vivos[i]; pn = nuevos[i];
    }
    atributos(a, n, ['data-qx', 'autocomplete', 'autocorrect', 'autocapitalize', 'spellcheck']);   // las que pone borrar-busqueda.js se quedan
    // Lo escrito se respeta. Solo si la pantalla trae otro texto (no el mismo ni el comienzo de lo que se sigue escribiendo)
    // se pone el de la pantalla, por ejemplo cuando se limpió la búsqueda.
    const v = n.getAttribute('value') || '';
    if (a.value !== v && (v === '' || !a.value.startsWith(v))) a.value = v;
    const w = a.parentElement; if (w && w.classList.contains('qx-w')) w.classList.toggle('qx-on', !!a.value);
    return true;
  }

  Object.defineProperty(Element.prototype, 'innerHTML', {
    configurable: true, enumerable: d.enumerable, get: d.get,
    set(html){
      let hecho = false;
      try { hecho = conservar(this, html); } catch(e){ hecho = false; }
      if (!hecho) poner.call(this, html);
    }
  });

  // Después de pintar, las pantallas le vuelven a poner el cursor al buscador. Si el campo es el mismo y el cursor ya está
  // ahí, no se toca: moverlo mientras el teclado arma una palabra también la corta.
  const ssr = HTMLInputElement.prototype.setSelectionRange;
  HTMLInputElement.prototype.setSelectionRange = function(i, f, dir){
    try { if (this === document.activeElement && this.selectionStart === i && this.selectionEnd === f && esBuscador(this)) return; } catch(e){}
    return ssr.apply(this, arguments);
  };
})();
