// ================== Refinanciar: detalle del cliente en vista completa ==================
// Antes era una ventana emergente. Aquí el analista hace de una vez el análisis de comportamiento de pagos
// (pega el reporte, pone la fecha de cuota de cada pago), ve el cálculo del monto aprobado y marca si aplica.
// Regla (11-dic-2026): con 2 o más pagos tardíos en los pagos revisados el cliente queda en "No aplica" automáticamente.
// El analista puede quitar ese bloqueo para un cliente (analisis.ignorar_tard): queda registrado quién y cuándo.
// Con el análisis completo se llenan solos el nuevo límite, si aplica y el nivel del límite (rfaSugerido); el analista
// los puede cambiar y se guardan al tocar Guardar.
// El análisis se guarda en refi_clientes.analisis y se conserva entre cortes.

const rfaNoAplicaDesde = () => +(S.params?.refi_tardios_no_aplica) || 2;

function rfAbrir(k){
  RF.det = k; RF.yLista = window.scrollY; RF.limTocado = false; RF.apTocado = false; RF.nvTocado = false;
  RF.volverA = RF.volverSig || null; RF.volverSig = null;   // 'trabajo' si se abrió desde Mi trabajo del asesor
  history.pushState({ rfdet:1 }, '');
  if (!rfPintarDetalle()){ RF.det = null; histBack(); return; }
  window.scrollTo(0, 0);
}
function rfCerrarDetalle(fromPop){
  if (!RF.det) return;
  RF.det = null;
  const y = RF.yLista || 0;
  const volver = RF.volverA; RF.volverA = null;
  const fin = () => {
    if (S.tab !== 'refi') return;
    // Abierto desde Mi trabajo: se regresa ahí y no a la lista de Refinanciar
    if (volver && tabsRol().some(t => t[0] === volver)){ S.tab = volver; pintarTabs(); Promise.resolve(pintar()).then(() => window.scrollTo(0, y)); return; }
    Promise.resolve(pintarRefi()).then(() => window.scrollTo(0, y));
  };
  if (fromPop) fin(); else histBack().then(fin);
}
// Datos del análisis guardado (o los que se proponen la primera vez)
function rfaDatos(r){
  const a = r.g.analisis || {};
  const primero = r.nv?.fecha || r.prest.map(p => p.f).filter(Boolean).sort()[0] || null;
  return { pagos:pgOrdenar(a.pagos || []), frec:a.frec || pgFrec(r.tipo), prom:a.prom ?? null,
    // Fecha de ingreso: la que puso el analista a mano se respeta; si no, se busca en el historial (rfaFechaIngreso)
    fecha_ingreso:a.fi_manual ? a.fecha_ingreso : (a.fecha_ingreso || primero), fi_manual:!!a.fi_manual, ultimo_aumento:a.ultimo_aumento ?? null,
    limite_actual:a.limite_actual ?? (r.limG ?? r.capital), tasa_actual:a.tasa_actual ?? null, tasa_nueva:a.tasa_nueva ?? null, cuota:a.cuota || null, res:a.res || null,
    ignorar_tard:!!a.ignorar_tard, ignorar_tard_por:a.ignorar_tard_por ?? null, ignorar_tard_en:a.ignorar_tard_en ?? null };
}
// Fecha de ingreso del cliente desde el historial (el corte solo trae los préstamos vigentes, no el primero).
// Prioridad: la que puso el analista en una solicitud anterior → primer préstamo en el sistema actual (Históricos)
// → primera vez en las cargas de Cobro. Jarsoft solo se muestra como referencia.
async function rfaFechaIngreso(r){
  RF.fi = RF.fi || {};
  if (!RF.fi[r.k]) RF.fi[r.k] = await rpc('refi_fecha_ingreso', { p_nombre:r.nombre }).catch(() => ({}));
  const d = RF.fi[r.k] || {}, fd = f => f ? f.split('-').reverse().join('/') : '';
  const fecha = d.solicitud || d.actual || d.cobro || null;
  const fuente = d.solicitud ? `la que se puso en la solicitud ${d.solicitud_cod || 'anterior'}` : d.actual ? 'primer préstamo en el sistema actual' : d.cobro ? 'primera vez en las cargas de Cobro' : '';
  const otras = [d.actual && d.actual !== fecha ? `sistema actual desde ${fd(d.actual)}` : '', d.jarsoft ? `Jarsoft desde ${fd(d.jarsoft)}` : ''].filter(Boolean).join(' · ');
  return { fecha, fuente, otras };
}
// Mismo cálculo del análisis de refinanciamiento de las solicitudes (calcRefi). Sin ingreso promedio no se calcula
// aumento: la base es el límite actual y sobre ella se aplican las penalizaciones por pagos tardíos.
function rfaCalc(r, a){
  const sinProm = !(+a.prom > 0);
  const s = { tipo:'refinanciamiento', fecha_ingreso:a.fecha_ingreso || null, ultimo_aumento:sinProm ? hoyHN() : (a.ultimo_aumento || null),
    limite_actual:+a.limite_actual || 0, tasa_actual:a.tasa_actual ?? null, tasa_solo_interes:a.tasa_nueva ?? null, saldo_capital:r.balance, saldo_intereses:0, pagos_historial:a.pagos, tipo_pago:a.frec,
    plan_pago:'insoluto', rubro_especial:false };
  const x = calcRefi(s, { promedio:sinProm ? 0 : +a.prom });
  const bloqTard = x.pa.tard >= rfaNoAplicaDesde();
  return { ...x, sinProm, bloqTard, noAplica:bloqTard && !a.ignorar_tard };
}
// Lo que se llena solo en "Calificación y gestión" a partir del análisis (null = no se sugiere nada)
//  · Nuevo límite: el monto aprobado.
//  · ¿Aplica?: No con el bloqueo de pagos tardíos, monto bloqueado o dictamen rechazado; Sí con aprobado automático
//    (o tipo B). Si requiere aprobación especial o está en pausa, lo decide el analista.
//  · Nivel del límite: nuevo límite sobre el ingreso promedio (70% o más → 80%, 95% o más o el techo → Máximo; si no, 50%).
//    Sin ingreso promedio no se sugiere, salvo que llegue al techo.
function rfaSugerido(r, A, X){
  const out = { lim:null, ap:null, nv:null };
  if (!A.pagos.length || !X.pa.completo) return out;
  const monto = X.limCalc;
  if (!X.noAplica && monto > 0) out.lim = monto;
  if (X.noAplica || !(monto > 0) || X.dictamen === 'RECHAZADO') out.ap = 'no';
  else if (!r.pausa && X.dictamen.startsWith('APROBADO')) out.ap = 'si';
  if (!X.noAplica && monto > 0){
    const rr = X.prom > 0 ? monto / X.prom : null;
    if (monto >= (X.techo || Infinity) || (rr != null && rr >= 0.95)) out.nv = 100;
    else if (rr != null) out.nv = rr >= reglasCredito().aumR2 ? 80 : 50;
  }
  return out;
}

function rfaResHTML(r, a, x){
  const ed = rfEdita(), P = S.params, tol = reglasCredito().tard, min = P.disponible_minimo ?? 2000;
  const monto = x.limCalc, disp = monto - r.balance;
  if (!a.pagos.length) return `<div class="alert info small" style="margin-top:10px">Pegue el reporte de pagos del cliente para calcular el monto aprobado.</div>`;
  return `
    ${x.noAplica ? `<div class="rfd-auto">${x.pa.tard} pagos tardíos (más de ${tol} días) en los últimos ${x.pa.rev.length} pagos: <b>No aplica</b> para refinanciamiento (automático desde ${rfaNoAplicaDesde()} tardíos).
      ${ed ? '<div style="margin-top:6px"><button type="button" class="btn sm ghost" id="rfaTardSi">Permitir de todas formas</button></div>' : ''}</div>` : ''}
    ${x.bloqTard && !x.noAplica ? `<div class="alert info small" style="margin-top:10px">Tiene ${x.pa.tard} pagos tardíos, pero el analista quitó el bloqueo${a.ignorar_tard_por ? ' (' + esc(nombre(a.ignorar_tard_por)) + (a.ignorar_tard_en ? ', ' + rfFdT(a.ignorar_tard_en) : '') + ')' : ''}: se evalúa como los demás.
      ${ed ? ' <button type="button" class="btn sm ghost" id="rfaTardNo" style="margin-left:6px">Volver a bloquear</button>' : ''}</div>` : ''}
    ${x.pa.sinCuota ? `<div class="alert warn small" style="margin-top:10px">Falta la fecha de cuota en ${x.pa.sinCuota} de los pagos revisados: el resultado es provisional y no se puede marcar «Aplica» hasta completarlas.</div>` : ''}
    <div class="rfd-res">
      <div class="bx"><div class="l">Pagos revisados</div><div class="v">${x.pa.rev.length} de ${x.pa.n}</div><div class="small muted">${a.frec === 'Mensual' ? 'Mensual' : 'Quincenal'}</div></div>
      <div class="bx${x.pa.tard >= rfaNoAplicaDesde() ? ' bad' : ''}"><div class="l">Tardíos &gt;${tol} días / 7 o más</div><div class="v">${x.pa.tard} / ${x.pa.tard7}</div><div class="small muted">Mayor atraso: ${x.pa.maxDif} días</div></div>
      <div class="bx"><div class="l">${x.sinProm ? 'Base: límite actual' : 'Límite sugerido'}</div><div class="v">${L(x.sinProm ? x.limAct : x.sugerido)}</div><div class="small muted">${x.sinProm ? 'Sin ingreso promedio no se calcula aumento' : esc(x.peldano)}</div></div>
      <div class="bx"><div class="l">% aprobado</div><div class="v">${Math.round(x.pctAprob * 100)}%</div><div class="small muted">${esc(x.penTxt)}</div></div>
      <div class="bx big"><div class="l">Monto aprobado</div><div class="v">${monto > 0 ? L(monto) : 'Bloqueado'}</div>
        ${ed && monto > 0 ? '<button type="button" class="btn sm ghost" id="rfaUsar" style="margin-top:4px">Usar como límite</button>' : ''}</div>
      <div class="bx"><div class="l">Balance actual</div><div class="v">${L(r.balance)}</div><div class="small muted">Del corte ${rfFd(RF.corte?.fecha_corte)}</div></div>
      <div class="bx" style="${a.tasa_nueva != null ? 'border:1.5px solid var(--brand)' : ''}"><div class="l">Tasa nueva (insoluto, mensual)</div><div class="v">${pctT(x.tasaNueva)}</div>
        <div class="small muted">${a.tasa_nueva != null ? `Fijada por el analista (automática ${pctT(x.pref ? 0.16 : 0.20)})` : x.pref ? 'Preferencial' : 'Normal'}${a.tasa_actual != null ? ` · actual ${pctT(a.tasa_actual)}${x.yaPref ? ' (ya es preferencial)' : ''}` : ''}</div></div>
      <div class="bx${disp < min ? ' bad' : ''}"><div class="l">Disponible</div><div class="v">${L(Math.max(0, disp))}</div><div class="small muted">${disp < min ? `Menor al mínimo de ${rfL0(min)}` : 'Monto aprobado − balance'}</div></div>
    </div>
    ${x.noAplica ? '' : `<div style="margin-top:10px">${dictamenRefiHTML(x)}</div>`}
    ${x.prefMotivo ? `<div class="small" style="margin-top:8px;font-weight:600;color:${x.prefCalc ? 'var(--green)' : 'var(--red)'}">${esc(x.prefMotivo)}</div>` : ''}
    ${ed ? (() => { const auto = x.pref ? 0.16 : 0.20, lista = TASAS_SI, man = a.tasa_nueva != null, igual = (p, q) => Math.abs(+p - +q) < 1e-9, otra = man && !lista.some(t => igual(t, a.tasa_nueva));
      return `<div class="grid2" style="margin-top:10px"><div><label class="f">Nueva tasa (mensual)</label><select id="rfaTn">
        <option value="" ${man ? '' : 'selected'}>Automática · ${pctT(auto)}</option>${lista.map(t => `<option value="${t}" ${man && igual(t, a.tasa_nueva) ? 'selected' : ''}>${pctT(t)}</option>`).join('')}
        <option value="otra" ${otra ? 'selected' : ''}>Personalizada…</option></select>
        <div id="rfaTnO" class="${otra ? '' : 'hidden'}" style="margin-top:6px;display:flex;gap:6px;align-items:center"><input id="rfaTnV" inputmode="decimal" placeholder="Ej. 18" value="${otra ? +(a.tasa_nueva * 100).toFixed(4) : ''}" style="max-width:110px"> <b>%</b> <button type="button" class="btn sm pri" id="rfaTnOk">Guardar</button></div></div></div>`; })() : ''}
    ${!x.noAplica && monto > 0 ? `<label class="f" style="margin-top:14px">Cuotas del monto aprobado (${L(monto)}) · Insoluto, de 3 a 12 meses</label>
      <div class="small muted" style="margin-bottom:6px">Toque la cuota que se le ofrece o que eligió el cliente.</div>
      <div id="rfaCuotas">${insTablaHTML(monto, x.tasaNueva, { ambas:true, tocar:true, sel:a.cuota })}</div>
      <div class="small" id="rfaCuotaTxt" style="margin-top:6px">${rfaCuotaTxt(monto, a.cuota, x.tasaNueva)}</div>` : ''}`;
}

// Texto de la cuota elegida en la tabla de 3 a 12 meses
function rfaCuotaTxt(monto, c, tasa){
  if (!c?.plazo || !c?.frec) return '<span class="muted">Sin cuota elegida.</span>';
  const q = insoluto(monto, tasa, c.plazo, c.frec);
  return `<b>Elegida: ${c.plazo} meses, pago ${c.frec === 'Mensual' ? 'mensual' : 'quincenal'} de ${insL(q.cuota)}</b> (${q.n} pagos, Insoluto ${pctT(tasa)} mensual, intereses totales ${insL(q.intereses)})`;
}
function rfPintarDetalle(){
  const k = RF.det, r = rfCalcular().rows.find(x => x.k === k);
  if (!r || !$('#main')) return false;
  const g = r.g, ed = rfEdita(), gs = rfGestiona();
  let A = rfaDatos(r), X = rfaCalc(r, A);
  const loans = r.prest.map(p => `<tr><td>${rfFd(p.f)}</td><td>${esc(p.t)}</td><td class="num">${rfL0(p.cap)}</td><td class="num">${L(p.bal)}</td></tr>`).join('');
  const cuotas = r.pd.list.length ? r.pd.list.slice().sort((a, b) => String(a.f).localeCompare(String(b.f))).map(q => `<tr><td>${rfFd(q.f)}</td><td class="num">${L(q.bal)}</td><td class="num">${L(q.pend)}</td><td class="num">${q.atr} d</td></tr>`).join('') : '<tr><td colspan="4" class="muted">Sin cuotas pendientes en el reporte.</td></tr>';
  const dis = ed ? '' : 'disabled';
  const chips = [];
  chips.push(r.atraso ? `<span class="chip c-red">En atraso ${L(r.pd.monto)} · ${r.pd.max} d</span>` : '<span class="chip c-green">Al día</span>');
  if (r.bloq) chips.push('<span class="chip c-red">Bloqueado</span>');
  if (g.aplica === 'si') chips.push('<span class="chip c-teal">Aplica</span>'); else if (g.aplica === 'no') chips.push('<span class="chip c-gray">No aplica</span>');
  if (g.colocado) chips.push(`<span class="chip c-green">Colocado ${rfL0(g.monto_colocado)}</span>`);
  else if (g.contactado) chips.push(`<span class="chip c-violet">Contactado ${g.fecha_contacto ? rfFd(g.fecha_contacto) : ''}</span>`);

  $('#main').innerHTML = `<div id="rfdView">
    <div class="rfd-top">
      <button class="btn sm ghost" id="rfdBack">← Refinanciar</button>
      <div class="rfd-nm">${conCopiar(r.nombre)}<div class="small muted" style="font:500 13px Inter,sans-serif">${esc(r.tipo)} · ${esc(r.dia || '')}${g.actualizado_en ? ` · actualizado ${hace(g.actualizado_en)}${g.actualizado_por ? ' por ' + esc(nombre(g.actualizado_por)) : ''}` : ''}</div></div>
      <div style="display:flex;flex-wrap:wrap;gap:4px">${chips.join('')}</div>
    </div>
    ${r.pres && !g.bloqueado ? `<div class="alert err small"><b>Bloqueado por cartera de cobro presencial</b>: ${r.pres.en ? `está en la cartera ${esc(r.pres.cart)}. Se desbloquea ${S.params?.refi_dias_presencial ?? 60} días después de regresar a Telefónica.` : `estuvo en cobro presencial hasta el ${rfFd(r.pres.ultima)}. Se desbloquea solo el ${rfFd(r.pres.hasta)} (${r.pres.dias} días después de regresar a Telefónica).`}</div>` : ''}
    ${g.bloqueado ? `<div class="alert err small"><b>Cliente bloqueado</b>${g.bloqueado_en ? ` el ${rfFd(g.bloqueado_en)}` : ''}${g.bloqueado_por ? ' por ' + esc(nombre(g.bloqueado_por)) : ''}: no se le ofrece refinanciamiento aunque tenga disponible.${g.motivo_bloqueo ? `<br>Motivo: ${esc(g.motivo_bloqueo)}` : ''}</div>` : ''}
    ${r.atraso ? `<div class="alert err small">En atraso: ${L(r.pd.monto)} pendiente en ${r.pd.n} cuota(s), hasta ${r.pd.max} días (cada una de más de ${L(S.params.refi_tolerancia ?? 150)}). No se cuenta en la oportunidad.</div>` : ''}
    ${r.pd.menor > 0.004 ? `<div class="alert info small">${r.atraso ? 'Además tiene' : 'Tiene'} ${L(r.pd.menor)} pendiente en ${r.pd.nm} cuota(s) vencida(s) de ${L(S.params.refi_tolerancia ?? 150)} o menos: esas no cuentan como atraso.</div>` : ''}
    ${r.pausa ? `<div class="alert info small">Se marcó <b>Aplica</b> el ${rfFdT(r.pausa.ini)}. Para no saturar al cliente de mensajes no se puede volver a marcar <b>Aplica</b> hasta el <b>${rfFdT(r.pausa.hasta)}</b> (${r.pausa.dias} días).</div>` : ''}
    <div class="rfd-cols">
      <div>
        <div class="card" id="rfaCard">
          <h4 class="rfd-sec">Análisis de pagos y monto aprobado</h4>
          <div class="grid2">
            <div><label class="f">Frecuencia de las cuotas</label><select id="rfaFrec" ${dis}><option value="Quincenal">Quincenal (revisa 8 pagos)</option><option value="Mensual" ${A.frec === 'Mensual' ? 'selected' : ''}>Mensual (revisa 4 pagos)</option></select></div>
            <div><label class="f">Ingreso promedio mensual (opcional)</label><input id="rfaProm" inputmode="decimal" placeholder="Vacío = se queda con el límite actual" value="${A.prom ?? ''}" ${dis}></div>
            <div><label class="f">Límite actual (L)</label><input id="rfaLim" inputmode="decimal" value="${A.limite_actual ?? ''}" ${dis}></div>
            <div><label class="f">Fecha de ingreso del cliente</label><input id="rfaIng" type="date" max="${hoyHN()}" value="${A.fecha_ingreso || ''}" ${dis}><div class="small muted" id="rfaIngNota" style="margin-top:3px">${A.fi_manual ? 'Puesta por el analista' : 'Buscando en el historial…'}</div></div>
            <div><label class="f">Último aumento de límite</label><input id="rfaAum" type="date" max="${hoyHN()}" value="${A.ultimo_aumento || ''}" ${dis}></div>
            <div><label class="f">Tasa actual % (mensual)</label><input id="rfaTa" inputmode="decimal" placeholder="Ej. 20" value="${A.tasa_actual != null ? +(A.tasa_actual * 100).toFixed(4) : ''}" ${dis}></div>
            <div><label class="f">Balance del corte</label><input value="${L(r.balance)}" disabled></div>
          </div>
          <label class="f" style="margin-top:14px">Comportamiento de pago</label>
          <div id="rfaPagos"></div>
          <div id="rfaRes"></div>
        </div>
      </div>
      <div>
        <div class="card">
          <h4 class="rfd-sec">Calificación y gestión</h4>
          <dl class="kv">
            <dt>Último préstamo</dt><dd>${rfL0(r.capital)} · ${rfFd(r.fecha)}</dd>
            <dt>Antigüedad</dt><dd>${r.an ? `${r.an.txt} (${r.an.dias} días)${r.aumento ? ' · <span style="color:var(--teal)">puede subir límite</span>' : g.nivel === 100 ? ' · en su límite máximo' : r.an.cumple ? '' : ` · aún no pasa de ${rfDiasAum()} días`}` : '—'}</dd>
            ${r.nv ? `<dt>Cliente nuevo</dt><dd><a href="#" id="rfVerNuevo">${esc(r.nv.codigo || 'Solicitud')}</a> · desembolsado ${rfFd(r.nv.fecha)}${r.nv.monto ? ` por ${rfL0(r.nv.monto)}` : ''} · ${r.nv.refis ? `${r.nv.refis} refinanciamiento(s) después` : 'aún no ha refinanciado'}</dd>` : ''}
            <dt>Balance total</dt><dd>${L(r.balance)}${r.nPrest > 1 ? ` (${r.nPrest} préstamos)` : ''}</dd>
            <dt>Base del disponible</dt><dd>${r.limG == null ? `Sugerido ${rfL0(r.sugerido)} (último préstamo)` : `Límite ${rfL0(r.limG)}`}</dd>
            <dt>Disponible</dt><dd><b>${rfL0(r.bruto)}</b>${r.disp === 0 && r.bruto > 0 ? ` <span class="small muted">· menor al mínimo de ${rfL0(S.params.disponible_minimo ?? 2000)}</span>` : ''}</dd>
          </dl>
          <div class="grid2" style="margin-top:8px">
            <div><label class="f">Límite (L)</label><input id="rfLim" type="number" inputmode="decimal" min="0" step="500" value="${g.limite ?? ''}" placeholder="Sugerido ${Math.round(r.sugerido)}" ${dis}></div>
            <div><label class="f">¿Aplica a refinanciamiento?</label><div class="seg" id="rfAp"></div><div class="small" id="rfApNota" style="margin-top:4px"></div></div>
            <div><label class="f">Nivel actual del límite</label><div class="seg" id="rfNv">${[['50','50%'],['80','80%'],['100','Máximo'],['','—']].map(([v, t]) => `<button type="button" data-v="${v}" class="${String(g.nivel ?? '') === v ? 'on' : ''}" ${dis}>${t}</button>`).join('')}</div></div>
            <div><label class="f">Fecha de contacto</label><input id="rfFc" type="date" max="${hoyHN()}" value="${g.fecha_contacto || ''}" ${gs ? '' : 'disabled'}></div>
            <div><label class="f">Monto colocado (L)</label><input id="rfMc" type="number" inputmode="decimal" min="0" step="100" value="${g.monto_colocado ?? ''}" placeholder="${r.disp > 0 ? Math.round(r.disp) : ''}" ${gs ? '' : 'disabled'}></div>
            <div><label class="f">Fecha de colocación</label><input id="rfFcol" type="date" max="${hoyHN()}" value="${g.fecha_colocado || ''}" ${gs ? '' : 'disabled'}></div>
          </div>
          ${ed ? '<div class="small" id="rfAutoNota" style="margin-top:4px;color:var(--teal)"></div>' : ''}
          <div class="small muted" style="margin-top:4px">${ed ? 'Nivel <b>Máximo</b>: el cliente ya está en su límite máximo y deja de aparecer para aumento de límite.' : 'El límite, su nivel, el análisis y si aplica los define el analista.'}</div>
          <label class="f">Comentarios</label><textarea id="rfCm" rows="3" placeholder="Ej.: pagos tardíos, verificar dirección, pasar a nivelado…" ${gs ? '' : 'disabled'}>${esc(g.comentario || '')}</textarea>
          ${r.sol ? `<div class="alert info small">Ya tiene la solicitud <b>${esc(r.sol.codigo || '')}</b> (${esc(TIPO[r.sol.tipo] || r.sol.tipo)} · ${esc(EST[r.sol.estado]?.t || r.sol.estado)}). <a href="#" id="rfVerSol">Abrir</a></div>` : ''}
          <div class="btns">
            ${es('asesor') && !r.sol && !r.bloq ? '<button class="btn ghost" id="rfSol">＋ Crear solicitud</button>' : ''}
            ${ed && (g.contactado || g.colocado || g.aplica) ? '<button class="btn ghost" id="rfReset">Reiniciar gestión</button>' : ''}
            ${ed ? `<button class="btn ghost" id="rfBloq"${g.bloqueado ? '' : ' style="color:var(--red)"'}>${g.bloqueado ? 'Desbloquear' : 'Bloquear cliente'}</button>` : ''}
            ${gs ? '<button class="btn pri" id="rfOk">Guardar</button>' : ''}</div>
        </div>
        <div class="card">
          <details><summary class="small" style="cursor:pointer;font-weight:600">Préstamos y cuotas del corte</summary>
            <table class="t small" style="margin-top:6px"><thead><tr><th>Fecha</th><th>Tipo</th><th class="num">Capital</th><th class="num">Balance</th></tr></thead><tbody>${loans}</tbody></table>
            <table class="t small" style="margin-top:8px"><thead><tr><th>Cuota</th><th class="num">Balance</th><th class="num">Cuenta</th><th class="num">Atraso</th></tr></thead><tbody>${cuotas}</tbody></table></details>
        </div>
        <div class="card">
          <details open><summary class="small" style="cursor:pointer;font-weight:600">Historial de calificaciones</summary><div id="rfHistL" class="small muted" style="margin-top:6px">Cargando…</div></details>
        </div>
      </div>
    </div></div>`;

  const w = $('#rfdView'), q = sel => w.querySelector(sel);
  let ap = g.aplica || '', nv = g.nivel == null ? '' : String(g.nivel);
  // ¿Aplica? "Sí" solo con el análisis completo, sin 2+ tardíos y fuera de la pausa de 15 días
  const pintarAp = () => {
    const motivoNo = !ed ? '' : r.pausa ? `En pausa hasta ${rfFdT(r.pausa.hasta)}` : X.noAplica ? `${X.pa.tard} pagos tardíos: no aplica` : !X.pa.completo ? (A.pagos.length ? 'Complete las fechas de cuota de los pagos revisados' : 'Primero haga el análisis de pagos') : '';
    q('#rfAp').innerHTML = [['si','Sí'],['no','No'],['','Sin definir']].map(([v, t]) =>
      `<button type="button" data-v="${v}" class="${ap === v ? 'on' : ''}" ${ed && !(v === 'si' && motivoNo) ? '' : 'disabled'}${v === 'si' && motivoNo ? ` title="${esc(motivoNo)}"` : ''}>${t}</button>`).join('');
    q('#rfApNota').innerHTML = motivoNo ? `<span style="color:${X.noAplica ? 'var(--red)' : 'var(--muted)'}">${esc(motivoNo)}</span>` : '';
    q('#rfAp').querySelectorAll('button').forEach(b => b.onclick = () => { ap = b.dataset.v; RF.apTocado = true; pintarAp(); });
  };
  // Llena solo el nuevo límite, si aplica y el nivel con el análisis (rfaSugerido). Lo que el analista tocó en esta
  // pantalla no se cambia. Al abrir solo se llenan los que no tienen nada guardado; al cambiar el análisis se recalculan
  // (si aplica solo pasa a "Sí" desde "Sin definir"; a "No" sí se cambia).
  const aplicarSug = forzar => {
    if (!ed) return;
    const s = rfaSugerido(r, A, X), gg = RF.gest[k] || g;
    if (s.lim != null && !RF.limTocado && (forzar || gg.limite == null)) q('#rfLim').value = s.lim;
    if (s.ap != null && !RF.apTocado && (s.ap === 'no' ? (forzar || !gg.aplica) : !ap)) ap = s.ap;
    if (s.nv != null && !RF.nvTocado && (forzar || gg.nivel == null)){ nv = String(s.nv); w.querySelectorAll('#rfNv button').forEach(x => x.classList.toggle('on', x.dataset.v === nv)); }
    const cambia = (s.lim != null && String(gg.limite ?? '') !== q('#rfLim').value) || (ap || null) !== (gg.aplica || null) || (nv ? +nv : null) !== (gg.nivel ?? null);
    const nt = q('#rfAutoNota'); if (nt) nt.innerHTML = cambia ? 'Llenado según el análisis de pagos: revise y toque <b>Guardar</b>.' : '';
  };
  const pintarA = forzar => {
    q('#rfaPagos').innerHTML = pgTablaHTML(X.pa, { edit:ed });
    q('#rfaRes').innerHTML = rfaResHTML(r, A, X);
    pgEnlazar(q('#rfaPagos'), { pagos:() => A.pagos, frec:() => A.frec, guardar:(lista, msg) => guardarA({ pagos:lista }, msg) });
    q('#rfaCuotas')?.querySelectorAll('[data-pl]').forEach(td => td.onclick = () => {
      const c = { plazo:+td.dataset.pl, frec:td.dataset.fr };
      // El analista la guarda con el análisis; el asesor solo la ve para ofrecerla
      if (ed) guardarA({ cuota:c }, `Cuota de ${c.plazo} meses elegida`);
      else { A = { ...A, cuota:c }; pintarA(); }
    });
    const tn = q('#rfaTn');
    if (tn) tn.onchange = () => {
      if (tn.value === 'otra'){ q('#rfaTnO').classList.remove('hidden'); q('#rfaTnV').focus(); return; }
      guardarA({ tasa_nueva:tn.value === '' ? null : +tn.value }, tn.value === '' ? 'Tasa automática' : `Tasa nueva ${pctT(+tn.value)} guardada`);
    };
    const tok = q('#rfaTnOk');
    if (tok) tok.onclick = () => { const n = num(q('#rfaTnV').value); if (n == null || !(n > 0) || n > 50) return toast('Escriba la tasa (entre 0.01 y 50 %)', true); guardarA({ tasa_nueva:+(n / 100).toFixed(6) }, `Tasa nueva ${pctT(n / 100)} guardada`); };
    const u = q('#rfaUsar'); if (u) u.onclick = () => { q('#rfLim').value = X.limCalc; RF.limTocado = true; toast('Monto aprobado puesto como límite: guarde para confirmarlo'); };
    // El analista puede quitar (o volver a poner) el bloqueo automático por pagos tardíos
    const ts = q('#rfaTardSi'); if (ts) ts.onclick = () => {
      if (!confirm(`El cliente tiene ${X.pa.tard} pagos tardíos. ¿Permitir que se evalúe para refinanciamiento de todas formas? Queda registrado a su nombre.`)) return;
      guardarA({ ignorar_tard:true, ignorar_tard_por:S.me?.id ?? null, ignorar_tard_en:new Date().toISOString() }, 'Bloqueo por pagos tardíos quitado');
    };
    const tn2 = q('#rfaTardNo'); if (tn2) tn2.onclick = () => guardarA({ ignorar_tard:false, ignorar_tard_por:null, ignorar_tard_en:null }, 'Bloqueo por pagos tardíos activo de nuevo');
    aplicarSug(!!forzar);
    pintarAp();
  };
  // Guarda el análisis; con 2+ tardíos deja al cliente en "No aplica" en ese momento
  const guardarA = (patch, msg) => run(null, async () => {
    const nuevo = { ...A, ...patch }; nuevo.pagos = pgOrdenar(nuevo.pagos);
    const x = rfaCalc(r, nuevo);
    nuevo.res = { monto:x.limCalc, tardios:x.pa.tard, tardios7:x.pa.tard7, revisados:x.pa.rev.length, completo:x.pa.completo, en:new Date().toISOString(), por:S.me?.id ?? null };
    const p = { analisis:nuevo }, auto = x.noAplica && (RF.gest[k]?.aplica || '') !== 'no';
    // Al quitar el bloqueo, el "No aplica" que puso la regla se borra para que se vuelva a calificar
    const libera = patch.ignorar_tard === true && (RF.gest[k]?.aplica || '') === 'no';
    if (auto) p.aplica = 'no';
    if (libera) p.aplica = null;
    await rfGuardar(k, p);
    A = nuevo; X = x;
    if (auto) ap = 'no';
    if (libera){ ap = ''; RF.apTocado = false; }
    pintarA(true);
    toast(auto ? `${x.pa.tard} pagos tardíos: el cliente quedó en «No aplica»` : msg || 'Análisis guardado');
  });
  pintarA();
  rfaFechaIngreso(r).then(fi => {
    if (RF.det !== k || !q('#rfaIngNota')) return;
    const nota = q('#rfaIngNota');
    if (A.fi_manual){ nota.textContent = 'Puesta por el analista' + (fi.fecha && fi.fecha !== A.fecha_ingreso ? ` · historial: ${fi.fecha.split('-').reverse().join('/')} (${fi.fuente})` : ''); return; }
    if (fi.fecha){
      nota.textContent = `Tomada del historial: ${fi.fuente}${fi.otras ? ' · ' + fi.otras : ''}`;
      if (fi.fecha !== A.fecha_ingreso){ A = { ...A, fecha_ingreso:fi.fecha }; X = rfaCalc(r, A); q('#rfaIng').value = fi.fecha; pintarA(); }
    } else nota.textContent = 'No se encontró en el historial: se usa el préstamo más antiguo del corte. Corríjala si sabe la fecha.';
  });

  const num0 = v => { const n = num(String(v || '').trim()); return n == null ? null : n; };
  if (ed){
    q('#rfaFrec').onchange = e => guardarA({ frec:e.target.value }, 'Frecuencia guardada');
    q('#rfaProm').onchange = e => guardarA({ prom:num0(e.target.value) }, 'Ingreso promedio guardado');
    q('#rfaLim').onchange = e => guardarA({ limite_actual:num0(e.target.value) }, 'Límite actual guardado');
    pgFechaInput(q('#rfaIng'), v => { q('#rfaIngNota').textContent = 'Puesta por el analista'; guardarA({ fecha_ingreso:v, fi_manual:!!v }, 'Fecha de ingreso guardada'); });
    pgFechaInput(q('#rfaAum'), v => guardarA({ ultimo_aumento:v }, 'Último aumento guardado'));
    q('#rfaTa').onchange = e => { const n = num0(e.target.value); if (n != null && (n <= 0 || n > 50)) return toast('Tasa actual no válida (0.01 a 50 %)', true); const v = n == null ? null : +(n / 100).toFixed(6); if (v === (A.tasa_actual ?? null)) return; guardarA({ tasa_actual:n == null ? null : +(n / 100).toFixed(6) }, 'Tasa actual guardada'); };
  }
  q('#rfLim').addEventListener('input', () => { RF.limTocado = true; });
  q('#rfdBack').onclick = () => rfCerrarDetalle();
  rfHistCliente(k).then(h => { const el = $('#rfHistL'); if (el) el.outerHTML = h; });
  w.querySelectorAll('#rfNv button').forEach(b => b.onclick = () => { nv = b.dataset.v; RF.nvTocado = true; w.querySelectorAll('#rfNv button').forEach(x => x.classList.toggle('on', x === b)); });
  q('#rfMc')?.addEventListener('input', () => { if (q('#rfMc').value && !q('#rfFcol').value) q('#rfFcol').value = hoyHN(); });
  if (q('#rfVerNuevo')) q('#rfVerNuevo').onclick = e => { e.preventDefault(); abrirDetalle(r.nv.id); };
  if (q('#rfVerSol')) q('#rfVerSol').onclick = e => { e.preventDefault(); abrirDetalle(r.sol.id); };
  if (q('#rfSol')) q('#rfSol').onclick = () => {
    $('#fab').onclick();
    document.querySelector('#nTipo [data-v="refinanciamiento"]')?.click();
    const n = document.querySelector('#nNombre'); if (n){ n.value = r.nombre; n.dispatchEvent(new Event('input')); document.querySelector('#nDni')?.focus(); }
  };
  if (q('#rfReset')) q('#rfReset').onclick = e => run(e.target, async () => {
    if (!confirm('¿Reiniciar la gestión de este cliente? Se borran el contacto, la colocación y la decisión de si aplica. El límite, el comentario y el análisis de pagos se conservan.')) return;
    const hist = (g.historial || []).slice(-9); if (g.colocado) hist.push({ monto:g.monto_colocado, fecha:g.fecha_colocado, cerrado:hoyHN() });
    await rfGuardar(k, { aplica:null, contactado:false, fecha_contacto:null, colocado:false, monto_colocado:null, fecha_colocado:null, historial:hist }, 'Gestión reiniciada');
    rfPintarDetalle();
  });
  if (q('#rfBloq')) q('#rfBloq').onclick = e => run(e.target, async () => {
    if (g.bloqueado){
      if (!confirm('¿Desbloquear este cliente? Volverá a aparecer en las pestañas según su gestión.')) return;
      await rfGuardar(k, { bloqueado:false, motivo_bloqueo:null, bloqueado_en:null, bloqueado_por:null }, 'Cliente desbloqueado');
    } else {
      const m = prompt('Motivo del bloqueo (ej.: línea de crédito cerrada). El cliente no volverá a aparecer como disponible aunque se carguen nuevos cortes.', 'Línea de crédito cerrada');
      if (m === null) return;
      await rfGuardar(k, { bloqueado:true, motivo_bloqueo:m.trim() || null, bloqueado_en:new Date().toISOString(), bloqueado_por:S.me?.id ?? null }, 'Cliente bloqueado');
    }
    rfPintarDetalle();
  });
  if (q('#rfOk')) q('#rfOk').onclick = e => run(e.target, async () => {
    const vLim = q('#rfLim').value.trim(), vMc = q('#rfMc').value.trim();
    const fc = q('#rfFc').value || null, mc = vMc === '' ? null : Math.max(0, num(vMc));
    if (ed && ap === 'si' && (X.noAplica || !X.pa.completo)) throw new Error(X.noAplica ? `Con ${X.pa.tard} pagos tardíos el cliente no aplica` : 'Complete el análisis de pagos antes de marcar «Aplica»');
    const patch = { comentario:q('#rfCm').value.trim() || null, fecha_contacto:fc || (mc ? (g.fecha_contacto || hoyHN()) : null),
      contactado:!!(fc || mc), monto_colocado:mc || null, colocado:!!mc, fecha_colocado:mc ? (q('#rfFcol').value || hoyHN()) : null };
    if (ed){ patch.limite = vLim === '' ? null : Math.max(0, num(vLim)); patch.aplica = ap || null; patch.nivel = nv ? +nv : null; }
    await rfGuardar(k, patch, 'Gestión guardada');
    rfCerrarDetalle();
  });
  return true;
}

// ================== Mi trabajo del asesor: clientes que el analista marcó «Aplica» ==================
// (11-dic-2026, pedido de Somar) Salen aparte de las solicitudes, en el área de trabajo del asesor. Desde ahí el asesor
// marca al cliente como contactado o crea la solicitud de refinanciamiento. Un cliente sale de la lista al marcarlo
// contactado, al colocarlo o cuando ya tiene una solicitud. La lista es la misma para todos los asesores.
function rfParaAsesor(){
  if (!RF.cargado || !RF.corte) return (RF.nAsesor = 0, []);
  // Sale de la lista si tiene una solicitud abierta o una creada después de marcarlo «Aplica».
  // Una solicitud ya cerrada de antes (por ejemplo el préstamo que tiene ahora) no lo esconde.
  const yaGestionado = r => !!r.sol && (!CERRADAS.includes(r.sol.estado) || (!!r.g.aplica_si_en && new Date(r.sol.creado_en) >= new Date(r.g.aplica_si_en)));
  const l = rfCalcular().rows.filter(r => r.etapa === 'aplica' && !yaGestionado(r))
    .sort((a, b) => String(a.g.aplica_si_en || '').localeCompare(String(b.g.aplica_si_en || '')) || b.disp - a.disp);
  RF.nAsesor = l.length;
  return l;
}
// Abre la nueva solicitud con el tipo refinanciamiento y el nombre del cliente ya puestos
function rfCrearSolicitud(nombreCli){
  nuevaSolicitudDlg();
  document.querySelector('#nTipo [data-v="refinanciamiento"]')?.click();
  const n = document.querySelector('#nNombre'); if (n){ n.value = nombreCli; n.dispatchEvent(new Event('input')); document.querySelector('#nDni')?.focus(); }
}
function rfTrabajoHTML(){
  const l = rfParaAsesor();
  if (!l.length) return '';
  return `<div class="mt-sec" style="margin-top:18px">Refinanciamientos que aplican <small>${l.length} cliente(s)</small></div>
    <div class="mt-kpi" style="margin-bottom:10px"><span>Suman disponibles para refinanciar</span><b>${rfL0(l.reduce((t, r) => t + (+r.disp || 0), 0))}</b></div>` + l.map(r => {
    const g = r.g, A = rfaDatos(r);
    let cuota = '';
    try {
      if (A.pagos.length && A.cuota?.plazo){ const X = rfaCalc(r, A), q = insoluto(X.limCalc, X.tasaNueva, A.cuota.plazo, A.cuota.frec);
        cuota = ` · cuota a ofrecer: ${A.cuota.plazo} meses, ${A.cuota.frec === 'Mensual' ? 'mensual' : 'quincenal'} de <b>${insL(q.cuota)}</b>`; }
    } catch(e){}
    const lim = g.limite ?? r.limG;
    return `<div class="mt-c vi" data-rfk="${esc(r.k)}"><div class="mt-tx"><div class="mt-nm">${esc(r.nombre)} <span class="chip c-teal">Aplica</span></div>
      <div class="mt-meta">${esc(r.tipo || '')} · balance ${L(r.balance)}${g.aplica_si_en ? ` · marcado ${hace(g.aplica_si_en)}` : ''}</div>
      <div class="mt-why">${lim != null ? `Límite <b>${rfL0(lim)}</b> · ` : ''}disponible <b>${rfL0(r.disp)}</b>${cuota}${g.comentario ? `<br><span class="muted">${esc(String(g.comentario).slice(0, 160))}</span>` : ''}</div></div>
      <div class="mt-acc"><button class="mt-b" data-rfa="sol" data-rfk="${esc(r.k)}">${ico('plus')}Crear solicitud</button>
        <button class="mt-b gh" data-rfa="con" data-rfk="${esc(r.k)}">${ico('check')}Marcar contactado</button></div></div>`;
  }).join('');
}
// Pinta la sección en #mtRefi y la recarga si la información tiene más de 2 minutos
function rfTrabajoMontar(){
  const pintarSec = () => {
    const el = document.getElementById('mtRefi'); if (S.tab !== 'trabajo' || !el) return;
    try { el.innerHTML = rfTrabajoHTML(); } catch(e){ el.innerHTML = ''; return; }
    el.querySelectorAll('.mt-c').forEach(c => c.onclick = e => {
      if (e.target.closest('button,a')) return;
      RF.volverSig = 'trabajo'; S.tab = 'refi'; pintarTabs(); rfAbrir(c.dataset.rfk);
    });
    el.querySelectorAll('[data-rfa]').forEach(b => b.onclick = e => {
      e.stopPropagation();
      const k = b.dataset.rfk, r = rfCalcular().rows.find(x => x.k === k); if (!r) return;
      if (b.dataset.rfa === 'sol') return rfCrearSolicitud(r.nombre);
      run(b, async () => { await rfGuardar(k, { contactado:true, fecha_contacto:hoyHN() }, `${r.nombre}: marcado como contactado`); pintarSec(); pintarTabs(); });
    });
  };
  pintarSec();
  if (!RF.cargado || Date.now() - (RF.cargadoAt || 0) > 120000) rfCargar(RF.cargado).then(() => { RF.cargadoAt = Date.now(); pintarSec(); pintarTabs(); }).catch(() => {});
}
// ---------- Solicitud de refinanciamiento o reingreso: se carga el análisis hecho en Refinanciar ----------
// Si el analista ya completó el análisis del cliente en Refinanciar (hace 60 días o menos y sin bloqueo), al abrir
// la solicitud vacía (sin historial de pagos ni ingresos) se llenan: fecha de ingreso, último aumento, límite actual,
// tasa actual, forma de pago, historial de pagos y el ingreso promedio (como un ingreso). Solo quien puede editar.
// RF se declara en index.html después de cargar este archivo: no tocarlo al cargar.
async function rfPrecargaDatos(nombre){
  const r = await sb.from('refi_clientes').select('analisis,bloqueado').eq('clave', rfKey(nombre)).maybeSingle();
  const a = r.data?.analisis;
  if (r.error || !a?.res?.completo || r.data.bloqueado) return null;
  if (!a.res.en || Date.now() - new Date(a.res.en).getTime() > 60 * 864e5) return null;
  return a;
}
async function rfPrecargaSolicitud(s){
  const a = await rfPrecargaDatos(s.nombre_cliente); if (!a) return null;
  const datos = {};
  for (const k of ['fecha_ingreso', 'ultimo_aumento', 'limite_actual', 'tasa_actual']) if (a[k] != null && a[k] !== '') datos[k] = a[k];
  if (Array.isArray(a.pagos) && a.pagos.length && !(s.pagos_historial || []).length) datos.pagos_historial = a.pagos;
  const frec = ['Mensual', 'Quincenal', 'Semanal'].includes(a.frec) ? a.frec : null;
  if (frec && frec !== s.tipo_pago){ await rpc('actualizar_datos_analisis', { p_id:s.id, p_tipo_pago:frec, p_rubro_especial:!!s.rubro_especial }); s.tipo_pago = frec; }
  if (Object.keys(datos).length){ await rpc('actualizar_datos_refi', { p_id:s.id, p_datos:datos }); Object.assign(s, datos); }
  let conIng = false;
  const ing = S.detData?.s?.id === s.id ? S.detData.ing : null;
  if (+a.prom > 0 && ing && !ing.length){
    const P = S.params, f = s.tipo_pago === 'Quincenal' ? P.factor_quincenal : s.tipo_pago === 'Semanal' ? P.factor_semanal : 1;
    await dbw({ t:'ins', tabla:'ingresos', row:{ solicitud_id:s.id, fecha:hoyHN(), monto:+(+a.prom / (f || 1)).toFixed(2), categoria:'salario' } });
    conIng = true;
  }
  const l = S.sols.find(x => x.id === s.id); if (l && l !== s) Object.assign(l, datos, { tipo_pago:s.tipo_pago });
  return { conIng };
}
function rfPrecargaAuto(s){
  RF.pre = RF.pre || {};
  if (!s || !['refinanciamiento', 'reingreso'].includes(s.tipo) || !(s.id > 0) || !navigator.onLine || RF.pre[s.id]) return;
  const edita = rol() === 'admin' || (s.estado === 'borrador' && es('asesor')) || (s.estado === 'en_analisis' && es('analista'));
  if (!edita || (s.pagos_historial || []).length || (S.detData?.ing || []).length) return;
  RF.pre[s.id] = 1;
  rfPrecargaSolicitud(s).then(r => {
    if (!r || S.det !== s.id) return;
    toast('Se cargó el análisis que el analista hizo en Refinanciar. Revíselo.');
    r.conIng ? recargarIngresos() : renderDetalleParcial();
  }).catch(e => { console.error(e); RF.pre[s.id] = 0; });
}
