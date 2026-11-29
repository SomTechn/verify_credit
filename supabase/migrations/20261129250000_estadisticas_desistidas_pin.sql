-- 1) Estadísticas: las solicitudes desistidas (canceladas) y rechazadas en verificación se cuentan aparte, con sus motivos (29-nov).
create or replace function public.estadisticas(p_desde date, p_hasta date)
 returns jsonb language plpgsql stable security definer set search_path to 'public' as $function$
declare r jsonb; d0 timestamptz; d1 timestamptz; tz text := 'America/Tegucigalpa'; h0 date;
begin
  if mi_rol() is null then raise exception 'Sin permiso'; end if;
  d0 := (p_desde::timestamp) at time zone tz;
  d1 := ((p_hasta + 1)::timestamp) at time zone tz;
  h0 := (date_trunc('month', p_hasta - 8) - interval '5 months' + interval '8 days')::date;
  with base as (select * from sol_credito() solicitudes where creado_en >= d0 and creado_en < d1 and not coalesce(en_espera, false)),
  dict as (select * from sol_credito() solicitudes where dictamen_en >= d0 and dictamen_en < d1),
  des as (select s.*, capital_colocado(s) cap, dia_colocacion(s) dia
          from sol_credito() s where estado='desembolsada' and dia_colocacion(s) between p_desde and p_hasta),
  des_hist as (select capital_colocado(s) cap, dia_colocacion(s) dia
          from sol_credito() s where estado='desembolsada' and dia_colocacion(s) between least(h0, date_trunc('week', p_hasta::timestamp)::date - 28) and p_hasta),
  vis as (select v.*, p.nombre from visitas v join perfiles p on p.id = v.verificador_id where v.creado_en >= d0 and v.creado_en < d1)
  select jsonb_build_object(
    'creadas', (select count(*) from base),
    'por_tipo', (select coalesce(jsonb_object_agg(tipo, n),'{}') from (select tipo, count(*) n from base group by tipo) x),
    'creadas_por_estado', (select coalesce(jsonb_object_agg(estado, n),'{}') from (select estado, count(*) n from base group by estado) x),
    'desistidas', (select count(*) from base where estado = 'desistida'),
    'desistidas_tras_aprobar', (select count(*) from base where estado = 'desistida' and dictamen_en is not null),
    'rechazadas_verif', (select count(*) from base where estado = 'rechazada_verificacion'),
    'motivos_desistida', (select coalesce(jsonb_agg(x),'[]') from (
        select coalesce(nullif(trim(motivo_cierre),''), 'Sin motivo') nota, count(*) n from base where estado = 'desistida' group by 1 order by 2 desc limit 8) x),
    'por_estado_actual', (select coalesce(jsonb_object_agg(estado, n),'{}') from (select estado, count(*) n from sol_credito() solicitudes group by estado) x),
    'en_espera', (select count(*) from sol_credito() solicitudes where en_espera and estado not in ('desembolsada','denegada','rechazada_verificacion','desistida')),
    'aprobadas', (select count(*) from dict where estado <> 'denegada'),
    'denegadas', (select count(*) from dict where estado = 'denegada'),
    'desembolsadas', (select count(*) from des),
    'monto_desembolsado', (select coalesce(sum(cap),0) from des),
    'monto_prestamos', (select coalesce(sum(coalesce(monto_solicitado, monto_aprobado)),0) from des),
    'capital_refinanciado', (select coalesce(sum(least(coalesce(saldo_capital,0), coalesce(monto_solicitado, monto_aprobado, 0))),0) from des where tipo <> 'nuevo'),
    'colocado_por_tipo', (select coalesce(jsonb_object_agg(tipo, jsonb_build_object('n', n, 'capital', c, 'prestamos', pr)),'{}') from (
        select tipo, count(*) n, sum(cap) c, sum(coalesce(monto_solicitado, monto_aprobado)) pr from des group by tipo) x),
    'dias_activos', (select count(distinct dia) from des),
    'monto_aprobado', (select coalesce(sum(monto_aprobado),0) from dict where monto_aprobado is not null),
    'desembolso_efectivo', (select count(*) from des where forma_desembolso='efectivo'),
    'desembolso_transferencia', (select count(*) from des where forma_desembolso='transferencia'),
    'horas_analisis_prom', (select round(avg(extract(epoch from dictamen_en - enviado_analisis_en)/3600)::numeric,1) from dict where enviado_analisis_en is not null),
    'horas_ciclo_prom', (select round(avg(extract(epoch from desembolsado_en - creado_en)/3600)::numeric,1) from des),
    'por_dia', (select coalesce(jsonb_agg(x order by dia),'[]') from (
        select to_char(g::date,'YYYY-MM-DD') dia,
          (select count(*) from base b where (b.creado_en at time zone tz)::date = g::date) creadas,
          (select count(*) from des d where d.dia = g::date) desembolsadas,
          (select coalesce(sum(cap),0) from des d where d.dia = g::date) capital
        from generate_series(p_desde, p_hasta, interval '1 day') g) x),
    'semanas', (select coalesce(jsonb_agg(x order by ini),'[]') from (
        select to_char(w,'IW')::int semana, to_char(w,'YYYY-MM-DD') ini,
          (select coalesce(sum(cap),0) from des_hist h where h.dia >= w::date and h.dia < (w + interval '7 days')::date) capital,
          (select count(*) from des_hist h where h.dia >= w::date and h.dia < (w + interval '7 days')::date) n
        from generate_series(date_trunc('week', p_hasta::timestamp) - interval '4 weeks', date_trunc('week', p_hasta::timestamp), interval '1 week') w) x),
    'meses', (select coalesce(jsonb_agg(x order by mes),'[]') from (
        select to_char(m,'YYYY-MM') mes,
          (select coalesce(sum(cap),0) from des_hist h where date_trunc('month', h.dia - 8) = m) capital,
          (select count(*) from des_hist h where date_trunc('month', h.dia - 8) = m) n
        from generate_series(date_trunc('month', (p_hasta - 8)::timestamp) - interval '5 months', date_trunc('month', (p_hasta - 8)::timestamp), interval '1 month') m) x),
    'por_asesor', (select coalesce(jsonb_agg(x order by creadas desc),'[]') from (
        select p.nombre, count(*) creadas,
          count(*) filter (where b.estado='desembolsada') desembolsadas,
          count(*) filter (where b.estado in ('denegada','rechazada_verificacion')) rechazadas,
          coalesce(sum(capital_colocado(b)) filter (where b.estado='desembolsada'),0) monto
        from base b join perfiles p on p.id = b.asesor_id group by p.nombre) x),
    'por_verificador', (select coalesce(jsonb_agg(x order by n desc),'[]') from (
        select p.nombre, count(*) n,
          count(*) filter (where s.estado='rechazada_verificacion') rechazadas
        from sol_credito() s join perfiles p on p.id = s.verificador_id
        where s.verificado_en >= d0 and s.verificado_en < d1 group by p.nombre) x),
    'visitas', (select coalesce(jsonb_agg(x order by total desc),'[]') from (
        select nombre, count(*) total,
          count(*) filter (where tipo='domicilio') domicilio,
          count(*) filter (where tipo='trabajo') trabajo,
          count(*) filter (where tipo='desembolso') desembolso,
          count(*) filter (where resultado='rechazada') rechazadas,
          count(distinct solicitud_id) solicitudes
        from vis group by nombre) x),
    'visitas_total', (select count(*) from vis),
    'motivos_denegacion', (select coalesce(jsonb_agg(x),'[]') from (
        select dictamen_nota nota, count(*) n from dict where estado='denegada' group by 1 order by 2 desc limit 8) x)
  ) into r;
  return r;
end $function$;

-- 2) PIN de 5 números para desbloquear la app (pedido de Somar 29-nov). El PIN se guarda cifrado (bcrypt).
-- Después de la hora de bloqueo (18:30) la app se bloquea a los 30 min sin uso; cada mañana se entra con el PIN.
-- 5 intentos fallidos bloquean el PIN: hay que entrar con la contraseña y crear uno nuevo.
create table if not exists public.perfil_pin (
  perfil_id uuid primary key references public.perfiles(id) on delete cascade,
  pin_hash text not null,
  intentos int not null default 0,
  bloqueado_en timestamptz,
  creado_en timestamptz not null default now(),
  actualizado_en timestamptz not null default now()
);
alter table public.perfil_pin enable row level security;
create table if not exists public.pin_accesos (
  id bigserial primary key, perfil_id uuid not null, en timestamptz not null default now(), ok boolean not null, evento text not null
);
alter table public.pin_accesos enable row level security;
create index if not exists pin_accesos_perfil on public.pin_accesos (perfil_id, en desc);

insert into public.parametros (clave, valor, descripcion) values
  ('bloqueo_hora', 18.5, 'Hora desde la que la app se bloquea por inactividad y pide el PIN'),
  ('bloqueo_inactividad_min', 30, 'Minutos sin uso, después de la hora de bloqueo, para que la app se bloquee')
on conflict (clave) do nothing;

-- Usuario activo (cualquier rol, también gestores de cobro)
create or replace function public._pin_yo() returns uuid language sql stable security definer set search_path to 'public' as $$
  select id from perfiles where id = auth.uid() and activo
$$;
-- Entró con la contraseña hace poco (15 min): puede crear o cambiar el PIN sin el anterior
create or replace function public._pin_login_reciente() returns boolean language sql stable security definer set search_path to 'public' as $$
  select coalesce((select bool_or((a->>'timestamp')::bigint > extract(epoch from now() - interval '15 minutes'))
    from jsonb_array_elements(coalesce(auth.jwt()->'amr', '[]'::jsonb)) a where a->>'method' = 'password'), false)
$$;

create or replace function public.pin_estado() returns jsonb language plpgsql stable security definer set search_path to 'public' as $$
declare u uuid := _pin_yo(); x perfil_pin;
begin
  if u is null then raise exception 'Sin permiso'; end if;
  select * into x from perfil_pin where perfil_id = u;
  return jsonb_build_object('tiene_pin', x.perfil_id is not null, 'bloqueado', x.bloqueado_en is not null,
    'puede_crear', x.perfil_id is null or _pin_login_reciente());
end $$;

create or replace function public.pin_crear(p_pin text) returns void language plpgsql security definer set search_path to 'public', extensions as $$
declare u uuid := _pin_yo();
begin
  if u is null then raise exception 'Sin permiso'; end if;
  if p_pin !~ '^[0-9]{5}$' then raise exception 'El PIN debe tener 5 números'; end if;
  if p_pin ~ '^(.)\1{4}$' or p_pin in ('01234','12345','23456','34567','45678','56789','98765','87654','76543','65432','54321','43210') then
    raise exception 'Ese PIN es muy fácil de adivinar. Elija otro'; end if;
  if exists (select 1 from perfil_pin where perfil_id = u) and not _pin_login_reciente() then
    raise exception 'Para cambiar el PIN entre con su contraseña'; end if;
  insert into perfil_pin (perfil_id, pin_hash) values (u, crypt(p_pin, gen_salt('bf', 8)))
  on conflict (perfil_id) do update set pin_hash = excluded.pin_hash, intentos = 0, bloqueado_en = null, actualizado_en = now();
  insert into pin_accesos (perfil_id, ok, evento) values (u, true, 'creado');
end $$;

create or replace function public.pin_verificar(p_pin text) returns jsonb language plpgsql security definer set search_path to 'public', extensions as $$
declare u uuid := _pin_yo(); x perfil_pin; ok boolean;
begin
  if u is null then raise exception 'Sin permiso'; end if;
  select * into x from perfil_pin where perfil_id = u for update;
  if x.perfil_id is null then return jsonb_build_object('ok', false, 'sin_pin', true); end if;
  if x.bloqueado_en is not null then return jsonb_build_object('ok', false, 'bloqueado', true, 'restantes', 0); end if;
  ok := coalesce(p_pin, '') ~ '^[0-9]{5}$' and x.pin_hash = crypt(p_pin, x.pin_hash);
  if ok then
    update perfil_pin set intentos = 0 where perfil_id = u;
  else
    update perfil_pin set intentos = intentos + 1, bloqueado_en = case when intentos + 1 >= 5 then now() end where perfil_id = u;
  end if;
  insert into pin_accesos (perfil_id, ok, evento) values (u, ok, 'desbloqueo');
  return jsonb_build_object('ok', ok, 'restantes', case when ok then 5 else greatest(0, 5 - (x.intentos + 1)) end, 'bloqueado', not ok and x.intentos + 1 >= 5);
end $$;

-- El administrador quita el PIN de un usuario: en su próxima entrada crea uno nuevo
create or replace function public.pin_restablecer(p_perfil uuid) returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if coalesce(mi_rol(),'') <> 'admin' then raise exception 'Solo admin'; end if;
  delete from perfil_pin where perfil_id = p_perfil;
  insert into pin_accesos (perfil_id, ok, evento) values (p_perfil, true, 'restablecido por ' || coalesce((select nombre from perfiles where id = auth.uid()), 'admin'));
end $$;

revoke all on function public.pin_estado() from public, anon;
revoke all on function public.pin_crear(text) from public, anon;
revoke all on function public.pin_verificar(text) from public, anon;
revoke all on function public.pin_restablecer(uuid) from public, anon;
revoke all on function public._pin_yo() from public, anon;
revoke all on function public._pin_login_reciente() from public, anon;
grant execute on function public.pin_estado() to authenticated;
grant execute on function public.pin_crear(text) to authenticated;
grant execute on function public.pin_verificar(text) to authenticated;
grant execute on function public.pin_restablecer(uuid) to authenticated;
