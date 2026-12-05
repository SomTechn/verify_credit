-- Lista de clientes compacta con filtros (ciudad, sector, colonia, monto) y orden por préstamo más reciente.
-- Ficha: referente enlazado si es cliente; detalle de cada pago (cuotas cubiertas, quién lo posteó y cuándo).

create or replace function _cl_mora_cuota(q prestamos_cuotas, p_frecuencia text, p_hoy date)
returns numeric language sql immutable set search_path = public as $$
  select greatest(
    case when coalesce(q.mora_cargo, 0) > 0 then q.mora_cargo
         when q.pagada_en is null and p_hoy - q.fecha > 3 then round(least(q.cuota * 0.15, case when p_frecuencia = 'mensual' then 400 else 200 end), 2)
         else 0 end - coalesce(q.pagado_mora, 0), 0)
$$;

create or replace function clientes_lista(p_q text default null, p_ciudad text default null, p_sector text default null,
  p_colonia text default null, p_monto_min numeric default null, p_monto_max numeric default null)
returns jsonb language sql stable security definer set search_path = public as $$
  with hoy as (select (now() at time zone 'America/Tegucigalpa')::date d),
  base as (
    select c.*, dm.ciudad, dm.sector, dm.colonia,
      (select p.monto from prestamos p where p.cliente_id = c.id order by p.fecha_desembolso desc nulls last, p.id desc limit 1) as monto_ult,
      (select max(p.fecha_desembolso) from prestamos p where p.cliente_id = c.id) as fecha_ult
    from clientes c
    left join lateral (select d.ciudad, d.sector, d.colonia from clientes_domicilios d
                       where d.cliente_id = c.id and d.vigente order by (d.tipo = 'casa') desc, d.id desc limit 1) dm on true
    where _nuc_puede_ver()
      and (nullif(trim(p_q), '') is null
           or c.nombre ilike '%' || trim(p_q) || '%'
           or _cl_norm(c.nombre) like '%' || _cl_norm(p_q) || '%'
           or replace(coalesce(c.dni, ''), '-', '') like '%' || replace(trim(p_q), '-', '') || '%'
           or replace(coalesce(c.telefono, ''), '-', '') like '%' || replace(trim(p_q), '-', '') || '%')
      and (nullif(p_ciudad, '') is null or dm.ciudad = p_ciudad)
      and (nullif(p_sector, '') is null or dm.sector = p_sector)
      and (nullif(p_colonia, '') is null or dm.colonia = p_colonia)
  ),
  fil as (
    select * from base
    where (p_monto_min is null or monto_ult >= p_monto_min)
      and (p_monto_max is null or monto_ult <= p_monto_max)
    order by fecha_ult desc nulls last, creado_en desc nulls last, id desc
    limit 80
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', f.id, 'nombre', f.nombre, 'limite_credito', f.limite_credito, 'activo', f.activo, 'foto_path', f.foto_path,
      'es_prueba', f.es_prueba, 'ciudad', f.ciudad, 'sector', f.sector, 'colonia', f.colonia,
      'monto_ult', f.monto_ult, 'fecha_ult', f.fecha_ult,
      'activos', s.activos, 'saldo_capital', s.capital, 'mora_interes', s.mora_int
    ) order by f.fecha_ult desc nulls last, f.creado_en desc nulls last, f.id desc), '[]')
  from fil f
  cross join lateral (
    select count(*) as activos,
      coalesce(sum(case when p.origen = 'importado_yit' then coalesce(p.saldo_capital, 0)
        else greatest((select coalesce(sum(q.capital - coalesce(q.pagado_capital, 0)), 0) from prestamos_cuotas q where q.prestamo_id = p.id), 0) end), 0) as capital,
      coalesce(sum(case when p.origen = 'importado_yit'
        then coalesce(p.saldo_mora, 0) + (select coalesce(sum(q.int_pendiente), 0) from prestamos_cuotas q where q.prestamo_id = p.id)
        else (select coalesce(sum(greatest(q.interes - coalesce(q.pagado_interes, 0), 0) + _cl_mora_cuota(q, p.frecuencia, (select d from hoy))), 0)
              from prestamos_cuotas q where q.prestamo_id = p.id and q.pagada_en is null and q.fecha <= (select d from hoy)) end), 0) as mora_int
    from prestamos p where p.cliente_id = f.id and p.estado = 'activo'
  ) s
$$;

create or replace function clientes_filtros()
returns jsonb language sql stable security definer set search_path = public as $$
  select case when not _nuc_puede_ver() then '[]'::jsonb else coalesce(jsonb_agg(distinct jsonb_build_object(
      'ciudad', nullif(trim(d.ciudad), ''), 'sector', nullif(trim(d.sector), ''), 'colonia', nullif(trim(d.colonia), ''))), '[]') end
  from clientes_domicilios d
  where d.vigente and (nullif(trim(d.ciudad), '') is not null or nullif(trim(d.sector), '') is not null or nullif(trim(d.colonia), '') is not null)
$$;

grant execute on function clientes_lista(text, text, text, text, numeric, numeric) to authenticated;
grant execute on function clientes_filtros() to authenticated;

-- Datos extra de la ficha (función nueva; no toca cliente_ficha): referente enlazado y detalle de cada pago.
create or replace function cliente_ficha_extra(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_rt text; v_rn text; v_ref bigint;
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
  select referente_telefono, referente_nombre into v_rt, v_rn from clientes where id = p_id;
  -- el referente es cliente si coincide el teléfono (8 dígitos) o el nombre completo
  if length(_cl_tel(v_rt)) = 8 then
    select id into v_ref from clientes where id <> p_id and (_cl_tel(telefono) = _cl_tel(v_rt) or _cl_tel(telefono2) = _cl_tel(v_rt)) order by es_prueba, id limit 1;
  end if;
  if v_ref is null and nullif(trim(v_rn), '') is not null then
    select id into v_ref from clientes where id <> p_id and _cl_norm(nombre) = _cl_norm(v_rn) order by es_prueba, id limit 1;
  end if;
  return jsonb_build_object(
    'referente_cliente_id', v_ref,
    'abonos', (select coalesce(jsonb_object_agg(a.id::text, jsonb_build_object(
        'creado_en', a.creado_en, 'conciliado_en', a.conciliado_en,
        'por', (select nombre from perfiles where id = a.creado_por),
        'editado_por', (select nombre from perfiles where id = a.editado_por),
        'anulado_por', (select nombre from perfiles where id = a.anulado_por),
        'conciliado_por', (select nombre from perfiles where id = a.conciliado_por),
        'detalle', (select coalesce(jsonb_agg(jsonb_build_object(
            'cuota', g.cuota_numero, 'fecha_cuota', (select q.fecha from prestamos_cuotas q where q.prestamo_id = a.prestamo_id and q.numero = g.cuota_numero),
            'capital', g.capital, 'interes', g.interes, 'mora', g.mora, 'total', g.total, 'dias_tarde', g.dias_tarde
          ) order by g.cuota_numero nulls last, g.id), '[]') from prestamos_pagos g where g.abono_id = a.id)
      )), '{}') from prestamos_abonos a join prestamos pr on pr.id = a.prestamo_id where pr.cliente_id = p_id)
  );
end $$;

grant execute on function cliente_ficha_extra(bigint) to authenticated;
