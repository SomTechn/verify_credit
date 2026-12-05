-- Pagos de más:
--  * pagado en la fecha de la cuota o antes: lo que sobra de la cuota se abona a capital. En nivelado se mantiene la
--    misma cuota y el préstamo termina antes; en solo interés baja el interés de las cuotas siguientes;
--  * pagado después de la fecha: lo que sobra se aplica a la cuota siguiente.

-- Genera las cuotas desde el número p_desde con el saldo dado (mismo cálculo que prestamo_crear).
-- Con p_cuota_fija (nivelado tras un abono a capital): misma cuota hasta cubrir el saldo, con menos cuotas.
drop function if exists public._presta_generar(bigint, int, numeric, date);
create or replace function public._presta_generar(p_prestamo_id bigint, p_desde int, p_saldo numeric, p_fecha_base date, p_cuota_fija numeric default null) returns void
language plpgsql security definer set search_path = public as $$
declare pr prestamos; v_r numeric; n int; v_cuota numeric; v_saldo numeric := round(p_saldo, 2); v_fecha date := p_fecha_base;
  i int; v_int numeric; v_cap numeric;
begin
  select * into pr from prestamos where id = p_prestamo_id;
  delete from prestamos_cuotas where prestamo_id = pr.id and numero >= p_desde;
  v_r := pr.tasa / 100.0; n := pr.plazo - p_desde + 1;
  if n <= 0 or v_saldo <= 0.005 then return; end if;
  if pr.modalidad = 'nivelado' and p_cuota_fija is not null then
    i := p_desde;
    while v_saldo > 0.005 loop
      v_fecha := _presta_siguiente_fecha(v_fecha, pr.frecuencia);
      v_int := round(v_saldo * v_r, 2);
      v_cap := p_cuota_fija - v_int;
      if v_cap >= v_saldo or v_cap <= 0 or i >= pr.plazo then v_cap := v_saldo; end if;
      v_saldo := round(v_saldo - v_cap, 2);
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (pr.id, i, v_fecha, v_cap, v_int, v_cap + v_int);
      i := i + 1;
    end loop;
  elsif pr.modalidad = 'nivelado' then
    v_cuota := round(v_saldo * v_r / (1 - power(1 + v_r, -n)), 2);
    for i in p_desde..pr.plazo loop
      v_fecha := _presta_siguiente_fecha(v_fecha, pr.frecuencia);
      v_int := round(v_saldo * v_r, 2);
      v_cap := v_cuota - v_int;
      if i = pr.plazo then v_cap := v_saldo; v_cuota := v_cap + v_int; end if;
      v_saldo := round(v_saldo - v_cap, 2);
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (pr.id, i, v_fecha, v_cap, v_int, v_cuota);
    end loop;
  else
    v_int := round(v_saldo * v_r, 2);
    for i in p_desde..pr.plazo loop
      v_fecha := _presta_siguiente_fecha(v_fecha, pr.frecuencia);
      v_cap := case when i = pr.plazo then v_saldo else 0 end;
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (pr.id, i, v_fecha, v_cap, v_int, v_cap + v_int);
    end loop;
  end if;
end $$;

create or replace function public._presta_recalcular(p_prestamo_id bigint) returns void
language plpgsql security definer set search_path = public as $$
declare pr prestamos; a record; q record; v_rest numeric; v_saldo numeric; v_ab numeric;
  v_m numeric; v_i numeric; v_c numeric; a_m numeric; a_i numeric; a_c numeric;
begin
  select * into pr from prestamos where id = p_prestamo_id for update;
  if pr.id is null or pr.origen <> 'propio' then return; end if;
  -- se parte del plan original y se aplican todos los pagos válidos en orden de fecha
  perform _presta_generar(pr.id, 1, pr.monto, pr.fecha_desembolso);
  delete from prestamos_pagos where prestamo_id = pr.id;
  for a in select * from prestamos_abonos where prestamo_id = pr.id and not anulado order by fecha, id loop
    v_rest := round(a.monto, 2);
    update prestamos_cuotas set mora_cargo = _presta_mora(cuota, pr.frecuencia)
     where prestamo_id = pr.id and pagada_en is null and mora_cargo = 0 and fecha + 3 < a.fecha;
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
      -- cuota completa, pagada a tiempo o antes, y todavía sobra: abono a capital y se recalculan las cuotas siguientes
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
revoke execute on function public._presta_generar(bigint, int, numeric, date, numeric), public._presta_recalcular(bigint) from public, anon, authenticated;

-- ficha: abono a capital por pago y cuotas cubiertas sin contarlo
create or replace function public.cliente_ficha(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $function$
declare v_tel text; v_nombre text;
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
  select telefono, nombre into v_tel, v_nombre from clientes where id = p_id;
  if v_nombre is null then raise exception 'Cliente no encontrado'; end if;
  return jsonb_build_object(
    'cliente', (select to_jsonb(c) from clientes c where c.id = p_id),
    'gerencia', _nuc_es_gerencia(),
    'domicilios', (select coalesce(jsonb_agg(to_jsonb(d) || jsonb_build_object(
        'n_historial', (select count(*) from clientes_domicilios h where h.cliente_id = p_id and h.tipo = d.tipo and not h.vigente)
      ) order by d.tipo), '[]') from clientes_domicilios d where d.cliente_id = p_id and d.vigente),
    'archivos', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', a.id, 'tipo', a.tipo, 'path', a.path, 'nombre', a.nombre, 'mime', a.mime, 'monto', a.monto,
        'periodo', a.periodo, 'vence_en', a.vence_en, 'domicilio_id', a.domicilio_id, 'subido_en', a.subido_en
      ) order by a.subido_en), '[]') from clientes_archivos a where a.cliente_id = p_id and a.activo),
    'referencias', (select coalesce(jsonb_agg(to_jsonb(r) order by r.id), '[]') from clientes_referencias r where r.cliente_id = p_id),
    'limite_historial', (select coalesce(jsonb_agg(jsonb_build_object(
        'limite_anterior', h.limite_anterior, 'limite_nuevo', h.limite_nuevo, 'motivo', h.motivo,
        'por', (select nombre from perfiles where id = h.cambiado_por), 'en', h.creado_en
      ) order by h.creado_en desc), '[]') from clientes_limite_historial h where h.cliente_id = p_id),
    'prestamos', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', pr.id, 'modalidad', pr.modalidad, 'frecuencia', pr.frecuencia, 'monto', pr.monto, 'tasa', pr.tasa,
        'plazo', pr.plazo, 'fecha_desembolso', pr.fecha_desembolso, 'estado', pr.estado,
        'origen', pr.origen, 'notas', pr.notas,
        'saldo_capital', pr.saldo_capital, 'saldo_cuotas', pr.saldo_cuotas, 'saldo_mora', pr.saldo_mora,
        'saldo_total', pr.saldo_total, 'saldo_en', pr.saldo_en,
        'pagos_tardios', (select count(distinct g.abono_id) from prestamos_pagos g where g.prestamo_id = pr.id and g.dias_tarde > 3),
        'cuotas', (select coalesce(jsonb_agg(jsonb_build_object(
            'numero', q.numero, 'fecha', q.fecha, 'capital', q.capital, 'interes', q.interes, 'cuota', q.cuota,
            'cap_pendiente', q.cap_pendiente, 'int_pendiente', q.int_pendiente, 'mora', q.mora,
            'pagado_capital', q.pagado_capital, 'pagado_interes', q.pagado_interes, 'pagado_mora', q.pagado_mora,
            'mora_cargo', q.mora_cargo, 'pagada_en', q.pagada_en
          ) order by q.numero), '[]') from prestamos_cuotas q where q.prestamo_id = pr.id),
        'abonos', (select coalesce(jsonb_agg(jsonb_build_object(
            'id', a.id, 'fecha', a.fecha, 'monto', a.monto, 'banco', a.banco, 'descripcion', a.descripcion,
            'comprobante_path', a.comprobante_path, 'comprobante_mime', a.comprobante_mime, 'excedente', a.excedente,
            'conciliado', a.conciliado, 'anulado', a.anulado, 'motivo_anulacion', a.motivo_anulacion, 'anulado_en', a.anulado_en,
            'editado_en', a.editado_en,
            'capital', (select coalesce(sum(g.capital), 0) from prestamos_pagos g where g.abono_id = a.id),
            'interes', (select coalesce(sum(g.interes), 0) from prestamos_pagos g where g.abono_id = a.id),
            'mora', (select coalesce(sum(g.mora), 0) from prestamos_pagos g where g.abono_id = a.id),
            'abono_capital', (select coalesce(sum(g.capital), 0) from prestamos_pagos g where g.abono_id = a.id and g.cuota_numero is null),
            'dias_tarde', (select coalesce(max(g.dias_tarde), 0) from prestamos_pagos g where g.abono_id = a.id),
            'cuotas', (select coalesce(jsonb_agg(g.cuota_numero order by g.cuota_numero), '[]') from prestamos_pagos g where g.abono_id = a.id and g.cuota_numero is not null)
          ) order by a.fecha desc, a.id desc), '[]') from prestamos_abonos a where a.prestamo_id = pr.id)
      ) order by (pr.estado = 'activo') desc, pr.fecha_desembolso desc), '[]') from prestamos pr where pr.cliente_id = p_id),
    'solicitudes', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'estado', s.estado, 'nombre_cliente', s.nombre_cliente, 'creado_en', s.creado_en
      ) order by s.creado_en desc), '[]')
      from solicitudes s where nullif(trim(v_tel), '') is not null and s.telefono = v_tel)
  );
end $function$;

-- recalcular los préstamos propios con la regla nueva
do $$ declare r record; begin
  for r in select id from public.prestamos where origen = 'propio' loop perform public._presta_recalcular(r.id); end loop;
end $$;
