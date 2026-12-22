-- Reportes (22-dic-2026, pedido de Somar): listados de préstamos, clientes, referencias y cuotas con el préstamo al que pertenecen.
-- Solo administrador (igual que el módulo Clientes). Toma los préstamos de VerifyCredit, propios y copiados de YIT.
-- Código de cliente: el de YIT (4 dígitos) o, si no viene de YIT, CL- y su número en VerifyCredit.

create or replace function public._cl_codigo(p_id bigint, p_yit int) returns text
language sql immutable as $$ select coalesce(lpad(p_yit::text, 4, '0'), 'CL-' || lpad(p_id::text, 5, '0')) $$;

create or replace function public.reporte_listado(p_vista text, p_desde date default null, p_hasta date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare hoy date := (now() at time zone 'America/Tegucigalpa')::date;
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;

  if p_vista = 'prestamos' then
    return (select coalesce(jsonb_agg(jsonb_build_array(
        'PR-' || lpad(p.id::text, 5, '0'), p.yit_prestamo_id, _cl_codigo(c.id, c.yit_id), c.nombre, c.id, k.nombre, p.modalidad, p.frecuencia,
        p.monto, p.tasa, p.plazo, p.fecha_desembolso, p.estado, p.origen, round(s.capital, 2), s.vencidas, round(s.pend_vencido, 2), s.prox)
      order by p.fecha_desembolso desc nulls last, p.id desc), '[]')
    from prestamos p join clientes c on c.id = p.cliente_id left join carteras k on k.id = coalesce(p.cartera_id, c.cartera_id)
    cross join lateral (select
        case when p.origen = 'importado_yit' then coalesce(p.saldo_capital, 0)
             else greatest(coalesce(sum(q.capital - coalesce(q.pagado_capital, 0)), 0), 0) end capital,
        count(*) filter (where q.fecha <= hoy and case when p.origen = 'importado_yit' then coalesce(q.yit_balance, 0) > 0.005 else q.pagada_en is null end) vencidas,
        coalesce(sum(case when q.fecha > hoy then 0 when p.origen = 'importado_yit' then coalesce(q.yit_balance, 0)
          when q.pagada_en is null then greatest(q.capital - coalesce(q.pagado_capital, 0), 0) + greatest(q.interes - coalesce(q.pagado_interes, 0), 0) + _cl_mora_cuota(q, p.frecuencia, hoy) else 0 end), 0) pend_vencido,
        min(q.fecha) filter (where q.fecha > hoy and case when p.origen = 'importado_yit' then coalesce(q.yit_balance, 0) > 0.005 else q.pagada_en is null end) prox
      from prestamos_cuotas q where q.prestamo_id = p.id) s
    where not coalesce(c.es_prueba, false));

  elsif p_vista = 'clientes' then
    return (select coalesce(jsonb_agg(jsonb_build_array(
        _cl_codigo(c.id, c.yit_id), c.nombre, c.id, c.dni, c.telefono, k.nombre, c.estado_credito, c.tipo_cliente, c.limite_credito,
        s.n, s.activos, round(s.capital, 2), coalesce(least(c.yit_primer_prestamo, s.primero), c.yit_primer_prestamo, s.primero), d.ciudad, d.colonia, c.activo, c.creado_en::date)
      order by c.nombre), '[]')
    from clientes c left join carteras k on k.id = c.cartera_id
    left join lateral (select x.ciudad, x.colonia from clientes_domicilios x where x.cliente_id = c.id and x.vigente order by (x.tipo = 'casa') desc, x.id desc limit 1) d on true
    cross join lateral (select count(*) n, count(*) filter (where p.estado = 'activo') activos, min(p.fecha_desembolso) primero,
        coalesce(sum(case when p.estado <> 'activo' then 0 when p.origen = 'importado_yit' then coalesce(p.saldo_capital, 0)
          else greatest((select coalesce(sum(q.capital - coalesce(q.pagado_capital, 0)), 0) from prestamos_cuotas q where q.prestamo_id = p.id), 0) end), 0) capital
      from prestamos p where p.cliente_id = c.id) s
    where not coalesce(c.es_prueba, false));

  elsif p_vista = 'referencias' then
    return (select coalesce(jsonb_agg(jsonb_build_array(_cl_codigo(c.id, c.yit_id), c.nombre, c.id, r.nombre, r.parentesco, r.celular, r.creado_en::date, k.nombre)
      order by c.nombre, r.id), '[]')
    from clientes_referencias r join clientes c on c.id = r.cliente_id left join carteras k on k.id = c.cartera_id
    where not coalesce(c.es_prueba, false));

  elsif p_vista = 'cuotas' then
    if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Elija el rango de fechas'; end if;
    if p_hasta - p_desde > 370 then raise exception 'El rango puede ser de hasta un año'; end if;
    return (select coalesce(jsonb_agg(jsonb_build_array(
        q.fecha, 'PR-' || lpad(p.id::text, 5, '0'), p.yit_prestamo_id, _cl_codigo(c.id, c.yit_id), c.nombre, c.id, k.nombre, p.modalidad, p.frecuencia,
        q.numero, p.plazo, q.capital, q.interes, z.mora, z.pagado, z.pendiente, q.pagada_en, p.origen, p.estado)
      order by q.fecha, c.nombre, q.numero), '[]')
    from prestamos p join clientes c on c.id = p.cliente_id join prestamos_cuotas q on q.prestamo_id = p.id
    left join carteras k on k.id = coalesce(p.cartera_id, c.cartera_id)
    cross join lateral (select
        case when p.origen = 'importado_yit' then coalesce(q.mora, 0) else coalesce(nullif(q.mora_cargo, 0), _cl_mora_cuota(q, p.frecuencia, hoy) + coalesce(q.pagado_mora, 0)) end mora,
        case when p.origen = 'importado_yit' then round(greatest(q.capital + q.interes + coalesce(q.mora, 0) - coalesce(q.yit_balance, 0), 0), 2)
             else round(coalesce(q.pagado_capital, 0) + coalesce(q.pagado_interes, 0) + coalesce(q.pagado_mora, 0), 2) end pagado,
        case when p.origen = 'importado_yit' then round(coalesce(q.yit_balance, 0), 2)
             when p.estado = 'cancelado' and q.pagada_en is null then 0
             else round(greatest(q.capital - coalesce(q.pagado_capital, 0), 0) + greatest(q.interes - coalesce(q.pagado_interes, 0), 0) + _cl_mora_cuota(q, p.frecuencia, hoy), 2) end pendiente) z
    where not coalesce(c.es_prueba, false) and q.fecha between p_desde and p_hasta);
  end if;
  raise exception 'Reporte desconocido: %', p_vista;
end $$;
revoke all on function public.reporte_listado(text, date, date) from public, anon;
grant execute on function public.reporte_listado(text, date, date) to authenticated;
