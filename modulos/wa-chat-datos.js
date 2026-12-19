// =====================================================================================================
// VerifyCredit · WhatsApp · Empresa y sector donde vive, leídos del chat (pedido de Somar 19-dic-2026)
// Lo que el cliente ya escribió en la conversación («Trabajo en Coficab», «Colonia Usula, La Lima»…) llena solo
// la empresa, la ciudad, el sector y la colonia del perfil cuando todavía están vacíos. La asistente o la asesora
// lo confirma: cada dato lleva la marca «del chat» y el mensaje de donde salió. Si lo cambia o lo borra, no se
// vuelve a llenar. No se guarda nada hasta que ella guarda el perfil o lo pasa a la asesora.
// Se lee con reglas (sin IA ni costo): etiquetas como «Lugar de trabajo», frases como «trabajo en» o «vivo en»,
// las listas de empresas y lugares de VerifyCredit, y las respuestas cortas que siguen a nuestro mensaje de requisitos.
// waLeerChat es pura (se prueba sin la app). Usa del index: WA, S, norm, CIUDADES_BASE, waTiene, esc.
// =====================================================================================================

const WCD = { cache:{}, no:{} };
const wcdN = s => String(s || '').normalize('NFD').replace(/[\u0300-\u036f]/g, '').toLowerCase().replace(/[^a-z0-9#]+/g, ' ').replace(/\s+/g, ' ').trim();
const wcdEsc = s => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');
const wcdHay = (txtN, fraseN) => !!fraseN && (' ' + txtN + ' ').includes(' ' + fraseN + ' ');

// Nombres de ciudad como los escriben los clientes
const WCD_ALIAS = { 'sps':'San Pedro Sula', 's p s':'San Pedro Sula', 'san pedro':'San Pedro Sula', 'sanpedro':'San Pedro Sula', 'san pedro sula':'San Pedro Sula',
  'villa nueva':'Villanueva', 'lima':'La Lima', 'teguz':'Tegucigalpa', 'tegus':'Tegucigalpa', 'tgu':'Tegucigalpa', 'progreso':'El Progreso', 'ceiba':'La Ceiba',
  'puerto cortes':'Puerto Cortés', 'cofradia':'Cofradía', 'chamelecon':'San Pedro Sula' };
const WCD_DEPTOS = ['atlantida','choluteca','colon','comayagua','copan','el paraiso','francisco morazan','gracias a dios','intibuca','islas de la bahia','lempira','ocotepeque','olancho','santa barbara','yoro','cortes','cortez'];   // sin «Valle» ni «La Paz»: también son colonias y nombres de empresa
// Palabras con que empieza una frase, no un nombre de empresa
const WCD_FRASE = /^(yo|tengo|soy|mire|mira|ya|le|lo|los|las|la identidad|en un|ahorita|ahora|permit|gracias|ok|okey|oki|si|sii+|no|buen|buenas|buenos|hola|estoy|es que|pero|y|me|mi|mis|cuanto|cuanta|como|donde|que|cual|cuando|aqui|ahi|alli|este|esta|esto|eso|esos|esas|ese|una consulta|disculpe|perdon|claro|listo|perfecto|entendido|dale|bueno|bien|solo|tambien|igual|todavia|aun|necesito|quiero|quisiera|puedo|podria|se lo|se los|te|nos|usted|ustedes|el prestamo|prestamo|gano|trabajo|vivo|de|con|por|para|en|a|al|del|son|fue|era|seria|hay|tiene|tienen|ocupo|envio|mando|adjunto|se|bibo|bivo|lugar|sector|colonia|direccion)( |$)/;
// Respuestas que no dicen el nombre de la empresa
const WCD_GENERICA = /^(fabrica|una fabrica|maquila|una maquila|empresa|una empresa|negocio propio|negocio|independiente|comerciante|propio|mi casa|casa|seguridad|privada|empresa privada|gobierno|planta|bodega|oficina|tienda|call center|construccion|taxi|mototaxi)$/;
const WCD_CORTO_NO = /^(ok|okey|oki|si+|no|ya|gracias|muchas gracias|bendiciones|buen dia|buenos dias|buenas tardes|buenas noches|buenas|hola|esta bien|perfecto|entendido|claro|listo|dale|amen|feliz dia|feliz tarde|lempiras|lps|mensual|quincenal|semanal|al mes|efectivo|transferencia|planilla|cheque|deposito|identidad|comprobantes?|vouchers?|bauchers?|estados? de cuenta)$/;
// Nuestros mensajes que piden el lugar de trabajo o donde vive
const WCD_PIDE_EMP = /lugar de trabajo|donde trabaja|nombre de (la )?empresa|empresa donde|en que empresa|para que empresa/;
const WCD_PIDE_VIV = /sector y ciudad|donde vive|ciudad donde|sector donde|colonia donde|en que colonia|en que sector/;

function wcdCatalogos(empresas, lugares, ciudadesBase){
  const ciu = new Map();
  Object.values(ciudadesBase || {}).flat().forEach(c => ciu.set(wcdN(c), c));
  (lugares || []).forEach(x => { if (x.ciudad && !ciu.has(wcdN(x.ciudad))) ciu.set(wcdN(x.ciudad), x.ciudad); });
  Object.entries(WCD_ALIAS).forEach(([a, c]) => { if (!ciu.has(a)) ciu.set(a, c); });
  ciu.delete('yoro'); ciu.delete('santa barbara'); ciu.delete('fesitrahn');   // también son departamento o colonia: se leen aparte
  const ciuL = [...ciu.entries()].sort((a, b) => b[0].length - a[0].length);
  const NO_VAR = new Set(['claro','sula','oficinas','propietaria','termica','pepsi','sinai']);
  const emp = [];
  (empresas || []).forEach(e => { const n = e.nombre || e; String(n).split(/[()\/]+/).map(v => wcdN(v.replace(/\/\//g, ' '))).filter(v => v.length >= 5 && !NO_VAR.has(v)).forEach(v => emp.push([v, String(n).trim()])); });
  emp.sort((a, b) => b[0].length - a[0].length);
  const pre = /^(res|residencial|col|colonia|barrio|bo|urb|urbanizacion) /;
  const lug = [];
  (lugares || []).forEach(x => {
    if (x.colonia){ const v = wcdN(x.colonia).replace(pre, ''); if (v.length >= 4) lug.push({ v, k:'colonia', x }); }
    if (x.sector){ const v = wcdN(x.sector).replace(pre, ''); if (v.length >= 4) lug.push({ v, k:'sector', x }); }
  });
  lug.sort((a, b) => b.v.length - a.v.length);
  return { ciuL, emp, lug };
}

// Ciudad que se nombra en el texto (la primera que aparece)
function wcdCiudad(tN, cat){
  let mejor = null;
  cat.ciuL.forEach(([a, c]) => { const i = (' ' + tN + ' ').indexOf(' ' + a + ' '); if (i >= 0 && (!mejor || i < mejor.i)) mejor = { i, a, c }; });
  return mejor;
}
const wcdDepto = tN => WCD_DEPTOS.find(d => wcdHay(tN, d)) || '';
const wcdLimpia = s => String(s || '').replace(/^[\s:;,.\-–•*=()]+|[\s:;,.\-–•*=(]+$/g, '').replace(/\s+/g, ' ').trim();
const wcdCap = s => s ? s.charAt(0).toUpperCase() + s.slice(1) : s;

// Quita del final del nombre de la empresa la ciudad o el departamento («Coficab sps» → «Coficab»)
function wcdSinCiudad(v, cat){
  let s = wcdLimpia(v), cambio = true;
  while (cambio && s){
    cambio = false;
    const sN = wcdN(s);
    for (const [a] of cat.ciuL.concat([['cortes'], ['cortez']])){
      if (sN.endsWith(' ' + a)){ const pal = a.split(' ').length; s = wcdLimpia(s.split(/\s+/).slice(0, -pal).join(' ')); cambio = true; break; }
    }
  }
  return s;
}
function wcdEmpCatalogo(vN, cat){
  if (!vN) return null;
  for (const [v, n] of cat.emp){ if (vN === v || (vN.length >= 5 && wcdHay(v, vN))) return n; }
  return null;
}
function wcdEmpresaDe(v, cat){
  let s = wcdLimpia(String(v).split(/\n/)[0]);
  s = s.split(/\s+(?=(?:y\s+)?(?:vivo|bibo|resido|mi casa|sector\s|col(?:onia)?\.?\s|en\s+(?:la\s+)?col|desde\s|hace\s|tengo\s|con\s+\d|gano\s|con el cargo|cargo\s|como\s|en el [aá]rea|[aá]rea\s|aria\s|puesto\s|actualmente\s))/i)[0];
  s = s.replace(/^(?:en|para)\s+/i, '').replace(/^(?:la|una|un)\s+empresa\s+(?:llamada\s+|de\s+nombre\s+)?/i, '').replace(/^empresa\s*[:\-]\s*/i, '');
  const enLista = wcdEmpCatalogo(wcdN(s), cat) || wcdEmpCatalogo(wcdN(s).replace(/^(la|el|los|las) /, ''), cat); if (enLista) return enLista;
  if (!/\b(de|del)\s+\S+\s*$/i.test(s)) s = wcdSinCiudad(s, cat);   // «Municipalidad de Choloma» se deja entera
  const sN = wcdN(s);
  if (!sN || s.length < 2 || s.length > 60 || sN.split(' ').length > 8 || WCD_CORTO_NO.test(sN) || WCD_GENERICA.test(sN)) return null;
  return wcdEmpCatalogo(sN, cat) || wcdCap(s);
}

// Lee un texto de lugar: ciudad, sector y colonia (con las listas de lugares cuando coinciden)
function wcdLugarDe(txt, cat){
  // Lo que va después de «más adelante de…», «frente a…» es una referencia, no donde vive
  const base = String(txt).split(/\b(?:m[aá]s adelante|frente|cerca|contiguo|detr[aá]s|a la par|por la|por el|entre)\b/i)[0];
  const tN = wcdN(base), ci = wcdCiudad(tN, cat), dep = wcdDepto(wcdN(txt));
  if (!ci && dep && dep !== 'cortes' && dep !== 'cortez') return { fuera:true };   // otro departamento: no se llena, solo se avisa
  const o = {};
  if (ci) o.ciudad = ci.c;
  const corte = '(?=\\s*(?:,|\\.(?:\\s|$)|;|\\n|$|\\bsector\\b|\\b\\d+\\s*(?:ave|avenida|calle|cl)\\b|\\b(?:' + cat.ciuL.map(([a]) => wcdEsc(a)).join('|') + ')\\b))';
  const txtN = base.normalize('NFD').replace(/[\u0300-\u036f]/g, '');
  // Lo que escribió después de «colonia», «residencial», «barrio» o «sector»
  const mc = txtN.match(new RegExp('\\b(col(?:onia)?|res(?:idencial)?|re\\w*den\\w*ial|barrio|bo|urb(?:anizaci[oó]n)?)\\b\\.?\\s*([^,.;\\n]{2,40}?)' + corte, 'i'));
  if (mc && wcdN(mc[2])){ const pre = /^re/i.test(mc[1]) ? 'Res ' : /^(barrio|bo)$/i.test(mc[1]) ? 'Barrio ' : ''; o.colonia = pre + wcdCap(wcdLimpia(mc[2])); }
  const ms = txtN.match(new RegExp('\\bsector\\s+([^,.;\\n]{2,30}?)' + corte, 'i'));
  if (ms && wcdN(ms[1]) && !/^(donde|en que|de)\b/i.test(ms[1])) o.sector = wcdCap(wcdLimpia(ms[1]));
  // Lista de lugares: la coincidencia más larga dentro de la misma ciudad
  const enCiudad = x => !o.ciudad || wcdN(x.ciudad) === wcdN(o.ciudad);
  const hit = cat.lug.find(l => enCiudad(l.x) && wcdHay(tN, l.v) && !(ci && l.v === ci.a));
  if (hit){
    if (!o.ciudad) o.ciudad = hit.x.ciudad;
    const colN = o.colonia ? wcdN(o.colonia) : '';
    if (hit.k === 'colonia' && (!o.colonia || wcdHay(colN, hit.v))){ o.colonia = hit.x.colonia.trim().replace(/,$/, ''); if (hit.x.sector && !o.sector) o.sector = hit.x.sector; }
    else if (!o.sector) o.sector = hit.x.sector || hit.x.colonia;
  }
  // «Vivo en Lomas de Santa Fe», «Choloma, López Arellano»: lo que queda al quitar la ciudad
  if (!o.colonia && !o.sector){
    let r = txtN.replace(/^.*?\b(?:vivo|bibo|bivo|resido|radico|soy de|mi casa (?:es|esta) en)\s+(?:en\s+)?/i, '');
    cat.ciuL.forEach(([a]) => { r = r.replace(new RegExp('(^|[^a-z])' + wcdEsc(a).replace(/ /g, '\\s+') + '(?=[^a-z]|$)', 'ig'), '$1'); });
    WCD_DEPTOS.forEach(d => { r = r.replace(new RegExp('(^|[^a-z])' + d.replace(/ /g, '\\s+') + '(?=[^a-z]|$)', 'ig'), '$1'); });
    r = wcdLimpia(r.replace(/^[\s,.;:\-]*(?:en\s+(?:la\s+|el\s+)?)?/i, '').replace(/[\s,.;:\-]+(?:en|de)?\s*$/i, ''));
    if (r && r.length >= 3 && r.length <= 40 && wcdN(r).split(' ').length <= 6 && !WCD_FRASE.test(wcdN(r))) o.colonia = wcdCap(r);
  }
  return o;
}

const WCD_ETQ_EMP = /^\s*[-•*\d.)\s]*(?:mi\s+)?(?:lugar\s+(?:de|donde)\s+trabaj[oa]|lugar\s+de\s+labores|donde\s+trabaj[oa]|nombre\s+de\s+(?:la\s+)?empresa|empresa\s+donde\s+trabaj[oa]|empresa|trabajo|labor[oa])\b\s*(:|-|=|es\b)?\s*(.*)$/i;
const WCD_ETQ_VIV = /^\s*[-•*\d.)\s]*(?:mi\s+)?(?:(?:sector|lugar|colonia)\s+(?:y\s+ciudad\s+)?(?:donde|en\s+que)\s+(?:vivo|resido)|sector\s+y\s+ciudad(?:\s+donde\s+vivo)?|direcci[oó]n|domicilio|donde\s+vivo|lugar\s+de\s+residencia)\b\s*(?::|-|=|es\b)?\s*(.*)$/i;
const wcdEsEtq = l => { const m = String(l).match(WCD_ETQ_EMP); return !!m && (!!m[1] || !wcdLimpia(m[2])); };
const WCD_MARCA = /\b(col\.?|colonia|res\.?|re\w*den\w*ial|bibo|bivo|barrio|bo\.|sector|aldea|caserio|lotificaci[oó]n|urbanizaci[oó]n|vivo|resido|radico|soy de)\b/i;

// msgs: [{ id, autor, texto, enviado_en }] en orden. Devuelve { empresa:{v, txt, id}, ciudad, sector, colonia, fuera }
function waLeerChat(msgs, cat){
  const cands = { emp:[], viv:[] };
  let pideEmp = 0, pideViv = 0, orden = 0;
  const lineas = [];
  (msgs || []).forEach(m => {
    const t = String(m.texto || '').trim(); if (!t) return;
    if (m.autor !== 'cliente'){ const tN = wcdN(t); if (WCD_PIDE_EMP.test(tN)) pideEmp = 5; if (WCD_PIDE_VIV.test(tN)) pideViv = 5; return; }
    // Líneas y frases (sin partir «col. Zorzales» ni «7 ave.»)
    const partes = t.split(/\n+/).flatMap(l => l.split(/(?<!\b(?:col|res|bo|ave|av|blvd|no|urb|sr|sra|dr|lic|ing))\.\s+(?=[A-Za-zÁÉÍÓÚÑáéíóúñ])/i)).map(s => s.trim()).filter(Boolean);
    partes.forEach(p => lineas.push({ p, m, pe: pideEmp > 0, pv: pideViv > 0 }));
    pideEmp = Math.max(0, pideEmp - 1); pideViv = Math.max(0, pideViv - 1);
  });
  for (let i = 0; i < lineas.length; i++){
    const { p, m, pe, pv } = lineas[i], pN = wcdN(p), sig = lineas[i + 1], ord = orden++;
    const esPregunta = /\?|¿/.test(p);
    if (!pN || WCD_CORTO_NO.test(pN)) continue;
    let usada = false;
    // 1. Etiqueta de trabajo: «Lugar de trabajo: X» o la etiqueta sola y X en la línea siguiente
    const et = p.match(WCD_ETQ_EMP);
    if (et && !esPregunta){
      const rest = wcdLimpia(et[2]), suelto = /^(?:lugar|donde|nombre|empresa\s+donde|mi\s+lugar)/i.test(p.trim().replace(/^[-•*\d.)\s]+/, ''));
      const val = rest && (et[1] || suelto || /^(en|para)\s/i.test(rest)) ? rest : (!rest && sig && !WCD_ETQ_VIV.test(sig.p) && !wcdEsEtq(sig.p) ? sig.p : '');
      const v = val && !/^(de|desde|hace|tengo)\b/i.test(val) ? wcdEmpresaDe(val, cat) : null;
      if (v){ cands.emp.push({ v, txt: rest ? p : p + ' ' + sig.p, id:m.id, s:3, ord }); usada = true; if (!rest) i++; }
    }
    // 2. «Trabajo en X», «laboro para X»
    if (!usada && !esPregunta){
      const pm = p.match(/\b(?:t[rv]a[bv]aj[oa]|labor[oa]|laburo)\s+(?:actualmente\s+|ahorita\s+)?(?:en|para)\s+(.+)/i);
      if (pm){ const v = wcdEmpresaDe(pm[1], cat); if (v && !/^(la planta|la zona|una|un)\b/i.test(pm[1])){ cands.emp.push({ v, txt:p, id:m.id, s:3, ord }); usada = true; } }
    }
    // 3. «X lugar de trabajo»
    if (!usada && !esPregunta){
      const pm = p.match(/^(.+?)\s*(?:,|-|\(|es)?\s*(?:mi\s+)?lugar\s+de\s+trabajo\b/i);
      if (pm && !WCD_FRASE.test(wcdN(pm[1]))){ const v = wcdEmpresaDe(pm[1], cat); if (v){ cands.emp.push({ v, txt:p, id:m.id, s:3, ord }); usada = true; } }
    }
    // 4. Etiqueta de domicilio, «vivo en…», o un texto con colonia, residencial, sector o ciudad
    const ev = p.match(WCD_ETQ_VIV);
    if (ev && !esPregunta){
      const rest = wcdLimpia(ev[1]), val = rest || (sig && !WCD_ETQ_EMP.test(sig.p) ? sig.p : '');
      if (val){ const o = wcdLugarDe(val, cat); if (o.ciudad || o.colonia || o.sector || o.fuera){ cands.viv.push({ ...o, txt: rest ? p : p + ' ' + sig.p, id:m.id, s:3, ord }); if (!rest) i++; continue; } }
    }
    if (usada) continue;
    const ci = wcdCiudad(pN, cat), marca = WCD_MARCA.test(p), dep = wcdDepto(pN);
    const deTrabajo = /\b(trabaj|labor|planta|oficina|empresa|bodega)/i.test(p) && !/\b(vivo|resido|radico)\b/i.test(p);
    if (!esPregunta && !deTrabajo && (ci || marca || (pv && dep))){
      const o = wcdLugarDe(p, cat);
      // «Olam Honduras Villanueva Cortés» justo después de pedirle el trabajo: la empresa y la ciudad donde queda
      if (pe && ci && !marca && !o.sector && o.colonia && !cat.lug.some(l => wcdHay(pN, l.v))){
        const v = wcdEmpresaDe(p, cat); if (v){ cands.emp.push({ v, txt:p, id:m.id, s:1, ord }); cands.viv.push({ ciudad:o.ciudad, txt:p, id:m.id, s:0, ord }); continue; }
      }
      if (o.ciudad || o.colonia || o.sector || o.fuera){ cands.viv.push({ ...o, txt:p, id:m.id, s: /\b(vivo|bibo|bivo|resido|radico)\b/i.test(p) ? 3 : marca ? 2 : pv ? 2 : 1, ord }); continue; }
    }
    // 5. Empresa de la lista de VerifyCredit nombrada en cualquier parte
    const ec = !esPregunta && wcdEmpCatalogo(pN, cat);
    if (ec && pN.split(' ').length <= 12){ cands.emp.push({ v:ec, txt:p, id:m.id, s:2, ord }); continue; }
    // 6. Respuesta corta después de pedirle el lugar de trabajo («Angels Store»)
    const esLugar = pv && cat.lug.some(l => l.v.length >= 5 && wcdHay(pN, l.v));
    if (pe && !esLugar && !esPregunta && p.length >= 2 && p.length <= 60 && pN.split(' ').length <= 7 && !WCD_FRASE.test(pN) && !/\d{3,}/.test(pN)){
      const v = wcdEmpresaDe(p, cat); if (v) cands.emp.push({ v, txt:p, id:m.id, s:1, ord });
    }
    // 7. Lugar de la lista dicho suelto después de pedirle dónde vive («Cabañas»)
    if (pv && !esPregunta && pN.split(' ').length <= 6){
      const o = wcdLugarDe(p, cat); if (o.ciudad && (o.colonia || o.sector) && cat.lug.some(l => wcdHay(pN, l.v))) cands.viv.push({ ...o, txt:p, id:m.id, s:1, ord });
    }
  }
  // Lo más claro gana. Entre iguales, lo último que dijo (corrige lo anterior), salvo las respuestas cortas: ahí la primera
  const mejor = l => l.slice().sort((a, b) => (b.s - a.s) || (a.s <= 1 ? a.ord - b.ord : b.ord - a.ord))[0] || null;
  const e = mejor(cands.emp), vs = cands.viv.filter(x => !x.fuera), conCiu = vs.filter(x => x.ciudad);
  let v = mejor(conCiu.length ? conCiu : vs);
  // Si la mejor solo trae la ciudad, se completa con el sector o la colonia de otro mensaje de esa misma ciudad
  if (v && v.ciudad && !v.colonia && !v.sector){
    const otro = mejor(vs.filter(x => x !== v && (x.colonia || x.sector) && (!x.ciudad || wcdN(x.ciudad) === wcdN(v.ciudad))));
    if (otro) v = { ...v, colonia:otro.colonia, sector:otro.sector, txt2:otro.txt, id2:otro.id };
  }
  const r = {};
  if (e) r.empresa = { v:e.v, txt:e.txt, id:e.id };
  if (v){
    ['ciudad','sector','colonia'].forEach(k => { if (v[k]) r[k] = { v:v[k], txt: k !== 'ciudad' && v.txt2 && !wcdHay(wcdN(v.txt), wcdN(v[k])) ? v.txt2 : v.txt, id: k !== 'ciudad' && v.id2 && !wcdHay(wcdN(v.txt), wcdN(v[k])) ? v.id2 : v.id }; });
  }
  const f = mejor(cands.viv.filter(x => x.fuera));
  if (f && !v) r.fuera = { txt:f.txt, id:f.id };
  return r;
}

// ---------- En la app ----------
function waChatDatos(tel){
  const ms = (typeof WA !== 'undefined' && WA.msjs[tel]) || null; if (!ms) return null;
  const E = S.empresas || [], L = S.lugares || [];
  const llave = ms.length + ':' + (ms[ms.length - 1]?.id || '') + ':' + E.length + ':' + L.length;
  const c = WCD.cache[tel]; if (c && c.llave === llave) return c.d;
  if (!WCD.cat || WCD.catLlave !== E.length + ':' + L.length){ WCD.cat = wcdCatalogos(E, L, typeof CIUDADES_BASE !== 'undefined' ? CIUDADES_BASE : {}); WCD.catLlave = E.length + ':' + L.length; }
  let d = {}; try { d = waLeerChat(ms.filter(m => !m._pend), WCD.cat); } catch(e){ console.error(e); }
  WCD.cache[tel] = { llave, d };
  return d;
}
// Llena en el perfil lo que esté vacío; marca en pf.delChat de qué mensaje salió cada dato
function waChatLlenar(pf, tel){
  if (!pf || !tel) return pf;
  if (!S.lugares && typeof cargarLugares === 'function') cargarLugares().then(() => { delete WCD.cache[tel]; if (typeof waRepintar === 'function') waRepintar(); });
  if (!S.empresas && typeof cargarEmpresas === 'function') cargarEmpresas().then(() => { delete WCD.cache[tel]; if (typeof waRepintar === 'function') waRepintar(); });
  const d = waChatDatos(tel); if (!d) return pf;
  const no = WCD.no[tel] || new Set(), marca = (k, x) => { (pf.delChat ||= {})[k] = { txt:x.txt, id:x.id }; };
  if (d.empresa && !waTiene(pf.empresa) && !no.has('empresa')){ pf.empresa = d.empresa.v; marca('empresa', d.empresa); }
  // El lugar va junto: sector y colonia solo si la ciudad está vacía o es la misma
  const mismaCiu = !waTiene(pf.ciudad) || (d.ciudad && norm(pf.ciudad) === norm(d.ciudad.v)) || (!d.ciudad);
  if (d.ciudad && !waTiene(pf.ciudad) && !no.has('ciudad')){ pf.ciudad = d.ciudad.v; marca('ciudad', d.ciudad); }
  if (mismaCiu){
    if (d.sector && !waTiene(pf.sector) && !no.has('sector')){ pf.sector = d.sector.v; marca('sector', d.sector); }
    if (d.colonia && !waTiene(pf.colonia) && !no.has('colonia')){ pf.colonia = d.colonia.v; marca('colonia', d.colonia); }
  }
  if (d.fuera && !waTiene(pf.ciudad)) pf.chatFuera = d.fuera; else delete pf.chatFuera;
  return pf;
}
// Al escribir en el perfil: si cambió o borró un dato que vino del chat, se quita la marca y no se vuelve a llenar
function waChatRevisar(prev, pf, tel){
  const dc = prev?.delChat; if (!dc) return pf;
  const keep = {};
  Object.keys(dc).forEach(k => {
    if (norm(pf[k] || '') === norm(prev[k] || '')) keep[k] = dc[k];
    else (WCD.no[tel] ||= new Set()).add(k);
  });
  if (Object.keys(keep).length) pf.delChat = keep;
  if (prev.chatFuera && !waTiene(pf.ciudad)) pf.chatFuera = prev.chatFuera;
  return pf;
}
const WCD_NOM = { empresa:'Empresa', ciudad:'Ciudad', sector:'Sector', colonia:'Colonia' };
const waChatEtq = (pf, k) => pf?.delChat?.[k] ? ' <span class="wa-dc" title="Lo tomé de lo que escribió el cliente: confírmelo con él">del chat</span>' : '';
// Aviso bajo los requisitos: qué se tomó del chat y de qué mensaje
function waChatAviso(pf){
  const dc = pf?.delChat || {}, ks = Object.keys(dc), fu = pf?.chatFuera;
  if (!ks.length && !fu) return '';
  const grupos = new Map();
  ks.forEach(k => { const g = dc[k].id + '|' + dc[k].txt; if (!grupos.has(g)) grupos.set(g, { ...dc[k], ks:[] }); grupos.get(g).ks.push(WCD_NOM[k]); });
  const fila = (t, x) => `<li><b>${esc(t)}</b> <button type="button" class="wa-dc-q" data-wadcm="${esc(String(x.id || ''))}" title="Ver el mensaje en el chat">«${esc(x.txt.length > 90 ? x.txt.slice(0, 88) + '…' : x.txt)}»</button></li>`;
  return `<div class="wa-dc-box"><div class="wa-dc-t">${ks.length ? 'Lo llené con lo que escribió el cliente en el chat. Confírmelo con él antes de pasarlo.' : ''}</div>
    <ul>${[...grupos.values()].map(g => fila(g.ks.join(', '), g)).join('')}${fu ? fila('Dice que vive fuera de la zona', fu) : ''}</ul></div>`;
}
// Lleva al mensaje de donde salió el dato y lo resalta un momento
function waChatIrMsj(id){
  const b = id && document.querySelector(`#waMsjs [data-mid="${CSS.escape(String(id))}"]`); if (!b) return;
  b.scrollIntoView({ block:'center', behavior:'smooth' }); b.classList.add('wa-dc-hl'); setTimeout(() => b.classList.remove('wa-dc-hl'), 2200);
}
if (typeof module !== 'undefined') module.exports = { waLeerChat, wcdCatalogos };
