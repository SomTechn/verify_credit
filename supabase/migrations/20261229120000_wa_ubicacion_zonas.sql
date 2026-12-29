-- (29-dic-2026, Somar: "que en la ubicación se pueda conectar con las zonas de crédito, que identifique ciudad, zona y colonia
-- en la medida que se pueda") Para cada punto que mandó un cliente por WhatsApp:
--   ciudad y sector: de los polígonos de Zonas (cobro_zonas); nivel: zona roja o precaución que lo cubra (_zona_riesgo_de);
--   colonia aproximada: la del domicilio o trabajo registrado más cercano (hasta ~400 m), con la distancia;
--   ciudad aproximada: si no cae en ningún polígono, la del registro más cercano (hasta ~1.5 km).
-- Solo devuelve nombres de lugares, nunca datos de clientes. La ven quienes ven chats de WhatsApp (créditos o cobro).
create or replace function wa_ubicacion_zonas(p_puntos jsonb) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare v jsonb;
begin
  if not (puede_ver_whatsapp() or _cobro_todo() or _soy_gestor() or cobro_wa_numero() is not null) then raise exception 'Sin permiso'; end if;
  with p as (
    select ord, (e->>'lat')::float8 lat, (e->>'lng')::float8 lng
      from jsonb_array_elements(coalesce(p_puntos, '[]')) with ordinality t(e, ord)
     where ord <= 60 and (e->>'lat') ~ '^-?\d+(\.\d+)?$' and (e->>'lng') ~ '^-?\d+(\.\d+)?$'
  )
  select coalesce(jsonb_agg(jsonb_build_object(
      'lat', p.lat, 'lng', p.lng,
      'ciudad', c.nombre, 'sector', s.nombre,
      'riesgo', _zona_riesgo_de(p.lat, p.lng),
      'colonia', col.colonia, 'colonia_m', round(col.d),
      'ciudad_aprox', case when c.nombre is null then cerca.ciudad end, 'ciudad_aprox_m', case when c.nombre is null then round(cerca.d) end
    ) order by p.ord), '[]') into v
  from p
  left join lateral (select z.nombre from cobro_zonas z where z.tipo = 'ciudad' and _zona_pip(p.lat, p.lng, z.poligono) order by z.id limit 1) c on true
  left join lateral (select z.nombre from cobro_zonas z where z.tipo = 'sector' and _zona_pip(p.lat, p.lng, z.poligono) order by z.id limit 1) s on true
  left join lateral (
    select initcap(trim(d.colonia)) colonia, 111320 * sqrt(power(d.lat::float8 - p.lat, 2) + power((d.lng::float8 - p.lng) * cos(radians(p.lat)), 2)) d
      from clientes_domicilios d
     where d.lat is not null and d.lng is not null and coalesce(trim(d.colonia), '') <> ''
       and d.lat between p.lat - 0.004 and p.lat + 0.004 and d.lng between p.lng - 0.004 and p.lng + 0.004
     order by 2 limit 1) col on col.d <= 400
  left join lateral (
    select initcap(trim(d.ciudad)) ciudad, 111320 * sqrt(power(d.lat::float8 - p.lat, 2) + power((d.lng::float8 - p.lng) * cos(radians(p.lat)), 2)) d
      from clientes_domicilios d
     where d.lat is not null and d.lng is not null and coalesce(trim(d.ciudad), '') <> ''
       and d.lat between p.lat - 0.014 and p.lat + 0.014 and d.lng between p.lng - 0.014 and p.lng + 0.014
     order by 2 limit 1) cerca on cerca.d <= 1500;
  return v;
end $$;
revoke all on function wa_ubicacion_zonas(jsonb) from public, anon;
grant execute on function wa_ubicacion_zonas(jsonb) to authenticated;
