-- Cancelación total del préstamo: saldo de capital + mora + intereses vencidos + interés de los días corridos del período en curso.
-- * prestamos_abonos.cancelacion: el pago se registró como cancelación total.
-- * _presta_liquidar(prestamo, fecha): lo que se cobra por cuota para cancelar a esa fecha (misma regla de mora que _presta_recalcular).
-- * prestamo_cancelacion(prestamo, fecha): resumen para el botón del diálogo de pago.
-- * _presta_recalcular: si el abono es de cancelación y alcanza, liquida todas las cuotas (las futuras sin interés, la del período con interés proporcional).
--   Si no alcanza (p. ej. se editó el monto), se aplica como pago normal.
-- * prestamo_pago_registrar: nuevo parámetro p_cancelacion (valida que el monto alcance).
-- * cliente_ficha_extra: abonos[].cancelacion.
alter table public.prestamos_abonos add column if not exists cancelacion boolean not null default false;

create or replace function public._presta_liquidar(p_prestamo_id bigint, p_fecha date)
returns table(numero int, fecha date, mora numeric, interes numeric, capital numeric, interes_total numeric, dias int, dias_periodo int)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_variable
declare pr prestamos; q record; v_prev date; v_next boolean := true; v_due numeric; v_mc numeric;
begin
  select * into pr from prestamos p where p.id = p_prestamo_id;
  if pr.id is null then return; end if;
  v_prev := pr.fecha_desembolso;
  for q in select * from prestamos_cuotas c where c.prestamo_id = pr.id order by c.numero loop
    if q.pagada_en is not null then v_prev := q.fecha; continue; end if;
    numero := q.numero; fecha := q.fecha; dias := null; dias_periodo := null;
    capital := round(greatest(q.capital - q.pagado_capital, 0), 2);
    if q.fecha <= p_fecha then
      v_mc := case when q.mora_cargo = 0 and q.fecha + 3 < p_fecha then _presta_mora(q.cuota, pr.frecuencia) else q.mora_cargo end;
      mora := round(greatest(v_mc - q.pagado_mora, 0), 2);
      interes := round(greatest(q.interes - q.pagado_interes, 0), 2);
      interes_total := q.interes;
    elsif v_next then
      v_next := false;
      dias_periodo := greatest(q.fecha - v_prev, 1);
      dias := least(greatest(p_fecha - v_prev, 0), dias_periodo);
      v_due := round(q.interes * dias / dias_periodo, 2);
      mora := 0; interes := round(greatest(v_due - q.pagado_interes, 0), 2); interes_total := greatest(v_due, q.pagado_interes);
    else
      mora := 0; interes := 0; interes_total := q.pagado_interes;
    end if;
    v_prev := q.fecha;
    return next;
  end loop;
end $$;
revoke all on function public._presta_liquidar(bigint, date) from public, anon, authenticated;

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
      'total', round(coalesce(sum(l.capital + l.interes + l.mora), 0), 2))
    into r from _presta_liquidar(pr.id, f) l;
  return r;
end $$;
grant execute on function public.prestamo_cancelacion(bigint, date) to authenticated;

create or replace function public._presta_recalcular(p_prestamo_id bigint)
returns void language plpgsql security definer set search_path = public as $$
declare pr prestamos; a record; q record; l record; v_rest numeric; v_saldo numeric; v_ab numeric; v_tot numeric;
  v_m numeric; v_i numeric; v_c numeric; a_m numeric; a_i numeric; a_c numeric;
begin
  select * into pr from prestamos where id = p_prestamo_id for update;
  if pr.id is null or pr.origen <> 'propio' then return; end if;
  perform _presta_generar(pr.id, 1, pr.monto, pr.fecha_desembolso);
  delete from prestamos_pagos where prestamo_id = pr.id;
  for a in select * from prestamos_abonos where prestamo_id = pr.id and not anulado order by fecha, id loop
    v_rest := round(a.monto, 2);
    update prestamos_cuotas set mora_cargo = _presta_mora(cuota, pr.frecuencia)
     where prestamo_id = pr.id and pagada_en is null and mora_cargo = 0 and fecha + 3 < a.fecha;
    -- cancelación total: liquida todo si el monto alcanza
    if a.cancelacion then
      select coalesce(sum(x.mora + x.interes + x.capital), 0) into v_tot from _presta_liquidar(pr.id, a.fecha) x;
      if v_tot > 0 and v_rest >= v_tot - 0.005 then
        for l in select * from _presta_liquidar(pr.id, a.fecha) loop
          update prestamos_cuotas set pagado_mora = pagado_mora + l.mora, pagado_interes = pagado_interes + l.interes,
            pagado_capital = pagado_capital + l.capital, interes = l.interes_total, cuota = capital + l.interes_total, pagada_en = a.fecha
           where prestamo_id = pr.id and numero = l.numero;
          if l.mora + l.interes + l.capital > 0 then
            insert into prestamos_pagos (prestamo_id, abono_id, cuota_numero, fecha, recibo, banco, capital, interes, mora, total, dias_tarde, creado_por)
            values (pr.id, a.id, l.numero, a.fecha, a.descripcion, a.banco, l.capital, l.interes, l.mora, l.capital + l.interes + l.mora, greatest(a.fecha - l.fecha, 0), a.creado_por);
          end if;
        end loop;
        v_rest := v_rest - v_tot;
        update prestamos_abonos set excedente = greatest(round(v_rest, 2), 0) where id = a.id;
        continue;
      end if;
    end if;
    for q in select * from prestamos_cuotas where prestamo_id = pr.id and pagada_en is null order by numero loop
      exit when v_rest <= 0;
      v_m := greatest(q.mora_cargo - q.pagado_mora, 0);
      v_i := greatest(q.interes - q.pagado_interes, 0);
      v_c := greatest(q.capital - q.pagado_capital, 0);
      a_m := least(v_rest, v_m); v_rest := v_rest - a_m;
      a_i := least(v_rest, v_i); v_rest := v_rest - a_i;
      a_c := least(v_rest, v_c); v_rest := v_rest - a_c;
      if a_m + a_i + a_c > 0 then
        update prestamos_cuotas set pagado_mora = pagado_mora + a_m, pagado_interes = pagado_interes + a_i, pagado_capital = pagado_capital + a_c,
          pagada_en = case when (v_m - a_m) + (v_i - a_i) + (v_c - a_c) <= 0.005 then a.fecha end
         where id = q.id;
        insert into prestamos_pagos (prestamo_id, abono_id, cuota_numero, fecha, recibo, banco, capital, interes, mora, total, dias_tarde, creado_por)
        values (pr.id, a.id, q.numero, a.fecha, a.descripcion, a.banco, a_c, a_i, a_m, a_m + a_i + a_c, greatest(a.fecha - q.fecha, 0), a.creado_por);
      end if;
      if v_rest > 0.005 and (v_m - a_m) + (v_i - a_i) + (v_c - a_c) <= 0.005 and a.fecha <= q.fecha then
        select coalesce(sum(capital - pagado_capital), 0) into v_saldo from prestamos_cuotas where prestamo_id = pr.id and numero > q.numero;
        v_ab := least(v_rest, round(v_saldo, 2));
        if v_ab > 0 then
          insert into prestamos_pagos (prestamo_id, abono_id, cuota_numero, fecha, recibo, banco, capital, interes, mora, total, dias_tarde, creado_por)
          values (pr.id, a.id, null, a.fecha, a.descripcion, a.banco, v_ab, 0, 0, v_ab, 0, a.creado_por);
          perform _presta_generar(pr.id, q.numero + 1, v_saldo - v_ab, q.fecha,
            case when pr.modalidad = 'nivelado' then (select cuota from prestamos_cuotas where prestamo_id = pr.id and numero = 1) end);
          v_rest := v_rest - v_ab;
        end if;
        exit;
      end if;
    end loop;
    update prestamos_abonos set excedente = greatest(round(v_rest, 2), 0) where id = a.id;
  end loop;
  update prestamos_abonos set excedente = 0 where prestamo_id = pr.id and anulado;
  update prestamos set
    saldo_capital = (select coalesce(sum(capital - pagado_capital), 0) from prestamos_cuotas where prestamo_id = pr.id),
    estado = case when estado not in ('activo', 'cancelado') then estado
                  when exists (select 1 from prestamos_cuotas where prestamo_id = pr.id and pagada_en is null) then 'activo'
                  else 'cancelado' end
  where id = pr.id;
end $$;

drop function if exists public.prestamo_pago_registrar(bigint, date, numeric, text, text, text, text);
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
grant execute on function public.prestamo_pago_registrar(bigint, date, numeric, text, text, text, text, boolean) to authenticated;

-- abonos[].cancelacion en la ficha
create or replace function cliente_ficha_extra(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_rt text; v_rn text; v_ref bigint; v_dni text; v_nom text; v_cid smallint; v_de text; v_act jsonb;
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
  select referente_telefono, referente_nombre, regexp_replace(coalesce(dni, ''), '\D', '', 'g'), nombre
    into v_rt, v_rn, v_dni, v_nom from clientes where id = p_id;
  if length(_cl_tel(v_rt)) = 8 then
    select id into v_ref from clientes where id <> p_id and (_cl_tel(telefono) = _cl_tel(v_rt) or _cl_tel(telefono2) = _cl_tel(v_rt)) order by es_prueba, id limit 1;
  end if;
  if v_ref is null and nullif(trim(v_rn), '') is not null then
    select id into v_ref from clientes where id <> p_id and _cl_norm(nombre) = _cl_norm(v_rn) order by es_prueba, id limit 1;
  end if;
  -- cartera
  v_cid := cartera_sugerida(v_nom);
  if v_cid is not null then v_de := 'Lista de préstamos'; end if;
  if v_cid is null then
    v_act := _cli_actual(nullif(v_dni, ''), v_nom);
    v_cid := _cartera_por_nombre(v_act->>'cartera');
    if v_cid is not null then v_de := 'YIT'; end if;
  end if;
  if v_cid is null and length(v_dni) = 13 then
    select cartera_id into v_cid from solicitudes where regexp_replace(coalesce(dni, ''), '\D', '', 'g') = v_dni and cartera_id is not null order by creado_en desc limit 1;
    if v_cid is not null then v_de := 'Última solicitud'; end if;
  end if;
  return jsonb_build_object(
    'referente_cliente_id', v_ref,
    'cartera', case when v_cid is not null then jsonb_build_object('id', v_cid, 'nombre', (select nombre from carteras where id = v_cid), 'de', v_de)
                    when v_act->>'cartera' is not null then jsonb_build_object('id', null, 'nombre', btrim(v_act->>'cartera'), 'de', 'YIT') end,
    'abonos', (select coalesce(jsonb_object_agg(a.id::text, jsonb_build_object(
        'creado_en', a.creado_en, 'conciliado_en', a.conciliado_en, 'cancelacion', a.cancelacion,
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
