-- Pedido de Somar 31-dic-2026: "en los casos donde la solicitud se rechaza o desiste tambien se debe cerrar de un solo
-- el caso en whatsapp". Igual que al desembolsar: al pasar la solicitud a desistida, denegada o rechazada_verificacion
-- se cierra el chat de WhatsApp de créditos del cliente (motivo «Desistida: solicitud S-…», «Denegada: …»,
-- «Rechazada en verificación: …»). No se cierra si el cliente tiene otra solicitud abierta. Si el cliente vuelve a
-- escribir, el chat se reabre como cualquier cerrado. Cada cierre queda en private.wa_cierre_auto (causa 'solicitud_cerrada').

create or replace function private.wa_cierre_desembolso(p_sid bigint) returns int
 language plpgsql security definer set search_path to 'public'
as $$
declare s record; r record; n int := 0; t8 text; mot text; v_causa text;
begin
  select id, codigo, telefono, estado into s from solicitudes where id = p_sid;
  if s.id is null or s.estado not in ('desembolsada','desistida','denegada','rechazada_verificacion') then return 0; end if;
  t8 := right(regexp_replace(coalesce(s.telefono, ''), '\D', '', 'g'), 8);
  -- Rechazo o desistimiento con otra solicitud abierta del mismo cliente: el chat sigue abierto
  if s.estado <> 'desembolsada' and length(t8) = 8 and exists (
       select 1 from solicitudes o where o.id <> s.id
          and o.estado not in ('desembolsada','desistida','denegada','rechazada_verificacion')
          and right(regexp_replace(coalesce(o.telefono, ''), '\D', '', 'g'), 8) = t8) then
    return 0;
  end if;
  mot := case s.estado when 'desembolsada' then 'Desembolsado' when 'desistida' then 'Desistida'
                       when 'denegada' then 'Denegada' else 'Rechazada en verificación' end
         || ': solicitud ' || coalesce(s.codigo, s.id::text);
  v_causa := case when s.estado = 'desembolsada' then 'desembolso' else 'solicitud_cerrada' end;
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
           k.id, to_jsonb(k), v_causa, s.id
      from (select 1) x
      left join lateral (select * from wa_casos c where c.telefono = r.telefono order by (c.cerrado_en is null) desc, c.inicio desc limit 1) k on true;
    update wa_conversaciones set etapa = 'cerrado', no_aplica_motivo = mot, pasado_por = null, pasado_en = now()
     where telefono = r.telefono;
    n := n + 1;
  end loop;
  perform set_config('wa.cierre_auto', '', true);
  return n;
end $$;

drop trigger if exists wa_cierre_desembolso on public.solicitudes;
create trigger wa_cierre_desembolso after update of estado on public.solicitudes
  for each row when (new.estado in ('desembolsada','desistida','denegada','rechazada_verificacion')
                     and old.estado is distinct from new.estado)
  execute function private.tg_wa_cierre_desembolso();

-- Chats que ya estaban abiertos con la solicitud desistida o rechazada: se cierran si el cliente no escribió más de
-- p_horas después del cambio de estado y no tiene otra solicitud más nueva. Se corre una vez a mano.
create or replace function private.wa_cierre_rechazo_pendientes(p_horas int default 12) returns int
 language plpgsql security definer set search_path to 'public'
as $$
declare r record; n int := 0;
begin
  for r in
    with c as (
      select w.telefono, w.creado_en, right(regexp_replace(w.telefono, '\D', '', 'g'), 8) t8
        from wa_conversaciones w
       where coalesce(w.etapa, 'filtro') in ('filtro', 'asesora') and not private.wa_es_empleado(w.telefono)),
    u as (
      select distinct on (c.telefono) c.telefono, c.creado_en, s.id sid, s.estado, s.estado_desde
        from c
        join solicitudes s on right(regexp_replace(coalesce(s.telefono, ''), '\D', '', 'g'), 8) = c.t8
                           or exists (select 1 from wa_casos k where k.telefono = c.telefono and k.solicitud_id = s.id)
       order by c.telefono, coalesce(s.estado_desde, 'epoch') desc, s.id desc)
    select u.sid from u
     where u.estado in ('desistida','denegada','rechazada_verificacion') and u.estado_desde is not null
       and coalesce((select max(m.enviado_en) from wa_mensajes m where m.telefono = u.telefono and m.autor = 'cliente'), u.creado_en)
           < u.estado_desde + make_interval(hours => p_horas)
  loop
    n := n + private.wa_cierre_desembolso(r.sid);
  end loop;
  return n;
end $$;

-- Deshacer los cierres por rechazo o desistimiento desde p_desde (si el cliente ya volvió a escribir, no se tocan)
create or replace function private.wa_cierre_rechazo_deshacer(p_desde timestamptz) returns int
 language plpgsql security definer set search_path to 'public'
as $$
declare l record; n int := 0;
begin
  perform set_config('wa.cierre_auto', 'deshacer', true);
  for l in select a.* from private.wa_cierre_auto a
            where a.causa = 'solicitud_cerrada' and a.cerrado_en >= p_desde and a.deshecho_en is null
              and exists (select 1 from wa_conversaciones w where w.telefono = a.telefono and w.etapa = 'cerrado'
                           and (w.no_aplica_motivo like 'Desistida:%' or w.no_aplica_motivo like 'Denegada:%'
                                or w.no_aplica_motivo like 'Rechazada en verificación:%'))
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

revoke all on function private.wa_cierre_rechazo_pendientes(int), private.wa_cierre_rechazo_deshacer(timestamptz)
  from public, anon, authenticated;
