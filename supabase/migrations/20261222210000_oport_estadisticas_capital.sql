-- Estadísticas de Oportunidad de colocación (pedido de Somar 22/12/2026): "Siempre solo contamos el nuevo capital colocado.
-- Siempre las estadísticas por mes contable". Se agrega el capital nuevo (capital_colocado) a cada grupo y por_mes pasa a
-- mes contable (del 9 al 8: la clave 'YYYY-MM' es el mes del día 9).
create or replace function oport_estadisticas(p_desde date, p_hasta date) returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if mi_rol() is null then raise exception 'Sin permiso'; end if;
  with sol as (
    select s.id, s.codigo, s.tipo, s.nombre_cliente, _rf_key(s.nombre_cliente) clave, s.asesor_id, s.creado_en, dia_colocacion(s) dia,
           coalesce(s.monto_aprobado, s.monto_solicitado, 0) monto, coalesce(capital_colocado(s), 0) capital,
           (select o.pestana from oport_gestiones o where o.clave = _rf_key(s.nombre_cliente) and o.en <= s.creado_en + interval '1 day'
              and o.en >= s.creado_en - interval '60 days' order by o.en desc limit 1) pestana,
           (select min(o.en) from oport_gestiones o where o.clave = _rf_key(s.nombre_cliente) and o.en <= s.creado_en + interval '1 day'
              and o.en >= s.creado_en - interval '60 days') gestion_en
      from solicitudes s
     where s.estado = 'desembolsada' and s.tipo in ('refinanciamiento', 'reingreso') and dia_colocacion(s) between p_desde and p_hasta),
  ges as (select * from oport_gestiones where (en at time zone 'America/Tegucigalpa')::date between p_desde and p_hasta)
  select jsonb_build_object(
    'desde', p_desde, 'hasta', p_hasta,
    'total', (select jsonb_build_object('n', count(*), 'monto', coalesce(sum(monto), 0), 'capital', coalesce(sum(capital), 0)) from sol),
    'gestion', (select jsonb_build_object('n', count(*), 'monto', coalesce(sum(monto), 0), 'capital', coalesce(sum(capital), 0)) from sol where pestana is not null),
    'por_tipo', (select coalesce(jsonb_object_agg(t, x), '{}') from (select tipo t, jsonb_build_object('n', count(*), 'gn', count(*) filter (where pestana is not null),
        'monto', coalesce(sum(monto), 0), 'gmonto', coalesce(sum(monto) filter (where pestana is not null), 0),
        'capital', coalesce(sum(capital), 0), 'gcapital', coalesce(sum(capital) filter (where pestana is not null), 0)) x from sol group by tipo) z),
    'acciones', (select coalesce(jsonb_object_agg(pestana || ':' || accion, n), '{}') from (select pestana, accion, count(distinct clave) n from ges group by 1, 2) z),
    'por_asesor', (select coalesce(jsonb_agg(x order by (x->>'gn')::int desc, (x->>'n')::int desc), '[]') from (
        select jsonb_build_object('a', asesor_id, 'n', count(*), 'gn', count(*) filter (where pestana is not null),
          'gmonto', coalesce(sum(monto) filter (where pestana is not null), 0),
          'capital', coalesce(sum(capital), 0), 'gcapital', coalesce(sum(capital) filter (where pestana is not null), 0)) x from sol group by asesor_id) z),
    'por_mes', (select coalesce(jsonb_agg(x order by x->>'mes'), '[]') from (
        select jsonb_build_object('mes', to_char(dia - 8, 'YYYY-MM'), 'n', count(*), 'gn', count(*) filter (where pestana is not null),
          'gmonto', coalesce(sum(monto) filter (where pestana is not null), 0),
          'capital', coalesce(sum(capital), 0), 'gcapital', coalesce(sum(capital) filter (where pestana is not null), 0)) x from sol group by to_char(dia - 8, 'YYYY-MM')) z),
    'lista', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'codigo', codigo, 'tipo', tipo, 'nombre', nombre_cliente, 'dia', dia, 'monto', monto,
        'capital', capital, 'asesor', asesor_id, 'pestana', pestana, 'gestion_en', gestion_en) order by dia desc, id desc), '[]') from sol where pestana is not null)
  ) into v;
  return v;
end $$;
grant execute on function oport_estadisticas(date, date) to authenticated;
