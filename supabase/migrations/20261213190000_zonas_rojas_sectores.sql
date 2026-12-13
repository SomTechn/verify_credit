-- Mapa por sectores para cobro y créditos
-- 1) Nivel de cada zona: normal, precaución o roja (sin cobertura para clientes nuevos), con motivo, nota y fecha para revisarla.
-- 2) Zonas marcadas (tipo 'area'): un polígono libre, aparte de ciudades y sectores, solo para marcar riesgo.
-- 3) Sectores asignados a cada gestor de calle.
-- 4) Solicitudes por zona (créditos) y aviso en la solicitud cuando el domicilio cae en una zona con riesgo.
-- 5) Una solicitud de cliente nuevo con el domicilio en zona roja no avanza sin excepción del administrador.
-- Criterio: el nivel se pone por razones de operación (seguridad del personal, cobro, acceso), nunca por características de las personas.

alter table cobro_zonas add column if not exists nivel text not null default 'normal',
  add column if not exists nivel_motivo text,
  add column if not exists nivel_nota text,
  add column if not exists nivel_revisar date,
  add column if not exists nivel_por uuid references perfiles(id),
  add column if not exists nivel_en timestamptz;
alter table cobro_zonas drop constraint if exists cobro_zonas_nivel_check;
alter table cobro_zonas add constraint cobro_zonas_nivel_check check (nivel in ('normal', 'precaucion', 'roja'));
alter table cobro_zonas drop constraint if exists cobro_zonas_nivel_motivo_check;
alter table cobro_zonas add constraint cobro_zonas_nivel_motivo_check check (nivel_motivo is null or nivel_motivo in ('inseguridad', 'cobro', 'acceso', 'otro'));
alter table cobro_zonas drop constraint if exists cobro_zonas_tipo_check;
alter table cobro_zonas add constraint cobro_zonas_tipo_check check (tipo in ('ciudad', 'sector', 'area'));
alter table cobro_zonas drop constraint if exists cobro_zonas_check;
alter table cobro_zonas add constraint cobro_zonas_check check ((tipo = 'ciudad' and padre_id is null) or (tipo = 'sector' and padre_id is not null) or tipo = 'area');

-- Historial de cambios de nivel (quién, cuándo y por qué)
create table if not exists cobro_zona_niveles (
  id bigserial primary key,
  zona_id bigint not null references cobro_zonas(id) on delete cascade,
  nivel text not null,
  motivo text,
  nota text,
  revisar date,
  por uuid references perfiles(id) default auth.uid(),
  en timestamptz not null default now()
);
alter table cobro_zona_niveles enable row level security;

-- Sectores asignados a cada gestor de calle
create table if not exists cobro_zona_gestores (
  zona_id bigint not null references cobro_zonas(id) on delete cascade,
  gestor_id uuid not null references perfiles(id) on delete cascade,
  asignado_por uuid references perfiles(id) default auth.uid(),
  asignado_en timestamptz not null default now(),
  primary key (zona_id, gestor_id)
);
alter table cobro_zona_gestores enable row level security;

-- Excepción por solicitud (zona roja), con nota
alter table solicitudes add column if not exists zona_excepcion jsonb;

-- Punto dentro de polígono [[lat, lng], ...] (rayo, igual que en la app)
create or replace function _zona_pip(p_lat double precision, p_lng double precision, p_pol jsonb)
returns boolean language plpgsql immutable set search_path to 'public' as $$
declare n int; i int; j int; yi float8; xi float8; yj float8; xj float8; d boolean := false;
begin
  if p_lat is null or p_lng is null or p_pol is null or jsonb_typeof(p_pol) <> 'array' then return false; end if;
  n := jsonb_array_length(p_pol);
  if n < 3 then return false; end if;
  j := n - 1;
  for i in 0..n - 1 loop
    yi := (p_pol->i->>0)::float8; xi := (p_pol->i->>1)::float8; yj := (p_pol->j->>0)::float8; xj := (p_pol->j->>1)::float8;
    if (yi > p_lat) <> (yj > p_lat) and p_lng < (xj - xi) * (p_lat - yi) / (yj - yi) + xi then d := not d; end if;
    j := i;
  end loop;
  return d;
end $$;

-- La zona con riesgo más alta que cubre un punto (roja antes que precaución; la más pequeña primero)
create or replace function _zona_riesgo_de(p_lat double precision, p_lng double precision)
returns jsonb language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object('id', z.id, 'nombre', z.nombre, 'tipo', z.tipo, 'nivel', z.nivel, 'motivo', z.nivel_motivo, 'nota', z.nivel_nota)
  from cobro_zonas z
  where z.nivel <> 'normal' and _zona_pip(p_lat, p_lng, z.poligono)
  order by (z.nivel = 'roja') desc, case z.tipo when 'area' then 0 when 'sector' then 1 else 2 end, z.id
  limit 1
$$;

-- Punto del domicilio de una solicitud: el de la solicitud; si no tiene, el que tomó el verificador en el domicilio (respeta lo que el usuario puede ver)
create or replace function _sol_punto_dom(p_id bigint)
returns table (lat double precision, lng double precision, fuente text) language sql stable security invoker set search_path to 'public' as $$
  select s.dom_lat, s.dom_lng, 'solicitud'::text from solicitudes s where s.id = p_id and s.dom_lat is not null and s.dom_lng is not null
  union all
  select coalesce(v.llegada_lat, v.lat), coalesce(v.llegada_lng, v.lng), 'verificacion'::text
  from verificacion_items v where v.solicitud_id = p_id and v.item = 'domicilio' and coalesce(v.llegada_lat, v.lat) is not null
$$;

-- Guardar zona: ahora también acepta zonas marcadas ('area'), con ciudad opcional
create or replace function cobro_zona_guardar(p_id bigint, p_tipo text, p_nombre text, p_padre bigint, p_poligono jsonb, p_color text default null)
returns bigint language plpgsql security definer set search_path to 'public' as $$
declare v_id bigint; n int; v_nombre text := nullif(trim(p_nombre), ''); v_padre bigint;
begin
  if not _cobro_sup() then raise exception 'Solo el administrador o los analistas pueden dibujar zonas'; end if;
  if v_nombre is null then raise exception 'Escriba el nombre de la zona'; end if;
  if p_tipo not in ('ciudad', 'sector', 'area') then raise exception 'Tipo de zona no válido'; end if;
  v_padre := case when p_tipo in ('sector', 'area') then p_padre end;
  if p_tipo = 'sector' and not exists (select 1 from cobro_zonas where id = v_padre and tipo = 'ciudad') then raise exception 'Elija la ciudad del sector'; end if;
  if p_tipo = 'area' and v_padre is not null and not exists (select 1 from cobro_zonas where id = v_padre and tipo = 'ciudad') then raise exception 'Ciudad no válida'; end if;
  if jsonb_typeof(p_poligono) <> 'array' then raise exception 'Polígono no válido'; end if;
  n := jsonb_array_length(p_poligono);
  if n < 3 then raise exception 'La zona necesita al menos 3 puntos'; end if;
  if n > 400 then raise exception 'La zona tiene demasiados puntos (máximo 400)'; end if;
  if exists (select 1 from jsonb_array_elements(p_poligono) x
             where jsonb_typeof(x) <> 'array' or (x->>0)::double precision not between 12 and 17 or (x->>1)::double precision not between -90 and -83) then
    raise exception 'Hay puntos fuera de Honduras';
  end if;
  if exists (select 1 from cobro_zonas where id is distinct from p_id and tipo = p_tipo and coalesce(padre_id, 0) = coalesce(v_padre, 0) and lower(nombre) = lower(v_nombre)) then
    raise exception 'Ya existe una zona con ese nombre';
  end if;
  if p_id is null then
    insert into cobro_zonas (tipo, nombre, padre_id, poligono, color)
    values (p_tipo, v_nombre, v_padre, p_poligono, nullif(p_color, '')) returning id into v_id;
  else
    update cobro_zonas set nombre = v_nombre,
      padre_id = case when tipo = 'sector' then coalesce(v_padre, padre_id) when tipo = 'area' then v_padre end,
      poligono = p_poligono, color = coalesce(nullif(p_color, ''), color), actualizado_por = auth.uid(), actualizado_en = now()
    where id = p_id returning id into v_id;
    if v_id is null then raise exception 'Zona no encontrada'; end if;
  end if;
  return v_id;
end $$;

-- Nivel de una zona: solo el administrador
create or replace function cobro_zona_nivel(p_id bigint, p_nivel text, p_motivo text default null, p_nota text default null, p_revisar date default null)
returns void language plpgsql security definer set search_path to 'public' as $$
declare v_nota text := nullif(trim(coalesce(p_nota, '')), '');
begin
  if not tiene_rol('admin') then raise exception 'Solo el administrador puede marcar zonas con riesgo'; end if;
  if p_nivel not in ('normal', 'precaucion', 'roja') then raise exception 'Nivel no válido'; end if;
  if p_nivel <> 'normal' and coalesce(p_motivo, '') not in ('inseguridad', 'cobro', 'acceso', 'otro') then raise exception 'Elija el motivo'; end if;
  if p_nivel <> 'normal' and p_motivo = 'otro' and v_nota is null then raise exception 'Escriba el motivo en la nota'; end if;
  update cobro_zonas set nivel = p_nivel,
    nivel_motivo = case when p_nivel = 'normal' then null else p_motivo end,
    nivel_nota = case when p_nivel = 'normal' then null else v_nota end,
    nivel_revisar = case when p_nivel = 'normal' then null else p_revisar end,
    nivel_por = auth.uid(), nivel_en = now()
  where id = p_id;
  if not found then raise exception 'Zona no encontrada'; end if;
  insert into cobro_zona_niveles (zona_id, nivel, motivo, nota, revisar)
  values (p_id, p_nivel, case when p_nivel <> 'normal' then p_motivo end, v_nota, p_revisar);
end $$;

-- Gestores asignados a una zona
create or replace function cobro_zona_gestores_guardar(p_zona bigint, p_gestores uuid[])
returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if not _cobro_sup() then raise exception 'Solo el administrador o los analistas pueden asignar sectores'; end if;
  if not exists (select 1 from cobro_zonas where id = p_zona and tipo <> 'area') then raise exception 'Zona no encontrada'; end if;
  delete from cobro_zona_gestores where zona_id = p_zona and gestor_id <> all (coalesce(p_gestores, '{}'));
  insert into cobro_zona_gestores (zona_id, gestor_id)
  select p_zona, g from unnest(coalesce(p_gestores, '{}')) g
  where exists (select 1 from perfiles p where p.id = g and p.activo)
  on conflict do nothing;
end $$;

-- Datos de zonas: ahora con nivel, gestores asignados y la lista de gestores para asignar
create or replace function cobro_zonas_datos()
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare v_ed boolean := _cobro_sup();
begin
  if not (_cobro_todo() or _soy_gestor()) then raise exception 'Sin permiso'; end if;
  return jsonb_build_object(
    'editar', v_ed,
    'nivel_editar', tiene_rol('admin'),
    'yo', auth.uid(),
    'zonas', (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'tipo', z.tipo, 'nombre', z.nombre, 'padre', z.padre_id, 'pol', z.poligono, 'color', z.color,
                'en', z.actualizado_en, 'por', (select nombre from perfiles where id = z.actualizado_por),
                'nivel', z.nivel, 'motivo', z.nivel_motivo, 'nota', z.nivel_nota, 'revisar', z.nivel_revisar,
                'nivel_en', z.nivel_en, 'nivel_por', (select nombre from perfiles where id = z.nivel_por),
                'gestores', (select coalesce(jsonb_agg(g.gestor_id), '[]') from cobro_zona_gestores g where g.zona_id = z.id)) order by z.tipo, z.nombre), '[]') from cobro_zonas z),
    'gestores', case when v_ed then (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre) order by p.nombre), '[]')
                  from perfiles p where p.activo and (p.rol = 'gestor' or 'presencial' = any (coalesce(p.roles_extra, '{}')))) end);
end $$;

-- Solicitudes abiertas cuyo domicilio cae en una zona con riesgo (respeta lo que cada usuario puede ver)
create or replace function solicitudes_zona_riesgo()
returns jsonb language sql stable security invoker set search_path to 'public' as $$
  select coalesce(jsonb_agg(x), '[]') from (
    select s.id, z.zona, p.fuente, s.zona_excepcion as exc
    from solicitudes s
    cross join lateral (select * from _sol_punto_dom(s.id) limit 1) p
    cross join lateral (select _zona_riesgo_de(p.lat, p.lng) as zona) z
    where s.estado in ('borrador', 'en_analisis', 'aprobada', 'por_verificar', 'desembolso_pendiente') and z.zona is not null
  ) x
$$;

-- Solicitudes por zona para la vista Créditos (puntos; la app los cuenta por sector)
create or replace function zonas_creditos(p_dias int default 180)
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
begin
  if not (_cobro_sup() or tiene_rol('analista')) then raise exception 'Sin permiso'; end if;
  return (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'e', s.estado, 't', s.tipo, 'm', coalesce(s.monto_aprobado, s.monto_solicitado),
            'en', s.creado_en, 'col', s.fecha_colocacion, 'k', _rf_key(s.nombre_cliente), 'lat', p.lat, 'lng', p.lng, 'f', p.fuente)), '[]')
    from solicitudes s
    cross join lateral (select * from _sol_punto_dom(s.id) limit 1) p
    where s.creado_en >= now() - make_interval(days => greatest(1, least(coalesce(p_dias, 180), 730))));
end $$;

-- Excepción de zona roja para una solicitud: solo el administrador, con nota
create or replace function solicitud_zona_excepcion(p_id bigint, p_nota text)
returns void language plpgsql security definer set search_path to 'public' as $$
declare v_nota text := nullif(trim(coalesce(p_nota, '')), ''); s solicitudes;
begin
  if not tiene_rol('admin') then raise exception 'Solo el administrador puede dar la excepción'; end if;
  if v_nota is null then raise exception 'Escriba por qué se hace la excepción'; end if;
  select * into s from solicitudes where id = p_id;
  if s.id is null then raise exception 'Solicitud no encontrada'; end if;
  update solicitudes set zona_excepcion = jsonb_build_object('nota', v_nota, 'por', auth.uid(),
    'por_nombre', (select nombre from perfiles where id = auth.uid()), 'en', now()) where id = p_id;
  perform _evento(p_id, 'zona_excepcion', s.estado, s.estado, 'Excepción de zona roja: ' || v_nota);
end $$;

-- Un cliente nuevo con el domicilio en zona roja no avanza (aprobar, verificar, desembolsar) sin excepción
create or replace function _tg_zona_roja_nuevos()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare z jsonb;
begin
  if new.estado is distinct from old.estado and new.estado in ('aprobada', 'por_verificar', 'desembolso_pendiente')
     and new.tipo = 'nuevo' and new.zona_excepcion is null then
    -- el punto de la solicitud se lee de NEW (la fila aún no está guardada)
    z := _zona_riesgo_de(new.dom_lat, new.dom_lng);
    if coalesce(z->>'nivel', '') <> 'roja' then
      select _zona_riesgo_de(coalesce(v.llegada_lat, v.lat), coalesce(v.llegada_lng, v.lng)) into z
      from verificacion_items v where v.solicitud_id = new.id and v.item = 'domicilio' and coalesce(v.llegada_lat, v.lat) is not null
      order by v.id limit 1;
    end if;
    if z->>'nivel' = 'roja' then
      raise exception 'El domicilio está en %, una zona roja: por ahora no se dan créditos nuevos ahí. Deniegue la solicitud o pida la excepción al administrador.', z->>'nombre';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists zona_roja_nuevos on solicitudes;
create trigger zona_roja_nuevos before update of estado on solicitudes for each row execute function _tg_zona_roja_nuevos();

revoke all on function _zona_riesgo_de(double precision, double precision) from public, anon;
grant execute on function _zona_riesgo_de(double precision, double precision) to authenticated;
revoke all on function _sol_punto_dom(bigint) from public, anon;
grant execute on function _sol_punto_dom(bigint) to authenticated;
revoke all on function zonas_creditos(int) from public, anon;
grant execute on function zonas_creditos(int) to authenticated;
revoke all on function solicitudes_zona_riesgo() from public, anon;
grant execute on function solicitudes_zona_riesgo() to authenticated;
revoke all on function cobro_zona_nivel(bigint, text, text, text, date) from public, anon;
grant execute on function cobro_zona_nivel(bigint, text, text, text, date) to authenticated;
revoke all on function cobro_zona_gestores_guardar(bigint, uuid[]) from public, anon;
grant execute on function cobro_zona_gestores_guardar(bigint, uuid[]) to authenticated;
revoke all on function solicitud_zona_excepcion(bigint, text) from public, anon;
grant execute on function solicitud_zona_excepcion(bigint, text) to authenticated;
