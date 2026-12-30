-- (30-dic-2026, Somar: "que solo actualice si algo cambió")
-- La cartera en mora (la lista 'clientes' de cobro_datos) se calculaba completa por cada usuario, cada 3 minutos y
-- después de cada gestión. Ahora cada cliente tiene su fila ya calculada en private.cobro_filas, una sola para todos:
--  * se recalcula toda cuando cambia la versión de cobro (private.cobro_ver: carga de YIT, pagos, préstamos, clientes...)
--    o cambia el día;
--  * una gestión, promesa o visita solo marca a ese cliente y se recalcula solo su fila;
--  * un trabajo de pg_cron la mantiene al día cada minuto, para que nadie espere el cálculo completo.
-- cobro_datos devuelve exactamente lo mismo que antes; la app no cambia.

create table if not exists private.cobro_filas (
  clave text primary key,
  nombre text,
  cartera_id smallint,
  fila jsonb not null
);
create index if not exists cobro_filas_cartera_idx on private.cobro_filas (cartera_id);
create table if not exists private.cobro_filas_estado (
  id int primary key default 1 check (id = 1),
  ver bigint, dia date, calc_en timestamptz, seg numeric
);
insert into private.cobro_filas_estado (id) values (1) on conflict do nothing;
create table if not exists private.cobro_filas_sucias (clave text primary key, en timestamptz not null default now());
revoke all on private.cobro_filas, private.cobro_filas_estado, private.cobro_filas_sucias from public, anon, authenticated;

-- Fila de cada cliente (null = todos), igual que la parte 'clientes' de cobro_datos_calc con todos = true
create or replace function private.cobro_filas_calc(p_claves text[])
returns table (clave text, nombre text, cartera_id smallint, fila jsonb)
language plpgsql stable security definer set search_path to 'public' as $function$
#variable_conflict use_column
declare v_nmin numeric := coalesce((select valor from parametros where parametros.clave = 'cobro_niv_min'), 200);
v_pmin numeric := coalesce((select valor from parametros where parametros.clave = 'cobro_prest_min'), 100);
v_ppct numeric := coalesce((select valor from parametros where parametros.clave = 'cobro_prest_pct'), 20);
hoy date := _cobro_hoy(); v_ciclo date := _cobro_ciclo(_cobro_hoy()); v_fin date;
cp bigint; cm bigint; v_mhoy boolean; tard numeric := coalesce((select valor from parametros where parametros.clave = 'cobro_dias_tardio'), 3);
begin
v_fin := (v_ciclo + interval '1 month')::date - 1;
select c.id into cp from cobro_cargas c where exists (select 1 from cobro_prestamos q where q.carga_id = c.id) order by c.fecha desc limit 1;
select c.id into cm from cobro_cargas c where exists (select 1 from cobro_meta_cuotas q where q.carga_id = c.id and q.ciclo = v_ciclo) order by c.fecha desc limit 1;
v_mhoy := coalesce((select c.fecha from cobro_cargas c where c.id = cm) = hoy, false);
return query
with qa as materialized (select * from cobro_q_actual x where p_claves is null or x.clave = any(p_claves)),
pa as materialized (select * from cobro_p_actual x where p_claves is null or x.clave = any(p_claves)),
vm as materialized (
select p.cartera_id, p.clave, k.fecha fecha_cuota, k.interes, k.pagada_en, p.nivelado,
round(greatest(k.capital - k.pagado_capital, 0) + greatest(k.interes - k.pagado_interes, 0) + greatest(k.mora_cargo - k.pagado_mora, 0), 2) bt
from (select v.*, v.tipo !~ '^PREST' nivelado from cobro_vc_p v) p join prestamos_cuotas k on k.prestamo_id = p.prestamo_id
where k.fecha = hoy and (p_claves is null or p.clave = any(p_claves))
),
cli as materialized (
select z.clave, min(z.nombre) nombre, mode() within group (order by z.cartera_id) cartera_id from (
select q.clave, q.nombre, q.cartera_id from qa q
union all
select p.clave, p.nombre, p.cartera_id from pa p
where (coalesce(p.balance_capital, 0) > 0.5 or coalesce(p.balance_total, 0) > 0.5)
and not exists (select 1 from qa q where q.clave = p.clave)
) z group by z.clave
), vis as materialized (select * from cli
), hq0 as (
select m.clave, round(sum(m.interes), 2) i, round(sum(m.balance_total), 2) bt, not bool_or(_cobro_cuenta_v(m.nivelado, m.balance_total, m.interes, v_nmin, v_pmin, v_ppct)) pag, false est
from cobro_meta_cuotas m where v_mhoy and m.carga_id = cm and m.fecha_cuota = hoy and m.clave in (select vis.clave from vis) group by m.clave
union all
select p.clave, null, null, false, true
from cobro_prestamos p where not v_mhoy and p.carga_id = cp and p.clave in (select vis.clave from vis) and _cobro_vence(p.tipo, p.dia_pago, hoy)
group by p.clave
union all
select vm.clave, round(sum(vm.interes), 2), round(sum(vm.bt), 2), not bool_or(_cobro_cuenta_v(vm.nivelado, vm.bt, vm.interes, v_nmin, v_pmin, v_ppct)), false
from vm where vm.fecha_cuota = hoy and vm.clave in (select vis.clave from vis) group by vm.clave
), hq as materialized (
select hq0.clave, sum(hq0.i) i, sum(hq0.bt) bt, bool_and(hq0.pag) pag, bool_and(hq0.est) est from hq0 group by hq0.clave
), tel as materialized (
select distinct on (s.k) s.k, s.telefono from (
select h.cliente_cod k, left(h.tel, 4) || '-' || right(h.tel, 4) telefono, coalesce(h.fecha, date '1900-01-01') f, case when h.nota ~* 'principal$' then 0 else 1 end o
from hist_telefonos h where h.fuente = 'actual' and h.rol = 'cliente'
union all
select _rf_key(so.nombre_cliente) k, so.telefono, (so.creado_en at time zone 'America/Tegucigalpa')::date, 2 from solicitudes so where nullif(trim(so.telefono), '') is not null) s
where s.k in (select vis.clave from vis) order by s.k, s.f desc, s.o
), tl as materialized (
select h.cliente_cod k, jsonb_agg(jsonb_build_array(h.tel, h.fecha, h.nota) order by h.fecha desc nulls last, (h.nota ~* 'principal$') desc, h.tel) l
from hist_telefonos h where h.fuente = 'actual' and h.rol = 'cliente' and h.cliente_cod in (select vis.clave from vis) group by h.cliente_cod
), gs as materialized (
select g.clave, count(*) n, bool_or((g.creado_en at time zone 'America/Tegucigalpa')::date = hoy) hoy
from cobro_gestiones g where g.clave in (select vis.clave from vis) group by g.clave
), gu as materialized (
select distinct on (g.clave) g.clave, g.creado_en, g.resultado, g.canal, g.comentario, g.autor_id
from cobro_gestiones g where g.clave in (select vis.clave from vis) order by g.clave, g.creado_en desc
), prp as materialized (
select distinct on (p.clave) p.* from cobro_promesas p where p.estado = 'pendiente' and p.clave in (select vis.clave from vis) order by p.clave, p.creado_en desc
), qq as materialized (
select qa.clave, jsonb_agg(jsonb_build_array(qa.fecha_cuota, qa.modalidad, qa.capital, qa.interes, qa.balance_total, qa.int_pend, qa.cap_pend, qa.cuenta, qa.mora, qa.prestamo_id) order by qa.fecha_cuota, qa.modalidad, qa.balance_total) q
from qa where qa.clave in (select vis.clave from vis) group by qa.clave
), pp as materialized (
select pa.clave, jsonb_agg(jsonb_build_array(pa.tipo, pa.fecha, pa.capital, pa.balance_capital, pa.balance_total, pa.dia_pago, pa.balance_mora, pa.prestamo_id, pa.cliente_id) order by pa.fecha) p
from pa where pa.clave in (select vis.clave from vis) group by pa.clave
), pgx as materialized (
select z.clave, sum(z.n) n, sum(z.tardios) tardios, max(z.mx) mx from (
select g.clave, count(*) n, count(*) filter (where g.dias > tard) tardios, max(g.dias) mx
from cobro_pagos g where g.clave in (select vis.clave from vis) group by g.clave
union all
select g.clave, count(distinct (g.prestamo_id, g.cuota_numero)), count(distinct (g.prestamo_id, g.cuota_numero)) filter (where g.dias > tard), max(g.dias)
from cobro_vc_pagos g where g.clave in (select vis.clave from vis) group by g.clave
) z group by z.clave
), f as materialized (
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
select f.clave, f.nombre, f.cartera_id::smallint, jsonb_build_object(
'k', f.clave, 'nombre', f.nombre, 'cartera_id', f.cartera_id, 'q', f.q, 'p', f.p,
'pg', jsonb_build_object('n', coalesce(f.pgn, 0), 'tardios', coalesce(f.pgt, 0), 'max', f.pgm),
'hq', case when f.hpag is not null then jsonb_build_object('i', f.hi, 'bt', f.hbt, 'pag', f.hpag, 'est', f.hest) end,
'tel', f.telefono, 'tl', f.tels,
'g', case when f.gn is not null then jsonb_build_object('n', f.gn, 'hoy', f.ghoy, 'en', f.gen, 'r', f.gr, 'canal', f.gc, 'com', f.gcom, 'autor', f.gautor) end,
'pr', case when f.prid is not null then jsonb_build_object('id', f.prid, 'fecha', f.prf, 'hora', f.prh, 'monto', f.prm, 'pagado', f.prp, 'en', f.pren) end,
'vp', (select jsonb_build_object('id', v.id, 'fecha', v.fecha, 'hora', v.hora, 'motivo', v.motivo, 'nota', v.nota, 'g', v.gestor_id) from cobro_visitas v where v.clave = f.clave and v.estado = 'pendiente' order by v.fecha limit 1)
) from f;
end $function$;

-- Pone al día la tabla: completa si cambió la versión o el día; si no, solo los clientes marcados
create or replace function private.cobro_filas_al_dia()
returns void language plpgsql security definer set search_path to 'public' as $function$
declare e record; v bigint; t0 timestamptz := clock_timestamp(); ks text[];
begin
  select * into e from private.cobro_filas_estado where id = 1;
  select last_value into v from private.cobro_ver;
  if e.ver is distinct from v or e.dia is distinct from _cobro_hoy() then
    -- si otra sesión ya está calculando, se sigue con lo que hay (salvo que no haya nada todavía)
    if not pg_try_advisory_xact_lock(hashtext('cobro_filas')) then
      if exists (select 1 from private.cobro_filas) then return; end if;
      perform pg_advisory_xact_lock(hashtext('cobro_filas'));
      select * into e from private.cobro_filas_estado where id = 1;
      if e.ver is not distinct from v and e.dia is not distinct from _cobro_hoy() then return; end if;
    end if;
    delete from private.cobro_filas_sucias;
    delete from private.cobro_filas;
    insert into private.cobro_filas (clave, nombre, cartera_id, fila) select * from private.cobro_filas_calc(null);
    update private.cobro_filas_estado set ver = v, dia = _cobro_hoy(), calc_en = now(), seg = round(extract(epoch from clock_timestamp() - t0)::numeric, 2) where id = 1;
    return;
  end if;
  if exists (select 1 from private.cobro_filas_sucias) then
    if not pg_try_advisory_xact_lock(hashtext('cobro_filas')) then return; end if;
    with d as (delete from private.cobro_filas_sucias returning clave) select array_agg(clave) into ks from d;
    if ks is null then return; end if;
    delete from private.cobro_filas where clave = any(ks);
    insert into private.cobro_filas (clave, nombre, cartera_id, fila) select * from private.cobro_filas_calc(ks)
      on conflict (clave) do update set nombre = excluded.nombre, cartera_id = excluded.cartera_id, fila = excluded.fila;
  end if;
end $function$;

-- Gestión, promesa o visita: solo marca al cliente (no hace más lenta la gestión)
create or replace function private.cobro_filas_marcar()
returns trigger language plpgsql security definer set search_path to 'public' as $function$
begin
  if tg_op <> 'DELETE' and new.clave is not null then insert into private.cobro_filas_sucias (clave) values (new.clave) on conflict do nothing; end if;
  if tg_op <> 'INSERT' and old.clave is not null then insert into private.cobro_filas_sucias (clave) values (old.clave) on conflict do nothing; end if;
  return null;
end $function$;
drop trigger if exists zz_cobro_filas on public.cobro_gestiones;
create trigger zz_cobro_filas after insert or update or delete on public.cobro_gestiones for each row execute function private.cobro_filas_marcar();
drop trigger if exists zz_cobro_filas on public.cobro_promesas;
create trigger zz_cobro_filas after insert or update or delete on public.cobro_promesas for each row execute function private.cobro_filas_marcar();
drop trigger if exists zz_cobro_filas on public.cobro_visitas;
create trigger zz_cobro_filas after insert or update or delete on public.cobro_visitas for each row execute function private.cobro_filas_marcar();

-- La caché por usuario pone al día la tabla antes de calcular cobro_datos (aquí sí se puede escribir)
create or replace function private.cobro_cache(p_fn text)
 returns jsonb language plpgsql security definer set search_path to 'public' as $function$
declare k text := coalesce(auth.uid()::text, '-'); v bigint; r jsonb;
begin
  if p_fn not in ('cobro_datos', 'cobro_extra', 'cobro_meta_diaria') then raise exception 'Función no válida'; end if;
  r := private.cobro_cache_leer(p_fn, k); if r is not null then return r; end if;
  perform pg_advisory_xact_lock(hashtext('cobro_cache|' || p_fn || '|' || k));
  r := private.cobro_cache_leer(p_fn, k); if r is not null then return r; end if;
  if p_fn = 'cobro_datos' then perform private.cobro_filas_al_dia(); end if;
  select last_value into v from private.cobro_ver;
  execute format('select private.%I()', p_fn || '_calc') into r;
  perform private.cache_guardar(p_fn, k, v, r);
  return r;
end $function$;

-- Con la cartera ya calculada, el guardado por usuario vuelve a 3 minutos (lo que queda es liviano)
create or replace function private.cobro_cache_leer(p_fn text, p_k text)
 returns jsonb language sql stable security definer set search_path to 'public' as $function$
  select c.res from private.rpc_cache c
   where c.fn = p_fn and c.args = p_k and c.creado > now() - interval '3 minutes'
     and c.ver = (select last_value from private.cobro_ver)
     and (c.creado at time zone 'America/Tegucigalpa')::date = (now() at time zone 'America/Tegucigalpa')::date
$function$;

-- cobro_datos: la lista 'clientes' sale de private.cobro_filas (filtrada por las carteras del usuario); el resto igual
create or replace function private.cobro_datos_calc()
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare v_nmin numeric := coalesce((select valor from parametros where clave = 'cobro_niv_min'), 200);
v_pmin numeric := coalesce((select valor from parametros where clave = 'cobro_prest_min'), 100);
v_ppct numeric := coalesce((select valor from parametros where clave = 'cobro_prest_pct'), 20);
todos boolean := _cobro_todo(); mis smallint[] := '{}'; pres boolean := false; vk text[] := '{}';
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
with vm as materialized (
select p.cartera_id, p.clave, k.fecha fecha_cuota, k.interes, least(k.pagado_interes, k.interes) cob, greatest(k.interes - k.pagado_interes, 0) pend,
k.pagada_en, p.nivelado,
round(greatest(k.capital - k.pagado_capital, 0) + greatest(k.interes - k.pagado_interes, 0) + greatest(k.mora_cargo - k.pagado_mora, 0), 2) bt
from (select v.*, v.tipo !~ '^PREST' nivelado from cobro_vc_p v) p join prestamos_cuotas k on k.prestamo_id = p.prestamo_id
where k.fecha between least(v_ciclo, hoy - 35) and greatest(v_fin, hoy)
), vis as materialized (
select f.clave, f.nombre, f.cartera_id, f.fila from private.cobro_filas f where todos or f.cartera_id = any(mis) or f.clave = any(vk)
), meta_c as materialized (
select cartera_id, sum(meta) meta, sum(cob) cob from (
select m.cartera_id, sum(m.interes) meta, sum(greatest(0, m.interes - m.int_pend)) cob
from cobro_meta_cuotas m where m.carga_id = cm group by m.cartera_id
union all
select cartera_id, sum(interes), sum(cob) from vm where fecha_cuota between v_ciclo and hoy group by cartera_id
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
group by 1, 2 having bool_or(_cobro_cuenta_v(m.nivelado, m.balance_total, m.interes, v_nmin, v_pmin, v_ppct))
union all
select fecha_cuota, clave, min(cartera_id) from vm
where fecha_cuota >= hoy - 35 and fecha_cuota < hoy and (pagada_en is null or pagada_en >= fecha_cuota) group by 1, 2
union all
select p.fecha, p.clave, p.cartera_id from cobro_promesas p
where p.fecha >= hoy - 35 and p.fecha < hoy and p.estado <> 'cancelada' and (p.creado_en at time zone 'America/Tegucigalpa')::date < p.fecha
and not (p.estado = 'cumplida' and (p.cerrada_en at time zone 'America/Tegucigalpa')::date <= p.fecha)
), obj1 as materialized (select f, clave, min(cart) cart from obj group by 1, 2)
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
from vm where fecha_cuota between v_ciclo and hoy and (todos or cartera_id = any(mis)) group by cartera_id) z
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
'clientes', (select coalesce(jsonb_agg(v.fila order by v.nombre), '[]') from vis v)
));
end $function$;

-- Mantener la tabla al día cada minuto (no hace nada si no cambió nada)
select cron.unschedule(jobid) from cron.job where jobname = 'cobro_filas';
select cron.schedule('cobro_filas', '* * * * *', 'select private.cobro_filas_al_dia()');

-- Primer cálculo
select private.cobro_filas_al_dia();
