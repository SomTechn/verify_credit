-- Pedido de Somar 30-dic-2026:
-- 1) Refinanciamiento ya no pide requisitos (comprobantes o estados de cuenta, ni la empresa) para pasar el chat
--    a la asesora. Reingreso y cambio de modalidad siguen pidiendo comprobante y empresa.
-- 2) Al desembolsar la solicitud del cliente, su chat de WhatsApp de créditos se cierra solo
--    (motivo «Desembolsado: S-…»). Si el cliente vuelve a escribir, se reabre como cualquier cerrado
--    (private.wa_caso_mensaje). Cada cierre queda en private.wa_cierre_auto (causa 'desembolso') para deshacerlo.

-- ---------- 1) Pasar a la asesora sin requisitos en refinanciamiento ----------
create or replace function public.wa_pasar_asesora(p_tel text, p_asesora uuid, p_perfil jsonb)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v_perfil jsonb := wa_perfil_limpio(p_perfil); v_nom text; v_yo text; v_res text; v_nc int; v_ne int; v_sub text; v_subn text;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if coalesce(mi_rol(), '') not in ('asistente','admin','analista','asesor') then raise exception 'Su rol no puede pasar conversaciones'; end if;
  select tip_submotivo into v_sub from wa_casos where telefono = p_tel order by (cerrado_en is null) desc, inicio desc limit 1;
  if v_sub = 'refinanciamiento' then
    null; -- sin requisitos (30-dic-2026)
  elsif v_sub in ('reingreso','cambio_modalidad') then
    if not wa_perfil_refi_completo(v_perfil) then raise exception 'Para este tipo de gestión: marque el comprobante (o estados de cuenta) y escriba la empresa'; end if;
  elsif not wa_perfil_completo(v_perfil) then
    raise exception 'Complete identidad, comprobantes, sector y empresa antes de pasarlo a la asesora';
  end if;
  if not exists (select 1 from perfiles where id = p_asesora and activo and rol in ('asesor','admin') and ver_whatsapp) then
    raise exception 'Esa asesora no está activa o no tiene acceso a los chats de WhatsApp'; end if;
  update wa_conversaciones set perfil = v_perfil, perfil_por = auth.uid(), perfil_en = now(),
         etapa = 'asesora', atendido_por = p_asesora, atendido_en = now(), pasado_por = auth.uid(), pasado_en = now(), no_aplica_motivo = null
   where telefono = p_tel
  returning coalesce(nombre_cliente, nombre, telefono) into v_nom;
  if v_nom is null then raise exception 'Conversación no encontrada'; end if;
  select split_part(nombre, ' ', 1) into v_yo from perfiles where id = auth.uid();
  select nombre into v_subn from wa_tipificaciones where tipo = 'submotivo' and clave = v_sub;
  select count(*) filter (where v #>> '{}' = 'comprobante'), count(*) filter (where v #>> '{}' = 'estado')
    into v_nc, v_ne from jsonb_each(coalesce(v_perfil->'docs', '{}'::jsonb)) as e(k, v);
  v_res := concat_ws(' · ', v_subn, nullif(trim(v_perfil->>'empresa'), ''),
             nullif(concat_ws(', ', coalesce(nullif(v_perfil->>'sector', ''), v_perfil->>'colonia'), v_perfil->>'ciudad'), ''),
             case when v_nc > 0 then v_nc || case when v_nc = 1 then ' comprobante' else ' comprobantes' end
                  when v_ne > 0 then v_ne || ' estados de cuenta' end);
  if p_asesora <> auth.uid() then
    perform private.push_directo(array[p_asesora], 'Cliente listo de WhatsApp: ' || v_nom,
      coalesce(v_yo || ' le pasó la conversación. ', '') || v_res, null, 'wa-pasar-' || p_tel);
  end if;
end $function$;

-- Respuesta rápida /refi: ya no pide comprobante ni empresa (solo si nadie la cambió)
update wa_respuestas
   set texto = 'Con gusto revisamos su refinanciamiento, {cliente}. Ya tenemos sus datos en el sistema; en un momento le doy respuesta.',
       actualizado_en = now()
 where atajo = 'refi' and texto like 'Con gusto revisamos su refinanciamiento, {cliente}. Para avanzar necesito su comprobante%';

-- ---------- 2) Cierre del chat al desembolsar ----------
alter table private.wa_cierre_auto add column if not exists causa text not null default 'sin_movimiento';
alter table private.wa_cierre_auto add column if not exists solicitud_id bigint;

-- Cierra los chats abiertos (filtro o con asesora) de una solicitud: por su teléfono (8 dígitos) o por el caso
-- que quedó enlazado a ella. Los chats de empleados no se tocan.
create or replace function private.wa_cierre_desembolso(p_sid bigint) returns int
 language plpgsql security definer set search_path to 'public'
as $$
declare s record; r record; n int := 0; t8 text; mot text;
begin
  select id, codigo, telefono into s from solicitudes where id = p_sid;
  if s.id is null then return 0; end if;
  t8 := right(regexp_replace(coalesce(s.telefono, ''), '\D', '', 'g'), 8);
  mot := 'Desembolsado: solicitud ' || coalesce(s.codigo, s.id::text);
  perform set_config('wa.cierre_auto', '1', true);
  for r in select w.telefono, w.etapa, w.ultimo_en, w.pasado_en, w.pasado_por, w.no_aplica_motivo
             from wa_conversaciones w
            where coalesce(w.etapa, 'filtro') in ('filtro', 'asesora')
              and ((length(t8) = 8 and right(regexp_replace(w.telefono, '\D', '', 'g'), 8) = t8)
                   or exists (select 1 from wa_casos k where k.telefono = w.telefono and k.solicitud_id = s.id))
              and not private.wa_es_empleado(w.telefono)
  loop
    insert into private.wa_cierre_auto (telefono, etapa_antes, ultimo_en, conv, caso_id, caso, causa, solicitud_id)
    select r.telefono, coalesce(r.etapa, 'filtro'), r.ultimo_en,
           jsonb_build_object('pasado_en', r.pasado_en, 'pasado_por', r.pasado_por, 'no_aplica_motivo', r.no_aplica_motivo),
           k.id, to_jsonb(k), 'desembolso', s.id
      from (select 1) x
      left join lateral (select * from wa_casos c where c.telefono = r.telefono order by (c.cerrado_en is null) desc, c.inicio desc limit 1) k on true;
    update wa_conversaciones set etapa = 'cerrado', no_aplica_motivo = mot, pasado_por = null, pasado_en = now()
     where telefono = r.telefono;
    n := n + 1;
  end loop;
  perform set_config('wa.cierre_auto', '', true);
  return n;
end $$;

create or replace function private.tg_wa_cierre_desembolso() returns trigger
 language plpgsql security definer set search_path to 'public'
as $$
begin
  begin
    perform private.wa_cierre_desembolso(new.id);
  exception when others then
    raise warning 'wa_cierre_desembolso %: %', new.id, sqlerrm; -- el desembolso nunca falla por esto
  end;
  return null;
end $$;

drop trigger if exists wa_cierre_desembolso on public.solicitudes;
create trigger wa_cierre_desembolso after update of estado on public.solicitudes
  for each row when (new.estado = 'desembolsada' and old.estado is distinct from 'desembolsada')
  execute function private.tg_wa_cierre_desembolso();

-- Chats que ya estaban abiertos con la solicitud desembolsada: se cierran si el cliente no ha escrito
-- más de p_horas después del desembolso (un «Recibido, gracias» no cuenta). Si escribió después
-- con otra consulta, es una conversación nueva y no se toca. Se corre una vez a mano.
create or replace function private.wa_cierre_desembolso_pendientes(p_horas int default 12) returns int
 language plpgsql security definer set search_path to 'public'
as $$
declare r record; n int := 0;
begin
  for r in
    with c as (
      select w.telefono, w.creado_en, right(regexp_replace(w.telefono, '\D', '', 'g'), 8) t8
        from wa_conversaciones w
       where coalesce(w.etapa, 'filtro') in ('filtro', 'asesora') and not private.wa_es_empleado(w.telefono))
    select distinct on (c.telefono) c.telefono, s.id sid
      from c
      join solicitudes s on s.estado = 'desembolsada' and s.desembolsado_en is not null
       and (right(regexp_replace(coalesce(s.telefono, ''), '\D', '', 'g'), 8) = c.t8
            or exists (select 1 from wa_casos k where k.telefono = c.telefono and k.solicitud_id = s.id))
     where coalesce((select max(m.enviado_en) from wa_mensajes m where m.telefono = c.telefono and m.autor = 'cliente'), c.creado_en)
           < s.desembolsado_en + make_interval(hours => p_horas)
       and not exists (select 1 from solicitudes s2 where s2.estado = 'desembolsada' and s2.desembolsado_en > s.desembolsado_en
                         and right(regexp_replace(coalesce(s2.telefono, ''), '\D', '', 'g'), 8) = c.t8)
     order by c.telefono, s.desembolsado_en desc
  loop
    n := n + private.wa_cierre_desembolso(r.sid);
  end loop;
  return n;
end $$;

-- Deshacer: reabre los chats cerrados por desembolso desde p_desde que siguen cerrados por eso
-- (si el cliente ya volvió a escribir, no se tocan) y deja su caso como estaba.
create or replace function private.wa_cierre_desembolso_deshacer(p_desde timestamptz) returns int
 language plpgsql security definer set search_path to 'public'
as $$
declare l record; n int := 0;
begin
  perform set_config('wa.cierre_auto', 'deshacer', true);
  for l in select a.* from private.wa_cierre_auto a
            where a.causa = 'desembolso' and a.cerrado_en >= p_desde and a.deshecho_en is null
              and exists (select 1 from wa_conversaciones w where w.telefono = a.telefono
                           and w.etapa = 'cerrado' and w.no_aplica_motivo like 'Desembolsado:%')
            order by a.id desc
  loop
    update wa_conversaciones set etapa = l.etapa_antes,
           no_aplica_motivo = l.conv->>'no_aplica_motivo',
           pasado_en = (l.conv->>'pasado_en')::timestamptz,
           pasado_por = (l.conv->>'pasado_por')::uuid
     where telefono = l.telefono;
    if l.caso_id is not null then
      update wa_casos k set cierre = s.cierre, resultado = s.resultado, motivo = s.motivo, cerrado_en = s.cerrado_en,
             seg_en = s.seg_en, seg_cierre_en = s.seg_cierre_en, seg_manual = s.seg_manual
        from jsonb_populate_record(null::wa_casos, l.caso) s
       where k.id = l.caso_id;
    end if;
    update private.wa_cierre_auto set deshecho_en = now() where id = l.id;
    n := n + 1;
  end loop;
  perform set_config('wa.cierre_auto', '', true);
  return n;
end $$;

revoke all on function private.wa_cierre_desembolso(bigint), private.tg_wa_cierre_desembolso(),
  private.wa_cierre_desembolso_pendientes(int), private.wa_cierre_desembolso_deshacer(timestamptz)
  from public, anon, authenticated;
