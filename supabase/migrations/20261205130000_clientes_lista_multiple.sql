-- Lista de clientes: filtros de selección múltiple (varias ciudades, sectores, colonias y rangos de monto).
-- p_montos = [[min, max], ...] (null = sin límite). La versión anterior (un valor por filtro) se conserva para copias viejas de la app.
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
        then coalesce(p.saldo_mora, 0) + (select coalesce(sum(q.int_pendiente), 0) from prestamos_cuotas q where q.prestamo_id = p.id)
        else (select coalesce(sum(greatest(q.interes - coalesce(q.pagado_interes, 0), 0) + _cl_mora_cuota(q, p.frecuencia, (select d from hoy))), 0)
              from prestamos_cuotas q where q.prestamo_id = p.id and q.pagada_en is null and q.fecha <= (select d from hoy)) end), 0) as mora_int
    from prestamos p where p.cliente_id = f.id and p.estado = 'activo'
  ) s
$$;
grant execute on function public.clientes_lista(text, text[], text[], text[], jsonb) to authenticated;

-- Cancelación total: no se puede fechar antes del último pago registrado (el monto se calcula con todos los pagos ya aplicados).
create or replace function public._presta_ultimo_pago(p_prestamo_id bigint) returns date language sql stable security definer set search_path = public as $$
  select max(fecha) from prestamos_abonos where prestamo_id = p_prestamo_id and not anulado
$$;
revoke all on function public._presta_ultimo_pago(bigint) from public, anon, authenticated;

create or replace function public.prestamo_cancelacion(p_prestamo_id bigint, p_fecha date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare pr prestamos; f date := coalesce(p_fecha, (now() at time zone 'America/Tegucigalpa')::date); r jsonb;
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
  select * into pr from prestamos where id = p_prestamo_id;
  if pr.id is null then raise exception 'Préstamo no encontrado'; end if;
  if pr.origen <> 'propio' or pr.estado <> 'activo' then return null; end if;
  select jsonb_build_object('fecha', f,
      'capital', coalesce(sum(l.capital), 0),
      'interes_vencido', coalesce(sum(l.interes) filter (where l.dias_periodo is null), 0),
      'interes_periodo', coalesce(sum(l.interes) filter (where l.dias_periodo is not null), 0),
      'dias', max(l.dias), 'dias_periodo', max(l.dias_periodo),
      'cuota_periodo', min(l.numero) filter (where l.dias_periodo is not null),
      'mora', coalesce(sum(l.mora), 0),
      'total', round(coalesce(sum(l.capital + l.interes + l.mora), 0), 2),
      'ultimo_pago', _presta_ultimo_pago(pr.id))
    into r from _presta_liquidar(pr.id, f) l;
  return r;
end $$;

create or replace function public.prestamo_pago_registrar(p_prestamo_id bigint, p_fecha date, p_monto numeric, p_banco text, p_descripcion text,
  p_comprobante_path text, p_comprobante_mime text, p_cancelacion boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare pr prestamos; v_id bigint; v_ex numeric; v_tot numeric;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  select * into pr from prestamos where id = p_prestamo_id;
  if pr.id is null then raise exception 'Préstamo no encontrado'; end if;
  if pr.origen <> 'propio' then raise exception 'Los pagos de los préstamos importados de YIT se registran en YIT'; end if;
  if pr.estado <> 'activo' then raise exception 'El préstamo no está activo'; end if;
  if coalesce(p_monto, 0) <= 0 then raise exception 'Escriba el monto del pago'; end if;
  if p_fecha is null or p_fecha > current_date then raise exception 'La fecha del pago no puede ser futura'; end if;
  if p_fecha < pr.fecha_desembolso then raise exception 'La fecha del pago es anterior al desembolso'; end if;
  if nullif(trim(p_banco), '') is null then raise exception 'Elija el banco o caja'; end if;
  if nullif(trim(p_comprobante_path), '') is null then raise exception 'Suba el comprobante del pago'; end if;
  if split_part(p_comprobante_path, '/', 1) <> pr.cliente_id::text then raise exception 'Comprobante no válido'; end if;
  if coalesce(p_cancelacion, false) then
    if p_fecha < _presta_ultimo_pago(pr.id) then
      raise exception 'La cancelación no puede tener fecha anterior al último pago registrado (%)', to_char(_presta_ultimo_pago(pr.id), 'DD/MM/YYYY'); end if;
    select round(coalesce(sum(x.mora + x.interes + x.capital), 0), 2) into v_tot from _presta_liquidar(pr.id, p_fecha) x;
    if round(p_monto, 2) < v_tot - 0.005 then raise exception 'El monto no alcanza para cancelar el préstamo: a esa fecha son L %', to_char(v_tot, 'FM999,999,990.00'); end if;
  end if;
  insert into prestamos_abonos (prestamo_id, fecha, monto, banco, descripcion, comprobante_path, comprobante_mime, cancelacion)
  values (pr.id, p_fecha, round(p_monto, 2), trim(p_banco), nullif(trim(p_descripcion), ''), p_comprobante_path, p_comprobante_mime, coalesce(p_cancelacion, false))
  returning id into v_id;
  insert into prestamos_abonos_historial (abono_id, accion, despues) values (v_id, 'registro',
    jsonb_build_object('fecha', p_fecha, 'monto', round(p_monto, 2), 'banco', trim(p_banco), 'descripcion', nullif(trim(p_descripcion), ''), 'cancelacion', coalesce(p_cancelacion, false)));
  perform _presta_recalcular(pr.id);
  select excedente into v_ex from prestamos_abonos where id = v_id;
  return jsonb_build_object('id', v_id, 'excedente', v_ex, 'cancelado', (select estado = 'cancelado' from prestamos where id = pr.id));
end $$;
