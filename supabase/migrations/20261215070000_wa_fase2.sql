-- Centro de atención, fase 2 (pedido de Somar 14-dic-2026)
-- 1) Los casos viejos sin tipo ni resultado quedan fuera de las estadísticas (vuelven a contar si se atienden).
-- 2) Reingreso y cambio de modalidad piden lo mismo que refinanciamiento: comprobante (o 2 estados de cuenta) y empresa.
-- 3) Cada caso nuevo nace con el tipo de gestión propuesto (tip_auto = true); la asistente lo confirma.
-- 4) Respuestas rápidas por tipo de gestión.

-- 1) Fuera de estadísticas
alter table public.wa_casos add column if not exists fuera_stats boolean not null default false;
update public.wa_casos set fuera_stats = true where tip_submotivo is null and resultado is null and inicio < now();

-- 3) Propuesta sin revisar permisos (para el trigger); wa_tip_sugerida la usa después de revisar el acceso
create or replace function private.wa_tip_propuesta(p_tel text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare t8 text := right(regexp_replace(coalesce(p_tel, ''), '\D', '', 'g'), 8);
        v_cli bigint; v_nom text; p record; v_canc int; v_sol text; v_lead text;
begin
  if length(t8) < 8 then return jsonb_build_object('motivo','credito','submotivo','nuevo_ingreso','razon','Número sin datos'); end if;
  select c.id, c.nombre into v_cli, v_nom from clientes c
   where right(regexp_replace(coalesce(c.telefono,''),'\D','','g'),8) = t8 or right(regexp_replace(coalesce(c.telefono2,''),'\D','','g'),8) = t8
   order by (right(regexp_replace(coalesce(c.telefono,''),'\D','','g'),8) = t8) desc, c.id desc limit 1;
  select estado into v_sol from solicitudes s
   where right(regexp_replace(coalesce(s.telefono,''),'\D','','g'),8) = t8
     and s.estado not in ('desembolsada','desistida','denegada','rechazada_verificacion')
   order by s.id desc limit 1;
  if v_sol is not null then
    return jsonb_build_object('motivo','credito','submotivo','consulta_estado','razon','Tiene una solicitud en curso', 'cliente', v_nom);
  end if;
  if v_cli is not null then
    select pr.modalidad, coalesce(pr.saldo_mora, 0) as mora into p from prestamos pr
     where pr.cliente_id = v_cli and pr.estado = 'activo' order by pr.fecha_desembolso desc nulls last, pr.id desc limit 1;
    if found then
      if p.mora > 0 then
        return jsonb_build_object('motivo','credito','submotivo','reestructuracion','razon','Tiene préstamo vigente con atraso', 'cliente', v_nom, 'prestamo', 'atraso');
      elsif p.modalidad = 'solo_interes' then
        return jsonb_build_object('motivo','credito','submotivo','cambio_modalidad','razon','Tiene préstamo solo interés al día: puede ir a nivelado o refinanciar', 'cliente', v_nom, 'prestamo', 'al_dia');
      else
        return jsonb_build_object('motivo','credito','submotivo','refinanciamiento','razon','Tiene préstamo vigente al día', 'cliente', v_nom, 'prestamo', 'al_dia');
      end if;
    end if;
    select count(*) into v_canc from prestamos where cliente_id = v_cli and estado in ('cancelado','refinanciado');
    if v_canc > 0 then
      return jsonb_build_object('motivo','credito','submotivo','reingreso','razon','Ya fue cliente y no tiene préstamo vigente', 'cliente', v_nom);
    end if;
  end if;
  select tipo into v_lead from bot_leads where right(regexp_replace(coalesce(telefono,''),'\D','','g'),8) = t8 order by id desc limit 1;
  if v_lead = 'refi' then
    return jsonb_build_object('motivo','credito','submotivo','refinanciamiento','razon','Pidió refinanciamiento al bot');
  end if;
  return jsonb_build_object('motivo','credito','submotivo','nuevo_ingreso','razon','No aparece como cliente');
end $$;
revoke all on function private.wa_tip_propuesta(text) from public, anon, authenticated;

create or replace function public.wa_tip_sugerida(p_tel text) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not puede_ver_whatsapp() then return null; end if;
  return private.wa_tip_propuesta(p_tel);
end $$;

-- Caso nuevo: nace con la propuesta del sistema
create or replace function private.wa_caso_de(p_tel text, p_en timestamptz, p_crear boolean) returns bigint
language plpgsql security definer set search_path = public as $$
declare c wa_casos; pr jsonb;
begin
  select * into c from wa_casos where telefono = p_tel and cerrado_en is null order by inicio desc limit 1;
  if c.id is not null and c.resultado is null and coalesce(c.ultimo_cliente_en, c.inicio) < p_en - interval '7 days' then
    update wa_casos set cerrado_en = coalesce(ultimo_cliente_en, inicio), cierre = 'sin_respuesta' where id = c.id;
    c := null;
  end if;
  if c.id is not null then return c.id; end if;
  if not p_crear then return null; end if;
  if exists (select 1 from wa_casos where telefono = p_tel and resultado = 'asesora' and coalesce(cerrado_en, revisado_en) > p_en - interval '15 days') then
    return null;
  end if;
  begin pr := private.wa_tip_propuesta(p_tel); exception when others then pr := null; end;
  insert into wa_casos (telefono, inicio, ultimo_cliente_en, fuera_horario, tip_motivo, tip_submotivo, tip_auto)
  values (p_tel, p_en, p_en, not public.es_hora_laboral(p_en), pr->>'motivo', pr->>'submotivo', pr is not null) returning id into c.id;
  return c.id;
end $$;

create or replace function public.wa_tip_info(p_tel text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare k wa_casos;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  select * into k from wa_casos where telefono = p_tel order by (cerrado_en is null) desc, inicio desc limit 1;
  return jsonb_build_object('caso', k.id, 'inicio', k.inicio, 'cerrado_en', k.cerrado_en,
    'motivo', k.tip_motivo, 'submotivo', k.tip_submotivo, 'resultado', k.tip_resultado, 'perdida', k.tip_perdida, 'nota', k.tip_nota,
    'por', k.tip_por, 'en', k.tip_en, 'auto', coalesce(k.tip_auto, false), 'sugerida', wa_tip_sugerida(p_tel));
end $$;

-- 2) Requisitos reducidos: refinanciamiento, reingreso y cambio de modalidad
create or replace function public.wa_pasar_asesora(p_tel text, p_asesora uuid, p_perfil jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare v_perfil jsonb := wa_perfil_limpio(p_perfil); v_nom text; v_yo text; v_res text; v_nc int; v_ne int; v_sub text; v_subn text;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if coalesce(mi_rol(), '') not in ('asistente','admin','analista','asesor') then raise exception 'Su rol no puede pasar conversaciones'; end if;
  select tip_submotivo into v_sub from wa_casos where telefono = p_tel order by (cerrado_en is null) desc, inicio desc limit 1;
  if v_sub in ('refinanciamiento','reingreso','cambio_modalidad') then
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
  v_res := concat_ws(' · ', v_subn, v_perfil->>'empresa',
             nullif(concat_ws(', ', coalesce(nullif(v_perfil->>'sector', ''), v_perfil->>'colonia'), v_perfil->>'ciudad'), ''),
             case when v_nc > 0 then v_nc || case when v_nc = 1 then ' comprobante' else ' comprobantes' end
                  else v_ne || ' estados de cuenta' end);
  if p_asesora <> auth.uid() then
    perform private.push_directo(array[p_asesora], 'Cliente listo de WhatsApp: ' || v_nom,
      coalesce(v_yo || ' le pasó la conversación. ', '') || v_res, null, 'wa-pasar-' || p_tel);
  end if;
end $$;

-- 1) Calidad sin los casos viejos que nadie atendió
create or replace function public.wa_calidad(p_desde date, p_hasta date) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  if not ((select mi_rol()) = 'admin' or exists (select 1 from perfiles p where p.id = auth.uid() and p.activo and 'gerente' = any(coalesce(p.roles_extra, '{}')))) then
    raise exception 'Solo el administrador o la gerencia';
  end if;
  return coalesce((select jsonb_agg(to_jsonb(x) order by x.inicio desc) from (
    select k.id, k.telefono, k.inicio, k.fuera_horario, k.ultimo_cliente_en, k.primera_resp_en, k.primera_resp_autor, k.primera_resp_por,
           k.humano_primera_en, k.humano_primera_por, k.bot_filtro_en, k.revisado_en, k.revisado_por, k.resultado, k.motivo,
           k.asesor_id, k.asesor_resp_en, k.solicitud_id, k.solicitud_en, k.cerrado_en, k.cierre,
           k.ia_puntaje, k.ia_resumen, k.ia_detalle, k.ia_en, k.ia_error,
           k.tip_motivo, k.tip_submotivo, k.tip_resultado, k.tip_perdida, k.tip_nota, k.tip_por, k.tip_en, k.tip_auto,
           coalesce(c.nombre_cliente, c.nombre) as nombre, s.estado as sol_estado,
           case when k.primera_resp_autor = 'bot' then extract(epoch from k.primera_resp_en - k.inicio)::int
                else segundos_habiles(k.inicio, k.primera_resp_en) end as t_primera,
           extract(epoch from k.bot_filtro_en - k.inicio)::int as t_bot_filtro,
           segundos_habiles(coalesce(k.bot_filtro_en, k.inicio), k.revisado_en) as t_revision,
           segundos_habiles(k.revisado_en, k.asesor_resp_en) as t_asesor,
           segundos_habiles(k.revisado_en, k.solicitud_en) as t_solicitud,
           segundos_habiles(k.inicio, k.solicitud_en) as t_total,
           case when k.primera_resp_en is null and k.cerrado_en is null then segundos_habiles(k.inicio, now()) end as t_sin_resp
      from wa_casos k
      left join wa_conversaciones c on c.telefono = k.telefono
      left join solicitudes s on s.id = k.solicitud_id
     where (k.inicio at time zone 'America/Tegucigalpa')::date between p_desde and p_hasta
       and not (k.fuera_stats and (k.tip_submotivo is null or k.tip_auto) and k.resultado is null)
  ) x), '[]'::jsonb);
end $$;

-- 4) Respuestas rápidas por tipo de gestión
alter table public.wa_respuestas add column if not exists submotivo text;
insert into public.wa_respuestas (atajo, texto, orden, submotivo)
select v.atajo, v.texto, v.orden, v.submotivo from (values
  ('refi', 'Con gusto revisamos su refinanciamiento, {cliente}. Para avanzar necesito su comprobante de pago más reciente (o los estados de cuenta del banco de los últimos 2 meses) y que me confirme si sigue trabajando en la misma empresa.', 20, 'refinanciamiento'),
  ('reingreso', 'Qué gusto saludarle de nuevo, {cliente}. Para su nuevo préstamo necesito su comprobante de pago más reciente (o los estados de cuenta de los últimos 2 meses) y el nombre de la empresa donde trabaja ahora.', 21, 'reingreso'),
  ('nivelado', 'Con el préstamo nivelado usted paga una cuota fija que incluye capital e intereses: su deuda baja con cada pago y termina de pagar en la fecha acordada. Para revisarlo necesito su comprobante de pago más reciente y que me confirme la empresa donde trabaja. Su asesora le confirma la cuota exacta.', 22, 'cambio_modalidad'),
  ('estado', 'Ya tenemos su solicitud en proceso, {cliente}. En cuanto haya novedades, su asesora le escribe por este medio.', 23, 'consulta_estado'),
  ('borroso', 'La foto no se ve con claridad. ¿Me la puede enviar de nuevo, con buena luz, de frente y sin reflejos?', 24, null),
  ('monto', 'El monto y la cuota se los confirma su asesora cuando revise sus documentos.', 25, null)
) as v(atajo, texto, orden, submotivo)
where not exists (select 1 from public.wa_respuestas r where r.atajo = v.atajo);
