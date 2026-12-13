-- =====================================================================================================
-- Fase 2 (cobro con los préstamos de VerifiCrédito)
-- 1) Cada préstamo propio queda en una cartera (de la solicitud; si no tiene, la del préstamo anterior del cliente,
--    la de YIT o la predeterminada para nuevas). La cartera define al gestor (perfiles.carteras).
-- 2) Cobro, Gestiones de hoy, Supervisión, Visitas y Mi ruta ven los préstamos propios junto con los de YIT:
--    las cuotas vencidas, los préstamos, la cuota de hoy, los pagos, la meta del ciclo y las promesas.
-- 3) El gestor registra el pago con comprobante desde Cobro ("Ya pagó"): se aplica al préstamo y pasa a caja
--    como cualquier pago de la ficha (queda sin conciliar hasta que administración lo concilie).
-- 4) Reporte de cuotas por rango de fechas para la pestaña Reportes de cobro.
-- =====================================================================================================

-- ---------------------------------------------------------------- 1. cartera del préstamo
alter table public.prestamos add column if not exists cartera_id smallint references public.carteras(id);
create index if not exists prestamos_cartera_idx on public.prestamos (cartera_id) where origen = 'propio';
create index if not exists prestamos_pagos_prestamo_idx on public.prestamos_pagos (prestamo_id);

create table if not exists public.prestamos_cartera_historial (
  id bigserial primary key,
  cliente_id bigint not null references public.clientes(id),
  prestamo_id bigint references public.prestamos(id),
  antes smallint, despues smallint,
  por uuid default auth.uid(), en timestamptz not null default now()
);
alter table public.prestamos_cartera_historial enable row level security;
revoke all on public.prestamos_cartera_historial from anon, authenticated;

-- Clave de cobro del cliente (la misma que usan los reportes de YIT: el nombre en minúsculas con guiones)
create or replace function public._cobro_clave_cli(p_cliente bigint)
 returns text language sql stable security definer set search_path to 'public'
as $$ select coalesce(nullif(trim(cod_yit), ''), _rf_key(nombre)) from clientes where id = p_cliente $$;

create or replace function public._cobro_vc_mod(p_mod text, p_frec text)
 returns text language sql immutable
as $$ select case p_mod when 'nivelado' then 'NIVELADO' when 'insoluto' then 'INSOLUTO' else 'PREST' end || '. ' || upper(coalesce(p_frec, '')) $$;

-- Cartera que le toca a un préstamo propio nuevo
create or replace function public._presta_cartera_sugerida(p_cliente bigint, p_solicitud bigint, p_excluir bigint default null)
 returns smallint language sql stable security definer set search_path to 'public'
as $$
  select coalesce(
    (select s.cartera_id from solicitudes s join carteras k on k.id = s.cartera_id and k.activa where s.id = p_solicitud),
    (select p.cartera_id from prestamos p join carteras k on k.id = p.cartera_id and k.activa
      where p.cliente_id = p_cliente and p.origen = 'propio' and p.id is distinct from p_excluir and p.cartera_id is not null
      order by p.fecha_desembolso desc, p.id desc limit 1),
    (select k.id from carteras k where k.activa and k.grupo = 'cobro'
        and k.id = (select q.cartera_id from cobro_cuotas q join cobro_cargas c on c.id = q.carga_id where q.clave = _cobro_clave_cli(p_cliente) order by c.fecha desc limit 1)),
    (select k.id from carteras k where k.activa and k.grupo = 'cobro'
        and k.id = (select q.cartera_id from cobro_prestamos q join cobro_cargas c on c.id = q.carga_id where q.clave = _cobro_clave_cli(p_cliente) order by c.fecha desc limit 1)),
    (select k.id from carteras k where k.activa and k.id = (select valor::int from parametros where clave = 'cartera_nuevas')))
$$;

create or replace function public._presta_cartera_auto()
 returns trigger language plpgsql security definer set search_path to 'public'
as $$
begin
  if new.origen = 'propio' and new.cartera_id is null then
    new.cartera_id := _presta_cartera_sugerida(new.cliente_id, new.solicitud_id, new.id);
  end if;
  return new;
end $$;
drop trigger if exists presta_cartera_auto on public.prestamos;
create trigger presta_cartera_auto before insert on public.prestamos for each row execute function public._presta_cartera_auto();

update public.prestamos p set cartera_id = public._presta_cartera_sugerida(p.cliente_id, p.solicitud_id, p.id)
 where p.origen = 'propio' and p.cartera_id is null;

-- Cambiar la cartera del cliente (sus préstamos propios activos). Asesor, analista o administración.
create or replace function public.cliente_cartera_cambiar(p_cliente_id bigint, p_cartera_id smallint)
 returns jsonb language plpgsql security definer set search_path to 'public'
as $$
declare n int := 0; r record;
begin
  if not tiene_rol('asesor', 'analista') then raise exception 'Sin permiso para cambiar la cartera'; end if;
  if not exists (select 1 from carteras where id = p_cartera_id and activa) then raise exception 'Elija una cartera activa'; end if;
  if not exists (select 1 from prestamos where cliente_id = p_cliente_id and origen = 'propio' and estado = 'activo') then
    raise exception 'El cliente no tiene préstamos activos de VerifiCrédito'; end if;
  for r in select id, cartera_id from prestamos where cliente_id = p_cliente_id and origen = 'propio' and estado = 'activo' loop
    if r.cartera_id is distinct from p_cartera_id then
      update prestamos set cartera_id = p_cartera_id where id = r.id;
      insert into prestamos_cartera_historial (cliente_id, prestamo_id, antes, despues) values (p_cliente_id, r.id, r.cartera_id, p_cartera_id);
      n := n + 1;
    end if;
  end loop;
  -- lo que ya está en cobro (promesas y visitas pendientes) sigue al cliente
  update cobro_promesas set cartera_id = p_cartera_id where clave = _cobro_clave_cli(p_cliente_id) and estado = 'pendiente';
  update cobro_visitas set cartera_id = p_cartera_id where clave = _cobro_clave_cli(p_cliente_id) and estado = 'pendiente';
  return jsonb_build_object('cambiados', n);
end $$;

-- ---------------------------------------------------------------- 2. vistas de cobro
-- Cuotas vencidas (hasta hoy) de los préstamos propios activos, con la misma forma del reporte de cuotas de YIT
create or replace view public.cobro_vc_q as
select coalesce(nullif(trim(c.cod_yit), ''), _rf_key(c.nombre)) clave, c.nombre,
       _cobro_vc_mod(p.modalidad, p.frecuencia) modalidad, p.modalidad <> 'solo_interes' nivelado,
       k.fecha fecha_cuota, k.capital, k.interes,
       round(greatest(k.capital - k.pagado_capital, 0) + greatest(k.interes - k.pagado_interes, 0), 2) balance_cuota,
       round(greatest(k.mora_cargo - k.pagado_mora, 0), 2) mora,
       round(greatest(k.capital - k.pagado_capital, 0) + greatest(k.interes - k.pagado_interes, 0) + greatest(k.mora_cargo - k.pagado_mora, 0), 2) balance_total,
       round(greatest(k.interes - k.pagado_interes, 0) + greatest(k.mora_cargo - k.pagado_mora, 0), 2) int_pend,
       round(greatest(k.capital - k.pagado_capital, 0), 2) cap_pend,
       p.cartera_id, p.id prestamo_id, p.cliente_id, k.numero
  from prestamos p join clientes c on c.id = p.cliente_id join prestamos_cuotas k on k.prestamo_id = p.id
 where p.origen = 'propio' and p.estado = 'activo' and not coalesce(c.es_prueba, false)
   and k.pagada_en is null and k.fecha <= _cobro_hoy();

-- Préstamos propios activos con la forma de la lista de préstamos de YIT
create or replace view public.cobro_vc_p as
select coalesce(nullif(trim(c.cod_yit), ''), _rf_key(c.nombre)) clave, c.nombre,
       _cobro_vc_mod(p.modalidad, p.frecuencia) tipo, p.fecha_desembolso fecha, p.monto capital,
       coalesce(p.saldo_capital, p.monto) balance_capital, coalesce(p.saldo_cuotas, 0) balance_cuotas,
       coalesce(p.saldo_mora, 0) balance_mora, coalesce(p.saldo_total, 0) balance_total,
       'Día ' || coalesce(nullif(array_to_string(p.dias_pago, ' y '), ''),
                          (select extract(day from min(k.fecha))::int::text from prestamos_cuotas k where k.prestamo_id = p.id), '') dia_pago,
       p.cartera_id, p.id prestamo_id, p.cliente_id
  from prestamos p join clientes c on c.id = p.cliente_id
 where p.origen = 'propio' and p.estado = 'activo' and not coalesce(c.es_prueba, false);

-- Pagos aplicados a las cuotas de los préstamos propios (para historial de pagos, meta y promesas)
create or replace view public.cobro_vc_pagos as
select coalesce(nullif(trim(c.cod_yit), ''), _rf_key(c.nombre)) clave, c.nombre, g.fecha fecha_pago, k.fecha fecha_cuota,
       g.total monto, g.interes, g.mora, g.capital, g.dias_tarde dias, (k.pagada_en is not null) completo,
       p.cartera_id, p.id prestamo_id, g.abono_id, g.cuota_numero
  from prestamos_pagos g join prestamos p on p.id = g.prestamo_id join clientes c on c.id = p.cliente_id
  left join prestamos_cuotas k on k.prestamo_id = g.prestamo_id and k.numero = g.cuota_numero
 where not coalesce(g.anulado, false) and p.origen = 'propio' and not coalesce(c.es_prueba, false);

-- Lo que se cobra hoy: último reporte de YIT + préstamos propios
create or replace view public.cobro_q_actual as
select q.clave, q.nombre, q.modalidad, q.nivelado, q.fecha_cuota, q.capital, q.interes, q.balance_cuota, q.mora, q.balance_total,
       q.int_pend, q.cap_pend, q.cuenta, q.cartera_id, null::bigint prestamo_id, null::bigint cliente_id
  from cobro_cuotas q
 where q.carga_id = (select c.id from cobro_cargas c where exists (select 1 from cobro_cuotas x where x.carga_id = c.id) order by c.fecha desc limit 1)
union all
select v.clave, v.nombre, v.modalidad, v.nivelado, v.fecha_cuota, v.capital, v.interes, v.balance_cuota, v.mora, v.balance_total,
       v.int_pend, v.cap_pend, _cobro_cuenta(v.nivelado, v.balance_total, v.interes), v.cartera_id, v.prestamo_id, v.cliente_id
  from cobro_vc_q v;

create or replace view public.cobro_p_actual as
select p.clave, p.nombre, p.tipo, p.fecha, p.capital, p.balance_capital, p.balance_cuotas, p.balance_mora, p.balance_total, p.dia_pago,
       p.cartera_id, null::bigint prestamo_id, null::bigint cliente_id
  from cobro_prestamos p
 where p.carga_id = (select c.id from cobro_cargas c where exists (select 1 from cobro_prestamos x where x.carga_id = c.id) order by c.fecha desc limit 1)
union all
select v.clave, v.nombre, v.tipo, v.fecha, v.capital, v.balance_capital, v.balance_cuotas, v.balance_mora, v.balance_total, v.dia_pago,
       v.cartera_id, v.prestamo_id, v.cliente_id
  from cobro_vc_p v;

revoke all on public.cobro_vc_q, public.cobro_vc_p, public.cobro_vc_pagos, public.cobro_q_actual, public.cobro_p_actual from anon, authenticated;

-- ---------------------------------------------------------------- 3. funciones de cobro que leen los reportes
create or replace function public._cobro_cartera_cliente(p_clave text)
 returns smallint language sql stable security definer set search_path to 'public'
as $function$
  select coalesce(
    (select v.cartera_id from cobro_vc_p v where v.clave = p_clave and v.cartera_id is not null order by v.fecha desc, v.prestamo_id desc limit 1),
    (select q.cartera_id from cobro_cuotas q join cobro_cargas c on c.id = q.carga_id where q.clave = p_clave order by c.fecha desc limit 1),
    (select p.cartera_id from cobro_prestamos p join cobro_cargas c on c.id = p.carga_id where p.clave = p_clave order by c.fecha desc limit 1))
$function$;

create or replace function public._cobro_claves_visibles()
 returns table(clave text, nombre text, cartera_id smallint) language sql stable security definer set search_path to 'public'
as $function$
  select q.clave, min(q.nombre), mode() within group (order by q.cartera_id)
  from cobro_q_actual q
  group by q.clave
  having tiene_rol('asesor', 'analista') or mode() within group (order by q.cartera_id) = any(_mis_carteras())
      or (_soy_presencial() and q.clave in (select v.clave from cobro_visitas v where v.gestor_id = auth.uid() and v.estado = 'pendiente'))
$function$;

-- Puede ver/gestionar al cliente (por id) desde cobro: sirve para subir el comprobante de un pago
create or replace function public._cobro_puede_cliente_id(p_cliente bigint)
 returns boolean language sql stable security definer set search_path to 'public'
as $$
  select exists (select 1 from prestamos p where p.cliente_id = p_cliente and p.origen = 'propio' and p.estado = 'activo')
     and coalesce(_cobro_puede_cliente(_cobro_clave_cli(p_cliente)), false)
$$;

drop policy if exists clientes_pago_cobro_ins on storage.objects;
create policy clientes_pago_cobro_ins on storage.objects for insert to authenticated
  with check (bucket_id = 'clientes' and (storage.foldername(name))[1] ~ '^[0-9]+$' and (storage.foldername(name))[2] = 'pago'
              and public._cobro_puede_cliente_id(((storage.foldername(name))[1])::bigint));

-- Promesas: también cuentan los pagos de los préstamos propios
create or replace function public._cobro_evaluar_promesas(p_fecha date)
 returns integer language plpgsql security definer set search_path to 'public'
as $function$
declare tol int := coalesce((select valor from parametros where clave = 'cobro_promesa_dias'), 1)::int; n int;
begin
  update cobro_promesas pr set pagado = coalesce((
      select sum(p.monto) from cobro_pagos p
       where p.clave = pr.clave and p.fecha_pago >= (pr.creado_en at time zone 'America/Tegucigalpa')::date
         and p.fecha_pago <= pr.fecha + tol), 0) + coalesce((
      select sum(v.monto) from cobro_vc_pagos v
       where v.clave = pr.clave and v.fecha_pago >= (pr.creado_en at time zone 'America/Tegucigalpa')::date
         and v.fecha_pago <= pr.fecha + tol), 0)
   where pr.estado = 'pendiente';
  update cobro_promesas set estado = 'cumplida', auto = true, cerrada_en = now(),
         nota_cierre = 'Se detectó el pago en el reporte de cuotas'
   where estado = 'pendiente' and pagado >= monto * 0.95;
  get diagnostics n = row_count;
  update cobro_promesas set estado = 'incumplida', auto = true, cerrada_en = now(),
         nota_cierre = 'Pasó la fecha sin detectarse el pago completo' || case when pagado > 0 then ' (pagó L ' || round(pagado, 2) || ')' else '' end
   where estado = 'pendiente' and fecha + tol < p_fecha;
  return n;
end $function$;

-- ---------------------------------------------------------------- 4. registrar pagos (ficha y cobro usan la misma lógica)
create or replace function public._presta_pago_registrar(p_prestamo_id bigint, p_fecha date, p_monto numeric, p_banco text, p_descripcion text, p_comprobante_path text, p_comprobante_mime text, p_cancelacion boolean default false)
 returns jsonb language plpgsql security definer set search_path to 'public'
as $function$
declare pr prestamos; v_id bigint; v_ex numeric; v_tot numeric;
begin
  select * into pr from prestamos where id = p_prestamo_id;
  if pr.id is null then raise exception 'Préstamo no encontrado'; end if;
  if pr.origen <> 'propio' then raise exception 'Los pagos de los préstamos importados de YIT se registran en YIT'; end if;
  if pr.estado <> 'activo' then raise exception 'El préstamo no está activo'; end if;
  if coalesce(p_monto, 0) <= 0 then raise exception 'Escriba el monto del pago'; end if;
  if p_fecha is null or p_fecha > _presta_hoy() then raise exception 'La fecha del pago no puede ser futura'; end if;
  if p_fecha < pr.fecha_desembolso then raise exception 'La fecha del pago es anterior al desembolso'; end if;
  if nullif(trim(p_banco), '') is null then raise exception 'Elija el banco o caja'; end if;
  if nullif(trim(p_comprobante_path), '') is null then raise exception 'Suba el comprobante del pago'; end if;
  if split_part(p_comprobante_path, '/', 1) <> pr.cliente_id::text then raise exception 'Comprobante no válido'; end if;
  if coalesce(p_cancelacion, false) then
    if p_fecha < _presta_ultimo_pago(pr.id) then
      raise exception 'La cancelación no puede tener fecha anterior al último pago registrado (%)', to_char(_presta_ultimo_pago(pr.id), 'DD/MM/YYYY'); end if;
    select round(coalesce(sum(x.mora + x.interes + x.capital), 0), 2) into v_tot from _presta_liquidar(pr.id, p_fecha) x;
    if round(p_monto, 2) < v_tot - 0.005 then raise exception 'El monto no alcanza para cancelar el préstamo: a esa fecha son L %', to_char(v_tot, 'FM999,999,990.00'); end if;
  end if;
  insert into prestamos_abonos (prestamo_id, fecha, monto, banco, descripcion, comprobante_path, comprobante_mime, cancelacion)
  values (pr.id, p_fecha, round(p_monto, 2), trim(p_banco), nullif(trim(p_descripcion), ''), p_comprobante_path, p_comprobante_mime, coalesce(p_cancelacion, false))
  returning id into v_id;
  insert into prestamos_abonos_historial (abono_id, accion, despues) values (v_id, 'registro',
    jsonb_build_object('fecha', p_fecha, 'monto', round(p_monto, 2), 'banco', trim(p_banco), 'descripcion', nullif(trim(p_descripcion), ''), 'cancelacion', coalesce(p_cancelacion, false)));
  perform _presta_recalcular(pr.id);
  perform _cobro_evaluar_promesas(_presta_hoy());
  select excedente into v_ex from prestamos_abonos where id = v_id;
  return jsonb_build_object('id', v_id, 'excedente', v_ex, 'cancelado', (select estado = 'cancelado' from prestamos where id = pr.id));
end $function$;
revoke all on function public._presta_pago_registrar(bigint, date, numeric, text, text, text, text, boolean) from public, anon, authenticated;

create or replace function public.prestamo_pago_registrar(p_prestamo_id bigint, p_fecha date, p_monto numeric, p_banco text, p_descripcion text, p_comprobante_path text, p_comprobante_mime text, p_cancelacion boolean default false)
 returns jsonb language plpgsql security definer set search_path to 'public'
as $function$
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  return _presta_pago_registrar(p_prestamo_id, p_fecha, p_monto, p_banco, p_descripcion, p_comprobante_path, p_comprobante_mime, p_cancelacion);
end $function$;

-- Gestión de cobro: lee YIT + préstamos propios. "Ya pagó" en un préstamo propio registra el pago real con su comprobante.
create or replace function public.cobro_gestion_guardar(p_clave text, p_canal text, p_resultado text, p_comentario text DEFAULT NULL::text, p_promesa jsonb DEFAULT NULL::jsonb, p_pago jsonb DEFAULT NULL::jsonb)
 returns jsonb language plpgsql security definer set search_path to 'public'
as $function$
declare v_nombre text; v_cart smallint; v_dias int; v_saldo numeric; v_int numeric; g bigint; pr bigint := null;
  hoy date := _cobro_hoy(); v_fecha date; v_monto numeric; v_hora time;
  t_mora numeric := 0; t_int numeric := 0; t_cap numeric := 0; a_mora numeric; a_int numeric; a_cap numeric; resto numeric;
  v_pid bigint; v_pr prestamos; v_ab jsonb; s0 record; s1 record;
begin
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  if p_canal not in ('llamada', 'whatsapp', 'visita') then raise exception 'Elija el canal: llamada, WhatsApp o visita'; end if;
  if not exists (select 1 from cobro_resultados where codigo = p_resultado and activo) then raise exception 'Elija un resultado válido'; end if;
  select min(nombre), mode() within group (order by cartera_id), hoy - min(fecha_cuota) filter (where cuenta),
         sum(balance_total) filter (where cuenta), sum(int_pend) filter (where cuenta),
         coalesce(sum(mora), 0), coalesce(sum(greatest(0, int_pend - mora)), 0), coalesce(sum(cap_pend), 0)
    into v_nombre, v_cart, v_dias, v_saldo, v_int, t_mora, t_int, t_cap
    from cobro_q_actual where clave = p_clave;
  if v_nombre is null then
    select nombre, cartera_id into v_nombre, v_cart from cobro_p_actual where clave = p_clave order by prestamo_id is null, fecha desc limit 1;
  end if;
  if v_nombre is null then
    select nombre, cartera_id into v_nombre, v_cart from cobro_prestamos p join cobro_cargas c on c.id = p.carga_id where p.clave = p_clave order by c.fecha desc limit 1;
  end if;
  if v_nombre is null then raise exception 'Cliente no encontrado en los reportes de cobro'; end if;

  if p_resultado = 'promesa' then
    v_fecha := nullif(p_promesa->>'fecha', '')::date;
    v_monto := nullif(p_promesa->>'monto', '')::numeric;
    v_hora := nullif(p_promesa->>'hora', '')::time;
    if v_fecha is null or v_fecha < hoy then raise exception 'La fecha de la promesa debe ser de hoy en adelante'; end if;
    if v_fecha > hoy + 45 then raise exception 'La promesa no puede ser a más de 45 días'; end if;
    if v_monto is null or v_monto <= 0 then raise exception 'Ponga el monto que prometió pagar'; end if;
  elsif p_resultado = 'ya_pago' then
    v_monto := nullif(p_pago->>'monto', '')::numeric;
    v_fecha := coalesce(nullif(p_pago->>'fecha', '')::date, hoy);
    if v_monto is null or v_monto <= 0 then raise exception 'Ponga cuánto pagó el cliente'; end if;
    if v_fecha > hoy or v_fecha < hoy - 15 then raise exception 'La fecha del pago debe ser de los últimos 15 días'; end if;
    v_pid := nullif(p_pago->>'prestamo_id', '')::bigint;
    if v_pid is not null then
      -- Pago de un préstamo de VerifiCrédito: se registra de verdad (con comprobante) y se aplica a las cuotas
      select * into v_pr from prestamos where id = v_pid;
      if v_pr.id is null or v_pr.origen <> 'propio' or _cobro_clave_cli(v_pr.cliente_id) <> p_clave then raise exception 'El préstamo no es de este cliente'; end if;
      select coalesce(sum(pagado_mora), 0) m, coalesce(sum(pagado_interes), 0) i, coalesce(sum(pagado_capital), 0) c into s0 from prestamos_cuotas where prestamo_id = v_pid;
      v_ab := _presta_pago_registrar(v_pid, v_fecha, v_monto, p_pago->>'banco',
                coalesce(nullif(trim(coalesce(p_comentario, '')), ''), 'Registrado en cobro'), p_pago->>'comprobante_path', p_pago->>'comprobante_mime', false);
      select coalesce(sum(pagado_mora), 0) m, coalesce(sum(pagado_interes), 0) i, coalesce(sum(pagado_capital), 0) c into s1 from prestamos_cuotas where prestamo_id = v_pid;
      a_mora := s1.m - s0.m; a_int := s1.i - s0.i; a_cap := v_monto - a_mora - a_int;
      v_cart := coalesce(v_pr.cartera_id, v_cart);
    else
      a_mora := least(v_monto, t_mora); resto := v_monto - a_mora;
      a_int := least(resto, t_int); resto := resto - a_int;
      a_cap := resto;
    end if;
  end if;

  insert into cobro_gestiones (clave, nombre, cartera_id, canal, resultado, comentario, dias_atraso, saldo, interes,
                               pago_monto, pago_fecha, pago_mora, pago_interes, pago_capital)
  values (p_clave, v_nombre, v_cart, p_canal, p_resultado, nullif(trim(coalesce(p_comentario, '')), ''), greatest(v_dias, 0), v_saldo, v_int,
          case when p_resultado = 'ya_pago' then round(v_monto, 2) end, case when p_resultado = 'ya_pago' then v_fecha end,
          round(a_mora, 2), round(a_int, 2), round(a_cap, 2))
  returning id into g;

  if p_resultado = 'promesa' then
    update cobro_promesas set estado = 'cancelada', cerrada_en = now(), cerrada_por = auth.uid(), nota_cierre = 'Reemplazada por una nueva promesa'
     where clave = p_clave and estado = 'pendiente';
    insert into cobro_promesas (clave, nombre, cartera_id, gestion_id, fecha, hora, monto, comentario)
    values (p_clave, v_nombre, v_cart, g, v_fecha, v_hora, round(v_monto, 2), nullif(trim(coalesce(p_comentario, '')), ''))
    returning id into pr;
    update cobro_gestiones set promesa_id = pr where id = g;
  end if;
  if p_canal = 'visita' then
    update cobro_visitas set estado = 'hecha', gestion_id = g, resultado = p_resultado, cerrada_en = now(), cerrada_por = auth.uid()
     where clave = p_clave and estado = 'pendiente' and gestor_id = auth.uid();
  end if;
  return jsonb_build_object('id', g, 'promesa_id', pr, 'mora', round(a_mora, 2), 'interes', round(a_int, 2), 'capital', round(a_cap, 2),
                            'abono_id', v_ab->>'id', 'excedente', v_ab->'excedente', 'cancelado', v_ab->'cancelado');
end $function$;

create or replace function public.cobro_visita_programar(p_clave text, p_gestor uuid, p_fecha date, p_hora time without time zone DEFAULT NULL::time without time zone, p_motivo text DEFAULT NULL::text, p_nota text DEFAULT NULL::text)
 returns bigint language plpgsql security definer set search_path to 'public'
as $function$
declare v_nombre text; v_cart smallint; hoy date := _cobro_hoy(); r bigint;
begin
  if not (_soy_gestor() or tiene_rol('asesor', 'analista')) then raise exception 'Sin permiso para programar visitas'; end if;
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  if not exists (select 1 from perfiles where id = p_gestor and activo and rol <> 'gestor' and 'presencial' = any(coalesce(roles_extra, '{}'))) then
    raise exception 'Elija el gestor presencial'; end if;
  if p_fecha is null or p_fecha < hoy then raise exception 'La fecha de la visita debe ser de hoy en adelante'; end if;
  if p_fecha > hoy + 30 then raise exception 'La visita no puede ser a más de 30 días'; end if;
  if nullif(trim(coalesce(p_motivo, '')), '') is null then raise exception 'Elija el motivo de la visita'; end if;
  select min(nombre), mode() within group (order by cartera_id) into v_nombre, v_cart from cobro_q_actual where clave = p_clave;
  if v_nombre is null then
    select nombre, cartera_id into v_nombre, v_cart from cobro_p_actual where clave = p_clave order by prestamo_id is null, fecha desc limit 1;
  end if;
  if v_nombre is null then
    select nombre, cartera_id into v_nombre, v_cart from cobro_prestamos p join cobro_cargas c on c.id = p.carga_id where p.clave = p_clave order by c.fecha desc limit 1;
  end if;
  if v_nombre is null then raise exception 'Cliente no encontrado en los reportes de cobro'; end if;
  update cobro_visitas set estado = 'reprogramada', cerrada_en = now(), cerrada_por = auth.uid(), nota_cierre = 'Reemplazada por otra visita'
   where clave = p_clave and estado = 'pendiente';
  insert into cobro_visitas (clave, nombre, cartera_id, gestor_id, fecha, hora, motivo, nota)
  values (p_clave, v_nombre, v_cart, p_gestor, p_fecha, p_hora, trim(p_motivo), nullif(trim(coalesce(p_nota, '')), ''))
  returning id into r;
  return r;
end $function$;

-- ---------------------------------------------------------------- 5. pantalla de cobro (datos)
create or replace function public.cobro_datos()
 returns jsonb language plpgsql stable security definer set search_path to 'public'
as $function$
declare todos boolean := tiene_rol('asesor', 'analista'); mis smallint[] := '{}'; pres boolean := false; vk text[] := '{}';
  hoy date := _cobro_hoy(); v_ciclo date := _cobro_ciclo(_cobro_hoy()); v_fin date;
  cq bigint; cp bigint; cm bigint; v_mhoy boolean; tard numeric := coalesce((select valor from parametros where clave = 'cobro_dias_tardio'), 3);
begin
  if not todos then
    if _soy_gestor() then mis := _mis_carteras();
    elsif _soy_presencial() then
      pres := true;
      vk := array(select distinct v.clave from cobro_visitas v where v.gestor_id = auth.uid() and (v.estado = 'pendiente' or v.cerrada_en > now() - interval '14 days'));
    else raise exception 'Sin permiso'; end if;
  end if;
  v_fin := (v_ciclo + interval '1 month')::date - 1;
  select id into cq from cobro_cargas c where exists (select 1 from cobro_cuotas q where q.carga_id = c.id) order by fecha desc limit 1;
  select id into cp from cobro_cargas c where exists (select 1 from cobro_prestamos q where q.carga_id = c.id) order by fecha desc limit 1;
  select id into cm from cobro_cargas c where exists (select 1 from cobro_meta_cuotas q where q.carga_id = c.id and q.ciclo = v_ciclo) order by fecha desc limit 1;
  v_mhoy := coalesce((select fecha from cobro_cargas where id = cm) = hoy, false);

  return (
    with qa as materialized (select * from cobro_q_actual), pa as materialized (select * from cobro_p_actual),
    -- cuotas del ciclo de los préstamos propios (para la meta): lo cobrado es lo pagado de intereses
    vm as materialized (
      select p.cartera_id, p.clave, k.fecha fecha_cuota, k.interes, least(k.pagado_interes, k.interes) cob, greatest(k.interes - k.pagado_interes, 0) pend,
             k.pagada_en, p.nivelado,
             round(greatest(k.capital - k.pagado_capital, 0) + greatest(k.interes - k.pagado_interes, 0) + greatest(k.mora_cargo - k.pagado_mora, 0), 2) bt
        from (select v.*, v.tipo !~ '^PREST' nivelado from cobro_vc_p v) p join prestamos_cuotas k on k.prestamo_id = p.prestamo_id
       where k.fecha between least(v_ciclo, hoy - 35) and greatest(v_fin, hoy)
    ),
    cli as materialized (
      select clave, min(nombre) nombre, mode() within group (order by cartera_id) cartera_id from (
        select clave, nombre, cartera_id from qa
        union all
        select p.clave, p.nombre, p.cartera_id from pa p
         where (coalesce(p.balance_capital, 0) > 0.5 or coalesce(p.balance_total, 0) > 0.5)
           and not exists (select 1 from qa q where q.clave = p.clave)
      ) z group by clave
    ), vis as materialized (
      select * from cli where todos or cartera_id = any(mis) or clave = any(vk)
    ), hq0 as (
      select clave, round(sum(interes), 2) i, round(sum(balance_total), 2) bt, not bool_or(_cobro_cuenta(nivelado, balance_total, interes)) pag, false est
        from cobro_meta_cuotas where v_mhoy and carga_id = cm and fecha_cuota = hoy and clave in (select clave from vis) group by clave
      union all
      select clave, null, null, false, true
        from cobro_prestamos where not v_mhoy and carga_id = cp and clave in (select clave from vis) and _cobro_vence(tipo, dia_pago, hoy)
        group by clave
      union all
      select clave, round(sum(interes), 2), round(sum(bt), 2), not bool_or(_cobro_cuenta(nivelado, bt, interes)), false
        from vm where fecha_cuota = hoy and clave in (select clave from vis) group by clave
    ), hq as materialized (
      select clave, sum(i) i, sum(bt) bt, bool_and(pag) pag, bool_and(est) est from hq0 group by clave
    ), tel as materialized (
      -- Teléfono principal: el de fecha más reciente entre el sistema actual (reporte de contactos) y las solicitudes de VerifyCredit
      select distinct on (k) k, telefono from (
        select cliente_cod k, left(tel, 4) || '-' || right(tel, 4) telefono, coalesce(fecha, date '1900-01-01') f, case when nota ~* 'principal$' then 0 else 1 end o
          from hist_telefonos where fuente = 'actual' and rol = 'cliente'
        union all
        select _rf_key(nombre_cliente) k, telefono, (creado_en at time zone 'America/Tegucigalpa')::date, 2 from solicitudes where nullif(trim(telefono), '') is not null) s
      where k in (select clave from vis) order by k, f desc, o
    ), tl as materialized (
      select cliente_cod k, jsonb_agg(jsonb_build_array(tel, fecha, nota) order by fecha desc nulls last, (nota ~* 'principal$') desc, tel) l
      from hist_telefonos where fuente = 'actual' and rol = 'cliente' and cliente_cod in (select clave from vis) group by cliente_cod
    ), gs as materialized (
      select clave, count(*) n, bool_or((creado_en at time zone 'America/Tegucigalpa')::date = hoy) hoy
      from cobro_gestiones where clave in (select clave from vis) group by clave
    ), gu as materialized (
      select distinct on (clave) clave, creado_en, resultado, canal, comentario, autor_id
      from cobro_gestiones where clave in (select clave from vis) order by clave, creado_en desc
    ), prp as materialized (
      select distinct on (clave) * from cobro_promesas where estado = 'pendiente' and clave in (select clave from vis) order by clave, creado_en desc
    ), meta_c as materialized (
      select cartera_id, sum(meta) meta, sum(cob) cob from (
        select m.cartera_id, sum(m.interes) meta, sum(greatest(0, m.interes - m.int_pend)) cob
        from cobro_meta_cuotas m where m.carga_id = cm group by m.cartera_id
        union all
        select cartera_id, sum(interes), sum(cob) from vm where fecha_cuota between v_ciclo and v_fin group by cartera_id
      ) z group by cartera_id
    ), viejo_c as materialized (
      select cartera_id, sum(cob) cob from (
        select cartera_id, sum(interes) cob from cobro_pagos where fecha_pago >= v_ciclo and fecha_cuota < v_ciclo group by cartera_id
        union all
        select cartera_id, sum(interes) from cobro_vc_pagos where fecha_pago >= v_ciclo and fecha_cuota < v_ciclo group by cartera_id
      ) z group by cartera_id
    ), dias_m as (
      select c.id, c.fecha from cobro_cargas c
       where c.fecha >= hoy - 35 and c.fecha < hoy and exists (select 1 from cobro_meta_cuotas m where m.carga_id = c.id)
    ), obj as (
      select d.fecha f, m.clave, min(m.cartera_id) cart from dias_m d join cobro_meta_cuotas m on m.carga_id = d.id and m.fecha_cuota = d.fecha
       group by 1, 2 having bool_or(_cobro_cuenta(m.nivelado, m.balance_total, m.interes))
      union all
      select fecha_cuota, clave, min(cartera_id) from vm
       where fecha_cuota >= hoy - 35 and fecha_cuota < hoy and (pagada_en is null or pagada_en >= fecha_cuota) group by 1, 2
      union all
      select p.fecha, p.clave, p.cartera_id from cobro_promesas p
       where p.fecha >= hoy - 35 and p.fecha < hoy and p.estado <> 'cancelada' and (p.creado_en at time zone 'America/Tegucigalpa')::date < p.fecha
         and not (p.estado = 'cumplida' and (p.cerrada_en at time zone 'America/Tegucigalpa')::date <= p.fecha)
    ), obj1 as materialized (select f, clave, min(cart) cart from obj group by 1, 2)
    , qq as materialized (
      select clave, jsonb_agg(jsonb_build_array(fecha_cuota, modalidad, capital, interes, balance_total, int_pend, cap_pend, cuenta, mora, prestamo_id) order by fecha_cuota) q
      from qa where clave in (select clave from vis) group by clave
    ), pp as materialized (
      select clave, jsonb_agg(jsonb_build_array(tipo, fecha, capital, balance_capital, balance_total, dia_pago, balance_mora, prestamo_id, cliente_id) order by fecha) p
      from pa where clave in (select clave from vis) group by clave
    ), pgx as materialized (
      select clave, sum(n) n, sum(tardios) tardios, max(mx) mx from (
        select clave, count(*) n, count(*) filter (where dias > tard) tardios, max(dias) mx
        from cobro_pagos where clave in (select clave from vis) group by clave
        union all
        select clave, count(distinct (prestamo_id, cuota_numero)), count(distinct (prestamo_id, cuota_numero)) filter (where dias > tard), max(dias)
        from cobro_vc_pagos where clave in (select clave from vis) group by clave
      ) z group by clave
    ), fila as materialized (
      select v.clave, v.nombre, v.cartera_id, qq.q, pp.p, pgx.n pgn, pgx.tardios pgt, pgx.mx pgm,
             h.i hi, h.bt hbt, h.pag hpag, h.est hest, t.telefono, tl.l tels,
             gs.n gn, gs.hoy ghoy, gu.creado_en gen, gu.resultado gr, gu.canal gc, left(gu.comentario, 120) gcom, pf.nombre gautor,
             pr.id prid, pr.fecha prf, pr.hora prh, pr.monto prm, pr.pagado prp, pr.creado_en pren
      from vis v
      left join qq on qq.clave = v.clave left join pp on pp.clave = v.clave left join pgx on pgx.clave = v.clave
      left join hq h on h.clave = v.clave left join tel t on t.k = v.clave left join tl on tl.k = v.clave
      left join gs on gs.clave = v.clave left join gu on gu.clave = v.clave left join perfiles pf on pf.id = gu.autor_id
      left join prp pr on pr.clave = v.clave
    )
    select jsonb_build_object(
      'todos', todos, 'presencial', pres,
      'presenciales', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre) order by nombre), '[]') from perfiles where activo and rol <> 'gestor' and 'presencial' = any(coalesce(roles_extra, '{}'))),
      'carga', _cobro_puede_cargar(), 'hoy', hoy, 'yo', auth.uid(), 'admin', tiene_rol('admin'),
      'hoy_real', v_mhoy,
      'params', jsonb_build_object(
        'prest_min', coalesce((select valor from parametros where clave = 'cobro_prest_min'), 100),
        'prest_pct', coalesce((select valor from parametros where clave = 'cobro_prest_pct'), 20),
        'niv_min', coalesce((select valor from parametros where clave = 'cobro_niv_min'), 200),
        'dias_tardio', tard,
        'meta_gestiones', coalesce((select valor from parametros where clave = 'cobro_meta_gestiones'), 40)),
      'resultados', (select coalesce(jsonb_agg(jsonb_build_object('c', codigo, 'n', nombre, 'col', color, 'con', contacto, 'sis', sistema, 'act', activo,
                       'usos', (select count(*) from cobro_gestiones g where g.resultado = r.codigo)) order by orden, nombre), '[]') from cobro_resultados r),
      'carteras', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre) order by orden), '[]') from carteras where activa),
      'mias', to_jsonb(mis),
      'gestores', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'carteras', carteras) order by nombre), '[]')
                   from perfiles where activo and rol = 'gestor'),
      'plantillas', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'titulo', titulo, 'texto', texto, 'activo', activo) order by orden, id), '[]')
                     from cobro_plantillas where activo or todos),
      'cargas', (select coalesce(jsonb_agg(jsonb_build_object('fecha', c.fecha, 'en', c.cargado_en, 'por', (select nombre from perfiles where id = c.cargado_por),
                   'cuotas', c.archivo_cuotas, 'prestamos', c.archivo_prestamos, 'metas', c.archivo_metas, 'r', c.resumen) order by c.fecha desc), '[]')
                 from (select * from cobro_cargas order by fecha desc limit 10) c),
      'fecha_cuotas', (select fecha from cobro_cargas where id = cq),
      'fecha_prestamos', (select fecha from cobro_cargas where id = cp),
      'ciclo', jsonb_build_object('ini', v_ciclo, 'fin', v_fin,
        'fecha_meta', (select fecha from cobro_cargas where id = cm),
        'carteras', (select coalesce(jsonb_agg(jsonb_build_object('cartera_id', t.cartera_id, 'meta', round(t.meta, 2), 'cobrado_ciclo', round(t.cob, 2),
                        'pendiente', round(t.pend, 2), 'cuotas', t.n, 'pagadas', t.pag,
                        'cobrado_viejo', round(coalesce((select cob from viejo_c v where v.cartera_id is not distinct from t.cartera_id), 0), 2))), '[]')
                     from (select cartera_id, sum(meta) meta, sum(cob) cob, sum(pend) pend, sum(n) n, sum(pag) pag from (
                             select cartera_id, sum(interes) meta, sum(greatest(0, interes - int_pend)) cob, sum(int_pend) pend, count(*) n,
                                    count(*) filter (where balance_total <= 0.004) pag
                             from cobro_meta_cuotas where carga_id = cm and (todos or cartera_id = any(mis)) group by cartera_id
                             union all
                             select cartera_id, sum(interes), sum(cob), sum(pend), count(*), count(*) filter (where pagada_en is not null)
                             from vm where fecha_cuota between v_ciclo and v_fin and (todos or cartera_id = any(mis)) group by cartera_id) z
                           group by cartera_id) t)),
      'ranking', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'nombre', g.nombre, 'meta', r.meta, 'cob', r.cob) order by r.cob / nullif(r.meta, 0) desc nulls last), '[]')
                  from perfiles g, lateral (select sum(m.meta) meta, sum(m.cob) + coalesce(sum(v.cob), 0) cob
                                            from meta_c m left join viejo_c v on v.cartera_id = m.cartera_id where m.cartera_id = any(g.carteras)) r
                  where g.activo and g.rol = 'gestor' and r.meta > 0),
      'pagos_dia', (select coalesce(jsonb_agg(jsonb_build_object('fecha', fecha_pago, 'cartera_id', cartera_id, 'monto', m, 'interes', i, 'n', n) order by fecha_pago), '[]')
                    from (select fecha_pago, cartera_id, round(sum(monto), 2) m, round(sum(interes), 2) i, count(*) n from (
                            select fecha_pago, cartera_id, monto, interes from cobro_pagos where fecha_pago >= v_ciclo and (todos or cartera_id = any(mis))
                            union all
                            select fecha_pago, cartera_id, monto, interes from cobro_vc_pagos where fecha_pago >= v_ciclo and (todos or cartera_id = any(mis))) u
                          group by fecha_pago, cartera_id) z),
      'pagos_hoy', (select coalesce(jsonb_agg(jsonb_build_object('k', p.clave, 'nombre', p.nombre, 'monto', p.monto, 'interes', p.interes, 'completo', p.completo,
                        'cartera_id', p.cartera_id, 'pr', exists (select 1 from cobro_promesas x where x.clave = p.clave and x.estado = 'cumplida' and x.auto
                                                                  and (x.cerrada_en at time zone 'America/Tegucigalpa')::date >= p.fecha_pago)) order by p.monto desc), '[]')
                    from (select clave, min(nombre) nombre, sum(monto) monto, sum(interes) interes, bool_and(completo) completo, min(cartera_id) cartera_id, max(fecha_pago) fecha_pago from (
                            select clave, nombre, monto, interes, completo, cartera_id, fecha_pago from cobro_pagos where carga_id = cq and (todos or cartera_id = any(mis))
                            union all
                            select clave, nombre, monto, interes, coalesce(completo, false), cartera_id, fecha_pago from cobro_vc_pagos where fecha_pago = hoy and (todos or cartera_id = any(mis))) u
                          group by clave) p),
      'actividad', (select coalesce(jsonb_agg(jsonb_build_object('a', autor_id, 'f', f, 'n', n, 'cli', cli, 'con', con, 'pro', pro, 'ult', ult)), '[]')
                    from (select autor_id, (creado_en at time zone 'America/Tegucigalpa')::date f, count(*) n, count(distinct clave) cli,
                                 count(*) filter (where resultado in (select codigo from cobro_resultados where contacto)) con,
                                 count(*) filter (where resultado = 'promesa') pro, max(creado_en) ult
                          from cobro_gestiones
                          where creado_en >= now() - interval '35 days' and (todos or autor_id = auth.uid() or cartera_id = any(mis))
                          group by 1, 2) a),
      'metas_dia', (select coalesce(jsonb_agg(jsonb_build_object('a', a, 'f', f, 'meta', meta, 'hechas', hechas)), '[]')
                    from (select g.id a, o.f, count(*) meta,
                                 count(*) filter (where exists (select 1 from cobro_gestiones x where x.clave = o.clave
                                                                  and (x.creado_en at time zone 'America/Tegucigalpa')::date = o.f)) hechas
                          from obj1 o join perfiles g on g.activo and g.rol = 'gestor' and o.cart = any(g.carteras)
                          where todos or g.id = auth.uid()
                          group by 1, 2) z),
      'prom_hoy', (select coalesce(jsonb_agg(jsonb_build_object('k', p.clave, 'estado', p.estado, 'monto', p.monto, 'hora', p.hora)), '[]')
                   from cobro_promesas p
                   where p.fecha = hoy and p.estado <> 'cancelada' and (p.creado_en at time zone 'America/Tegucigalpa')::date < hoy
                     and p.clave in (select clave from vis)),
      'promesas_7d', (select jsonb_build_object('cumplidas', count(*) filter (where estado = 'cumplida'), 'incumplidas', count(*) filter (where estado = 'incumplida'))
                      from cobro_promesas where cerrada_en >= now() - interval '7 days' and estado in ('cumplida','incumplida') and (todos or cartera_id = any(mis))),
      'clientes', (select coalesce(jsonb_agg(jsonb_build_object(
          'k', f.clave, 'nombre', f.nombre, 'cartera_id', f.cartera_id, 'q', f.q, 'p', f.p,
          'pg', jsonb_build_object('n', coalesce(f.pgn, 0), 'tardios', coalesce(f.pgt, 0), 'max', f.pgm),
          'hq', case when f.hpag is not null then jsonb_build_object('i', f.hi, 'bt', f.hbt, 'pag', f.hpag, 'est', f.hest) end,
          'tel', f.telefono, 'tl', f.tels,
          'g', case when f.gn is not null then jsonb_build_object('n', f.gn, 'hoy', f.ghoy, 'en', f.gen, 'r', f.gr, 'canal', f.gc, 'com', f.gcom, 'autor', f.gautor) end,
          'pr', case when f.prid is not null then jsonb_build_object('id', f.prid, 'fecha', f.prf, 'hora', f.prh, 'monto', f.prm, 'pagado', f.prp, 'en', f.pren) end,
          'vp', (select jsonb_build_object('id', v.id, 'fecha', v.fecha, 'hora', v.hora, 'motivo', v.motivo, 'nota', v.nota, 'g', v.gestor_id) from cobro_visitas v where v.clave = f.clave and v.estado = 'pendiente' order by v.fecha limit 1)
        ) order by f.nombre), '[]') from fila f)
    ));
end $function$;

-- ---------------------------------------------------------------- 6. detalle del cliente en cobro
create or replace function public.cobro_cliente(p_clave text)
 returns jsonb language plpgsql stable security definer set search_path to 'public'
as $function$
begin
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  return jsonb_build_object(
    'gestiones', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'en', g.creado_en, 'canal', g.canal, 'r', g.resultado, 'com', g.comentario,
                    'autor', (select nombre from perfiles where id = g.autor_id), 'dias', g.dias_atraso, 'saldo', g.saldo, 'pr', g.promesa_id,
                    'pm', g.pago_monto, 'pf', g.pago_fecha, 'pmo', g.pago_mora, 'pi', g.pago_interes, 'pc', g.pago_capital) order by g.creado_en desc), '[]')
                  from cobro_gestiones g where g.clave = p_clave),
    'promesas', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'en', p.creado_en, 'fecha', p.fecha, 'hora', p.hora, 'monto', p.monto, 'estado', p.estado,
                    'pagado', p.pagado, 'auto', p.auto, 'cerrada_en', p.cerrada_en, 'nota', p.nota_cierre, 'com', p.comentario,
                    'autor', (select nombre from perfiles where id = p.autor_id)) order by p.creado_en desc), '[]')
                 from cobro_promesas p where p.clave = p_clave),
    'visitas', (select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'fecha', v.fecha, 'hora', v.hora, 'motivo', v.motivo, 'nota', v.nota, 'estado', v.estado,
                    'en', v.creado_en, 'cerrada_en', v.cerrada_en, 'res', v.resultado, 'nota_cierre', v.nota_cierre, 'g', v.gestor_id, 'por_id', v.programada_por,
                    'gestor', (select nombre from perfiles where id = v.gestor_id), 'por', (select nombre from perfiles where id = v.programada_por)) order by v.creado_en desc), '[]')
                from cobro_visitas v where v.clave = p_clave),
    'pagos', (select coalesce(jsonb_agg(jsonb_build_object('f', f, 'q', q, 'm', m, 'i', i, 'd', d, 'c', c, 'vc', vc) order by f desc, q), '[]') from (
                select fecha_pago f, fecha_cuota q, monto m, interes i, dias d, completo c, false vc from cobro_pagos where clave = p_clave
                union all
                select fecha_pago, fecha_cuota, monto, interes, dias, completo, true from cobro_vc_pagos where clave = p_clave) z),
    -- préstamos de VerifiCrédito del cliente: para registrar el pago con comprobante desde cobro
    'vc', (select coalesce(jsonb_agg(jsonb_build_object('id', p.id, 'cliente_id', p.cliente_id, 'estado', p.estado, 'cartera_id', p.cartera_id,
              'tipo', _cobro_vc_mod(p.modalidad, p.frecuencia), 'monto', p.monto, 'fecha', p.fecha_desembolso, 'saldo_total', p.saldo_total,
              'saldo_capital', p.saldo_capital, 'saldo_mora', p.saldo_mora,
              'al_dia', (select round(coalesce(sum(greatest(k.capital - k.pagado_capital, 0) + greatest(k.interes - k.pagado_interes, 0) + greatest(k.mora_cargo - k.pagado_mora, 0)), 0), 2)
                           from prestamos_cuotas k where k.prestamo_id = p.id and k.pagada_en is null and k.fecha <= _cobro_hoy()),
              'proxima', (select jsonb_build_object('fecha', k.fecha, 'monto', round(greatest(k.capital - k.pagado_capital, 0) + greatest(k.interes - k.pagado_interes, 0) + greatest(k.mora_cargo - k.pagado_mora, 0), 2))
                            from prestamos_cuotas k where k.prestamo_id = p.id and k.pagada_en is null and k.fecha > _cobro_hoy() order by k.fecha limit 1),
              'abonos', (select coalesce(jsonb_agg(jsonb_build_object('fecha', a.fecha, 'monto', a.monto, 'banco', a.banco, 'conciliado', a.conciliado,
                            'por', (select nombre from perfiles where id = a.creado_por)) order by a.fecha desc, a.id desc), '[]')
                           from (select * from prestamos_abonos a where a.prestamo_id = p.id and not a.anulado order by a.fecha desc, a.id desc limit 5) a)
            ) order by p.fecha_desembolso desc), '[]')
            from prestamos p join clientes c on c.id = p.cliente_id
           where p.origen = 'propio' and p.estado = 'activo' and not coalesce(c.es_prueba, false)
             and coalesce(nullif(trim(c.cod_yit), ''), _rf_key(c.nombre)) = p_clave),
    'nivelado', (select coalesce(jsonb_agg(jsonb_build_object('en', g.creado_en, 'r', g.resultado, 'nota', g.nota, 'autor', (select nombre from perfiles where id = g.autor_id)) order by g.creado_en desc), '[]')
                 from niv_gestiones g join niv_prestamos n on n.id = g.prestamo_id where n.clave = p_clave),
    'dni', (select s.dni from solicitudes s where _rf_key(s.nombre_cliente) = p_clave and nullif(trim(s.dni), '') is not null order by s.creado_en desc limit 1),
    'sols', (select coalesce(jsonb_agg(jsonb_build_object('codigo', s.codigo, 'tipo', s.tipo, 'estado', s.estado, 'en', s.creado_en) order by s.creado_en desc), '[]')
             from (select * from solicitudes s where _rf_key(s.nombre_cliente) = p_clave order by s.creado_en desc limit 5) s),
    'refi', (select jsonb_build_object('limite', r.limite, 'aplica', r.aplica, 'bloqueado', r.bloqueado, 'motivo', r.motivo_bloqueo, 'com', r.comentario)
             from refi_clientes r where r.clave = p_clave),
    'pres', (select jsonb_build_object('ultima', p.ultima, 'en', p.en_presencial,
               'hasta', p.ultima + coalesce((select valor from parametros where clave = 'refi_dias_presencial'), 60)::int)
             from refi_presencial p where p.clave = p_clave)
  );
end $function$;

-- ---------------------------------------------------------------- 7. ficha del cliente: la cartera sale del préstamo de VerifiCrédito
create or replace function public.cliente_ficha_extra(p_id bigint)
 returns jsonb language plpgsql stable security definer set search_path to 'public'
as $function$
declare v_rt text; v_rn text; v_ref bigint; v_dni text; v_nom text; v_cid smallint; v_de text; v_act jsonb;
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
  select referente_telefono, referente_nombre, regexp_replace(coalesce(dni, ''), '\D', '', 'g'), nombre
    into v_rt, v_rn, v_dni, v_nom from clientes where id = p_id;
  if length(_cl_tel(v_rt)) = 8 then
    select id into v_ref from clientes where id <> p_id and (_cl_tel(telefono) = _cl_tel(v_rt) or _cl_tel(telefono2) = _cl_tel(v_rt)) order by es_prueba, id limit 1;
  end if;
  if v_ref is null and nullif(trim(v_rn), '') is not null then
    select id into v_ref from clientes where id <> p_id and _cl_norm(nombre) = _cl_norm(v_rn) order by es_prueba, id limit 1;
  end if;
  select cartera_id into v_cid from prestamos where cliente_id = p_id and origen = 'propio' and estado = 'activo' and cartera_id is not null
   order by fecha_desembolso desc, id desc limit 1;
  if v_cid is not null then v_de := 'Préstamo de VerifiCrédito'; end if;
  if v_cid is null then
    v_cid := cartera_sugerida(v_nom);
    if v_cid is not null then v_de := 'Lista de préstamos'; end if;
  end if;
  if v_cid is null then
    v_act := _cli_actual(nullif(v_dni, ''), v_nom);
    v_cid := _cartera_por_nombre(v_act->>'cartera');
    if v_cid is not null then v_de := 'YIT'; end if;
  end if;
  if v_cid is null and length(v_dni) = 13 then
    select cartera_id into v_cid from solicitudes where regexp_replace(coalesce(dni, ''), '\D', '', 'g') = v_dni and cartera_id is not null order by creado_en desc limit 1;
    if v_cid is not null then v_de := 'Última solicitud'; end if;
  end if;
  return jsonb_build_object(
    'referente_cliente_id', v_ref,
    'cartera', case when v_cid is not null then jsonb_build_object('id', v_cid, 'nombre', (select nombre from carteras where id = v_cid), 'de', v_de)
                    when v_act->>'cartera' is not null then jsonb_build_object('id', null, 'nombre', btrim(v_act->>'cartera'), 'de', 'YIT') end,
    'cartera_editable', exists (select 1 from prestamos where cliente_id = p_id and origen = 'propio' and estado = 'activo') and tiene_rol('asesor', 'analista'),
    'cartera_cambios', (select coalesce(jsonb_agg(jsonb_build_object('en', h.en, 'antes', (select nombre from carteras where id = h.antes),
                          'despues', (select nombre from carteras where id = h.despues), 'por', (select nombre from perfiles where id = h.por)) order by h.en desc), '[]')
                        from (select * from prestamos_cartera_historial where cliente_id = p_id order by en desc limit 10) h),
    'abonos', (select coalesce(jsonb_object_agg(a.id::text, jsonb_build_object(
        'creado_en', a.creado_en, 'conciliado_en', a.conciliado_en, 'cancelacion', a.cancelacion,
        'por', (select nombre from perfiles where id = a.creado_por),
        'editado_por', (select nombre from perfiles where id = a.editado_por),
        'anulado_por', (select nombre from perfiles where id = a.anulado_por),
        'conciliado_por', (select nombre from perfiles where id = a.conciliado_por),
        'detalle', (select coalesce(jsonb_agg(jsonb_build_object(
            'cuota', g.cuota_numero, 'fecha_cuota', (select q.fecha from prestamos_cuotas q where q.prestamo_id = a.prestamo_id and q.numero = g.cuota_numero),
            'capital', g.capital, 'interes', g.interes, 'mora', g.mora, 'total', g.total, 'dias_tarde', g.dias_tarde
          ) order by g.cuota_numero nulls last, g.id), '[]') from prestamos_pagos g where g.abono_id = a.id)
      )), '{}') from prestamos_abonos a join prestamos pr on pr.id = a.prestamo_id where pr.cliente_id = p_id)
  );
end $function$;

-- ---------------------------------------------------------------- 8. supervisión: la meta del gestor suma las cuotas de VerifiCrédito
create or replace function public.cobro_extra()
 returns jsonb language plpgsql stable security definer set search_path to 'public'
as $function$
declare todos boolean := tiene_rol('asesor', 'analista'); mis smallint[] := '{}';
  hoy date := _cobro_hoy(); v_ciclo date := _cobro_ciclo(_cobro_hoy()); v_fin date := (_cobro_ciclo(_cobro_hoy()) + interval '1 month')::date - 1; cm bigint;
begin
  if not todos then
    if not _soy_gestor() then raise exception 'Sin permiso'; end if;
    mis := _mis_carteras();
  end if;
  select id into cm from cobro_cargas c where exists (select 1 from cobro_meta_cuotas q where q.carga_id = c.id and q.ciclo = v_ciclo) order by fecha desc limit 1;
  return (
    with ms as (
      select distinct on (cartera_id) cartera_id, meta, fecha from cobro_meta_sistema where ciclo = v_ciclo order by cartera_id, fecha desc
    ), vmeta as (
      select v.cartera_id, sum(k.interes) i from cobro_vc_p v join prestamos_cuotas k on k.prestamo_id = v.prestamo_id
       where k.fecha between v_ciclo and v_fin group by v.cartera_id
    )
    select jsonb_build_object(
    'cobrado', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'nombre', g.nombre, 'carteras', g.carteras,
                  'meta', round(coalesce((select sum(interes) from cobro_meta_cuotas m where m.carga_id = cm and m.cartera_id = any(g.carteras)), 0)
                              + coalesce((select sum(i) from vmeta where vmeta.cartera_id = any(g.carteras)), 0), 2),
                  'meta_cierre', (select sum(meta) from ms where ms.cartera_id = any(g.carteras)),
                  'fecha', c.fecha, 'im', c.interes_mora, 'mora', c.mora, 'cap', c.capital, 'usuario', c.usuario_txt) order by g.nombre), '[]')
                from perfiles g
                left join lateral (select * from cobro_cobrado x where x.gestor_id = g.id and x.ciclo = v_ciclo order by x.fecha desc limit 1) c on true
                where g.activo and g.rol = 'gestor'),
    'meta_sis', (select coalesce(jsonb_agg(jsonb_build_object('cartera_id', cartera_id, 'meta', meta, 'fecha', fecha)), '[]') from ms),
    'pagos_rep', (select coalesce(jsonb_agg(jsonb_build_object('a', autor_id, 'n', n, 'monto', m, 'mora', mo, 'interes', i, 'capital', c)), '[]')
                  from (select autor_id, count(*) n, sum(pago_monto) m, sum(pago_mora) mo, sum(pago_interes) i, sum(pago_capital) c
                        from cobro_gestiones where resultado = 'ya_pago' and (creado_en at time zone 'America/Tegucigalpa')::date = hoy
                          and (todos or cartera_id = any(mis)) group by autor_id) z),
    'pagos_rep_cart', (select coalesce(jsonb_agg(jsonb_build_object('cartera_id', cartera_id, 'hoy_n', hn, 'hoy_m', hm, 'hoy_mi', hmi,
                          'cic_n', cn, 'cic_m', cmo, 'cic_mi', cmi, 'cic_cap', ccap)), '[]')
                       from (select cartera_id,
                                    count(*) filter (where (creado_en at time zone 'America/Tegucigalpa')::date = hoy) hn,
                                    coalesce(sum(pago_monto) filter (where (creado_en at time zone 'America/Tegucigalpa')::date = hoy), 0) hm,
                                    coalesce(sum(coalesce(pago_mora, 0) + coalesce(pago_interes, 0)) filter (where (creado_en at time zone 'America/Tegucigalpa')::date = hoy), 0) hmi,
                                    count(*) cn, coalesce(sum(pago_monto), 0) cmo, coalesce(sum(coalesce(pago_mora, 0) + coalesce(pago_interes, 0)), 0) cmi,
                                    coalesce(sum(pago_capital), 0) ccap
                             from cobro_gestiones
                             where resultado = 'ya_pago' and (creado_en at time zone 'America/Tegucigalpa')::date >= v_ciclo
                               and (todos or cartera_id = any(mis)) group by cartera_id) z),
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
    'incumplidas', (select coalesce(jsonb_agg(jsonb_build_object('k', p.clave, 'nombre', p.nombre, 'cartera_id', p.cartera_id, 'monto', p.monto,
                       'fecha', p.fecha, 'en', p.cerrada_en, 'autor', (select nombre from perfiles where id = p.autor_id)) order by p.monto desc), '[]')
                    from cobro_promesas p
                    where p.estado = 'incumplida' and p.cerrada_en >= now() - interval '3 days' and (todos or p.cartera_id = any(mis))
                      and not exists (select 1 from cobro_gestiones g where g.clave = p.clave and g.creado_en > p.cerrada_en)
                      and not exists (select 1 from cobro_promesas q where q.clave = p.clave and q.estado = 'pendiente'))
  ));
end $function$;

-- ---------------------------------------------------------------- 9. reporte de cuotas (pestaña Reportes de cobro)
-- VerifiCrédito: todas las cuotas del rango con lo pagado. YIT: las cuotas del ciclo (reporte de metas) y las vencidas del último
-- reporte de cuotas, sin repetir (YIT no manda las cuotas futuras de otros ciclos).
create or replace function public.cobro_reporte_cuotas(p_desde date, p_hasta date)
 returns jsonb language plpgsql stable security definer set search_path to 'public'
as $function$
declare todos boolean := tiene_rol('asesor', 'analista'); mis smallint[] := '{}'; hoy date := _cobro_hoy(); v_cargas bigint[];
begin
  if not todos then
    if _soy_gestor() then mis := _mis_carteras(); else raise exception 'Sin permiso'; end if;
  end if;
  if p_desde is null or p_hasta is null or p_hasta < p_desde then raise exception 'Elija el rango de fechas'; end if;
  if p_hasta - p_desde > 92 then raise exception 'El rango puede ser de hasta 3 meses'; end if;
  -- último reporte de metas de cada ciclo del rango
  select array_agg(x.id) into v_cargas from (
    select (select c.id from cobro_cargas c where exists (select 1 from cobro_meta_cuotas q where q.carga_id = c.id and q.ciclo = g.ciclo) order by c.fecha desc limit 1) id
      from (select distinct _cobro_ciclo(d::date) ciclo from generate_series(p_desde, p_hasta, interval '1 day') d) g) x where x.id is not null;
  return jsonb_build_object('desde', p_desde, 'hasta', p_hasta, 'hoy', hoy,
    'filas', (select coalesce(jsonb_agg(jsonb_build_array(o, clave, nombre, cartera_id, modalidad, fecha, n, capital, interes, mora, pagado, pendiente, pagada_en) order by fecha, nombre), '[]') from (
      select 'vc' o, coalesce(nullif(trim(c.cod_yit), ''), _rf_key(c.nombre)) clave, c.nombre, p.cartera_id, _cobro_vc_mod(p.modalidad, p.frecuencia) modalidad,
             k.fecha, k.numero n, k.capital, k.interes, k.mora_cargo mora,
             round(k.pagado_capital + k.pagado_interes + k.pagado_mora, 2) pagado,
             case when p.estado = 'cancelado' and k.pagada_en is null then 0
                  else round(greatest(k.capital - k.pagado_capital, 0) + greatest(k.interes - k.pagado_interes, 0) + greatest(k.mora_cargo - k.pagado_mora, 0), 2) end pendiente,
             coalesce(k.pagada_en, case when p.estado = 'cancelado' then (select max(a.fecha) from prestamos_abonos a where a.prestamo_id = p.id and not a.anulado) end) pagada_en
        from prestamos p join clientes c on c.id = p.cliente_id join prestamos_cuotas k on k.prestamo_id = p.id
       where p.origen = 'propio' and not coalesce(c.es_prueba, false) and k.fecha between p_desde and p_hasta
         and (todos or p.cartera_id = any(mis))
      union all
      select 'yit', m.clave, m.nombre, m.cartera_id, m.modalidad, m.fecha_cuota, null, m.capital, m.interes, null,
             round(greatest(m.capital + m.interes - m.balance_total, 0), 2), round(m.balance_total, 2), null
        from cobro_meta_cuotas m
       where m.carga_id = any(coalesce(v_cargas, '{}')) and m.fecha_cuota between p_desde and p_hasta and (todos or m.cartera_id = any(mis))
      union all
      select 'yit', q.clave, q.nombre, q.cartera_id, q.modalidad, q.fecha_cuota, null, q.capital, q.interes, q.mora,
             round(greatest(q.capital + q.interes - q.balance_cuota, 0), 2), round(q.balance_total, 2), null
        from cobro_q_actual q
       where q.prestamo_id is null and q.fecha_cuota between p_desde and p_hasta and (todos or q.cartera_id = any(mis))
         and not exists (select 1 from cobro_meta_cuotas m where m.carga_id = any(coalesce(v_cargas, '{}')) and m.clave = q.clave and m.fecha_cuota = q.fecha_cuota)
    ) z));
end $function$;
