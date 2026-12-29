// DEMO temporal para capturas (no publicar): análisis automático con los cuatro arreglos del 29-dic-2026.
// Datos inventados. ?c=2001|2002|2003  &v=ficha|carga  &antes=1 (como estaba: sin aa_datos)
(function(){
  const P = new URLSearchParams(location.search), CID = +(P.get('c') || 2001), VISTA = P.get('v') || 'ficha', ANTES = P.get('antes') === '1';
  // Datos de ejemplo (inventados), no son clientes reales.
  const plan = (ini, n, monto) => { const out = []; let [y, m] = ini.split('-').map(Number), d = +ini.slice(8) < 15 ? 15 : 30; if (d === 30 && +ini.slice(8) >= 30){ d = 15; m++; }
    for (let k = 1; k <= n; k++){ if (m > 12){ m = 1; y++; } out.push([k, `${y}-${String(m).padStart(2, '0')}-${d}`, monto]); if (d === 15) d = 30; else { d = 15; m++; } } return out; };
  const pagosDe = (qs, hasta, tarde = {}) => qs.filter(q => q[1] <= hasta).map(q => { const t = tarde[q[1]]; const f = new Date(q[1] + 'T12:00'); f.setDate(f.getDate() + (t ?? 1)); return [f.toLocaleDateString('en-CA'), q[2]]; });
  const q1 = plan('2026-09-04', 24, 2350), q2 = plan('2026-08-01', 16, 1700);
  const DATA = [
    { c:[2001, 30000, '2025-11-10', 'Precalificando'], cart:2, nom:'Cliente ejemplo 1',
      pr:[['importado_yit', 'activo', 'nivelado', 'quincenal', 30000, '2026-09-04', true, q1, pagosDe(q1, '2026-11-15')],
          ['propio', 'activo', 'nivelado', 'quincenal', 30000, '2026-12-22', false, [], []]],
      dom:['2025-11-10', '2026-12-20T15:00:00+00:00', '2026-09-04T16:00:00+00:00'], ev:[['verificacion', '2026-09-04T16:00:00+00:00', 'Presencial']],
      ph:[['2025-11-10T15:00:00+00:00', 20000, 45000], ['2026-09-03T15:00:00+00:00', 30000, 45000]],
      co:[19900, 0, null, [['2026-12-01', '2026-11-30', 2350], ['2026-12-16', '2026-12-15', 2350]], '2026-12-29'],
      hi:[null, 'Gestión Telefónica', false, false, [['2025-11-10', 20000, 'NIVELADO. QUINCENAL', false], ['2026-09-04', 30000, 'NIVELADO. QUINCENAL', false]]], so:null, in:null,
      aa:{ refi_pendiente:'2026-12-22', yit_reemplazado:true, mora:0, vc_pendientes:[{ id:1, fecha:'2026-12-22', monto:30000, saldo:30000, intereses:0, mora:0, tipo:'refinanciamiento' }],
           lista_desde:'2026-12-09', lista_hasta:'2026-12-28', dias_cobro:[{ fecha:'2026-12-16', hasta:'2026-12-16T18:46:23' }], lista_pagos:[{ fecha:'2026-12-16', valor:2350, registrado:'2026-12-16T10:12:00', tipo:'NIVELADO. QUINCENAL' }] } },
    { c:[2002, 12000, '2026-08-01', 'Precalificando'], cart:4, nom:'Cliente ejemplo 2',
      pr:[['importado_yit', 'activo', 'nivelado', 'quincenal', 12000, '2026-08-01', true, q2, pagosDe(q2, '2026-11-15', { '2026-10-15':5 })]],
      dom:['2026-08-01', '2026-12-20T15:00:00+00:00', '2026-08-01T16:00:00+00:00'], ev:[['verificacion', '2026-08-01T16:00:00+00:00', 'Presencial']],
      ph:[['2026-08-01T15:00:00+00:00', 12000, 26000]],
      co:[6900, 0, null, [['2026-12-01', '2026-11-30', 1700], ['2026-12-19', '2026-12-15', 1700]], '2026-12-29'],
      hi:[null, 'Gestión Telefónica #2', false, false, [['2026-08-01', 12000, 'NIVELADO. QUINCENAL', false]]], so:null, in:null,
      aa:{ refi_pendiente:null, yit_reemplazado:false, mora:0, vc_pendientes:[], lista_desde:'2026-12-09', lista_hasta:'2026-12-28',
           dias_cobro:[{ fecha:'2026-12-01', hasta:'2026-12-01T09:00:00' }, { fecha:'2026-12-19', hasta:'2026-12-19T09:10:00' }],
           lista_pagos:[{ fecha:'2026-12-18', valor:1700, registrado:'2026-12-18T14:53:57', tipo:'NIVELADO. QUINCENAL' }] } },
    { c:[2003, 15000, '2025-06-02', 'Precalificando'], cart:2, nom:'Cliente ejemplo 3',
      pr:[['importado_yit', 'activo', 'nivelado', 'quincenal', 12000, '2026-08-01', true, q2, pagosDe(q2, '2026-11-30')]],
      dom:['2025-06-02', '2026-12-20T15:00:00+00:00', '2026-08-01T16:00:00+00:00'], ev:[['verificacion', '2026-08-01T16:00:00+00:00', 'Presencial']],
      ph:[['2025-06-02T15:00:00+00:00', 15000, 30000]],
      co:[8000, 450, null, [['2026-12-01', '2026-11-30', 1700]], '2026-12-29'],
      hi:[null, 'Gestión Telefónica', false, false, [['2025-06-02', 15000, 'PREST. QUINCENAL', false], ['2026-08-01', 12000, 'NIVELADO. QUINCENAL', false]]], so:null, in:null,
      aa:{ refi_pendiente:null, yit_reemplazado:false, mora:120, vc_pendientes:[], lista_desde:'2026-12-09', lista_hasta:'2026-12-28', dias_cobro:[], lista_pagos:[] } } ];
  const AD = { id:'ad', nombre:'Administrador (ejemplo)', rol:'admin', activo:true, roles_extra:[] };
  const PARAMS = { porcentaje_limite:0.5, techo_regular:15000, factor_quincenal:2, factor_semanal:4, redondeo:1000, techo_refi:30000, disponible_minimo:2000, refi_tolerancia:150, ingreso_minimo:13000,
    bloqueo_dias_atraso:45, limite_minimo_bloqueo:5000, pago_tardio_dias:3, aum_dias_ultimo:90, aum_antig_dias:90, tipob_activa:0, ingreso_tope_limite:30000, aum100_max_tardios:2, techo_rubro_especial:15000, refi_tardios_no_aplica:2 };
  const CARTS = [[2,'Gestión Telefónica',false],[3,'Gestión Presencial',true],[4,'Gestión Telefónica #2',false]].map(([id, nombre, s], i) => ({ id, nombre, sin_refinanciamiento:s, activa:true, orden:i, grupo:'cobro' }));
  const dniDe = id => `0501-1990-${String(id).padStart(5, '0')}`;
  function caso(x){
    const id = x.c[0], hoy = hoyHN();
    const co = x.co, act = (x.pr || []).find(p => p[1] === 'activo');
    const pr = (x.pr || []).map((p, k) => ({ id:9000 + id * 10 + k, origen:p[0], estado:p[1], modalidad:p[2], frecuencia:p[3], monto:p[4], fecha_desembolso:p[5], yit_plan_completo:p[6], tasa:6, plazo:(p[7] || []).length || 12,
      dias_pago:[15, 30], saldo_capital:p[1] === 'activo' ? (p[0] === 'propio' ? p[4] : co[0]) : 0, saldo_mora:0, saldo_cuotas:0, saldo_total:p[1] === 'activo' ? co[0] : 0, saldo_en:'2026-12-25',
      cuotas:(p[7] || []).map(q => ({ numero:q[0], fecha:q[1], cuota:q[2], capital:Math.round(q[2] * 0.6 * 100) / 100, interes:Math.round(q[2] * 0.4 * 100) / 100, yit_balance:q[1] > '2026-12-25' ? q[2] : 0, yit_dias:0, mora:0 })),
      yit_pagos:(p[8] || []).map((y, j) => ({ yit_id:j + 1, fecha:y[0], valor:y[1], documento:'PP-' + (1000 + j), es_desembolso:false })), abonos:[] }));
    const cliente = { id, nombre:x.nom, dni:dniDe(id), telefono:'9999-0000', limite_credito:x.c[1], yit_primer_prestamo:x.c[2], estado_credito:x.c[3], activo:true, creado_en:'2026-12-05T00:00:00Z', yit_copiado_en:'2026-12-21T00:00:00Z' };
    const f = { cliente, archivos:[], referencias:[], limite_historial:[], solicitudes:[], prestamos:pr,
      domicilios:x.dom ? [{ id:id * 10, tipo:'casa', vigente:true, direccion:'Dirección de ejemplo', ciudad:'San Pedro Sula', sector:'Sector de ejemplo', desde:x.dom[0], creado_en:x.dom[1], ubicacion_en:x.dom[2], n_historial:0 }] : [] };
    const cart = CARTS.find(c => c.id === x.cart);
    return { id, f, ex:{ abonos:{}, cartera:cart ? { id:cart.id, nombre:cart.nombre, de:'YIT' } : null, cartera_editable:false, cartera_cambios:[] },
      ev:(x.ev || []).map((e, j) => ({ id:j, tipo:'casa', evento:e[0], en:e[1], modo:e[2], origen:'yit', datos:{} })),
      ph:(x.ph || []).map((h, j) => ({ id:j, tipo:'perfil', en:h[0], origen:'yit', datos:{ limite:h[1], ingresos:h[2], aprobacion:x.c[3] } })),
      cobro:{ saldo_capital:co[0], intereses:co[1], atraso:co[2] ? { n:co[2][0], monto:co[2][1], desde:co[2][2] } : null, pagos:(co[3] || []).map(g => ({ fecha_pago:g[0], fecha_cuota:g[1], monto:g[2] })), pagos_desde:'2026-11-30', carga_fecha:co[4] },
      hist:{ fuente:'actual', por_dni:true, nombre:x.nom, limite:x.hi[0], zona:x.hi[1], bloqueado:x.hi[2], incobrable:x.hi[3], prestamos:(x.hi[4] || []).map(p => ({ fecha:p[0], monto:p[1], modalidad:p[2], arreglo:p[3] })) },
      sols:(x.so || []).map(s => ({ id:s[0], codigo:'S-' + s[0], tipo:s[1], creado_en:s[2], tipo_pago:s[3], rubro_especial:s[4], verificado_en:s[5], actualizar_domicilio:s[6], dni:dniDe(id) })),
      ingresos:(x.in || []).map(i => ({ solicitud_id:i[0], fecha:i[1], monto:i[2], categoria:i[3] })), aa:x.aa };
  }
  const C = {}; DATA.forEach(x => { C[x.c[0]] = caso(x); });
  const porDni = d => Object.values(C).find(c => c.f.cliente.dni.replace(/\D/g, '') === String(d || '').replace(/\D/g, ''));
  const tablas = { perfiles:[AD], carteras:CARTS, parametros:Object.entries(PARAMS).map(([clave, valor]) => ({ clave, valor:String(valor) })), feriados:[], empleados:[], eventos:[], config_app:[], refi_clientes:[] };
  const cadena = t => { let rows = (tablas[t] || []).slice(), uno = false;
    if (t === 'solicitudes') rows = Object.values(C).flatMap(c => c.sols);
    if (t === 'ingresos') rows = Object.values(C).flatMap(c => c.ingresos);
    const px = new Proxy(function(){}, { get(_, k){
      if (k === 'then') return (a, b) => Promise.resolve(uno ? { data:rows[0] || null, error:null } : { data:rows, error:null }).then(a, b);
      if (k === 'catch') return fn => px;
      if (k === 'eq') return (c, v) => { rows = rows.filter(r => r[c] == null || String(r[c]) === String(v)); return px; };
      if (k === 'in') return (c, vs) => { rows = rows.filter(r => vs.map(String).includes(String(r[c]))); return px; };
      if (k === 'maybeSingle' || k === 'single') return () => { uno = true; return px; };
      return () => px; } }); return px; };
  sb.from = t => cadena(t);
  sb.storage = { from: () => ({ createSignedUrls: async r => ({ data:r.map(path => ({ path, signedUrl:'' })) }), createSignedUrl: async () => ({ data:{ signedUrl:'' } }) }) };
  sb.rpc = async (fn, a) => {
    const c = a && (a.p_id || a.p_cliente_id) ? C[a.p_id || a.p_cliente_id] : null;
    const d = { cliente_ficha:() => JSON.parse(JSON.stringify(c.f)), cliente_ficha_extra:() => c.ex, cliente_telefonos:() => [], cliente_domicilio_eventos:() => c.ev, cliente_perfil_historial:() => c.ph,
      refi_revision_cobro:() => { const x = Object.values(C).find(z => rfKey(z.f.cliente.nombre) === a.p_clave); return x ? x.cobro : null; },
      hist_buscar:() => { const x = porDni(a.p_dni) || Object.values(C).find(z => z.f.cliente.nombre === a.p_nombre); return { clientes:x ? [x.hist] : [], fuentes:2 }; },
      clientes_lista:() => { const x = porDni(a.p_q); return x ? [{ id:x.id, dni:x.f.cliente.dni, nombre:x.f.cliente.nombre }] : []; },
      buscar_cliente:() => { const x = porDni(a.p_dni); return x ? { encontrado:false, actual:{ nombre:x.f.cliente.nombre, cartera:x.hist.zona, tels:[{ t:'99990000' }] }, cartera_sugerida:x.ex.cartera?.id || null } : { encontrado:false }; },
      aa_datos:() => { if (ANTES) return null; const x = Object.values(C).find(z => rfKey(z.f.cliente.nombre) === a.p_clave); return x ? { carga_fecha:'2026-12-29', yit_prestamos:[], ...x.aa } : null; },
      cobro_ajuste_hora_estado:() => ({ carga_fecha:'2026-12-29', corregida_desde:null, ajustadas:13, monto:4232.94, nuevas_con_sobrante:0 }),
      cli_contacto:() => null, cliente_familia:() => null, ubicacion_momento_ver:() => [], clientes_filtros:() => [] }[fn];
    return { data:d ? d() : null, error:null };
  };
  sb.functions = { invoke: async () => ({ data:{}, error:null }) };
  sb.channel = () => ({ on(){ return this; }, subscribe(){ return this; } });
  sb.removeChannel = () => {};
  const esperar = ms => new Promise(r => setTimeout(r, ms));
  init = async function(){
    S.user = { id:AD.id }; S.me = AD; S.offline = false;
    $('#vLogin').classList.add('hidden'); $('#vApp').classList.remove('hidden');
    $('#whoName').textContent = AD.nombre; $('#whoRol').textContent = rolTxt(AD);
    await Promise.all([cargarPerfiles(), cargarParams(), cargarCarteras()]); S.sols = []; S.evs = {}; S.solFull = Date.now();
    S.tab = 'clientes'; pintarTabs(); await pintar(); await esperar(400);
    if (VISTA === 'carga'){
      S.tab = 'cobro'; cbCargaDlg(); await esperar(800);
      const X = await rfXlsx(), filas = [['#', 'Cliente', 'Tipo', 'Valor', 'Fecha', 'Registrado', 'Caja', 'Cartera', 'Usuario']];
      for (let k = 1; k <= 1139; k++){ const d = 9 + (k % 20); filas.push([k, `Cliente ejemplo ${k % 731 + 1}`, k % 5 ? 'NIVELADO. QUINCENAL' : 'PREST. QUINCENAL', 1000 + (k * 37) % 2000, `2026-12-${String(d).padStart(2, '0')}`, `2026-12-${String(d).padStart(2, '0')} ${String(8 + k % 12).padStart(2, '0')}:15:00`, 'Bac', 'Gestión Telefónica', 'Gestor']); }
      const wb = X.utils.book_new(); X.utils.book_append_sheet(wb, X.utils.aoa_to_sheet(filas), 'Pagos');
      const file = new File([X.write(wb, { type:'array', bookType:'xlsx' })], 'Lista_Pagos 1.xlsx');
      const inp = document.querySelector('#cbFiles'), dt = new DataTransfer(); dt.items.add(file); inp.files = dt.files; inp.dispatchEvent(new Event('change'));
      await esperar(1500);
    } else if (VISTA === 'nueva'){ nuevaSolicitudDlg(); await esperar(300); const i = document.querySelector('#nDni'); i.value = C[CID].f.cliente.dni; i.oninput(); await esperar(2500); }
    else { abrirFichaCliente(CID); await esperar(2500); }
    window.__listo = true;
  };
  setTimeout(() => init(), 50);
})();
