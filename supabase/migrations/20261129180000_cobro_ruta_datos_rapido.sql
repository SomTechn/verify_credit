-- cobro_ruta_datos: joins en lugar de subconsultas por cliente (con todos los clientes tardaba 15 s y daba statement timeout)
create or replace function public.cobro_ruta_datos(p_gestor uuid default null, p_fecha date default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare todos boolean := tiene_rol('asesor', 'analista'); quien uuid; f date := coalesce(p_fecha, _cobro_hoy()); r bigint;
  gps boolean := coalesce(puede_ver_gps(), false);
begin
  if not (todos or _soy_gestor()) then raise exception 'Sin permiso'; end if;
  quien := case when todos and p_gestor is not null then p_gestor else auth.uid() end;
  select id into r from cobro_rutas where gestor_id = quien and fecha = f;
  return (
    with vis as materialized (select * from _cobro_claves_visibles()),
    sol as materialized (  -- última solicitud de cada cliente visible
      select distinct on (k) k, s.id, s.dom_lat, s.dom_lng, s.dom_ciudad, s.dom_sector, s.dom_ref, s.trab_lat, s.trab_lng, s.trab_ciudad, s.trab_sector, s.trab_ref
      from (select _rf_key(nombre_cliente) k, * from solicitudes) s where s.k in (select clave from vis) order by k, s.creado_en desc
    ), ver as materialized (  -- GPS de la verificación (al llegar o al completar)
      select distinct on (k, it) k, it, lat, lng from (
        select _rf_key(s.nombre_cliente) k, case when v.item = 'trabajo' then 'trab' else 'dom' end it,
               coalesce(v.llegada_lat, v.lat) lat, coalesce(v.llegada_lng, v.lng) lng, v.actualizado_en
        from verificacion_items v join solicitudes s on s.id = v.solicitud_id
        where v.item in ('domicilio', 'trabajo') and coalesce(v.llegada_lat, v.lat) is not null) z
      where k in (select clave from vis) order by k, it, actualizado_en desc
    ), ult_visita as materialized (
      select clave, max(creado_en) en from cobro_gestiones where canal = 'visita' and clave in (select clave from vis) group by clave
    )
    select jsonb_build_object(
      'fecha', f, 'quien', quien, 'gps', gps,
      'params', jsonb_build_object('dias_atraso', coalesce((select valor from parametros where clave = 'cobro_ruta_dias_atraso'), 30),
                                   'dias_sin_visita', coalesce((select valor from parametros where clave = 'cobro_ruta_dias_sin_visita'), 7)),
      'ubic', (select coalesce(jsonb_agg(jsonb_build_object('k', v.clave, 't', t.tipo,
                  'u', case when u.id is not null then jsonb_build_object('ciudad', u.ciudad, 'sector', u.sector, 'colonia', u.colonia, 'dir', u.direccion, 'lat', u.lat, 'lng', u.lng, 'fuente', u.fuente, 'en', u.actualizado_en) end,
                  's', case when sol.k is not null then jsonb_build_object('ciudad', case when t.tipo = 'dom' then sol.dom_ciudad else sol.trab_ciudad end,
                                                  'sector', case when t.tipo = 'dom' then sol.dom_sector else sol.trab_sector end,
                                                  'dir', case when t.tipo = 'dom' then sol.dom_ref else sol.trab_ref end,
                                                  'lat', coalesce(case when t.tipo = 'dom' then sol.dom_lat else sol.trab_lat end, ver.lat),
                                                  'lng', coalesce(case when t.tipo = 'dom' then sol.dom_lng else sol.trab_lng end, ver.lng),
                                                  'fuente', case when (case when t.tipo = 'dom' then sol.dom_lat else sol.trab_lat end) is not null then 'solicitud'
                                                                 when ver.lat is not null then 'verificacion' end) end,
                  'uv', uv.en)), '[]')
               from vis v cross join (values ('dom'), ('trab')) t(tipo)
               left join cobro_ubicaciones u on u.clave = v.clave and u.tipo = t.tipo
               left join sol on sol.k = v.clave
               left join ver on ver.k = v.clave and ver.it = t.tipo
               left join ult_visita uv on uv.clave = v.clave),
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
