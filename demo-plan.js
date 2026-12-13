// DEMO para capturas: datos de ejemplo, sin servidor. No es parte de la app.
(function(){
  const P = new URLSearchParams(location.search), CID = +(P.get('c') || 101);
  const hoy = hoyHN(), iso = ms => new Date(ms).toISOString();
  const AD = { id:'ad', nombre:'Administrador (ejemplo)', rol:'admin', activo:true, roles_extra:[] };
  // fechas 15 y fin de mes desde una fecha
  const finMes = (y, m) => new Date(Date.UTC(y, m + 1, 0)).getUTCDate();
  const fechas = (desde, n) => { const out = []; let [y, m] = desde.split('-').map(Number); m--; let d = 15;
    const ini = desde; while (out.length < n){ for (const dd of [15, finMes(y, m)]){ const f = `${y}-${String(m + 1).padStart(2, '0')}-${String(dd).padStart(2, '0')}`;
      if (f > ini && out.length < n && (Date.parse(f) - Date.parse(ini)) / 864e5 >= 10) out.push(f); } m++; if (m > 11){ m = 0; y++; } } return out; };
  const r2 = x => Math.round(x * 100) / 100;
  // insoluto quincenal (cuota francesa); pagadas = cuántas cuotas pagadas; abono = abono a capital al pagar la última pagada
  function insoluto(monto, tasa, n, desde, pagadas, abono = 0){
    const fs = fechas(desde, n), out = []; let saldo = monto, cuota = r2(monto * tasa / (1 - Math.pow(1 + tasa, -n)));
    for (let i = 0; i < n && saldo > 0.005; i++){
      const int = r2(saldo * tasa); let cap = r2(cuota - int); if (i === n - 1 || cap > saldo) cap = r2(saldo);
      const pag = i < pagadas;
      out.push({ numero:i + 1, fecha:fs[i], capital:cap, interes:int, cuota:r2(cap + int), pagado_capital:pag ? cap : 0, pagado_interes:pag ? int : 0, pagada_en:pag ? fs[i] : null });
      saldo = r2(saldo - cap);
      if (abono && i === pagadas - 1){ saldo = r2(saldo - abono); const rest = n - i - 1; cuota = r2(saldo * tasa / (1 - Math.pow(1 + tasa, -rest))); }
    }
    return out;
  }
  const cliA = { id:101, nombre:'JOSE LUIS MARTINEZ PAZ', dni:'0501-1988-01234', telefono:'98112034', fecha_nacimiento:'1988-04-12', sexo:'M', limite_credito:10000, tasa_aprobada:10, fechas_pago:'15 y 30', estado_credito:'Aprobado', activo:true, creado_en:'2026-09-10T15:00:00Z' };
  const prA = (abono) => ({ id:501, origen:'propio', estado:'activo', modalidad:'insoluto', frecuencia:'quincenal', monto:10000, tasa:10, tasa_mensual:0.20, plazo:16, dias_pago:[15, 30], fecha_desembolso:'2026-09-20',
    cuotas:insoluto(10000, 0.10, 16, '2026-09-20', 4, abono),
    abonos:[{ id:1, monto:1278.17, fecha:'2026-09-30', capital:278.17, interes:1000, anulado:false, dias_tarde:0 }, { id:2, monto:1278.17, fecha:'2026-10-15', capital:306, interes:972, anulado:false, dias_tarde:0 },
      { id:3, monto:1278.17, fecha:'2026-10-31', capital:336, interes:942, anulado:false, dias_tarde:0 }, { id:4, monto:1278.17 + abono, fecha:'2026-11-15', capital:370 + abono, interes:908, abono_capital:abono, anulado:false, dias_tarde:0, descripcion:abono ? 'Cuota #4 y abono a capital' : 'Cuota #4' }] });
  // YIT con plan completo, nivelado quincenal, 2 cuotas atrasadas
  const yitCuotas = (() => { const fs = fechas('2026-06-25', 12); return fs.map((f, i) => { const cap = 1250, int = 900, pag = i < 9;
    const bal = pag ? 0 : f < hoy ? cap + int : cap + int; return { numero:i + 1, fecha:f, capital:cap, interes:int, mora:!pag && f < hoy ? 200 : 0, yit_balance:bal, yit_dias:0 }; }); })();
  const cliB = { id:102, nombre:'MARIA FERNANDA REYES CRUZ', dni:'0501-1990-04411', telefono:'97334410', limite_credito:20000, tasa_aprobada:6, fechas_pago:'15 y 30', estado_credito:'Aprobado', activo:true, creado_en:'2026-03-01T15:00:00Z' };
  const prB = { id:2103, origen:'importado_yit', yit_plan_completo:true, yit_tipo:'NIVELADO QUINCENAL', estado:'activo', modalidad:'nivelado', frecuencia:'quincenal', monto:15000, tasa:6, plazo:12, fecha_desembolso:'2026-06-25', saldo_en:'2026-12-12',
    saldo_capital:3750, saldo_mora:400, cuotas:yitCuotas, yit_pagos:[], abonos:[] };
  // YIT solo cuotas vencidas (la mayoría de la cartera)
  const cliC = { id:103, nombre:'CARLOS ALBERTO SOSA MEJIA', dni:'0501-1985-07712', telefono:'95807712', limite_credito:8000, tasa_aprobada:7, fechas_pago:'15 y 30', estado_credito:'Aprobado', activo:true, creado_en:'2026-05-01T15:00:00Z' };
  const prC = { id:1880, origen:'importado_yit', yit_plan_completo:false, estado:'activo', modalidad:'nivelado', frecuencia:'quincenal', monto:8000, tasa:7, plazo:16, fecha_desembolso:'2026-09-05', saldo_en:'2026-12-12', saldo_capital:6500, saldo_mora:400,
    cuotas:[{ numero:1, fecha:'2026-11-15', cap_pendiente:500, int_pendiente:560, mora:200 }, { numero:2, fecha:'2026-11-30', cap_pendiente:500, int_pendiente:560, mora:200 }], abonos:[] };
  const cliD = { ...cliB, id:104, nombre:'ANA LUCIA PEREZ BONILLA', dni:'0501-1992-05520' };
  const base = { archivos:[], referencias:[], domicilios:[], limite_historial:[] };
  const fichas = { 101:{ ...base, cliente:cliA, prestamos:[prA(0)] }, 111:{ ...base, cliente:cliA, prestamos:[prA(600)] }, 102:{ ...base, cliente:cliB, prestamos:[prB] }, 103:{ ...base, cliente:cliC, prestamos:[prC] }, 104:{ ...base, cliente:cliD, prestamos:[prB] } };
  const refi = [{ clave:rfKey(cliA.nombre), nivel:80, limite:10000 }, { clave:rfKey(cliB.nombre), nivel:100, limite:20000 }, { clave:rfKey(cliC.nombre), nivel:50, limite:8000 }, { clave:rfKey(cliD.nombre), nivel:80, limite:20000 }];
  const tablas = { perfiles:[AD], carteras:[], parametros:[['disponible_minimo', 2000], ['refi_meses_aumento', 3], ['aum_dias_ultimo', 90], ['techo_refi', 30000]].map(([clave, valor]) => ({ clave, valor:String(valor) })),
    feriados:[], empleados:[], solicitudes:[], eventos:[], config_app:[], refi_clientes:refi };
  const cadena = t => { let rows = (tablas[t] || []).slice(), uno = false;
    const px = new Proxy(function(){}, { get(_, k){
      if (k === 'then') return (a, b) => Promise.resolve(uno ? { data:rows[0] || null, error:null } : { data:rows, error:null }).then(a, b);
      if (k === 'eq') return (c, v) => { rows = rows.filter(r => r[c] == null || String(r[c]) === String(v)); return px; };
      if (k === 'maybeSingle' || k === 'single') return () => { uno = true; return px; };
      return () => px; } }); return px; };
  sb.from = t => cadena(t);
  sb.storage = { from: () => ({ createSignedUrls: async r => ({ data:r.map(path => ({ path, signedUrl:'' })) }), createSignedUrl: async () => ({ data:{ signedUrl:'' } }) }) };
  sb.rpc = async (fn, a) => {
    const d = { cliente_ficha:() => JSON.parse(JSON.stringify(fichas[a.p_id])), cliente_ficha_extra:() => ({ abonos:{}, cartera:null, cartera_editable:false, cartera_cambios:[] }), cliente_telefonos:() => [], cliente_domicilio_eventos:() => [],
      clientes_buscar:() => [], ubicacion_momento_ver:() => [] }[fn];
    return { data:d ? d() : null, error:null };
  };
  sb.functions = { invoke: async () => ({ data:{}, error:null }) };
  sb.channel = () => ({ on(){ return this; }, subscribe(){ return this; } });
  const esperar = ms => new Promise(r => setTimeout(r, ms));
  init = async function(){
    S.user = { id:AD.id }; S.me = AD;
    $('#vLogin').classList.add('hidden'); $('#vApp').classList.remove('hidden');
    $('#whoName').textContent = AD.nombre; $('#whoRol').textContent = rolTxt(AD);
    await Promise.all([cargarPerfiles(), cargarParams(), cargarCarteras()]); S.sols = []; S.evs = {}; S.solFull = Date.now();
    S.tab = 'clientes'; pintarTabs(); await pintar(); await esperar(500);
    abrirFichaCliente(CID); await esperar(1800);
    document.getElementById('clPlan')?.scrollIntoView({ block:'start' }); window.__listo = true;
  };
  setTimeout(() => init(), 50);
})();
