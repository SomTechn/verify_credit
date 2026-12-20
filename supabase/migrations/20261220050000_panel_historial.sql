-- Historial diario del Panel de gestión y de la meta de cobro (pedido de Somar, 19-dic-2026).
-- Cada noche a las 11:55 p. m. (hora de Honduras) se guarda una foto del día: crédito, cobros (con la meta al cierre de
-- cada cartera y lo cobrado de cada gestor), administración y el indicador global, con los mismos cálculos del panel.
-- Los días del 28-nov al 19-dic se reconstruyeron con lo que había guardado a esa fecha (origen = 'reconstruido').

create table if not exists public.panel_historial (
  fecha date primary key,
  ciclo date not null,
  credito jsonb,
  cobros jsonb,
  admin jsonb,
  global numeric,
  origen text not null default 'cierre',
  guardado_en timestamptz not null default now()
);
alter table public.panel_historial enable row level security;
revoke all on public.panel_historial from anon, authenticated;

-- Meta de colocación de un día (misma regla del panel: domingo y feriado 0, sábado y lunes a viernes según parámetros)
create or replace function private.ph_meta_dia(d date) returns numeric language sql stable security definer set search_path to 'public' as $$
  select case when extract(dow from d) = 0 or exists (select 1 from feriados f where f.fecha = d) then 0
              when extract(dow from d) = 6 then coalesce((select valor from parametros where clave = 'meta_diaria_sab'), 20000)
              else coalesce((select valor from parametros where clave = 'meta_diaria_lv'), 40000) end
$$;

-- ---------- Crédito a una fecha (cierre del día: cuenta el día completo) ----------
create or replace function private.ph_credito(p_fecha date) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare d0 date := _cobro_ciclo(p_fecha); dfin date := (_cobro_ciclo(p_fecha) + interval '1 month')::date - 1;
  e jsonb; t7 jsonb; tc jsonb; dia jsonb; colocado numeric; mf numeric; mc numeric; logro numeric; prom numeric; mprom numeric;
  s_rit numeric; s_tie numeric; score numeric; mtn numeric := coalesce((select valor from parametros where clave = 'meta_total_nuevo_min'), 150) * 60;
begin
  e := private.estadisticas_calc(d0, p_fecha);
  t7 := private.estadisticas_tiempos_calc(p_fecha - 6, p_fecha) -> 'ciclo';
  colocado := coalesce((e->>'monto_desembolsado')::numeric, 0);
  select coalesce(sum(private.ph_meta_dia(x::date)), 0) into mf from generate_series(d0, p_fecha, interval '1 day') x;
  select coalesce(sum(private.ph_meta_dia(x::date)), 0) into mc from generate_series(d0, dfin, interval '1 day') x;
  select x into dia from jsonb_array_elements(coalesce(e->'por_dia', '[]')) x where x->>'dia' = p_fecha::text limit 1;
  logro := case when mf > 0 then colocado / mf * 100 end;
  if coalesce((t7->>'n')::int, 0) > 0 then prom := (t7->>'prom_habil_seg')::numeric; mprom := coalesce((t7->>'meta_prom_seg')::numeric, mtn);
  else tc := private.estadisticas_tiempos_calc(d0, p_fecha) -> 'ciclo';
    if coalesce((tc->>'n')::int, 0) > 0 then prom := (tc->>'prom_habil_seg')::numeric; mprom := coalesce((tc->>'meta_prom_seg')::numeric, mtn); end if; end if;
  s_rit := case when logro is not null then greatest(0, least(100, logro)) end;
  s_tie := case when prom > 0 then greatest(0, least(100, mprom / prom * 100)) end;
  score := case when s_rit is not null and s_tie is not null then s_rit * 0.8 + s_tie * 0.2 else coalesce(s_rit, s_tie) end;
  return jsonb_build_object('ciclo', d0, 'ciclo_fin', dfin, 'colocado', round(colocado, 2), 'meta_fecha', mf, 'meta_ciclo', mc,
    'logro', round(logro, 2), 'desembolsos', coalesce((e->>'desembolsadas')::int, 0), 'creadas', coalesce((e->>'creadas')::int, 0),
    'aprobadas', coalesce((e->>'aprobadas')::int, 0), 'denegadas', coalesce((e->>'denegadas')::int, 0),
    'dia_colocado', coalesce((dia->>'capital')::numeric, 0), 'dia_meta', private.ph_meta_dia(p_fecha),
    'dia_desembolsos', coalesce((dia->>'desembolsadas')::int, 0), 'dia_creadas', coalesce((dia->>'creadas')::int, 0),
    'tiempo_prom_seg', prom, 'tiempo_meta_seg', mprom, 'tiempo_n', coalesce((t7->>'n')::int, 0), 'score', round(score, 2));
end $$;

-- ---------- Cobros a una fecha: la última carga, meta del sistema y cobrado registrados hasta ese día ----------
create or replace function private.ph_cobros(p_fecha date, p_extras boolean default false) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare d0 date := _cobro_ciclo(p_fecha); dfin date := (_cobro_ciclo(p_fecha) + interval '1 month')::date - 1; cm bigint; r jsonb; pc jsonb; ex jsonb;
begin
  select id into cm from cobro_cargas c where c.fecha <= p_fecha and exists (select 1 from cobro_meta_cuotas q where q.carga_id = c.id and q.ciclo = d0)
    order by c.fecha desc, c.id desc limit 1;
  with ms as (
    select distinct on (cartera_id) cartera_id, meta, fecha from cobro_meta_sistema where ciclo = d0 and fecha <= p_fecha order by cartera_id, fecha desc
  ), vmeta as (
    select v.cartera_id, sum(k.interes) filter (where k.fecha <= p_fecha) i, sum(k.interes) ic from cobro_vc_p v join prestamos_cuotas k on k.prestamo_id = v.prestamo_id
    where k.fecha between d0 and dfin group by v.cartera_id
  ), vcob as (
    select cartera_id, sum(interes + mora) im, sum(mora) mora, sum(capital) cap from cobro_vc_pagos where fecha_pago between d0 and p_fecha group by cartera_id
  ), gs as (
    select g.id, g.nombre, c.fecha,
      round(coalesce((select sum(interes) from cobro_meta_cuotas m where m.carga_id = cm and m.cartera_id = any(g.carteras)), 0)
        + coalesce((select sum(i) from vmeta where vmeta.cartera_id = any(g.carteras)), 0), 2) meta,
      round((select sum(meta) from ms where ms.cartera_id = any(g.carteras)) + coalesce((select sum(ic) from vmeta where vmeta.cartera_id = any(g.carteras)), 0), 2) meta_cierre,
      c.interes_mora + coalesce((select sum(im) from vcob where vcob.cartera_id = any(g.carteras)), 0) im,
      c.mora + coalesce((select sum(mora) from vcob where vcob.cartera_id = any(g.carteras)), 0) mora,
      c.capital + coalesce((select sum(cap) from vcob where vcob.cartera_id = any(g.carteras)), 0) cap
    from perfiles g
    left join lateral (select * from cobro_cobrado x where x.gestor_id = g.id and x.ciclo = d0 and x.fecha <= p_fecha order by x.fecha desc, x.id desc limit 1) c on true
    where g.activo and g.rol = 'gestor'
  ), tot as (
    select coalesce(nullif((select round(coalesce(sum(interes), 0), 2) from cobro_meta_cuotas where carga_id = cm), 0), (select sum(meta) from gs), 0) meta_fecha,
           (select round(sum(meta), 2) from ms) meta_cierre,
           (select round(sum(im - coalesce(mora, 0)), 2) from gs where im is not null) intereses,
           (select round(sum(mora), 2) from gs where im is not null) mora,
           (select round(sum(cap), 2) from gs where im is not null) capital,
           (select max(fecha) from gs) cobrado_fecha
  )
  select jsonb_build_object('ciclo', d0, 'ciclo_fin', dfin,
      'meta_fecha', t.meta_fecha, 'meta_cierre', t.meta_cierre, 'intereses', t.intereses, 'mora', t.mora, 'capital', t.capital, 'cobrado_fecha', t.cobrado_fecha,
      'carga_meta', (select fecha from cobro_cargas where id = cm),
      'logro', case when t.intereses is not null and t.meta_fecha > 0 then round(t.intereses / t.meta_fecha * 100, 2) end,
      'logro_cierre', case when t.intereses is not null and t.meta_fecha > 0 and t.meta_cierre > 0 then round(t.intereses / t.meta_cierre * 100, 2) end,
      'score', case when t.intereses is not null and t.meta_fecha > 0 then round(greatest(0, least(100, t.intereses / t.meta_fecha * 100)), 2) end,
      'carteras', (select coalesce(jsonb_agg(jsonb_build_object('id', ms.cartera_id, 'nombre', k.nombre, 'meta', ms.meta, 'fecha', ms.fecha) order by k.orden, k.nombre), '[]')
                   from ms left join carteras k on k.id = ms.cartera_id),
      'gestores', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'meta', meta, 'meta_cierre', meta_cierre,
                     'intereses', round(im - coalesce(mora, 0), 2), 'mora', round(mora, 2), 'capital', round(cap, 2), 'fecha', fecha) order by nombre), '[]')
                   from gs where meta > 0 or im is not null))
  into r from tot t;
  -- Indicadores de cartera y de gestión: solo existen "en vivo", se guardan en la foto de la noche
  if p_extras then
    pc := panel_cobros();
    r := r || jsonb_build_object('extras', jsonb_build_object(
      'cartera_capital', pc->'cartera'->'capital', 'prestamos', pc->'cartera'->'prestamos',
      'saldo_mora', (select round(coalesce(sum((x->>'saldo')::numeric), 0), 2) from jsonb_array_elements(pc->'tramos') x),
      'clientes_mora', (select coalesce(sum((x->>'n')::int), 0) from jsonb_array_elements(pc->'tramos') x),
      'capital_riesgo', (select round(coalesce(sum((x->>'cap')::numeric), 0), 2) from jsonb_array_elements(pc->'tramos') x where x->>'t' in ('31-60','61-90','91-120','121-150','151+')),
      'clientes_total', pc->'clientes'->'total', 'clientes_al_dia', pc->'clientes'->'al_dia',
      'gestiones_dia', pc->'gestiones'->'hoy', 'promesas_pend_n', pc->'gestiones'->'prom_pend_n', 'promesas_pend_m', pc->'gestiones'->'prom_pend_m'));
  end if;
  return r;
end $$;

-- ---------- Administración a una fecha (último balance del ciclo pegado hasta ese día) ----------
create or replace function private.ph_admin(p_fecha date) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare d0 date := _cobro_ciclo(p_fecha); dfin date := (_cobro_ciclo(p_fecha) + interval '1 month')::date - 1; b record; cp bigint;
  cap numeric; meta numeric := coalesce((select valor from parametros where clave = 'panel_meta_rentabilidad'), 10);
  tot int; trans int; frac numeric; util numeric; rent numeric; esp numeric;
begin
  select bb.id, bb.fecha,
         coalesce(sum(l.ingreso - l.egreso) filter (where l.tipo = 'ingreso'), 0) ingreso,
         coalesce(sum(l.egreso - l.ingreso) filter (where l.tipo = 'gasto'), 0) gasto,
         coalesce(sum(l.egreso - l.ingreso) filter (where l.tipo = 'socios'), 0) socios
    into b from fin_balances bb left join fin_lineas l on l.balance_id = bb.id
   where bb.ciclo = d0 and bb.fecha <= p_fecha group by bb.id order by bb.fecha desc, bb.id desc limit 1;
  if not found then return null; end if;
  select id into cp from cobro_cargas c where c.fecha <= p_fecha and exists (select 1 from cobro_prestamos q where q.carga_id = c.id) order by c.fecha desc, c.id desc limit 1;
  cap := (select round(coalesce(sum(balance_capital), 0), 2) from cobro_prestamos where carga_id = cp);
  tot := dfin - d0 + 1; trans := greatest(1, least(tot, b.fecha - d0 + 1)); frac := trans::numeric / tot;
  util := b.ingreso - b.gasto; rent := case when cap > 0 then util / cap * 100 end; esp := meta * frac;
  return jsonb_build_object('balance_fecha', b.fecha, 'ingreso', round(b.ingreso, 2), 'gasto', round(b.gasto, 2), 'socios', round(b.socios, 2),
    'utilidad', round(util, 2), 'capital', cap, 'meta_pct', meta, 'rentabilidad', round(rent, 4), 'esperada', round(esp, 4),
    'score', case when rent is not null and esp > 0 then round(greatest(0, least(100, rent / esp * 100)), 2) end);
end $$;

-- Foto completa de un día
create or replace function private.ph_calc(p_fecha date, p_extras boolean) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare cr jsonb := private.ph_credito(p_fecha); co jsonb := private.ph_cobros(p_fecha, p_extras); ad jsonb := private.ph_admin(p_fecha); g numeric;
begin
  select avg(s) into g from unnest(array[(cr->>'score')::numeric, (co->>'score')::numeric, (ad->>'score')::numeric]) s where s is not null;
  return jsonb_build_object('fecha', p_fecha, 'ciclo', _cobro_ciclo(p_fecha), 'credito', cr, 'cobros', co, 'admin', ad, 'global', round(g, 2));
end $$;

-- Guarda la foto (la llama el cron de la noche). Se calcula como un administrador activo para que valgan los permisos del panel.
create or replace function private.panel_historial_guardar(p_fecha date default null, p_origen text default 'cierre') returns void language plpgsql security definer set search_path to 'public' as $$
declare f date := coalesce(p_fecha, _cobro_hoy()); adm uuid; r jsonb;
begin
  if auth.uid() is null then
    select id into adm from perfiles where rol = 'admin' and activo order by id limit 1;
    if adm is null then raise exception 'No hay administrador activo'; end if;
    perform set_config('request.jwt.claims', json_build_object('sub', adm, 'role', 'authenticated')::text, true);
  end if;
  r := private.ph_calc(f, f = _cobro_hoy());
  insert into panel_historial (fecha, ciclo, credito, cobros, admin, global, origen, guardado_en)
  values (f, (r->>'ciclo')::date, r->'credito', r->'cobros', r->'admin', (r->>'global')::numeric, p_origen, now())
  on conflict (fecha) do update set ciclo = excluded.ciclo, credito = excluded.credito, cobros = excluded.cobros, admin = excluded.admin,
    global = excluded.global, origen = excluded.origen, guardado_en = now();
end $$;
revoke all on function private.panel_historial_guardar(date, text) from public, anon, authenticated;

-- ---------- Lectura ----------
-- Panel de gestión (administración y gerencia): días guardados + hoy en vivo
create or replace function public.panel_historial(p_desde date, p_hasta date) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare hoy date := _cobro_hoy(); r jsonb; v jsonb;
begin
  if not _panel_puede() then raise exception 'Sin permiso'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('fecha', fecha, 'ciclo', ciclo, 'credito', credito, 'cobros', cobros, 'admin', admin, 'global', global,
           'origen', origen, 'guardado_en', guardado_en) order by fecha desc), '[]')
    into r from panel_historial where fecha between p_desde and p_hasta and fecha < hoy;
  if hoy between p_desde and p_hasta then
    v := private.ph_calc(hoy, false);
    r := jsonb_build_array(v || jsonb_build_object('origen', 'en_vivo')) || r;
  end if;
  return r;
end $$;

-- Cobro (analista, gerencia y administración): historial de la meta, lo cobrado y el logro por día
create or replace function public.cobro_meta_historial(p_desde date, p_hasta date) returns jsonb language plpgsql security definer set search_path to 'public' as $$
declare hoy date := _cobro_hoy(); r jsonb;
begin
  if not (_cobro_sup() or _panel_puede()) then raise exception 'Sin permiso'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('fecha', fecha, 'origen', origen, 'cobros', cobros - 'extras') order by fecha desc), '[]')
    into r from panel_historial where fecha between p_desde and p_hasta and fecha < hoy;
  if hoy between p_desde and p_hasta then
    r := jsonb_build_array(jsonb_build_object('fecha', hoy, 'origen', 'en_vivo', 'cobros', private.ph_cobros(hoy, false))) || r;
  end if;
  return r;
end $$;
grant execute on function public.panel_historial(date, date) to authenticated;
grant execute on function public.cobro_meta_historial(date, date) to authenticated;

-- Cierre de cada día a las 11:55 p. m. de Honduras (05:55 UTC)
select cron.unschedule('panel_historial') where exists (select 1 from cron.job where jobname = 'panel_historial');
select cron.schedule('panel_historial', '55 5 * * *', $$select private.panel_historial_guardar()$$);
