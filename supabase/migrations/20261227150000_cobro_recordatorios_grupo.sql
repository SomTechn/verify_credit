-- Recordatorios de cobro por grupo y automáticos (27-dic-2026, pedido de Somar)
-- "un boton donde se envie el recordatorio de pago a todos los clientes que pagan en el dia incluyendo los que tienen promesa
--  para ese dia, otro para recordatorio de los que estan atrasado y por sumar mora y otro para los que ya estan en mora"
-- "habilitar opcion de mandar el recordatorio en automatico sin intervencion del gestor, pero que se pueda activar o desactivar por el admin"
--
-- Todo pasa por una cola en la base (cobro_rec_cola). El gestor o el admin la llenan con los botones de Cobro; el envío
-- automático la llena a la hora configurada. Un reloj (cron, cada minuto) llama a la función cobro-recordatorios, que manda
-- poco a poco (por_min mensajes por minuto y por número) para no parecer envío masivo ante Meta.
-- Reglas que cuidan el número: un recordatorio por cliente al día; en gracia y en mora cada N días; tope por número al día;
-- solo en horario (por defecto 8:00 a 18:00, sin domingos); con 3 errores seguidos el número se pausa ese día.
-- Configuración en config_app 'cobro_rec' (solo admin la cambia). El automático empieza APAGADO.

create table if not exists cobro_rec_cola (
  id bigserial primary key,
  fecha date not null default _cobro_hoy(),
  grupo text not null check (grupo in ('hoy', 'gracia', 'mora')),
  modo text not null default 'manual' check (modo in ('manual', 'auto')),
  clave text not null,
  nombre text,
  cartera_id smallint,
  tel text not null,
  plantilla text not null check (plantilla in ('recordatorio_vence_hoy', 'recordatorio_dias_gracia', 'recordatorio_en_mora')),
  vars jsonb not null default '{}',
  proyecto text not null,
  gestor_id uuid,                 -- dueño del número que envía (su apodo va en el mensaje)
  pedido_por uuid,                -- quien tocó el botón (null = automático)
  estado text not null default 'pendiente' check (estado in ('pendiente', 'enviando', 'enviado', 'omitido', 'error', 'cancelado')),
  motivo text,
  creado_en timestamptz not null default now(),
  intento_en timestamptz,
  enviado_en timestamptz
);
-- Un recordatorio por cliente al día (los cancelados, omitidos o con error no cuentan)
create unique index if not exists cobro_rec_cola_uno_dia on cobro_rec_cola (fecha, clave) where estado in ('pendiente', 'enviando', 'enviado');
create index if not exists cobro_rec_cola_pend on cobro_rec_cola (proyecto, id) where estado = 'pendiente';
create index if not exists cobro_rec_cola_fecha on cobro_rec_cola (fecha, proyecto, estado);
alter table cobro_rec_cola enable row level security;
drop policy if exists cobro_rec_cola_sel on cobro_rec_cola;
create policy cobro_rec_cola_sel on cobro_rec_cola for select to authenticated
  using ((select _cobro_wa_supervisa()) or gestor_id = (select auth.uid()) or pedido_por = (select auth.uid()));

-- Corridas del envío automático (una por grupo al día)
create table if not exists cobro_rec_corridas (
  fecha date not null, grupo text not null, creado_en timestamptz not null default now(), resumen jsonb,
  primary key (fecha, grupo));
alter table cobro_rec_corridas enable row level security;
drop policy if exists cobro_rec_corridas_sel on cobro_rec_corridas;
create policy cobro_rec_corridas_sel on cobro_rec_corridas for select to authenticated using ((select mi_rol()) is not null);


-- Clientes que pidieron que no les escriban (27-dic-2026, sugerido a Somar y aprobado con su "aplica lo que sugieres"):
-- si el cliente escribe al número de cobro algo como "no me escriban", "dejen de molestar", "stop" o "baja", su teléfono
-- queda fuera de los recordatorios (botones, automático y botón Recordatorio). El gestor o el admin lo vuelven a incluir.
create table if not exists cobro_rec_excluidos (
  tel text primary key,           -- últimos 8 dígitos
  motivo text not null default 'Pidió que no le escriban',
  texto text, mensaje_id bigint, por uuid, creado_en timestamptz not null default now());
alter table cobro_rec_excluidos enable row level security;
drop policy if exists cobro_rec_excluidos_sel on cobro_rec_excluidos;
create policy cobro_rec_excluidos_sel on cobro_rec_excluidos for select to authenticated using ((select mi_rol()) is not null);

create or replace function private.cobro_rec_pide_no(p_texto text) returns boolean
language sql immutable as $$
  select coalesce(lower(p_texto), '') ~ ('(no (me|nos) (escriban|escriba|escribas|manden|mande|molesten|moleste|contacten|contacte|sigan|vuelvan)'
    || '|no (me|nos) (est[eé]n|siga[ns]?) (escribiendo|molestando|mandando)|(dejen|deje) de (escribir|molestar|mandar)'
    || '|no quiero (m[aá]s )?(mensajes|que me escriban)|darme de baja|los? (voy|vamos) a (bloquear|reportar))')
    or coalesce(lower(p_texto), '') ~ '^\s*(stop|baja|alto)\s*[.!]*\s*$'
$$;

create or replace function private.cobro_rec_optout_trg() returns trigger
language plpgsql security definer set search_path to 'public' as $$
begin
  if new.autor = 'cliente' and new.canal = 'cobro' and private.cobro_rec_pide_no(new.texto) then
    insert into cobro_rec_excluidos (tel, texto, mensaje_id) values (right(regexp_replace(new.telefono, '\D', '', 'g'), 8), left(new.texto, 300), new.id)
    on conflict (tel) do nothing;
    update cobro_rec_cola set estado = 'cancelado', motivo = 'Pidió que no le escriban'
    where estado = 'pendiente' and right(tel, 8) = right(regexp_replace(new.telefono, '\D', '', 'g'), 8);
  end if;
  return null;
exception when others then raise warning 'cobro_rec_optout_trg: %', sqlerrm; return null;
end $$;
drop trigger if exists cobro_rec_optout on wa_mensajes;
create trigger cobro_rec_optout after insert on wa_mensajes for each row execute function private.cobro_rec_optout_trg();

create or replace function private.cobro_rec_excluido(p_clave text, p_tel text) returns boolean
language sql stable security definer set search_path to 'public' as $$
  select exists (select 1 from cobro_rec_excluidos e where e.tel = right(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g'), 8)
                   or (p_clave is not null and e.tel in (select tel from _cobro_tels(p_clave))))
$$;

-- Volver a incluir (gestor del cliente, supervisor o admin)
create or replace function public.cobro_rec_incluir(p_clave text) returns int
language plpgsql security definer set search_path to 'public' as $$
declare n int;
begin
  if not (_cobro_puede_cliente(p_clave) or _cobro_wa_supervisa()) then raise exception 'Este cliente no es de su cartera'; end if;
  delete from cobro_rec_excluidos where tel in (select tel from _cobro_tels(p_clave));
  get diagnostics n = row_count; return n;
end $$;
revoke all on function public.cobro_rec_incluir(text) from public, anon;
grant execute on function public.cobro_rec_incluir(text) to authenticated;

insert into config_app (clave, valor) values ('cobro_rec', jsonb_build_object(
  'auto', false,
  'grupos', jsonb_build_object('hoy', jsonb_build_object('on', true, 'hora', '08:30'),
                               'gracia', jsonb_build_object('on', true, 'hora', '09:30'),
                               'mora', jsonb_build_object('on', true, 'hora', '10:30')),
  'gracia_cada', 2, 'mora_cada', 3, 'max_dia', 200, 'por_min', 6, 'desde', '08:00', 'hasta', '18:00', 'domingo', false)::text)
on conflict (clave) do nothing;

create or replace function private.cobro_rec_cfg() returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select coalesce((select valor::jsonb from config_app where clave = 'cobro_rec'), '{}'::jsonb)
$$;

-- Apodo del dueño del número (o sus dos primeros nombres)
create or replace function private.cobro_rec_apodo(p_gestor uuid) returns text
language sql stable security definer set search_path to 'public' as $$
  select coalesce(nullif(trim(nombre_wa), ''), array_to_string((string_to_array(trim(nombre), ' '))[1:2], ' '))
  from perfiles where id = p_gestor
$$;

-- Por qué NO se manda a un cliente (null = sí se puede). Sirve para el botón y para el automático.
create or replace function private.cobro_rec_motivo(p_clave text, p_grupo text, p_cfg jsonb) returns text
language plpgsql stable security definer set search_path to 'public' as $$
declare hoy date := _cobro_hoy(); v_ult timestamptz; v_cada int;
begin
  if private.cobro_rec_excluido(p_clave, null) then return 'Pidió que no le escriban'; end if;
  if exists (select 1 from cobro_rec_cola where fecha = hoy and clave = p_clave and estado in ('pendiente', 'enviando', 'enviado')) then
    return 'Ya tiene un recordatorio hoy'; end if;
  select max(creado_en) into v_ult from cobro_gestiones where clave = p_clave and resultado = 'recordatorio' and creado_en > now() - interval '15 days';
  if v_ult is not null and (v_ult at time zone 'America/Tegucigalpa')::date = hoy then return 'Ya tiene un recordatorio hoy'; end if;
  v_cada := case p_grupo when 'gracia' then coalesce((p_cfg->>'gracia_cada')::int, 2) when 'mora' then coalesce((p_cfg->>'mora_cada')::int, 3) else 1 end;
  if v_ult is not null and hoy - (v_ult at time zone 'America/Tegucigalpa')::date < v_cada then
    return 'Recibió uno el ' || to_char((v_ult at time zone 'America/Tegucigalpa')::date, 'DD/MM/YYYY'); end if;
  if exists (select 1 from cobro_gestiones where clave = p_clave and resultado in ('ya_pago', 'promesa')
             and (creado_en at time zone 'America/Tegucigalpa')::date = hoy) then return 'Ya se gestionó hoy (pagó o prometió)'; end if;
  if exists (select 1 from cobro_vc_pagos where clave = p_clave and fecha_pago = hoy) then return 'Ya pagó hoy'; end if;
  return null;
end $$;

-- Llena la cola. p_items: [{k, nombre, cartera_id, tel, plantilla, vars}] calculados con los mismos datos de Cobro.
-- Revisa permiso de cada cliente con la sesión de quien envía (en el automático, el gestor dueño del número).
create or replace function private.cobro_rec_encolar_x(p_grupo text, p_items jsonb, p_modo text) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
declare cfg jsonb := private.cobro_rec_cfg(); it jsonb; v_mot text; v_pr text; v_g uuid; v_tel text; n int := 0;
  om jsonb := '[]'; hoy date := _cobro_hoy();
begin
  if p_grupo not in ('hoy', 'gracia', 'mora') then raise exception 'Grupo no válido'; end if;
  for it in select * from jsonb_array_elements(coalesce(p_items, '[]')) loop
    v_tel := right(regexp_replace(coalesce(it->>'tel', ''), '\D', '', 'g'), 8);
    v_mot := case when length(v_tel) < 8 then 'Sin teléfono'
                  when not cobro_wa_permiso(it->>'k', v_tel) then 'No es de su cartera'
                  when private.cobro_rec_excluido(it->>'k', v_tel) then 'Pidió que no le escriban'
                  when coalesce(it->>'plantilla', '') not in ('recordatorio_vence_hoy', 'recordatorio_dias_gracia', 'recordatorio_en_mora') then 'Sin plantilla'
                  else private.cobro_rec_motivo(it->>'k', p_grupo, cfg) end;
    if v_mot is null then
      v_pr := cobro_wa_proyecto_envio(it->>'k');
      select gestor_id into v_g from wa_numeros where proyecto = v_pr and activo and uso = 'cobro' limit 1;
      if v_pr is null or v_g is null then v_mot := 'El gestor no tiene número de cobro'; end if;
    end if;
    if v_mot is not null then om := om || jsonb_build_object('k', it->>'k', 'nombre', it->>'nombre', 'motivo', v_mot); continue; end if;
    begin
      insert into cobro_rec_cola (fecha, grupo, modo, clave, nombre, cartera_id, tel, plantilla, vars, proyecto, gestor_id, pedido_por)
      values (hoy, p_grupo, p_modo, it->>'k', it->>'nombre', nullif(it->>'cartera_id', '')::smallint, '504' || v_tel, it->>'plantilla',
              coalesce(it->'vars', '{}') || jsonb_build_object('gestor', private.cobro_rec_apodo(v_g)), v_pr, v_g,
              case when p_modo = 'manual' then auth.uid() end);
      n := n + 1;
    exception when unique_violation then
      om := om || jsonb_build_object('k', it->>'k', 'nombre', it->>'nombre', 'motivo', 'Ya tiene un recordatorio hoy');
    end;
  end loop;
  return jsonb_build_object('encolados', n, 'omitidos', om);
end $$;

-- Botón de Cobro (gestor, supervisor o admin con número de cobro)
create or replace function public.cobro_rec_encolar(p_grupo text, p_items jsonb) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
begin
  if auth.uid() is null or cobro_wa_numero() is null then raise exception 'Aún no tiene un número de WhatsApp de cobro'; end if;
  if jsonb_array_length(coalesce(p_items, '[]')) > 500 then raise exception 'Demasiados clientes en un envío'; end if;
  return private.cobro_rec_encolar_x(p_grupo, p_items, 'manual');
end $$;

-- Estado de hoy (para la barra de avance y el resumen): lo que puede ver el usuario
create or replace function public.cobro_rec_estado() returns jsonb
language sql stable security definer set search_path to 'public' as $$
  select jsonb_build_object(
    'cfg', private.cobro_rec_cfg(),
    'items', coalesce((select jsonb_agg(jsonb_build_object('id', id, 'k', clave, 'nombre', nombre, 'grupo', grupo, 'modo', modo, 'estado', estado,
        'motivo', motivo, 'plantilla', plantilla, 'en', coalesce(enviado_en, creado_en)) order by id)
      from cobro_rec_cola q where q.fecha = _cobro_hoy()
        and (_cobro_wa_supervisa() or q.gestor_id = auth.uid() or q.pedido_por = auth.uid())), '[]'),
    'corridas', coalesce((select jsonb_agg(jsonb_build_object('grupo', grupo, 'en', creado_en, 'resumen', resumen)) from cobro_rec_corridas where fecha = _cobro_hoy()), '[]'))
$$;

-- Detener: cancela lo pendiente de hoy (de un grupo o todo) que el usuario puede ver
create or replace function public.cobro_rec_cancelar(p_grupo text default null) returns int
language plpgsql security definer set search_path to 'public' as $$
declare n int;
begin
  update cobro_rec_cola set estado = 'cancelado', motivo = 'Detenido por ' || coalesce((select split_part(nombre, ' ', 1) from perfiles where id = auth.uid()), 'usuario')
  where fecha = _cobro_hoy() and estado = 'pendiente' and (p_grupo is null or grupo = p_grupo)
    and (_cobro_wa_supervisa() or gestor_id = auth.uid() or pedido_por = auth.uid());
  get diagnostics n = row_count; return n;
end $$;


-- Vista previa del botón: por qué no saldría cada cliente (null = sí sale). No guarda nada.
create or replace function public.cobro_rec_previa(p_grupo text, p_items jsonb) returns jsonb
language plpgsql stable security definer set search_path to 'public' as $$
declare cfg jsonb := private.cobro_rec_cfg(); it jsonb; v_mot text; v_pr text; r jsonb := '{}';
begin
  if auth.uid() is null or cobro_wa_numero() is null then return '{}'; end if;
  for it in select * from jsonb_array_elements(coalesce(p_items, '[]')) loop
    v_mot := case when not _cobro_puede_cliente(it->>'k') then 'No es de su cartera'
                  else private.cobro_rec_motivo(it->>'k', p_grupo, cfg) end;
    if v_mot is null then
      v_pr := cobro_wa_proyecto_envio(it->>'k');
      if v_pr is null or not exists (select 1 from wa_numeros where proyecto = v_pr and activo and uso = 'cobro' and gestor_id is not null)
        then v_mot := 'El gestor no tiene número de cobro'; end if;
    end if;
    if v_mot is not null then r := r || jsonb_build_object(it->>'k', v_mot); end if;
  end loop;
  return r;
end $$;
revoke all on function public.cobro_rec_previa(text, jsonb) from public, anon;
grant execute on function public.cobro_rec_previa(text, jsonb) to authenticated;

-- ===== Solo para la función cobro-recordatorios (service_role) =====

-- Datos de Cobro como los ve un gestor (mismos que la app), para armar el envío automático
create or replace function public.cobro_rec_auto_datos(p_gestor uuid) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_gestor, 'role', 'authenticated')::text, true);
  return public.cobro_datos();
end $$;

create or replace function public.cobro_rec_auto_encolar(p_gestor uuid, p_grupo text, p_items jsonb) returns jsonb
language plpgsql security definer set search_path to 'public' as $$
begin
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_gestor, 'role', 'authenticated')::text, true);
  return private.cobro_rec_encolar_x(p_grupo, p_items, 'auto');
end $$;

-- Toma los siguientes de un número (respeta horario, tope del día y por minuto). Vuelve a revisar cada cliente antes de mandar.
create or replace function public.cobro_rec_tomar(p_proyecto text) returns setof cobro_rec_cola
language plpgsql security definer set search_path to 'public' as $$
declare cfg jsonb := private.cobro_rec_cfg(); loc timestamp := now() at time zone 'America/Tegucigalpa'; hoy date := _cobro_hoy();
  v_env int; v_max int := coalesce((cfg->>'max_dia')::int, 200); v_min int := least(coalesce((cfg->>'por_min')::int, 6), 20);
  r cobro_rec_cola; v_mot text; v_n int := 0;
begin
  -- Lo que quedó de días anteriores ya no se manda
  update cobro_rec_cola set estado = 'cancelado', motivo = 'No se envió ese día' where fecha < hoy and estado = 'pendiente';
  update cobro_rec_cola set estado = 'error', motivo = 'Sin confirmar si salió' where estado = 'enviando' and intento_en < now() - interval '10 minutes';
  if (extract(isodow from loc) = 7 and not coalesce((cfg->>'domingo')::boolean, false))
     or loc::time < coalesce(cfg->>'desde', '08:00')::time then return; end if;
  if loc::time >= coalesce(cfg->>'hasta', '18:00')::time then
    update cobro_rec_cola set estado = 'cancelado', motivo = 'Fuera del horario de envío' where fecha = hoy and estado = 'pendiente' and proyecto = p_proyecto;
    return;
  end if;
  select count(*) into v_env from cobro_rec_cola where fecha = hoy and proyecto = p_proyecto and estado in ('enviado', 'enviando');
  for r in select * from cobro_rec_cola where fecha = hoy and proyecto = p_proyecto and estado = 'pendiente' order by id for update skip locked loop
    exit when v_n >= v_min;
    if v_env >= v_max then
      update cobro_rec_cola set estado = 'cancelado', motivo = 'Llegó al tope de ' || v_max || ' mensajes del día' where id = r.id; continue;
    end if;
    v_mot := case when private.cobro_rec_excluido(r.clave, r.tel) then 'Pidió que no le escriban'
                  when exists (select 1 from cobro_rec_cola x where x.fecha = hoy and x.clave = r.clave and x.id <> r.id and x.estado in ('enviando', 'enviado'))
                    then 'Ya tiene un recordatorio hoy'
                  when exists (select 1 from cobro_gestiones g where g.clave = r.clave and g.creado_en > r.creado_en and g.resultado in ('ya_pago', 'promesa', 'recordatorio'))
                    then 'Se gestionó antes de enviar'
                  when exists (select 1 from cobro_vc_pagos p where p.clave = r.clave and p.fecha_pago = hoy) then 'Ya pagó hoy' end;
    if v_mot is not null then update cobro_rec_cola set estado = 'omitido', motivo = v_mot where id = r.id; continue; end if;
    update cobro_rec_cola set estado = 'enviando', intento_en = now() where id = r.id returning * into r;
    v_n := v_n + 1; v_env := v_env + 1;
    return next r;
  end loop;
end $$;

-- Resultado del envío: registra la gestión «Recordatorio enviado» a nombre de quien lo pidió (o del gestor, si fue automático)
create or replace function public.cobro_rec_marcar(p_id bigint, p_ok boolean, p_error text default null) returns void
language plpgsql security definer set search_path to 'public' as $$
declare r cobro_rec_cola; v_quien uuid;
begin
  select * into r from cobro_rec_cola where id = p_id and estado = 'enviando' for update;
  if not found then return; end if;
  if not p_ok then
    update cobro_rec_cola set estado = 'error', motivo = left(coalesce(p_error, 'No se pudo enviar'), 200) where id = p_id;
    -- 3 errores seguidos en este número: se pausa hoy para no dañar su calidad
    if (select count(*) = 3 and bool_and(estado = 'error') from (select estado from cobro_rec_cola where fecha = r.fecha and proyecto = r.proyecto
          and estado in ('enviado', 'error') order by coalesce(intento_en, creado_en) desc limit 3) z) then
      update cobro_rec_cola set estado = 'cancelado', motivo = 'Pausado: 3 errores seguidos en este número' where fecha = r.fecha and proyecto = r.proyecto and estado = 'pendiente';
    end if;
    return;
  end if;
  update cobro_rec_cola set estado = 'enviado', enviado_en = now(), motivo = null where id = p_id;
  v_quien := coalesce(r.pedido_por, r.gestor_id);
  perform set_config('request.jwt.claims', jsonb_build_object('sub', v_quien, 'role', 'authenticated')::text, true);
  begin
    perform cobro_gestion_guardar(r.clave, 'whatsapp', 'recordatorio',
      'Recordatorio por WhatsApp (' || case r.plantilla when 'recordatorio_vence_hoy' then 'vence hoy' when 'recordatorio_dias_gracia' then 'días de gracia' else 'en mora' end
      || case when r.modo = 'auto' then ', automático)' else ', envío por grupo)' end, null, null);
  exception when others then raise warning 'cobro_rec_marcar gestión %: %', p_id, sqlerrm;
  end;
end $$;

-- Grupos del automático que ya tocan y no se han armado hoy
create or replace function public.cobro_rec_auto_pendientes() returns text[]
language sql stable security definer set search_path to 'public' as $$
  select coalesce(array_agg(g), '{}') from (
    select g from private.cobro_rec_cfg() c, unnest(array['hoy', 'gracia', 'mora']) g
    where coalesce((c->>'auto')::boolean, false) and coalesce((c->'grupos'->g->>'on')::boolean, false)
      and (extract(isodow from now() at time zone 'America/Tegucigalpa') <> 7 or coalesce((c->>'domingo')::boolean, false))
      and (now() at time zone 'America/Tegucigalpa')::time >= coalesce(c->'grupos'->g->>'hora', '23:59')::time
      and (now() at time zone 'America/Tegucigalpa')::time < coalesce(c->>'hasta', '18:00')::time
      and not exists (select 1 from cobro_rec_corridas r where r.fecha = _cobro_hoy() and r.grupo = g)) z
$$;

create or replace function public.cobro_rec_corrida(p_grupo text, p_resumen jsonb) returns boolean
language plpgsql security definer set search_path to 'public' as $$
begin
  insert into cobro_rec_corridas (fecha, grupo, resumen) values (_cobro_hoy(), p_grupo, p_resumen)
  on conflict (fecha, grupo) do nothing;
  return found;   -- false: otra llamada del reloj ya la está armando
end $$;

revoke all on function public.cobro_rec_auto_datos(uuid), public.cobro_rec_auto_encolar(uuid, text, jsonb), public.cobro_rec_tomar(text),
  public.cobro_rec_marcar(bigint, boolean, text), public.cobro_rec_auto_pendientes(), public.cobro_rec_corrida(text, jsonb) from public, anon, authenticated;
grant execute on function public.cobro_rec_auto_datos(uuid), public.cobro_rec_auto_encolar(uuid, text, jsonb), public.cobro_rec_tomar(text),
  public.cobro_rec_marcar(bigint, boolean, text), public.cobro_rec_auto_pendientes(), public.cobro_rec_corrida(text, jsonb) to service_role;
revoke all on function public.cobro_rec_encolar(text, jsonb), public.cobro_rec_estado(), public.cobro_rec_cancelar(text) from public, anon;
grant execute on function public.cobro_rec_encolar(text, jsonb), public.cobro_rec_estado(), public.cobro_rec_cancelar(text) to authenticated;

-- Reloj: cada minuto, solo llama a la función si hay algo por mandar o un grupo automático que ya toca
create or replace function private.cobro_rec_tick() returns void
language plpgsql security definer set search_path to 'public' as $$
declare sec text;
begin
  if not exists (select 1 from cobro_rec_cola where fecha = _cobro_hoy() and estado in ('pendiente', 'enviando'))
     and cardinality(public.cobro_rec_auto_pendientes()) = 0 then return; end if;
  select valor into sec from bot_config where clave = 'control_secreto';
  perform net.http_post(url := 'https://edmvfqelxsxevpmxgbav.supabase.co/functions/v1/cobro-recordatorios',
    body := jsonb_build_object('accion', 'tick'),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-control-secreto', sec), timeout_milliseconds := 60000);
exception when others then raise warning 'cobro_rec_tick: %', sqlerrm;
end $$;

select cron.schedule('cobro_recordatorios', '* * * * *', 'select private.cobro_rec_tick()')
where not exists (select 1 from cron.job where jobname = 'cobro_recordatorios');
