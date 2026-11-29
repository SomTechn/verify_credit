-- Panel de gestión: mora por tramos nuevos (1-7, 8-15, 16-30, 31-60, 61-90, 91-120, 121-150, 151+),
-- clientes al día y clientes sin pagos tardíos (se alimenta con cobro_pagos; mientras tanto cuenta también la mora actual de más de N días).
create or replace function public.panel_cobros()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare hoy date := _cobro_hoy(); v_ciclo date := _cobro_ciclo(_cobro_hoy()); cq bigint; cp bigint; cm bigint; ex jsonb;
  tard numeric := coalesce((select valor from parametros where clave = 'cobro_dias_tardio'), 3);
begin
  if not _panel_puede() then raise exception 'Sin permiso'; end if;
  select id into cq from cobro_cargas c where exists (select 1 from cobro_cuotas q where q.carga_id = c.id) order by fecha desc limit 1;
  select id into cp from cobro_cargas c where exists (select 1 from cobro_prestamos q where q.carga_id = c.id) order by fecha desc limit 1;
  select id into cm from cobro_cargas c where exists (select 1 from cobro_meta_cuotas q where q.carga_id = c.id and q.ciclo = v_ciclo) order by fecha desc limit 1;
  ex := cobro_extra();
  return (
    with cli as (
      select clave, min(nombre) nombre, min(fecha_cuota) filter (where cuenta) f0, sum(balance_total) filter (where cuenta) bt
      from cobro_cuotas where carga_id = cq group by clave
    ), mora as (
      select c.clave, c.bt, hoy - c.f0 dias, coalesce((select sum(p.balance_capital) from cobro_prestamos p where p.carga_id = cp and p.clave = c.clave), 0) cap
      from cli c where c.f0 is not null and c.bt > 0
    ), ms as (
      select distinct on (cartera_id) cartera_id, meta from cobro_meta_sistema where ciclo = v_ciclo order by cartera_id, fecha desc
    ), claves as (
      select distinct clave from cobro_prestamos where carga_id = cp
    ), tardios as (
      select clave from mora where dias > tard
      union
      select clave from cobro_pagos where dias > tard and clave in (select clave from claves)
    ), cl as (
      select (select count(*) from claves) total,
             (select count(*) from mora where dias >= 1) en_mora,
             (select count(*) from tardios) tardios
    )
    select jsonb_build_object(
      'hoy', hoy, 'ciclo', v_ciclo, 'ciclo_fin', (v_ciclo + interval '1 month')::date - 1,
      'fecha_cuotas', (select fecha from cobro_cargas where id = cq),
      'fecha_prestamos', (select fecha from cobro_cargas where id = cp),
      'cartera', (select jsonb_build_object('capital', round(coalesce(sum(balance_capital), 0), 2), 'prestamos', count(*)) from cobro_prestamos where carga_id = cp),
      'clientes', (select jsonb_build_object('total', total, 'en_mora', en_mora, 'al_dia', greatest(total - en_mora, 0),
                     'tardios', tardios, 'sin_tardios', greatest(total - tardios, 0), 'dias_tardio', tard) from cl),
      'meta_fecha', (select round(coalesce(sum(interes), 0), 2) from cobro_meta_cuotas where carga_id = cm),
      'meta_cierre', (select round(sum(meta), 2) from ms),
      'cobrado', coalesce(ex->'cobrado', '[]'),
      'tramos', (select coalesce(jsonb_agg(jsonb_build_object('t', t, 'n', n, 'saldo', round(s, 2), 'cap', round(c, 2)) order by o), '[]')
                 from (select case when dias <= 7 then 1 when dias <= 15 then 2 when dias <= 30 then 3 when dias <= 60 then 4
                                   when dias <= 90 then 5 when dias <= 120 then 6 when dias <= 150 then 7 else 8 end o,
                              case when dias <= 7 then '1-7' when dias <= 15 then '8-15' when dias <= 30 then '16-30' when dias <= 60 then '31-60'
                                   when dias <= 90 then '61-90' when dias <= 120 then '91-120' when dias <= 150 then '121-150' else '151+' end t,
                              count(*) n, sum(bt) s, sum(cap) c from mora where dias >= 1 group by 1, 2) z),
      'gestiones', jsonb_build_object(
        'hoy', (select count(*) from cobro_gestiones where (creado_en at time zone 'America/Tegucigalpa')::date = hoy),
        'sem', (select count(*) from cobro_gestiones where creado_en >= now() - interval '7 days'),
        'prom_pend_n', (select count(*) from cobro_promesas where estado = 'pendiente'),
        'prom_pend_m', (select coalesce(round(sum(monto), 2), 0) from cobro_promesas where estado = 'pendiente'),
        'cumplidas', (select count(*) from cobro_promesas where estado = 'cumplida' and cerrada_en >= now() - interval '7 days'),
        'incumplidas', (select count(*) from cobro_promesas where estado = 'incumplida' and cerrada_en >= now() - interval '7 days'),
        'meta_dia', coalesce((select valor from parametros where clave = 'cobro_meta_gestiones'), 40)),
      'carteras', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre) order by orden), '[]') from carteras where activa)
    )
  );
end $$;
grant execute on function public.panel_cobros() to authenticated;
