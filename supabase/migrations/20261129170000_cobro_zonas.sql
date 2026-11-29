-- Geocercas de cobro: zonas por ciudad y, dentro de cada ciudad, por sector.
-- Polígono guardado como arreglo jsonb de [lat, lng]; el conteo de clientes por zona se hace en la app.
create table if not exists public.cobro_zonas (
  id bigserial primary key,
  tipo text not null check (tipo in ('ciudad', 'sector')),
  nombre text not null,
  padre_id bigint references public.cobro_zonas(id) on delete cascade,
  poligono jsonb not null,
  color text,
  creado_por uuid references public.perfiles(id) default auth.uid(),
  actualizado_por uuid references public.perfiles(id) default auth.uid(),
  actualizado_en timestamptz not null default now(),
  check ((tipo = 'ciudad' and padre_id is null) or (tipo = 'sector' and padre_id is not null))
);
create unique index if not exists cobro_zonas_nombre_uq on public.cobro_zonas (coalesce(padre_id, 0), lower(nombre));
alter table public.cobro_zonas enable row level security;

create or replace function public.cobro_zona_guardar(p_id bigint, p_tipo text, p_nombre text, p_padre bigint, p_poligono jsonb, p_color text default null)
returns bigint language plpgsql security definer set search_path = public as $$
declare v_id bigint; n int; v_nombre text := nullif(trim(p_nombre), '');
begin
  if not tiene_rol('analista') then raise exception 'Solo el administrador o los analistas pueden dibujar zonas'; end if;
  if v_nombre is null then raise exception 'Escriba el nombre de la zona'; end if;
  if p_tipo not in ('ciudad', 'sector') then raise exception 'Tipo de zona no válido'; end if;
  if p_tipo = 'sector' and not exists (select 1 from cobro_zonas where id = p_padre and tipo = 'ciudad') then raise exception 'Elija la ciudad del sector'; end if;
  if jsonb_typeof(p_poligono) <> 'array' then raise exception 'Polígono no válido'; end if;
  n := jsonb_array_length(p_poligono);
  if n < 3 then raise exception 'La zona necesita al menos 3 puntos'; end if;
  if n > 400 then raise exception 'La zona tiene demasiados puntos (máximo 400)'; end if;
  if exists (select 1 from jsonb_array_elements(p_poligono) x
             where jsonb_typeof(x) <> 'array' or (x->>0)::double precision not between 12 and 17 or (x->>1)::double precision not between -90 and -83) then
    raise exception 'Hay puntos fuera de Honduras';
  end if;
  if exists (select 1 from cobro_zonas where id is distinct from p_id and coalesce(padre_id, 0) = coalesce(case when p_tipo = 'sector' then p_padre end, 0) and lower(nombre) = lower(v_nombre)) then
    raise exception 'Ya existe una zona con ese nombre';
  end if;
  if p_id is null then
    insert into cobro_zonas (tipo, nombre, padre_id, poligono, color)
    values (p_tipo, v_nombre, case when p_tipo = 'sector' then p_padre end, p_poligono, nullif(p_color, '')) returning id into v_id;
  else
    update cobro_zonas set nombre = v_nombre, padre_id = case when tipo = 'sector' then coalesce(p_padre, padre_id) end, poligono = p_poligono,
      color = coalesce(nullif(p_color, ''), color), actualizado_por = auth.uid(), actualizado_en = now()
    where id = p_id returning id into v_id;
    if v_id is null then raise exception 'Zona no encontrada'; end if;
  end if;
  return v_id;
end $$;

create or replace function public.cobro_zona_borrar(p_id bigint)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not tiene_rol('analista') then raise exception 'Solo el administrador o los analistas pueden borrar zonas'; end if;
  delete from cobro_zonas where id = p_id;
end $$;

create or replace function public.cobro_zonas_datos()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not (tiene_rol('asesor', 'analista') or _soy_gestor()) then raise exception 'Sin permiso'; end if;
  return jsonb_build_object(
    'editar', tiene_rol('analista'),
    'zonas', (select coalesce(jsonb_agg(jsonb_build_object('id', z.id, 'tipo', z.tipo, 'nombre', z.nombre, 'padre', z.padre_id, 'pol', z.poligono, 'color', z.color,
                'en', z.actualizado_en, 'por', (select nombre from perfiles where id = z.actualizado_por)) order by z.tipo, z.nombre), '[]') from cobro_zonas z));
end $$;

grant execute on function public.cobro_zona_guardar(bigint, text, text, bigint, jsonb, text) to authenticated;
grant execute on function public.cobro_zona_borrar(bigint) to authenticated;
grant execute on function public.cobro_zonas_datos() to authenticated;
revoke execute on function public.cobro_zona_guardar(bigint, text, text, bigint, jsonb, text) from anon;
revoke execute on function public.cobro_zona_borrar(bigint) from anon;
revoke execute on function public.cobro_zonas_datos() from anon;
