-- Panel de gestión (panel.html): gastos y rentabilidad + datos de cobros para el Panel (28-nov-2026)
-- * Solo ven y guardan el administrador y el gerente (Nery y Kevin). Las tablas no tienen políticas: todo pasa por funciones.
-- * El balance que se pega es acumulado del ciclo (9 → 8); la fecha es la del día en que se pega. Volver a pegar el mismo día reemplaza.
-- * Utilidad = ingresos − gastos operativos. Salidas a socios/financiamiento y sobrantes (neutros) no cuentan como gasto.
-- * Rentabilidad = utilidad / capital en cartera (saldo de capital de la lista de préstamos de Cobro). Meta 10 %.

insert into public.parametros (clave, valor, descripcion) values
  ('panel_meta_rentabilidad', 10, 'Panel: meta de rentabilidad del ciclo (% = utilidad neta / capital en cartera)')
on conflict (clave) do nothing;

create or replace function public._panel_puede()
returns boolean language sql stable security definer set search_path = public as $$
  select coalesce((select rol = 'admin' or 'gerente' = any(roles_extra) from public.perfiles where id = auth.uid() and activo), false)
$$;

-- ---------- Catálogo de categorías ----------
create table if not exists public.fin_catalogo (
  codigo text primary key,
  nombre text not null,
  tipo text not null check (tipo in ('ingreso', 'gasto', 'socios', 'neutro'))
);
alter table public.fin_catalogo enable row level security;

insert into public.fin_catalogo (codigo, nombre, tipo) values
  ('AD',  'Adelantos', 'socios'),
  ('ADE', 'Adelantos a empleados', 'socios'),
  ('NI',  'Nuevos inversionistas / financiamiento', 'socios'),
  ('DSC', 'Sobrante de caja', 'neutro'),
  ('SC',  'Sobrante de caja', 'neutro'),
  ('SCI', 'Sobrante de caja', 'neutro')
on conflict (codigo) do nothing;

-- ---------- Balances (uno por día; acumulado del ciclo) ----------
create table if not exists public.fin_balances (
  id bigserial primary key,
  ciclo date not null,
  fecha date not null,
  guardado_por uuid references public.perfiles(id) default auth.uid(),
  guardado_en timestamptz not null default now(),
  unique (ciclo, fecha)
);
create table if not exists public.fin_lineas (
  id bigserial primary key,
  balance_id bigint not null references public.fin_balances(id) on delete cascade,
  codigo text not null,
  nombre text not null,
  ingreso numeric not null default 0,
  egreso numeric not null default 0,
  tipo text not null check (tipo in ('ingreso', 'gasto', 'socios', 'neutro'))
);
create index if not exists fin_lineas_bal_idx on public.fin_lineas (balance_id);
alter table public.fin_balances enable row level security;
alter table public.fin_lineas enable row level security;

-- Clasificar una categoría (y todas sus líneas ya guardadas)
create or replace function public.fin_catalogo_guardar(p_codigo text, p_nombre text, p_tipo text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not _panel_puede() then raise exception 'Sin permiso'; end if;
  if p_tipo not in ('ingreso', 'gasto', 'socios', 'neutro') then raise exception 'Tipo no válido'; end if;
  p_codigo := upper(trim(p_codigo));
  if p_codigo = '' then raise exception 'Falta el código'; end if;
  insert into fin_catalogo (codigo, nombre, tipo) values (p_codigo, coalesce(nullif(trim(p_nombre), ''), p_codigo), p_tipo)
  on conflict (codigo) do update set tipo = excluded.tipo, nombre = coalesce(nullif(trim(p_nombre), ''), fin_catalogo.nombre);
  update fin_lineas set tipo = p_tipo where codigo = p_codigo;
end $$;

-- p_lineas: [{c: código, n: nombre, i: ingreso, e: egreso}]  (balance acumulado del ciclo, fecha = hoy)
create or replace function public.fin_balance_guardar(p_lineas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare hoy date := _cobro_hoy(); v_ciclo date := _cobro_ciclo(_cobro_hoy()); b bigint; n int;
begin
  if not _panel_puede() then raise exception 'Solo el gerente o el administrador guardan el balance'; end if;
  if jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then raise exception 'No hay líneas en el balance'; end if;
  -- Categorías de intereses se reconocen solas como ingreso
  insert into fin_catalogo (codigo, nombre, tipo)
  select distinct upper(trim(x->>'c')), trim(x->>'n'), 'ingreso' from jsonb_array_elements(p_lineas) x
  where trim(x->>'n') ilike 'interes%' and nullif(trim(x->>'c'), '') is not null
  on conflict (codigo) do nothing;

  insert into fin_balances (ciclo, fecha) values (v_ciclo, hoy)
  on conflict (ciclo, fecha) do update set guardado_por = auth.uid(), guardado_en = now()
  returning id into b;
  delete from fin_lineas where balance_id = b;
  insert into fin_lineas (balance_id, codigo, nombre, ingreso, egreso, tipo)
  select b, upper(trim(x->>'c')), left(trim(x->>'n'), 120), coalesce((x->>'i')::numeric, 0), coalesce((x->>'e')::numeric, 0),
         coalesce((select tipo from fin_catalogo k where k.codigo = upper(trim(x->>'c'))), 'gasto')
  from jsonb_array_elements(p_lineas) x
  where nullif(trim(x->>'c'), '') is not null and (coalesce((x->>'i')::numeric, 0) <> 0 or coalesce((x->>'e')::numeric, 0) <> 0);
  get diagnostics n = row_count;
  return jsonb_build_object('balance', b, 'ciclo', v_ciclo, 'fecha', hoy, 'lineas', n);
end $$;

-- Datos de gastos y rentabilidad para el Panel
create or replace function public.panel_finanzas()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare hoy date := _cobro_hoy(); v_ciclo date := _cobro_ciclo(_cobro_hoy()); cp bigint;
begin
  if not _panel_puede() then raise exception 'Sin permiso'; end if;
  select id into cp from cobro_cargas c where exists (select 1 from cobro_prestamos q where q.carga_id = c.id) order by fecha desc limit 1;
  return (
    with tot as (
      select b.id, b.ciclo, b.fecha,
             coalesce(sum(l.ingreso - l.egreso) filter (where l.tipo = 'ingreso'), 0) ingreso,
             coalesce(sum(l.egreso - l.ingreso) filter (where l.tipo = 'gasto'), 0) gasto,
             coalesce(sum(l.egreso - l.ingreso) filter (where l.tipo = 'socios'), 0) socios
      from fin_balances b left join fin_lineas l on l.balance_id = b.id group by b.id
    ), ult as (
      select distinct on (ciclo) * from tot order by ciclo, fecha desc
    ), act as (select id from tot where ciclo = v_ciclo order by fecha desc limit 1)
    select jsonb_build_object(
      'hoy', hoy, 'ciclo', v_ciclo,
      'meta_pct', coalesce((select valor from parametros where clave = 'panel_meta_rentabilidad'), 10),
      'capital', (select round(coalesce(sum(balance_capital), 0), 2) from cobro_prestamos where carga_id = cp),
      'capital_fecha', (select fecha from cobro_cargas where id = cp),
      'catalogo', (select coalesce(jsonb_agg(jsonb_build_object('c', codigo, 'n', nombre, 't', tipo) order by codigo), '[]') from fin_catalogo),
      'actual', (select jsonb_build_object('fecha', t.fecha, 'ingreso', round(t.ingreso, 2), 'gasto', round(t.gasto, 2), 'socios', round(t.socios, 2))
                 from tot t join act on act.id = t.id),
      'lineas', (select coalesce(jsonb_agg(jsonb_build_object('c', l.codigo, 'n', l.nombre, 'i', l.ingreso, 'e', l.egreso, 't', l.tipo,
                   'cat', exists (select 1 from fin_catalogo k where k.codigo = l.codigo)) order by l.egreso desc, l.ingreso desc), '[]')
                 from fin_lineas l join act on act.id = l.balance_id),
      'cortes', (select coalesce(jsonb_agg(jsonb_build_object('fecha', fecha, 'ingreso', round(ingreso, 2), 'gasto', round(gasto, 2)) order by fecha), '[]')
                 from tot where ciclo = v_ciclo),
      'ciclos', (select coalesce(jsonb_agg(jsonb_build_object('ciclo', ciclo, 'fecha', fecha, 'ingreso', round(ingreso, 2), 'gasto', round(gasto, 2)) order by ciclo), '[]')
                 from (select * from ult order by ciclo desc limit 7) z)
    )
  );
end $$;

-- Datos de cobros para el Panel (resumen; el detalle sigue en la pestaña Cobro de Verify)
create or replace function public.panel_cobros()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare hoy date := _cobro_hoy(); v_ciclo date := _cobro_ciclo(_cobro_hoy()); cq bigint; cp bigint; cm bigint; ex jsonb;
begin
  if not _panel_puede() then raise exception 'Sin permiso'; end if;
  select id into cq from cobro_cargas c where exists (select 1 from cobro_cuotas q where q.carga_id = c.id) order by fecha desc limit 1;
  select id into cp from cobro_cargas c where exists (select 1 from cobro_prestamos q where q.carga_id = c.id) order by fecha desc limit 1;
  select id into cm from cobro_cargas c where exists (select 1 from cobro_meta_cuotas q where q.carga_id = c.id and q.ciclo = v_ciclo) order by fecha desc limit 1;
  ex := cobro_extra();
  return (
    with cli as (
      select clave, min(nombre) nombre, min(fecha_cuota) filter (where cuenta) f0, sum(balance_total) filter (where cuenta) bt
      from cobro_cuotas where carga_id = cq group by clave
    ), mora as (
      select c.clave, c.bt, hoy - c.f0 dias, coalesce((select sum(p.balance_capital) from cobro_prestamos p where p.carga_id = cp and p.clave = c.clave), 0) cap
      from cli c where c.f0 is not null and c.bt > 0
    ), ms as (
      select distinct on (cartera_id) cartera_id, meta from cobro_meta_sistema where ciclo = v_ciclo order by cartera_id, fecha desc
    )
    select jsonb_build_object(
      'hoy', hoy, 'ciclo', v_ciclo, 'ciclo_fin', (v_ciclo + interval '1 month')::date - 1,
      'fecha_cuotas', (select fecha from cobro_cargas where id = cq),
      'fecha_prestamos', (select fecha from cobro_cargas where id = cp),
      'cartera', (select jsonb_build_object('capital', round(coalesce(sum(balance_capital), 0), 2), 'prestamos', count(*)) from cobro_prestamos where carga_id = cp),
      'meta_fecha', (select round(coalesce(sum(interes), 0), 2) from cobro_meta_cuotas where carga_id = cm),
      'meta_cierre', (select round(sum(meta), 2) from ms),
      'cobrado', coalesce(ex->'cobrado', '[]'),
      'tramos', (select coalesce(jsonb_agg(jsonb_build_object('t', t, 'n', n, 'saldo', round(s, 2), 'cap', round(c, 2)) order by o), '[]')
                 from (select case when dias <= 7 then 1 when dias <= 30 then 2 when dias <= 60 then 3 when dias <= 90 then 4 else 5 end o,
                              case when dias <= 7 then '1-7' when dias <= 30 then '8-30' when dias <= 60 then '31-60' when dias <= 90 then '61-90' else '90+' end t,
                              count(*) n, sum(bt) s, sum(cap) c from mora where dias >= 1 group by 1, 2) z),
      'gestiones', jsonb_build_object(
        'hoy', (select count(*) from cobro_gestiones where (creado_en at time zone 'America/Tegucigalpa')::date = hoy),
        'sem', (select count(*) from cobro_gestiones where creado_en >= now() - interval '7 days'),
        'prom_pend_n', (select count(*) from cobro_promesas where estado = 'pendiente'),
        'prom_pend_m', (select coalesce(round(sum(monto), 2), 0) from cobro_promesas where estado = 'pendiente'),
        'cumplidas', (select count(*) from cobro_promesas where estado = 'cumplida' and cerrada_en >= now() - interval '7 days'),
        'incumplidas', (select count(*) from cobro_promesas where estado = 'incumplida' and cerrada_en >= now() - interval '7 days'),
        'meta_dia', coalesce((select valor from parametros where clave = 'cobro_meta_gestiones'), 40)),
      'carteras', (select coalesce(jsonb_agg(jsonb_build_object('id', id, 'nombre', nombre) order by orden), '[]') from carteras where activa)
    )
  );
end $$;

grant execute on function public._panel_puede() to authenticated;
grant execute on function public.fin_catalogo_guardar(text, text, text) to authenticated;
grant execute on function public.fin_balance_guardar(jsonb) to authenticated;
grant execute on function public.panel_finanzas() to authenticated;
grant execute on function public.panel_cobros() to authenticated;
