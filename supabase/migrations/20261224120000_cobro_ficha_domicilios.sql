-- Gestión de cobro (24-dic-2026, Somar): "la dirección que está en la ficha del cliente se refleje en la sección de gestión de cobro".
-- cobro_cliente_ficha devuelve además las direcciones vigentes de la ficha (casa y trabajo, la de la estrellita).
-- clientes_domicilios tiene RLS sin políticas: solo se lee por funciones; esta ya revisa que el cliente sea de la cartera
-- del usuario (_cobro_puede_cliente), así que los gestores ven la dirección en su pantalla de cobro sin poder abrir la ficha.
-- El resto de la función queda igual que en producción (20261223040000_cobro_cliente_ficha.sql).

create or replace function public.cobro_cliente_ficha(p_clave text)
 returns jsonb language plpgsql stable security definer set search_path to 'public'
as $$
declare v clientes%rowtype; v_yit date; v_vc date; v_cb date; v_desde date; v_fuente text; t record; v_canc numeric; v_hoy date := (now() at time zone 'America/Tegucigalpa')::date;
  v_dom jsonb;
begin
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  select * into v from clientes c
   where coalesce(nullif(trim(c.cod_yit), ''), _rf_key(c.nombre)) = p_clave
   order by (c.foto_path is not null) desc, c.id limit 1;
  if v.id is null then return null; end if;
  v_yit := v.yit_primer_prestamo;
  select min(fecha_desembolso) into v_vc from prestamos where cliente_id = v.id;
  select min(p.fecha) into v_cb from cobro_prestamos p where p.clave = p_clave and p.carga_id = (select max(id) from cobro_cargas);
  v_desde := least(v_yit, v_vc);
  if v_desde is not null then v_fuente := 'prestamo';
  elsif v_cb is not null then v_desde := v_cb; v_fuente := 'aprox';
  else v_desde := coalesce(least(v.yit_registrado_en, v.creado_en), v.creado_en)::date; v_fuente := 'registro'; end if;
  select d.empresa, d.ciudad, d.colonia into t from clientes_domicilios d
   where d.cliente_id = v.id and d.tipo = 'trabajo' and d.vigente order by d.creado_en desc limit 1;
  select round(sum(l.capital + l.interes + l.mora), 2) into v_canc
    from prestamos pr cross join lateral _presta_liquidar(pr.id, v_hoy) l
   where pr.origen = 'propio' and pr.estado = 'activo' and pr.id in (select prestamo_id from cobro_vc_p where clave = p_clave and prestamo_id is not null);
  -- Direcciones vigentes de la ficha: una de casa y una de trabajo (la más nueva si hubiera más de una vigente)
  select coalesce(jsonb_agg(jsonb_build_object(
           'tipo', d.tipo,
           'direccion', nullif(trim(coalesce(d.direccion, '')), ''),
           'colonia', nullif(trim(coalesce(d.colonia, '')), ''),
           'sector', nullif(trim(coalesce(d.sector, '')), ''),
           'ciudad', nullif(trim(coalesce(d.ciudad, '')), ''),
           'departamento', nullif(trim(coalesce(d.departamento, '')), ''),
           'referencia', nullif(trim(coalesce(d.referencia, '')), ''),
           'empresa', nullif(trim(coalesce(d.empresa, '')), ''),
           'lat', d.lat, 'lng', d.lng, 'ubicacion_en', d.ubicacion_en, 'desde', d.desde
         ) order by d.tipo), '[]'::jsonb) into v_dom
    from (select distinct on (x.tipo) x.* from clientes_domicilios x
           where x.cliente_id = v.id and x.vigente and x.tipo in ('casa', 'trabajo')
           order by x.tipo, x.creado_en desc, x.id desc) d;
  return jsonb_build_object(
    'id', v.id,
    'codigo', case when v.yit_id is not null then lpad(v.yit_id::text, 4, '0') else 'CL-' || lpad(v.id::text, 5, '0') end,
    'foto', v.foto_path, 'estado', v.estado_credito, 'nota', v.nota_credito,
    'desde', v_desde, 'desde_fuente', v_fuente,
    'empresa', nullif(trim(coalesce(t.empresa, '')), ''), 'ciudad', nullif(trim(coalesce(t.ciudad, '')), ''),
    'cancel_vc', v_canc,
    'domicilios', v_dom);
end $$;

revoke all on function public.cobro_cliente_ficha(text) from public, anon;
grant execute on function public.cobro_cliente_ficha(text) to authenticated;
