-- Módulo de cobro (28-nov-2026, después de la fase 3)
-- * Meta del sistema general por cartera = meta al cierre del ciclo; se actualiza a diario (cambia con cada préstamo).
--   La meta que se calcula con el reporte de cuotas del ciclo pasa a llamarse "meta a la fecha".
-- * Cartera "Tipo B" (la lleva el gestor de Presencial, según Somar).
-- * La gestión "Ya pagó" registra monto y fecha del pago; el monto se aplica primero a mora, luego a intereses y lo que
--   sobra a capital (con los saldos del último reporte de cuotas). Sirve para el control del día.

insert into public.carteras (id, nombre, orden)
select (select coalesce(max(id), 0) + 1 from public.carteras), 'Tipo B', (select coalesce(max(orden), 0) + 1 from public.carteras)
where not exists (select 1 from public.carteras where lower(nombre) = 'tipo b');
update public.perfiles set carteras = array_append(carteras, (select id from public.carteras where lower(nombre) = 'tipo b'))
 where rol = 'gestor' and 3::smallint = any(carteras) and not (select id from public.carteras where lower(nombre) = 'tipo b') = any(carteras);

create table if not exists public.cobro_meta_sistema (
  id bigserial primary key,
  ciclo date not null,
  fecha date not null,
  cartera_id smallint not null references public.carteras(id),
  meta numeric not null default 0,
  cargado_por uuid references public.perfiles(id) default auth.uid(),
  cargado_en timestamptz not null default now(),
  unique (ciclo, cartera_id, fecha)
);
alter table public.cobro_meta_sistema enable row level security;

-- p_filas: [{c: nombre de la cartera como sale en el sistema, meta}]
create or replace function public.cobro_meta_sistema_guardar(p_filas jsonb)
returns int language plpgsql security definer set search_path = public as $$
declare hoy date := _cobro_hoy(); n int;
begin
  if not tiene_rol('analista') then raise exception 'Solo el analista, el gerente o el administrador registran la meta del sistema'; end if;
  if jsonb_typeof(p_filas) <> 'array' or jsonb_array_length(p_filas) = 0 then raise exception 'No hay datos de meta'; end if;
  perform cobro_carteras_asegurar(array(select trim(x->>'c') from jsonb_array_elements(p_filas) x where nullif(trim(x->>'c'), '') is not null));
  insert into cobro_meta_sistema (ciclo, fecha, cartera_id, meta)
  select _cobro_ciclo(hoy), hoy, _cobro_cartera(x->>'c'), coalesce((x->>'meta')::numeric, 0)
  from jsonb_array_elements(p_filas) x where _cobro_cartera(x->>'c') is not null
  on conflict (ciclo, cartera_id, fecha) do update set meta = excluded.meta, cargado_por = auth.uid(), cargado_en = now();
  get diagnostics n = row_count;
  return n;
end $$;

-- ---------- Pago reportado en la gestión ----------
alter table public.cobro_gestiones add column if not exists pago_monto numeric;
alter table public.cobro_gestiones add column if not exists pago_fecha date;
alter table public.cobro_gestiones add column if not exists pago_mora numeric;
alter table public.cobro_gestiones add column if not exists pago_interes numeric;
alter table public.cobro_gestiones add column if not exists pago_capital numeric;

drop function if exists public.cobro_gestion_guardar(text, text, text, text, jsonb);
create or replace function public.cobro_gestion_guardar(p_clave text, p_canal text, p_resultado text, p_comentario text default null,
                                                        p_promesa jsonb default null, p_pago jsonb default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_nombre text; v_cart smallint; v_dias int; v_saldo numeric; v_int numeric; g bigint; pr bigint := null; cq bigint;
  hoy date := _cobro_hoy(); v_fecha date; v_monto numeric; v_hora time;
  t_mora numeric := 0; t_int numeric := 0; t_cap numeric := 0; a_mora numeric; a_int numeric; a_cap numeric; resto numeric;
begin
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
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
    -- Primero mora, luego intereses y lo que sobre a capital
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
grant execute on function public.cobro_gestion_guardar(text, text, text, text, jsonb, jsonb) to authenticated;

-- Historial con el pago reportado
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
                 from niv_gestiones g join niv_prestamos n on n.id = g.prestamo_id where n.clave = p_clave)
  );
end $$;

-- Datos extra: se agrega la meta del sistema (al cierre) y los pagos reportados hoy por gestor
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

grant execute on function public.cobro_meta_sistema_guardar(jsonb) to authenticated;
grant execute on function public.cobro_cliente(text) to authenticated;
grant execute on function public.cobro_extra() to authenticated;
