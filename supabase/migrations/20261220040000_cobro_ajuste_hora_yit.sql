-- Ajuste por la hora del reporte de YIT (20-dic-2026, pedido de Somar).
-- El reporte de cuotas de YIT usa la hora universal (6 horas adelante de Honduras): un pago hecho de noche el día de la
-- cuota queda con fecha del día siguiente, YIT recalcula la cuota de solo interés como atrasada y le suma días de
-- interés. El cliente pagó lo que se le pedía, pero el reporte le deja un sobrante y VerifyCredit lo veía en atraso.
-- Regla: cuota de solo interés (no nivelada, sin mora) que en una carga anterior pedía menos interés, después de esa carga
-- el cliente pagó al menos lo que esa carga pedía y aun así el reporte le subió el interés y le dejó saldo, y ese interés no es una
-- quincena exacta (si es una quincena exacta, el sobrante es un pago incompleto de verdad) -> se toma como pagada.
-- Los montos originales quedan en ajuste_hora; la detección de pagos sigue viendo los montos de YIT.

alter table cobro_cuotas add column if not exists ajuste_hora numeric;
alter table cobro_meta_cuotas add column if not exists ajuste_hora numeric;
comment on column cobro_cuotas.ajuste_hora is 'Sobrante que YIT dejó por la hora del reporte (pago de noche tomado como del día siguiente). El saldo de la fila quedó en 0.';
comment on column cobro_meta_cuotas.ajuste_hora is 'Interés de más que YIT dejó por la hora del reporte. Se restó de interes y el saldo quedó en 0.';

create or replace function _cobro_quincena_exacta(p_interes numeric, p_capital numeric)
returns boolean language sql immutable set search_path to 'public' as $$
  select exists (select 1 from unnest(array[4, 4.75, 5, 5.3, 6, 7, 8, 10, 12, 14, 16, 20]::numeric[]) r
                 where abs(coalesce(p_interes, 0) - coalesce(p_capital, 0) * r / 100) < 1)
$$;

create or replace function _cobro_ajuste_hora(p_carga bigint)
returns integer language plpgsql security definer set search_path to 'public' as $$
declare v_fecha date; n int := 0;
begin
  select fecha into v_fecha from cobro_cargas where id = p_carga;
  if v_fecha is null then return 0; end if;

  with x as (
    select q.id, q.balance_total
    from cobro_cuotas q
    where q.carga_id = p_carga and not coalesce(q.nivelado, false) and coalesce(q.mora, 0) = 0
      and coalesce(q.ajuste_hora, 0) = 0 and q.balance_total > 0.004 and q.fecha_cuota < v_fecha
      and q.interes - q.balance_total > 0.5
      and not _cobro_quincena_exacta(q.interes, q.capital)
      and exists (
        select 1 from cobro_cuotas a join cobro_cargas g on g.id = a.carga_id
        where a.clave = q.clave and a.fecha_cuota = q.fecha_cuota and a.modalidad is not distinct from q.modalidad
          and g.fecha < v_fecha and g.fecha >= v_fecha - 45
          and a.interes + 0.01 < q.interes
          and not _cobro_quincena_exacta(q.interes, a.capital)
          -- el pago se hizo después de esa carga y cubrió al menos lo que esa carga pedía
          and q.interes - q.balance_total > a.interes - a.balance_total - coalesce(a.ajuste_hora, 0) + 0.5
          and q.interes - q.balance_total >= a.balance_total + coalesce(a.ajuste_hora, 0) - 0.01)
  )
  update cobro_cuotas q set ajuste_hora = x.balance_total, balance_cuota = 0, balance_total = 0, int_pend = 0, cap_pend = 0, cuenta = false
  from x where q.id = x.id;
  get diagnostics n = row_count;

  -- La meta del ciclo trae la misma cuota con el mismo sobrante
  update cobro_meta_cuotas m set ajuste_hora = m.balance_total, interes = m.interes - m.balance_total, balance_total = 0, int_pend = 0
  from cobro_cuotas q
  where m.carga_id = p_carga and q.carga_id = p_carga and q.ajuste_hora > 0
    and m.clave = q.clave and m.fecha_cuota = q.fecha_cuota and not coalesce(m.nivelado, false)
    and coalesce(m.ajuste_hora, 0) = 0 and m.balance_total > 0.004 and abs(m.balance_total - q.ajuste_hora) < 0.02;

  return n;
end $$;
revoke all on function _cobro_ajuste_hora(bigint) from public, anon, authenticated;
revoke all on function _cobro_quincena_exacta(numeric, numeric) from public, anon;

-- Cobro: la cuota ajustada (saldo 0) ya no sale entre las cuotas pendientes
do $m$
declare d text;
begin
  d := pg_get_viewdef('cobro_q_actual'::regclass);
  if position('q.balance_total > 0.004' in d) = 0 then
    d := replace(d, 'WHERE ((q.carga_id = (', 'WHERE ((q.balance_total > 0.004) AND (q.carga_id = (');
    if position('q.balance_total > 0.004' in d) = 0 then raise exception 'No se pudo ajustar cobro_q_actual'; end if;
    execute 'create or replace view cobro_q_actual as ' || d;
  end if;
end $m$;

-- La detección de pagos compara los montos originales de YIT (para no ver pagos falsos ni perder pagos reales)
do $m$
declare d text; o text;
begin
  o := pg_get_functiondef('_cobro_detectar_pagos(bigint)'::regprocedure);
  d := replace(o, 'a.balance_total - coalesce(b.balance_total, 0) monto',
                  '(a.balance_total + coalesce(a.ajuste_hora, 0)) - coalesce(b.balance_total + coalesce(b.ajuste_hora, 0), 0) monto');
  d := replace(d, 'greatest(0, a.int_pend - coalesce(b.int_pend, 0)) interes',
                  'greatest(0, (a.int_pend + coalesce(a.ajuste_hora, 0)) - coalesce(b.int_pend + coalesce(b.ajuste_hora, 0), 0)) interes');
  d := replace(d, 'order by interes, balance_total desc, id', 'order by interes, balance_total + coalesce(ajuste_hora, 0) desc, id');
  if d = o or position('a.ajuste_hora' in d) = 0 then raise exception 'No se pudo ajustar _cobro_detectar_pagos'; end if;
  execute d;
end $m$;

-- Cada carga nueva aplica el ajuste y lo cuenta en el resumen
do $m$
declare d text; o text;
begin
  o := pg_get_functiondef('cobro_cargar(date, jsonb, jsonb, jsonb, text, text, text)'::regprocedure);
  d := replace(o, E'  update cobro_cargas set resumen = jsonb_build_object(\n',
                  E'  perform _cobro_ajuste_hora(v_carga);\n\n  update cobro_cargas set resumen = jsonb_build_object(\n');
  d := replace(d, E'''pagos'', (select count(*) from cobro_pagos where carga_id = v_carga),',
                  E'''pagos'', (select count(*) from cobro_pagos where carga_id = v_carga),\n      ''ajuste_hora'', (select count(*) from cobro_cuotas where carga_id = v_carga and ajuste_hora > 0),');
  if d = o or position('_cobro_ajuste_hora' in d) = 0 or position('''ajuste_hora''' in d) = 0 then raise exception 'No se pudo ajustar cobro_cargar'; end if;
  execute d;
end $m$;

-- Puesta al día: cargas de diciembre
select _cobro_ajuste_hora(id) from cobro_cargas where fecha >= '2026-12-01' order by fecha;
