// DEMO para capturas: datos de ejemplo, sin servidor. No es parte de la app. Nunca fusionar.
(function(){
  const P = new URLSearchParams(location.search), ROLQ = P.get('rol') || 'asesor', VISTA = P.get('vista') || 'nueva';
  const iso = ms => new Date(ms).toISOString(), h = x => iso(Date.now() - x * 3600e3), m = x => iso(Date.now() - x * 60e3);
  const AS = { id:'as', nombre:'Tania Asesora', rol:'asesor', activo:true, roles_extra:[] };
  const PV = { id:'pv', nombre:'Pedro Verificador', rol:'verificador', activo:true, roles_extra:[] };
  const AN = { id:'an', nombre:'Nery Analista', rol:'analista', activo:true, roles_extra:[] };
  const yo = ROLQ === 'verificador' ? PV : AS;
  const lead = { id:901, nombre:'Karla Patricia Rosales', dni:'0501199501234', telefono:'50498765432', tipo:'nuevo', canal:'whatsapp', estado:'nuevo', creado_en:h(7),
    empresa:'Supermercados La Colonia', ingreso_pago:8250, tipo_pago:'Quincenal', ingreso_mensual:16500, sector:'Satélite', ciudad:'San Pedro Sula', edad:31,
    monto_deseado:10000, antiguedad:'2 años', como_nos_conocio:'Facebook', datos:{} };
  const hoja = (extra = {}) => ({ visita:{ k:'hoy', txt:'Hoy, en cuanto se apruebe', en:h(3) }, ...extra });
  const sol = (o) => ({ tipo:'nuevo', asesor_id:'as', creado_en:h(30), estado_desde:h(2), actualizado_en:h(1), forma_desembolso:'transferencia', monto_aprobado:12000, monto_solicitado:12000,
    verificador_id:'pv', datos_cliente:{ hoja:hoja() }, enviado_analisis_en:h(6), dictamen_en:h(3), ...o });
  const sols = [
    sol({ id:101, codigo:'S-2612-1512', nombre_cliente:'Laura Beatriz Mejía', dni:'0501-1990-11111', telefono:'9876-1111', estado:'por_verificar', dom_sector:'Col. Satélite', dom_ciudad:'San Pedro Sula', dom_ref:'Casa esquinera azul' }),
    sol({ id:102, codigo:'S-2612-1513', nombre_cliente:'Kevin Josué Paz', dni:'0501-1992-22222', telefono:'9876-2222', estado:'por_verificar', dom_sector:'Res. Los Álamos', dom_ciudad:'Choloma', dom_lat:15.61, dom_lng:-87.95,
      datos_cliente:{ hoja:hoja({ visita:{ k:'hoy_tarde', txt:'Hoy en la tarde', en:h(3) } }) } }),
    sol({ id:103, codigo:'S-2612-1514', nombre_cliente:'José Manuel Rivera', dni:'0501-1988-33333', telefono:'9876-3333', estado:'por_verificar', forma_desembolso:'efectivo', monto_aprobado:8000, monto_solicitado:8000,
      dom_sector:'Col. Jardines del Valle', dom_ciudad:'San Pedro Sula', dom_lat:15.52, dom_lng:-88.01, datos_cliente:{ hoja:hoja({ visita:{ k:'man_am', txt:'Mañana en la mañana, de 8 a 12', en:h(3) } }) } }),
    sol({ id:104, codigo:'S-2612-1509', nombre_cliente:'Ana Lucía Martínez', dni:'0501-1993-44444', telefono:'9876-4444', estado:'por_verificar', dom_sector:'Barrio Medina', dom_ciudad:'San Pedro Sula', dom_lat:15.50, dom_lng:-88.02 }),
    sol({ id:105, codigo:'S-2612-1530', nombre_cliente:'Sofía Castro', dni:'0501-1996-55555', telefono:'9876-5555', estado:'en_analisis', dictamen_en:null, analisis_tomado_en:h(1), analisis_tomado_por:'an' }),
    { id:110, codigo:'S-2612-1540', nombre_cliente:'Karla Patricia Rosales', dni:'0501-1995-01234', telefono:'9876-5432', tipo:'nuevo', estado:'borrador', asesor_id:'as', creado_en:m(1), estado_desde:m(1), actualizado_en:m(1),
      datos_cliente:{ hoja:{} }, tipo_pago:'Quincenal' },
  ];
  const it = (id, sid, item, o = {}) => ({ id, solicitud_id:sid, item, completado:false, nota:null, foto_path:null, actualizado_por:null, actualizado_en:h(2), en_camino_en:null, llegada_en:null, completado_en:null, tomada_en:null, tomada_por:null, ...o });
  const items = [
    it(1, 101, 'domicilio', { tomada_en:m(40), en_camino_en:m(12) }), it(2, 101, 'foto_perfil'), it(3, 101, 'referencias'),
    it(4, 102, 'domicilio', { tomada_en:m(30) }), it(5, 102, 'foto_perfil'), it(6, 102, 'referencias'),
    it(7, 103, 'domicilio'), it(8, 103, 'foto_perfil'), it(9, 103, 'referencias'), it(10, 103, 'entrega_efectivo'),
    it(11, 104, 'domicilio', { tomada_en:h(3), en_camino_en:h(2.6), llegada_en:h(2.3), completado:true, completado_en:h(2), actualizado_en:h(2) }), it(12, 104, 'foto_perfil'), it(13, 104, 'referencias'),
  ];
  if (VISTA === 'llegue') items[0].llegada_en = null;
  const tablas = { perfiles:[AS, PV, AN], parametros:[], feriados:[], carteras:[], solicitudes:sols, eventos:[], comentarios:[], comentarios_leidos:[], verificacion_items:items,
    visitas:[{ id:1, item_id:99, tipo:'domicilio', resultado:'ok', nombre_cliente:'Pedro Antonio Ramos', solicitud_id:90, creado_en:h(4) }], bot_leads:[lead], ingresos:[], empleados:[] };
  const cadena = t => { let rows = (tablas[t] || []).slice(), uno = false;
    const px = new Proxy(function(){}, { get(_, k){
      if (k === 'then') return (a, b) => Promise.resolve(uno ? { data:rows[0] || null, error:null } : { data:rows, error:null }).then(a, b);
      if (k === 'eq') return (c, v) => { rows = rows.filter(r => r[c] == null || String(r[c]) === String(v)); return px; };
      if (k === 'in') return (c, vs) => { rows = rows.filter(r => vs.map(String).includes(String(r[c]))); return px; };
      if (k === 'maybeSingle' || k === 'single') return () => { uno = true; return px; };
      return () => px; } }); return px; };
  sb.from = t => cadena(t);
  sb.rpc = async (fn, a) => {
    if (fn === 'buscar_cliente') return { data:{ encontrado:false }, error:null };
    if (fn === 'marcar_paso_verificacion'){ const i = items.find(x => x.solicitud_id === a.p_id && x.item === a.p_item); if (i){ if (a.p_paso === 'llegada') i.llegada_en = iso(Date.now()); if (a.p_paso === 'en_camino') i.en_camino_en = iso(Date.now()); } return { data:{}, error:null }; }
    return { data:null, error:null };
  };
  sb.channel = () => ({ on(){ return this; }, subscribe(){ return this; } });
  sb.removeChannel = () => {};
  try { navigator.geolocation.getCurrentPosition = ok => ok({ coords:{ latitude:15.5051, longitude:-88.0251, accuracy:12 } }); } catch(e){}
  const esperar = ms => new Promise(r => setTimeout(r, ms));
  init = async function(){
    S.user = { id:yo.id }; S.me = yo; S.detCache = {}; S.cmCache = {};
    $('#vLogin').classList.add('hidden'); $('#vApp').classList.remove('hidden');
    $('#whoName').textContent = yo.nombre; $('#whoRol').textContent = rolTxt(yo);
    await Promise.all([cargarPerfiles(), cargarParams(), cargarCarteras()]);
    S.sols = sols; S.evs = {}; S.com = {}; S.solFull = Date.now();
    S.tab = tabsRol()[0][0]; pintarTabs(); pintar();
    if (typeof pbCargar === 'function') try { await pbCargar(); } catch(e){}
    await esperar(400);
    if (VISTA === 'nueva'){ nuevaSolicitudDlg({ nombre:lead.nombre, dni:lead.dni, tel:'9876-5432', tipo:'nuevo', lead }); }
    else if (VISTA === 'hoja'){ const s = sols.find(x => x.id === 110); s.datos_cliente.hoja = { ...hojaPreDe({ lead }).h }; await abrirDetalle(110); await esperar(500); hojaDialogo(s); await esperar(400); document.querySelector('.hj-g[data-g="2"]')?.scrollIntoView({ block:'start' }); }
    else if (VISTA === 'recorrido' || VISTA === 'llegue'){
      if (VISTA === 'llegue'){ await esperar(600); document.querySelector('#mtRec [data-vp="llegada"]')?.click(); }
    }
    else if (VISTA === 'visita'){ await abrirDetalle(101); }
  };
  setTimeout(() => init(), 50);
})();
