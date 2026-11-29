-- Rutas de cobro (29-nov-2026)
-- * Ubicación del cliente para cobro: domicilio y trabajo (ciudad, sector, colonia, dirección, coordenadas). Se guarda por
--   cliente (clave de nombre) y sobrevive a las cargas diarias. Si no hay una guardada se sugiere la de la solicitud o la de
--   la verificación (Somar autorizó que el gestor vea la ubicación de domicilio y trabajo de los clientes de su cartera;
--   sin horas ni recorrido del verificador). También se pueden poner a mano (copiadas del otro sistema).
-- * Ruta del día por gestor: paradas (cliente + domicilio o trabajo), orden, Llegué, visitado, no encontrado.
--   Registrar una gestión de visita (o después de Llegué) marca la parada como visitada.
-- * Recorrido GPS del gestor mientras la ruta está iniciada: solo lo ve quien puede ver GPS (admin o autorizado).

create table if not exists public.cobro_ubicaciones (
  id bigserial primary key,
  clave text not null,
  tipo text not null check (tipo in ('dom','trab')),
  ciudad text, sector text, colonia text, direccion text,
  lat double precision, lng double precision,
  fuente text,
  actualizado_por uuid references public.perfiles(id) default auth.uid(),
  actualizado_en timestamptz not null default now(),
  unique (clave, tipo)
);
alter table public.cobro_ubicaciones enable row level security;

create table if not exists public.cobro_rutas (
  id bigserial primary key,
  gestor_id uuid not null references public.perfiles(id),
  fecha date not null,
  iniciada_en timestamptz, terminada_en timestamptz,
  creada_en timestamptz not null default now(),
  unique (gestor_id, fecha)
);
create table if not exists public.cobro_ruta_paradas (
  id bigserial primary key,
  ruta_id bigint not null references public.cobro_rutas(id) on delete cascade,
  clave text not null, nombre text not null,
  tipo text not null check (tipo in ('dom','trab')),
  orden int not null default 0,
  estado text not null default 'pendiente' check (estado in ('pendiente','llegue','visitado','no_encontrado')),
  llegada_en timestamptz, llegada_lat double precision, llegada_lng double precision,
  gestion_id bigint references public.cobro_gestiones(id) on delete set null,
  cerrada_en timestamptz,
  agregada_en timestamptz not null default now(),
  unique (ruta_id, clave, tipo)
);
create table if not exists public.cobro_recorrido (
  id bigserial primary key,
  gestor_id uuid not null references public.perfiles(id),
  ruta_id bigint references public.cobro_rutas(id) on delete set null,
  en timestamptz not null,
  lat double precision not null, lng double precision not null, precision_m real
);
create index if not exists cobro_recorrido_idx on public.cobro_recorrido (gestor_id, en);
alter table public.cobro_rutas enable row level security;
alter table public.cobro_ruta_paradas enable row level security;
alter table public.cobro_recorrido enable row level security;

insert into public.parametros (clave, valor, descripcion) values
  ('cobro_ruta_dias_atraso', 30, 'Rutas: días de atraso desde los que se sugiere visitar a un cliente'),
  ('cobro_ruta_dias_sin_visita', 7, 'Rutas: no sugerir clientes visitados en estos últimos días')
on conflict (clave) do nothing;

-- Clientes que el usuario puede ver en cobro (último reporte de cuotas o lista de préstamos)
create or replace function public._cobro_claves_visibles()
returns table(clave text, nombre text, cartera_id smallint) language sql stable security definer set search_path = public as $$
  with cq as (select id from cobro_cargas c where exists (select 1 from cobro_cuotas q where q.carga_id = c.id) order by fecha desc limit 1)
  select q.clave, min(q.nombre), mode() within group (order by q.cartera_id)
  from cobro_cuotas q where q.carga_id = (select id from cq)
  group by q.clave
  having tiene_rol('asesor', 'analista') or mode() within group (order by q.cartera_id) = any(_mis_carteras())
$$;

-- ---------- Ubicación ----------
create or replace function public.cobro_ubicacion_guardar(p_clave text, p_tipo text, p_datos jsonb)
returns void language plpgsql security definer set search_path = public as $$
declare v_lat double precision := nullif(p_datos->>'lat', '')::double precision; v_lng double precision := nullif(p_datos->>'lng', '')::double precision;
begin
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  if p_tipo not in ('dom', 'trab') then raise exception 'Tipo no válido'; end if;
  if (v_lat is null) <> (v_lng is null) then raise exception 'Faltan las coordenadas completas (latitud y longitud)'; end if;
  if v_lat is not null and (v_lat not between 12 and 17 or v_lng not between -90 and -83) then raise exception 'Las coordenadas no son de Honduras'; end if;
  insert into cobro_ubicaciones (clave, tipo, ciudad, sector, colonia, direccion, lat, lng, fuente)
  values (p_clave, p_tipo, nullif(trim(p_datos->>'ciudad'), ''), nullif(trim(p_datos->>'sector'), ''), nullif(trim(p_datos->>'colonia'), ''),
          nullif(trim(p_datos->>'direccion'), ''), v_lat, v_lng, coalesce(nullif(p_datos->>'fuente', ''), 'manual'))
  on conflict (clave, tipo) do update set ciudad = excluded.ciudad, sector = excluded.sector, colonia = excluded.colonia, direccion = excluded.direccion,
    lat = excluded.lat, lng = excluded.lng, fuente = excluded.fuente, actualizado_por = auth.uid(), actualizado_en = now();
end $$;

-- ---------- Ruta ----------
create or replace function public._cobro_mi_ruta(p_crear boolean)
returns bigint language plpgsql security definer set search_path = public as $$
declare r bigint; hoy date := _cobro_hoy();
begin
  select id into r from cobro_rutas where gestor_id = auth.uid() and fecha = hoy;
  if r is null and p_crear then insert into cobro_rutas (gestor_id, fecha) values (auth.uid(), hoy) returning id into r; end if;
  return r;
end $$;

-- p_paradas: [{k, tipo}]
create or replace function public.cobro_ruta_agregar(p_paradas jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare r bigint; n int; mx int;
begin
  if not (_soy_gestor() or tiene_rol('asesor', 'analista')) then raise exception 'Sin permiso'; end if;
  r := _cobro_mi_ruta(true);
  select coalesce(max(orden), 0) into mx from cobro_ruta_paradas where ruta_id = r;
  insert into cobro_ruta_paradas (ruta_id, clave, nombre, tipo, orden)
  select r, v.clave, v.nombre, x->>'tipo', mx + row_number() over ()
  from jsonb_array_elements(p_paradas) x
  join _cobro_claves_visibles() v on v.clave = x->>'k'
  where x->>'tipo' in ('dom', 'trab')
  on conflict (ruta_id, clave, tipo) do nothing;
  get diagnostics n = row_count;
  return n;
end $$;

create or replace function public.cobro_ruta_parada(p_id bigint, p_accion text, p_lat double precision default null, p_lng double precision default null)
returns void language plpgsql security definer set search_path = public as $$
declare v cobro_ruta_paradas; g uuid;
begin
  select p.* into v from cobro_ruta_paradas p where p.id = p_id;
  select gestor_id into g from cobro_rutas where id = v.ruta_id;
  if v.id is null or g is distinct from auth.uid() then raise exception 'Parada no encontrada en su ruta'; end if;
  if p_accion = 'quitar' then delete from cobro_ruta_paradas where id = p_id;
  elsif p_accion = 'llegue' then update cobro_ruta_paradas set estado = 'llegue', llegada_en = now(), llegada_lat = p_lat, llegada_lng = p_lng where id = p_id;
  elsif p_accion in ('visitado', 'no_encontrado') then update cobro_ruta_paradas set estado = p_accion, cerrada_en = now(),
       llegada_en = coalesce(llegada_en, now()), llegada_lat = coalesce(llegada_lat, p_lat), llegada_lng = coalesce(llegada_lng, p_lng) where id = p_id;
  elsif p_accion = 'pendiente' then update cobro_ruta_paradas set estado = 'pendiente', cerrada_en = null where id = p_id;
  else raise exception 'Acción no válida'; end if;
end $$;

create or replace function public.cobro_ruta_ordenar(p_ids bigint[])
returns void language plpgsql security definer set search_path = public as $$
declare r bigint := _cobro_mi_ruta(false);
begin
  if r is null then return; end if;
  update cobro_ruta_paradas p set orden = x.o
  from unnest(p_ids) with ordinality x(id, o) where p.id = x.id and p.ruta_id = r;
end $$;

create or replace function public.cobro_ruta_iniciar(p_iniciar boolean)
returns void language plpgsql security definer set search_path = public as $$
declare r bigint := _cobro_mi_ruta(true);
begin
  if p_iniciar then update cobro_rutas set iniciada_en = coalesce(iniciada_en, now()), terminada_en = null where id = r;
  else update cobro_rutas set terminada_en = now() where id = r; end if;
end $$;

-- p_puntos: [{t: ISO, lat, lng, acc}]
create or replace function public.cobro_recorrido_guardar(p_puntos jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not (_soy_gestor() or tiene_rol('asesor', 'analista')) then raise exception 'Sin permiso'; end if;
  insert into cobro_recorrido (gestor_id, ruta_id, en, lat, lng, precision_m)
  select auth.uid(), _cobro_mi_ruta(false), (x->>'t')::timestamptz, (x->>'lat')::double precision, (x->>'lng')::double precision, nullif(x->>'acc', '')::real
  from jsonb_array_elements(p_puntos) x
  where (x->>'lat') is not null and (x->>'lng') is not null and (x->>'t')::timestamptz > now() - interval '1 day';
  get diagnostics n = row_count;
  return n;
end $$;

-- Una gestión de visita (o después de "Llegué") cierra la parada de hoy de ese cliente
create or replace function public._cobro_gestion_ruta()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  update cobro_ruta_paradas p set estado = 'visitado', gestion_id = new.id, cerrada_en = now(), llegada_en = coalesce(p.llegada_en, now())
  from cobro_rutas r
  where r.id = p.ruta_id and r.gestor_id = new.autor_id and r.fecha = (new.creado_en at time zone 'America/Tegucigalpa')::date
    and p.clave = new.clave and (p.estado = 'llegue' or (p.estado = 'pendiente' and new.canal = 'visita'));
  return new;
end $$;
drop trigger if exists cobro_gestiones_ruta on public.cobro_gestiones;
create trigger cobro_gestiones_ruta after insert on public.cobro_gestiones for each row execute function public._cobro_gestion_ruta();

-- ---------- Datos de rutas ----------
-- p_gestor: para supervisores, la ruta de ese gestor (null = la propia o resumen de todos)
create or replace function public.cobro_ruta_datos(p_gestor uuid default null, p_fecha date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare todos boolean := tiene_rol('asesor', 'analista'); quien uuid; f date := coalesce(p_fecha, _cobro_hoy()); r bigint;
  gps boolean := coalesce(puede_ver_gps(), false);
begin
  if not (todos or _soy_gestor()) then raise exception 'Sin permiso'; end if;
  quien := case when todos and p_gestor is not null then p_gestor else auth.uid() end;
  select id into r from cobro_rutas where gestor_id = quien and fecha = f;
  return (
    with vis as (select * from _cobro_claves_visibles()),
    sol as (  -- última solicitud de cada cliente visible
      select distinct on (k) k, s.id, s.dom_lat, s.dom_lng, s.dom_ciudad, s.dom_sector, s.dom_ref, s.trab_lat, s.trab_lng, s.trab_ciudad, s.trab_sector, s.trab_ref
      from (select _rf_key(nombre_cliente) k, * from solicitudes) s where s.k in (select clave from vis) order by k, s.creado_en desc
    ), ver as (  -- GPS de la verificación (al llegar o al completar)
      select distinct on (k, it) k, it, lat, lng from (
        select _rf_key(s.nombre_cliente) k, case when v.item = 'trabajo' then 'trab' else 'dom' end it,
               coalesce(v.llegada_lat, v.lat) lat, coalesce(v.llegada_lng, v.lng) lng, v.actualizado_en
        from verificacion_items v join solicitudes s on s.id = v.solicitud_id
        where v.item in ('domicilio', 'trabajo') and coalesce(v.llegada_lat, v.lat) is not null) z
      where k in (select clave from vis) order by k, it, actualizado_en desc
    ), ult_visita as (
      select clave, max(creado_en) en from cobro_gestiones where canal = 'visita' and clave in (select clave from vis) group by clave
    )
    select jsonb_build_object(
      'fecha', f, 'quien', quien, 'gps', gps,
      'params', jsonb_build_object('dias_atraso', coalesce((select valor from parametros where clave = 'cobro_ruta_dias_atraso'), 30),
                                   'dias_sin_visita', coalesce((select valor from parametros where clave = 'cobro_ruta_dias_sin_visita'), 7)),
      'ubic', (select coalesce(jsonb_agg(jsonb_build_object('k', v.clave, 't', t.tipo,
                  'u', (select jsonb_build_object('ciudad', u.ciudad, 'sector', u.sector, 'colonia', u.colonia, 'dir', u.direccion, 'lat', u.lat, 'lng', u.lng, 'fuente', u.fuente, 'en', u.actualizado_en)
                        from cobro_ubicaciones u where u.clave = v.clave and u.tipo = t.tipo),
                  's', (select jsonb_build_object('ciudad', case when t.tipo = 'dom' then sol.dom_ciudad else sol.trab_ciudad end,
                                                  'sector', case when t.tipo = 'dom' then sol.dom_sector else sol.trab_sector end,
                                                  'dir', case when t.tipo = 'dom' then sol.dom_ref else sol.trab_ref end,
                                                  'lat', coalesce(case when t.tipo = 'dom' then sol.dom_lat else sol.trab_lat end, ver.lat),
                                                  'lng', coalesce(case when t.tipo = 'dom' then sol.dom_lng else sol.trab_lng end, ver.lng),
                                                  'fuente', case when (case when t.tipo = 'dom' then sol.dom_lat else sol.trab_lat end) is not null then 'solicitud'
                                                                 when ver.lat is not null then 'verificacion' end)
                        from sol left join ver on ver.k = sol.k and ver.it = t.tipo where sol.k = v.clave),
                  'uv', (select en from ult_visita where ult_visita.clave = v.clave))), '[]')
               from vis v cross join (values ('dom'), ('trab')) t(tipo)),
      'ruta', case when r is null then null else (select jsonb_build_object('id', ru.id, 'iniciada', ru.iniciada_en, 'terminada', ru.terminada_en,
                 'paradas', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'k', p.clave, 'nombre', p.nombre, 'tipo', p.tipo, 'orden', p.orden, 'estado', p.estado,
                               'llegada', case when quien = auth.uid() or gps then p.llegada_en end, 'cerrada', p.cerrada_en) order by p.orden, p.id), '[]')
                             from cobro_ruta_paradas p where p.ruta_id = ru.id))
               from cobro_rutas ru where ru.id = r) end,
      'recorrido', case when gps then
                     (select coalesce(jsonb_agg(jsonb_build_array(lat, lng, en) order by en), '[]') from cobro_recorrido
                      where gestor_id = quien and (en at time zone 'America/Tegucigalpa')::date = f) end,
      'rutas_hoy', case when todos then (select coalesce(jsonb_agg(jsonb_build_object('gestor', g.id, 'nombre', g.nombre, 'iniciada', ru.iniciada_en, 'terminada', ru.terminada_en,
                     'total', (select count(*) from cobro_ruta_paradas p where p.ruta_id = ru.id),
                     'visitadas', (select count(*) from cobro_ruta_paradas p where p.ruta_id = ru.id and p.estado = 'visitado'),
                     'no_encontrados', (select count(*) from cobro_ruta_paradas p where p.ruta_id = ru.id and p.estado = 'no_encontrado')) order by g.nombre), '[]')
                   from perfiles g left join cobro_rutas ru on ru.gestor_id = g.id and ru.fecha = f where g.activo and g.rol = 'gestor') end,
      'lugares', (select coalesce(jsonb_agg(jsonb_build_object('c', ciudad, 's', sector, 'o', colonia) order by ciudad, sector, colonia), '[]') from lugares)
    ));
end $$;

grant execute on function public.cobro_ubicacion_guardar(text, text, jsonb) to authenticated;
grant execute on function public.cobro_ruta_agregar(jsonb) to authenticated;
grant execute on function public.cobro_ruta_parada(bigint, text, double precision, double precision) to authenticated;
grant execute on function public.cobro_ruta_ordenar(bigint[]) to authenticated;
grant execute on function public.cobro_ruta_iniciar(boolean) to authenticated;
grant execute on function public.cobro_recorrido_guardar(jsonb) to authenticated;
grant execute on function public.cobro_ruta_datos(uuid, date) to authenticated;
revoke execute on function public._cobro_claves_visibles() from anon;
