-- Perfil del cliente v2: foto, referente, referencias, archivos con vencimiento,
-- historial de domicilios/trabajos, ubicación con antigüedad y pagos de préstamos.

-- ---------- Clientes: campos nuevos ----------
alter table public.clientes add column if not exists foto_path text;
alter table public.clientes add column if not exists correo text;
alter table public.clientes add column if not exists referente_nombre text;
alter table public.clientes add column if not exists referente_telefono text;
alter table public.clientes add column if not exists tasa_aprobada numeric;
alter table public.clientes add column if not exists fechas_pago text;

-- ---------- Referencias personales ----------
create table if not exists public.clientes_referencias (
  id bigserial primary key,
  cliente_id bigint not null references public.clientes(id) on delete cascade,
  nombre text not null,
  parentesco text,
  celular text,
  creado_por uuid default auth.uid(),
  creado_en timestamptz not null default now()
);
create index if not exists clientes_referencias_cli_idx on public.clientes_referencias (cliente_id);
alter table public.clientes_referencias enable row level security;

-- ---------- Domicilios y trabajos con historial ----------
alter table public.clientes_domicilios add column if not exists vigente boolean not null default true;
alter table public.clientes_domicilios add column if not exists desde date not null default current_date;
alter table public.clientes_domicilios add column if not exists hasta date;
alter table public.clientes_domicilios add column if not exists ubicacion_en timestamptz;
alter table public.clientes_domicilios add column if not exists empresa text;
alter table public.clientes_domicilios add column if not exists cargo text;
alter table public.clientes_domicilios add column if not exists fecha_ingreso date;
alter table public.clientes_domicilios add column if not exists motivo_cambio text;
create index if not exists clientes_domicilios_cli_idx on public.clientes_domicilios (cliente_id, tipo, vigente);

-- ---------- Archivos del cliente (fotos, DNI, contrato, comprobantes) ----------
create table if not exists public.clientes_archivos (
  id bigserial primary key,
  cliente_id bigint not null references public.clientes(id) on delete cascade,
  domicilio_id bigint references public.clientes_domicilios(id) on delete set null,
  tipo text not null check (tipo in ('foto_perfil','dni_frente','dni_reverso','contrato','autorizacion_terceros','foto_domicilio','foto_trabajo','comprobante')),
  path text not null,
  nombre text,
  mime text,
  monto numeric,
  periodo text,
  vence_en date,
  activo boolean not null default true,
  subido_por uuid default auth.uid(),
  subido_en timestamptz not null default now()
);
create index if not exists clientes_archivos_cli_idx on public.clientes_archivos (cliente_id, activo);
alter table public.clientes_archivos enable row level security;

-- ---------- Pagos de préstamos ----------
create table if not exists public.prestamos_pagos (
  id bigserial primary key,
  prestamo_id bigint not null references public.prestamos(id) on delete cascade,
  cuota_numero integer,
  fecha date not null,
  recibo text,
  banco text,
  capital numeric not null default 0,
  interes numeric not null default 0,
  mora numeric not null default 0,
  total numeric not null default 0,
  dias_tarde integer not null default 0,
  anulado boolean not null default false,
  motivo_anulacion text,
  creado_por uuid default auth.uid(),
  creado_en timestamptz not null default now()
);
create index if not exists prestamos_pagos_pr_idx on public.prestamos_pagos (prestamo_id, fecha);
alter table public.prestamos_pagos enable row level security;

-- ---------- Bucket de archivos (privado, sin restricción de tipo en el bucket: se valida en la app) ----------
insert into storage.buckets (id, name, public, file_size_limit)
values ('clientes', 'clientes', false, 15728640)
on conflict (id) do nothing;

drop policy if exists clientes_files_sel on storage.objects;
drop policy if exists clientes_files_ins on storage.objects;
create policy clientes_files_sel on storage.objects for select to authenticated
  using (bucket_id = 'clientes' and public._nuc_puede_ver());
create policy clientes_files_ins on storage.objects for insert to authenticated
  with check (bucket_id = 'clientes' and public._nuc_puede_editar() and (storage.foldername(name))[1] ~ '^[0-9]+$');

-- ---------- Búsqueda: en toda la base (antes traía solo 200 y filtraba sobre esos) ----------
create or replace function public.clientes_buscar(p_q text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(r order by r->>'nombre'), '[]') from (
    select jsonb_build_object(
      'id', c.id, 'dni', c.dni, 'nombre', c.nombre, 'telefono', c.telefono, 'limite_credito', c.limite_credito,
      'activo', c.activo, 'foto_path', c.foto_path,
      'activos', (select count(*) from prestamos p where p.cliente_id = c.id and p.estado = 'activo'),
      'saldo', (select coalesce(sum(p.saldo_capital), 0) from prestamos p where p.cliente_id = c.id and p.estado = 'activo')
    ) r
    from clientes c
    where _nuc_puede_ver()
      and (nullif(trim(p_q), '') is null
           or c.nombre ilike '%' || trim(p_q) || '%'
           or replace(coalesce(c.dni, ''), '-', '') like '%' || replace(trim(p_q), '-', '') || '%'
           or replace(coalesce(c.telefono, ''), '-', '') like '%' || replace(trim(p_q), '-', '') || '%')
    order by c.nombre
    limit 60
  ) x
$$;

-- ---------- Guardar datos: solo cambia los campos que vienen ----------
create or replace function public.cliente_guardar(p_id bigint, p_campos jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  update clientes set
    nombre = case when p_campos ? 'nombre' then coalesce(nullif(trim(p_campos->>'nombre'), ''), nombre) else nombre end,
    dni = case when p_campos ? 'dni' then nullif(trim(p_campos->>'dni'), '') else dni end,
    telefono = case when p_campos ? 'telefono' then nullif(trim(p_campos->>'telefono'), '') else telefono end,
    telefono2 = case when p_campos ? 'telefono2' then nullif(trim(p_campos->>'telefono2'), '') else telefono2 end,
    correo = case when p_campos ? 'correo' then nullif(trim(p_campos->>'correo'), '') else correo end,
    sexo = case when p_campos ? 'sexo' then nullif(p_campos->>'sexo', '') else sexo end,
    fecha_nacimiento = case when p_campos ? 'fecha_nacimiento' then nullif(p_campos->>'fecha_nacimiento', '')::date else fecha_nacimiento end,
    referente_nombre = case when p_campos ? 'referente_nombre' then nullif(trim(p_campos->>'referente_nombre'), '') else referente_nombre end,
    referente_telefono = case when p_campos ? 'referente_telefono' then nullif(trim(p_campos->>'referente_telefono'), '') else referente_telefono end,
    tasa_aprobada = case when p_campos ? 'tasa_aprobada' then nullif(p_campos->>'tasa_aprobada', '')::numeric else tasa_aprobada end,
    fechas_pago = case when p_campos ? 'fechas_pago' then nullif(trim(p_campos->>'fechas_pago'), '') else fechas_pago end,
    notas = case when p_campos ? 'notas' then nullif(p_campos->>'notas', '') else notas end,
    actualizado_en = now()
  where id = p_id;
  if not found then raise exception 'Cliente no encontrado'; end if;
end $$;

-- ---------- Domicilio / trabajo: corregir el actual o registrar un cambio (el anterior queda en historial) ----------
drop function if exists public.cliente_domicilio_guardar(bigint, text, jsonb);
create or replace function public.cliente_domicilio_guardar(p_cliente_id bigint, p_tipo text, p_datos jsonb, p_cambio boolean default false)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  if p_tipo not in ('casa', 'trabajo') then raise exception 'Tipo no válido'; end if;
  select id into v_id from clientes_domicilios where cliente_id = p_cliente_id and tipo = p_tipo and vigente order by id desc limit 1;
  if v_id is not null and p_cambio then
    update clientes_domicilios set vigente = false, hasta = current_date, motivo_cambio = nullif(p_datos->>'motivo', '') where id = v_id;
    -- las fotos y comprobantes del anterior quedan con él en el historial
    update clientes_archivos set activo = false where domicilio_id = v_id and activo;
    v_id := null;
  end if;
  if v_id is null then
    insert into clientes_domicilios (cliente_id, tipo, vigente, desde) values (p_cliente_id, p_tipo, true, current_date) returning id into v_id;
  end if;
  update clientes_domicilios set
    direccion = nullif(trim(p_datos->>'direccion'), ''),
    ciudad = nullif(trim(p_datos->>'ciudad'), ''),
    sector = nullif(trim(p_datos->>'sector'), ''),
    colonia = nullif(trim(p_datos->>'colonia'), ''),
    departamento = nullif(trim(p_datos->>'departamento'), ''),
    referencia = nullif(trim(p_datos->>'referencia'), ''),
    empresa = nullif(trim(p_datos->>'empresa'), ''),
    cargo = nullif(trim(p_datos->>'cargo'), ''),
    fecha_ingreso = nullif(p_datos->>'fecha_ingreso', '')::date
  where id = v_id;
  return v_id;
end $$;

create or replace function public.cliente_ubicacion_actualizar(p_domicilio_id bigint, p_lat numeric, p_lng numeric)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  update clientes_domicilios set lat = p_lat, lng = p_lng, ubicacion_en = now() where id = p_domicilio_id and vigente;
  if not found then raise exception 'Domicilio no encontrado'; end if;
end $$;

create or replace function public.cliente_domicilio_historial(p_cliente_id bigint, p_tipo text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
  return (select coalesce(jsonb_agg(to_jsonb(d) || jsonb_build_object(
      'n_fotos', (select count(*) from clientes_archivos a where a.domicilio_id = d.id and a.tipo in ('foto_domicilio', 'foto_trabajo')),
      'n_comprobantes', (select count(*) from clientes_archivos a where a.domicilio_id = d.id and a.tipo = 'comprobante')
    ) order by d.vigente desc, d.desde desc, d.id desc), '[]')
    from clientes_domicilios d where d.cliente_id = p_cliente_id and d.tipo = p_tipo);
end $$;

-- ---------- Referencias ----------
create or replace function public.cliente_referencia_guardar(p_cliente_id bigint, p_id bigint, p_nombre text, p_parentesco text, p_celular text)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  if nullif(trim(p_nombre), '') is null then raise exception 'Escriba el nombre de la referencia'; end if;
  if p_id is null then
    insert into clientes_referencias (cliente_id, nombre, parentesco, celular)
    values (p_cliente_id, trim(p_nombre), nullif(trim(p_parentesco), ''), nullif(trim(p_celular), '')) returning id into v_id;
  else
    update clientes_referencias set nombre = trim(p_nombre), parentesco = nullif(trim(p_parentesco), ''), celular = nullif(trim(p_celular), '')
    where id = p_id and cliente_id = p_cliente_id returning id into v_id;
  end if;
  return v_id;
end $$;

create or replace function public.cliente_referencia_borrar(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  delete from clientes_referencias where id = p_id;
end $$;

-- ---------- Archivos ----------
create or replace function public.cliente_archivo_registrar(p_cliente_id bigint, p_tipo text, p_path text, p_nombre text, p_mime text,
  p_domicilio_id bigint default null, p_monto numeric default null, p_periodo text default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  if split_part(p_path, '/', 1) <> p_cliente_id::text then raise exception 'Ruta de archivo no válida'; end if;
  -- documentos únicos: el nuevo reemplaza al anterior (el anterior queda guardado, inactivo)
  if p_tipo in ('foto_perfil', 'dni_frente', 'dni_reverso', 'contrato', 'autorizacion_terceros') then
    update clientes_archivos set activo = false where cliente_id = p_cliente_id and tipo = p_tipo and activo;
  end if;
  insert into clientes_archivos (cliente_id, domicilio_id, tipo, path, nombre, mime, monto, periodo, vence_en)
  values (p_cliente_id, p_domicilio_id, p_tipo, p_path, p_nombre, p_mime, p_monto, nullif(trim(p_periodo), ''),
          case when p_tipo = 'comprobante' then current_date + interval '1 year' end)
  returning id into v_id;
  if p_tipo = 'foto_perfil' then update clientes set foto_path = p_path, actualizado_en = now() where id = p_cliente_id; end if;
  return v_id;
end $$;

create or replace function public.cliente_archivo_actualizar(p_id bigint, p_monto numeric, p_periodo text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  update clientes_archivos set monto = p_monto, periodo = nullif(trim(p_periodo), '') where id = p_id;
end $$;

create or replace function public.cliente_archivo_quitar(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
declare v record;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  update clientes_archivos set activo = false where id = p_id returning cliente_id, tipo into v;
  if v.tipo = 'foto_perfil' then update clientes set foto_path = null where id = v.cliente_id; end if;
end $$;

-- ---------- Ficha completa ----------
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
            'cap_pendiente', q.cap_pendiente, 'int_pendiente', q.int_pendiente, 'mora', q.mora
          ) order by q.numero), '[]') from prestamos_cuotas q where q.prestamo_id = pr.id),
        'pagos', (select coalesce(jsonb_agg(jsonb_build_object(
            'id', g.id, 'cuota_numero', g.cuota_numero, 'fecha', g.fecha, 'recibo', g.recibo, 'banco', g.banco,
            'capital', g.capital, 'interes', g.interes, 'mora', g.mora, 'total', g.total, 'dias_tarde', g.dias_tarde
          ) order by g.fecha desc, g.id desc), '[]') from prestamos_pagos g where g.prestamo_id = pr.id and not g.anulado)
      ) order by (pr.estado = 'activo') desc, pr.fecha_desembolso desc), '[]') from prestamos pr where pr.cliente_id = p_id),
    'solicitudes', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'estado', s.estado, 'nombre_cliente', s.nombre_cliente, 'creado_en', s.creado_en
      ) order by s.creado_en desc), '[]')
      from solicitudes s where nullif(trim(v_tel), '') is not null and s.telefono = v_tel)
  );
end $function$;

grant execute on function public.clientes_buscar(text), public.cliente_guardar(bigint, jsonb),
  public.cliente_domicilio_guardar(bigint, text, jsonb, boolean), public.cliente_ubicacion_actualizar(bigint, numeric, numeric),
  public.cliente_domicilio_historial(bigint, text), public.cliente_referencia_guardar(bigint, bigint, text, text, text),
  public.cliente_referencia_borrar(bigint), public.cliente_archivo_registrar(bigint, text, text, text, text, bigint, numeric, text),
  public.cliente_archivo_actualizar(bigint, numeric, text), public.cliente_archivo_quitar(bigint), public.cliente_ficha(bigint)
  to authenticated;
