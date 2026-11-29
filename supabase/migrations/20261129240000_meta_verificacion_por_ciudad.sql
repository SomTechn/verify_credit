-- Meta de verificación por ciudad (pedido de Somar 29-nov): tiempo total del paso Verificación (domicilio y trabajo).
-- San Pedro Sula 1 h 20 min, Villanueva 2 h 20 min, Choloma 1 h 30 min. Clave meta_verif_<ciudad sin tildes>_min;
-- el nombre de la ciudad va en la descripción ("… en <Ciudad>"). Si el domicilio y el trabajo están en ciudades distintas
-- se usa la meta más alta; sin ciudad o en otra ciudad se usa la meta general del paso (meta_paso_por_verificar_min).
create or replace function public.slug_ciudad(t text) returns text language sql immutable as $$
  select nullif(trim(both '_' from regexp_replace(translate(lower(trim(coalesce(t, ''))), 'áéíóúüñ', 'aeiouun'), '[^a-z0-9]+', '_', 'g')), '')
$$;

insert into public.parametros (clave, valor, descripcion) values
  ('meta_verif_san_pedro_sula_min', 80, 'Meta de minutos hábiles de verificación (domicilio y trabajo) en San Pedro Sula'),
  ('meta_verif_villanueva_min', 140, 'Meta de minutos hábiles de verificación (domicilio y trabajo) en Villanueva'),
  ('meta_verif_choloma_min', 90, 'Meta de minutos hábiles de verificación (domicilio y trabajo) en Choloma')
on conflict (clave) do nothing;
update public.parametros set descripcion = 'Meta de minutos hábiles del paso Verificación cuando la ciudad no tiene meta propia o no se sabe'
 where clave = 'meta_paso_por_verificar_min';

-- Meta del paso para una solicitud (en segundos): en Verificación, según la ciudad del domicilio y del trabajo
create or replace function public.meta_sol_paso_seg(s public.solicitudes, p_estado text) returns numeric
 language sql stable security definer set search_path to 'public' as $$
  select case when p_estado = 'por_verificar' then coalesce(
      (select max(p('meta_verif_' || c || '_min')) * 60 from unnest(array[
         slug_ciudad(coalesce(s.datos_cliente->'hoja'->'dom'->>'ciudad', s.dom_ciudad)),
         slug_ciudad(coalesce(s.datos_cliente->'hoja'->'trab'->>'ciudad', s.trab_ciudad))]) c where c is not null),
      meta_paso_seg(p_estado))
    else meta_paso_seg(p_estado) end
$$;

-- Guardar o quitar la meta de verificación de una ciudad (solo admin)
create or replace function public.meta_verif_ciudad_guardar(p_ciudad text, p_min numeric, p_borrar boolean default false)
 returns void language plpgsql security definer set search_path to 'public' as $$
declare k text := 'meta_verif_' || slug_ciudad(p_ciudad) || '_min';
begin
  if coalesce(mi_rol(),'') <> 'admin' then raise exception 'Solo admin'; end if;
  if slug_ciudad(p_ciudad) is null then raise exception 'Escriba la ciudad'; end if;
  if p_borrar then delete from parametros where clave = k; return; end if;
  if p_min is null or p_min <= 0 then raise exception 'Escriba los minutos de la meta'; end if;
  insert into parametros (clave, valor, descripcion)
  values (k, p_min, 'Meta de minutos hábiles de verificación (domicilio y trabajo) en ' || initcap(trim(p_ciudad)))
  on conflict (clave) do update set valor = excluded.valor;
end $$;
revoke all on function public.meta_verif_ciudad_guardar(text, numeric, boolean) from public, anon;
grant execute on function public.meta_verif_ciudad_guardar(text, numeric, boolean) to authenticated;

-- Reporte de tiempos: la meta de cada movimiento es la de su paso (en Verificación, la de la ciudad)
create or replace function public.reporte_tiempos(p_desde date, p_hasta date)
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare d0 timestamptz; d1 timestamptz; r jsonb;
  pasos text[] := array['borrador','cola_analisis','en_analisis','aprobada','por_verificar','desembolso_pendiente'];
begin
  if mi_rol() is null then raise exception 'Sin permiso'; end if;
  d0 := (p_desde::timestamp) at time zone 'America/Tegucigalpa';
  d1 := ((p_hasta + 1)::timestamp) at time zone 'America/Tegucigalpa';
  with ev as (
    select e.*, s.asesor_id, s.verificador_id, s.nombre_cliente, s.codigo, meta_sol_paso_seg(s, e.de_estado) meta
    from eventos e join sol_credito() s on s.id = e.solicitud_id
    where e.creado_en >= d0 and e.creado_en < d1 and e.de_estado = any(pasos)
      and e.a_estado is not null and e.a_estado <> e.de_estado and e.duracion_habil_seg is not null
      and not coalesce(s.importado, false)
  ),
  esp as (
    select w.*, espera_quien(w.categoria) quien,
      coalesce(w.habil_seg, segundos_habiles(w.desde, now()), 0) hs
    from esperas w where w.desde >= d0 and w.desde < d1
  ),
  ver as (
    select v.*, least(greatest(coalesce(v.t_asig0, v.t0), v.t0), v.t1) t_asig,
      least(greatest(coalesce(v.t_vis0, v.t1), v.t0), v.t1) t_vis
    from (
      select e.solicitud_id, e.verificador_id, e.creado_en t1,
        e.creado_en - make_interval(secs => e.duracion_seg) t0,
        (select min(x.creado_en) from eventos x where x.solicitud_id = e.solicitud_id and x.accion = 'verificador_asignado'
            and coalesce(x.nota,'') <> 'Sin asignar' and x.creado_en <= e.creado_en
            and x.creado_en >= e.creado_en - make_interval(secs => e.duracion_seg)
            and not exists (select 1 from eventos y where y.solicitud_id = e.solicitud_id and y.accion = 'verificador_asignado'
              and coalesce(y.nota,'') <> 'Sin asignar' and y.creado_en < e.creado_en - make_interval(secs => e.duracion_seg))) t_asig0,
        (select min(vi.creado_en) from visitas vi where vi.solicitud_id = e.solicitud_id and vi.creado_en <= e.creado_en
            and vi.creado_en >= e.creado_en - make_interval(secs => e.duracion_seg)) t_vis0
      from ev e where e.de_estado = 'por_verificar' and e.a_estado in ('desembolsada','desembolso_pendiente','rechazada_verificacion') and e.duracion_seg is not null
    ) v
  ),
  ver2 as (
    select solicitud_id, verificador_id,
      coalesce(segundos_habiles(t0, t_asig), 0) s_asig,
      coalesce(segundos_habiles(least(t_asig, t_vis), t_vis), 0) s_ruta,
      coalesce(segundos_habiles(t_vis, t1), 0) s_cierre,
      coalesce(segundos_habiles(t0, t1), 0) s_total
    from ver
  )
  select jsonb_build_object(
    'por_paso', (select coalesce(jsonb_agg(to_jsonb(x) order by x.orden), '[]') from (
        select e.de_estado estado, array_position(pasos, e.de_estado) orden, count(*) n,
          round(percentile_cont(0.5) within group (order by e.duracion_habil_seg)) mediana_seg,
          round(percentile_cont(0.9) within group (order by e.duracion_habil_seg)) p90_seg,
          round(avg(e.duracion_habil_seg)) prom_seg, sum(e.duracion_habil_seg) total_seg,
          round(avg(e.meta)) meta_seg,
          count(*) filter (where e.duracion_habil_seg > e.meta) fuera_meta,
          coalesce((select sum(w.hs) from esp w where w.estado = e.de_estado and w.quien = 'cliente'), 0) espera_cliente_seg,
          coalesce((select sum(w.hs) from esp w where w.estado = e.de_estado and w.quien <> 'cliente'), 0) espera_equipo_seg
        from ev e where e.a_estado <> 'desistida' group by e.de_estado) x),
    'desistidas', (select coalesce(jsonb_agg(to_jsonb(x) order by x.orden), '[]') from (
        select e.de_estado estado, array_position(pasos, e.de_estado) orden, count(*) n,
          round(percentile_cont(0.5) within group (order by e.duracion_habil_seg)) mediana_seg, sum(e.duracion_habil_seg) total_seg
        from ev e where e.a_estado = 'desistida' group by e.de_estado) x),
    'esperas', (select coalesce(jsonb_agg(to_jsonb(x) order by x.total_seg desc), '[]') from (
        select coalesce(w.categoria, 'sin_clasificar') categoria, w.quien, count(*) n, sum(w.hs) total_seg,
          round(percentile_cont(0.5) within group (order by w.hs)) mediana_seg,
          count(*) filter (where w.hasta is null) abiertas
        from esp w group by 1, 2) x),
    'verificacion', (select jsonb_build_object('n', count(*),
          'asignar_mediana', round(percentile_cont(0.5) within group (order by s_asig)), 'asignar_total', sum(s_asig),
          'ruta_mediana', round(percentile_cont(0.5) within group (order by s_ruta)), 'ruta_total', sum(s_ruta),
          'cierre_mediana', round(percentile_cont(0.5) within group (order by s_cierre)), 'cierre_total', sum(s_cierre),
          'total_mediana', round(percentile_cont(0.5) within group (order by s_total))) from ver2),
    'por_verificador', (select coalesce(jsonb_agg(to_jsonb(x) order by x.n desc), '[]') from (
        select coalesce(pf.nombre, 'Sin asignar') nombre, count(*) n,
          round(percentile_cont(0.5) within group (order by v.s_total)) mediana_seg,
          round(percentile_cont(0.5) within group (order by v.s_ruta)) ruta_mediana_seg,
          round(percentile_cont(0.9) within group (order by v.s_total)) p90_seg
        from ver2 v left join perfiles pf on pf.id = v.verificador_id group by 1) x),
    'por_asesor', (select coalesce(jsonb_agg(to_jsonb(x) order by x.n desc), '[]') from (
        select pf.nombre, count(*) filter (where e.de_estado = 'borrador') n,
          round(percentile_cont(0.5) within group (order by e.duracion_habil_seg) filter (where e.de_estado = 'borrador')) captura_mediana_seg,
          round(percentile_cont(0.9) within group (order by e.duracion_habil_seg) filter (where e.de_estado = 'borrador')) captura_p90_seg,
          round(percentile_cont(0.5) within group (order by e.duracion_habil_seg) filter (where e.de_estado = 'aprobada')) completar_mediana_seg
        from ev e join perfiles pf on pf.id = e.asesor_id
        where e.de_estado in ('borrador','aprobada') and e.a_estado <> 'desistida' group by pf.nombre) x),
    'por_analista', (select coalesce(jsonb_agg(to_jsonb(x) order by x.n desc), '[]') from (
        select pf.nombre, e.de_estado estado, count(*) n,
          round(percentile_cont(0.5) within group (order by e.duracion_habil_seg)) mediana_seg,
          round(percentile_cont(0.9) within group (order by e.duracion_habil_seg)) p90_seg
        from ev e join perfiles pf on pf.id = e.usuario_id
        where e.de_estado in ('en_analisis','desembolso_pendiente') and e.a_estado in ('aprobada','denegada','desembolsada') group by pf.nombre, e.de_estado) x),
    'lentas', (select coalesce(jsonb_agg(to_jsonb(x) order by x.seg desc), '[]') from (
        select e.solicitud_id id, e.nombre_cliente cliente, e.codigo, e.de_estado estado, e.a_estado, e.duracion_habil_seg seg
        from ev e where e.a_estado <> 'desistida' order by e.duracion_habil_seg desc limit 10) x)
  ) into r;
  return r;
end $function$;

