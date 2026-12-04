-- Históricos de otros sistemas (Jarsoft y los que se agreguen después)
-- Se cargan clientes y préstamos desde Excel en el módulo Históricos (solo admin). Al registrar o analizar
-- un cliente se busca por identidad, nombre, apellidos y todos los teléfonos (del cliente, referencias,
-- contactos, trabajo y los que vengan escritos en notas), y se muestra si tuvo arreglo de pago o bloqueo.

create table if not exists public.hist_fuentes (
  clave text primary key,
  nombre text not null,
  formato text not null default 'generico',          -- 'jarsoft' (columnas conocidas) o 'generico' (mapeo de columnas)
  mapeo jsonb not null default '{}'::jsonb,          -- { clientes:{campo:columna}, prestamos:{...} }
  creado_en timestamptz not null default now()
);
insert into public.hist_fuentes (clave, nombre, formato) values ('jarsoft', 'Jarsoft', 'jarsoft') on conflict do nothing;

create table if not exists public.hist_clientes (
  id bigserial primary key,
  fuente text not null references public.hist_fuentes(clave) on delete cascade,
  cod text not null,
  nombre text not null,
  nombre_n text,          -- normalizado (sin tildes, minúsculas)
  apellidos_n text,       -- dos apellidos normalizados (solo si se conocen)
  dni text,               -- solo dígitos
  dni_txt text,
  telefono text,
  direccion text, sector text, ciudad text,
  referencia text, nota text,
  estado text, modalidad text, zona text, ruta text, tipo_cliente text,
  limite numeric, fecha_reg date,
  arreglo boolean not null default false,
  bloqueado boolean not null default false,
  incobrable boolean not null default false,
  extra jsonb not null default '{}'::jsonb,
  actualizado_en timestamptz not null default now(),
  unique (fuente, cod)
);
create index if not exists hist_clientes_dni on public.hist_clientes (dni) where dni is not null;
create index if not exists hist_clientes_nom on public.hist_clientes (nombre_n);
create index if not exists hist_clientes_ape on public.hist_clientes (apellidos_n) where apellidos_n is not null;

create table if not exists public.hist_prestamos (
  id bigserial primary key,
  fuente text not null references public.hist_fuentes(clave) on delete cascade,
  cod text not null,
  cliente_cod text,
  nombre text, dni text,
  fecha date, monto numeric, saldo numeric, cuotas int,
  modalidad text, zona text, nota text, estado text,
  ultimo_pago date, dias_atraso int,
  arreglo boolean not null default false,
  refi boolean not null default false,
  viene_de text,
  cancelado boolean,
  extra jsonb not null default '{}'::jsonb,
  actualizado_en timestamptz not null default now(),
  unique (fuente, cod)
);
create index if not exists hist_prestamos_cli on public.hist_prestamos (fuente, cliente_cod);
create index if not exists hist_prestamos_dni on public.hist_prestamos (dni) where dni is not null;

-- Todos los teléfonos ligados a cada cliente del sistema anterior, con su papel
create table if not exists public.hist_telefonos (
  fuente text not null references public.hist_fuentes(clave) on delete cascade,
  cliente_cod text not null,
  tel text not null,      -- últimos 8 dígitos
  rol text not null,      -- cliente, referencia, familiar, contacto, trabajo, nota
  quien text,
  primary key (fuente, cliente_cod, tel, rol)
);
create index if not exists hist_telefonos_tel on public.hist_telefonos (tel);

create table if not exists public.hist_cargas (
  id bigserial primary key,
  fuente text not null references public.hist_fuentes(clave) on delete cascade,
  tipo text not null, archivo text, filas int, nuevos int,
  por uuid default auth.uid(), en timestamptz not null default now()
);

alter table public.hist_fuentes enable row level security;
alter table public.hist_clientes enable row level security;
alter table public.hist_prestamos enable row level security;
alter table public.hist_telefonos enable row level security;
alter table public.hist_cargas enable row level security;
-- Sin políticas: todo se lee y escribe por las funciones de abajo

create or replace function public.hist_norm(t text) returns text language sql immutable as $$
  select nullif(btrim(regexp_replace(lower(translate(coalesce(t, ''), 'ÁÉÍÓÚÜÑáéíóúüñ', 'AEIOUUNaeiouun')), '[^a-z0-9]+', ' ', 'g')), '')
$$;
-- Dos apellidos: los del campo apellidos si trae dos o más palabras; si no, los dos últimos del nombre cuando tiene 4 o más palabras
create or replace function public.hist_apellidos(p_nombre text, p_apellidos text) returns text language plpgsql immutable as $$
declare a text[]; n text[];
begin
  a := string_to_array(hist_norm(p_apellidos), ' ');
  if coalesce(array_length(a, 1), 0) >= 2 then return a[array_length(a, 1) - 1] || ' ' || a[array_length(a, 1)]; end if;
  if coalesce(array_length(a, 1), 0) = 1 then return null; end if;
  n := string_to_array(hist_norm(p_nombre), ' ');
  if coalesce(array_length(n, 1), 0) >= 4 then return n[array_length(n, 1) - 1] || ' ' || n[array_length(n, 1)]; end if;
  return null;
end $$;

create or replace function public._hist_es_admin() returns void language plpgsql stable security definer set search_path = public as $$
begin
  if coalesce(mi_rol(), '') <> 'admin' then raise exception 'Solo el administrador'; end if;
end $$;

-- Resumen para el módulo
create or replace function public.hist_resumen() returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  perform _hist_es_admin();
  return jsonb_build_object(
    'fuentes', coalesce((select jsonb_agg(jsonb_build_object(
        'clave', f.clave, 'nombre', f.nombre, 'formato', f.formato, 'mapeo', f.mapeo,
        'clientes', (select count(*) from hist_clientes c where c.fuente = f.clave),
        'prestamos', (select count(*) from hist_prestamos p where p.fuente = f.clave),
        'telefonos', (select count(distinct tel) from hist_telefonos t where t.fuente = f.clave),
        'arreglos', (select count(*) from hist_clientes c where c.fuente = f.clave and (c.arreglo or exists (select 1 from hist_prestamos p where p.fuente = c.fuente and p.cliente_cod = c.cod and p.arreglo))),
        'bloqueados', (select count(*) from hist_clientes c where c.fuente = f.clave and (c.bloqueado or c.incobrable)),
        'ultima', (select max(en) from hist_cargas k where k.fuente = f.clave)
      ) order by f.creado_en) from hist_fuentes f), '[]'::jsonb),
    'cargas', coalesce((select jsonb_agg(x order by x.en desc) from (
        select k.id, k.fuente, k.tipo, k.archivo, k.filas, k.nuevos, k.en, p.nombre as por
        from hist_cargas k left join perfiles p on p.id = k.por order by k.en desc limit 15) x), '[]'::jsonb));
end $$;

create or replace function public.hist_fuente_guardar(p_clave text, p_nombre text, p_formato text default 'generico', p_mapeo jsonb default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  perform _hist_es_admin();
  if coalesce(btrim(p_clave), '') = '' or coalesce(btrim(p_nombre), '') = '' then raise exception 'Falta el nombre del sistema'; end if;
  insert into hist_fuentes (clave, nombre, formato, mapeo) values (p_clave, btrim(p_nombre), coalesce(p_formato, 'generico'), coalesce(p_mapeo, '{}'::jsonb))
  on conflict (clave) do update set nombre = excluded.nombre,
    mapeo = case when p_mapeo is null then hist_fuentes.mapeo else hist_fuentes.mapeo || p_mapeo end;
end $$;

-- Borra los datos cargados de un sistema (p_todo = true borra también el sistema)
create or replace function public.hist_vaciar(p_fuente text, p_todo boolean default false) returns void language plpgsql security definer set search_path = public as $$
begin
  perform _hist_es_admin();
  delete from hist_telefonos where fuente = p_fuente;
  delete from hist_prestamos where fuente = p_fuente;
  delete from hist_clientes where fuente = p_fuente;
  if p_todo then delete from hist_fuentes where clave = p_fuente;
  else insert into hist_cargas (fuente, tipo, archivo, filas, nuevos) values (p_fuente, 'vaciado', null, 0, 0); end if;
end $$;

-- Carga un lote (hasta ~1000 filas ya normalizadas por la app).
-- p_tipo 'clientes': cada fila es un cliente. 'prestamos': cada fila es un préstamo y trae "cliente" con los datos del cliente.
-- Los teléfonos vienen en "tels": [{t:'94539441', rol:'cliente', quien:''}]
create or replace function public.hist_cargar(p_fuente text, p_tipo text, p_filas jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare n_nuevos int := 0; n_tot int := 0; cli jsonb;
begin
  perform _hist_es_admin();
  if not exists (select 1 from hist_fuentes where clave = p_fuente) then raise exception 'Sistema no registrado'; end if;
  if p_tipo not in ('clientes', 'prestamos') then raise exception 'Tipo de carga no válido'; end if;
  n_tot := jsonb_array_length(p_filas);

  -- Clientes (los de la hoja de clientes mandan; los que vienen dentro de un préstamo solo llenan lo vacío)
  with src as (
    select case when p_tipo = 'clientes' then e else e->'cliente' end as c from jsonb_array_elements(p_filas) e
  ), r as (
    select distinct on (c->>'cod')
      c->>'cod' cod, coalesce(nullif(btrim(c->>'nombre'), ''), '(sin nombre)') nombre, c->>'apellidos' apellidos,
      nullif(regexp_replace(coalesce(c->>'dni', ''), '\D', '', 'g'), '') dni, nullif(btrim(c->>'dni'), '') dni_txt,
      nullif(btrim(c->>'telefono'), '') telefono, nullif(btrim(c->>'direccion'), '') direccion, nullif(btrim(c->>'sector'), '') sector,
      nullif(btrim(c->>'ciudad'), '') ciudad, nullif(btrim(c->>'referencia'), '') referencia, nullif(btrim(c->>'nota'), '') nota,
      nullif(btrim(c->>'estado'), '') estado, nullif(btrim(c->>'modalidad'), '') modalidad, nullif(btrim(c->>'zona'), '') zona,
      nullif(btrim(c->>'ruta'), '') ruta, nullif(btrim(c->>'tipo_cliente'), '') tipo_cliente,
      nullif(c->>'limite', '')::numeric limite, nullif(c->>'fecha_reg', '')::date fecha_reg,
      coalesce((c->>'arreglo')::boolean, false) arreglo, coalesce((c->>'bloqueado')::boolean, false) bloqueado,
      coalesce((c->>'incobrable')::boolean, false) incobrable, coalesce(c->'extra', '{}'::jsonb) extra
    from src where c is not null and coalesce(c->>'cod', '') <> ''
  ), ins as (
    insert into hist_clientes as t (fuente, cod, nombre, nombre_n, apellidos_n, dni, dni_txt, telefono, direccion, sector, ciudad, referencia, nota,
      estado, modalidad, zona, ruta, tipo_cliente, limite, fecha_reg, arreglo, bloqueado, incobrable, extra)
    select p_fuente, cod, nombre, hist_norm(nombre), hist_apellidos(nombre, apellidos), dni, dni_txt, telefono, direccion, sector, ciudad, referencia, nota,
      estado, modalidad, zona, ruta, tipo_cliente, limite, fecha_reg, arreglo, bloqueado, incobrable, extra from r
    on conflict (fuente, cod) do update set
      nombre = case when p_tipo = 'clientes' or t.nombre = '(sin nombre)' then excluded.nombre else t.nombre end,
      nombre_n = case when p_tipo = 'clientes' or t.nombre = '(sin nombre)' then excluded.nombre_n else t.nombre_n end,
      apellidos_n = case when p_tipo = 'clientes' then coalesce(excluded.apellidos_n, t.apellidos_n) else coalesce(t.apellidos_n, excluded.apellidos_n) end,
      dni = case when p_tipo = 'clientes' then coalesce(excluded.dni, t.dni) else coalesce(t.dni, excluded.dni) end,
      dni_txt = case when p_tipo = 'clientes' then coalesce(excluded.dni_txt, t.dni_txt) else coalesce(t.dni_txt, excluded.dni_txt) end,
      telefono = case when p_tipo = 'clientes' then coalesce(excluded.telefono, t.telefono) else coalesce(t.telefono, excluded.telefono) end,
      direccion = case when p_tipo = 'clientes' then coalesce(excluded.direccion, t.direccion) else coalesce(t.direccion, excluded.direccion) end,
      sector = case when p_tipo = 'clientes' then coalesce(excluded.sector, t.sector) else coalesce(t.sector, excluded.sector) end,
      ciudad = case when p_tipo = 'clientes' then coalesce(excluded.ciudad, t.ciudad) else coalesce(t.ciudad, excluded.ciudad) end,
      referencia = case when p_tipo = 'clientes' then coalesce(excluded.referencia, t.referencia) else coalesce(t.referencia, excluded.referencia) end,
      nota = case when p_tipo = 'clientes' then coalesce(excluded.nota, t.nota) else t.nota end,
      estado = case when p_tipo = 'clientes' then coalesce(excluded.estado, t.estado) else t.estado end,
      modalidad = case when p_tipo = 'clientes' then coalesce(excluded.modalidad, t.modalidad) else coalesce(t.modalidad, excluded.modalidad) end,
      zona = case when p_tipo = 'clientes' then coalesce(excluded.zona, t.zona) else coalesce(t.zona, excluded.zona) end,
      ruta = case when p_tipo = 'clientes' then coalesce(excluded.ruta, t.ruta) else t.ruta end,
      tipo_cliente = case when p_tipo = 'clientes' then coalesce(excluded.tipo_cliente, t.tipo_cliente) else coalesce(t.tipo_cliente, excluded.tipo_cliente) end,
      limite = case when p_tipo = 'clientes' then coalesce(excluded.limite, t.limite) else coalesce(t.limite, excluded.limite) end,
      fecha_reg = coalesce(t.fecha_reg, excluded.fecha_reg),
      arreglo = t.arreglo or excluded.arreglo, bloqueado = t.bloqueado or excluded.bloqueado, incobrable = t.incobrable or excluded.incobrable,
      extra = case when p_tipo = 'clientes' then t.extra || excluded.extra else excluded.extra || t.extra end,
      actualizado_en = now()
    returning (xmax = 0) as nuevo
  ) select count(*) filter (where nuevo) into n_nuevos from ins;

  if p_tipo = 'prestamos' then
    with r as (
      select distinct on (e->>'cod') e from jsonb_array_elements(p_filas) e where coalesce(e->>'cod', '') <> ''
    ), ins as (
      insert into hist_prestamos as t (fuente, cod, cliente_cod, nombre, dni, fecha, monto, saldo, cuotas, modalidad, zona, nota, estado,
        ultimo_pago, dias_atraso, arreglo, refi, viene_de, cancelado, extra)
      select p_fuente, e->>'cod', nullif(e->>'cliente_cod', ''), nullif(btrim(e->>'nombre'), ''),
        nullif(regexp_replace(coalesce(e->>'dni', ''), '\D', '', 'g'), ''),
        nullif(e->>'fecha', '')::date, nullif(e->>'monto', '')::numeric, nullif(e->>'saldo', '')::numeric, nullif(e->>'cuotas', '')::numeric::int,
        nullif(btrim(e->>'modalidad'), ''), nullif(btrim(e->>'zona'), ''), nullif(btrim(e->>'nota'), ''), nullif(btrim(e->>'estado'), ''),
        nullif(e->>'ultimo_pago', '')::date, nullif(e->>'dias_atraso', '')::numeric::int,
        coalesce((e->>'arreglo')::boolean, false), coalesce((e->>'refi')::boolean, false), nullif(e->>'viene_de', ''),
        (e->>'cancelado')::boolean, coalesce(e->'extra', '{}'::jsonb)
      from r
      on conflict (fuente, cod) do update set cliente_cod = excluded.cliente_cod, nombre = excluded.nombre, dni = excluded.dni, fecha = excluded.fecha,
        monto = excluded.monto, saldo = excluded.saldo, cuotas = excluded.cuotas, modalidad = excluded.modalidad, zona = excluded.zona, nota = excluded.nota,
        estado = excluded.estado, ultimo_pago = excluded.ultimo_pago, dias_atraso = excluded.dias_atraso, arreglo = excluded.arreglo, refi = excluded.refi,
        viene_de = excluded.viene_de, cancelado = excluded.cancelado, extra = excluded.extra, actualizado_en = now()
      returning (xmax = 0) as nuevo
    ) select count(*) filter (where nuevo) into n_nuevos from ins;
  end if;

  -- Teléfonos (se suman; para quitarlos se vacía el sistema y se vuelve a cargar)
  insert into hist_telefonos (fuente, cliente_cod, tel, rol, quien)
  select distinct on (cc, x->>'t', coalesce(x->>'rol', 'cliente')) p_fuente, cc, x->>'t', coalesce(x->>'rol', 'cliente'), left(nullif(btrim(x->>'quien'), ''), 120)
  from (select case when p_tipo = 'clientes' then e->>'cod' else coalesce(e->>'cliente_cod', e->'cliente'->>'cod') end cc, e->'tels' tels
        from jsonb_array_elements(p_filas) e) s
  cross join lateral jsonb_array_elements(coalesce(s.tels, '[]'::jsonb)) x
  where s.cc is not null and (x->>'t') ~ '^[0-9]{8}$'
  on conflict do nothing;

  return jsonb_build_object('filas', n_tot, 'nuevos', n_nuevos);
end $$;

create or replace function public.hist_carga_fin(p_fuente text, p_tipo text, p_archivo text, p_filas int, p_nuevos int) returns void
language plpgsql security definer set search_path = public as $$
begin
  perform _hist_es_admin();
  insert into hist_cargas (fuente, tipo, archivo, filas, nuevos) values (p_fuente, p_tipo, left(p_archivo, 200), p_filas, p_nuevos);
end $$;

-- Busca un cliente en los sistemas anteriores por identidad, nombre completo, apellidos y teléfonos.
-- p_tels: [{t:'94539441', rol:'cliente'|'referencia'|'referente', quien:'...'}] (los de la solicitud)
create or replace function public.hist_buscar(p_dni text, p_nombre text, p_tels jsonb default '[]'::jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare d text := nullif(regexp_replace(coalesce(p_dni, ''), '\D', '', 'g'), ''); nn text := hist_norm(p_nombre);
  w text[]; ape text; res jsonb;
begin
  if coalesce(mi_rol(), '') not in ('admin', 'analista', 'asesor') then raise exception 'Sin permiso'; end if;
  if d is not null and length(d) < 8 then d := null; end if;
  if nn is not null and length(nn) < 8 then nn := null; end if;
  w := string_to_array(coalesce(nn, ''), ' ');
  if coalesce(array_length(w, 1), 0) >= 3 then ape := w[array_length(w, 1) - 1] || ' ' || w[array_length(w, 1)]; end if;

  with mios as (
    select distinct on (x->>'t', x->>'rol') x->>'t' t, coalesce(x->>'rol', 'cliente') rol, x->>'quien' quien
    from jsonb_array_elements(coalesce(p_tels, '[]'::jsonb)) x where (x->>'t') ~ '^[0-9]{8}$'
  ), th as (
    select h.fuente, h.cliente_cod, jsonb_agg(distinct jsonb_build_object('t', m.t, 'mi_rol', m.rol, 'mi_quien', m.quien, 'su_rol', h.rol, 'su_quien', h.quien)) hits,
      (select count(distinct h2.cliente_cod) from hist_telefonos h2 where h2.tel = min(h.tel)) compartido
    from mios m join hist_telefonos h on h.tel = m.t group by h.fuente, h.cliente_cod
  ), cand as (
    select c.*, (d is not null and c.dni = d) p_dni, (nn is not null and c.nombre_n = nn) p_nom,
      (ape is not null and c.apellidos_n = ape and not (nn is not null and c.nombre_n = nn)) p_ape, th.hits, th.compartido
    from hist_clientes c left join th on th.fuente = c.fuente and th.cliente_cod = c.cod
    where (d is not null and c.dni = d) or (nn is not null and c.nombre_n = nn) or (ape is not null and c.apellidos_n = ape) or th.cliente_cod is not null
  ), pr as (
    select k.fuente, k.cod,
      coalesce(jsonb_agg(jsonb_build_object('cod', p.cod, 'fecha', p.fecha, 'monto', p.monto, 'saldo', p.saldo, 'cuotas', p.cuotas, 'modalidad', p.modalidad,
        'nota', p.nota, 'arreglo', p.arreglo, 'refi', p.refi, 'viene_de', p.viene_de, 'ultimo_pago', p.ultimo_pago, 'dias_atraso', p.dias_atraso,
        'zona', p.zona, 'cancelado', p.cancelado) order by p.fecha desc nulls last) filter (where p.id is not null), '[]'::jsonb) lista,
      count(p.id) n, count(p.id) filter (where p.arreglo) n_arr, max(p.fecha) ultimo
    from cand k left join hist_prestamos p on p.fuente = k.fuente and p.cliente_cod = k.cod group by k.fuente, k.cod
  ), fin as (
    select k.*, pr.lista, pr.n, pr.n_arr, pr.ultimo, f.nombre fuente_nombre,
      case when k.p_dni then 1 when k.p_nom then 2 when k.hits is not null then 3 else 4 end fuerza,
      (k.arreglo or k.bloqueado or k.incobrable or pr.n_arr > 0) malo
    from cand k join pr on pr.fuente = k.fuente and pr.cod = k.cod join hist_fuentes f on f.clave = k.fuente
  ), sel as (
    select * from fin where fuerza < 4
    union all
    select * from (select * from fin where fuerza = 4 order by malo desc, ultimo desc nulls last limit 12) a
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'fuente', s.fuente, 'fuente_nombre', s.fuente_nombre, 'cod', s.cod, 'nombre', s.nombre, 'dni', s.dni_txt, 'telefono', s.telefono,
      'direccion', s.direccion, 'sector', s.sector, 'ciudad', s.ciudad, 'referencia', s.referencia, 'nota', s.nota, 'estado', s.estado,
      'modalidad', s.modalidad, 'zona', s.zona, 'ruta', s.ruta, 'tipo_cliente', s.tipo_cliente, 'limite', s.limite, 'fecha_reg', s.fecha_reg,
      'arreglo', s.arreglo or s.n_arr > 0, 'bloqueado', s.bloqueado, 'incobrable', s.incobrable, 'malo', s.malo,
      'por_dni', s.p_dni, 'por_nombre', s.p_nom, 'por_apellidos', s.p_ape, 'tels', s.hits, 'compartido', s.compartido,
      'prestamos', s.lista, 'n_prestamos', s.n, 'n_arreglos', s.n_arr, 'extra', s.extra
    ) order by s.fuerza, s.malo desc, s.ultimo desc nulls last), '[]'::jsonb) into res
  from sel s;
  return jsonb_build_object('clientes', res, 'fuentes', (select count(*) from hist_fuentes f where exists (select 1 from hist_clientes c where c.fuente = f.clave)));
end $$;

revoke all on function public.hist_resumen() from public, anon;
revoke all on function public.hist_fuente_guardar(text, text, text, jsonb) from public, anon;
revoke all on function public.hist_vaciar(text, boolean) from public, anon;
revoke all on function public.hist_cargar(text, text, jsonb) from public, anon;
revoke all on function public.hist_carga_fin(text, text, text, int, int) from public, anon;
revoke all on function public.hist_buscar(text, text, jsonb) from public, anon;
revoke all on function public._hist_es_admin() from public, anon;
grant execute on function public.hist_resumen(), public.hist_fuente_guardar(text, text, text, jsonb), public.hist_vaciar(text, boolean),
  public.hist_cargar(text, text, jsonb), public.hist_carga_fin(text, text, text, int, int), public.hist_buscar(text, text, jsonb) to authenticated;
