-- Análisis automático: arreglos pedidos por Somar el 29-dic-2026 ("Los cuatro arreglos").
--  1. Saldo de préstamos de VerifyCredit que YIT todavía no muestra (YIT desembolsa 7 a 10 días después).
--     En un refinanciamiento hecho en VerifyCredit, el préstamo viejo de YIT ya no cuenta.
--  2. La mora pendiente se resta del disponible.
--  3. Lista de pagos de YIT (único reporte de pagos, por mes contable): fecha real de cada pago.
--  4. Ajuste por la hora de YIT: se puede apagar desde la fecha en que el proveedor lo corrija.
-- Todo es nuevo o queda igual mientras no se cargue la lista ni se ponga la fecha de la corrección.

-- ---------- 3. Lista de pagos de YIT ----------
create table if not exists public.yit_pagos_lista (
  id bigserial primary key,
  clave text not null,
  cliente text not null,
  tipo text,
  valor numeric not null,
  fecha date not null,            -- fecha del pago (columna Fecha)
  registrado timestamp,           -- fecha y hora en que se registró en YIT (hora de Honduras)
  caja text,
  cartera text,
  usuario text,
  archivo text,
  cargado_en timestamptz not null default now(),
  cargado_por uuid default auth.uid()
);
create unique index if not exists yit_pagos_lista_uk on public.yit_pagos_lista (clave, fecha, coalesce(registrado, '1900-01-01'::timestamp), valor, coalesce(tipo, ''));
create index if not exists yit_pagos_lista_clave_reg on public.yit_pagos_lista (clave, registrado);
alter table public.yit_pagos_lista enable row level security;
revoke all on public.yit_pagos_lista from anon, authenticated;

create or replace function public.yit_pagos_lista_cargar(p_filas jsonb, p_archivo text default null)
returns jsonb language plpgsql security definer set search_path to 'public' set statement_timeout to '60s' as $$
declare n_total int; n_nuevos int; v_desde date; v_hasta date;
begin
  if not _cobro_puede_cargar() then raise exception 'Solo el analista, el gerente o el administrador cargan los archivos de cobro'; end if;
  if p_filas is null or jsonb_typeof(p_filas) <> 'array' then raise exception 'El archivo no trae pagos'; end if;
  with x as (
    select trim(f->>'c') cliente, nullif(trim(f->>'t'), '') tipo, (f->>'v')::numeric valor, (f->>'f')::date fecha,
           nullif(f->>'r', '')::timestamp registrado, nullif(trim(f->>'caja'), '') caja, nullif(trim(f->>'cart'), '') cartera, nullif(trim(f->>'u'), '') usuario
      from jsonb_array_elements(p_filas) f
     where coalesce(trim(f->>'c'), '') <> '' and f->>'f' is not null and coalesce((f->>'v')::numeric, 0) > 0
  ), ins as (
    insert into yit_pagos_lista (clave, cliente, tipo, valor, fecha, registrado, caja, cartera, usuario, archivo)
    select _rf_key(cliente), cliente, tipo, valor, fecha, registrado, caja, cartera, usuario, left(p_archivo, 200) from x
    on conflict do nothing returning 1
  )
  select (select count(*) from x), (select count(*) from ins), (select min(fecha) from x), (select max(fecha) from x)
    into n_total, n_nuevos, v_desde, v_hasta;
  return jsonb_build_object('filas', n_total, 'nuevos', n_nuevos, 'repetidos', n_total - n_nuevos, 'desde', v_desde, 'hasta', v_hasta,
    'total_desde', (select min(fecha) from yit_pagos_lista), 'total_hasta', (select max(fecha) from yit_pagos_lista));
end $$;
revoke all on function public.yit_pagos_lista_cargar(jsonb, text) from public, anon;
grant execute on function public.yit_pagos_lista_cargar(jsonb, text) to authenticated;

-- ---------- 1, 2 y 3: datos extra para el análisis automático de un cliente ----------
-- Solo lee. Devuelve el saldo, los intereses y la mora que cuentan (YIT y préstamos de VerifyCredit que YIT aún no muestra)
-- y la fecha real de los pagos que Cobro detectó (Cobro los fecha el día en que se sube el reporte de cuotas).
create or replace function public.aa_datos(p_clave text, p_desde date default '2020-01-01')
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare k text := p_clave; c record; v_lista bigint; v_refi date; v_cli bigint[]; v_vc jsonb; r jsonb;
begin
  if mi_rol() is null then raise exception 'Sin permiso'; end if;
  select id, fecha into c from cobro_cargas order by id desc limit 1;
  v_lista := _cobro_lista_hasta(coalesce(c.fecha, current_date));
  select array_agg(cl.id) into v_cli from clientes cl
   where coalesce(nullif(trim(cl.cod_yit), ''), _rf_key(cl.nombre)) = k and not coalesce(cl.es_prueba, false);

  -- Préstamos activos de VerifyCredit que YIT todavía no muestra: sin un préstamo de YIT del mismo cliente,
  -- con el mismo monto y fecha a menos de 10 días (YIT puede registrarlo unos días antes o después).
  select coalesce(jsonb_agg(jsonb_build_object('id', v.id, 'fecha', v.fecha, 'monto', v.monto, 'saldo', v.saldo, 'intereses', v.intereses, 'mora', v.mora, 'tipo', v.tipo) order by v.fecha), '[]'),
         min(v.fecha) filter (where v.tipo = 'refinanciamiento')
    into v_vc, v_refi
    from (select p.id, p.fecha_desembolso fecha, p.monto, coalesce(p.saldo_capital, p.monto) saldo,
                 coalesce((select sum(coalesce(q.int_pendiente, 0)) from prestamos_cuotas q where q.prestamo_id = p.id and q.fecha <= coalesce(c.fecha, current_date)), 0) intereses,
                 coalesce(p.saldo_mora, 0) mora, s.tipo
            from prestamos p left join solicitudes s on s.id = p.solicitud_id
           where p.cliente_id = any(coalesce(v_cli, '{}')) and p.origen = 'propio' and p.estado = 'activo' and p.inicio_vc is null
             and not exists (select 1 from cobro_prestamos y where y.carga_id = v_lista and y.clave = k
                              and round(y.capital) = round(p.monto) and abs(y.fecha - p.fecha_desembolso) <= 10)) v;
  -- v_refi: refinanciamiento hecho en VerifyCredit que YIT aún no registra; los préstamos de YIT de antes quedaron pagados con él

  r := jsonb_build_object(
    'carga_fecha', c.fecha,
    'refi_pendiente', v_refi,
    'yit_reemplazado', v_refi is not null and not exists (select 1 from cobro_prestamos y where y.carga_id = v_lista and y.clave = k and y.fecha >= v_refi),
    'yit_prestamos', coalesce((select jsonb_agg(jsonb_build_object('fecha', y.fecha, 'capital', y.capital, 'saldo', y.balance_capital, 'tipo', y.tipo) order by y.fecha)
                                 from cobro_prestamos y where y.carga_id = v_lista and y.clave = k), '[]'),
    'mora', (select round(sum(coalesce(q.mora, 0)), 2) from cobro_cuotas q where q.carga_id = c.id and q.clave = k and q.fecha_cuota <= c.fecha),
    'vc_pendientes', v_vc,
    -- Lista de pagos de YIT: qué tanto cubre, los pagos del cliente y la hora en que se subió cada reporte de cuotas en que
    -- Cobro detectó un pago (Cobro fecha el pago el día de la carga). La app junta cada pago de la lista con su detección.
    'lista_desde', (select min(fecha) from yit_pagos_lista), 'lista_hasta', (select max(fecha) from yit_pagos_lista),
    'dias_cobro', coalesce((select jsonb_agg(jsonb_build_object('fecha', g.fecha_pago, 'hasta', to_char(g.hasta at time zone 'America/Tegucigalpa', 'YYYY-MM-DD"T"HH24:MI:SS')) order by g.fecha_pago)
                              from (select x.fecha_pago, max(cg.cargado_en) hasta from cobro_pagos x join cobro_cargas cg on cg.id = x.carga_id
                                     where x.clave = k and x.fecha_pago >= p_desde group by x.fecha_pago) g), '[]'),
    'lista_pagos', coalesce((select jsonb_agg(jsonb_build_object('fecha', l.fecha, 'valor', l.valor, 'registrado', to_char(l.registrado, 'YYYY-MM-DD"T"HH24:MI:SS'), 'tipo', l.tipo) order by l.registrado, l.fecha)
                               from yit_pagos_lista l where l.clave = k and l.fecha >= p_desde - 10), '[]')
  );
  return r;
end $$;
revoke all on function public.aa_datos(text, date) from public, anon;
grant execute on function public.aa_datos(text, date) to authenticated;

-- ---------- 4. Ajuste por la hora de YIT ----------
-- (19-dic-2026) YIT parece usar hora UTC: pagos de solo interés hechos de noche dejaban un sobrante y se toman como pagados.
-- El proveedor quedó de corregirlo. Desde la fecha guardada en config_app 'yit_hora_corregida' ya no se ajustan cuotas
-- con fecha igual o posterior (las de antes siguen como estaban). Sin fecha guardada todo sigue igual que hoy.
create or replace function public._cobro_ajuste_hora(p_carga bigint)
returns integer language plpgsql security definer set search_path to 'public' as $function$
declare v_fecha date; n int := 0; v_corr date;
begin
  select fecha into v_fecha from cobro_cargas where id = p_carga;
  if v_fecha is null then return 0; end if;
  select nullif(valor, '')::date into v_corr from config_app where clave = 'yit_hora_corregida';

  with x as (
    select q.id, q.balance_total
    from cobro_cuotas q
    where q.carga_id = p_carga and not coalesce(q.nivelado, false) and coalesce(q.mora, 0) = 0
      and coalesce(q.ajuste_hora, 0) = 0 and q.balance_total > 0.004 and q.fecha_cuota < v_fecha
      and (v_corr is null or q.fecha_cuota < v_corr)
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
end $function$;

-- Estado del ajuste para la pantalla de carga: cuántas cuotas ajustó la última carga y, si ya hay fecha de corrección,
-- cuántas cuotas nuevas tendrían el mismo sobrante (si hay, YIT no lo corrigió del todo).
create or replace function public.cobro_ajuste_hora_estado()
returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare c record; v_corr date; n_desp int := 0;
begin
  if mi_rol() is null then raise exception 'Sin permiso'; end if;
  select id, fecha into c from cobro_cargas where exists (select 1 from cobro_cuotas q where q.carga_id = cobro_cargas.id) order by fecha desc, id desc limit 1;
  select nullif(valor, '')::date into v_corr from config_app where clave = 'yit_hora_corregida';
  if v_corr is not null and c.id is not null then
    select count(*) into n_desp from cobro_cuotas q
     where q.carga_id = c.id and not coalesce(q.nivelado, false) and coalesce(q.mora, 0) = 0 and coalesce(q.ajuste_hora, 0) = 0
       and q.balance_total > 0.004 and q.fecha_cuota < c.fecha and q.fecha_cuota >= v_corr and q.interes - q.balance_total > 0.5
       and not _cobro_quincena_exacta(q.interes, q.capital)
       and exists (select 1 from cobro_cuotas a join cobro_cargas g on g.id = a.carga_id
                    where a.clave = q.clave and a.fecha_cuota = q.fecha_cuota and a.modalidad is not distinct from q.modalidad
                      and g.fecha < c.fecha and g.fecha >= c.fecha - 45 and a.interes + 0.01 < q.interes
                      and q.interes - q.balance_total >= a.balance_total + coalesce(a.ajuste_hora, 0) - 0.01);
  end if;
  return jsonb_build_object('carga_fecha', c.fecha, 'corregida_desde', v_corr,
    'ajustadas', (select count(*) from cobro_cuotas q where q.carga_id = c.id and q.ajuste_hora > 0),
    'monto', (select round(coalesce(sum(q.ajuste_hora), 0), 2) from cobro_cuotas q where q.carga_id = c.id and q.ajuste_hora > 0),
    'nuevas_con_sobrante', n_desp);
end $$;
revoke all on function public.cobro_ajuste_hora_estado() from public, anon;
grant execute on function public.cobro_ajuste_hora_estado() to authenticated;

-- Solo el administrador guarda la fecha en que YIT corrigió la hora (null la borra y el ajuste vuelve a ser como antes)
create or replace function public.cobro_ajuste_hora_guardar(p_desde date)
returns jsonb language plpgsql security definer set search_path to 'public' as $$
begin
  if not tiene_rol('admin') then raise exception 'Solo el administrador cambia esto'; end if;
  if p_desde is null then delete from config_app where clave = 'yit_hora_corregida';
  else
    insert into config_app (clave, valor, actualizado_en, actualizado_por) values ('yit_hora_corregida', p_desde::text, now(), auth.uid())
    on conflict (clave) do update set valor = excluded.valor, actualizado_en = now(), actualizado_por = auth.uid();
  end if;
  return cobro_ajuste_hora_estado();
end $$;
revoke all on function public.cobro_ajuste_hora_guardar(date) from public, anon;
grant execute on function public.cobro_ajuste_hora_guardar(date) to authenticated;
