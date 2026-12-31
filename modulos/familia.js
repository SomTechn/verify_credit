// Familia y referencias entre clientes (13-dic-2026, pedido de Somar)
// En la ficha: familiares confirmados, referencias, posibles familiares que encuentra el sistema y el árbol.
// En Cobro: "Ayuda para localizar": pedirle a un familiar o referencia que el cliente nos escriba, con mensaje neutro
// (sin deuda ni montos), una vez por semana por persona y en horario permitido. Todo queda en el historial del cliente.

const FAM = { conteo:null, cargando:false };
const FAM_PAR = {
  madre:'Madre', padre:'Padre', padre_madre:'Padre o madre', hijo:'Hijo', hija:'Hija', hijo_a:'Hijo(a)',
  hermano:'Hermano', hermana:'Hermana', hermano_a:'Hermano(a)', esposo:'Esposo', esposa:'Esposa', esposo_a:'Pareja',
  abuelo:'Abuelo', abuela:'Abuela', abuelo_a:'Abuelo(a)', nieto:'Nieto', nieta:'Nieta', nieto_a:'Nieto(a)',
  tio:'Tío', tia:'Tía', tio_a:'Tío(a)', sobrino:'Sobrino', sobrina:'Sobrina', sobrino_a:'Sobrino(a)',
  primo:'Primo', prima:'Prima', primo_a:'Primo(a)', suegro:'Suegro', suegra:'Suegra', suegro_a:'Suegro(a)',
  yerno:'Yerno', nuera:'Nuera', yerno_nuera:'Yerno o nuera', cunado:'Cuñado', cunada:'Cuñada', cunado_a:'Cuñado(a)',
  otro_familiar:'Otro familiar', amigo:'Amigo(a)', vecino:'Vecino(a)', companero:'Compañero(a) de trabajo'
};
const FAM_OPC = [['Familia cercana', ['madre', 'padre', 'hijo', 'hija', 'hermano', 'hermana', 'esposa', 'esposo']],
  ['Otros familiares', ['abuela', 'abuelo', 'nieta', 'nieto', 'tia', 'tio', 'sobrina', 'sobrino', 'prima', 'primo', 'suegra', 'suegro', 'nuera', 'yerno', 'cunada', 'cunado', 'otro_familiar']],
  ['No es familia', ['amigo', 'vecino', 'companero']]];
// generación respecto al cliente: -2 abuelos, -1 padres y tíos, 0 hermanos y pareja, 1 hijos y sobrinos, 2 nietos, 9 no familia
const famGen = p => /^abuel/.test(p) ? -2 : /^(madre|padre|tio|tia|suegr)/.test(p) ? -1 : /^(herman|espos|prim|cunad)/.test(p) ? 0
  : /^(hij|sobrin|yerno|nuera)/.test(p) ? 1 : /^niet/.test(p) ? 2 : p === 'otro_familiar' ? 0 : 9;
const famPar = p => FAM_PAR[p] || (p ? String(p).charAt(0).toUpperCase() + String(p).slice(1) : 'Sin parentesco');
const famNombreCorto = n => { const p = String(n || '').trim().split(/\s+/).map(x => x.charAt(0) + x.slice(1).toLowerCase()); return p.length >= 3 ? `${p[0]} ${p[p.length - 2]}` : p.join(' '); };
const famPrimer = n => { const x = String(n || '').trim().split(/\s+/)[0] || ''; return x.charAt(0).toUpperCase() + x.slice(1).toLowerCase(); };
function famEstadoChip(e, corto){
  if (!e) return '';
  if (e.dias > 0) return `<span class="cl-chip ${e.dias > 7 ? 'ro' : 'am'}">${e.dias} día${e.dias === 1 ? '' : 's'} de atraso</span>`;
  if (e.prest) return '<span class="cl-chip ve">Al día</span>';
  return corto ? '' : '<span class="cl-chip gr">Sin préstamo activo</span>';
}
const famEdita = () => typeof puedeEditarCliente === 'function' && puedeEditarCliente();

// ---------- ficha
async function famCargar(st){ try { st.fam = await rpc('cliente_familia', { p_id:st.id }); } catch(e){ st.fam = null; } }
// Referente (quien lo recomendó) y referidos (a quiénes recomendó), con la relación vista desde este cliente
function famRed(st){
  const f = st.fam || {}, out = [];
  if (f.referente?.cliente_id) out.push({ ...f.referente, rel:'referente' });
  (f.referidos || []).forEach(r => { if (r.cliente_id && r.cliente_id !== f.referente?.cliente_id) out.push({ ...r, rel:'referido' }); });
  return out;
}
function famTels(st){ const s = new Set(); (st.fam?.lazos || []).forEach(l => { const t = tel8(l.telefono); if (t) s.add(t); }); return s; }
function famFichaHTML(st){
  const f = st.fam, ed = famEdita(), c = st.f.cliente, prim = famPrimer(c.nombre);
  const ord = Object.keys(FAM_PAR), lz = (f?.lazos || []).slice().sort((a, b) => famGen(a.parentesco) - famGen(b.parentesco) || ord.indexOf(a.parentesco) - ord.indexOf(b.parentesco) || String(a.nombre).localeCompare(b.nombre));
  const tl = famTels(st), rs = st.f.referencias || [];
  const hoja = (f?.hoja || []).filter(h => !tl.has(tel8(h.telefono)));
  const sug = f?.sugerencias || [];
  // (22-dic-2026, Somar) referente y clientes que refirió: en los dos perfiles
  const red = famRed(st), enLazo = new Set(lz.map(l => l.cliente_id).filter(Boolean));
  const redSolo = red.filter(r => !enLazo.has(r.cliente_id));
  const redChip = id => red.filter(r => r.cliente_id === id).map(r => `<span class="cl-chip vi">${esc(r.rel === 'referente' ? `Refirió a ${prim}` : `Referido por ${prim}`)}</span>`).join('');
  const fila = l => `<div class="cl-ref fam-li">
      <div class="t"><b>${l.cliente_id ? `<button class="cl-refbtn" data-a="fam-abrir" data-v="${l.cliente_id}">${esc(l.nombre)}</button>` : esc(l.nombre)}${l.cliente_id ? cpyBtn(l.nombre) : ''}</b>
        <span>${esc(famPar(l.parentesco))}${l.cliente_id ? '' : ' · No es cliente'}${l.telefono ? ' · ' + esc(l.telefono) : ''}</span>
        <div class="fam-chips">${famEstadoChip(l.estado)}${l.es_aval ? `<span class="cl-chip vi">Aval de ${esc(prim)}</span>` : ''}${l.aval_de ? `<span class="cl-chip vi">${esc(prim)} es su aval</span>` : ''}${l.cliente_id ? redChip(l.cliente_id) : ''}</div></div>
      ${ed ? `<button class="cl-mini" data-a="fam-editar" data-v="${l.id}">Editar</button>` : ''}${clContacto(l.telefono, l.nombre)}
    </div>`;
  const refFila = r => { const cid = f?.ref_clientes?.[r.id], ya = tl.has(tel8(r.celular));
    return `<div class="cl-ref">
      <div class="t"><b>${esc(r.nombre)}</b><span>${esc([r.parentesco, r.celular].filter(Boolean).join(' · ') || 'Sin datos')}</span>
        ${cid && !ya ? '<div class="fam-chips"><span class="cl-chip az">También es cliente</span></div>' : ''}</div>
      ${ed ? `<button class="cl-mini" data-a="ref" data-v="${r.id}">Editar</button>` : ''}${clContacto(r.celular, r.nombre)}
    </div>`; };
  const sugFila = s => `<div class="fam-sug">
      <div class="t"><b><button class="cl-refbtn" data-a="fam-abrir" data-v="${s.cliente_id}">${esc(s.nombre)}</button>${cpyBtn(s.nombre)}</b>
        <span>${esc(s.razones.join(' · '))}</span><div class="fam-chips">${famEstadoChip(s.estado)}${s.fuerte ? '' : '<span class="cl-chip gr">Coincidencia débil</span>'}</div></div>
      ${ed ? `<div class="fam-sb"><button class="cl-mini ok" data-a="fam-si" data-v="${s.cliente_id}">Sí, es familia…</button>
        <button class="cl-mini" data-a="fam-no" data-v="${s.cliente_id}">No es familia</button>
        ${/refer/.test(s.origen) ? `<button class="cl-mini" data-a="fam-solo" data-v="${s.cliente_id}">Solo lo recomendó</button>` : ''}</div>` : ''}
    </div>`;
  return `<section class="cl-card fam-card">
    <div class="cl-hd"><h3>Familia y referencias</h3><div class="acc">${lz.length || red.length ? '<button class="cl-link" data-a="fam-arbol">Ver árbol</button>' : ''}${ed ? '<button class="cl-link" data-a="fam-nuevo">Agregar familiar</button><button class="cl-link" data-a="fam-aval">Agregar aval</button>' : ''}</div></div>
    ${!f ? '<div class="small muted">No se pudo cargar la familia.</div>' : ''}
    <div class="fam-sec">Familiares <small>${lz.length || 'ninguno todavía'}</small></div>
    ${lz.length ? `<div class="cl-datos">${lz.map(fila).join('')}</div>` : `<div class="small muted">Cuando sepa que ${esc(prim)} tiene familia entre los clientes o fuera de ellos, agréguela aquí.</div>`}
    ${redSolo.length ? `<div class="fam-sec">Referente y referidos <small>${redSolo.length}</small>${ii(`Quién recomendó a ${esc(prim)} y a quiénes recomendó ${esc(prim)}, según el referente guardado en cada perfil.`, 'Referente y referidos')}</div>
      <div class="cl-datos">${redSolo.map(r => `<div class="cl-ref fam-li"><div class="t"><b><button class="cl-refbtn" data-a="fam-abrir" data-v="${r.cliente_id}">${esc(r.nombre)}</button>${cpyBtn(r.nombre)}</b>
        <span>${r.rel === 'referente' ? 'Referente' : 'Referido'}${r.telefono ? ' · ' + esc(r.telefono) : ''}</span>
        <div class="fam-chips">${famEstadoChip(r.estado)}${redChip(r.cliente_id)}</div></div>${clContacto(r.telefono, r.nombre)}</div>`).join('')}</div>` : ''}
    <div class="fam-sec">Referencias <small>${rs.length}</small>${ed ? '<button class="cl-link" data-a="ref">Agregar</button>' : ''}</div>
    ${rs.length ? `<div class="cl-datos">${rs.map(refFila).join('')}</div>` : '<div class="small muted">Sin referencias.</div>'}
    ${hoja.length ? `<div class="fam-sec">De la solicitud <small>referencias de la hoja</small></div><div class="cl-datos">${hoja.map(h => `<div class="cl-ref"><div class="t"><b>${esc(h.nombre)}</b><span>${esc([h.parentesco, h.telefono].filter(Boolean).join(' · '))}</span></div>${clContacto(h.telefono, h.nombre)}</div>`).join('')}</div>` : ''}
    ${sug.length ? `<div class="fam-sbox"><div class="fam-sec" style="margin-top:0">Posibles familiares que encontró el sistema${ii('Confirme solo si sabe que son familia. Si dice que no, no vuelven a salir.', 'Posibles familiares')} <small>${sug.length}</small></div>${sug.map(sugFila).join('')}</div>` : ''}
  </section>`;
}
function famAccion(st, b){
  const a = b.dataset.a, v = +b.dataset.v;
  const ctx = { clienteId:st.id, nombre:st.f.cliente.nombre, listo:async () => { await famCargar(st); clPintar(st); } };
  if (a === 'fam-abrir'){ if (typeof abrirFichaCliente === 'function') abrirFichaCliente(v); return; }
  if (a === 'fam-arbol') return famArbol(st);
  if (a === 'fam-nuevo') return famDlg(ctx, null);
  if (a === 'fam-aval') return famDlg(ctx, null, null, { aval:true });
  if (a === 'fam-editar') return famDlg(ctx, (st.fam?.lazos || []).find(x => x.id === v));
  if (a === 'fam-si'){ const s = (st.fam?.sugerencias || []).find(x => x.cliente_id === v); return famDlg(ctx, null, s); }
  if (a === 'fam-no' || a === 'fam-solo') return run(b, async () => {
    await rpc('cliente_vinculo_descartar', { p_cliente_id:st.id, p_pariente_id:v, p_motivo:a === 'fam-solo' ? 'solo_refirio' : 'no_familia' });
    toast('Listo, no vuelve a salir como posible familiar'); await ctx.listo();
  });
}

// Agregar o editar un familiar. sug = sugerencia del sistema que se confirma
function famDlg(ctx, l, sug, op = {}){
  const ed = !!l, prim = famPrimer(ctx.nombre);
  let elegido = l?.cliente_id ? { id:l.cliente_id, nombre:l.nombre, telefono:l.telefono } : sug ? { id:sug.cliente_id, nombre:sug.nombre, telefono:sug.telefono } : null;
  let esCli = ed ? !!l.cliente_id : true;
  const par0 = l?.parentesco || sug?.parentesco || '';
  const opcs = FAM_OPC.map(([g, xs]) => `<optgroup label="${g}">${xs.map(x => `<option value="${x}" ${x === par0 ? 'selected' : ''}>${FAM_PAR[x]}</option>`).join('')}</optgroup>`).join('')
    + (par0 && !FAM_OPC.some(([, xs]) => xs.includes(par0)) ? `<option value="${par0}" selected>${esc(famPar(par0))}</option>` : '');
  const w = dialogo(`<h3 style="margin-top:0">${ed ? (l.es_aval ? 'Editar aval' : 'Editar familiar') : sug ? 'Confirmar familiar' : op.aval ? 'Agregar aval' : 'Agregar familiar'}</h3>
    <div class="seg fam-seg"${sug || (ed && l.cliente_id) ? ' style="display:none"' : ''}><button type="button" data-fs="1" class="${esCli ? 'on' : ''}">Es cliente</button><button type="button" data-fs="0" class="${esCli ? '' : 'on'}">No es cliente</button></div>
    <div id="famCli"></div>
    <label class="f">¿Qué es de ${esc(prim)}?</label><select id="famPar"><option value="">Elija…</option>${opcs}</select>
    <label class="fam-chk"><input type="checkbox" id="famAval" ${l?.es_aval || op.aval ? 'checked' : ''}> Firmó como aval de ${esc(prim)}${ii(`Al aval sí se le puede cobrar. Al resto de la familia solo se le pide que ${esc(prim)} se comunique.`, 'Aval')}</label>
    <label class="f">Nota (opcional)</label><input id="famNota" value="${esc(l?.nota || '')}" placeholder="Ej.: viven en la misma casa">
    <div class="btns">${ed && (l.propio || famEdita()) ? '<button class="btn bad ghost" id="famDel" style="margin-right:auto">Quitar</button>' : ''}<button class="btn ghost" data-close>Cancelar</button><button class="btn pri" id="famOk">Guardar</button></div>`);
  const q = s => w.querySelector(s);
  const pintarCli = () => {
    const box = q('#famCli');
    if (!esCli){ box.innerHTML = `<div class="grid2"><div><label class="f">Nombre</label><input id="famNom" value="${esc(!l?.cliente_id ? l?.nombre || '' : '')}"></div>
      <div><label class="f">Celular</label><input id="famTel" inputmode="tel" value="${esc(!l?.cliente_id ? l?.telefono || '' : '')}"></div></div>`; return; }
    if (elegido){ box.innerHTML = `<label class="f">Cliente</label><div class="fam-elegido"><b>${esc(elegido.nombre)}</b><span class="small muted">${esc(elegido.telefono || '')}</span>${sug || ed ? '' : '<button type="button" class="cl-link" id="famCamb">Cambiar</button>'}</div>`;
      const cb = q('#famCamb'); if (cb) cb.onclick = () => { elegido = null; pintarCli(); }; return; }
    box.innerHTML = `<label class="f">Buscar cliente</label><input id="famQ" data-busca placeholder="Nombre, celular o DNI" autocomplete="off"><div id="famRes" class="fam-res"></div>`;
    let t = 0;
    q('#famQ').oninput = e => { clearTimeout(t); const v = e.target.value.trim(); t = setTimeout(async () => {
      const r = v.length < 3 ? [] : await rpc('cliente_buscar_familia', { p_cliente_id:ctx.clienteId, p_q:v }).catch(() => []);
      const res = q('#famRes'); if (!res) return;
      res.innerHTML = v.length < 3 ? '' : (r || []).length ? r.map(x => `<button type="button" data-fc="${x.id}"><b>${esc(x.nombre)}</b><span>${esc(x.telefono || '')}</span></button>`).join('') : '<div class="small muted">No se encontró. Puede agregarlo como "No es cliente".</div>';
      res.querySelectorAll('[data-fc]').forEach(bt => bt.onclick = () => { elegido = r.find(x => x.id === +bt.dataset.fc); pintarCli(); });
    }, 250); };
    setTimeout(() => q('#famQ')?.focus(), 50);
  };
  w.querySelectorAll('[data-fs]').forEach(bt => bt.onclick = () => { esCli = bt.dataset.fs === '1'; w.querySelectorAll('[data-fs]').forEach(x => x.classList.toggle('on', x === bt)); pintarCli(); });
  pintarCli();
  q('#famOk').onclick = e => run(e.target, async () => {
    const par = q('#famPar').value; if (!par) return toast('Elija qué es de ' + prim, true);
    let pid = null, nom = null, tel = null;
    if (esCli){ if (!elegido) return toast('Busque y elija al cliente', true); pid = elegido.id; }
    else { nom = q('#famNom').value.trim(); tel = q('#famTel').value.trim(); if (!nom) return toast('Escriba el nombre', true); }
    await rpc('cliente_vinculo_guardar', { p_cliente_id:ctx.clienteId, p_id:l?.propio ? l.id : null, p_pariente_id:pid, p_nombre:nom, p_telefono:tel,
      p_parentesco:par, p_es_aval:q('#famAval').checked, p_origen:sug ? sug.origen : ctx.origen || 'manual', p_nota:q('#famNota').value.trim() });
    await cerrarDialogo(w); toast(sug ? 'Familiar confirmado' : q('#famAval').checked ? 'Aval guardado' : 'Familiar guardado'); FAM.conteo = null; await ctx.listo();
  });
  const del = q('#famDel'); if (del) del.onclick = e => run(e.target, async () => {
    if (!confirm('¿Quitar este familiar?')) return;
    await rpc('cliente_vinculo_borrar', { p_id:l.id }); await cerrarDialogo(w); toast('Familiar quitado'); FAM.conteo = null; await ctx.listo();
  });
}

// Árbol: abuelos arriba, padres y tíos, el cliente con hermanos y pareja, hijos y sobrinos, nietos; sugerencias punteadas.
// (22-dic-2026, Somar) También el aval y el referente, en los dos perfiles: "Aval de Pedro" / "Pedro es su aval",
// "Refirió a Pedro" / "Referido por Pedro". Quien no es familia va en la fila de abajo.
function famArbol(st){
  const c = st.f.cliente, prim = famPrimer(c.nombre), lz = st.fam?.lazos || [], sug = (st.fam?.sugerencias || []).filter(s => s.fuerte), red = famRed(st);
  const tags = (id, l) => [l?.es_aval ? `Aval de ${prim}` : '', l?.aval_de ? `${prim} es su aval` : '',
    ...red.filter(r => id && r.cliente_id === id).map(r => r.rel === 'referente' ? `Refirió a ${prim}` : `Referido por ${prim}`)].filter(Boolean);
  const nodos = lz.map(l => ({ n:l.nombre, p:famPar(l.parentesco), g:famGen(l.parentesco), e:l.estado, id:l.cliente_id, sug:false, par:l.parentesco, t:tags(l.cliente_id, l) }));
  const ya = new Set(nodos.map(x => x.id).filter(Boolean));
  red.filter(r => !ya.has(r.cliente_id)).forEach(r => { ya.add(r.cliente_id); nodos.push({ n:r.nombre, p:r.rel === 'referente' ? 'Referente' : 'Referido', g:9, e:r.estado, id:r.cliente_id, sug:false, par:'', t:tags(r.cliente_id) }); });
  sug.filter(s => !ya.has(s.cliente_id)).forEach(s => nodos.push({ n:s.nombre, p:s.parentesco ? famPar(s.parentesco) + '?' : 'Posible familiar', g:s.parentesco ? famGen(s.parentesco) : 9, e:s.estado, id:s.cliente_id, sug:true, par:s.parentesco || '', t:[] }));
  const filas = [-2, -1, 0, 1, 2, 9].map(g => nodos.filter(x => x.g === g)).map((xs, i) => ({ g:[-2, -1, 0, 1, 2, 9][i], xs })).filter(f => f.xs.length || f.g === 0);
  const nt = Math.max(0, ...nodos.map(x => x.t.length));
  const W = 176, H = 58 + nt * 17, GX = 18, GY = 46;
  const maxN = Math.max(...filas.map(f => f.xs.length + (f.g === 0 ? 1 : 0)), 3), ancho = maxN * (W + GX) + 40, alto = filas.length * (H + GY) + 30;
  const pos = []; let centro = null;
  filas.forEach((f, fi) => {
    const y = 20 + fi * (H + GY);
    let xs = f.xs.map(x => ({ ...x }));
    if (f.g === 0){ const izq = xs.filter(x => !/^espos/.test(x.par)), der = xs.filter(x => /^espos/.test(x.par)); const mitad = Math.ceil(izq.length / 2);
      xs = [...izq.slice(0, mitad), { yo:true, n:c.nombre, p:'Cliente', t:[] }, ...der, ...izq.slice(mitad)]; }
    const x0 = (ancho - (xs.length * W + (xs.length - 1) * GX)) / 2;
    xs.forEach((x, i) => { const p = { ...x, x:x0 + i * (W + GX), y }; pos.push(p); if (x.yo) centro = p; });
  });
  const col = e => !e ? 'var(--gray)' : e.dias > 7 ? 'var(--red)' : e.dias > 0 ? 'var(--amber)' : e.prest ? 'var(--green)' : 'var(--gray)';
  const lineas = pos.filter(p => !p.yo).map(p => { const x1 = centro.x + W / 2, y1 = centro.y + (p.y < centro.y ? 0 : p.y > centro.y ? H : H / 2), x2 = p.x + W / 2, y2 = p.y + (p.y < centro.y ? H : p.y > centro.y ? 0 : H / 2);
    const d = p.y === centro.y ? `M${x1} ${y1} L${x2} ${y2}` : `M${x1} ${y1} C${x1} ${(y1 + y2) / 2} ${x2} ${(y1 + y2) / 2} ${x2} ${y2}`;
    return `<path d="${d}" class="fam-ln${p.sug ? ' sug' : ''}${p.t?.length ? ' rel' : ''}"/>`; }).join('');
  const cajas = pos.map(p => `<g class="fam-nd${p.yo ? ' yo' : ''}${p.sug ? ' sug' : ''}${p.id ? ' cli' : ''}${p.t?.length ? ' rel' : ''}" ${p.id ? `data-fid="${p.id}"` : ''} transform="translate(${p.x},${p.y})">
      <rect width="${W}" height="${H}" rx="12"/>${p.yo ? '' : `<circle cx="${W - 14}" cy="14" r="5" style="fill:${col(p.e)}"/>`}
      <text x="12" y="24" class="n">${esc(famNombreCorto(p.n))}</text><text x="12" y="43" class="p">${esc(p.p)}</text>
      ${(p.t || []).map((t, i) => `<text x="12" y="${61 + i * 17}" class="r">${esc(t)}</text>`).join('')}</g>`).join('');
  const w = dialogo(`<h3 style="margin-top:0">Familia de ${esc(famNombreCorto(c.nombre))}</h3>
    <div class="fam-arbol"><svg viewBox="0 0 ${ancho} ${alto}" width="${ancho}" height="${alto}" role="img" aria-label="Árbol de familia">${lineas}${cajas}</svg></div>
    <div class="fam-ley"><span><i style="background:var(--green)"></i>Al día</span><span><i style="background:var(--amber)"></i>Atraso de 1 a 7 días</span><span><i style="background:var(--red)"></i>Más de 7 días</span><span><i style="background:var(--gray)"></i>Sin préstamo o no es cliente</span><span><i class="pt"></i>Posible familiar, sin confirmar</span><span><i class="rl"></i>Aval o referente</span></div>
    <div class="btns"><button class="btn ghost" data-close>Cerrar</button></div>`);
  w.querySelector('.dlg').classList.add('fam-dlg');
  w.querySelectorAll('[data-fid]').forEach(g => g.onclick = () => { if (typeof abrirFichaCliente === 'function') abrirFichaCliente(+g.dataset.fid); });
}

// ---------- Cobro
const FAM_RES = { avisara:'Dijo que le avisa', otro_numero:'Dio otro número', otra_direccion:'Dio otra dirección', no_sabe:'No sabe dónde está', sin_respuesta:'No respondió', no_contactar:'Pidió no ser contactado', enviado:'Mensaje enviado' };
function famChip(c, corto){
  if (FAM.conteo == null){ famConteoCargar(); return ''; }
  const n = FAM.conteo[c.k]; if (!n) return '';
  return corto ? ` · 👪 ${n}` : `<span class="chip c-teal fam-chip" title="${n} familiar${n === 1 ? '' : 'es'} o referencia${n === 1 ? '' : 's'} con número para ayudar a localizarlo">👪 ${n}</span>`;
}
async function famConteoCargar(){
  if (FAM.cargando) return; FAM.cargando = true;
  try { FAM.conteo = await rpc('cobro_familia_conteo', {}) || {}; } catch(e){ FAM.conteo = {}; } finally { FAM.cargando = false; }
  document.querySelectorAll('.cb-c[data-cb] .cb-tags, .cb-c[data-cb] .mt-nm:not(:has(+ .cb-tags))').forEach(el => { if (el.querySelector('.fam-chip')) return;
    const c = (CB.d?.clientes || []).find(x => x.k === el.closest('[data-cb]').dataset.cb); if (c) el.insertAdjacentHTML('beforeend', famChip(c)); });
}
const famSaludo = () => { const h = +new Date().toLocaleString('en-US', { timeZone:'America/Tegucigalpa', hour:'numeric', hour12:false }); return h < 12 ? 'Buenos días' : h < 18 ? 'Buenas tardes' : 'Buenas noches'; };
function famMensaje(c, p){
  const v = cbVars(c), nom = famPrimer(p.nombre), cli = cbPrimerNombre(c.nombre) || famPrimer(c.nombre);
  return p.tipo === 'aval'
    ? `${famSaludo()}, ${nom}. Le saluda ${v.gestor} de Más Pisto. Le escribo porque usted firmó como aval del crédito de ${cli}, que tiene pagos pendientes. ¿Podemos conversar? Muchas gracias.`
    : `${famSaludo()}, ${nom}. Le saluda ${v.gestor} de Más Pisto. Estamos tratando de comunicarnos con ${cli} por un asunto personal. ¿Le podría pedir que nos escriba a este número? Muchas gracias y bendiciones.`;
}
async function famCobroPintar(w, c){
  const box = w.querySelector('#cbFamBox'); if (!box) return;
  box.innerHTML = '<div class="card fam-cb"><div class="mt-sec" style="margin:0 0 8px">Ayuda para localizar</div><div class="small muted">Cargando…</div></div>';
  let d; try { d = await rpc('cobro_familia', { p_clave:c.k }); } catch(e){ box.innerHTML = ''; return; }
  if (!w.isConnected || w._k !== c.k) return;
  const ps = d.personas || [], fam = ps.filter(p => p.tipo !== 'aval'), av = ps.filter(p => p.tipo === 'aval');
  const ult = p => p.ultimo ? `<div class="small muted">Último contacto ${hace(p.ultimo.en)} · ${esc(FAM_RES[p.ultimo.resultado] || p.ultimo.resultado)}${p.ultimo.autor ? ' · ' + esc(p.ultimo.autor) : ''}</div>` : '';
  const pend = p => p.ultimo && p.ultimo.resultado === 'enviado' && p.ultimo.clave === c.k && !p.ultimo.no_contactar
    ? `<div class="fam-resp"><span class="small">¿Qué respondió?</span>${['avisara', 'otro_numero', 'otra_direccion', 'no_sabe', 'no_contactar'].map(r => `<button type="button" class="fam-rb" data-famres="${p.ultimo.id}" data-r="${r}">${FAM_RES[r]}</button>`).join('')}</div>` : '';
  const fila = (p, i) => `<div class="fam-p">
      <div class="fam-pt"><b>${esc(famNombreCorto(p.nombre))}</b><span>${esc(famPar(p.parentesco))}${p.tipo === 'referencia' ? ' · referencia' : ''}</span>${famEstadoChip(p.estado, true)}${ult(p)}</div>
      <div class="fam-pa">${p.tel ? `<button class="mt-b cb-wa sm" data-famwa="${i}" ${p.puede ? '' : 'disabled'} title="${esc(p.razon || '')}">${ico('msg', 'sm')}${p.puede ? (p.tipo === 'aval' ? 'Gestionar al aval' : 'Pedirle que nos escriba') : esc(p.razon)}</button>
        <button class="mt-b gh ic" data-famtel="${i}" ${p.puede ? '' : 'disabled'} title="Llamar">${ico('phone')}</button>` : '<span class="small muted">Sin número</span>'}</div>
      ${pend(p)}</div>`;
  box.innerHTML = `<div class="card fam-cb"><div class="mt-sec" style="margin:0 0 4px">Ayuda para localizar${ii(`Solo para pedir que ${esc(cbPrimerNombre(c.nombre) || 'el cliente')} se comunique. No se habla de la deuda ni de montos. Una vez por semana por persona.${d.horario?.txt ? `<br>Horario para contactar: ${esc(d.horario.txt).replace(/^De /, 'de ')}.` : ''}`, 'Ayuda para localizar')} <small>${fam.length} persona${fam.length === 1 ? '' : 's'}</small></div>
    ${d.horario && !d.horario.ok ? `<div class="fam-hor">${ico('clock', 'sm')}Fuera de horario${d.horario.txt ? ' · ' + esc(d.horario.txt).replace(/^De /, 'de ') : ''}</div>` : ''}
    ${!d.cliente_id ? '<div class="small muted">Este cliente todavía no está en VerifiCrédito: no tiene familia ni referencias registradas.</div>'
      : fam.length ? fam.map(p => fila(p, ps.indexOf(p))).join('') : '<div class="small muted">No tiene familiares ni referencias con número.</div>'}
    ${av.length ? `<div class="mt-sec" style="margin:12px 0 4px">Aval${ii('Al aval sí se le puede cobrar, después de gestionar al cliente.', 'Aval')}</div>${av.map(p => fila(p, ps.indexOf(p))).join('')}` : ''}
    ${d.cliente_id ? `<div class="fam-pie"><button class="cl-link" data-famadd>＋ Agregar familiar</button>${d.sugerencias && es('admin') ? `<span class="small muted">${d.sugerencias} posible${d.sugerencias === 1 ? '' : 's'} familiar${d.sugerencias === 1 ? '' : 'es'} por revisar en la ficha</span>` : ''}</div>` : ''}
  </div>`;
  const listo = () => { famCobroPintar(w, c); if (typeof cbHistorial === 'function') cbHistorial(w, c); FAM.conteo = null; };
  box.querySelectorAll('[data-famwa]').forEach(b => b.onclick = () => famWhatsApp(c, ps[+b.dataset.famwa], listo));
  box.querySelectorAll('[data-famtel]').forEach(b => b.onclick = () => famLlamada(c, ps[+b.dataset.famtel], listo));
  box.querySelectorAll('[data-famres]').forEach(b => b.onclick = () => famRespuesta(+b.dataset.famres, b.dataset.r, listo, b));
  const add = box.querySelector('[data-famadd]'); if (add) add.onclick = () => famDlg({ clienteId:d.cliente_id, nombre:c.nombre, origen:'cobro', listo:async () => listo() }, null);
}
const famPersona = p => ({ vinculo_id:p.vinculo_id, ref_id:p.ref_id, tel:p.tel });
function famWhatsApp(c, p, listo){
  const t = famMensaje(c, p), base = waUrl({ telefono:p.tel }); if (!base){ toast('El número no es válido', true); return; }
  const w = dialogo(`<h3 style="margin-top:0">${p.tipo === 'aval' ? 'WhatsApp al aval' : 'Pedirle a ' + esc(famPrimer(p.nombre)) + ' que nos escriba'}</h3>
    <div class="small muted">${esc(famPar(p.parentesco))} de ${esc(cbTitulo(c.nombre))} · ${esc(telFmt(p.tel))}</div>
    <div class="cb-wprev" style="margin-top:10px">${esc(t)}</div>
    <div class="small muted" style="margin-top:8px">${p.tipo === 'aval' ? 'Queda anotado en el historial del cliente.' : 'El mensaje no menciona la deuda, montos ni atraso, y no se puede cambiar. Queda anotado en el historial del cliente y a esta persona no se le puede volver a escribir en 7 días.'}</div>
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn" style="background:#1f9d57;color:#fff" id="famWok">${ico('msg', 'sm')} Abrir WhatsApp</button></div>`);
  w.querySelector('#famWok').onclick = e => {
    const win = window.open('', '_blank');   // se abre antes de esperar al servidor para que el navegador no la bloquee
    run(e.target, async () => {
      try { await rpc('cobro_familia_registrar', { p_clave:c.k, p_persona:famPersona(p), p_canal:'whatsapp', p_resultado:'enviado', p_dato:null, p_comentario:null }); }
      catch(err){ if (win) win.close(); throw err; }
      const url = `${base}?text=${encodeURIComponent(t)}`;
      if (win){ win.opener = null; win.location.href = url; } else location.href = url;
      await cerrarDialogo(w); toast('Anotado en el historial'); listo();
    });
  };
}
function famLlamada(c, p, listo){
  location.href = 'tel:' + p.tel;
  const w = dialogo(`<h3 style="margin-top:0">Llamada a ${esc(famPrimer(p.nombre))}</h3>
    <div class="small muted">${esc(famPar(p.parentesco))} · ${esc(telFmt(p.tel))}. Solo pida que ${esc(cbPrimerNombre(c.nombre))} se comunique; no hable de la deuda${p.tipo === 'aval' ? ' (al aval sí)' : ''}.</div>
    <label class="f">¿Cómo le fue?</label><div class="cb-rb">${['avisara', 'otro_numero', 'otra_direccion', 'no_sabe', 'sin_respuesta', 'no_contactar'].map(r => `<button type="button" data-r="${r}">${FAM_RES[r]}</button>`).join('')}</div>
    <div id="famDato"></div><label class="f">Comentario (opcional)</label><input id="famCom">
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn ok" id="famLok" disabled>Guardar</button></div>`);
  let r = null;
  w.querySelectorAll('[data-r]').forEach(b => b.onclick = () => { r = b.dataset.r; w.querySelectorAll('[data-r]').forEach(x => x.classList.toggle('on', x === b));
    w.querySelector('#famDato').innerHTML = /otr/.test(r) ? `<label class="f">${r === 'otro_numero' ? 'Número que dio' : 'Dirección que dio'}</label><input id="famD">` : '';
    w.querySelector('#famLok').disabled = false; });
  w.querySelector('#famLok').onclick = e => run(e.target, async () => {
    const dato = w.querySelector('#famD')?.value.trim() || null; if (/otr/.test(r) && !dato) return toast('Escriba el dato que le dieron', true);
    await rpc('cobro_familia_registrar', { p_clave:c.k, p_persona:famPersona(p), p_canal:'llamada', p_resultado:r, p_dato:dato, p_comentario:w.querySelector('#famCom').value.trim() || null });
    await cerrarDialogo(w); toast('Anotado en el historial'); listo();
  });
}
function famRespuesta(id, r, listo, btn){
  if (!/otr/.test(r)) return run(btn, async () => { await rpc('cobro_familia_resultado', { p_id:id, p_resultado:r, p_dato:null, p_comentario:null }); toast('Respuesta anotada'); listo(); });
  const w = dialogo(`<h3 style="margin-top:0">${FAM_RES[r]}</h3><label class="f">${r === 'otro_numero' ? 'Número' : 'Dirección'}</label><input id="famD">
    <div class="btns"><button class="btn ghost" data-close>Cancelar</button><button class="btn ok" id="famRok">Guardar</button></div>`);
  w.querySelector('#famRok').onclick = e => run(e.target, async () => { const v = w.querySelector('#famD').value.trim(); if (!v) return toast('Escriba el dato', true);
    await rpc('cobro_familia_resultado', { p_id:id, p_resultado:r, p_dato:v, p_comentario:null }); await cerrarDialogo(w); toast('Respuesta anotada'); listo(); });
}
