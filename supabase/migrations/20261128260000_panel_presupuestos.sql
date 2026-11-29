-- Panel de gestión: presupuestos del ciclo (gastos y retiro de socios) y proyección de gastos (28-nov-2026)
-- * Presupuesto de gastos operativos del ciclo: L 460,000. Presupuesto de retiro de socios del ciclo: L 700,000.
-- * Cada categoría de gasto tiene un modo de proyección: 'ritmo' (se proyecta con el avance de los días), 'fijo' (pago único del ciclo,
--   con monto esperado opcional) o 'quincenal' (se paga el 15 y el último día del mes; se proyecta por quincenas pagadas).
-- * El balance pegado conserva las salidas a socios ya guardadas del día cuando el texto pegado no las trae.

insert into public.parametros (clave, valor, descripcion) values
  ('panel_presupuesto_gastos', 460000, 'Panel: presupuesto de gastos operativos por ciclo (L)'),
  ('panel_presupuesto_socios', 700000, 'Panel: presupuesto de retiro de socios por ciclo (L)')
on conflict (clave) do nothing;

alter table public.fin_catalogo add column if not exists modo text not null default 'ritmo' check (modo in ('ritmo', 'fijo', 'quincenal'));
alter table public.fin_catalogo add column if not exists monto_ciclo numeric check (monto_ciclo is null or monto_ciclo >= 0);

-- Clasificación inicial según lo que se paga cada mes
insert into public.fin_catalogo (codigo, nombre, tipo, modo) values
  ('PPQ', 'Pago de planilla quincenal', 'gasto', 'quincenal'),
  ('GL',  'Alquiler de local', 'gasto', 'fijo'),
  ('GSP', 'Energía eléctrica', 'gasto', 'fijo'),
  ('PL',  'Telefonía móvil corporativa', 'gasto', 'fijo'),
  ('GSS', 'Gastos de sistemas', 'gasto', 'fijo'),
  ('DES', 'Desarrollo de sistema', 'gasto', 'fijo'),
  ('GTL', 'Honorarios legales', 'gasto', 'fijo')
on conflict (codigo) do update set modo = excluded.modo where fin_catalogo.modo = 'ritmo';

-- Salidas a socios que lleva el ciclo al 28-nov-2026 (AD, ADE y NI). Si el balance del día existe, se agregan; si ya están, no se duplican.
insert into public.fin_lineas (balance_id, codigo, nombre, ingreso, egreso, tipo)
select b.id, v.c, v.n, 0, v.e, 'socios'
from public.fin_balances b
cross join (values ('AD', 'AD - Adelanto de dividendos', 84416.53), ('ADE', 'ADE - Adelanto de dividendos empresarial', 15472.68), ('NI', 'NI - Nueva inversión (de pasivos)', 3500.00)) v(c, n, e)
where b.ciclo = date '2026-11-09' and b.fecha = date '2026-11-28'
  and not exists (select 1 from public.fin_lineas l where l.balance_id = b.id and l.codigo = v.c);

-- Guardar presupuestos
create or replace function public.panel_presupuestos_guardar(p_gastos numeric, p_socios numeric)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not _panel_puede() then raise exception 'Sin permiso'; end if;
  if coalesce(p_gastos, 0) <= 0 or coalesce(p_socios, 0) <= 0 then raise exception 'Los presupuestos deben ser mayores que cero'; end if;
  insert into parametros (clave, valor, descripcion) values ('panel_presupuesto_gastos', p_gastos, 'Panel: presupuesto de gastos operativos por ciclo (L)')
  on conflict (clave) do update set valor = excluded.valor;
  insert into parametros (clave, valor, descripcion) values ('panel_presupuesto_socios', p_socios, 'Panel: presupuesto de retiro de socios por ciclo (L)')
  on conflict (clave) do update set valor = excluded.valor;
end $$;

-- Guardar el modo de proyección de una categoría de gasto (si no existe en el catálogo se crea como gasto)
create or replace function public.fin_proyeccion_guardar(p_codigo text, p_nombre text, p_modo text, p_monto numeric)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not _panel_puede() then raise exception 'Sin permiso'; end if;
  if p_modo not in ('ritmo', 'fijo', 'quincenal') then raise exception 'Modo no válido'; end if;
  p_codigo := upper(trim(p_codigo));
  if p_codigo = '' then raise exception 'Falta el código'; end if;
  insert into fin_catalogo (codigo, nombre, tipo, modo, monto_ciclo)
  values (p_codigo, coalesce(nullif(trim(p_nombre), ''), p_codigo), 'gasto', p_modo, p_monto)
  on conflict (codigo) do update set modo = excluded.modo, monto_ciclo = excluded.monto_ciclo,
    nombre = coalesce(nullif(trim(p_nombre), ''), fin_catalogo.nombre);
end $$;

-- Balance: conserva las salidas a socios del día si el texto pegado no trae ninguna
create or replace function public.fin_balance_guardar(p_lineas jsonb)
returns jsonb language plpgsql security definer set search_path = public as $$
declare hoy date := _cobro_hoy(); v_ciclo date := _cobro_ciclo(_cobro_hoy()); b bigint; n int; trae_socios boolean;
begin
  if not _panel_puede() then raise exception 'Solo el gerente o el administrador guardan el balance'; end if;
  if jsonb_typeof(p_lineas) <> 'array' or jsonb_array_length(p_lineas) = 0 then raise exception 'No hay líneas en el balance'; end if;
  insert into fin_catalogo (codigo, nombre, tipo)
  select distinct upper(trim(x->>'c')), trim(x->>'n'), 'ingreso' from jsonb_array_elements(p_lineas) x
  where trim(x->>'n') ilike 'interes%' and nullif(trim(x->>'c'), '') is not null
  on conflict (codigo) do nothing;

  select exists (select 1 from jsonb_array_elements(p_lineas) x join fin_catalogo k on k.codigo = upper(trim(x->>'c')) where k.tipo = 'socios') into trae_socios;

  insert into fin_balances (ciclo, fecha) values (v_ciclo, hoy)
  on conflict (ciclo, fecha) do update set guardado_por = auth.uid(), guardado_en = now()
  returning id into b;
  delete from fin_lineas where balance_id = b and (trae_socios or tipo <> 'socios');
  insert into fin_lineas (balance_id, codigo, nombre, ingreso, egreso, tipo)
  select b, upper(trim(x->>'c')), left(trim(x->>'n'), 120), coalesce((x->>'i')::numeric, 0), coalesce((x->>'e')::numeric, 0),
         coalesce((select tipo from fin_catalogo k where k.codigo = upper(trim(x->>'c'))), 'gasto')
  from jsonb_array_elements(p_lineas) x
  where nullif(trim(x->>'c'), '') is not null and (coalesce((x->>'i')::numeric, 0) <> 0 or coalesce((x->>'e')::numeric, 0) <> 0);
  get diagnostics n = row_count;
  return jsonb_build_object('balance', b, 'ciclo', v_ciclo, 'fecha', hoy, 'lineas', n, 'conserva_socios', not trae_socios);
end $$;

-- Datos de gastos y rentabilidad para el Panel (agrega presupuestos y modo de proyección)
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
      'presupuesto', jsonb_build_object(
        'gastos', coalesce((select valor from parametros where clave = 'panel_presupuesto_gastos'), 460000),
        'socios', coalesce((select valor from parametros where clave = 'panel_presupuesto_socios'), 700000)),
      'capital', (select round(coalesce(sum(balance_capital), 0), 2) from cobro_prestamos where carga_id = cp),
      'capital_fecha', (select fecha from cobro_cargas where id = cp),
      'catalogo', (select coalesce(jsonb_agg(jsonb_build_object('c', codigo, 'n', nombre, 't', tipo, 'mo', modo, 'm', monto_ciclo) order by codigo), '[]') from fin_catalogo),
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

grant execute on function public.panel_presupuestos_guardar(numeric, numeric) to authenticated;
grant execute on function public.fin_proyeccion_guardar(text, text, text, numeric) to authenticated;
grant execute on function public.fin_balance_guardar(jsonb) to authenticated;
grant execute on function public.panel_finanzas() to authenticated;
