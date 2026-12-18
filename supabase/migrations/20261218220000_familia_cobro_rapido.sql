-- Posibles familiares en Cobro más livianos (pedido de Somar 18-dic-2026, tras el «servidor lento» de las 3:15 p. m.)
-- 1) cobro_familia_conteo (el 👪 de la lista de Cobro): la cartera de cada cliente se calcula de una vez para todos en vez de
--    cliente por cliente. A un gestor le tomaba unos 13 s (más que el límite de 8 s, así que fallaba) y ahora unos 0.35 s.
--    Mismo resultado: se comparó con la función anterior para un admin y dos gestores (1777, 276 y 222 clientes).
-- 2) cobro_familia («Ayuda para localizar» al abrir un cliente): el número de posibles familiares por revisar solo lo ve el
--    administrador, así que ya no se calcula para los demás (era más de la mitad del tiempo: ~0.5 s de ~0.9 s).

create or replace function public.cobro_familia_conteo() returns jsonb
language sql stable security definer set search_path to 'public' as $$
  with t as (
    select cliente_id cid, _cl_tel(coalesce((select telefono from clientes where id = v.pariente_id), v.telefono)) tel from clientes_vinculos v where estado = 'confirmado'
    union select pariente_id, _cl_tel((select telefono from clientes where id = v.cliente_id)) from clientes_vinculos v where estado = 'confirmado' and pariente_id is not null
    union select cliente_id, _cl_tel(celular) from clientes_referencias
  ), n as (select cid, count(distinct tel) n from t where length(tel) = 8 group by cid),
  k as materialized (select _cobro_clave_cli(cid) k, n from n),
  yo as materialized (select _cobro_todo() todo, _soy_gestor() gest, _soy_presencial() pres, _mis_carteras() cars),
  -- Cartera de cada cliente, de una vez para todos (misma regla que _cobro_cartera_cliente: primero el préstamo de VerifyCredit
  -- más reciente; si no, la carga de YIT más reciente). Antes se calculaba cliente por cliente y a un gestor le tomaba 13 s.
  vc as materialized (select distinct on (v.clave) v.clave, v.cartera_id from cobro_vc_p v
                       where v.cartera_id is not null and v.clave in (select k from k) order by v.clave, v.fecha desc, v.prestamo_id desc),
  old as materialized (select distinct on (x.clave) x.clave, x.cartera_id from (
      select q.clave, q.cartera_id, c.fecha, c.id from cobro_cuotas q join cobro_cargas c on c.id = q.carga_id where q.cartera_id is not null
      union all
      select p.clave, p.cartera_id, c.fecha, c.id from cobro_prestamos p join cobro_cargas c on c.id = p.carga_id where p.cartera_id is not null) x
     where x.clave in (select k from k) order by x.clave, x.fecha desc, x.id desc)
  select coalesce(jsonb_object_agg(k.k, k.n), '{}'::jsonb) from k cross join yo
    left join vc on vc.clave = k.k left join old on old.clave = k.k
   where k.k is not null and (yo.todo
      or (yo.gest and coalesce(vc.cartera_id, old.cartera_id) = any(yo.cars))
      or (yo.pres and exists (select 1 from cobro_visitas cv where cv.clave = k.k and cv.gestor_id = auth.uid()
                                and (cv.estado = 'pendiente' or cv.cerrada_en > now() - interval '14 days'))))
$$;

do $$
declare d text;
begin
  d := pg_get_functiondef('public.cobro_familia(text)'::regprocedure);
  if position('''sugerencias'', jsonb_array_length(_fam_sugerencias(v_cid)),' in d) = 0 then
    raise exception 'cobro_familia cambió: revisar antes de aplicar';
  end if;
  d := replace(d, '''sugerencias'', jsonb_array_length(_fam_sugerencias(v_cid)),',
                  '''sugerencias'', case when mi_rol() = ''admin'' then jsonb_array_length(_fam_sugerencias(v_cid)) else 0 end,');
  execute d;
end $$;
