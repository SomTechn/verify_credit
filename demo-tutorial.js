// DEMO para el video tutorial de verificadores: datos de ejemplo, sin servidor. No es parte de la app.
(function(){
  const P = new URLSearchParams(location.search), VISTA = P.get('vista') || 'inicio';
  const ahora = Date.now(), iso = ms => new Date(ms).toISOString(), h = x => iso(ahora - x * 3600e3), m = x => iso(ahora - x * 60e3);
  const yo = { id:'u1', nombre:'Pedro Verificador', rol:'verificador', activo:true };
  const perfiles = [yo, { id:'u2', nombre:'Karla Asesora', rol:'asesor', activo:true }, { id:'u3', nombre:'Luis Analista', rol:'analista', activo:true },
    { id:'u5', nombre:'Jorge Verificador', rol:'verificador', activo:true }];
  const hoja = (o = {}) => Object.assign({ lleno:true, monto:12000, empresa:'Maquiladora del Norte', rubro:'Maquila', puesto:'Operaria', salario:15000,
    trab:{ depto:'Cortés', ciudad:'San Pedro Sula', sector:'Búfalo', colonia:'Zona Industrial Búfalo', ref:'Portón 3, frente a la gasolinera' },
    dom:{ depto:'Cortés', ciudad:'San Pedro Sula', sector:'Rivera Hernández', colonia:'Col. Rivera Hernández', ref:'Casa verde, a la par de la pulpería' } }, o);
  const base = { tipo:'nuevo', asesor_id:'u2', creado_por:'u2', en_espera:false, analista_id:'u3', dictamen_en:h(1), actualizar_domicilio:true, actualizar_trabajo:true };
  const vis = (k, txt, nota, horas) => ({ k, txt, nota, por:'u2', en:h(horas || 1) });
  const sols = [
    Object.assign({}, base, { id:901, codigo:'S-2612-1601', estado:'por_verificar', verificador_id:'u1', nombre_cliente:'Laura Beatriz Mejía', dni:'0501-1994-00001', telefono:'9400-0001',
      monto_aprobado:12000, monto_solicitado:12000, forma_desembolso:'transferencia', cuenta_banco:'BAC 7400 0000 01', creado_en:h(4), estado_desde:m(25),
      dom_sector:'Satélite', dom_ciudad:'San Pedro Sula', dom_lat:15.5051, dom_lng:-88.0255, trab_sector:'Búfalo', trab_ciudad:'San Pedro Sula', trab_lat:15.4895, trab_lng:-87.9852,
      datos_cliente:{ hoja:hoja({ dom:{ ciudad:'San Pedro Sula', sector:'Satélite', colonia:'Col. Satélite', ref:'Casa esquinera azul, portón blanco' }, visita:vis('hoy', 'Hoy, en cuanto se apruebe', 'Está en casa todo el día', 2) }) } }),
    Object.assign({}, base, { id:902, codigo:'S-2612-1602', estado:'por_verificar', verificador_id:'u1', nombre_cliente:'Kevin Josué Paz', dni:'0501-1990-00002', telefono:'9400-0002',
      monto_aprobado:10000, monto_solicitado:10000, forma_desembolso:'transferencia', cuenta_banco:'Ficohsa 2000 0000 02', creado_en:h(3), estado_desde:m(15),
      dom_sector:'Cofradía', dom_ciudad:'San Pedro Sula', dom_lat:15.4100, dom_lng:-88.1600, trab_sector:'Choloma', trab_ciudad:'Choloma', trab_lat:15.6120, trab_lng:-87.9530,
      datos_cliente:{ hoja:hoja({ empresa:'Textiles del Valle', dom:{ ciudad:'San Pedro Sula', sector:'Cofradía', colonia:'Col. Cofradía', ref:'Frente a la iglesia católica' },
        trab:{ ciudad:'Choloma', sector:'Choloma', colonia:'Parque Industrial Choloma', ref:'Nave 7' }, visita:vis('hoy_tarde', 'Hoy en la tarde, de 1 a 4', 'Prefiere después de las 2', 1.5) }) } }),
    Object.assign({}, base, { id:903, codigo:'S-2612-1603', estado:'por_verificar', verificador_id:'u1', nombre_cliente:'José Manuel Rivera', dni:'0501-1988-00003', telefono:'9400-0003',
      monto_aprobado:8000, monto_solicitado:8000, forma_desembolso:'efectivo', actualizar_trabajo:false, creado_en:h(2), estado_desde:m(10),
      dom_sector:'Chamelecón', dom_ciudad:'San Pedro Sula', dom_lat:15.4300, dom_lng:-87.9500,
      datos_cliente:{ hoja:hoja({ dom:{ ciudad:'San Pedro Sula', sector:'Chamelecón', colonia:'Col. Chamelecón', ref:'Casa de dos pisos, portón negro' }, visita:vis('man_am', 'Mañana en la mañana, de 8 a 12', '', 1) }) } }),
    // Próxima visita: asignada desde el análisis, todavía no aprobada
    Object.assign({}, base, { id:905, codigo:'S-2612-1605', estado:'en_analisis', verificador_id:'u1', nombre_cliente:'Ana Gabriela Orellana', dni:'0501-1996-00005', telefono:'9400-0005',
      creado_en:h(1.2), estado_desde:m(30), enviado_analisis_en:m(30), dictamen_en:null, analista_id:null,
      datos_cliente:{ hoja:hoja({ visita:vis('sin', 'El cliente no pudo dar hora', '', 0.5) }) } }),
    // Sin asignar (Por verificar)
    Object.assign({}, base, { id:906, codigo:'S-2612-1606', estado:'por_verificar', verificador_id:null, nombre_cliente:'Marvin Alexis Cruz', dni:'0501-1991-00006', telefono:'9400-0006',
      monto_aprobado:9000, monto_solicitado:9000, forma_desembolso:'transferencia', creado_en:h(2), estado_desde:m(40), dom_sector:'La Lima', dom_ciudad:'La Lima', dom_lat:15.43, dom_lng:-87.91,
      datos_cliente:{ hoja:hoja({ dom:{ ciudad:'La Lima', sector:'La Lima', colonia:'Col. Planeta', ref:'Bloque 3' }, visita:vis('hoy', 'Hoy, en cuanto se apruebe', '', 1) }) } }),
    // Ya verificadas (Mis verificaciones)
    Object.assign({}, base, { id:880, codigo:'S-2612-1580', estado:'desembolsada', verificador_id:'u1', nombre_cliente:'Carlos Eduardo Banegas', creado_en:h(30), verificado_en:h(26), desembolsado_en:h(25), cerrado_en:h(25), monto_aprobado:15000, forma_desembolso:'transferencia', dom_sector:'Villanueva', dom_ciudad:'Villanueva' }),
    Object.assign({}, base, { id:881, codigo:'S-2612-1581', estado:'desembolso_pendiente', verificador_id:'u1', nombre_cliente:'Daniela María Pineda', creado_en:h(6), verificado_en:h(2), estado_desde:h(2), monto_aprobado:7000, forma_desembolso:'transferencia', dom_sector:'Satélite', dom_ciudad:'San Pedro Sula' }),
    Object.assign({}, base, { id:882, codigo:'S-2612-1582', estado:'rechazada_verificacion', verificador_id:'u1', nombre_cliente:'Mario Roberto Fúnez', creado_en:h(50), verificado_en:h(48), cerrado_en:h(48), verificacion_nota:'No vive en la dirección indicada', dom_sector:'Cofradía', dom_ciudad:'San Pedro Sula' }),
  ];
  let iid = 1;
  const it = (sid, item, o = {}) => Object.assign({ id:iid++, solicitud_id:sid, item, completado:false, nota:null }, o);
  const items = [it(901, 'domicilio'), it(901, 'trabajo'), it(902, 'domicilio'), it(902, 'trabajo'), it(903, 'domicilio'), it(903, 'entrega_efectivo'), it(906, 'domicilio')];
  const I = (sid, k) => items.find(x => x.solicitud_id === sid && x.item === k);
  const hecho = (x, min) => Object.assign(x, { tomada_en:m(min + 40), en_camino_en:m(min + 30), llegada_en:m(min + 10), completado:true, completado_en:m(min), actualizado_en:m(min), actualizado_por:'u1' });
  const visitas = [];
  if (['domok', 'final', 'exito', 'rechazo', 'efectivo', 'recorrido'].includes(VISTA)){
    hecho(I(901, 'domicilio'), 35); I(901, 'domicilio').nota = 'La atendió la mamá, confirma que vive ahí';
    visitas.push({ id:1, item_id:I(901, 'domicilio').id, tipo:'domicilio', resultado:'ok', nombre_cliente:'Laura Beatriz Mejía', solicitud_id:901, creado_en:m(35) });
    I(901, 'trabajo').tomada_en = m(75);
  }
  if (['final', 'exito', 'recorrido'].includes(VISTA)){ hecho(I(901, 'trabajo'), 5); I(901, 'trabajo').nota = 'Confirmado con recursos humanos';
    visitas.push({ id:2, item_id:I(901, 'trabajo').id, tipo:'trabajo', resultado:'ok', nombre_cliente:'Laura Beatriz Mejía', solicitud_id:901, creado_en:m(5) }); }
  if (VISTA === 'efectivo'){ hecho(I(903, 'domicilio'), 3); I(903, 'domicilio').nota = 'Cliente en casa, firmó el contrato'; }
  const plantillas = [{ id:1, titulo:'Voy en camino', activo:true, orden:1, texto:'Hola {cliente}, le saluda {verificador} de Más Pisto. Voy en camino a su domicilio para la visita de verificación de su préstamo.' },
    { id:2, titulo:'Confirmar visita', activo:true, orden:2, texto:'Hola {cliente}, le saluda {verificador} de Más Pisto. ¿Nos confirma a qué hora podemos visitarle hoy para verificar su solicitud?' }];
  const params = [{"clave":"hora_inicio","valor":7},{"clave":"hora_cierre_lv","valor":18},{"clave":"hora_cierre_sab","valor":18}];
  const tablas = { perfiles, solicitudes:sols, carteras:[], parametros:params, feriados:[], empleados:[], eventos:[], ingresos:[], verificacion_items:items, comentarios:[], plantillas_wa:plantillas, visitas };
  const cadena = t => { let rows = (tablas[t] || []).slice(), uno = false;
    const px = new Proxy(function(){}, { get(_, k){
      if (k === 'then') return (a, b) => Promise.resolve(uno ? { data:rows[0] || null, error:null } : { data:rows, error:null }).then(a, b);
      if (k === 'eq') return (c, v) => { rows = rows.filter(r => r[c] == null || String(r[c]) === String(v)); return px; };
      if (k === 'in') return (c, vs) => { rows = rows.filter(r => r[c] == null || vs.map(String).includes(String(r[c]))); return px; };
      if (k === 'maybeSingle' || k === 'single') return () => { uno = true; return px; };
      return () => px; } }); return px; };
  sb.from = t => cadena(t);
  sb.rpc = async (fn, a) => { let r = null;
    try { r = aplicarOp({ t:'rpc', fn, args:a || {}, uid:'d' + Math.random(), ts:new Date().toISOString() }, false); } catch(e){}
    if (fn === 'guardar_item' && a.p_completado){ const x = items.find(i => i.solicitud_id === a.p_id && i.item === a.p_item);
      if (x && ['domicilio','trabajo'].includes(x.item)) visitas.push({ id:visitas.length + 1, item_id:x.id, tipo:x.item, resultado:'ok', nombre_cliente:sols.find(s => s.id === a.p_id)?.nombre_cliente, solicitud_id:a.p_id, creado_en:new Date().toISOString() }); }
    return { data:r ?? null, error:null }; };
  sb.channel = () => ({ on(){ return this; }, subscribe(){ return this; } });
  navigator.geolocation && (navigator.geolocation.getCurrentPosition = (ok) => ok({ coords:{ latitude:15.5051, longitude:-88.0255 } }));
  window.confirm = () => true;
  const esperar = ms => new Promise(r => setTimeout(r, ms));
  init = async function(){
    S.user = { id:'u1' }; S.me = yo;
    $('#vLogin').classList.add('hidden'); $('#vApp').classList.remove('hidden');
    $('#whoName').textContent = yo.nombre; $('#whoRol').textContent = rolTxt(yo);
    await Promise.all([cargarPerfiles(), cargarParams(), cargarCarteras()]);
    S.sols = sols; S.evs = {}; S.solFull = Date.now();
    // Precarga los ítems de cada visita para el recorrido
    [901, 902, 903].forEach(id => { S.detCache[id] = { ing:[], items:items.filter(i => i.solicitud_id === id), evs:[] }; });
    S.tab = 'trabajo'; pintarTabs(); await pintar(); await esperar(300);
    const ir = async t => { S.tab = t; pintarTabs(); await pintar(); await esperar(400); };
    const abrir = async id => { await abrirDetalle(id); await esperar(500); };
    const verif = () => $('#verifCard')?.scrollIntoView({ block:'start' });
    const clic = async (sel) => { document.querySelector(sel)?.click(); await esperar(700); };
    const paso = async (item, p) => clic(`#sheetBody [data-vi="${item}"][data-vp="${p}"]`);
    const nota = (item, t) => { const x = document.querySelector(`#sheetBody .item[data-item="${item}"] [data-nota]`); if (x) x.value = t; };
    if (VISTA === 'inicio' || VISTA === 'recorrido') return;
    if (VISTA === 'abajo'){ window.scrollTo(0, 99999); return; }
    if (VISTA === 'precon'){ window.scrollTo(0, 99999); precontactoDlg(sols.find(s => s.id === 905)); await esperar(300); $('#pcRes').value = 'agendado'; $('#pcNota').value = 'Lunes 9 am en la casa, la espera la mamá'; return; }
    if (VISTA === 'porverificar') return ir('verificar');
    if (VISTA === 'verificadas') return ir('verificadas');
    if (VISTA === 'detalle') return abrir(901);
    if (VISTA === 'wa'){ await abrir(901); await abrirWhatsApp(sols[0]); return; }
    if (VISTA === 'verif'){ await abrir(901); verif(); return; }
    if (VISTA === 'tomada'){ await abrir(901); await paso('domicilio', 'tomar'); verif(); return; }
    if (VISTA === 'encamino'){ await abrir(901); await paso('domicilio', 'tomar'); await paso('domicilio', 'en_camino'); verif(); return; }
    if (VISTA === 'llegada'){ await abrir(901); await paso('domicilio', 'tomar'); await paso('domicilio', 'en_camino'); await paso('domicilio', 'llegada'); nota('domicilio', 'La atendió la mamá, confirma que vive ahí'); verif(); return; }
    if (VISTA === 'domok'){ await abrir(901); verif(); return; }
    if (VISTA === 'final'){ await abrir(901); $('#vNota').value = 'Todo en orden. Cliente localizado en casa y en el trabajo.'; $('#vNota').scrollIntoView({ block:'center' }); return; }
    if (VISTA === 'exito'){ await abrir(901); $('#vNota').value = 'Todo en orden. Cliente localizado en casa y en el trabajo.'; await clic('#vOk'); await esperar(600); return; }
    if (VISTA === 'rechazo'){ await abrir(901); $('#vNota').value = 'En el trabajo dicen que ya no labora ahí desde octubre.'; $('#vNota').scrollIntoView({ block:'center' }); await clic('#vBad'); return; }
    if (VISTA === 'efectivo'){ await abrir(903); verif(); return; }
  };
  const ORDEN = ['inicio','abajo','precon','porverificar','detalle','wa','verif','tomada','encamino','llegada','domok','final','exito','rechazo','efectivo','verificadas'];
  const AUTO = +(P.get('auto') || 0);
  const sigue = () => { if (!AUTO) return; const i = ORDEN.indexOf(VISTA); if (i < 0 || i === ORDEN.length - 1) return;
    setTimeout(() => { location.href = location.pathname + '?vista=' + ORDEN[i + 1] + '&auto=' + AUTO; }, AUTO * 1000); };
  const st = document.createElement('style'); st.textContent = 'vercel-live-feedback,#vercel-live-feedback{display:none!important}'; document.head.appendChild(st);
  setTimeout(() => init().then(sigue, sigue), 50);
})();
