-- 14-dic-2026: solicitudes_zona_riesgo daba 403 a los roles que no son admin, porque _sol_punto_dom lee el GPS
-- de verificacion_items (solo admin). La zona se calcula ahora en una función con permisos propios que devuelve
-- solo la zona y la fuente, nunca las coordenadas. La lista de solicitudes sigue respetando los permisos de quien consulta.
create or replace function public._sol_zona_y_fuente(p_id bigint) returns table(zona jsonb, fuente text)
language sql stable security definer set search_path=public as $$
  select _zona_riesgo_de(p.lat, p.lng)::jsonb, p.fuente from _sol_punto_dom(p_id) p limit 1
$$;
revoke all on function public._sol_zona_y_fuente(bigint) from public, anon;
grant execute on function public._sol_zona_y_fuente(bigint) to authenticated;
create or replace function public.solicitudes_zona_riesgo() returns jsonb language sql stable set search_path=public as $$
  select coalesce(jsonb_agg(x), '[]') from (
    select s.id, z.zona, z.fuente, s.zona_excepcion as exc
    from solicitudes s
    cross join lateral _sol_zona_y_fuente(s.id) z
    where s.estado in ('borrador', 'en_analisis', 'aprobada', 'por_verificar', 'desembolso_pendiente') and z.zona is not null
  ) x
$$;
