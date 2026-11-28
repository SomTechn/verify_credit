-- Módulo de cobro, fase 2 (28-nov-2026): gestiones, promesas de pago, plantillas de WhatsApp y datos de motivación.
-- * Una gestión = canal + resultado + comentario; si el resultado es "promesa" lleva fecha, hora y monto.
-- * Solo una promesa pendiente por cliente: la nueva reemplaza a la anterior (queda "cancelada").
-- * Con cada carga del reporte de cuotas las promesas se cierran solas: cumplida si los pagos detectados desde que se
--   hizo la promesa hasta un día después de la fecha prometida cubren el 95% del monto; incumplida si la fecha pasó.
-- * El gestor solo gestiona clientes de sus carteras; asesor, analista, gerente y admin, todos.

insert into public.parametros (clave, valor, descripcion) values
  ('cobro_meta_gestiones', 40, 'Cobro: gestiones por día que debe registrar cada gestor'),
  ('cobro_promesa_dias', 1, 'Cobro: días después de la fecha prometida en que todavía se acepta el pago para dar la promesa por cumplida')
on conflict (clave) do nothing;

create table if not exists public.cobro_gestiones (
  id bigserial primary key,
  clave text not null, nombre text not null,
  cartera_id smallint references public.carteras(id),
  autor_id uuid references public.perfiles(id) default auth.uid(),
  canal text not null check (canal in ('llamada','whatsapp','sms','visita')),
  resultado text not null check (resultado in ('contactado','no_contesta','promesa','ya_pago','buzon','tercero','se_niega','num_equivocado')),
  comentario text,
  promesa_id bigint,
  dias_atraso int, saldo numeric, interes numeric,
  creado_en timestamptz not null default now()
);
create index if not exists cobro_gestiones_clave_idx on public.cobro_gestiones (clave, creado_en desc);
create index if not exists cobro_gestiones_autor_idx on public.cobro_gestiones (autor_id, creado_en);

create table if not exists public.cobro_promesas (
  id bigserial primary key,
  clave text not null, nombre text not null,
  cartera_id smallint references public.carteras(id),
  autor_id uuid references public.perfiles(id) default auth.uid(),
  gestion_id bigint references public.cobro_gestiones(id) on delete set null,
  fecha date not null, hora time,
  monto numeric not null check (monto > 0),
  comentario text,
  estado text not null default 'pendiente' check (estado in ('pendiente','cumplida','incumplida','cancelada')),
  pagado numeric not null default 0,
  auto boolean not null default false,
  cerrada_en timestamptz, cerrada_por uuid references public.perfiles(id), nota_cierre text,
  creado_en timestamptz not null default now()
);
create index if not exists cobro_promesas_clave_idx on public.cobro_promesas (clave);
create index if not exists cobro_promesas_estado_idx on public.cobro_promesas (estado, fecha);

create table if not exists public.cobro_plantillas (
  id serial primary key,
  titulo text not null, texto text not null,
  orden int not null default 0, activo boolean not null default true,
  actualizado_en timestamptz not null default now(),
  actualizado_por uuid references public.perfiles(id)
);
insert into public.cobro_plantillas (titulo, texto, orden)
select * from (values
  ('Recordatorio de pago', 'Hola {nombre}, le saluda {gestor} de {empresa}. Le recordamos que tiene {cuotas} cuota(s) pendiente(s) desde el {fecha_cuota}, por un total de L {saldo}. ¿Nos confirma cuándo realizará su pago? Muchas gracias.', 1),
  ('Mora acumulada', 'Buen día {nombre}, le saluda {gestor} de {empresa}. Su préstamo tiene {atraso} días de atraso y un saldo pendiente de L {saldo}. Queremos ayudarle a ponerse al día: ¿podemos acordar una fecha de pago?', 2),
  ('No contesta', 'Hola {nombre}, le saluda {gestor} de {empresa}. Intentamos comunicarnos con usted por su préstamo. Por favor contáctenos a la brevedad para revisar su saldo de L {saldo}.', 3),
  ('Confirmar promesa', 'Hola {nombre}, gracias por su compromiso. Le confirmamos su promesa de pago por L {promesa_monto} para el {promesa_fecha}. Quedamos atentos. {gestor}, {empresa}.', 4),
  ('Gracias por su pago', 'Hola {nombre}, recibimos su pago. Muchas gracias por su puntualidad. Le saluda {gestor} de {empresa}.', 5)
) v(t, x, o)
where not exists (select 1 from public.cobro_plantillas);

alter table public.cobro_gestiones enable row level security;
alter table public.cobro_promesas enable row level security;
alter table public.cobro_plantillas enable row level security;

-- ---------- Acceso por cliente ----------
create or replace function public._cobro_cartera_cliente(p_clave text)
returns smallint language sql stable security definer set search_path = public as $$
  select coalesce(
    (select q.cartera_id from cobro_cuotas q join cobro_cargas c on c.id = q.carga_id where q.clave = p_clave order by c.fecha desc limit 1),
    (select p.cartera_id from cobro_prestamos p join cobro_cargas c on c.id = p.carga_id where p.clave = p_clave order by c.fecha desc limit 1))
$$;
create or replace function public._cobro_puede_cliente(p_clave text)
returns boolean language sql stable security definer set search_path = public as $$
  select tiene_rol('asesor', 'analista') or coalesce(_soy_gestor() and _cobro_cartera_cliente(p_clave) = any(_mis_carteras()), false)
$$;

-- ---------- Cierre automático de promesas ----------
create or replace function public._cobro_evaluar_promesas(p_fecha date)
returns int language plpgsql security definer set search_path = public as $$
declare tol int := coalesce((select valor from parametros where clave = 'cobro_promesa_dias'), 1)::int; n int;
begin
  update cobro_promesas pr set pagado = coalesce((
      select sum(p.monto) from cobro_pagos p
       where p.clave = pr.clave and p.fecha_pago >= (pr.creado_en at time zone 'America/Tegucigalpa')::date
         and p.fecha_pago <= pr.fecha + tol), 0)
   where pr.estado = 'pendiente';
  update cobro_promesas set estado = 'cumplida', auto = true, cerrada_en = now(),
         nota_cierre = 'Se detectó el pago en el reporte de cuotas'
   where estado = 'pendiente' and pagado >= monto * 0.95;
  get diagnostics n = row_count;
  update cobro_promesas set estado = 'incumplida', auto = true, cerrada_en = now(),
         nota_cierre = 'Pasó la fecha sin detectarse el pago completo' || case when pagado > 0 then ' (pagó L ' || round(pagado, 2) || ')' else '' end
   where estado = 'pendiente' and fecha + tol < p_fecha;
  return n;
end $$;
revoke execute on function public._cobro_evaluar_promesas(date) from public, anon, authenticated;

-- La carga diaria también evalúa las promesas
create or replace function public._cobro_tras_carga()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  perform _cobro_evaluar_promesas(new.fecha);
  return new;
end $$;
drop trigger if exists cobro_cargas_promesas on public.cobro_cargas;
create trigger cobro_cargas_promesas after update of resumen on public.cobro_cargas
  for each row when (new.resumen is distinct from old.resumen) execute function public._cobro_tras_carga();

-- ---------- Guardar gestión ----------
create or replace function public.cobro_gestion_guardar(p_clave text, p_canal text, p_resultado text, p_comentario text default null, p_promesa jsonb default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_nombre text; v_cart smallint; v_dias int; v_saldo numeric; v_int numeric; g bigint; pr bigint := null; cq bigint;
  hoy date := _cobro_hoy(); v_fecha date; v_monto numeric; v_hora time;
begin
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  select id into cq from cobro_cargas c where exists (select 1 from cobro_cuotas q where q.carga_id = c.id) order by fecha desc limit 1;
  select min(nombre), mode() within group (order by cartera_id), hoy - min(fecha_cuota) filter (where cuenta),
         sum(balance_total) filter (where cuenta), sum(int_pend) filter (where cuenta)
    into v_nombre, v_cart, v_dias, v_saldo, v_int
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
  end if;

  insert into cobro_gestiones (clave, nombre, cartera_id, canal, resultado, comentario, dias_atraso, saldo, interes)
  values (p_clave, v_nombre, v_cart, p_canal, p_resultado, nullif(trim(coalesce(p_comentario, '')), ''), greatest(v_dias, 0), v_saldo, v_int)
  returning id into g;

  if p_resultado = 'promesa' then
    update cobro_promesas set estado = 'cancelada', cerrada_en = now(), cerrada_por = auth.uid(), nota_cierre = 'Reemplazada por una nueva promesa'
     where clave = p_clave and estado = 'pendiente';
    insert into cobro_promesas (clave, nombre, cartera_id, gestion_id, fecha, hora, monto, comentario)
    values (p_clave, v_nombre, v_cart, g, v_fecha, v_hora, round(v_monto, 2), nullif(trim(coalesce(p_comentario, '')), ''))
    returning id into pr;
    update cobro_gestiones set promesa_id = pr where id = g;
  end if;
  return jsonb_build_object('id', g, 'promesa_id', pr);
end $$;

create or replace function public.cobro_promesa_cerrar(p_id bigint, p_estado text, p_nota text default null)
returns void language plpgsql security definer set search_path = public as $$
declare v cobro_promesas;
begin
  select * into v from cobro_promesas where id = p_id;
  if v.id is null then raise exception 'Promesa no encontrada'; end if;
  if not _cobro_puede_cliente(v.clave) then raise exception 'Este cliente no es de su cartera'; end if;
  if p_estado not in ('cumplida', 'incumplida', 'cancelada') then raise exception 'Estado no válido'; end if;
  if v.estado <> 'pendiente' then raise exception 'La promesa ya estaba cerrada'; end if;
  update cobro_promesas set estado = p_estado, auto = false, cerrada_en = now(), cerrada_por = auth.uid(), nota_cierre = nullif(trim(coalesce(p_nota, '')), '')
   where id = p_id;
end $$;

-- ---------- Historial completo de un cliente ----------
create or replace function public.cobro_cliente(p_clave text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not _cobro_puede_cliente(p_clave) then raise exception 'Este cliente no es de su cartera'; end if;
  return jsonb_build_object(
    'gestiones', (select coalesce(jsonb_agg(jsonb_build_object('id', g.id, 'en', g.creado_en, 'canal', g.canal, 'r', g.resultado, 'com', g.comentario,
                    'autor', (select nombre from perfiles where id = g.autor_id), 'dias', g.dias_atraso, 'saldo', g.saldo, 'pr', g.promesa_id) order by g.creado_en desc), '[]')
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

-- ---------- Plantillas (admin y analista las editan) ----------
create or replace function public.cobro_plantilla_guardar(p_id int, p_titulo text, p_texto text, p_activo boolean default true)
returns int language plpgsql security definer set search_path = public as $$
declare v int := p_id;
begin
  if not tiene_rol('analista') then raise exception 'Solo el analista, el gerente o el administrador editan las plantillas'; end if;
  if nullif(trim(coalesce(p_titulo, '')), '') is null or nullif(trim(coalesce(p_texto, '')), '') is null then raise exception 'Ponga el título y el texto'; end if;
  if v is null then
    insert into cobro_plantillas (titulo, texto, orden, activo, actualizado_por)
    values (trim(p_titulo), trim(p_texto), coalesce((select max(orden) + 1 from cobro_plantillas), 1), coalesce(p_activo, true), auth.uid()) returning id into v;
  else
    update cobro_plantillas set titulo = trim(p_titulo), texto = trim(p_texto), activo = coalesce(p_activo, true), actualizado_en = now(), actualizado_por = auth.uid() where id = v;
  end if;
  return v;
end $$;

-- ---------- Datos de la pantalla (reemplaza la versión de la fase 1) ----------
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
    ), gs as (
      select clave, count(*) n, bool_or((creado_en at time zone 'America/Tegucigalpa')::date = hoy) hoy
      from cobro_gestiones where clave in (select clave from vis) group by clave
    ), gu as (
      select distinct on (clave) clave, creado_en, resultado, canal, comentario, autor_id
      from cobro_gestiones where clave in (select clave from vis) order by clave, creado_en desc
    ), prp as (
      select distinct on (clave) * from cobro_promesas where estado = 'pendiente' and clave in (select clave from vis) order by clave, creado_en desc
    ), meta_c as (
      select m.cartera_id, sum(m.interes) meta, sum(greatest(0, m.interes - m.int_pend)) cob
      from cobro_meta_cuotas m where m.carga_id = cm group by m.cartera_id
    ), viejo_c as (
      select cartera_id, sum(interes) cob from cobro_pagos where fecha_pago >= v_ciclo and fecha_cuota < v_ciclo group by cartera_id
    )
    select jsonb_build_object(
      'todos', todos, 'carga', _cobro_puede_cargar(), 'hoy', hoy, 'yo', auth.uid(),
      'params', jsonb_build_object(
        'prest_min', coalesce((select valor from parametros where clave = 'cobro_prest_min'), 100),
        'prest_pct', coalesce((select valor from parametros where clave = 'cobro_prest_pct'), 20),
        'niv_min', coalesce((select valor from parametros where clave = 'cobro_niv_min'), 200),
        'dias_tardio', tard,
        'meta_gestiones', coalesce((select valor from parametros where clave = 'cobro_meta_gestiones'), 40)),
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
      -- Avance de cada gestor por % de meta (sus carteras), para la posición del equipo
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
      -- Gestiones por persona y día (últimos 35 días) para meta diaria, racha, semana y supervisión
      'actividad', (select coalesce(jsonb_agg(jsonb_build_object('a', autor_id, 'f', f, 'n', n, 'cli', cli, 'con', con, 'pro', pro, 'ult', ult)), '[]')
                    from (select autor_id, (creado_en at time zone 'America/Tegucigalpa')::date f, count(*) n, count(distinct clave) cli,
                                 count(*) filter (where resultado in ('contactado','promesa','ya_pago','se_niega')) con,
                                 count(*) filter (where resultado = 'promesa') pro, max(creado_en) ult
                          from cobro_gestiones
                          where creado_en >= now() - interval '35 days' and (todos or autor_id = auth.uid() or cartera_id = any(mis))
                          group by 1, 2) a),
      'promesas_7d', (select jsonb_build_object('cumplidas', count(*) filter (where estado = 'cumplida'), 'incumplidas', count(*) filter (where estado = 'incumplida'))
                      from cobro_promesas where cerrada_en >= now() - interval '7 days' and estado in ('cumplida','incumplida') and (todos or cartera_id = any(mis))),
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
          'tel', (select telefono from tel where tel.k = v.clave),
          'g', (select jsonb_build_object('n', gs.n, 'hoy', gs.hoy, 'en', gu.creado_en, 'r', gu.resultado, 'canal', gu.canal, 'com', left(gu.comentario, 120),
                   'autor', (select nombre from perfiles where id = gu.autor_id))
                from gs join gu on gu.clave = gs.clave where gs.clave = v.clave),
          'pr', (select jsonb_build_object('id', p.id, 'fecha', p.fecha, 'hora', p.hora, 'monto', p.monto, 'pagado', p.pagado) from prp p where p.clave = v.clave)
        ) order by v.nombre), '[]') from vis v)
    ));
end $$;

grant execute on function public.cobro_gestion_guardar(text, text, text, text, jsonb) to authenticated;
grant execute on function public.cobro_promesa_cerrar(bigint, text, text) to authenticated;
grant execute on function public.cobro_cliente(text) to authenticated;
grant execute on function public.cobro_plantilla_guardar(int, text, text, boolean) to authenticated;
