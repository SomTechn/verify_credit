-- Nueva solicitud: cartera sugerida = la de la última lista de préstamos; si no está, la de YIT (por nombre de cartera); si no, la de la última solicitud.
-- Aplicada con buscar_cliente_cartera_yit: _cartera_por_nombre(text) y buscar_cliente (también en el caso sin solicitudes en VerifyCredit).
create or replace function public._cartera_por_nombre(p text) returns smallint language sql stable security definer set search_path = public as $$
  select id from carteras where lower(btrim(nombre)) = lower(btrim(coalesce(p, ''))) order by activa desc limit 1
$$;
