-- Lista de clientes (22-dic-2026, pedido de Somar): «Mora e int.» de los préstamos copiados de YIT solo cuenta el interés
-- de las cuotas ya vencidas (antes sumaba el interés de todas las cuotas futuras; p. ej. Ana Rosa Mejia Lemus salía con L 3,079.33
-- sin deber nada vencido). Solo cambia el cálculo para los clientes copiados en la tanda del 21-22 dic; los demás quedan igual.
create or replace function public.clientes_lista(p_q text, p_ciudades text[], p_sectores text[], p_colonias text[], p_montos jsonb)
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
      and (coalesce(cardinality(p_ciudades), 0) = 0 or dm.ciudad = any(p_ciudades))
      and (coalesce(cardinality(p_sectores), 0) = 0 or dm.sector = any(p_sectores))
      and (coalesce(cardinality(p_colonias), 0) = 0 or dm.colonia = any(p_colonias))
  ),
  fil as (
    select * from base
    where (p_montos is null or jsonb_typeof(p_montos) <> 'array' or jsonb_array_length(p_montos) = 0
           or exists (select 1 from jsonb_array_elements(p_montos) r
                      where (r->>0 is null or monto_ult >= (r->>0)::numeric) and (r->>1 is null or monto_ult <= (r->>1)::numeric)))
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
        then coalesce(p.saldo_mora, 0) + (select coalesce(sum(q.int_pendiente), 0) from prestamos_cuotas q where q.prestamo_id = p.id and q.fecha <= (select d from hoy))
        else (select coalesce(sum(greatest(q.interes - coalesce(q.pagado_interes, 0), 0) + _cl_mora_cuota(q, p.frecuencia, (select d from hoy))), 0)
              from prestamos_cuotas q where q.prestamo_id = p.id and q.pagada_en is null and q.fecha <= (select d from hoy)) end), 0) as mora_int
    from prestamos p where p.cliente_id = f.id and p.estado = 'activo'
  ) s
$$;

create or replace function public.clientes_lista(p_q text default null, p_ciudad text default null, p_sector text default null,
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
        then coalesce(p.saldo_mora, 0) + (select coalesce(sum(q.int_pendiente), 0) from prestamos_cuotas q where q.prestamo_id = p.id and q.fecha <= (select d from hoy))
        else (select coalesce(sum(greatest(q.interes - coalesce(q.pagado_interes, 0), 0) + _cl_mora_cuota(q, p.frecuencia, (select d from hoy))), 0)
              from prestamos_cuotas q where q.prestamo_id = p.id and q.pagada_en is null and q.fecha <= (select d from hoy)) end), 0) as mora_int
    from prestamos p where p.cliente_id = f.id and p.estado = 'activo'
  ) s
$$;
