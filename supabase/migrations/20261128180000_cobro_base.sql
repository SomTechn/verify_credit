-- Módulo de cobro (antes Mora Pro), fase 1 (28-nov-2026)
-- Carga diaria de 3 archivos del sistema: reporte de cuotas pendientes (1-ene → hoy), lista de préstamos
-- y reporte de cuotas del ciclo (9 → 8) para la meta. Cada carga guarda una foto por día; comparando
-- una foto con la anterior se detectan los pagos (cuota que desaparece = pagada; balance que baja = abono).
-- Reglas de Somar:
--  * Nivelado: interés pendiente = Balance total − Capital (mínimo 0); capital pendiente = el resto.
--  * Solo interés (PREST): todo el Balance total es interés.
--  * Saldo residual (no cuenta como mora): PREST con Balance total ≤ L 100 o menor al 20% del interés
--    de la cuota; nivelado con Balance total < L 200. Editables en Parámetros.
--  * Días de atraso = hoy − fecha de la cuota más antigua que cuenta.
--  * Meta del ciclo = suma de la columna Interés de las cuotas del ciclo; cobrado = interés de esas cuotas
--    que ya no está pendiente + intereses cobrados de cuotas anteriores al ciclo.
-- Todo pasa por funciones security definer (RLS sin políticas).

-- ---------- Cartera Mora Temprana (la lleva el gestor de Gestión Presencial) ----------
insert into public.carteras (id, nombre, orden) values (6, 'Mora Temprana', 5) on conflict (id) do nothing;
update public.perfiles set carteras = array_append(carteras, 6::smallint)
 where rol = 'gestor' and 3::smallint = any(carteras) and not 6::smallint = any(carteras);

-- ---------- Parámetros ----------
insert into public.parametros (clave, valor, descripcion) values
  ('cobro_prest_min', 100, 'Cobro: en préstamos solo interés, la cuota cuenta como mora solo si su Balance total es mayor a este monto (L)'),
  ('cobro_prest_pct', 20, 'Cobro: en préstamos solo interés, la cuota cuenta como mora solo si su Balance total es al menos este % del interés de la cuota'),
  ('cobro_niv_min', 200, 'Cobro: en préstamos nivelados, la cuota cuenta como mora solo si su Balance total es de al menos este monto (L)'),
  ('cobro_dias_tardio', 3, 'Cobro: un pago cuenta como tardío si se hizo más de estos días después de la fecha de la cuota')
on conflict (clave) do nothing;

-- ---------- Tablas ----------
create table if not exists public.cobro_cargas (
  id bigserial primary key,
  fecha date not null unique,                 -- día del reporte (una carga por día; volver a subir reemplaza)
  archivo_cuotas text, archivo_prestamos text, archivo_metas text,
  cargado_por uuid references public.perfiles(id) default auth.uid(),
  cargado_en timestamptz not null default now(),
  resumen jsonb not null default '{}'
);

-- Cuotas pendientes (foto del día)
create table if not exists public.cobro_cuotas (
  id bigserial primary key,
  carga_id bigint not null references public.cobro_cargas(id) on delete cascade,
  clave text not null, nombre text not null,
  modalidad text, nivelado boolean not null,
  fecha_cuota date not null,
  capital numeric not null default 0, interes numeric not null default 0,
  balance_cuota numeric, mora numeric not null default 0, balance_total numeric not null default 0,
  int_pend numeric not null default 0, cap_pend numeric not null default 0,
  cuenta boolean not null,                    -- false = saldo residual
  cartera_txt text, cartera_id smallint references public.carteras(id)
);
create index if not exists cobro_cuotas_carga_idx on public.cobro_cuotas (carga_id, clave);

-- Lista de préstamos (foto del día)
create table if not exists public.cobro_prestamos (
  id bigserial primary key,
  carga_id bigint not null references public.cobro_cargas(id) on delete cascade,
  clave text not null, nombre text not null, tipo text, fecha date,
  capital numeric, balance_capital numeric, balance_cuotas numeric, balance_mora numeric, balance_total numeric,
  dia_pago text, cartera_txt text, cartera_id smallint references public.carteras(id)
);
create index if not exists cobro_prestamos_carga_idx on public.cobro_prestamos (carga_id, clave);

-- Cuotas del ciclo para la meta (foto del día)
create table if not exists public.cobro_meta_cuotas (
  id bigserial primary key,
  carga_id bigint not null references public.cobro_cargas(id) on delete cascade,
  ciclo date not null,                        -- día 9 en que empieza el ciclo
  clave text not null, nombre text not null, modalidad text, nivelado boolean not null,
  fecha_cuota date not null, capital numeric not null default 0, interes numeric not null default 0,
  balance_total numeric not null default 0, int_pend numeric not null default 0,
  cartera_txt text, cartera_id smallint references public.carteras(id)
);
create index if not exists cobro_meta_carga_idx on public.cobro_meta_cuotas (carga_id);

-- Pagos detectados entre una carga y la anterior
create table if not exists public.cobro_pagos (
  id bigserial primary key,
  carga_id bigint not null references public.cobro_cargas(id) on delete cascade,
  fecha_pago date not null,                   -- fecha de la carga en que se notó el pago
  clave text not null, nombre text not null, modalidad text,
  fecha_cuota date not null,
  monto numeric not null,                     -- cuánto bajó el Balance total
  interes numeric not null default 0,         -- cuánto bajó el interés pendiente
  completo boolean not null,                  -- la cuota desapareció del reporte
  dias int not null,                          -- fecha_pago − fecha_cuota (mínimo 0)
  cartera_id smallint references public.carteras(id)
);
create index if not exists cobro_pagos_clave_idx on public.cobro_pagos (clave);
create index if not exists cobro_pagos_fecha_idx on public.cobro_pagos (fecha_pago);

alter table public.cobro_cargas enable row level security;
alter table public.cobro_cuotas enable row level security;
alter table public.cobro_prestamos enable row level security;
alter table public.cobro_meta_cuotas enable row level security;
alter table public.cobro_pagos enable row level security;

-- ---------- Reglas ----------
create or replace function public._cobro_hoy()
returns date language sql stable as $$ select (now() at time zone 'America/Tegucigalpa')::date $$;

-- Día 9 en que empieza el ciclo que contiene la fecha
create or replace function public._cobro_ciclo(d date)
returns date language sql immutable as $$
  select case when extract(day from d) >= 9 then date_trunc('month', d)::date + 8
              else (date_trunc('month', d) - interval '1 month')::date + 8 end
$$;

create or replace function public._cobro_cartera(p text)
returns smallint language sql stable security definer set search_path = public as $$
  select id from carteras where lower(nombre) = lower(trim(coalesce(p, ''))) limit 1
$$;

-- ¿La cuota cuenta como mora? (false = saldo residual)
create or replace function public._cobro_cuenta(p_nivelado boolean, p_bt numeric, p_interes numeric)
returns boolean language sql stable security definer set search_path = public as $$
  select case when p_nivelado then coalesce(p_bt, 0) >= coalesce((select valor from parametros where clave = 'cobro_niv_min'), 200)
              else coalesce(p_bt, 0) > coalesce((select valor from parametros where clave = 'cobro_prest_min'), 100)
               and coalesce(p_bt, 0) >= coalesce(p_interes, 0) * coalesce((select valor from parametros where clave = 'cobro_prest_pct'), 20) / 100.0 end
$$;

create or replace function public._cobro_puede_cargar()
returns boolean language sql stable security definer set search_path = public as $$ select tiene_rol('analista') $$;

-- Detecta los pagos de una carga comparándola con la carga anterior que trae cuotas
create or replace function public._cobro_detectar_pagos(p_carga bigint)
returns int language plpgsql security definer set search_path = public as $$
declare v_fecha date; v_prev bigint; n int;
begin
  delete from cobro_pagos where carga_id = p_carga;
  select fecha into v_fecha from cobro_cargas where id = p_carga;
  select c.id into v_prev from cobro_cargas c
   where c.fecha < v_fecha and exists (select 1 from cobro_cuotas q where q.carga_id = c.id)
   order by c.fecha desc limit 1;
  if v_prev is null or not exists (select 1 from cobro_cuotas where carga_id = p_carga) then return 0; end if;
  with a as (
    select q.*, row_number() over (partition by clave, modalidad, fecha_cuota, round(capital, 2) order by interes, balance_total desc, id) rn
    from cobro_cuotas q where carga_id = v_prev
  ), b as (
    select q.*, row_number() over (partition by clave, modalidad, fecha_cuota, round(capital, 2) order by interes, balance_total desc, id) rn
    from cobro_cuotas q where carga_id = p_carga
  ), x as (
    select a.clave, a.nombre, a.modalidad, a.fecha_cuota, coalesce(b.cartera_id, a.cartera_id) cartera_id,
           b.id is null completo,
           a.balance_total - coalesce(b.balance_total, 0) monto,
           greatest(0, a.int_pend - coalesce(b.int_pend, 0)) interes
    from a left join b on b.clave = a.clave and b.modalidad is not distinct from a.modalidad and b.fecha_cuota = a.fecha_cuota
                      and round(b.capital, 2) = round(a.capital, 2) and b.rn = a.rn
  )
  insert into cobro_pagos (carga_id, fecha_pago, clave, nombre, modalidad, fecha_cuota, monto, interes, completo, dias, cartera_id)
  select p_carga, v_fecha, clave, nombre, modalidad, fecha_cuota, round(monto, 2), round(interes, 2), completo,
         greatest(0, v_fecha - fecha_cuota), cartera_id
  from x where monto > 0.009;
  get diagnostics n = row_count;
  return n;
end $$;

-- ---------- Carga (analista, gerente, admin) ----------
-- Filas tal como vienen los archivos (lectura en el navegador):
--  cuotas / metas: [{c, m, f, cap, i, bc, mora, bt, cart}]
--  préstamos:      [{c, t, f, cap, bal, cuo, mora, tot, dia, cart}]
-- Cualquiera de los tres puede venir vacío (null); los que vienen reemplazan los del mismo día.
create or replace function public.cobro_cargar(p_fecha date, p_cuotas jsonb, p_prestamos jsonb, p_metas jsonb,
                                               p_arch_cuotas text default null, p_arch_prestamos text default null, p_arch_metas text default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_carga bigint; v_fecha date := coalesce(p_fecha, _cobro_hoy()); nq int := 0; np int := 0; nm int := 0; npag int := 0; v_ciclo date;
begin
  if not _cobro_puede_cargar() then raise exception 'Solo el analista, el gerente o el administrador cargan los archivos de cobro'; end if;
  if v_fecha > _cobro_hoy() then raise exception 'La fecha del reporte no puede ser posterior a hoy'; end if;
  if coalesce(jsonb_array_length(case when jsonb_typeof(p_cuotas) = 'array' then p_cuotas end), 0)
   + coalesce(jsonb_array_length(case when jsonb_typeof(p_prestamos) = 'array' then p_prestamos end), 0)
   + coalesce(jsonb_array_length(case when jsonb_typeof(p_metas) = 'array' then p_metas end), 0) = 0 then
    raise exception 'Los archivos no traen filas';
  end if;

  insert into cobro_cargas (fecha) values (v_fecha)
  on conflict (fecha) do update set cargado_por = auth.uid(), cargado_en = now()
  returning id into v_carga;

  if jsonb_typeof(p_cuotas) = 'array' and jsonb_array_length(p_cuotas) > 0 then
    delete from cobro_cuotas where carga_id = v_carga;
    insert into cobro_cuotas (carga_id, clave, nombre, modalidad, nivelado, fecha_cuota, capital, interes, balance_cuota, mora, balance_total,
                              int_pend, cap_pend, cuenta, cartera_txt, cartera_id)
    select v_carga, _rf_key(c), c, m, niv, f, cap, i, bc, mora, bt,
           ip, greatest(0, bt - ip), _cobro_cuenta(niv, bt, i), cart, _cobro_cartera(cart)
    from (
      select trim(x->>'c') c, nullif(trim(x->>'m'), '') m, upper(coalesce(x->>'m', '')) like 'NIVEL%' niv, (x->>'f')::date f,
             coalesce((x->>'cap')::numeric, 0) cap, coalesce((x->>'i')::numeric, 0) i, (x->>'bc')::numeric bc,
             coalesce((x->>'mora')::numeric, 0) mora, coalesce((x->>'bt')::numeric, 0) bt, nullif(trim(x->>'cart'), '') cart
      from jsonb_array_elements(p_cuotas) x
      where nullif(trim(x->>'c'), '') is not null and (x->>'f') ~ '^\d{4}-\d{2}-\d{2}$'
    ) s, lateral (select case when niv then greatest(0, bt - cap) else bt end ip) z
    where f <= v_fecha and bt > 0.004;
    get diagnostics nq = row_count;
    if nq = 0 then raise exception 'El reporte de cuotas no trae cuotas pendientes reconocibles'; end if;
    update cobro_cargas set archivo_cuotas = left(p_arch_cuotas, 200) where id = v_carga;
    npag := _cobro_detectar_pagos(v_carga);
    -- La carga del día siguiente (si ya existía) se vuelve a comparar contra esta
    perform _cobro_detectar_pagos(c.id) from (select id from cobro_cargas where fecha > v_fecha order by fecha limit 1) c;
  end if;

  if jsonb_typeof(p_prestamos) = 'array' and jsonb_array_length(p_prestamos) > 0 then
    delete from cobro_prestamos where carga_id = v_carga;
    insert into cobro_prestamos (carga_id, clave, nombre, tipo, fecha, capital, balance_capital, balance_cuotas, balance_mora, balance_total, dia_pago, cartera_txt, cartera_id)
    select v_carga, _rf_key(x->>'c'), trim(x->>'c'), nullif(trim(x->>'t'), ''),
           case when (x->>'f') ~ '^\d{4}-\d{2}-\d{2}$' then (x->>'f')::date end,
           (x->>'cap')::numeric, (x->>'bal')::numeric, (x->>'cuo')::numeric, (x->>'mora')::numeric, (x->>'tot')::numeric,
           nullif(trim(x->>'dia'), ''), nullif(trim(x->>'cart'), ''), _cobro_cartera(x->>'cart')
    from jsonb_array_elements(p_prestamos) x
    where nullif(trim(x->>'c'), '') is not null;
    get diagnostics np = row_count;
    update cobro_cargas set archivo_prestamos = left(p_arch_prestamos, 200) where id = v_carga;
  end if;

  if jsonb_typeof(p_metas) = 'array' and jsonb_array_length(p_metas) > 0 then
    v_ciclo := _cobro_ciclo(v_fecha);
    delete from cobro_meta_cuotas where carga_id = v_carga;
    insert into cobro_meta_cuotas (carga_id, ciclo, clave, nombre, modalidad, nivelado, fecha_cuota, capital, interes, balance_total, int_pend, cartera_txt, cartera_id)
    select v_carga, v_ciclo, _rf_key(c), c, m, niv, f, cap, i, bt, case when niv then greatest(0, bt - cap) else bt end, cart, _cobro_cartera(cart)
    from (
      select trim(x->>'c') c, nullif(trim(x->>'m'), '') m, upper(coalesce(x->>'m', '')) like 'NIVEL%' niv, (x->>'f')::date f,
             coalesce((x->>'cap')::numeric, 0) cap, coalesce((x->>'i')::numeric, 0) i, greatest(0, coalesce((x->>'bt')::numeric, 0)) bt,
             nullif(trim(x->>'cart'), '') cart
      from jsonb_array_elements(p_metas) x
      where nullif(trim(x->>'c'), '') is not null and (x->>'f') ~ '^\d{4}-\d{2}-\d{2}$'
    ) s
    where f >= v_ciclo and f < (v_ciclo + interval '1 month')::date;
    get diagnostics nm = row_count;
    if nm = 0 then raise exception 'El reporte para la meta no trae cuotas del ciclo que empieza el %', to_char(v_ciclo, 'DD/MM/YYYY'); end if;
    update cobro_cargas set archivo_metas = left(p_arch_metas, 200) where id = v_carga;
  end if;

  update cobro_cargas set resumen = jsonb_build_object(
      'cuotas', (select count(*) from cobro_cuotas where carga_id = v_carga),
      'clientes', (select count(distinct clave) from cobro_cuotas where carga_id = v_carga),
      'prestamos', (select count(*) from cobro_prestamos where carga_id = v_carga),
      'metas', (select count(*) from cobro_meta_cuotas where carga_id = v_carga),
      'pagos', (select count(*) from cobro_pagos where carga_id = v_carga),
      'sin_cartera', (select count(*) from cobro_cuotas where carga_id = v_carga and cartera_id is null))
   where id = v_carga;

  return (select resumen || jsonb_build_object('carga', id, 'fecha', fecha) from cobro_cargas where id = v_carga);
end $$;

-- ---------- Datos para la pantalla ----------
create or replace function public.cobro_datos()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare todos boolean := tiene_rol('asesor', 'analista'); mis smallint[] := '{}';
  hoy date := _cobro_hoy(); v_ciclo date := _cobro_ciclo(_cobro_hoy());
  cq bigint; cp bigint; cm bigint; tard numeric := coalesce((select valor from parametros where clave = 'cobro_dias_tardio'), 3);
begin
  if not todos then
    if not _soy_gestor() then raise exception 'Sin permiso'; end if;
    mis := _mis_carteras();
  end if;
  select id into cq from cobro_cargas c where exists (select 1 from cobro_cuotas q where q.carga_id = c.id) order by fecha desc limit 1;
  select id into cp from cobro_cargas c where exists (select 1 from cobro_prestamos q where q.carga_id = c.id) order by fecha desc limit 1;
  select id into cm from cobro_cargas c where exists (select 1 from cobro_meta_cuotas q where q.carga_id = c.id and q.ciclo = v_ciclo) order by fecha desc limit 1;

  return (
    with cli as (
      select clave, min(nombre) nombre, mode() within group (order by cartera_id) cartera_id
      from cobro_cuotas where carga_id = cq group by clave
    ), vis as (
      select * from cli where todos or cartera_id = any(mis)
    ), tel as (
      select distinct on (k) k, telefono from (
        select _rf_key(nombre_cliente) k, telefono, creado_en from solicitudes where nullif(trim(telefono), '') is not null) s
      where k in (select clave from vis) order by k, creado_en desc
    )
    select jsonb_build_object(
      'todos', todos, 'carga', _cobro_puede_cargar(), 'hoy', hoy,
      'params', jsonb_build_object(
        'prest_min', coalesce((select valor from parametros where clave = 'cobro_prest_min'), 100),
        'prest_pct', coalesce((select valor from parametros where clave = 'cobro_prest_pct'), 20),
        'niv_min', coalesce((select valor from parametros where clave = 'cobro_niv_min'), 200),
        'dias_tardio', tard),
      'carteras', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre) order by orden), '[]') from carteras where activa),
      'mias', to_jsonb(mis),
      'gestores', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre, 'carteras', carteras) order by nombre), '[]')
                   from perfiles where activo and rol = 'gestor'),
      'cargas', (select coalesce(jsonb_agg(jsonb_build_object('fecha', c.fecha, 'en', c.cargado_en, 'por', (select nombre from perfiles where id = c.cargado_por),
                   'cuotas', c.archivo_cuotas, 'prestamos', c.archivo_prestamos, 'metas', c.archivo_metas, 'r', c.resumen) order by c.fecha desc), '[]')
                 from (select * from cobro_cargas order by fecha desc limit 10) c),
      'fecha_cuotas', (select fecha from cobro_cargas where id = cq),
      'fecha_prestamos', (select fecha from cobro_cargas where id = cp),
      -- Meta del ciclo por cartera
      'ciclo', jsonb_build_object('ini', v_ciclo, 'fin', (v_ciclo + interval '1 month')::date - 1,
        'fecha_meta', (select fecha from cobro_cargas where id = cm),
        'carteras', (select coalesce(jsonb_agg(jsonb_build_object('cartera_id', t.cartera_id, 'meta', round(t.meta, 2), 'cobrado_ciclo', round(t.cob, 2),
                        'pendiente', round(t.pend, 2), 'cuotas', t.n, 'pagadas', t.pag,
                        'cobrado_viejo', round(coalesce((select sum(interes) from cobro_pagos p where p.cartera_id is not distinct from t.cartera_id
                                                    and p.fecha_pago >= v_ciclo and p.fecha_cuota < v_ciclo), 0), 2))), '[]')
                     from (select cartera_id, sum(interes) meta, sum(greatest(0, interes - int_pend)) cob, sum(int_pend) pend, count(*) n,
                                  count(*) filter (where balance_total <= 0.004) pag
                           from cobro_meta_cuotas where carga_id = cm and (todos or cartera_id = any(mis)) group by cartera_id) t)),
      -- Pagos detectados en el ciclo por día (para avance diario)
      'pagos_dia', (select coalesce(jsonb_agg(jsonb_build_object('fecha', fecha_pago, 'cartera_id', cartera_id, 'monto', m, 'interes', i, 'n', n) order by fecha_pago), '[]')
                    from (select fecha_pago, cartera_id, round(sum(monto), 2) m, round(sum(interes), 2) i, count(*) n from cobro_pagos
                          where fecha_pago >= v_ciclo and (todos or cartera_id = any(mis)) group by fecha_pago, cartera_id) z),
      'clientes', (select coalesce(jsonb_agg(jsonb_build_object(
          'k', v.clave, 'nombre', v.nombre, 'cartera_id', v.cartera_id,
          'q', (select jsonb_agg(jsonb_build_array(q.fecha_cuota, q.modalidad, q.capital, q.interes, q.balance_total, q.int_pend, q.cap_pend, q.cuenta, q.mora) order by q.fecha_cuota)
                from cobro_cuotas q where q.carga_id = cq and q.clave = v.clave),
          'p', (select jsonb_agg(jsonb_build_array(p.tipo, p.fecha, p.capital, p.balance_capital, p.balance_total, p.dia_pago, p.balance_mora) order by p.fecha)
                from cobro_prestamos p where p.carga_id = cp and p.clave = v.clave),
          'pg', (select jsonb_build_object('n', count(*), 'tardios', count(*) filter (where dias > tard), 'max', max(dias),
                   'ult', (select jsonb_agg(jsonb_build_array(u.fecha_pago, u.fecha_cuota, u.monto, u.dias, u.completo) order by u.fecha_pago desc, u.fecha_cuota)
                           from (select * from cobro_pagos where clave = v.clave order by fecha_pago desc, fecha_cuota limit 12) u))
                 from cobro_pagos where clave = v.clave),
          'tel', (select telefono from tel where tel.k = v.clave)
        ) order by v.nombre), '[]') from vis v)
    ));
end $$;

grant execute on function public.cobro_datos() to authenticated;
grant execute on function public.cobro_cargar(date, jsonb, jsonb, jsonb, text, text, text) to authenticated;
revoke execute on function public._cobro_detectar_pagos(bigint) from public, anon, authenticated;
