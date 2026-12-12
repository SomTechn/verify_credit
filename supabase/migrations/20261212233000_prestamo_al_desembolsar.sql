-- =====================================================================================================
-- Fase 1 de la migración desde YIT: el préstamo nace en VerifyCredit al desembolsar (pedido de Somar, 12-dic-2026).
-- * Desembolso por transferencia: para confirmarlo se confirma el banco (viene marcado el de la cuenta que puso el asesor)
--   y se sube el comprobante (ya no pasa por Posteo, que queda solo para YIT). En efectivo el dinero sale de Caja y no pide nada más.
-- * Modalidad nueva 'insoluto' (francés): cuota fija, interés sobre saldo. La tasa por cuota = tasa mensual ÷ pagos del mes.
-- * Las cuotas caen en los días en que al cliente le pagan el salario (hoja de solicitud; si no, la ficha del cliente).
--   Quincenal: sus dos días (5 y 20, 15 y 30…). Mensual: su día. Al que le pagan semanal: siempre 15 y 30.
-- * Primera cuota: quincenal, si ya pasaron 7 días o más de la quincena (desde su último día de pago) se corre a la
--   siguiente fecha (desembolso el 8 → primera cuota el 30). Mensual: igual con 15 días.
-- * Meses de 30 días en todo: días de atraso, mora (más de 3 días) e intereses al liquidar (_d360). El día 30 es fin de
--   mes (en febrero, su último día).
-- * Al quedar una solicitud desembolsada (nuevo, refinanciamiento o reingreso, colocada desde el 11-dic-2026) se crea
--   el préstamo con su plan de pagos, ligado a la solicitud y al cliente, y su caja: desembolso (NP, trigger
--   cj_sync_desembolso), pago del préstamo anterior en refinanciamientos (PPR) y traslado banco → Caja (IFB) del monto
--   entregado, con el comprobante. Si algo falla, el desembolso no se bloquea y el administrador crea el préstamo a mano.
-- =====================================================================================================

-- ---------- esquema
alter table public.prestamos drop constraint if exists prestamos_modalidad_check;
alter table public.prestamos add constraint prestamos_modalidad_check check (modalidad in ('nivelado','solo_interes','insoluto'));
alter table public.prestamos add column if not exists tasa_mensual numeric;
alter table public.prestamos add column if not exists dias_pago smallint[];
create unique index if not exists prestamos_solicitud_uq on public.prestamos (solicitud_id) where solicitud_id is not null and origen = 'propio';

alter table public.solicitudes add column if not exists desembolso_banco text;
alter table public.solicitudes add column if not exists desembolso_comprobante_path text;
alter table public.solicitudes add column if not exists desembolso_comprobante_mime text;

alter table public.cj_movimientos drop constraint if exists cj_movimientos_origen_check;
alter table public.cj_movimientos add constraint cj_movimientos_origen_check
  check (origen in ('manual','pago','desembolso','migracion','refinanciamiento','traslado_desembolso'));
create unique index if not exists cj_mov_origen_refi_uq on public.cj_movimientos (origen, origen_id, tipo)
  where origen in ('refinanciamiento','traslado_desembolso');

-- comprobante del desembolso: lo sube quien confirma (asesor, analista o administrador) junto a la solicitud
drop policy if exists evid_ins_desembolso on storage.objects;
create policy evid_ins_desembolso on storage.objects for insert to authenticated
  with check (bucket_id = 'evidencias' and public.tiene_rol('analista','asesor') and storage.filename(name) like 'desembolso-%');

-- ---------- meses de 30 días
create or replace function public._presta_fin_mes(p date) returns date language sql immutable as $$
  select (date_trunc('month', p) + interval '1 month - 1 day')::date $$;

-- día del mes contado en meses de 30 días: el 31 y el último de febrero cuentan como 30
create or replace function public._d30(p date) returns int language sql immutable as $$
  select case when p = public._presta_fin_mes(p) then 30 else least(extract(day from p)::int, 30) end $$;

-- días entre a y b con meses de 30 días (b - a)
create or replace function public._d360(a date, b date) returns int language sql immutable as $$
  select (extract(year from b)::int - extract(year from a)::int) * 360 + (extract(month from b)::int - extract(month from a)::int) * 30
    + public._d30(b) - public._d30(a) $$;

-- ---------- fechas de pago: los días de pago del cliente
-- el día d (1 a 30) del mes de p; el 30 es fin de mes y en febrero cae en su último día
create or replace function public._presta_dia(p_mes date, d int) returns date language sql immutable as $$
  select least((date_trunc('month', p_mes))::date + (least(greatest(d, 1), 30) - 1), public._presta_fin_mes(p_mes)) $$;

-- siguiente día de pago estrictamente después de p
create or replace function public._presta_sig_pago(p date, p_dias smallint[]) returns date language sql immutable as $$
  select min(public._presta_dia((date_trunc('month', p) + make_interval(months => k))::date, d))
  from generate_series(0, 2) k, unnest(p_dias) d
  where public._presta_dia((date_trunc('month', p) + make_interval(months => k))::date, d) > p $$;

-- último día de pago en p o antes
create or replace function public._presta_ant_pago(p date, p_dias smallint[]) returns date language sql immutable as $$
  select max(public._presta_dia((date_trunc('month', p) + make_interval(months => k))::date, d))
  from generate_series(-2, 0) k, unnest(p_dias) d
  where public._presta_dia((date_trunc('month', p) + make_interval(months => k))::date, d) <= p $$;

-- primera cuota: el siguiente día de pago; si de ese periodo ya pasaron 7 días (quincenal) o 15 (mensual), el que sigue
create or replace function public._presta_primera_ins(p_desembolso date, p_frecuencia text, p_dias smallint[]) returns date language sql immutable as $$
  select case when public._d360(public._presta_ant_pago(p_desembolso, p_dias), p_desembolso) >= case when p_frecuencia = 'mensual' then 15 else 7 end
              then public._presta_sig_pago(public._presta_sig_pago(p_desembolso, p_dias), p_dias)
              else public._presta_sig_pago(p_desembolso, p_dias) end $$;

-- días de pago limpios: 1 a 30, sin repetir y en orden; quincenal con un solo día suma el de la otra quincena (+/- 15)
create or replace function public._presta_dias_norm(p_dias int[], p_frecuencia text) returns smallint[] language sql immutable as $$
  with d as (select distinct least(greatest(x, 1), 30) x from unnest(p_dias) x where x is not null),
  n as (select count(*) c, min(x) a, max(x) b from d)
  select case
    when n.c = 0 then case when p_frecuencia = 'mensual' then array[30] else array[15, 30] end
    when p_frecuencia = 'mensual' then array[n.b]
    when n.c = 1 then (select array_agg(y order by y) from unnest(array[n.a, case when n.a + 15 <= 30 then n.a + 15 else n.a - 15 end]) y)
    else array[n.a, n.b] end::smallint[]
  from n $$;

-- días de pago del préstamo (los de antes, sin días guardados: quincenal 15 y 30, mensual el día del desembolso)
create or replace function public._presta_dias(pr prestamos) returns smallint[] language sql immutable as $$
  select coalesce(pr.dias_pago, case when pr.frecuencia = 'mensual' then array[public._d30(pr.fecha_desembolso)] else array[15, 30] end::smallint[]) $$;

-- días de pago de una solicitud: al que le pagan semanal, 15 y 30; si no, los de la hoja de solicitud y luego la ficha
create or replace function public._presta_dias_sol(s solicitudes, p_frecuencia text, p_cliente bigint) returns smallint[]
 language plpgsql stable security definer set search_path to 'public' as $$
declare c jsonb := s.datos_cliente->'hoja'->'cobro'; v int[]; t text;
begin
  if s.tipo_pago ilike 'semanal%' or c->>'mod' in ('semanal', 'bisemanal', 'diario') then
    return case when p_frecuencia = 'mensual' then array[30] else array[15, 30] end::smallint[];
  end if;
  v := array_remove(array[(case when c->>'d1' ~ '^\d{1,2}$' then (c->>'d1')::int end), (case when c->>'d2' ~ '^\d{1,2}$' then (c->>'d2')::int end)], null);
  if coalesce(array_length(v, 1), 0) = 0 and p_cliente is not null then
    select fechas_pago into t from clientes where id = p_cliente;
    select array_agg(m[1]::int) into v from regexp_matches(coalesce(t, ''), '(\d{1,2})', 'g') m where m[1]::int between 1 and 31;
  end if;
  return _presta_dias_norm(coalesce(v, '{}'), p_frecuencia);
end $$;

-- ---------- generador de cuotas (nivelado e insoluto usan cuota fija francesa)
create or replace function public._presta_generar(p_prestamo_id bigint, p_desde integer, p_saldo numeric, p_fecha_base date, p_cuota_fija numeric default null)
 returns void language plpgsql security definer set search_path to 'public' as $function$
declare pr prestamos; v_r numeric; n int; v_cuota numeric; v_saldo numeric := round(p_saldo, 2); v_fecha date := p_fecha_base;
  i int; v_int numeric; v_cap numeric; v_fija boolean;
begin
  select * into pr from prestamos where id = p_prestamo_id;
  delete from prestamos_cuotas where prestamo_id = pr.id and numero >= p_desde;
  v_r := pr.tasa / 100.0; n := pr.plazo - p_desde + 1;
  v_fija := pr.modalidad in ('nivelado', 'insoluto');
  if n <= 0 or v_saldo <= 0.005 then return; end if;
  if v_fija and p_cuota_fija is not null then
    i := p_desde;
    while v_saldo > 0.005 loop
      v_fecha := _presta_fecha_cuota(pr, i, v_fecha);
      v_int := round(v_saldo * v_r, 2);
      v_cap := p_cuota_fija - v_int;
      if v_cap >= v_saldo or v_cap <= 0 or i >= pr.plazo then v_cap := v_saldo; end if;
      v_saldo := round(v_saldo - v_cap, 2);
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (pr.id, i, v_fecha, v_cap, v_int, v_cap + v_int);
      i := i + 1;
    end loop;
  elsif v_fija then
    v_cuota := round(case when v_r > 0 then v_saldo * v_r / (1 - power(1 + v_r, -n)) else v_saldo / n end, 2);
    for i in p_desde..pr.plazo loop
      v_fecha := _presta_fecha_cuota(pr, i, v_fecha);
      v_int := round(v_saldo * v_r, 2);
      v_cap := v_cuota - v_int;
      if i = pr.plazo or v_cap > v_saldo then v_cap := v_saldo; end if;
      v_saldo := round(v_saldo - v_cap, 2);
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (pr.id, i, v_fecha, v_cap, v_int, v_cap + v_int);
    end loop;
  else
    v_int := round(v_saldo * v_r, 2);
    for i in p_desde..pr.plazo loop
      v_fecha := _presta_fecha_cuota(pr, i, v_fecha);
      v_cap := case when i = pr.plazo then v_saldo else 0 end;
      insert into prestamos_cuotas (prestamo_id, numero, fecha, capital, interes, cuota) values (pr.id, i, v_fecha, v_cap, v_int, v_cap + v_int);
    end loop;
  end if;
end $function$;


-- fecha de la cuota i: insoluto en los días de pago (la primera con la regla de 7/15 días); los demás, como siempre (+7, +15, +1 mes)
create or replace function public._presta_fecha_cuota(pr prestamos, i int, anterior date) returns date language sql stable as $$
  select case when pr.modalidad <> 'insoluto' then public._presta_siguiente_fecha(anterior, pr.frecuencia)
              when i = 1 then public._presta_primera_ins(pr.fecha_desembolso, pr.frecuencia, public._presta_dias(pr))
              else public._presta_sig_pago(anterior, public._presta_dias(pr)) end $$;

-- prestamo_crear: el plan lo arma el generador (misma cuenta de antes para nivelado y solo interés); insoluto con días de pago
drop function if exists public.prestamo_crear(bigint, text, text, numeric, numeric, integer, date, smallint, bigint);
create or replace function public.prestamo_crear(p_cliente_id bigint, p_modalidad text, p_frecuencia text, p_monto numeric, p_tasa numeric,
  p_plazo integer, p_fecha_desembolso date, p_producto_id smallint default null, p_solicitud_id bigint default null, p_dias_pago int[] default null)
 returns bigint language plpgsql security definer set search_path to 'public' as $function$
declare v_id bigint;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  if not exists (select 1 from clientes where id = p_cliente_id) then raise exception 'Cliente no encontrado'; end if;
  if p_modalidad not in ('nivelado', 'solo_interes', 'insoluto') then raise exception 'Modalidad inválida'; end if;
  if p_monto <= 0 or p_plazo <= 0 or p_tasa <= 0 then raise exception 'Monto, tasa y plazo deben ser mayores a cero'; end if;
  insert into prestamos (cliente_id, solicitud_id, producto_id, modalidad, frecuencia, monto, tasa, plazo, fecha_desembolso, creado_por, dias_pago)
  values (p_cliente_id, p_solicitud_id, p_producto_id, p_modalidad, p_frecuencia, p_monto, p_tasa, p_plazo, p_fecha_desembolso, auth.uid(),
    case when p_modalidad = 'insoluto' and p_dias_pago is not null then _presta_dias_norm(p_dias_pago, p_frecuencia) end)
  returning id into v_id;
  perform _presta_generar(v_id, 1, p_monto, p_fecha_desembolso);
  return v_id;
end $function$;

-- ---------- recalcular: el abono a capital rehace las cuotas con la misma cuota fija también en insoluto
create or replace function public._presta_recalcular(p_prestamo_id bigint)
 returns void language plpgsql security definer set search_path to 'public' as $function$
declare pr prestamos; a record; q record; l record; v_rest numeric; v_saldo numeric; v_ab numeric; v_tot numeric;
  v_m numeric; v_i numeric; v_c numeric; a_m numeric; a_i numeric; a_c numeric;
begin
  select * into pr from prestamos where id = p_prestamo_id for update;
  if pr.id is null or pr.origen <> 'propio' then return; end if;
  perform _presta_generar(pr.id, 1, pr.monto, pr.fecha_desembolso);
  delete from prestamos_pagos where prestamo_id = pr.id;
  for a in select * from prestamos_abonos where prestamo_id = pr.id and not anulado order by fecha, id loop
    v_rest := round(a.monto, 2);
    update prestamos_cuotas set mora_cargo = _presta_mora(cuota, pr.frecuencia)
     where prestamo_id = pr.id and pagada_en is null and mora_cargo = 0 and public._d360(fecha, a.fecha) > 3;
    if a.cancelacion then
      select coalesce(sum(x.mora + x.interes + x.capital), 0) into v_tot from _presta_liquidar(pr.id, a.fecha) x;
      if v_tot > 0 and v_rest >= v_tot - 0.005 then
        for l in select * from _presta_liquidar(pr.id, a.fecha) loop
          update prestamos_cuotas set pagado_mora = pagado_mora + l.mora, pagado_interes = pagado_interes + l.interes,
            pagado_capital = pagado_capital + l.capital, interes = l.interes_total, cuota = capital + l.interes_total, pagada_en = a.fecha
           where prestamo_id = pr.id and numero = l.numero;
          if l.mora + l.interes + l.capital > 0 then
            insert into prestamos_pagos (prestamo_id, abono_id, cuota_numero, fecha, recibo, banco, capital, interes, mora, total, dias_tarde, creado_por)
            values (pr.id, a.id, l.numero, a.fecha, a.descripcion, a.banco, l.capital, l.interes, l.mora, l.capital + l.interes + l.mora, greatest(public._d360(l.fecha, a.fecha), 0), a.creado_por);
          end if;
        end loop;
        v_rest := v_rest - v_tot;
        update prestamos_abonos set excedente = greatest(round(v_rest, 2), 0) where id = a.id;
        continue;
      end if;
    end if;
    for q in select * from prestamos_cuotas where prestamo_id = pr.id and pagada_en is null order by numero loop
      exit when v_rest <= 0;
      v_m := greatest(q.mora_cargo - q.pagado_mora, 0);
      v_i := greatest(q.interes - q.pagado_interes, 0);
      v_c := greatest(q.capital - q.pagado_capital, 0);
      a_m := least(v_rest, v_m); v_rest := v_rest - a_m;
      a_i := least(v_rest, v_i); v_rest := v_rest - a_i;
      a_c := least(v_rest, v_c); v_rest := v_rest - a_c;
      if a_m + a_i + a_c > 0 then
        update prestamos_cuotas set pagado_mora = pagado_mora + a_m, pagado_interes = pagado_interes + a_i, pagado_capital = pagado_capital + a_c,
          pagada_en = case when (v_m - a_m) + (v_i - a_i) + (v_c - a_c) <= 0.005 then a.fecha end
         where id = q.id;
        insert into prestamos_pagos (prestamo_id, abono_id, cuota_numero, fecha, recibo, banco, capital, interes, mora, total, dias_tarde, creado_por)
        values (pr.id, a.id, q.numero, a.fecha, a.descripcion, a.banco, a_c, a_i, a_m, a_m + a_i + a_c, greatest(public._d360(q.fecha, a.fecha), 0), a.creado_por);
      end if;
      if v_rest > 0.005 and (v_m - a_m) + (v_i - a_i) + (v_c - a_c) <= 0.005 and a.fecha <= q.fecha then
        select coalesce(sum(capital - pagado_capital), 0) into v_saldo from prestamos_cuotas where prestamo_id = pr.id and numero > q.numero;
        v_ab := least(v_rest, round(v_saldo, 2));
        if v_ab > 0 then
          insert into prestamos_pagos (prestamo_id, abono_id, cuota_numero, fecha, recibo, banco, capital, interes, mora, total, dias_tarde, creado_por)
          values (pr.id, a.id, null, a.fecha, a.descripcion, a.banco, v_ab, 0, 0, v_ab, 0, a.creado_por);
          perform _presta_generar(pr.id, q.numero + 1, v_saldo - v_ab, q.fecha,
            case when pr.modalidad in ('nivelado', 'insoluto') then (select cuota from prestamos_cuotas where prestamo_id = pr.id and numero = 1) end);
          v_rest := v_rest - v_ab;
        end if;
        exit;
      end if;
    end loop;
    update prestamos_abonos set excedente = greatest(round(v_rest, 2), 0) where id = a.id;
  end loop;
  update prestamos_abonos set excedente = 0 where prestamo_id = pr.id and anulado;
  update prestamos set
    saldo_capital = (select coalesce(sum(capital - pagado_capital), 0) from prestamos_cuotas where prestamo_id = pr.id),
    estado = case when estado not in ('activo', 'cancelado') then estado
                  when exists (select 1 from prestamos_cuotas where prestamo_id = pr.id and pagada_en is null) then 'activo'
                  else 'cancelado' end
  where id = pr.id;
end $function$;


-- ---------- liquidar a una fecha (cancelación): igual que antes, pero los días se cuentan con meses de 30
create or replace function public._presta_liquidar(p_prestamo_id bigint, p_fecha date)
 returns table(numero integer, fecha date, mora numeric, interes numeric, capital numeric, interes_total numeric, dias integer, dias_periodo integer)
 language plpgsql stable security definer set search_path to 'public' as $function$
#variable_conflict use_variable
declare pr prestamos; q record; v_prev date; v_next boolean := true; v_due numeric; v_mc numeric;
begin
  select * into pr from prestamos p where p.id = p_prestamo_id;
  if pr.id is null then return; end if;
  v_prev := pr.fecha_desembolso;
  for q in select * from prestamos_cuotas c where c.prestamo_id = pr.id order by c.numero loop
    if q.pagada_en is not null then v_prev := q.fecha; continue; end if;
    numero := q.numero; fecha := q.fecha; dias := null; dias_periodo := null;
    capital := round(greatest(q.capital - q.pagado_capital, 0), 2);
    if q.fecha <= p_fecha then
      v_mc := case when q.mora_cargo = 0 and _d360(q.fecha, p_fecha) > 3 then _presta_mora(q.cuota, pr.frecuencia) else q.mora_cargo end;
      mora := round(greatest(v_mc - q.pagado_mora, 0), 2);
      interes := round(greatest(q.interes - q.pagado_interes, 0), 2);
      interes_total := q.interes;
    elsif v_next then
      v_next := false;
      dias_periodo := greatest(_d360(v_prev, q.fecha), 1);
      dias := least(greatest(_d360(v_prev, p_fecha), 0), dias_periodo);
      v_due := round(q.interes * dias / dias_periodo, 2);
      mora := 0; interes := round(greatest(v_due - q.pagado_interes, 0), 2); interes_total := greatest(v_due, q.pagado_interes);
    else
      mora := 0; interes := 0; interes_total := q.pagado_interes;
    end if;
    v_prev := q.fecha;
    return next;
  end loop;
end $function$;

-- ---------- tasa mensual de una solicitud (misma regla que tasasSol del index, en insoluto)
-- fijada por el analista > política tipo B > preferencial (16%) > normal (20%)
create or replace function public._presta_tasa_sol(s solicitudes) returns numeric language sql stable as $$
  select coalesce(nullif(s.tasa_solo_interes, 0),
    case when coalesce(s.politica_b, false) then coalesce((select valor from parametros where clave = 'tipob_tasa'), 0.20) end,
    case when coalesce(s.tasa_preferencial, false) then 0.16 end,
    0.20) $$;

-- cliente de la solicitud (misma búsqueda que _cl_tras_desembolso: identidad y luego teléfono)
create or replace function public._presta_cliente_sol(s solicitudes) returns bigint language plpgsql stable security definer set search_path to 'public' as $$
declare v_cli bigint; v_dni text := nullif(regexp_replace(coalesce(s.dni, ''), '\D', '', 'g'), '');
begin
  if v_dni is not null then
    select c.id into v_cli from clientes c where regexp_replace(coalesce(c.dni, ''), '\D', '', 'g') = v_dni order by c.id limit 1;
  end if;
  if v_cli is null and length(_cl_tel(s.telefono)) = 8 then
    select c.id into v_cli from clientes c where _cl_tel(c.telefono) = _cl_tel(s.telefono)
      and (v_dni is null or nullif(regexp_replace(coalesce(c.dni, ''), '\D', '', 'g'), '') is null) order by c.id limit 1;
  end if;
  return v_cli;
end $$;


-- ---------- lo que tendrá el préstamo de una solicitud (para crearlo y para mostrarlo antes de confirmar el desembolso)
create or replace function public._presta_plan_sol(s solicitudes, p_fecha date) returns jsonb
 language plpgsql stable security definer set search_path to 'public' as $function$
declare v_cli bigint; v_frec text; f int; n int; v_tm numeric; v_r numeric; v_monto numeric; v_dias smallint[];
begin
  v_cli := _presta_cliente_sol(s);
  v_frec := case when s.tipo_pago ilike 'mensual%' then 'mensual' else 'quincenal' end;
  f := case when v_frec = 'mensual' then 1 else 2 end;
  n := round(coalesce(s.plazo_meses, 0) * f);
  v_tm := _presta_tasa_sol(s); v_r := v_tm / f;
  v_monto := round(coalesce(nullif(s.monto_solicitado, 0), s.monto_aprobado, 0), 2);
  v_dias := _presta_dias_sol(s, v_frec, v_cli);
  return jsonb_build_object('cliente_id', v_cli, 'frecuencia', v_frec, 'cuotas', n, 'tasa_mensual', v_tm, 'monto', v_monto,
    'dias_pago', to_jsonb(v_dias), 'primera', _presta_primera_ins(p_fecha, v_frec, v_dias),
    'cuota', case when n > 0 and v_monto > 0 then round(v_monto * v_r / (1 - power(1 + v_r, -n)), 2) end);
end $function$;

-- ---------- crea el préstamo de una solicitud desembolsada. Devuelve el id (o el motivo por el que no se creó).
create or replace function public._presta_desde_solicitud(p_sid bigint) returns jsonb
 language plpgsql security definer set search_path to 'public' as $function$
declare s solicitudes; v_id bigint; v_cli bigint; v_fecha date; p jsonb; v_frec text; f int;
  v_ant record; v_pago numeric; v_nombre text; v_prueba boolean; v_ant_id bigint; v_tm numeric; v_monto numeric;
begin
  select * into s from solicitudes where id = p_sid;
  if s.id is null then return jsonb_build_object('ok', false, 'motivo', 'Solicitud no encontrada'); end if;
  select id into v_id from prestamos where solicitud_id = s.id and origen = 'propio';
  if v_id is not null then return jsonb_build_object('ok', true, 'prestamo_id', v_id, 'ya_existia', true); end if;
  if s.estado <> 'desembolsada' then return jsonb_build_object('ok', false, 'motivo', 'La solicitud no está desembolsada'); end if;
  if s.tipo not in ('nuevo', 'refinanciamiento', 'reingreso') then return jsonb_build_object('ok', false, 'motivo', 'Esta gestión no lleva préstamo nuevo'); end if;
  if coalesce(s.importado, false) then return jsonb_build_object('ok', false, 'motivo', 'Solicitud importada'); end if;
  v_fecha := coalesce(s.fecha_colocacion, (s.desembolsado_en at time zone 'America/Tegucigalpa')::date);
  if v_fecha < date '2026-12-11' then return jsonb_build_object('ok', false, 'motivo', 'Colocada antes de los insolutos (11-dic-2026)'); end if;
  if coalesce(s.plazo_meses, 0) <= 0 then return jsonb_build_object('ok', false, 'motivo', 'La solicitud no tiene plazo'); end if;
  p := _presta_plan_sol(s, v_fecha);
  v_monto := (p->>'monto')::numeric; v_cli := (p->>'cliente_id')::bigint; v_frec := p->>'frecuencia'; v_tm := (p->>'tasa_mensual')::numeric;
  f := case when v_frec = 'mensual' then 1 else 2 end;
  if coalesce(v_monto, 0) <= 0 then return jsonb_build_object('ok', false, 'motivo', 'La solicitud no tiene monto'); end if;
  if v_cli is null then return jsonb_build_object('ok', false, 'motivo', 'No se encontró el cliente'); end if;

  -- préstamos anteriores del cliente (refinanciamiento y reingreso): quedan refinanciados
  if s.tipo in ('refinanciamiento', 'reingreso') then
    for v_ant in select id from prestamos where cliente_id = v_cli and estado = 'activo' order by fecha_desembolso desc loop
      update prestamos set estado = 'refinanciado',
        notas = concat_ws(E'\n', nullif(notas, ''), 'Refinanciado con ' || coalesce(s.codigo, 'la solicitud ' || s.id) || ' el ' || to_char(v_fecha, 'DD/MM/YYYY'))
       where id = v_ant.id;
      v_ant_id := coalesce(v_ant_id, v_ant.id);
    end loop;
  end if;

  insert into prestamos (cliente_id, solicitud_id, modalidad, frecuencia, monto, tasa, tasa_mensual, plazo, fecha_desembolso, estado, origen, notas, creado_por, dias_pago)
  values (v_cli, s.id, 'insoluto', v_frec, v_monto, round(v_tm * 100 / f, 4), v_tm, (p->>'cuotas')::int, v_fecha, 'activo', 'propio',
    'Creado al desembolsar ' || coalesce(s.codigo, 'la solicitud ' || s.id) || '. Insoluto ' || v_frec || ', tasa ' || trim(to_char(v_tm * 100, 'FM990.##')) || '% mensual, '
      || s.plazo_meses || ' meses, días de pago ' || array_to_string(array(select jsonb_array_elements_text(p->'dias_pago')), ' y ') || '.',
    s.desembolsado_por, array(select jsonb_array_elements_text(p->'dias_pago')::smallint))
  returning id into v_id;
  perform _presta_generar(v_id, 1, v_monto, v_fecha);
  update prestamos set saldo_capital = v_monto where id = v_id;

  -- caja: el desembolso (NP) lo registró cj_sync_desembolso; lleva el comprobante de la transferencia
  if s.desembolso_comprobante_path is not null then
    update cj_movimientos set comprobante_path = s.desembolso_comprobante_path, comprobante_mime = s.desembolso_comprobante_mime
     where origen = 'desembolso' and origen_id = v_id and comprobante_path is null;
  end if;

  -- caja: el pago del préstamo anterior que se hace con el refinanciamiento (PPR, ingreso a Caja)
  v_pago := round(coalesce(s.saldo_capital, 0) + coalesce(s.saldo_intereses, 0), 2);
  if s.tipo = 'refinanciamiento' and v_pago > 0 then
    select nombre, coalesce(es_prueba, false) into v_nombre, v_prueba from clientes where id = v_cli;
    insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, cliente_id, prestamo_id, origen, origen_id, es_prueba, creado_por)
    values (v_fecha, _cj_cuenta_de('Caja'), 'PPR', 'ingreso', v_pago,
      'Pago del préstamo anterior con refinanciamiento · ' || v_nombre
        || ' (capital ' || to_char(coalesce(s.saldo_capital, 0), 'FM999,999,990.00') || ', intereses ' || to_char(coalesce(s.saldo_intereses, 0), 'FM999,999,990.00') || ')',
      v_cli, coalesce(v_ant_id, v_id), 'refinanciamiento', v_id, v_prueba, s.desembolsado_por)
    on conflict (origen, origen_id, tipo) where origen in ('refinanciamiento','traslado_desembolso') do nothing;
  end if;

  perform _presta_traslado_desembolso(s.id);
  return jsonb_build_object('ok', true, 'prestamo_id', v_id, 'cuotas', (p->>'cuotas')::int, 'tasa_mensual', v_tm);
end $function$;

-- ---------- traslado banco → Caja del monto entregado (transferencias), con el banco y el comprobante del desembolso
create or replace function public._presta_traslado_desembolso(p_sid bigint) returns void
 language plpgsql security definer set search_path to 'public' as $function$
declare s solicitudes; pr prestamos; v_cta smallint; v_caja smallint := _cj_cuenta_de('Caja'); v_monto numeric;
  v_tr uuid; v_desc text; v_prueba boolean; v_eg cj_movimientos;
begin
  select * into s from solicitudes where id = p_sid;
  if s.id is null or s.forma_desembolso is distinct from 'transferencia' or nullif(trim(s.desembolso_banco), '') is null then return; end if;
  select * into pr from prestamos where solicitud_id = s.id and origen = 'propio';
  if pr.id is null then return; end if;
  select id into v_cta from cj_cuentas where lower(nombre) = lower(trim(s.desembolso_banco)) limit 1;
  if v_cta is null or v_cta = v_caja then return; end if;
  v_monto := round(pr.monto - case when s.tipo = 'refinanciamiento' then coalesce(s.saldo_capital, 0) + coalesce(s.saldo_intereses, 0) else 0 end, 2);
  if v_monto <= 0 then return; end if;
  select coalesce(es_prueba, false) into v_prueba from clientes where id = pr.cliente_id;
  v_desc := 'Ingreso de fondos entre ' || (select nombre from cj_cuentas where id = v_cta) || ' a CAJA, Préstamo aprobado (' || trim(coalesce(s.nombre_cliente, '')) || ')';
  select * into v_eg from cj_movimientos where origen = 'traslado_desembolso' and origen_id = pr.id and tipo = 'egreso';
  if v_eg.id is not null then
    if v_eg.anulado or v_eg.conciliado then return; end if;   -- ya revisado en caja: no se toca
    update cj_movimientos set cuenta_id = case when tipo = 'egreso' then v_cta else v_caja end, monto = v_monto, descripcion = v_desc,
      comprobante_path = case when tipo = 'egreso' then coalesce(s.desembolso_comprobante_path, comprobante_path) else comprobante_path end,
      comprobante_mime = case when tipo = 'egreso' then coalesce(s.desembolso_comprobante_mime, comprobante_mime) else comprobante_mime end,
      editado_en = now() where traslado_id = v_eg.traslado_id;
    return;
  end if;
  v_tr := gen_random_uuid();
  insert into cj_movimientos (fecha, cuenta_id, documento, tipo, monto, descripcion, cliente_id, prestamo_id, origen, origen_id, traslado_id,
    comprobante_path, comprobante_mime, es_prueba, creado_por)
  values (pr.fecha_desembolso, v_cta, 'IFB', 'egreso', v_monto, v_desc, pr.cliente_id, pr.id, 'traslado_desembolso', pr.id, v_tr,
            s.desembolso_comprobante_path, s.desembolso_comprobante_mime, v_prueba, s.desembolsado_por),
         (pr.fecha_desembolso, v_caja, 'IFB', 'ingreso', v_monto, v_desc, pr.cliente_id, pr.id, 'traslado_desembolso', pr.id, v_tr,
            null, null, v_prueba, s.desembolsado_por);
end $function$;

-- ---------- triggers
create or replace function public._presta_tras_desembolso() returns trigger
 language plpgsql security definer set search_path to 'public' as $function$
declare r jsonb;
begin
  begin
    r := _presta_desde_solicitud(new.id);
    if not coalesce((r->>'ok')::boolean, false) then raise log 'Préstamo no creado para la solicitud %: %', new.id, r->>'motivo'; end if;
  exception when others then
    raise warning 'No se pudo crear el préstamo de la solicitud %: %', new.id, sqlerrm;
  end;
  return new;
end $function$;

-- corre después de cl_tras_desembolso (orden alfabético), que crea o completa el cliente
drop trigger if exists cl_tras_prestamo on public.solicitudes;
create trigger cl_tras_prestamo after update of estado on public.solicitudes
  for each row when (new.estado = 'desembolsada' and old.estado is distinct from 'desembolsada')
  execute function public._presta_tras_desembolso();

-- si el administrador corrige el banco del desembolso, el traslado se corrige (si caja aún no lo revisó)
create or replace function public._presta_tras_banco() returns trigger
 language plpgsql security definer set search_path to 'public' as $function$
begin
  begin perform _presta_traslado_desembolso(new.id);
  exception when others then raise warning 'No se pudo registrar el traslado de la solicitud %: %', new.id, sqlerrm; end;
  return new;
end $function$;
drop trigger if exists presta_traslado_banco on public.solicitudes;
create trigger presta_traslado_banco after update of desembolso_banco on public.solicitudes
  for each row when (new.estado = 'desembolsada' and new.desembolso_banco is distinct from old.desembolso_banco)
  execute function public._presta_tras_banco();

-- ---------- confirmar un desembolso por transferencia: banco de donde salió y comprobante, obligatorios
drop function if exists public.marcar_desembolsada(bigint, text, date);
create or replace function public.marcar_desembolsada(p_id bigint, p_referencia text default null, p_fecha date default null,
  p_banco text default null, p_comprobante_path text default null, p_comprobante_mime text default null)
 returns void language plpgsql security definer set search_path to 'public' as $function$
declare s solicitudes; f date; ref text := nullif(trim(coalesce(p_referencia,'')),''); v_banco text;
begin
  if not tiene_rol('analista','asesor') then raise exception 'Sin permiso'; end if;
  s := _bloquear(p_id);
  if s.estado <> 'desembolso_pendiente' then raise exception 'La solicitud no está pendiente de desembolso'; end if;
  select nombre into v_banco from cj_cuentas where lower(nombre) = lower(trim(coalesce(p_banco, ''))) and lower(nombre) <> 'caja' limit 1;
  if v_banco is null then raise exception 'Elija el banco de donde salió la transferencia'; end if;
  if coalesce(p_comprobante_path, '') not like p_id || '/desembolso-%' then raise exception 'Suba el comprobante de la transferencia'; end if;
  f := _fecha_colocacion_ok(s, p_fecha);
  update solicitudes set estado = 'desembolsada', desembolso_referencia = coalesce(ref, 'Transferencia desde ' || v_banco),
    desembolsado_en = now(), desembolsado_por = auth.uid(), fecha_colocacion = f,
    desembolso_banco = v_banco, desembolso_comprobante_path = p_comprobante_path, desembolso_comprobante_mime = nullif(trim(coalesce(p_comprobante_mime, '')), '')
  where id = p_id;
  perform _evento(p_id, 'desembolsada', 'desembolso_pendiente', 'desembolsada',
    concat_ws(' · ', coalesce(ref, 'Transferencia desde ' || v_banco),
      case when f <> (now() at time zone 'America/Tegucigalpa')::date then 'cuenta para el ' || to_char(f, 'DD/MM/YYYY') end));
end $function$;

-- ---------- lo que verá quien confirma: bancos y el plan que tendrá el préstamo (días de pago, primera cuota, cuota)
create or replace function public.desembolso_previa(p_sid bigint, p_fecha date default null) returns jsonb
 language plpgsql stable security definer set search_path to 'public' as $function$
declare s solicitudes; v_f date := coalesce(p_fecha, (now() at time zone 'America/Tegucigalpa')::date);
begin
  if not tiene_rol('analista','asesor') then raise exception 'Sin permiso'; end if;
  select * into s from solicitudes where id = p_sid;
  if s.id is null then raise exception 'Solicitud no encontrada'; end if;
  return jsonb_build_object(
    'bancos', (select coalesce(jsonb_agg(nombre order by id), '[]') from cj_cuentas where lower(nombre) <> 'caja'),
    -- el que puso el asesor en la cuenta del cliente ("BAC 123456"): quien desembolsa lo confirma o lo cambia
    'banco_sugerido', (select nombre from cj_cuentas where lower(nombre) <> 'caja'
       and lower(trim(coalesce(s.cuenta_banco, ''))) like lower(nombre) || '%' order by length(nombre) desc limit 1),
    'aplica', s.tipo in ('nuevo', 'refinanciamiento', 'reingreso') and not coalesce(s.importado, false) and v_f >= date '2026-12-11',
    'plan', case when coalesce(s.plazo_meses, 0) > 0 then _presta_plan_sol(s, v_f) end);
end $function$;

-- ---------- el préstamo que nació de una solicitud (para verlo en la solicitud desembolsada)
create or replace function public.prestamo_de_solicitud(p_sid bigint) returns jsonb
 language sql stable security definer set search_path to 'public' as $$
  select case when mi_rol() is null then null else (
    select jsonb_build_object('id', p.id, 'cliente_id', p.cliente_id, 'frecuencia', p.frecuencia, 'cuotas', p.plazo, 'tasa_mensual', p.tasa_mensual,
      'dias_pago', p.dias_pago, 'estado', p.estado,
      'cuota', (select q.cuota from prestamos_cuotas q where q.prestamo_id = p.id and q.numero = 1),
      'primera', (select q.fecha from prestamos_cuotas q where q.prestamo_id = p.id and q.numero = 1),
      'ultima', (select max(q.fecha) from prestamos_cuotas q where q.prestamo_id = p.id),
      'banco', s.desembolso_banco, 'comprobante', s.desembolso_comprobante_path, 'comprobante_mime', s.desembolso_comprobante_mime,
      'refi_caja', exists (select 1 from cj_movimientos m where m.origen = 'refinanciamiento' and m.origen_id = p.id and not m.anulado),
      'traslado', exists (select 1 from cj_movimientos m where m.origen = 'traslado_desembolso' and m.origen_id = p.id and not m.anulado))
    from prestamos p join solicitudes s on s.id = p.solicitud_id where p.solicitud_id = p_sid and p.origen = 'propio') end $$;

-- ---------- RPC para el administrador: crear a mano el préstamo de una desembolsada
create or replace function public.prestamo_desde_solicitud(p_sid bigint) returns jsonb
 language plpgsql security definer set search_path to 'public' as $function$
declare r jsonb;
begin
  if not _nuc_puede_editar() then raise exception 'Sin permiso'; end if;
  r := _presta_desde_solicitud(p_sid);
  if not coalesce((r->>'ok')::boolean, false) then raise exception '%', r->>'motivo'; end if;
  return r;
end $function$;

revoke execute on function public._presta_desde_solicitud(bigint), public._presta_traslado_desembolso(bigint), public._presta_cliente_sol(solicitudes),
  public._presta_tras_desembolso(), public._presta_tras_banco(), public._presta_plan_sol(solicitudes, date),
  public._presta_dias_sol(solicitudes, text, bigint) from public, anon, authenticated;
revoke execute on function public.marcar_desembolsada(bigint, text, date, text, text, text), public.desembolso_previa(bigint, date),
  public.prestamo_de_solicitud(bigint), public.prestamo_desde_solicitud(bigint),
  public.prestamo_crear(bigint, text, text, numeric, numeric, integer, date, smallint, bigint, int[]) from public, anon;
grant execute on function public.marcar_desembolsada(bigint, text, date, text, text, text), public.desembolso_previa(bigint, date),
  public.prestamo_de_solicitud(bigint), public.prestamo_desde_solicitud(bigint),
  public.prestamo_crear(bigint, text, text, numeric, numeric, integer, date, smallint, bigint, int[]) to authenticated;

-- ---------- ficha del cliente: cada préstamo dice de qué solicitud nació (igual que antes + solicitud_id)
CREATE OR REPLACE FUNCTION public.cliente_ficha(p_id bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare v_tel text; v_nombre text;
begin
  if not _nuc_puede_ver() then raise exception 'Sin permiso'; end if;
  select telefono, nombre into v_tel, v_nombre from clientes where id = p_id;
  if v_nombre is null then raise exception 'Cliente no encontrado'; end if;
  return jsonb_build_object(
    'cliente', (select to_jsonb(c) from clientes c where c.id = p_id),
    'gerencia', _nuc_es_gerencia(),
    'domicilios', (select coalesce(jsonb_agg(to_jsonb(d) || jsonb_build_object(
        'n_historial', (select count(*) from clientes_domicilios h where h.cliente_id = p_id and h.tipo = d.tipo and not h.vigente)
      ) order by d.tipo), '[]') from clientes_domicilios d where d.cliente_id = p_id and d.vigente),
    'archivos', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', a.id, 'tipo', a.tipo, 'path', a.path, 'nombre', a.nombre, 'mime', a.mime, 'monto', a.monto,
        'periodo', a.periodo, 'vence_en', a.vence_en, 'domicilio_id', a.domicilio_id, 'subido_en', a.subido_en
      ) order by a.subido_en), '[]') from clientes_archivos a where a.cliente_id = p_id and a.activo),
    'referencias', (select coalesce(jsonb_agg(to_jsonb(r) order by r.id), '[]') from clientes_referencias r where r.cliente_id = p_id),
    'limite_historial', (select coalesce(jsonb_agg(jsonb_build_object(
        'limite_anterior', h.limite_anterior, 'limite_nuevo', h.limite_nuevo, 'motivo', h.motivo,
        'por', (select nombre from perfiles where id = h.cambiado_por), 'en', h.creado_en
      ) order by h.creado_en desc), '[]') from clientes_limite_historial h where h.cliente_id = p_id),
    'prestamos', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', pr.id, 'modalidad', pr.modalidad, 'frecuencia', pr.frecuencia, 'monto', pr.monto, 'tasa', pr.tasa,
        'plazo', pr.plazo, 'fecha_desembolso', pr.fecha_desembolso, 'estado', pr.estado,
        'origen', pr.origen, 'notas', pr.notas, 'solicitud_id', pr.solicitud_id, 'tasa_mensual', pr.tasa_mensual, 'dias_pago', pr.dias_pago,
        'saldo_capital', pr.saldo_capital, 'saldo_cuotas', pr.saldo_cuotas, 'saldo_mora', pr.saldo_mora,
        'saldo_total', pr.saldo_total, 'saldo_en', pr.saldo_en,
        'pagos_tardios', (select count(distinct g.abono_id) from prestamos_pagos g where g.prestamo_id = pr.id and g.dias_tarde > 3),
        'cuotas', (select coalesce(jsonb_agg(jsonb_build_object(
            'numero', q.numero, 'fecha', q.fecha, 'capital', q.capital, 'interes', q.interes, 'cuota', q.cuota,
            'cap_pendiente', q.cap_pendiente, 'int_pendiente', q.int_pendiente, 'mora', q.mora,
            'pagado_capital', q.pagado_capital, 'pagado_interes', q.pagado_interes, 'pagado_mora', q.pagado_mora,
            'mora_cargo', q.mora_cargo, 'pagada_en', q.pagada_en
          ) order by q.numero), '[]') from prestamos_cuotas q where q.prestamo_id = pr.id),
        'abonos', (select coalesce(jsonb_agg(jsonb_build_object(
            'id', a.id, 'fecha', a.fecha, 'monto', a.monto, 'banco', a.banco, 'descripcion', a.descripcion,
            'comprobante_path', a.comprobante_path, 'comprobante_mime', a.comprobante_mime, 'excedente', a.excedente,
            'conciliado', a.conciliado, 'anulado', a.anulado, 'motivo_anulacion', a.motivo_anulacion, 'anulado_en', a.anulado_en,
            'editado_en', a.editado_en,
            'capital', (select coalesce(sum(g.capital), 0) from prestamos_pagos g where g.abono_id = a.id),
            'interes', (select coalesce(sum(g.interes), 0) from prestamos_pagos g where g.abono_id = a.id),
            'mora', (select coalesce(sum(g.mora), 0) from prestamos_pagos g where g.abono_id = a.id),
            'abono_capital', (select coalesce(sum(g.capital), 0) from prestamos_pagos g where g.abono_id = a.id and g.cuota_numero is null),
            'dias_tarde', (select coalesce(max(g.dias_tarde), 0) from prestamos_pagos g where g.abono_id = a.id),
            'cuotas', (select coalesce(jsonb_agg(g.cuota_numero order by g.cuota_numero), '[]') from prestamos_pagos g where g.abono_id = a.id and g.cuota_numero is not null)
          ) order by a.fecha desc, a.id desc), '[]') from prestamos_abonos a where a.prestamo_id = pr.id)
      ) order by (pr.estado = 'activo') desc, pr.fecha_desembolso desc), '[]') from prestamos pr where pr.cliente_id = p_id),
    'solicitudes', (select coalesce(jsonb_agg(jsonb_build_object(
        'id', s.id, 'estado', s.estado, 'nombre_cliente', s.nombre_cliente, 'creado_en', s.creado_en
      ) order by s.creado_en desc), '[]')
      from solicitudes s where nullif(trim(v_tel), '') is not null and s.telefono = v_tel)
  );
end $function$;
