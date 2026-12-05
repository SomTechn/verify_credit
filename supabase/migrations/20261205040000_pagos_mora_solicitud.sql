-- Pagos de préstamos con mora, perfiles de prueba y datos del cliente tomados de su solicitud.
-- Mora: 15 % de la cuota cuando pasa de 3 días vencida, con techo de L 200 por cuota (quincenal y semanal) y L 400 (mensual).
-- Orden en que se aplica cada pago: mora, interés y capital, cuota por cuota desde la más antigua.

alter table public.clientes add column if not exists es_prueba boolean not null default false;
alter table public.prestamos_cuotas add column if not exists pagado_capital numeric not null default 0;
alter table public.prestamos_cuotas add column if not exists pagado_interes numeric not null default 0;
alter table public.prestamos_cuotas add column if not exists pagado_mora numeric not null default 0;
alter table public.prestamos_cuotas add column if not exists mora_cargo numeric not null default 0;
alter table public.prestamos_cuotas add column if not exists pagada_en date;
alter table public.prestamos_pagos add column if not exists lote uuid;
create index if not exists prestamos_pagos_lote_idx on public.prestamos_pagos (lote);

-- saldo de capital también en los préstamos propios (para la lista y los totales)
update public.prestamos set saldo_capital = monto where origen = 'propio' and saldo_capital is null;

create or replace function public._presta_mora(p_cuota numeric, p_frecuencia text)
returns numeric language sql immutable as $$
  select round(least(p_cuota * 0.15, case when p_frecuencia = 'mensual' then 400 else 200 end), 2)
$$;

-- ---------- Registrar un pago ----------
create or replace function public.prestamo_pago_registrar(p_prestamo_id bigint, p_fecha date, p_monto numeric, p_banco text, p_recibo text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare pr prestamos; q record; v_rest numeric := round(coalesce(p_monto, 0), 2); v_lote uuid := gen_random_uuid();
  v_m numeric; v_i numeric; v_c numeric; a_m numeric; a_i numeric; a_c numeric; v_det jsonb := '[]';
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  select * into pr from prestamos where id = p_prestamo_id for update;
  if pr.id is null then raise exception 'Préstamo no encontrado'; end if;
  if pr.origen <> 'propio' then raise exception 'Los pagos de los préstamos importados de YIT se registran en YIT'; end if;
  if pr.estado <> 'activo' then raise exception 'El préstamo no está activo'; end if;
  if v_rest <= 0 then raise exception 'Escriba el monto del pago'; end if;
  if p_fecha is null or p_fecha > current_date then raise exception 'La fecha del pago no puede ser futura'; end if;
  if p_fecha < pr.fecha_desembolso then raise exception 'La fecha del pago es anterior al desembolso'; end if;
  if nullif(trim(p_banco), '') is null then raise exception 'Elija el banco o caja'; end if;
  if exists (select 1 from prestamos_pagos where prestamo_id = pr.id and not anulado and fecha > p_fecha) then
    raise exception 'Ya hay un pago con fecha posterior; los pagos se registran en orden de fecha';
  end if;
  -- mora de las cuotas que, a la fecha del pago, tienen más de 3 días vencidas sin pagar
  update prestamos_cuotas set mora_cargo = _presta_mora(cuota, pr.frecuencia)
   where prestamo_id = pr.id and pagada_en is null and mora_cargo = 0 and fecha + 3 < p_fecha;
  for q in select * from prestamos_cuotas where prestamo_id = pr.id and pagada_en is null order by numero loop
    exit when v_rest <= 0;
    v_m := greatest(q.mora_cargo - q.pagado_mora, 0);
    v_i := greatest(q.interes - q.pagado_interes, 0);
    v_c := greatest(q.capital - q.pagado_capital, 0);
    a_m := least(v_rest, v_m); v_rest := v_rest - a_m;
    a_i := least(v_rest, v_i); v_rest := v_rest - a_i;
    a_c := least(v_rest, v_c); v_rest := v_rest - a_c;
    if a_m + a_i + a_c = 0 then continue; end if;
    update prestamos_cuotas set pagado_mora = pagado_mora + a_m, pagado_interes = pagado_interes + a_i, pagado_capital = pagado_capital + a_c,
      pagada_en = case when (v_m - a_m) + (v_i - a_i) + (v_c - a_c) <= 0.005 then p_fecha end
     where id = q.id;
    insert into prestamos_pagos (prestamo_id, cuota_numero, fecha, recibo, banco, capital, interes, mora, total, dias_tarde, lote)
    values (pr.id, q.numero, p_fecha, nullif(trim(p_recibo), ''), trim(p_banco), a_c, a_i, a_m, a_m + a_i + a_c, greatest(p_fecha - q.fecha, 0), v_lote);
    v_det := v_det || jsonb_build_object('cuota', q.numero, 'capital', a_c, 'interes', a_i, 'mora', a_m);
  end loop;
  if v_rest > 0.005 then raise exception 'El monto pasa por L % del saldo pendiente del préstamo', round(v_rest, 2); end if;
  update prestamos set
    saldo_capital = monto - (select coalesce(sum(pagado_capital), 0) from prestamos_cuotas where prestamo_id = pr.id),
    estado = case when exists (select 1 from prestamos_cuotas where prestamo_id = pr.id and pagada_en is null) then estado else 'cancelado' end
  where id = pr.id;
  return jsonb_build_object('lote', v_lote, 'detalle', v_det);
end $$;

-- ---------- Anular un pago (solo el último, con motivo) ----------
create or replace function public.prestamo_pago_anular(p_pago_id bigint, p_motivo text)
returns void language plpgsql security definer set search_path = public as $$
declare v_lote uuid; v_pr bigint; v_fecha date; g record;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  if nullif(trim(p_motivo), '') is null then raise exception 'Escriba el motivo de la anulación'; end if;
  select lote, prestamo_id, fecha into v_lote, v_pr, v_fecha from prestamos_pagos where id = p_pago_id and not anulado;
  if v_pr is null then raise exception 'Pago no encontrado'; end if;
  if exists (select 1 from prestamos_pagos where prestamo_id = v_pr and not anulado and lote is distinct from v_lote
             and (fecha > v_fecha or (fecha = v_fecha and id > (select max(id) from prestamos_pagos where lote = v_lote)))) then
    raise exception 'Solo se puede anular el último pago registrado';
  end if;
  for g in select * from prestamos_pagos where lote = v_lote and not anulado loop
    update prestamos_cuotas set pagado_capital = pagado_capital - g.capital, pagado_interes = pagado_interes - g.interes,
      pagado_mora = pagado_mora - g.mora, pagada_en = null
     where prestamo_id = v_pr and numero = g.cuota_numero;
  end loop;
  update prestamos_pagos set anulado = true, motivo_anulacion = trim(p_motivo) where lote = v_lote;
  update prestamos set estado = 'activo',
    saldo_capital = monto - (select coalesce(sum(pagado_capital), 0) from prestamos_cuotas where prestamo_id = v_pr)
  where id = v_pr;
end $$;

-- ---------- Datos del cliente desde su solicitud ----------
create or replace function public._cl_tel(t text) returns text language sql immutable as $$ select right(regexp_replace(coalesce(t, ''), '\D', '', 'g'), 8) $$;
create or replace function public._cl_norm(t text) returns text language sql immutable as $$
  select lower(trim(regexp_replace(translate(coalesce(t, ''), 'ÁÉÍÓÚÜÑáéíóúüñ', 'AEIOUUNaeiouun'), '\s+', ' ', 'g'))) $$;
create or replace function public._cl_fecha(t text) returns date language sql immutable as $$
  select case when t ~ '^\d{4}-\d{2}-\d{2}' then left(t, 10)::date end $$;

-- solicitud más completa que corresponde al cliente (por teléfono, DNI o nombre completo)
create or replace function public._cl_solicitud(p_cliente_id bigint) returns bigint language sql stable security definer set search_path = public as $$
  select x.id from solicitudes x, clientes c
  where c.id = p_cliente_id
    and ((length(_cl_tel(c.telefono)) = 8 and _cl_tel(x.telefono) = _cl_tel(c.telefono))
      or (nullif(regexp_replace(coalesce(c.dni, ''), '\D', '', 'g'), '') is not null and regexp_replace(coalesce(x.dni, ''), '\D', '', 'g') = regexp_replace(c.dni, '\D', '', 'g'))
      or _cl_norm(x.nombre_cliente) = _cl_norm(c.nombre))
  order by (x.estado = 'desembolsada') desc, (x.datos_cliente ? 'hoja') desc, x.creado_en desc
  limit 1
$$;

-- completa solo lo que esté vacío: nunca sobreescribe lo que ya tiene el perfil
create or replace function public._cl_completar(p_cliente_id bigint) returns jsonb language plpgsql security definer set search_path = public as $$
declare s solicitudes; h jsonb; v_sid bigint;
begin
  v_sid := _cl_solicitud(p_cliente_id);
  if v_sid is null then return jsonb_build_object('encontrada', false); end if;
  select * into s from solicitudes where id = v_sid;
  h := case when jsonb_typeof(s.datos_cliente->'hoja') = 'object' then s.datos_cliente->'hoja' else '{}'::jsonb end;
  update clientes set
    dni = coalesce(nullif(dni, ''), nullif(trim(s.dni), '')),
    telefono = coalesce(nullif(telefono, ''), nullif(trim(s.telefono), '')),
    fecha_nacimiento = coalesce(fecha_nacimiento, _cl_fecha(coalesce(h->>'nac', s.datos_cliente->>'fecha_nacimiento'))),
    sexo = coalesce(sexo, case lower(h->>'sexo') when 'h' then 'M' when 'm' then 'F' end),
    referente_nombre = coalesce(referente_nombre, nullif(trim(s.referido_nombre), '')),
    referente_telefono = coalesce(referente_telefono, nullif(trim(s.referido_telefono), '')),
    ingreso_declarado = coalesce(ingreso_declarado, case when jsonb_typeof(h->'salario') = 'number' then (h->>'salario')::numeric end)
  where id = p_cliente_id;
  if not exists (select 1 from clientes_referencias where cliente_id = p_cliente_id) and jsonb_typeof(h->'refs') = 'array' then
    insert into clientes_referencias (cliente_id, nombre, parentesco, celular, creado_por)
    select p_cliente_id, trim(e->>'nombre'), nullif(trim(e->>'par'), ''), nullif(trim(e->>'tel'), ''), null
    from jsonb_array_elements(h->'refs') e where jsonb_typeof(e) = 'object' and nullif(trim(e->>'nombre'), '') is not null;
  end if;
  if not exists (select 1 from clientes_domicilios where cliente_id = p_cliente_id and tipo = 'casa' and vigente)
     and (jsonb_typeof(h->'dom') = 'object' or s.dom_lat is not null or nullif(trim(s.dom_sector), '') is not null) then
    insert into clientes_domicilios (cliente_id, tipo, vigente, desde, colonia, sector, ciudad, departamento, referencia, lat, lng, ubicacion_en)
    values (p_cliente_id, 'casa', true, coalesce(_cl_fecha(h->'dom_desde'->>'f'), s.creado_en::date),
      nullif(trim(h->'dom'->>'colonia'), ''), coalesce(nullif(trim(h->'dom'->>'sector'), ''), nullif(trim(s.dom_sector), '')),
      coalesce(nullif(trim(h->'dom'->>'ciudad'), ''), nullif(trim(s.dom_ciudad), '')), nullif(trim(h->'dom'->>'depto'), ''),
      coalesce(nullif(trim(h->'dom'->>'ref'), ''), nullif(trim(s.dom_ref), '')), s.dom_lat, s.dom_lng,
      case when s.dom_lat is not null then coalesce(s.verificado_en, s.creado_en) end);
  end if;
  if not exists (select 1 from clientes_domicilios where cliente_id = p_cliente_id and tipo = 'trabajo' and vigente)
     and (nullif(trim(h->>'empresa'), '') is not null or jsonb_typeof(h->'trab') = 'object' or s.trab_lat is not null) then
    insert into clientes_domicilios (cliente_id, tipo, vigente, desde, empresa, cargo, fecha_ingreso, colonia, sector, ciudad, departamento, referencia, lat, lng, ubicacion_en)
    values (p_cliente_id, 'trabajo', true, s.creado_en::date, nullif(trim(h->>'empresa'), ''), nullif(trim(h->>'puesto'), ''), _cl_fecha(h->'emp_desde'->>'f'),
      nullif(trim(h->'trab'->>'colonia'), ''), coalesce(nullif(trim(h->'trab'->>'sector'), ''), nullif(trim(s.trab_sector), '')),
      coalesce(nullif(trim(h->'trab'->>'ciudad'), ''), nullif(trim(s.trab_ciudad), '')), nullif(trim(h->'trab'->>'depto'), ''),
      coalesce(nullif(trim(h->'trab'->>'ref'), ''), nullif(trim(s.trab_ref), '')), s.trab_lat, s.trab_lng,
      case when s.trab_lat is not null then coalesce(s.verificado_en, s.creado_en) end);
  end if;
  return jsonb_build_object('encontrada', true, 'solicitud_id', v_sid);
end $$;

create or replace function public.cliente_completar_desde_solicitud(p_cliente_id bigint) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  return _cl_completar(p_cliente_id);
end $$;

-- al desembolsar una solicitud: busca (o crea) el cliente y completa su perfil. Nunca detiene el desembolso.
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
    if v_cli is not null then perform _cl_completar(v_cli); end if;
  exception when others then
    raise warning 'No se pudo completar el cliente de la solicitud %: %', new.id, sqlerrm;
  end;
  return new;
end $$;
drop trigger if exists cl_tras_desembolso on public.solicitudes;
create trigger cl_tras_desembolso after update of estado on public.solicitudes
  for each row when (new.estado = 'desembolsada' and old.estado is distinct from 'desembolsada')
  execute function public._cl_tras_desembolso();

-- ---------- Lista: saldo de propios e importados; marca de prueba ----------
create or replace function public.clientes_buscar(p_q text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(r order by r->>'nombre'), '[]') from (
    select jsonb_build_object(
      'id', c.id, 'dni', c.dni, 'nombre', c.nombre, 'telefono', c.telefono, 'limite_credito', c.limite_credito,
      'activo', c.activo, 'foto_path', c.foto_path, 'es_prueba', c.es_prueba,
      'activos', (select count(*) from prestamos p where p.cliente_id = c.id and p.estado = 'activo'),
      'saldo', (select coalesce(sum(coalesce(p.saldo_capital, p.monto)), 0) from prestamos p where p.cliente_id = c.id and p.estado = 'activo')
    ) r
    from clientes c
    where _nuc_puede_ver()
      and (nullif(trim(p_q), '') is null
           or c.nombre ilike '%' || trim(p_q) || '%'
           or _cl_norm(c.nombre) like '%' || _cl_norm(p_q) || '%'
           or replace(coalesce(c.dni, ''), '-', '') like '%' || replace(trim(p_q), '-', '') || '%'
           or replace(coalesce(c.telefono, ''), '-', '') like '%' || replace(trim(p_q), '-', '') || '%')
    order by c.nombre
    limit 60
  ) x
$$;

-- ---------- Ficha: cuotas con lo pagado y la mora; pagos con su lote ----------
create or replace function public.cliente_ficha(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $function$
declare v_tel text; v_nombre text;
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
  select telefono, nombre into v_tel, v_nombre from clientes where id = p_id;
  if v_nombre is null then raise exception 'Cliente no encontrado'; end if;
  return jsonb_build_object(
    'cliente', (select to_jsonb(c) from clientes c where c.id = p_id),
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
        'pagos_tardios', (select count(*) from prestamos_pagos g where g.prestamo_id = pr.id and not g.anulado and g.dias_tarde > 3),
        'cuotas', (select coalesce(jsonb_agg(jsonb_build_object(
            'numero', q.numero, 'fecha', q.fecha, 'capital', q.capital, 'interes', q.interes, 'cuota', q.cuota,
            'cap_pendiente', q.cap_pendiente, 'int_pendiente', q.int_pendiente, 'mora', q.mora,
            'pagado_capital', q.pagado_capital, 'pagado_interes', q.pagado_interes, 'pagado_mora', q.pagado_mora,
            'mora_cargo', q.mora_cargo, 'pagada_en', q.pagada_en
          ) order by q.numero), '[]') from prestamos_cuotas q where q.prestamo_id = pr.id),
        'pagos', (select coalesce(jsonb_agg(jsonb_build_object(
            'id', g.id, 'lote', g.lote, 'cuota_numero', g.cuota_numero, 'fecha', g.fecha, 'recibo', g.recibo, 'banco', g.banco,
            'capital', g.capital, 'interes', g.interes, 'mora', g.mora, 'total', g.total, 'dias_tarde', g.dias_tarde
          ) order by g.fecha desc, g.id desc), '[]') from prestamos_pagos g where g.prestamo_id = pr.id and not g.anulado)
      ) order by (pr.estado = 'activo') desc, pr.fecha_desembolso desc), '[]') from prestamos pr where pr.cliente_id = p_id),
    'solicitudes', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'estado', s.estado, 'nombre_cliente', s.nombre_cliente, 'creado_en', s.creado_en
      ) order by s.creado_en desc), '[]')
      from solicitudes s where nullif(trim(v_tel), '') is not null and s.telefono = v_tel)
  );
end $function$;

grant execute on function public.prestamo_pago_registrar(bigint, date, numeric, text, text), public.prestamo_pago_anular(bigint, text),
  public.cliente_completar_desde_solicitud(bigint), public.clientes_buscar(text), public.cliente_ficha(bigint) to authenticated;
revoke execute on function public._cl_completar(bigint), public._cl_solicitud(bigint) from public, anon, authenticated;

-- ---------- Completar ahora los perfiles existentes con su solicitud ----------
select public._cl_completar(id) from public.clientes where not es_prueba;
