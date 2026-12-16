-- Cobro más liviano (pedido de Somar 16-dic-2026, tras el «servidor lento» de las 9:48 a. m.)
-- 1) cobro_datos, cobro_extra y cobro_meta_diaria guardan su resultado por usuario hasta 3 minutos (private.rpc_cache).
--    Se recalcula si cambian los datos de cobro (secuencia private.cobro_ver, que suben los triggers zz_cobro_ver) o, cuando
--    alguien guarda una gestión, promesa o visita, solo para esa persona. Mientras una persona calcula, sus otras pestañas
--    esperan ese mismo resultado en vez de calcular otra vez.
--    El cálculo original quedó igual en private.<fn>_calc. Para cambiar la lógica, editar esa función, no el envoltorio.
-- 2) cobro_q_actual y cobro_p_actual: «ya pasado a VerifiCrédito» se revisa de una vez para todas las filas
--    (antes la función _cobro_pasado_vc corría una consulta por cada cuota). Mismo resultado.

create sequence if not exists private.cobro_ver;
-- Se inicia para que cada cambio suba el número (una secuencia nueva devuelve el mismo valor en su primer nextval)
select nextval('private.cobro_ver');

create or replace function private.cobro_bump() returns trigger
language plpgsql security definer set search_path = public as $$
begin perform nextval('private.cobro_ver'); return null; end $$;

-- Gestiones, promesas y visitas: quien las guarda ve su cambio al momento; si las cambia el sistema (cron), se recalcula para todos
create or replace function private.cobro_bump_usuario() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is null then perform nextval('private.cobro_ver');
  else delete from private.rpc_cache where fn in ('cobro_datos', 'cobro_extra', 'cobro_meta_diaria') and args = auth.uid()::text;
  end if;
  return null;
end $$;

do $$
declare t text;
begin
  foreach t in array array['carteras','clientes','cobro_cargas','cobro_cuotas','cobro_meta_cuotas','cobro_pagos','cobro_plantillas',
                           'cobro_prestamos','cobro_resultados','cobro_cobrado','cobro_meta_sistema','hist_telefonos','parametros',
                           'perfiles','prestamos','prestamos_cuotas','prestamos_pagos'] loop
    execute format('drop trigger if exists zz_cobro_ver on public.%I', t);
    execute format('create trigger zz_cobro_ver after insert or update or delete or truncate on public.%I for each statement execute function private.cobro_bump()', t);
  end loop;
  foreach t in array array['cobro_gestiones','cobro_promesas','cobro_visitas'] loop
    execute format('drop trigger if exists zz_cobro_ver on public.%I', t);
    execute format('create trigger zz_cobro_ver after insert or update or delete on public.%I for each statement execute function private.cobro_bump_usuario()', t);
  end loop;
end $$;

create or replace function private.cobro_cache_leer(p_fn text, p_k text) returns jsonb
language sql stable security definer set search_path = public as $$
  select c.res from private.rpc_cache c
   where c.fn = p_fn and c.args = p_k and c.creado > now() - interval '3 minutes'
     and c.ver = (select last_value from private.cobro_ver)
     and (c.creado at time zone 'America/Tegucigalpa')::date = (now() at time zone 'America/Tegucigalpa')::date
$$;

create or replace function private.cobro_cache(p_fn text) returns jsonb
language plpgsql volatile security definer set search_path = public as $$
declare k text := coalesce(auth.uid()::text, '-'); v bigint; r jsonb;
begin
  if p_fn not in ('cobro_datos', 'cobro_extra', 'cobro_meta_diaria') then raise exception 'Función no válida'; end if;
  r := private.cobro_cache_leer(p_fn, k); if r is not null then return r; end if;
  perform pg_advisory_xact_lock(hashtext('cobro_cache|' || p_fn || '|' || k));   -- una sola persona-pestaña calcula a la vez
  r := private.cobro_cache_leer(p_fn, k); if r is not null then return r; end if;
  select last_value into v from private.cobro_ver;
  execute format('select private.%I()', p_fn || '_calc') into r;
  perform private.cache_guardar(p_fn, k, v, r);
  return r;
end $$;

-- Las funciones originales pasan a private.<fn>_calc (mismo código, mismos permisos internos)
do $$
declare f text;
begin
  foreach f in array array['cobro_datos','cobro_extra','cobro_meta_diaria'] loop
    if to_regprocedure('private.' || f || '_calc()') is null then
      execute format('alter function public.%I() rename to %I', f, f || '_calc');
      execute format('alter function public.%I() set schema private', f || '_calc');
      execute format('revoke all on function private.%I() from public, anon, authenticated', f || '_calc');
    end if;
    execute format('create or replace function public.%I() returns jsonb language plpgsql volatile security definer set search_path = public as $f$ begin return private.cobro_cache(%L); end $f$', f, f);
    execute format('revoke all on function public.%I() from public, anon', f);
    execute format('grant execute on function public.%I() to authenticated, service_role', f);
  end loop;
end $$;

-- Vistas: misma salida, sin una consulta por fila
create or replace view public.cobro_q_actual as
 SELECT q.clave, q.nombre, q.modalidad, q.nivelado, q.fecha_cuota, q.capital, q.interes, q.balance_cuota, q.mora, q.balance_total,
    q.int_pend, q.cap_pend, q.cuenta, q.cartera_id, NULL::bigint AS prestamo_id, NULL::bigint AS cliente_id
   FROM cobro_cuotas q
  WHERE q.carga_id = (SELECT c.id FROM cobro_cargas c WHERE EXISTS (SELECT 1 FROM cobro_cuotas x WHERE x.carga_id = c.id) ORDER BY c.fecha DESC LIMIT 1)
    AND NOT EXISTS (SELECT 1 FROM prestamos x JOIN clientes c ON c.id = x.cliente_id
                     WHERE x.origen = 'propio' AND x.estado = 'activo' AND x.inicio_vc IS NOT NULL
                       AND coalesce(nullif(trim(c.cod_yit), ''), _rf_key(c.nombre)) = q.clave)
UNION ALL
 SELECT v.clave, v.nombre, v.modalidad, v.nivelado, v.fecha_cuota, v.capital, v.interes, v.balance_cuota, v.mora, v.balance_total,
    v.int_pend, v.cap_pend, _cobro_cuenta(v.nivelado, v.balance_total, v.interes) AS cuenta, v.cartera_id, v.prestamo_id, v.cliente_id
   FROM cobro_vc_q v;

create or replace view public.cobro_p_actual as
 SELECT p.clave, p.nombre, p.tipo, p.fecha, p.capital, p.balance_capital, p.balance_cuotas, p.balance_mora, p.balance_total, p.dia_pago,
    p.cartera_id, NULL::bigint AS prestamo_id, NULL::bigint AS cliente_id
   FROM cobro_prestamos p
  WHERE p.carga_id = (SELECT c.id FROM cobro_cargas c WHERE EXISTS (SELECT 1 FROM cobro_prestamos x WHERE x.carga_id = c.id) ORDER BY c.fecha DESC LIMIT 1)
    AND NOT EXISTS (SELECT 1 FROM prestamos x JOIN clientes c ON c.id = x.cliente_id
                     WHERE x.origen = 'propio' AND x.estado = 'activo' AND x.inicio_vc IS NOT NULL
                       AND coalesce(nullif(trim(c.cod_yit), ''), _rf_key(c.nombre)) = p.clave)
UNION ALL
 SELECT v.clave, v.nombre, v.tipo, v.fecha, v.capital, v.balance_capital, v.balance_cuotas, v.balance_mora, v.balance_total, v.dia_pago,
    v.cartera_id, v.prestamo_id, v.cliente_id
   FROM cobro_vc_p v;
