// ================== Préstamos Insolutos (sistema francés) ==================
// Desde el 11-dic-2026 todo préstamo nuevo, refinanciamiento o reingreso es Insoluto: cuota fija por pago,
// interés sobre el saldo insoluto. La tasa mensual es la misma del solo interés (normal 20%, preferencial 16%)
// y se divide entre los pagos del mes: quincenal (también los que cobran semanal: cuotas 15 y 30) = tasa ÷ 2.
// Ejemplo del sistema: L 10,000, tasa 10% por quincena, 20 cuotas → L 1,174.60 (la última ajusta: L 1,174.43).
// Los préstamos de antes siguen con su modalidad hasta que el cliente refinancie.

const INS_DESDE = '2026-12-11';
const insFrec = tp => /mensual/i.test(String(tp || '')) ? 'Mensual' : 'Quincenal';
const insPorMes = tp => insFrec(tp) === 'Mensual' ? 1 : 2;
const insL = n => 'L ' + Number(n || 0).toLocaleString('es-HN', { minimumFractionDigits:2, maximumFractionDigits:2 });
const r2 = v => Math.round((+v + Number.EPSILON) * 100) / 100;
// Cuota fija y plan de pagos. meses = plazo en meses; tasa = tasa mensual (ej. 0.20)
function insoluto(monto, tasa, meses, tipoPago){
  const f = insPorMes(tipoPago), n = Math.round(meses * f), r = tasa / f;
  if (!(monto > 0) || !(n > 0)) return null;
  const cuota = r2(r > 0 ? monto * r / (1 - Math.pow(1 + r, -n)) : monto / n);
  const plan = []; let saldo = r2(monto);
  for (let i = 1; i <= n; i++){
    const int = r2(saldo * r);
    let cap = r2(cuota - int);
    if (i === n || cap > saldo) cap = saldo;          // la última cuota cierra el saldo
    saldo = r2(saldo - cap);
    plan.push({ n:i, capital:cap, interes:int, cuota:r2(cap + int), saldo });
  }
  const total = r2(plan.reduce((a, q) => a + q.cuota, 0));
  return { monto, tasa, r, f, n, meses, cuota, ultima:plan[n - 1].cuota, plan, total, intereses:r2(total - monto), mes:r2(cuota * f), frec:insFrec(tipoPago) };
}
// ¿La solicitud ya va como Insoluto? Todas, salvo las que ya se desembolsaron antes del cambio y las negociaciones
// (cambio de modalidad y reestructuración conservan su esquema).
function esInsoluto(s){
  if (!s) return true;
  if (['cambio_modalidad','reestructuracion'].includes(s.tipo)) return false;
  if (s.tipo === 'refinanciamiento' && s.plan_pago === 'solo_interes') return false;   // refinanciamiento a solo interés (14-dic-2026)
  if (s.plan_pago === 'insoluto') return true;
  const f = String(s.desembolsado_en || s.cerrado_en || '').slice(0, 10);
  return !(s.estado === 'desembolsada' && f && f < INS_DESDE);
}
// Tabla de cuotas de 3 a 12 meses (para un monto). op: { prom, tipoPago, elegido (meses), sel: { plazo, frec } para tocar, tocar:bool, ambas:bool }
function insTablaHTML(monto, tasa, op = {}){
  if (!(monto > 0)) return '';
  const plazos = (typeof PLAZOS_CUOTA !== 'undefined' ? PLAZOS_CUOTA : [3,4,5,6,7,8,9,10,11,12]);
  if (op.ambas){   // Refinanciar: quincenal y mensual lado a lado, se toca la cuota
    const celda = (n, fr) => { const c = insoluto(monto, tasa, n, fr), on = op.sel && op.sel.plazo === n && op.sel.frec === fr;
      return `<td class="num nv-cel${on ? ' on' : ''}"${op.tocar ? ` data-pl="${n}" data-fr="${fr}"` : ' style="cursor:default"'}><span class="nv-rd"></span><b>${insL(c.cuota)}</b><small>${c.n} pagos</small></td>`; };
    return `<div style="overflow-x:auto"><table class="t nv-proy"><thead><tr><th>Plazo</th><th class="num">Quincenal</th><th class="num">Mensual</th></tr></thead><tbody>
      ${plazos.map(n => `<tr><td>${n} meses</td>${celda(n, 'Quincenal')}${celda(n, 'Mensual')}</tr>`).join('')}</tbody></table></div>
      <div class="small muted" style="margin-top:4px">Insoluto (francés): tasa ${pctT(tasa)} mensual · ${pctT(tasa / 2)} por quincena. Cuota fija; la última puede variar unos centavos.</div>`;
  }
  const tp = insFrec(op.tipoPago), lbl = tp === 'Mensual' ? 'mensual' : 'quincenal';
  const filas = plazos.map(n => insoluto(monto, tasa, n, tp));
  return `<div style="overflow-x:auto"><table class="t"><thead><tr><th>Plazo</th><th class="num">Cuota ${lbl}</th><th class="num"># pagos</th>${tp !== 'Mensual' ? '<th class="num">Equivale al mes</th>' : ''}<th class="num">Intereses totales</th><th class="num">% ingreso</th><th>Viabilidad</th></tr></thead><tbody>
    ${filas.map(c => { const pct = op.prom ? c.mes / op.prom : null, on = op.elegido && +op.elegido === c.meses;
      return `<tr${on ? ' style="background:var(--blue-bg);font-weight:700"' : ''}><td>${c.meses} meses${on ? ' <span class="chip c-blue">Elegido</span>' : ''}</td><td class="num"><b>${insL(c.cuota)}</b></td><td class="num">${c.n}</td>${tp !== 'Mensual' ? `<td class="num">${insL(c.mes)}</td>` : ''}
        <td class="num">${insL(c.intereses)}</td><td class="num">${pct == null ? '—' : (pct * 100).toFixed(1) + '%'}</td><td>${pct == null ? '—' : pct <= 0.25 ? '<span class="dif-ok">Viable</span>' : '<span class="dif-b">Alto</span>'}</td></tr>`; }).join('')}
    </tbody></table></div>`;
}
// Plan de pagos completo (cuota por cuota)
function insPlanHTML(c){
  if (!c) return '';
  return `<div style="overflow-x:auto;max-height:420px"><table class="t"><thead><tr><th>#</th><th class="num">Capital</th><th class="num">Intereses</th><th class="num">Cuota</th><th class="num">Saldo</th></tr></thead><tbody>
    ${c.plan.map(q => `<tr><td>${q.n}</td><td class="num">${insL(q.capital)}</td><td class="num">${insL(q.interes)}</td><td class="num"><b>${insL(q.cuota)}</b></td><td class="num">${insL(q.saldo)}</td></tr>`).join('')}
    <tr style="font-weight:700"><td>Total</td><td class="num">${insL(c.monto)}</td><td class="num">${insL(c.intereses)}</td><td class="num">${insL(c.total)}</td><td></td></tr>
  </tbody></table></div>`;
}
