-- Núcleo financiero, primera porción (4-dic-2026): Clientes 360 y Productos y préstamos.
-- Arranque del nuevo sistema integral que reemplaza a YIT (ver plan "Plan del nuevo sistema integral de Más Pisto"):
-- se construye DENTRO de VerifyCredit (mismo proyecto, mismo login) y lo demás se conecta encima de esto.
-- Primero lo básico, parecido a YIT: ficha de cliente (datos, domicilios, perfil de crédito) y préstamos
-- con su plan de cuotas. Pagos, caja y conexión automática con solicitudes/cobro quedan para después.

-- ---------- Tablas ----------

create table if not exists public.clientes (
  id bigserial primary key,
  dni text,
  nombre text not null,
  telefono text,
  telefono2 text,
  sexo text check (sexo in ('M','F')),
  fecha_nacimiento date,
  estado_civil text,
  ocupacion text,
  empresa_trabajo text,
  ingreso_declarado numeric,
  ingreso_verificado numeric,
  limite_credito numeric not null default 0,
  notas text,
  activo boolean not null default true,
  creado_por uuid references public.perfiles(id) default auth.uid(),
  creado_en timestamptz not null default now(),
  actualizado_en timestamptz not null default now()
);
create unique index if not exists clientes_dni_idx on public.clientes (dni) where nullif(trim(dni), '') is not null;
create index if not exists clientes_nombre_idx on public.clientes (lower(nombre) text_pattern_ops);
create index if not exists clientes_tel_idx on public.clientes (telefono);

create table if not exists public.clientes_domicilios (
  id bigserial primary key,
  cliente_id bigint not null references public.clientes(id) on delete cascade,
  tipo text not null check (tipo in ('casa','trabajo','otro')),
  direccion text,
  ciudad text, sector text, colonia text, departamento text,
  lat numeric, lng numeric,
  referencia text,
  creado_en timestamptz not null default now()
);
create index if not exists clientes_domicilios_cli_idx on public.clientes_domicilios (cliente_id);

create table if not exists public.clientes_limite_historial (
  id bigserial primary key,
  cliente_id bigint not null references public.clientes(id) on delete cascade,
  limite_anterior numeric, limite_nuevo numeric not null,
  motivo text,
  cambiado_por uuid references public.perfiles(id) default auth.uid(),
  creado_en timestamptz not null default now()
);
create index if not exists clientes_limite_hist_cli_idx on public.clientes_limite_historial (cliente_id);

create table if not exists public.productos_credito (
  id smallserial primary key,
  nombre text not null,
  modalidad text not null check (modalidad in ('nivelado','solo_interes')),
  frecuencia text not null check (frecuencia in ('semanal','quincenal','mensual')),
  tasa numeric not null,            -- % por cuota
  dias_tolerancia int not null default 0,
  activo boolean not null default true
);
insert into public.productos_credito (nombre, modalidad, frecuencia, tasa, dias_tolerancia)
  values ('Nivelado quincenal', 'nivelado', 'quincenal', 10, 3),
         ('Nivelado mensual', 'nivelado', 'mensual', 12, 5),
         ('Solo interés mensual', 'solo_interes', 'mensual', 10, 5)
on conflict do nothing;

create table if not exists public.prestamos (
  id bigserial primary key,
  cliente_id bigint not null references public.clientes(id),
  solicitud_id bigint references public.solicitudes(id),
  producto_id smallint references public.productos_credito(id),
  modalidad text not null check (modalidad in ('nivelado','solo_interes')),
  frecuencia text not null check (frecuencia in ('semanal','quincenal','mensual')),
  monto numeric not null check (monto > 0),
  tasa numeric not null,
  plazo int not null check (plazo > 0),
  fecha_desembolso date not null,
  estado text not null default 'activo' check (estado in ('activo','cancelado','refinanciado')),
  creado_por uuid references public.perfiles(id) default auth.uid(),
  creado_en timestamptz not null default now()
);
create index if not exists prestamos_cliente_idx on public.prestamos (cliente_id);

create table if not exists public.prestamos_cuotas (
  id bigserial primary key,
  prestamo_id bigint not null references public.prestamos(id) on delete cascade,
  numero int not null,
  fecha date not null,
  capital numeric not null default 0,
  interes numeric not null default 0,
  cuota numeric not null default 0,
  unique (prestamo_id, numero)
);
create index if not exists prestamos_cuotas_prestamo_idx on public.prestamos_cuotas (prestamo_id);

alter table public.clientes enable row level security;
alter table public.clientes_domicilios enable row level security;
alter table public.clientes_limite_historial enable row level security;
alter table public.productos_credito enable row level security;
alter table public.prestamos enable row level security;
alter table public.prestamos_cuotas enable row level security;

-- ---------- Permisos (igual que el resto de VerifyCredit: todo pasa por funciones security definer) ----------

create or replace function public._nuc_puede_ver()
returns boolean language sql stable security definer set search_path = public as $$ select tiene_rol('asesor', 'analista', 'admin') $$;

create or replace function public._nuc_puede_editar()
returns boolean language sql stable security definer set search_path = public as $$ select tiene_rol('analista', 'admin') $$;

-- ---------- Buscar / listar clientes ----------

create or replace function public.clientes_buscar(p_q text default null)
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object(
      'id', id, 'dni', dni, 'nombre', nombre, 'telefono', telefono, 'limite_credito', limite_credito, 'activo', activo
    ) order by nombre), '[]')
  from clientes
  where _nuc_puede_ver()
    and (nullif(trim(p_q), '') is null
         or lower(nombre) like '%' || lower(trim(p_q)) || '%'
         or dni like '%' || trim(p_q) || '%'
         or telefono like '%' || trim(p_q) || '%')
  limit 200
$$;
grant execute on function public.clientes_buscar(text) to authenticated;

-- ---------- Ficha completa de un cliente ----------

create or replace function public.cliente_ficha(p_id bigint)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare v_tel text; v_nombre text;
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
  select telefono, nombre into v_tel, v_nombre from clientes where id = p_id;
  if v_nombre is null then raise exception 'Cliente no encontrado'; end if;
  return jsonb_build_object(
    'cliente', (select to_jsonb(c) from clientes c where c.id = p_id),
    'domicilios', (select coalesce(jsonb_agg(to_jsonb(d) order by d.tipo), '[]') from clientes_domicilios d where d.cliente_id = p_id),
    'limite_historial', (select coalesce(jsonb_agg(jsonb_build_object(
        'limite_anterior', h.limite_anterior, 'limite_nuevo', h.limite_nuevo, 'motivo', h.motivo,
        'por', (select nombre from perfiles where id = h.cambiado_por), 'en', h.creado_en
      ) order by h.creado_en desc), '[]') from clientes_limite_historial h where h.cliente_id = p_id),
    'prestamos', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', pr.id, 'modalidad', pr.modalidad, 'frecuencia', pr.frecuencia, 'monto', pr.monto, 'tasa', pr.tasa,
        'plazo', pr.plazo, 'fecha_desembolso', pr.fecha_desembolso, 'estado', pr.estado,
        'cuotas', (select coalesce(jsonb_agg(jsonb_build_object(
            'numero', q.numero, 'fecha', q.fecha, 'capital', q.capital, 'interes', q.interes, 'cuota', q.cuota
          ) order by q.numero), '[]') from prestamos_cuotas q where q.prestamo_id = pr.id)
      ) order by pr.fecha_desembolso desc), '[]') from prestamos pr where pr.cliente_id = p_id),
    -- Solicitudes relacionadas (gestiones), cruzando por teléfono como hace buscar_cliente, mientras no hay cliente_id en solicitudes
    'solicitudes', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'estado', s.estado, 'nombre_cliente', s.nombre_cliente, 'creado_en', s.creado_en
      ) order by s.creado_en desc), '[]')
      from solicitudes s where nullif(trim(v_tel), '') is not null and s.telefono = v_tel)
  );
end $$;
grant execute on function public.cliente_ficha(bigint) to authenticated;

-- ---------- Crear / editar cliente ----------

create or replace function public.cliente_crear(p_nombre text, p_dni text default null, p_telefono text default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_id bigint;
begin
  if not _nuc_puede_editar() then raise exception 'Solo el analista o el administrador crean clientes'; end if;
  if nullif(trim(p_nombre), '') is null then raise exception 'El nombre es obligatorio'; end if;
  insert into clientes (nombre, dni, telefono) values (trim(p_nombre), nullif(trim(p_dni), ''), nullif(trim(p_telefono), ''))
  returning id into v_id;
  return v_id;
end $$;
grant execute on function public.cliente_crear(text, text, text) to authenticated;

create or replace function public.cliente_guardar(p_id bigint, p_campos jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  update clientes set
    nombre = coalesce(nullif(trim(p_campos->>'nombre'), ''), nombre),
    dni = coalesce(nullif(trim(p_campos->>'dni'), ''), dni),
    telefono = coalesce(nullif(trim(p_campos->>'telefono'), ''), telefono),
    telefono2 = nullif(trim(p_campos->>'telefono2'), ''),
    sexo = nullif(p_campos->>'sexo', ''),
    fecha_nacimiento = case when p_campos ? 'fecha_nacimiento' then nullif(p_campos->>'fecha_nacimiento', '')::date end,
    estado_civil = nullif(p_campos->>'estado_civil', ''),
    ocupacion = nullif(p_campos->>'ocupacion', ''),
    empresa_trabajo = nullif(p_campos->>'empresa_trabajo', ''),
    ingreso_declarado = case when p_campos ? 'ingreso_declarado' then nullif(p_campos->>'ingreso_declarado', '')::numeric end,
    ingreso_verificado = case when p_campos ? 'ingreso_verificado' then nullif(p_campos->>'ingreso_verificado', '')::numeric end,
    notas = nullif(p_campos->>'notas', ''),
    actualizado_en = now()
  where id = p_id;
  if not found then raise exception 'Cliente no encontrado'; end if;
end $$;
grant execute on function public.cliente_guardar(bigint, jsonb) to authenticated;

create or replace function public.cliente_domicilio_guardar(p_cliente_id bigint, p_tipo text, p_datos jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  delete from clientes_domicilios where cliente_id = p_cliente_id and tipo = p_tipo;
  if coalesce(nullif(trim(p_datos->>'direccion'), ''), nullif(trim(p_datos->>'ciudad'), '')) is not null then
    insert into clientes_domicilios (cliente_id, tipo, direccion, ciudad, sector, colonia, departamento, lat, lng, referencia)
    values (p_cliente_id, p_tipo, nullif(p_datos->>'direccion', ''), nullif(p_datos->>'ciudad', ''), nullif(p_datos->>'sector', ''),
            nullif(p_datos->>'colonia', ''), nullif(p_datos->>'departamento', ''),
            nullif(p_datos->>'lat', '')::numeric, nullif(p_datos->>'lng', '')::numeric, nullif(p_datos->>'referencia', ''));
  end if;
end $$;
grant execute on function public.cliente_domicilio_guardar(bigint, text, jsonb) to authenticated;

create or replace function public.cliente_limite_guardar(p_cliente_id bigint, p_nuevo numeric, p_motivo text)
returns void language plpgsql security definer set search_path = public as $$
declare v_ant numeric;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  if p_nuevo < 0 then raise exception 'El límite no puede ser negativo'; end if;
  select limite_credito into v_ant from clientes where id = p_cliente_id;
  if v_ant is null then raise exception 'Cliente no encontrado'; end if;
  update clientes set limite_credito = p_nuevo, actualizado_en = now() where id = p_cliente_id;
  insert into clientes_limite_historial (cliente_id, limite_anterior, limite_nuevo, motivo) values (p_cliente_id, v_ant, p_nuevo, nullif(trim(p_motivo), ''));
end $$;
grant execute on function public.cliente_limite_guardar(bigint, numeric, text) to authenticated;

-- ---------- Préstamos: generar plan de cuotas y crear ----------

create or replace function public._presta_siguiente_fecha(p_fecha date, p_frecuencia text)
returns date language sql immutable as $$
  select case p_frecuencia when 'semanal' then p_fecha + 7
                           when 'quincenal' then p_fecha + 15
                           else (p_fecha + interval '1 month')::date end
$$;

-- Genera el plan de cuotas de un préstamo nuevo (aún no mira mora ni pagos; eso viene con el módulo de Pagos).
create or replace function public.prestamo_crear(p_cliente_id bigint, p_modalidad text, p_frecuencia text, p_monto numeric,
                                                  p_tasa numeric, p_plazo int, p_fecha_desembolso date, p_producto_id smallint default null,
                                                  p_solicitud_id bigint default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_id bigint; v_r numeric := p_tasa / 100.0; v_cuota numeric; v_saldo numeric := p_monto; v_fecha date := p_fecha_desembolso;
  i int; v_cap numeric; v_int numeric;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  if not exists (select 1 from clientes where id = p_cliente_id) then raise exception 'Cliente no encontrado'; end if;
  if p_modalidad not in ('nivelado', 'solo_interes') then raise exception 'Modalidad inválida'; end if;
  if p_monto <= 0 or p_plazo <= 0 or p_tasa <= 0 then raise exception 'Monto, tasa y plazo deben ser mayores a cero'; end if;

  insert into prestamos (cliente_id, solicitud_id, producto_id, modalidad, frecuencia, monto, tasa, plazo, fecha_desembolso)
  values (p_cliente_id, p_solicitud_id, p_producto_id, p_modalidad, p_frecuencia, p_monto, p_tasa, p_plazo, p_fecha_desembolso)
  returning id into v_id;

  if p_modalidad = 'nivelado' then
    v_cuota := round(p_monto * v_r / (1 - power(1 + v_r, -p_plazo)), 2);
    for i in 1..p_plazo loop
      v_fecha := _presta_siguiente_fecha(v_fecha, p_frecuencia);
      v_int := round(v_saldo * v_r, 2);
      v_cap := v_cuota - v_int;
      if i = p_plazo then v_cap := v_saldo; v_cuota := v_cap + v_int; end if;   -- la última cuadra el saldo exacto
      v_saldo := round(v_saldo - v_cap, 2);
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (v_id, i, v_fecha, v_cap, v_int, v_cuota);
    end loop;
  else   -- solo_interes: cuotas de puro interés; la última lleva además todo el capital
    v_int := round(p_monto * v_r, 2);
    for i in 1..p_plazo loop
      v_fecha := _presta_siguiente_fecha(v_fecha, p_frecuencia);
      v_cap := case when i = p_plazo then p_monto else 0 end;
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (v_id, i, v_fecha, v_cap, v_int, v_cap + v_int);
    end loop;
  end if;
  return v_id;
end $$;
grant execute on function public.prestamo_crear(bigint, text, text, numeric, numeric, int, date, smallint, bigint) to authenticated;

create or replace function public.productos_credito_listar()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(to_jsonb(p) order by p.id), '[]') from productos_credito p where p.activo
$$;
grant execute on function public.productos_credito_listar() to authenticated;
