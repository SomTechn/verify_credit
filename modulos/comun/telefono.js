/* Teléfonos: componente reutilizable (clientes, solicitudes, referencias, etc.)
   Expone window.Tel. No depende de ningún módulo; solo usa esc() de la app si existe.
   La tabla de países debe coincidir con la función _tel_largo_ok de la base de datos. */
(function(){
  const esc = s => (window.esc ? window.esc(s) : String(s == null ? '' : s).replace(/[&<>"']/g, c => ({ '&':'&amp;', '<':'&lt;', '>':'&gt;', '"':'&quot;', "'":'&#39;' }[c])));

  // iso, nombre, código de llamada, largo mínimo y máximo del número nacional
  const PAISES = [
    { iso:'HN', n:'Honduras', c:'504', min:8, max:8 },
    { iso:'AR', n:'Argentina', c:'54', min:10, max:10 },
    { iso:'BR', n:'Brasil', c:'55', min:10, max:11 },
    { iso:'CL', n:'Chile', c:'56', min:9, max:9 },
    { iso:'CO', n:'Colombia', c:'57', min:10, max:10 },
    { iso:'CR', n:'Costa Rica', c:'506', min:8, max:8 },
    { iso:'CU', n:'Cuba', c:'53', min:8, max:8 },
    { iso:'EC', n:'Ecuador', c:'593', min:9, max:9 },
    { iso:'SV', n:'El Salvador', c:'503', min:8, max:8 },
    { iso:'ES', n:'España', c:'34', min:9, max:9 },
    { iso:'US', n:'Estados Unidos y Canadá', c:'1', min:10, max:10 },
    { iso:'FR', n:'Francia', c:'33', min:9, max:9 },
    { iso:'DE', n:'Alemania', c:'49', min:10, max:11 },
    { iso:'GT', n:'Guatemala', c:'502', min:8, max:8 },
    { iso:'IT', n:'Italia', c:'39', min:9, max:10 },
    { iso:'MX', n:'México', c:'52', min:10, max:10 },
    { iso:'NI', n:'Nicaragua', c:'505', min:8, max:8 },
    { iso:'PA', n:'Panamá', c:'507', min:7, max:8 },
    { iso:'PE', n:'Perú', c:'51', min:9, max:9 },
    { iso:'GB', n:'Reino Unido', c:'44', min:10, max:10 },
    { iso:'VE', n:'Venezuela', c:'58', min:10, max:10 }
  ];
  const OTRO = { iso:'XX', n:'Otro país', c:'', min:7, max:14 };
  const CODIGOS = PAISES.map(p => p.c).sort((a, b) => b.length - a.length);

  const digitos = s => String(s == null ? '' : s).replace(/\D/g, '');
  const porCodigo = c => PAISES.find(p => p.c === String(c)) || null;
  const largo = c => { const p = porCodigo(c); return p ? [p.min, p.max] : [OTRO.min, OTRO.max]; };
  const valido = (c, num) => { const n = digitos(num).length, [a, b] = largo(c); return n >= a && n <= b; };
  const texto = (c, num) => String(c) === '504' ? digitos(num) : '+' + digitos(c) + digitos(num);

  // Convierte un texto ("3294-7099", "50432947099", "+1 305 555 1234") en {codigo, numero}, o null si no se entiende
  function parse(txt){
    const t = String(txt == null ? '' : txt).trim(), d = digitos(t);
    if (!d) return null;
    if (t.startsWith('+')){
      for (const k of CODIGOS) if (d.startsWith(k) && valido(k, d.slice(k.length))) return { codigo:k, numero:d.slice(k.length) };
      return null;
    }
    const n = d.length === 11 && d.startsWith('504') ? d.slice(3) : d;
    return valido('504', n) ? { codigo:'504', numero:n } : null;
  }

  function formato(c, num){
    const n = digitos(num);
    if (String(c) === '504') return n.length === 8 ? n.slice(0, 4) + '-' + n.slice(4) : n;
    if (String(c) === '1' && n.length === 10) return `+1 ${n.slice(0, 3)} ${n.slice(3, 6)} ${n.slice(6)}`;
    return `+${c} ${n}`;
  }
  const nombrePais = (c, iso) => { const p = porCodigo(c); return p ? p.n : (iso && iso !== 'XX' ? iso : `Código +${c}`); };

  const SVG_TEL = '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M5 4h4l2 5-2.5 1.5a11 11 0 0 0 5 5L15 13l5 2v4a2 2 0 0 1-2 2A16 16 0 0 1 3 6a2 2 0 0 1 2-2"/></svg>';
  const SVG_WA = '<svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M21 11.5a8.4 8.4 0 0 1-12.4 7.4L3 21l2.1-5.6A8.5 8.5 0 1 1 21 11.5z"/><path d="M9 9.5c.3 2.2 1.9 4 4.5 4.7l1-1.2 1.6.8"/></svg>';

  // Botones de llamar y WhatsApp. Acepta un texto o un {codigo, numero}. Si el número no está completo no muestra nada.
  function contacto(t, quien){
    const p = t && typeof t === 'object' ? { codigo:String(t.codigo), numero:digitos(t.numero) } : parse(t);
    if (!p || !valido(p.codigo, p.numero)) return '';
    const n = p.codigo + p.numero, q = esc(quien || 'el contacto');
    return `<span class="tel-cto"><a class="tel-btn" href="tel:+${n}" aria-label="Llamar a ${q}" title="Llamar">${SVG_TEL}</a><a class="tel-btn wa" href="https://wa.me/${n}" target="_blank" rel="noopener" aria-label="WhatsApp de ${q}" title="Abrir WhatsApp">${SVG_WA}</a></span>`;
  }

  // Campo de teléfono. Con conPais muestra el selector de país (y código propio si elige "Otro país").
  // Sin conPais el número es de Honduras (+504).
  function campo(id, o = {}){
    const iso = o.iso || 'HN', cod = o.codigo || '504';
    const sel = iso === 'XX' || !porCodigo(cod) ? 'XX' : (PAISES.find(p => p.c === cod && p.iso === iso) || porCodigo(cod)).iso;
    const pre = o.conPais
      ? `<select id="${id}P" aria-label="País">${PAISES.map(p => `<option value="${p.iso}" ${p.iso === sel ? 'selected' : ''}>${esc(p.n)} (+${p.c})</option>`).join('')}<option value="XX" ${sel === 'XX' ? 'selected' : ''}>${OTRO.n}</option></select>
         <input id="${id}C" class="tel-otro" inputmode="numeric" placeholder="Código, ej. 81" value="${sel === 'XX' ? esc(cod) : ''}" ${sel === 'XX' ? '' : 'hidden'} aria-label="Código del país">`
      : '<span class="tel-pre">+504</span>';
    return `<div class="tel-campo ${o.conPais ? 'con-pais' : ''}">${pre}<input id="${id}N" inputmode="tel" autocomplete="off" placeholder="Número" value="${esc(o.numero || '')}"></div><div class="tel-ayuda" id="${id}H" aria-live="polite"></div>`;
  }

  function ayuda(codigo, num){
    const n = digitos(num).length, [a, b] = largo(codigo);
    if (!n) return { txt:'', ok:false };
    if (n < a) return { txt:`Faltan ${a - n} ${a - n === 1 ? 'dígito' : 'dígitos'}`, ok:false };
    if (n > b) return { txt:`Sobran ${n - b} ${n - b === 1 ? 'dígito' : 'dígitos'}`, ok:false };
    return { txt:'Número completo', ok:true };
  }

  // Estado actual del campo: {iso, codigo, numero}
  function estado(root, id){
    const p = root.querySelector('#' + id + 'P');
    if (!p) return { iso:'HN', codigo:'504', numero:digitos(root.querySelector('#' + id + 'N').value) };
    const otro = p.value === 'XX';
    return { iso:p.value, codigo:otro ? digitos(root.querySelector('#' + id + 'C').value) : (PAISES.find(x => x.iso === p.value) || {}).c, numero:digitos(root.querySelector('#' + id + 'N').value) };
  }

  // Activa el aviso de "faltan N dígitos" y el cambio de país
  function enlazar(root, id){
    const h = root.querySelector('#' + id + 'H'), n = root.querySelector('#' + id + 'N'), p = root.querySelector('#' + id + 'P'), c = root.querySelector('#' + id + 'C');
    const pintar = () => {
      const e = estado(root, id), a = e.codigo ? ayuda(e.codigo, e.numero) : { txt:e.numero ? 'Escriba el código del país' : '', ok:false };
      h.textContent = a.txt; h.className = 'tel-ayuda' + (a.txt ? (a.ok ? ' ok' : ' mal') : '');
      const [mn, mx] = e.codigo ? largo(e.codigo) : [OTRO.min, OTRO.max];
      n.placeholder = mn === mx ? `${mn} dígitos` : `${mn} a ${mx} dígitos`;
      n.maxLength = 24;
    };
    n.addEventListener('input', pintar);
    if (p) p.addEventListener('change', () => { if (c) { c.hidden = p.value !== 'XX'; if (p.value === 'XX') c.focus(); } pintar(); });
    if (c) c.addEventListener('input', pintar);
    pintar();
  }

  // Valida y devuelve {ok, iso, codigo, numero, error}
  function leer(root, id){
    const e = estado(root, id);
    if (!e.numero) return { ok:false, error:'Escriba el número' };
    if (!e.codigo) return { ok:false, error:'Escriba el código del país' };
    if (!valido(e.codigo, e.numero)){ const a = ayuda(e.codigo, e.numero); return { ok:false, error:`El número no está completo para +${e.codigo}: ${a.txt.toLowerCase()}` }; }
    return { ok:true, iso:e.iso, codigo:e.codigo, numero:e.numero };
  }

  window.Tel = { PAISES, digitos, valido, largo, parse, texto, formato, nombrePais, contacto, campo, enlazar, leer, ayuda };
})();
