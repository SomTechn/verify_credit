-- Cobro (4-dic-2026, pedido de Somar):
-- 1) El gestor ve toda su cartera, no solo los clientes con saldo pendiente: se suman los clientes de la lista de préstamos
--    (los que pagan antes de la fecha o están al día).
-- 2) Cuota de hoy por cliente: del reporte de cuotas del ciclo si es de hoy (sabe si ya pagó antes); si no, estimada con el
--    día de pago de la lista de préstamos.
-- 3) Meta de gestiones del día = clientes con cuota hoy (sin pagar) + promesas para hoy. Historial por gestor y día (racha).
-- 4) Resultados de gestión editables por el administrador (cobro_resultados). Se quita SMS como canal nuevo.
-- 5) Resultado de sistema "Pidió refinanciamiento" (se registra al mandar la solicitud desde la gestión).
-- 6) Historial de gestiones paginado (gestor: las suyas y las de sus carteras; supervisión: todas).
-- 7) Pagos reportados por cartera (hoy y en el ciclo) para Supervisión de cobro.

-- ---------- Resultados de gestión ----------
create table if not exists public.cobro_resultados (
  codigo text primary key,
  nombre text not null,
  color text not null default 'c-gray',
  contacto boolean not null default false,   -- cuenta como contacto efectivo
  sistema boolean not null default false,    -- con comportamiento propio: no se puede borrar ni cambiar el código
  activo boolean not null default true,
  orden int not null default 100,
  creado_en timestamptz not null default now()
);
alter table public.cobro_resultados enable row level security;

insert into public.cobro_resultados (codigo, nombre, color, contacto, sistema, orden) values
  ('contactado', 'Contactado', 'c-blue', true, false, 10),
  ('no_contesta', 'No contesta', 'c-gray', false, false, 20),
  ('promesa', 'Promesa de pago', 'c-amber', true, true, 30),
  ('ya_pago', 'Ya pagó', 'c-green', true, true, 40),
  ('buzon', 'Buzón', 'c-gray', false, false, 50),
  ('tercero', 'Tercero recibió mensaje', 'c-violet', false, false, 60),
  ('se_niega', 'Se niega a pagar', 'c-red', true, false, 70),
  ('num_equivocado', 'Número equivocado', 'c-red', false, false, 80),
  ('solicitud_refi', 'Pidió refinanciamiento', 'c-violet', true, true, 90)
on conflict (codigo) do nothing;

alter table public.cobro_gestiones drop constraint if exists cobro_gestiones_resultado_check;
create index if not exists cobro_gestiones_fecha_idx on public.cobro_gestiones (creado_en desc);
create index if not exists cobro_gestiones_cartera_idx on public.cobro_gestiones (cartera_id, creado_en desc);

create or replace function public.cobro_resultado_guardar(p_codigo text, p_nombre text, p_color text default 'c-gray',
  p_contacto boolean default false, p_activo boolean default true, p_orden int default null)
returns text language plpgsql security definer set search_path = public as $$
declare v_cod text := nullif(trim(coalesce(p_codigo, '')), ''); v_nom text := nullif(trim(coalesce(p_nombre, '')), '');
begin
  if not tiene_rol('admin') then raise exception 'Solo el administrador puede cambiar los resultados de gestión'; end if;
  if v_nom is null or length(v_nom) < 2 then raise exception 'Escriba el nombre del resultado'; end if;
  if p_color not in ('c-blue','c-gray','c-amber','c-green','c-violet','c-red','c-teal') then p_color := 'c-gray'; end if;
  if exists (select 1 from cobro_resultados where lower(nombre) = lower(v_nom) and codigo is distinct from v_cod) then
    raise exception 'Ya existe un resultado con ese nombre'; end if;
  if v_cod is null then
    v_cod := trim(both '_' from regexp_replace(lower(translate(v_nom, 'ÁÉÍÓÚÜÑáéíóúüñ', 'AEIOUUNaeiouun')), '[^a-z0-9]+', '_', 'g'));
    if v_cod = '' then v_cod := 'res'; end if;
    while exists (select 1 from cobro_resultados where codigo = v_cod) loop v_cod := v_cod || '_2'; end loop;
    insert into cobro_resultados (codigo, nombre, color, contacto, activo, orden)
    values (v_cod, v_nom, p_color, coalesce(p_contacto, false), coalesce(p_activo, true),
            coalesce(p_orden, (select coalesce(max(orden), 0) + 10 from cobro_resultados)));
  else
    update cobro_resultados set nombre = v_nom, color = p_color, contacto = coalesce(p_contacto, false),
      activo = case when sistema then true else coalesce(p_activo, true) end, orden = coalesce(p_orden, orden)
    where codigo = v_cod;
    if not found then raise exception 'Resultado no encontrado'; end if;
  end if;
  return v_cod;
end $$;

-- Borra el resultado; si ya se usó en gestiones, solo se oculta (el historial lo sigue mostrando)
create or replace function public.cobro_resultado_borrar(p_codigo text)
returns text language plpgsql security definer set search_path = public as $$
declare r cobro_resultados;
begin
  if not tiene_rol('admin') then raise exception 'Solo el administrador puede cambiar los resultados de gestión'; end if;
  select * into r from cobro_resultados where codigo = p_codigo;
  if not found then raise exception 'Resultado no encontrado'; end if;
  if r.sistema then raise exception '"%" lo usa el sistema (promesas, pagos o refinanciamientos): se puede renombrar pero no borrar', r.nombre; end if;
  if exists (select 1 from cobro_gestiones where resultado = p_codigo) then
    update cobro_resultados set activo = false where codigo = p_codigo;
    return 'oculto';
  end if;
  delete from cobro_resultados where codigo = p_codigo;
  return 'borrado';
end $$;

create or replace function public.cobro_resultados_orden(p_codigos text[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if not tiene_rol('admin') then raise exception 'Solo el administrador puede cambiar los resultados de gestión'; end if;
  update cobro_resultados r set orden = x.i * 10 from unnest(p_codigos) with ordinality x(c, i) where r.codigo = x.c;
end $$;

-- ---------- Cuota que vence en una fecha según el día de pago de la lista de préstamos ----------
-- Semanal: "Día viernes". Quincenal: "Día 15" = 15 y 30 (fin de mes si el mes es corto). Mensual: "Día 26".
create or replace function public._cobro_vence(p_tipo text, p_dia text, d date)
returns boolean language plpgsql immutable as $$
declare t text := upper(coalesce(p_tipo, ''));
  s text := lower(translate(coalesce(p_dia, ''), 'ÁÉÍÓÚáéíóú', 'AEIOUaeiou'));
  n int := nullif(regexp_replace(coalesce(p_dia, ''), '\D', '', 'g'), '')::int;
  ult int := extract(day from (date_trunc('month', d) + interval '1 month - 1 day'))::int;
  dd int := extract(day from d)::int;
  dias text[] := array['doming','lunes','martes','mierco','jueves','vierne','sabado'];
begin
  if t like '%SEMAN%' then return s like '%' || dias[extract(dow from d)::int + 1] || '%'; end if;
  if n is null or n < 1 or n > 31 then return false; end if;
  if t like '%QUINC%' then
    if n > 15 then n := n - 15; end if;
    return dd = least(n, ult) or dd = least(n + 15, ult);
  end if;
  if t like '%MENS%' then return dd = least(n, ult); end if;
  return false;
end $$;

-- ---------- Gestión: resultados del catálogo y sin SMS ----------
create or replace function public.cobro_gestion_guardar(p_clave text, p_canal text, p_resultado text, p_comentario text default null,
  p_promesa jsonb default null, p_pago jsonb default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_nombre text; v_cart smallint; v_dias int; v_saldo numeric; v_int numeric; g bigint; pr bigint := null; cq bigint;
  hoy date := _cobro_hoy(); v_fecha date; v_monto numeric; v_hora time;
  t_mora numeric := 0; t_int numeric := 0; t_cap numeric := 0; a_mora numeric; a_int numeric; a_cap numeric; resto numeric;
begin
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  if p_canal not in ('llamada', 'whatsapp', 'visita') then raise exception 'Elija el canal: llamada, WhatsApp o visita'; end if;
  if not exists (select 1 from cobro_resultados where codigo = p_resultado and activo) then raise exception 'Elija un resultado válido'; end if;
  select id into cq from cobro_cargas c where exists (select 1 from cobro_cuotas q where q.carga_id = c.id) order by fecha desc limit 1;
  select min(nombre), mode() within group (order by cartera_id), hoy - min(fecha_cuota) filter (where cuenta),
         sum(balance_total) filter (where cuenta), sum(int_pend) filter (where cuenta),
         coalesce(sum(mora), 0), coalesce(sum(greatest(0, int_pend - mora)), 0), coalesce(sum(cap_pend), 0)
    into v_nombre, v_cart, v_dias, v_saldo, v_int, t_mora, t_int, t_cap
    from cobro_cuotas where carga_id = cq and clave = p_clave;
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
    a_mora := least(v_monto, t_mora); resto := v_monto - a_mora;
    a_int := least(resto, t_int); resto := resto - a_int;
    a_cap := resto;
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
  return jsonb_build_object('id', g, 'promesa_id', pr, 'mora', round(a_mora, 2), 'interes', round(a_int, 2), 'capital', round(a_cap, 2));
end $$;

-- ---------- Datos de cobro: toda la cartera, cuota de hoy, resultados y meta del día por gestor ----------
create or replace function public.cobro_datos()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare todos boolean := tiene_rol('asesor', 'analista'); mis smallint[] := '{}';
  hoy date := _cobro_hoy(); v_ciclo date := _cobro_ciclo(_cobro_hoy());
  cq bigint; cp bigint; cm bigint; v_mhoy boolean; tard numeric := coalesce((select valor from parametros where clave = 'cobro_dias_tardio'), 3);
begin
  if not todos then
    if not _soy_gestor() then raise exception 'Sin permiso'; end if;
    mis := _mis_carteras();
  end if;
  select id into cq from cobro_cargas c where exists (select 1 from cobro_cuotas q where q.carga_id = c.id) order by fecha desc limit 1;
  select id into cp from cobro_cargas c where exists (select 1 from cobro_prestamos q where q.carga_id = c.id) order by fecha desc limit 1;
  select id into cm from cobro_cargas c where exists (select 1 from cobro_meta_cuotas q where q.carga_id = c.id and q.ciclo = v_ciclo) order by fecha desc limit 1;
  v_mhoy := coalesce((select fecha from cobro_cargas where id = cm) = hoy, false);

  return (
    with cli as materialized (
      -- Clientes con cuotas pendientes + clientes de la lista de préstamos con saldo (al día o que pagaron antes)
      select clave, min(nombre) nombre, mode() within group (order by cartera_id) cartera_id from (
        select clave, nombre, cartera_id from cobro_cuotas where carga_id = cq
        union all
        select p.clave, p.nombre, p.cartera_id from cobro_prestamos p
         where p.carga_id = cp and (coalesce(p.balance_capital, 0) > 0.5 or coalesce(p.balance_total, 0) > 0.5)
           and not exists (select 1 from cobro_cuotas q where q.carga_id = cq and q.clave = p.clave)
      ) z group by clave
    ), vis as materialized (
      select * from cli where todos or cartera_id = any(mis)
    ), hq as materialized (
      -- Cuota de hoy: del reporte del ciclo si es de hoy (sabe si ya pagó); si no, estimada con el día de pago
      select clave, round(sum(interes), 2) i, round(sum(balance_total), 2) bt, not bool_or(_cobro_cuenta(nivelado, balance_total, interes)) pag, false est
        from cobro_meta_cuotas where v_mhoy and carga_id = cm and fecha_cuota = hoy and clave in (select clave from vis) group by clave
      union all
      select clave, null, null, false, true
        from cobro_prestamos where not v_mhoy and carga_id = cp and clave in (select clave from vis) and _cobro_vence(tipo, dia_pago, hoy)
        group by clave
    ), tel as materialized (
      select distinct on (k) k, telefono from (
        select _rf_key(nombre_cliente) k, telefono, creado_en from solicitudes where nullif(trim(telefono), '') is not null) s
      where k in (select clave from vis) order by k, creado_en desc
    ), gs as materialized (
      select clave, count(*) n, bool_or((creado_en at time zone 'America/Tegucigalpa')::date = hoy) hoy
      from cobro_gestiones where clave in (select clave from vis) group by clave
    ), gu as materialized (
      select distinct on (clave) clave, creado_en, resultado, canal, comentario, autor_id
      from cobro_gestiones where clave in (select clave from vis) order by clave, creado_en desc
    ), prp as materialized (
      select distinct on (clave) * from cobro_promesas where estado = 'pendiente' and clave in (select clave from vis) order by clave, creado_en desc
    ), meta_c as materialized (
      select m.cartera_id, sum(m.interes) meta, sum(greatest(0, m.interes - m.int_pend)) cob
      from cobro_meta_cuotas m where m.carga_id = cm group by m.cartera_id
    ), viejo_c as materialized (
      select cartera_id, sum(interes) cob from cobro_pagos where fecha_pago >= v_ciclo and fecha_cuota < v_ciclo group by cartera_id
    ), dias_m as (
      -- Días anteriores con reporte del ciclo subido ese mismo día (para la meta de gestiones de cada día)
      select c.id, c.fecha from cobro_cargas c
       where c.fecha >= hoy - 35 and c.fecha < hoy and exists (select 1 from cobro_meta_cuotas m where m.carga_id = c.id)
    ), obj as (
      select d.fecha f, m.clave, min(m.cartera_id) cart from dias_m d join cobro_meta_cuotas m on m.carga_id = d.id and m.fecha_cuota = d.fecha
       group by 1, 2 having bool_or(_cobro_cuenta(m.nivelado, m.balance_total, m.interes))
      union all
      select p.fecha, p.clave, p.cartera_id from cobro_promesas p
       where p.fecha >= hoy - 35 and p.fecha < hoy and p.estado <> 'cancelada' and (p.creado_en at time zone 'America/Tegucigalpa')::date < p.fecha
         and not (p.estado = 'cumplida' and (p.cerrada_en at time zone 'America/Tegucigalpa')::date <= p.fecha)
    ), obj1 as materialized (select f, clave, min(cart) cart from obj group by 1, 2)
    -- Todo por cliente con uniones (no subconsultas por cliente: con toda la cartera eran muy lentas)
    , qq as materialized (
      select clave, jsonb_agg(jsonb_build_array(fecha_cuota, modalidad, capital, interes, balance_total, int_pend, cap_pend, cuenta, mora) order by fecha_cuota) q
      from cobro_cuotas where carga_id = cq and clave in (select clave from vis) group by clave
    ), pp as materialized (
      select clave, jsonb_agg(jsonb_build_array(tipo, fecha, capital, balance_capital, balance_total, dia_pago, balance_mora) order by fecha) p
      from cobro_prestamos where carga_id = cp and clave in (select clave from vis) group by clave
    ), pgx as materialized (
      select clave, count(*) n, count(*) filter (where dias > tard) tardios, max(dias) mx
      from cobro_pagos where clave in (select clave from vis) group by clave
    ), fila as materialized (
      select v.clave, v.nombre, v.cartera_id, qq.q, pp.p, pgx.n pgn, pgx.tardios pgt, pgx.mx pgm,
             h.i hi, h.bt hbt, h.pag hpag, h.est hest, t.telefono,
             gs.n gn, gs.hoy ghoy, gu.creado_en gen, gu.resultado gr, gu.canal gc, left(gu.comentario, 120) gcom, pa.nombre gautor,
             pr.id prid, pr.fecha prf, pr.hora prh, pr.monto prm, pr.pagado prp, pr.creado_en pren
      from vis v
      left join qq on qq.clave = v.clave left join pp on pp.clave = v.clave left join pgx on pgx.clave = v.clave
      left join hq h on h.clave = v.clave left join tel t on t.k = v.clave
      left join gs on gs.clave = v.clave left join gu on gu.clave = v.clave left join perfiles pa on pa.id = gu.autor_id
      left join prp pr on pr.clave = v.clave
    )
    select jsonb_build_object(
      'todos', todos, 'carga', _cobro_puede_cargar(), 'hoy', hoy, 'yo', auth.uid(), 'admin', tiene_rol('admin'),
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
      'ciclo', jsonb_build_object('ini', v_ciclo, 'fin', (v_ciclo + interval '1 month')::date - 1,
        'fecha_meta', (select fecha from cobro_cargas where id = cm),
        'carteras', (select coalesce(jsonb_agg(jsonb_build_object('cartera_id', t.cartera_id, 'meta', round(t.meta, 2), 'cobrado_ciclo', round(t.cob, 2),
                        'pendiente', round(t.pend, 2), 'cuotas', t.n, 'pagadas', t.pag,
                        'cobrado_viejo', round(coalesce((select cob from viejo_c v where v.cartera_id is not distinct from t.cartera_id), 0), 2))), '[]')
                     from (select cartera_id, sum(interes) meta, sum(greatest(0, interes - int_pend)) cob, sum(int_pend) pend, count(*) n,
                                  count(*) filter (where balance_total <= 0.004) pag
                           from cobro_meta_cuotas where carga_id = cm and (todos or cartera_id = any(mis)) group by cartera_id) t)),
      'ranking', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'nombre', g.nombre, 'meta', r.meta, 'cob', r.cob) order by r.cob / nullif(r.meta, 0) desc nulls last), '[]')
                  from perfiles g, lateral (select sum(m.meta) meta, sum(m.cob) + coalesce(sum(v.cob), 0) cob
                                            from meta_c m left join viejo_c v on v.cartera_id = m.cartera_id where m.cartera_id = any(g.carteras)) r
                  where g.activo and g.rol = 'gestor' and r.meta > 0),
      'pagos_dia', (select coalesce(jsonb_agg(jsonb_build_object('fecha', fecha_pago, 'cartera_id', cartera_id, 'monto', m, 'interes', i, 'n', n) order by fecha_pago), '[]')
                    from (select fecha_pago, cartera_id, round(sum(monto), 2) m, round(sum(interes), 2) i, count(*) n from cobro_pagos
                          where fecha_pago >= v_ciclo and (todos or cartera_id = any(mis)) group by fecha_pago, cartera_id) z),
      'pagos_hoy', (select coalesce(jsonb_agg(jsonb_build_object('k', p.clave, 'nombre', p.nombre, 'monto', p.monto, 'interes', p.interes, 'completo', p.completo,
                        'cartera_id', p.cartera_id, 'pr', exists (select 1 from cobro_promesas x where x.clave = p.clave and x.estado = 'cumplida' and x.auto
                                                                  and (x.cerrada_en at time zone 'America/Tegucigalpa')::date >= p.fecha_pago)) order by p.monto desc), '[]')
                    from (select clave, min(nombre) nombre, sum(monto) monto, sum(interes) interes, bool_and(completo) completo, min(cartera_id) cartera_id, max(fecha_pago) fecha_pago
                          from cobro_pagos where carga_id = cq and (todos or cartera_id = any(mis)) group by clave) p),
      'actividad', (select coalesce(jsonb_agg(jsonb_build_object('a', autor_id, 'f', f, 'n', n, 'cli', cli, 'con', con, 'pro', pro, 'ult', ult)), '[]')
                    from (select autor_id, (creado_en at time zone 'America/Tegucigalpa')::date f, count(*) n, count(distinct clave) cli,
                                 count(*) filter (where resultado in (select codigo from cobro_resultados where contacto)) con,
                                 count(*) filter (where resultado = 'promesa') pro, max(creado_en) ult
                          from cobro_gestiones
                          where creado_en >= now() - interval '35 days' and (todos or autor_id = auth.uid() or cartera_id = any(mis))
                          group by 1, 2) a),
      -- Meta de gestiones de días anteriores por gestor: clientes con cuota ese día (sin pagar) o promesa para ese día, y cuántos se gestionaron
      'metas_dia', (select coalesce(jsonb_agg(jsonb_build_object('a', a, 'f', f, 'meta', meta, 'hechas', hechas)), '[]')
                    from (select g.id a, o.f, count(*) meta,
                                 count(*) filter (where exists (select 1 from cobro_gestiones x where x.clave = o.clave
                                                                  and (x.creado_en at time zone 'America/Tegucigalpa')::date = o.f)) hechas
                          from obj1 o join perfiles g on g.activo and g.rol = 'gestor' and o.cart = any(g.carteras)
                          where todos or g.id = auth.uid()
                          group by 1, 2) z),
      -- Promesas para hoy hechas antes de hoy (cuentan para la meta del día aunque ya se hayan cerrado)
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
          'tel', f.telefono,
          'g', case when f.gn is not null then jsonb_build_object('n', f.gn, 'hoy', f.ghoy, 'en', f.gen, 'r', f.gr, 'canal', f.gc, 'com', f.gcom, 'autor', f.gautor) end,
          'pr', case when f.prid is not null then jsonb_build_object('id', f.prid, 'fecha', f.prf, 'hora', f.prh, 'monto', f.prm, 'pagado', f.prp, 'en', f.pren) end
        ) order by f.nombre), '[]') from fila f)
    ));
end $$;

-- ---------- Ficha del cliente: además, identidad (para la solicitud de refinanciamiento) y estado en Refinanciar ----------
create or replace function public.cobro_cliente(p_clave text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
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
    'pagos', (select coalesce(jsonb_agg(jsonb_build_object('f', fecha_pago, 'q', fecha_cuota, 'm', monto, 'i', interes, 'd', dias, 'c', completo) order by fecha_pago desc, fecha_cuota), '[]')
              from cobro_pagos where clave = p_clave),
    'nivelado', (select coalesce(jsonb_agg(jsonb_build_object('en', g.creado_en, 'r', g.resultado, 'nota', g.nota, 'autor', (select nombre from perfiles where id = g.autor_id)) order by g.creado_en desc), '[]')
                 from niv_gestiones g join niv_prestamos n on n.id = g.prestamo_id where n.clave = p_clave),
    'dni', (select s.dni from solicitudes s where _rf_key(s.nombre_cliente) = p_clave and nullif(trim(s.dni), '') is not null order by s.creado_en desc limit 1),
    'sols', (select coalesce(jsonb_agg(jsonb_build_object('codigo', s.codigo, 'tipo', s.tipo, 'estado', s.estado, 'en', s.creado_en) order by s.creado_en desc), '[]')
             from (select * from solicitudes s where _rf_key(s.nombre_cliente) = p_clave order by s.creado_en desc limit 5) s),
    'refi', (select jsonb_build_object('limite', r.limite, 'aplica', r.aplica, 'bloqueado', r.bloqueado, 'motivo', r.motivo_bloqueo, 'com', r.comentario)
             from refi_clientes r where r.clave = p_clave)
  );
end $$;

-- ---------- Historial de gestiones (25 por página) ----------
create or replace function public.cobro_historial(p_desde date default null, p_hasta date default null, p_gestor uuid default null,
  p_resultado text default null, p_canal text default null, p_cartera smallint default null, p_q text default null, p_pag int default 1)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare todos boolean := tiene_rol('asesor', 'analista'); mis smallint[] := '{}'; yo uuid := auth.uid();
  v_desde date := coalesce(p_desde, _cobro_hoy() - 6); v_hasta date := coalesce(p_hasta, _cobro_hoy());
  v_q text := nullif(trim(lower(coalesce(p_q, ''))), ''); v_pag int := greatest(1, coalesce(p_pag, 1));
begin
  if not todos then
    if not _soy_gestor() then raise exception 'Sin permiso'; end if;
    mis := _mis_carteras();
  end if;
  return (
    with base as (
      select g.* from cobro_gestiones g
      where (g.creado_en at time zone 'America/Tegucigalpa')::date between v_desde and v_hasta
        and (todos or g.autor_id = yo or g.cartera_id = any(mis))
        and (p_gestor is null or g.autor_id = p_gestor)
        and (p_resultado is null or g.resultado = p_resultado)
        and (p_canal is null or g.canal = p_canal)
        and (p_cartera is null or g.cartera_id = p_cartera)
        and (v_q is null or lower(g.nombre) like '%' || v_q || '%' or g.clave like '%' || replace(v_q, ' ', '-') || '%')
    )
    select jsonb_build_object(
      'desde', v_desde, 'hasta', v_hasta, 'pag', v_pag,
      'total', (select count(*) from base),
      'clientes', (select count(distinct clave) from base),
      'pagos', (select jsonb_build_object('n', count(*), 'monto', coalesce(sum(pago_monto), 0)) from base where resultado = 'ya_pago'),
      'por_res', (select coalesce(jsonb_agg(jsonb_build_object('r', resultado, 'n', n) order by n desc), '[]') from (select resultado, count(*) n from base group by 1) z),
      'por_autor', (select coalesce(jsonb_agg(jsonb_build_object('a', autor_id, 'nombre', (select nombre from perfiles where id = autor_id), 'n', n) order by n desc), '[]')
                    from (select autor_id, count(*) n from base group by 1) z),
      'filas', (select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'k', b.clave, 'nombre', b.nombre, 'cartera_id', b.cartera_id, 'en', b.creado_en,
                   'canal', b.canal, 'r', b.resultado, 'com', b.comentario, 'dias', b.dias_atraso, 'saldo', b.saldo, 'interes', b.interes,
                   'pm', b.pago_monto, 'pf', b.pago_fecha, 'autor', (select nombre from perfiles where id = b.autor_id),
                   'pr', (select jsonb_build_object('fecha', p.fecha, 'monto', p.monto, 'estado', p.estado) from cobro_promesas p where p.id = b.promesa_id))
                   order by b.creado_en desc), '[]')
                from (select * from base order by creado_en desc offset (v_pag - 1) * 25 limit 25) b)
    ));
end $$;

-- ---------- Supervisión: además, pagos reportados por cartera (hoy y en el ciclo) ----------
create or replace function public.cobro_extra()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare todos boolean := tiene_rol('asesor', 'analista'); mis smallint[] := '{}';
  hoy date := _cobro_hoy(); v_ciclo date := _cobro_ciclo(_cobro_hoy()); cm bigint;
begin
  if not todos then
    if not _soy_gestor() then raise exception 'Sin permiso'; end if;
    mis := _mis_carteras();
  end if;
  select id into cm from cobro_cargas c where exists (select 1 from cobro_meta_cuotas q where q.carga_id = c.id and q.ciclo = v_ciclo) order by fecha desc limit 1;
  return (
    with ms as (
      select distinct on (cartera_id) cartera_id, meta, fecha from cobro_meta_sistema where ciclo = v_ciclo order by cartera_id, fecha desc
    )
    select jsonb_build_object(
    'cobrado', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'nombre', g.nombre, 'carteras', g.carteras,
                  'meta', (select round(sum(interes), 2) from cobro_meta_cuotas m where m.carga_id = cm and m.cartera_id = any(g.carteras)),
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
end $$;

revoke all on function public.cobro_resultado_guardar(text, text, text, boolean, boolean, int) from public, anon;
revoke all on function public.cobro_resultado_borrar(text) from public, anon;
revoke all on function public.cobro_resultados_orden(text[]) from public, anon;
revoke all on function public.cobro_historial(date, date, uuid, text, text, smallint, text, int) from public, anon;
grant execute on function public.cobro_resultado_guardar(text, text, text, boolean, boolean, int) to authenticated;
grant execute on function public.cobro_resultado_borrar(text) to authenticated;
grant execute on function public.cobro_resultados_orden(text[]) to authenticated;
grant execute on function public.cobro_historial(date, date, uuid, text, text, smallint, text, int) to authenticated;
