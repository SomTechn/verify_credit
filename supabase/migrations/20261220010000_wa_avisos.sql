-- Avisos en la bandeja de WhatsApp de crédito (pedido de Somar 19-dic-2026, comentarios en el informe de quejas):
--  1) Amenazas y quejas: si el mensaje del cliente trae palabras de amenaza o de queja, alerta SOLO para el administrador.
--  2) Chat sin respuesta: si un cliente lleva 30 minutos en horario laboral esperando respuesta, aviso a quien lo atiende
--     (si nadie lo ha tomado, a la asistente de crédito) y al administrador. Un aviso por espera, agrupado por persona.
--  3) Aviso al gestor: desde el chat de un cliente existente se avisa a su gestor (el que lleva la cartera de su préstamo)
--     dentro de VerifyCredit. Si no tiene gestor o es tema de servicio, el aviso va a atención al cliente.
-- No cambia el bot ni lo que se le responde al cliente.

-- ---------- Tabla de avisos ----------
create table if not exists public.wa_avisos (
  id bigint generated always as identity primary key,
  telefono text not null,
  tipo text not null check (tipo in ('amenaza', 'queja', 'gestor', 'atencion')),
  motivo text,
  nota text,
  texto text,                       -- amenaza/queja: el mensaje del cliente que la disparó (recortado)
  mensaje_id bigint,
  cliente_nombre text,
  cartera_id smallint,
  para uuid[] not null default '{}',
  creado_por uuid references public.perfiles(id) on delete set null,   -- null = lo detectó el sistema
  creado_en timestamptz not null default now(),
  atendido_por uuid references public.perfiles(id) on delete set null,
  atendido_en timestamptz,
  atendido_nota text
);
create index if not exists wa_avisos_tel on public.wa_avisos (telefono, creado_en desc);
create index if not exists wa_avisos_pend on public.wa_avisos (creado_en desc) where atendido_en is null;
alter table public.wa_avisos enable row level security;
-- Amenazas y quejas: solo el administrador. Avisos al gestor o a atención al cliente: el administrador, quien los recibe,
-- quien los mandó y quien ve WhatsApp (para saber en el chat que ya se avisó). Se escribe solo con las funciones de abajo.
drop policy if exists wa_avisos_leer on public.wa_avisos;
create policy wa_avisos_leer on public.wa_avisos for select to authenticated using (
  (select mi_rol()) = 'admin'
  or (tipo in ('gestor', 'atencion') and ((select auth.uid()) = any(para) or creado_por = (select auth.uid()) or (select puede_ver_whatsapp())))
);
revoke insert, update, delete on public.wa_avisos from anon, authenticated;
grant select on public.wa_avisos to authenticated;

-- ---------- Columnas de espera en la conversación ----------
alter table public.wa_conversaciones add column if not exists sin_resp_desde timestamptz;     -- primer mensaje del cliente sin respuesta
alter table public.wa_conversaciones add column if not exists sin_resp_avisado_en timestamptz; -- cuándo se avisó esa espera

-- ---------- Palabras de amenaza y de queja ----------
-- Probado con los mensajes del 27 nov al 19 dic: amenaza encuentra los 2 chats reales; queja, el trato poco profesional.
create or replace function private.wa_alerta_tipo(p_texto text) returns text
language sql immutable set search_path = public as $$
  select case
    when t ~ '(amenaz|de muerte|\mmatar(me|nos|lo|la|los)?\M|van a matar|va a matar|hacer(me|nos|le)? dano|extorsi)' then 'amenaza'
    when t ~ ('(\mqueja|\mquejar|reclamo|mal trato|maltrat|falta de respeto|irrespet|falta de profesionalismo|poco profesional'
           || '|no quiero tratar|groser|me insulto|insultando|acosand|me acosa\M|\macoso\M|hostig|mal humor|denunci'
           || '|proteccion al consumidor|cambi\w* (de |el |mi )?(asesor|gestor|cobrador)|pesimo servicio|mal servicio|mala atencion|abusiv)') then 'queja'
  end
  from (select translate(lower(coalesce(p_texto, '')), 'áéíóúü', 'aeiouu') t) x
$$;

create or replace function private.wa_admins() returns uuid[]
language sql stable security definer set search_path = public as $$
  select coalesce(array_agg(id), '{}') from perfiles where activo and rol = 'admin'
$$;

-- Atención al cliente: las personas elegidas por el administrador (config_app.wa_atencion_ids); si no hay, el administrador
create or replace function private.wa_atencion() returns uuid[]
language sql stable security definer set search_path = public as $$
  select coalesce(nullif((select array_agg(p.id) from perfiles p
                           where p.activo and p.id::text = any(string_to_array(coalesce((select valor from config_app where clave = 'wa_atencion_ids'), ''), ','))), '{}'),
                  private.wa_admins())
$$;

-- ---------- Trigger: amenaza/queja y espera ----------
-- wa_clientes_de pide sesión; dentro del trigger no la hay, así que el nombre del cliente se busca aparte
create or replace function private.wa_cliente_nombre(p_tel text) returns text
language sql stable security definer set search_path = public as $$
  select c.nombre from clientes c, (select right(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g'), 8) t8) x
   where length(x.t8) = 8 and (right(regexp_replace(coalesce(c.telefono, ''), '\D', '', 'g'), 8) = x.t8 or right(regexp_replace(coalesce(c.telefono2, ''), '\D', '', 'g'), 8) = x.t8)
   order by (right(regexp_replace(coalesce(c.telefono, ''), '\D', '', 'g'), 8) = x.t8) desc, c.id desc limit 1
$$;
create or replace function private.wa_avisos_mensaje() returns trigger
language plpgsql security definer set search_path = public as $$
declare tp text; nom text; c wa_conversaciones;
begin
  begin
    if new.autor = 'cliente' then
      update wa_conversaciones set sin_resp_desde = new.enviado_en, sin_resp_avisado_en = null
       where telefono = new.telefono and (sin_resp_desde is null or sin_resp_desde > new.enviado_en);
      tp := private.wa_alerta_tipo(new.texto);
      if tp is not null and not private.wa_es_empleado(new.telefono)
         and not exists (select 1 from wa_avisos a where a.telefono = new.telefono and a.tipo = tp
                          and (a.atendido_en is null or a.creado_en > now() - interval '12 hours')) then
        select * into c from wa_conversaciones where telefono = new.telefono;
        nom := coalesce(nullif(trim(c.nombre_cliente), ''), private.wa_cliente_nombre(new.telefono), nullif(trim(c.nombre), ''), new.telefono);
        insert into wa_avisos (telefono, tipo, texto, mensaje_id, cliente_nombre, para)
        values (new.telefono, tp, left(new.texto, 500), new.id, nom, private.wa_admins());
        perform private.push_directo(private.wa_admins(),
          case tp when 'amenaza' then '🚨 Posible amenaza en WhatsApp: ' else '⚠️ Queja en WhatsApp: ' end || nom,
          '«' || left(regexp_replace(new.texto, '\s+', ' ', 'g'), 160) || '»', null, 'waal-' || new.telefono);
      end if;
    elsif new.autor in ('asesor', 'bot') then
      update wa_conversaciones set sin_resp_desde = null, sin_resp_avisado_en = null
       where telefono = new.telefono and sin_resp_desde is not null;
    end if;
  exception when others then raise warning 'wa_avisos_mensaje: %', sqlerrm;   -- nunca impide guardar el mensaje
  end;
  return null;
end $$;
drop trigger if exists wa_avisos_mensaje on public.wa_mensajes;
create trigger wa_avisos_mensaje after insert on public.wa_mensajes for each row execute function private.wa_avisos_mensaje();

-- ---------- Cada 5 minutos: chats con 30 minutos de espera en horario ----------
create or replace function private.wa_sin_respuesta_tick() returns void
language plpgsql security definer set search_path = public as $$
declare r record; tels text[];
begin
  if not public.es_hora_laboral(now()) then return; end if;
  create temp table if not exists _wa_sr (telefono text, nom text, para uuid[]) on commit drop;
  truncate _wa_sr;
  insert into _wa_sr
  select w.telefono, coalesce(nullif(trim(w.nombre_cliente), ''), private.wa_cliente_nombre(w.telefono), w.telefono),
         case when w.atendido_por is not null and exists (select 1 from perfiles p where p.id = w.atendido_por and p.activo)
              then array[w.atendido_por]
              else coalesce((select array_agg(p.id) from perfiles p where p.activo and p.ver_whatsapp and p.rol = 'asistente'), '{}') end
         || private.wa_admins()
    from wa_conversaciones w
   where w.sin_resp_desde is not null
     and (w.sin_resp_avisado_en is null or w.sin_resp_avisado_en < w.sin_resp_desde)
     and coalesce(w.etapa, 'filtro') not in ('no_aplica', 'cerrado')
     and w.ultimo_autor = 'cliente'
     and w.sin_resp_desde > now() - interval '3 days'
     and not private.wa_es_empleado(w.telefono)
     and public.segundos_habiles(w.sin_resp_desde, now()) >= 1800;
  select array_agg(telefono) into tels from _wa_sr;
  if tels is null then return; end if;
  update wa_conversaciones set sin_resp_avisado_en = now() where telefono = any(tels);
  -- Un solo aviso por persona con los chats que le tocan
  for r in select d.persona, count(*) n, string_agg(s.nom, ', ' order by s.nom) noms
             from _wa_sr s cross join lateral (select distinct unnest(s.para) persona) d
            group by d.persona
  loop
    perform private.push_directo(array[r.persona],
      '⏱ ' || case when r.n = 1 then '1 chat lleva 30 min sin respuesta' else r.n || ' chats llevan 30 min sin respuesta' end,
      case when r.n <= 3 then r.noms || '. ' else '' end || 'Respóndales en WhatsApp de VerifyCredit.', null, 'wasr-' || to_char(now(), 'YYYYMMDDHH24MI'));
  end loop;
end $$;
revoke all on function private.wa_sin_respuesta_tick() from public, anon, authenticated;
select cron.unschedule('wa_sin_respuesta') where exists (select 1 from cron.job where jobname = 'wa_sin_respuesta');
select cron.schedule('wa_sin_respuesta', '*/5 * * * *', 'select private.wa_sin_respuesta_tick()');

-- ---------- Gestor del cliente ----------
-- Cartera: la del préstamo de VerifyCredit (activo primero), si no la de la carga de cobro, si no la del cliente.
-- Gestor: las personas activas que llevan esa cartera.
create or replace function public.wa_gestor_de(p_tel text)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare t8 text := right(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g'), 8); cl record; cart smallint; g jsonb; a jsonb;
begin
  if not (puede_ver_whatsapp() or mi_rol() = 'admin') then raise exception 'Sin acceso a WhatsApp'; end if;
  if length(t8) <> 8 then return null; end if;
  select c.id, c.nombre, c.dni, c.cartera_id into cl from clientes c
   where right(regexp_replace(coalesce(c.telefono, ''), '\D', '', 'g'), 8) = t8 or right(regexp_replace(coalesce(c.telefono2, ''), '\D', '', 'g'), 8) = t8
   order by (right(regexp_replace(coalesce(c.telefono, ''), '\D', '', 'g'), 8) = t8) desc, c.id desc limit 1;
  if cl.id is not null then
    select p.cartera_id into cart from prestamos p where p.cliente_id = cl.id and p.cartera_id is not null
     order by (p.estado = 'activo') desc, p.fecha_desembolso desc nulls last limit 1;
  end if;
  if cart is null then
    select n.cartera_id into cart from niv_prestamos n where n.cartera_id is not null
       and (right(regexp_replace(coalesce(n.telefono, ''), '\D', '', 'g'), 8) = t8
            or (nullif(regexp_replace(coalesce(cl.dni, ''), '\D', '', 'g'), '') is not null and regexp_replace(coalesce(n.dni, ''), '\D', '', 'g') = regexp_replace(cl.dni, '\D', '', 'g')))
     order by n.en_lista desc, n.actualizado_en desc nulls last limit 1;
  end if;
  cart := coalesce(cart, cl.cartera_id);
  if cart is not null then
    select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre) order by (p.rol = 'gestor') desc, p.nombre) into g
      from perfiles p where p.activo and cart = any(p.carteras);
  end if;
  select jsonb_agg(jsonb_build_object('id', p.id, 'nombre', p.nombre) order by p.nombre) into a from perfiles p where p.id = any(private.wa_atencion());
  return jsonb_build_object('cliente_id', cl.id, 'cliente', cl.nombre, 'cartera_id', cart,
    'cartera', (select nombre from carteras where id = cart), 'gestores', coalesce(g, '[]'), 'atencion', coalesce(a, '[]'),
    'atencion_config', exists (select 1 from config_app where clave = 'wa_atencion_ids' and coalesce(valor, '') <> ''));
end $$;

-- Mandar el aviso. p_atencion = es tema de atención al cliente (o el cliente no tiene gestor).
create or replace function public.wa_avisar_gestor(p_tel text, p_motivo text, p_nota text, p_atencion boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare info jsonb; ids uuid[]; tp text; nom text; yo text; v_id bigint;
begin
  if not (puede_ver_whatsapp() or mi_rol() = 'admin') then raise exception 'Sin acceso a WhatsApp'; end if;
  if coalesce(trim(p_motivo), '') = '' then raise exception 'Elija el motivo del aviso'; end if;
  info := wa_gestor_de(p_tel);
  if info is null or info->>'cliente_id' is null then raise exception 'Este número no está registrado en un cliente'; end if;
  if not p_atencion then select array_agg((x->>'id')::uuid) into ids from jsonb_array_elements(info->'gestores') x; end if;
  if ids is null or cardinality(ids) = 0 then tp := 'atencion'; ids := private.wa_atencion(); else tp := 'gestor'; end if;
  ids := array_remove(ids, auth.uid());
  if cardinality(ids) = 0 then raise exception 'No hay a quién mandar el aviso: usted es la persona que lo recibiría'; end if;
  nom := coalesce(info->>'cliente', p_tel);
  select split_part(trim(nombre), ' ', 1) into yo from perfiles where id = auth.uid();
  insert into wa_avisos (telefono, tipo, motivo, nota, cliente_nombre, cartera_id, para, creado_por)
  values (p_tel, tp, left(trim(p_motivo), 80), nullif(left(trim(coalesce(p_nota, '')), 400), ''), nom, (info->>'cartera_id')::smallint, ids, auth.uid())
  returning id into v_id;
  perform private.push_directo(ids, '💬 ' || trim(p_motivo) || ': ' || initcap(lower(nom)),
    coalesce(nullif(trim(coalesce(p_nota, '')), '') || ' · ', '') || 'Escribió al WhatsApp de crédito. Aviso de ' || coalesce(yo, 'la oficina') || '.',
    null, 'wag-' || v_id);
  return jsonb_build_object('id', v_id, 'tipo', tp,
    'para', (select jsonb_agg(nombre order by nombre) from perfiles where id = any(ids)));
end $$;

-- Avisos pendientes de quien entra (gestor o atención al cliente), de los últimos 15 días
create or replace function public.wa_avisos_mios()
returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', a.id, 'telefono', a.telefono, 'tipo', a.tipo, 'motivo', a.motivo, 'nota', a.nota,
           'cliente', a.cliente_nombre, 'cartera_id', a.cartera_id, 'creado_en', a.creado_en, 'por', p.nombre) order by a.creado_en desc), '[]')
    from wa_avisos a left join perfiles p on p.id = a.creado_por
   where auth.uid() = any(a.para) and a.tipo in ('gestor', 'atencion') and a.atendido_en is null and a.creado_en > now() - interval '15 days'
$$;

-- Marcar atendido (gestor/atención) o revisado (amenaza/queja, solo el administrador)
create or replace function public.wa_aviso_atender(p_id bigint, p_nota text default null)
returns void language plpgsql security definer set search_path = public as $$
declare a wa_avisos;
begin
  select * into a from wa_avisos where id = p_id;
  if a.id is null then raise exception 'Aviso no encontrado'; end if;
  if not (mi_rol() = 'admin' or (a.tipo in ('gestor', 'atencion') and auth.uid() = any(a.para))) then raise exception 'Este aviso no es suyo'; end if;
  if a.atendido_en is not null then return; end if;
  update wa_avisos set atendido_por = auth.uid(), atendido_en = now(), atendido_nota = nullif(left(trim(coalesce(p_nota, '')), 400), '') where id = p_id;
end $$;

-- Quién es atención al cliente (solo el administrador)
create or replace function public.wa_atencion_guardar(p_ids uuid[])
returns void language plpgsql security definer set search_path = public as $$
begin
  if mi_rol() <> 'admin' then raise exception 'Solo el administrador'; end if;
  insert into config_app (clave, valor, actualizado_en, actualizado_por)
  values ('wa_atencion_ids', array_to_string(coalesce(p_ids, '{}'), ','), now(), auth.uid())
  on conflict (clave) do update set valor = excluded.valor, actualizado_en = now(), actualizado_por = auth.uid();
end $$;

revoke all on function public.wa_gestor_de(text), public.wa_avisar_gestor(text, text, text, boolean), public.wa_avisos_mios(),
  public.wa_aviso_atender(bigint, text), public.wa_atencion_guardar(uuid[]) from public, anon;
grant execute on function public.wa_gestor_de(text), public.wa_avisar_gestor(text, text, text, boolean), public.wa_avisos_mios(),
  public.wa_aviso_atender(bigint, text), public.wa_atencion_guardar(uuid[]) to authenticated;
revoke all on function private.wa_alerta_tipo(text), private.wa_admins(), private.wa_atencion(), private.wa_cliente_nombre(text) from public, anon, authenticated;

-- ---------- Punto de partida ----------
-- Espera actual de cada chat: primer mensaje del cliente después de nuestra última respuesta
update wa_conversaciones w set sin_resp_desde = x.desde
  from (select m.telefono, min(m.enviado_en) desde from wa_mensajes m
         where m.autor = 'cliente'
           and m.enviado_en > coalesce((select max(r.enviado_en) from wa_mensajes r where r.telefono = m.telefono and r.autor in ('asesor', 'bot')), '-infinity')
         group by m.telefono) x
 where w.telefono = x.telefono and w.ultimo_autor = 'cliente';
-- Las esperas de más de 1 hora al publicar no mandan aviso (ya pasaron); las nuevas sí
update wa_conversaciones set sin_resp_avisado_en = now() where sin_resp_desde is not null and sin_resp_desde < now() - interval '1 hour';
