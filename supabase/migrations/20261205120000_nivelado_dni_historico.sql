-- Cámbiate a nivelado: la identidad del cliente se llena sola con la que ya está en los históricos
-- (Jarsoft, Excel de solicitudes y sistema actual). No se guarda nada nuevo: se calcula al cargar la lista,
-- solo para los préstamos que todavía no tienen identidad, y el gestor la puede corregir.
--  - Un solo número de identidad para ese nombre en los históricos: se usa.
--  - Varios (homónimos): se usa el del cliente que tiene un préstamo con el mismo desembolso y monto original; si no, queda vacío.
create or replace function public._niv_dni_hist(p_nombre text, p_capital numeric, p_fecha date)
returns text language sql stable security definer set search_path to 'public' as $$
  with c as (
    select distinct h.dni, h.fuente, h.cod from hist_clientes h
     where h.nombre_n = hist_norm(p_nombre) and length(coalesce(h.dni, '')) = 13
  ), u as (select dni from c group by dni)
  select case
    when (select count(*) from u) = 1 then (select dni from u)
    when (select count(*) from u) > 1 then (
      select case when count(distinct c.dni) = 1 then min(c.dni) end
        from c join hist_prestamos p on p.fuente = c.fuente and p.cliente_cod = c.cod
       where p.fecha = p_fecha and p.monto = p_capital)
  end
$$;
revoke all on function public._niv_dni_hist(text, numeric, date) from public, anon;

create or replace function public.niv_datos()
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare todos boolean := tiene_rol('asesor','analista'); mis smallint[] := '{}';
begin
  if not todos then
    if not _soy_gestor() then raise exception 'Sin permiso'; end if;
    mis := _mis_carteras();
  end if;
  return (
    with p as (
      select n.*, _niv_aplica(n.fecha, n.capital, n.balance_capital) aplica, _niv_meses(n.fecha) meses
      from niv_prestamos n
    ), v as (
      select * from p where todos or (cartera_id = any(mis) and aplica is not null and (en_lista or solicitud_id is not null))
    )
    select jsonb_build_object(
      'todos', todos,
      'carga', tiene_rol('analista'),
      'params', jsonb_build_object(
        'antig', coalesce((select valor from parametros where clave = 'nivelado_meses_antiguedad'), 12),
        'sin_abono', coalesce((select valor from parametros where clave = 'nivelado_meses_sin_abono'), 6),
        'tol', coalesce((select valor from parametros where clave = 'nivelado_tolerancia_abono'), 0)),
      'carteras', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre) order by orden), '[]') from carteras where activa),
      'mias', to_jsonb(mis),
      'ultima', (select jsonb_build_object('archivo', c.archivo, 'en', c.cargado_en, 'por', (select nombre from perfiles where id = c.cargado_por),
                   'filas', c.filas, 'nuevos', c.nuevos, 'salieron', c.salieron, 'omitidos', c.omitidos)
                 from niv_cargas c order by c.id desc limit 1),
      'rows', (select coalesce(jsonb_agg(jsonb_build_object(
          'id', v.id, 'nombre', v.nombre, 'tipo', v.tipo, 'fecha', v.fecha, 'capital', v.capital, 'bal', v.balance_capital,
          'cuotas', v.balance_cuotas, 'mora', v.balance_mora, 'total', v.balance_total, 'dia', v.dia_pago,
          'cartera_id', v.cartera_id, 'cartera_txt', v.cartera_txt, 'en_lista', v.en_lista, 'salio_en', v.salio_en,
          'telefono', v.telefono,
          'dni', coalesce(nullif(v.dni, ''),
                  case when v.en_lista or v.solicitud_id is null then _niv_dni_hist(v.nombre, v.capital, v.fecha) end),
          'resultado', v.resultado, 'resultado_en', v.resultado_en,
          'resultado_por', (select nombre from perfiles where id = v.resultado_por),
          'seguimiento_en', v.seguimiento_en, 'nota', v.nota, 'monto_extra', v.monto_extra, 'gestiones', v.gestiones,
          'aplica', v.aplica, 'meses', v.meses,
          'sol', (select jsonb_build_object('id', s.id, 'codigo', s.codigo, 'estado', s.estado, 'en_espera', coalesce(s.en_espera, false),
                    'analisis_tomado', s.analisis_tomado_en is not null, 'desembolsado_en', s.desembolsado_en,
                    'monto', coalesce(s.monto_aprobado, s.monto_solicitado), 'asesor', (select nombre from perfiles where id = s.asesor_id))
                  from solicitudes s where s.id = v.solicitud_id)
        ) order by v.nombre), '[]') from v),
      'gestiones', (select coalesce(jsonb_agg(jsonb_build_object(
          'id', g.id, 'p', g.prestamo_id, 'autor_id', g.autor_id, 'autor', (select nombre from perfiles where id = g.autor_id),
          'r', g.resultado, 'nota', g.nota, 'seg', g.seguimiento_en, 'monto', g.monto_extra, 'sol', g.solicitud_id, 'en', g.creado_en
        ) order by g.creado_en desc), '[]') from niv_gestiones g where g.prestamo_id in (select id from v))
    ));
end $$;
