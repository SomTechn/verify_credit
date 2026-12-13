-- Fase 1b: la ficha del cliente se llena sola con lo que ya tiene la solicitud.
--  1. Perfil de crédito (límite, ingreso promedio, tasa y fechas de pago) al crear el préstamo de la solicitud.
--  2. El contrato firmado que se subió a la solicitud aparece en los documentos del cliente.
--  3. Cada préstamo trae el comprobante (y banco) con que se desembolsó.
--  4. La ubicación (GPS) de casa y trabajo se toma de la solicitud o de la verificación de campo.
-- Los archivos de la solicitud viven en el bucket 'evidencias'; en clientes_archivos se guardan con el prefijo 'ev:'
-- para que la ficha sepa de qué bucket firmarlos. Nada de esto toca dinero ni cuotas.

-- ---------- GPS y contrato de una solicitud hacia el cliente (solo llena lo vacío)
create or replace function public._cl_desde_sol(p_cliente_id bigint, p_sid bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare s solicitudes; v_tipo text; v_item text; v_lat double precision; v_lng double precision; v_en timestamptz;
  n_gps int := 0; n_con int := 0; v_n int;
begin
  select * into s from solicitudes where id = p_sid;
  if s.id is null or p_cliente_id is null then return jsonb_build_object('ok', false); end if;

  foreach v_tipo in array array['casa', 'trabajo'] loop
    v_item := case v_tipo when 'casa' then 'domicilio' else 'trabajo' end;
    v_lat := case v_tipo when 'casa' then s.dom_lat else s.trab_lat end;
    v_lng := case v_tipo when 'casa' then s.dom_lng else s.trab_lng end;
    v_en := case when v_lat is not null then coalesce(s.verificado_en, s.creado_en) end;
    if v_lat is null then
      select coalesce(vi.lat, vi.llegada_lat), case when vi.lat is not null then vi.lng else vi.llegada_lng end,
             coalesce(vi.completado_en, vi.llegada_en, vi.actualizado_en, s.verificado_en)
        into v_lat, v_lng, v_en
        from verificacion_items vi
       where vi.solicitud_id = s.id and vi.item = v_item and coalesce(vi.lat, vi.llegada_lat) is not null
       order by (vi.lat is not null) desc, vi.id desc limit 1;
    end if;
    if v_lat is not null and v_lng is not null then
      update clientes_domicilios set lat = v_lat, lng = v_lng, ubicacion_en = coalesce(v_en, now())
       where cliente_id = p_cliente_id and tipo = v_tipo and vigente and lat is null;
      get diagnostics v_n = row_count; n_gps := n_gps + v_n;
    end if;
  end loop;

  if s.estado = 'desembolsada' and nullif(trim(s.contrato_firmado_path), '') is not null
     and not exists (select 1 from clientes_archivos where cliente_id = p_cliente_id and path = 'ev:' || s.contrato_firmado_path) then
    insert into clientes_archivos (cliente_id, tipo, path, nombre, mime, activo, subido_por, subido_en)
    values (p_cliente_id, 'contrato', 'ev:' || s.contrato_firmado_path,
      'Contrato firmado · ' || coalesce(s.codigo, 'solicitud ' || s.id),
      case when s.contrato_firmado_path ~* '\.pdf$' then 'application/pdf'
           when s.contrato_firmado_path ~* '\.png$' then 'image/png' else 'image/jpeg' end,
      true, s.contrato_firmado_por, coalesce(s.contrato_firmado_en, s.desembolsado_en, s.creado_en));
    n_con := 1;
  end if;
  return jsonb_build_object('ok', true, 'gps', n_gps, 'contrato', n_con);
end $$;

-- ---------- perfil de crédito según el préstamo que nació de la solicitud
-- El análisis de la solicitud más reciente es la evaluación vigente: límite e ingreso promedio salen de ahí.
create or replace function public._cl_perfil_de_prestamo(p_prestamo_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
declare pr prestamos; s solicitudes; ar jsonb; v_lim numeric; v_ing numeric; v_ant numeric; v_dias text;
begin
  select * into pr from prestamos where id = p_prestamo_id;
  if pr.id is null or pr.solicitud_id is null or pr.origen <> 'propio' then return jsonb_build_object('ok', false); end if;
  select * into s from solicitudes where id = pr.solicitud_id;
  ar := case when jsonb_typeof(s.analisis_resultado) = 'object' then s.analisis_resultado else '{}'::jsonb end;
  v_lim := case when jsonb_typeof(ar->'limite') = 'number' and (ar->>'limite')::numeric > 0 then (ar->>'limite')::numeric end;
  v_ing := case when jsonb_typeof(ar->'promedio') = 'number' and (ar->>'promedio')::numeric > 0 then (ar->>'promedio')::numeric end;
  select limite_credito into v_ant from clientes where id = pr.cliente_id;
  v_lim := coalesce(v_lim, greatest(coalesce(v_ant, 0), coalesce(s.monto_aprobado, pr.monto)));
  v_dias := nullif(array_to_string(pr.dias_pago, ' y '), '');

  update clientes set
    limite_credito = v_lim,
    ingreso_verificado = coalesce(v_ing, ingreso_verificado),
    tasa_aprobada = coalesce(pr.tasa, tasa_aprobada),
    fechas_pago = coalesce(v_dias, fechas_pago),
    actualizado_en = now()
  where id = pr.cliente_id;

  if v_lim is distinct from v_ant then
    insert into clientes_limite_historial (cliente_id, limite_anterior, limite_nuevo, motivo, cambiado_por)
    values (pr.cliente_id, v_ant, v_lim, 'Según el análisis de ' || coalesce(s.codigo, 'la solicitud ' || s.id), s.desembolsado_por);
  end if;
  perform _cl_desde_sol(pr.cliente_id, s.id);
  return jsonb_build_object('ok', true, 'cliente_id', pr.cliente_id, 'limite', v_lim, 'ingreso', v_ing, 'tasa', pr.tasa, 'fechas', v_dias);
end $$;

create or replace function public._cl_tras_prestamo_perfil() returns trigger language plpgsql security definer set search_path = public as $$
begin
  begin
    perform _cl_perfil_de_prestamo(new.id);
  exception when others then
    raise warning 'No se pudo llenar el perfil del cliente con el préstamo %: %', new.id, sqlerrm;
  end;
  return new;
end $$;
drop trigger if exists cl_perfil_de_prestamo on public.prestamos;
create trigger cl_perfil_de_prestamo after insert on public.prestamos
  for each row when (new.origen = 'propio' and new.solicitud_id is not null) execute function public._cl_tras_prestamo_perfil();

-- ---------- al desembolsar: además de completar el perfil, trae GPS y contrato de esa misma solicitud
create or replace function public._cl_tras_desembolso() returns trigger language plpgsql security definer set search_path = public as $$
declare v_cli bigint;
begin
  begin
    select c.id into v_cli from clientes c
     where (length(_cl_tel(new.telefono)) = 8 and _cl_tel(c.telefono) = _cl_tel(new.telefono))
        or (nullif(regexp_replace(coalesce(new.dni, ''), '\D', '', 'g'), '') is not null and regexp_replace(coalesce(c.dni, ''), '\D', '', 'g') = regexp_replace(new.dni, '\D', '', 'g'))
        or _cl_norm(c.nombre) = _cl_norm(new.nombre_cliente)
     order by c.id limit 1;
    if v_cli is null and nullif(trim(new.nombre_cliente), '') is not null then
      insert into clientes (nombre, dni, telefono, creado_por) values (trim(new.nombre_cliente), nullif(trim(new.dni), ''), nullif(trim(new.telefono), ''), null)
      returning id into v_cli;
    end if;
    if v_cli is not null then
      perform _cl_completar(v_cli);
      perform _cl_desde_sol(v_cli, new.id);
    end if;
  exception when others then
    raise warning 'No se pudo completar el cliente de la solicitud %: %', new.id, sqlerrm;
  end;
  return new;
end $$;

-- ---------- ficha: cada préstamo trae el comprobante y el banco del desembolso (igual que antes + esos 3 campos)
CREATE OR REPLACE FUNCTION public.cliente_ficha(p_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
        'origen', pr.origen, 'notas', pr.notas, 'solicitud_id', pr.solicitud_id, 'tasa_mensual', pr.tasa_mensual, 'dias_pago', pr.dias_pago,
        'desembolso_comprobante_path', (select 'ev:' || s.desembolso_comprobante_path from solicitudes s where s.id = pr.solicitud_id and s.desembolso_comprobante_path is not null),
        'desembolso_comprobante_mime', (select s.desembolso_comprobante_mime from solicitudes s where s.id = pr.solicitud_id),
        'desembolso_banco', (select s.desembolso_banco from solicitudes s where s.id = pr.solicitud_id),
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

revoke execute on function public._cl_desde_sol(bigint, bigint), public._cl_perfil_de_prestamo(bigint), public._cl_tras_prestamo_perfil()
  from public, anon, authenticated;
grant execute on function public.cliente_ficha(bigint) to authenticated;

-- ---------- poner al día lo que ya existe
-- a) préstamos que ya nacieron de una solicitud: perfil de crédito
select public._cl_perfil_de_prestamo(id) from public.prestamos where origen = 'propio' and solicitud_id is not null order by id;
-- b) solicitudes desembolsadas: contrato firmado y GPS de casa/trabajo (la más reciente primero; solo llena lo vacío)
select public._cl_desde_sol(x.cli, x.id)
  from (select s.id, coalesce((select p.cliente_id from prestamos p where p.solicitud_id = s.id and p.origen = 'propio'), public._presta_cliente_sol(s)) cli,
               s.desembolsado_en
          from public.solicitudes s where s.estado = 'desembolsada') x
  join public.clientes c on c.id = x.cli and not coalesce(c.es_prueba, false)
 order by x.desembolsado_en desc nulls last, x.id desc;
