-- Módulo de cobro, fase 3 (28-nov-2026)
-- * Lo cobrado del ciclo se toma del reporte del sistema general (por usuario: intereses + mora cobrados, de los cuales mora,
--   capital cobrado). Antes se estimaba con el reporte de cuotas y no cuadraba: no ve los abonos a cuotas viejas hechos antes
--   de la primera carga ni la mora cobrada.
-- * Carteras que vengan en los archivos y no existan se crean solas (para asignarlas luego en Usuarios).
-- * Datos de supervisión en vivo: gestiones por hora, promesas incumplidas sin nueva gestión y promesas por gestor.

create table if not exists public.cobro_cobrado (
  id bigserial primary key,
  ciclo date not null,
  fecha date not null,
  gestor_id uuid not null references public.perfiles(id),
  usuario_txt text,
  interes_mora numeric not null default 0,
  mora numeric not null default 0,
  capital numeric not null default 0,
  cargado_por uuid references public.perfiles(id) default auth.uid(),
  cargado_en timestamptz not null default now(),
  unique (ciclo, gestor_id, fecha)
);
alter table public.cobro_cobrado enable row level security;

-- Guardar lo cobrado según el sistema general (analista, gerente, admin)
-- p_filas: [{g: uuid del gestor, u: nombre como sale en el sistema, im, mora, cap}]
create or replace function public.cobro_cobrado_guardar(p_filas jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare hoy date := _cobro_hoy(); n int;
begin
  if not tiene_rol('analista') then raise exception 'Solo el analista, el gerente o el administrador registran lo cobrado'; end if;
  if jsonb_typeof(p_filas) <> 'array' or jsonb_array_length(p_filas) = 0 then raise exception 'No hay datos de cobrado'; end if;
  insert into cobro_cobrado (ciclo, fecha, gestor_id, usuario_txt, interes_mora, mora, capital)
  select _cobro_ciclo(hoy), hoy, (x->>'g')::uuid, nullif(trim(x->>'u'), ''),
         coalesce((x->>'im')::numeric, 0), coalesce((x->>'mora')::numeric, 0), coalesce((x->>'cap')::numeric, 0)
  from jsonb_array_elements(p_filas) x
  where (x->>'g') ~ '^[0-9a-f-]{36}$' and exists (select 1 from perfiles p where p.id = (x->>'g')::uuid and p.rol = 'gestor')
  on conflict (ciclo, gestor_id, fecha) do update set usuario_txt = excluded.usuario_txt, interes_mora = excluded.interes_mora,
     mora = excluded.mora, capital = excluded.capital, cargado_por = auth.uid(), cargado_en = now();
  get diagnostics n = row_count;
  if n = 0 then raise exception 'No se reconoció ningún gestor'; end if;
  return n;
end $$;

-- Crea las carteras que vengan en los archivos y no existan (devuelve las creadas)
create or replace function public.cobro_carteras_asegurar(p_nombres text[])
returns text[] language plpgsql security definer set search_path = public as $$
declare v text; nuevas text[] := '{}';
begin
  if not _cobro_puede_cargar() then raise exception 'Sin permiso'; end if;
  foreach v in array coalesce(p_nombres, '{}') loop
    v := nullif(trim(v), '');
    if v is not null and not exists (select 1 from carteras where lower(nombre) = lower(v)) then
      insert into carteras (id, nombre, orden)
      values ((select coalesce(max(id), 0) + 1 from carteras), v, (select coalesce(max(orden), 0) + 1 from carteras));
      nuevas := nuevas || v;
    end if;
  end loop;
  return nuevas;
end $$;

-- Datos extra: cobrado del sistema por gestor (con su meta), supervisión en vivo
create or replace function public.cobro_extra()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare todos boolean := tiene_rol('asesor', 'analista'); mis smallint[] := '{}';
  hoy date := _cobro_hoy(); v_ciclo date := _cobro_ciclo(_cobro_hoy()); cm bigint;
begin
  if not todos then
    if not _soy_gestor() then raise exception 'Sin permiso'; end if;
    mis := _mis_carteras();
  end if;
  select id into cm from cobro_cargas c where exists (select 1 from cobro_meta_cuotas q where q.carga_id = c.id and q.ciclo = v_ciclo) order by fecha desc limit 1;
  return jsonb_build_object(
    -- Todos los gestores (para la posición del equipo): meta de sus carteras y lo cobrado según el sistema
    'cobrado', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'nombre', g.nombre, 'carteras', g.carteras,
                  'meta', (select round(sum(interes), 2) from cobro_meta_cuotas m where m.carga_id = cm and m.cartera_id = any(g.carteras)),
                  'fecha', c.fecha, 'im', c.interes_mora, 'mora', c.mora, 'cap', c.capital, 'usuario', c.usuario_txt) order by g.nombre), '[]')
                from perfiles g
                left join lateral (select * from cobro_cobrado x where x.gestor_id = g.id and x.ciclo = v_ciclo order by x.fecha desc limit 1) c on true
                where g.activo and g.rol = 'gestor'),
    'horas', (select coalesce(jsonb_agg(jsonb_build_object('a', autor_id, 'h', h, 'n', n)), '[]')
              from (select autor_id, extract(hour from creado_en at time zone 'America/Tegucigalpa')::int h, count(*) n
                    from cobro_gestiones where (creado_en at time zone 'America/Tegucigalpa')::date = hoy and (todos or autor_id = auth.uid())
                    group by 1, 2) z),
    'prom', (select coalesce(jsonb_agg(jsonb_build_object('a', autor_id, 'cum', cum, 'inc', inc, 'hoy_n', hn, 'hoy_m', hm)), '[]')
             from (select autor_id,
                          count(*) filter (where estado = 'cumplida' and cerrada_en >= now() - interval '7 days') cum,
                          count(*) filter (where estado = 'incumplida' and cerrada_en >= now() - interval '7 days') inc,
                          count(*) filter (where (creado_en at time zone 'America/Tegucigalpa')::date = hoy) hn,
                          coalesce(sum(monto) filter (where (creado_en at time zone 'America/Tegucigalpa')::date = hoy), 0) hm
                   from cobro_promesas where (todos or cartera_id = any(mis)) group by 1) z),
    -- Promesas incumplidas en los últimos 3 días sin una gestión después
    'incumplidas', (select coalesce(jsonb_agg(jsonb_build_object('k', p.clave, 'nombre', p.nombre, 'cartera_id', p.cartera_id, 'monto', p.monto,
                       'fecha', p.fecha, 'en', p.cerrada_en, 'autor', (select nombre from perfiles where id = p.autor_id)) order by p.monto desc), '[]')
                    from cobro_promesas p
                    where p.estado = 'incumplida' and p.cerrada_en >= now() - interval '3 days' and (todos or p.cartera_id = any(mis))
                      and not exists (select 1 from cobro_gestiones g where g.clave = p.clave and g.creado_en > p.cerrada_en)
                      and not exists (select 1 from cobro_promesas q where q.clave = p.clave and q.estado = 'pendiente'))
  );
end $$;

grant execute on function public.cobro_cobrado_guardar(jsonb) to authenticated;
grant execute on function public.cobro_carteras_asegurar(text[]) to authenticated;
grant execute on function public.cobro_extra() to authenticated;
