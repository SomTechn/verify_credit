-- Préstamos copiados de YIT con plan y pagos (yit_plan_completo): cada carga diaria de Cobro los deja igual que YIT.
-- Pedido de Somar 26-dic-2026 ("Probar con los 67"). Mientras el préstamo siga en YIT, YIT manda:
--  * Saldo de capital y mora: de la lista de préstamos de esa carga (mismo cliente, desembolso ±1 día por la hora UTC de YIT, mismo monto).
--  * Cuotas vencidas: el pendiente es el "Balance total" del reporte de cuotas (en solo interés también el interés de la cuota); la cuota vencida que ya no sale en el reporte quedó pagada.
--  * Pago detectado: baja de capital + baja de intereses (Balance total) entre una carga y la siguiente; se anota en el historial de pagos
--    del préstamo (prestamos_yit_pagos, documento "Reporte de YIT"), con la fecha del reporte. No entra a caja.
-- No toca préstamos pasados a VerifyCredit (inicio_vc), propios ni de prueba. Si el plan de YIT cambió, el cliente tiene dos préstamos que no se
-- pueden separar o su cartera no vino en el reporte ese día, no toca las cuotas y lo avisa en el resumen de la carga.
-- Todo cambio queda en yit_espejo_log y se puede deshacer por carga (_yit_espejo_deshacer).

alter table public.prestamos add column if not exists yit_espejo_fecha date;
alter table public.prestamos_yit_pagos add column if not exists carga_id bigint references public.cobro_cargas(id) on delete set null;
create unique index if not exists prestamos_yit_pagos_carga_uq on public.prestamos_yit_pagos (prestamo_id, carga_id) where carga_id is not null;

create table if not exists public.yit_espejo_log (
  id bigserial primary key,
  carga_id bigint not null,
  prestamo_id bigint not null references public.prestamos(id) on delete cascade,
  numero int,               -- null = datos del préstamo
  antes jsonb not null,
  despues jsonb,
  en timestamptz not null default now()
);
create index if not exists yit_espejo_log_cp on public.yit_espejo_log (carga_id, prestamo_id);
alter table public.yit_espejo_log enable row level security;
revoke all on public.yit_espejo_log from anon, authenticated;

create or replace function public._yit_tnorm(p text) returns text language sql immutable as
$$ select regexp_replace(upper(split_part(coalesce(p, ''), '/', 1)), '[^A-Z]', '', 'g') $$;

-- Deja el préstamo como estaba antes de aplicar esa carga
create or replace function public._yit_espejo_deshacer(p_carga bigint, p_prestamo bigint) returns void
language plpgsql security definer set search_path to 'public' as $$
declare g record;
begin
  for g in select * from yit_espejo_log where carga_id = p_carga and prestamo_id = p_prestamo order by id desc loop
    if g.numero is null then
      update prestamos set saldo_capital = (g.antes->>'saldo_capital')::numeric, saldo_cuotas = (g.antes->>'saldo_cuotas')::numeric,
        saldo_mora = (g.antes->>'saldo_mora')::numeric, saldo_total = (g.antes->>'saldo_total')::numeric, saldo_en = (g.antes->>'saldo_en')::date,
        estado = g.antes->>'estado', cartera_id = (g.antes->>'cartera_id')::smallint, yit_espejo_fecha = (g.antes->>'yit_espejo_fecha')::date
      where id = p_prestamo;
    else
      update prestamos_cuotas set yit_balance = (g.antes->>'yit_balance')::numeric, mora = (g.antes->>'mora')::numeric,
        cap_pendiente = (g.antes->>'cap_pendiente')::numeric, int_pendiente = (g.antes->>'int_pendiente')::numeric,
        pagada_en = (g.antes->>'pagada_en')::date, yit_dias = (g.antes->>'yit_dias')::int,
        interes = coalesce((g.antes->>'interes')::numeric, interes), cuota = coalesce((g.antes->>'cuota')::numeric, cuota)
      where prestamo_id = p_prestamo and numero = g.numero;
    end if;
  end loop;
  delete from yit_espejo_log where carga_id = p_carga and prestamo_id = p_prestamo;
  delete from prestamos_yit_pagos where carga_id = p_carga and prestamo_id = p_prestamo;
end $$;

create or replace function public._yit_espejo(p_carga bigint, p_simular boolean default false) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare
  v_fecha date; v_ini date; t record; l record; v_nl int; v_tl text; v_cart_ok boolean; v_otro_lista boolean;
  v_amb int; v_sinplan int; v_pago numeric; v_cap_old numeric; v_ivenc numeric; v_cnt int;
  n_ok int := 0; n_cu int := 0; n_pg int := 0; v_monto numeric := 0;
  v_no_lista jsonb := '[]'; v_dudosos jsonb := '[]'; v_plan jsonb := '[]'; v_sin_rep jsonb := '[]'; v_det jsonb := '[]';
begin
  select fecha, (substring(coalesce(archivo_cuotas, '') from '(\d{4}-\d{2}-\d{2})'))::date into v_fecha, v_ini from cobro_cargas where id = p_carga;
  if v_fecha is null or not exists (select 1 from cobro_prestamos where carga_id = p_carga) then
    return jsonb_build_object('aplicados', 0);
  end if;
  create temp table if not exists _ye_r (clave text, t text, fecha_cuota date, capital numeric, interes numeric, bt numeric, mora numeric, cartera_id smallint) on commit drop;
  create temp table if not exists _ye_l (clave text, t text, fecha date, capital numeric, balance_capital numeric, balance_mora numeric, balance_total numeric, cartera_id smallint) on commit drop;
  create temp table if not exists _ye_k (numero int, fecha date, capital numeric, bal_old numeric, mora_old numeric, bal_new numeric, mora_new numeric, cambia boolean, int_old numeric, int_new numeric) on commit drop;
  truncate _ye_r; truncate _ye_l;
  insert into _ye_r select clave, _yit_tnorm(modalidad), fecha_cuota, capital, interes, balance_total, coalesce(mora, 0), cartera_id from cobro_cuotas where carga_id = p_carga
    union all select clave, _yit_tnorm(modalidad), fecha_cuota, capital, interes, balance_total, coalesce(mora, 0), cartera_id from inc_cuotas where carga_id = p_carga;
  insert into _ye_l select clave, _yit_tnorm(tipo), fecha, capital, balance_capital, coalesce(balance_mora, 0), balance_total, cartera_id from cobro_prestamos where carga_id = p_carga
    union all select clave, _yit_tnorm(tipo), fecha, capital, balance_capital, coalesce(balance_mora, 0), balance_total, cartera_id from inc_prestamos where carga_id = p_carga;

  for t in
    select p.id, p.modalidad, p.fecha_desembolso, p.monto, p.yit_espejo_fecha, (p.creado_en at time zone 'America/Tegucigalpa')::date copia,
           coalesce(nullif(trim(c.cod_yit), ''), _rf_key(c.nombre)) clave, c.nombre
      from prestamos p join clientes c on c.id = p.cliente_id
     where p.origen = 'importado_yit' and p.yit_plan_completo and p.estado = 'activo' and p.inicio_vc is null and not coalesce(c.es_prueba, false)
     order by p.id
  loop
    -- la copia ya trae lo de ese día; una carga vieja no pisa una más nueva
    if v_fecha <= t.copia or (t.yit_espejo_fecha is not null and v_fecha < t.yit_espejo_fecha) then continue; end if;
    if t.yit_espejo_fecha = v_fecha and not p_simular then perform _yit_espejo_deshacer(p_carga, t.id); end if;

    select count(*) into v_nl from _ye_l x where x.clave = t.clave and abs(x.fecha - t.fecha_desembolso) <= 1 and round(x.capital) = round(t.monto);
    if v_nl = 0 then v_no_lista := v_no_lista || jsonb_build_object('prestamo_id', t.id, 'nombre', t.nombre); continue; end if;
    if v_nl > 1 then v_dudosos := v_dudosos || jsonb_build_object('prestamo_id', t.id, 'nombre', t.nombre, 'por', 'dos préstamos iguales en YIT'); continue; end if;
    select * into l from _ye_l x where x.clave = t.clave and abs(x.fecha - t.fecha_desembolso) <= 1 and round(x.capital) = round(t.monto);
    v_tl := l.t;
    v_otro_lista := exists (select 1 from _ye_l x where x.clave = t.clave and x.t = v_tl and not (abs(x.fecha - t.fecha_desembolso) <= 1 and round(x.capital) = round(t.monto)));
    -- la cartera del préstamo vino en el reporte de cuotas de ese día
    v_cart_ok := exists (select 1 from _ye_r r where r.cartera_id = l.cartera_id);
    -- cuotas del reporte que calzan con otro préstamo copiado del mismo cliente (misma fecha y capital): no se pueden separar
    select count(*) into v_amb from _ye_r r join prestamos_cuotas k on k.prestamo_id = t.id and k.fecha = r.fecha_cuota and abs(k.capital - r.capital) <= 1
     where r.clave = t.clave and r.t = v_tl and exists (
       select 1 from prestamos o join prestamos_cuotas ok on ok.prestamo_id = o.id and ok.fecha = r.fecha_cuota and abs(ok.capital - r.capital) <= 1
        where o.id <> t.id and o.cliente_id = (select cliente_id from prestamos where id = t.id) and o.estado = 'activo');
    -- cuotas del reporte de ese tipo que no están en ningún plan copiado del cliente: el plan cambió en YIT (si no hay otro préstamo de ese tipo)
    select count(*) into v_sinplan from _ye_r r
     where r.clave = t.clave and r.t = v_tl and not exists (
       select 1 from prestamos o join prestamos_cuotas ok on ok.prestamo_id = o.id and ok.fecha = r.fecha_cuota and abs(ok.capital - r.capital) <= 1
        where o.cliente_id = (select cliente_id from prestamos where id = t.id) and o.estado = 'activo' and o.yit_plan_completo);

    truncate _ye_k;
    insert into _ye_k
    select k.numero, k.fecha, k.capital, coalesce(k.yit_balance, 0), coalesce(k.mora, 0),
           coalesce(r.bt, 0), case when coalesce(r.mora, 0) > 0.009 then r.mora else coalesce(k.mora, 0) end, false,
           k.interes, case when t.modalidad = 'solo_interes' and r.interes is not null then r.interes else k.interes end
      from prestamos_cuotas k
      left join lateral (select sum(r.bt) bt, max(r.mora) mora, max(r.interes) interes from _ye_r r where r.clave = t.clave and r.t = v_tl and r.fecha_cuota = k.fecha and abs(r.capital - k.capital) <= 1) r on true
     where k.prestamo_id = t.id and k.fecha <= v_fecha and (r.bt is not null or (v_ini is not null and k.fecha >= v_ini));
    update _ye_k set cambia = abs(bal_new - bal_old) > 0.009 or abs(mora_new - mora_old) > 0.009 or abs(int_new - int_old) > 0.009;

    if not v_cart_ok then
      v_sin_rep := v_sin_rep || jsonb_build_object('prestamo_id', t.id, 'nombre', t.nombre);
      truncate _ye_k;
    elsif v_amb > 0 then
      v_dudosos := v_dudosos || jsonb_build_object('prestamo_id', t.id, 'nombre', t.nombre, 'por', 'cuotas iguales en dos préstamos');
      truncate _ye_k;
    elsif v_sinplan > 0 and not v_otro_lista then
      v_plan := v_plan || jsonb_build_object('prestamo_id', t.id, 'nombre', t.nombre);
      truncate _ye_k;
    end if;

    -- pago detectado: capital que bajó + intereses que bajaron + mora que bajó
    select saldo_capital into v_cap_old from prestamos where id = t.id;
    -- (la mora que YIT muestra en pantalla no viene en el reporte hasta que se cobra: el pendiente es el Balance total)
    select coalesce(sum(greatest(
             (case when t.modalidad = 'solo_interes' then bal_old else greatest(bal_old - least(bal_old, capital), 0) end)
           - (case when t.modalidad = 'solo_interes' then bal_new else greatest(bal_new - least(bal_new, capital), 0) end), 0)), 0),
           count(*) filter (where cambia)
      into v_pago, v_cnt from _ye_k;
    -- si no se tocaron cuotas (plan cambiado, etc.) solo cuenta la baja de capital
    v_pago := round(v_pago + greatest(coalesce(v_cap_old, 0) - coalesce(l.balance_capital, 0), 0), 2);

    v_det := v_det || jsonb_build_object('prestamo_id', t.id, 'nombre', t.nombre, 'cap_antes', v_cap_old, 'cap_yit', l.balance_capital,
               'cuotas_cambian', v_cnt, 'pago', v_pago);
    if p_simular then n_ok := n_ok + 1; n_cu := n_cu + v_cnt; if v_pago > 0.009 then n_pg := n_pg + 1; v_monto := v_monto + v_pago; end if; continue; end if;

    insert into yit_espejo_log (carga_id, prestamo_id, numero, antes)
    select p_carga, p.id, null, jsonb_build_object('saldo_capital', p.saldo_capital, 'saldo_cuotas', p.saldo_cuotas, 'saldo_mora', p.saldo_mora,
             'saldo_total', p.saldo_total, 'saldo_en', p.saldo_en, 'estado', p.estado, 'cartera_id', p.cartera_id, 'yit_espejo_fecha', p.yit_espejo_fecha)
      from prestamos p where p.id = t.id;
    insert into yit_espejo_log (carga_id, prestamo_id, numero, antes, despues)
    select p_carga, t.id, k.numero, jsonb_build_object('yit_balance', k.yit_balance, 'mora', k.mora, 'cap_pendiente', k.cap_pendiente,
             'int_pendiente', k.int_pendiente, 'pagada_en', k.pagada_en, 'yit_dias', k.yit_dias, 'interes', k.interes, 'cuota', k.cuota),
             jsonb_build_object('yit_balance', e.bal_new, 'mora', e.mora_new, 'interes', e.int_new)
      from prestamos_cuotas k join _ye_k e on e.numero = k.numero where k.prestamo_id = t.id and e.cambia;
    update prestamos_cuotas k set
        yit_balance = e.bal_new, mora = e.mora_new, interes = e.int_new,
        cuota = case when t.modalidad = 'solo_interes' then e.int_new else k.cuota end,
        cap_pendiente = case when t.modalidad = 'solo_interes' then 0 else least(e.bal_new, k.capital) end,
        int_pendiente = case when t.modalidad = 'solo_interes' then e.bal_new else greatest(e.bal_new - least(e.bal_new, k.capital), 0) end,
        pagada_en = case when e.bal_new <= 0.005 then coalesce(k.pagada_en, v_fecha) else null end,
        yit_dias = case when e.bal_new <= 0.005 and e.bal_old > 0.005 then greatest(_d360(k.fecha, v_fecha), 0) else k.yit_dias end
      from _ye_k e where k.prestamo_id = t.id and k.numero = e.numero and e.cambia;
    if v_pago > 0.009 then
      insert into prestamos_yit_pagos (prestamo_id, yit_id, documento, fecha, valor, es_desembolso, carga_id)
      values (t.id, null, 'Reporte de YIT', v_fecha, v_pago, false, p_carga);
      n_pg := n_pg + 1; v_monto := v_monto + v_pago;
    end if;
    select coalesce(sum(yit_balance), 0) into v_ivenc from prestamos_cuotas where prestamo_id = t.id and fecha <= v_fecha;
    update prestamos set saldo_capital = l.balance_capital, saldo_mora = l.balance_mora, saldo_cuotas = v_ivenc, saldo_total = l.balance_capital,
        saldo_en = v_fecha, yit_espejo_fecha = v_fecha,
        estado = case when coalesce(l.balance_total, 0) <= 0.005 and coalesce(l.balance_capital, 0) <= 0.005 then 'cancelado' else estado end
      where id = t.id;
    n_ok := n_ok + 1; n_cu := n_cu + v_cnt;
  end loop;
  return jsonb_build_object('aplicados', n_ok, 'cuotas', n_cu, 'pagos', n_pg, 'monto', round(v_monto, 2),
           'no_en_lista', v_no_lista, 'dudosos', v_dudosos, 'plan_cambio', v_plan, 'sin_reporte', v_sin_rep)
         || case when p_simular then jsonb_build_object('detalle', v_det) else '{}' end;
end $$;
revoke all on function public._yit_espejo(bigint, boolean) from public, anon, authenticated;
revoke all on function public._yit_espejo_deshacer(bigint, bigint) from public, anon, authenticated;

-- Cobro: cada carga corre el espejo (si falla, la carga sigue y el error queda en el resumen)
do $$ declare d text; begin
  d := pg_get_functiondef('public.cobro_cargar'::regproc);
  if position('_yit_espejo' in d) = 0 then
    d := replace(d, 'fp int := 0; v_yit jsonb;', 'fp int := 0; v_yit jsonb; v_esp jsonb;');
    d := replace(d, 'v_yit := _cobro_pasar_pagos_yit(v_carga);', 'v_yit := _cobro_pasar_pagos_yit(v_carga);
  -- préstamos copiados de YIT con plan y pagos: quedan igual que YIT (26-dic-2026)
  begin v_esp := _yit_espejo(v_carga); exception when others then v_esp := jsonb_build_object(''error'', sqlerrm); end;');
    d := replace(d, '''yit_vc'', v_yit)', '''yit_vc'', v_yit, ''yit_espejo'', v_esp)');
    execute d;
  end if;
  -- Ficha: los pagos que vienen del reporte no tienen número de YIT
  d := pg_get_functiondef('public.cliente_ficha'::regproc);
  if position('coalesce(y.yit_id::text' in d) = 0 then
    execute replace(d, '''yit_id'', y.yit_id, ''documento''', '''yit_id'', coalesce(y.yit_id::text, ''''), ''documento''');
  end if;
end $$;
