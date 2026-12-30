-- Pedido de Somar 30-dic-2026: un refinanciamiento que solo propone el sistema (cliente con préstamo al día que
-- escribe, por ejemplo, para pagar) no debe saltarse los requisitos ni pasar a Perfil completo.
-- Solo el refinanciamiento confirmado (tip_auto = false) va sin requisitos.

-- Lista de tipos de gestión + qué chats lo tienen confirmado, en una sola consulta (misma carga que wa_tip_lista)
create or replace function public.wa_tip_lista2()
 returns jsonb
 language plpgsql
 stable security definer
 set search_path to 'public'
as $function$
begin
  if not puede_ver_whatsapp() then return jsonb_build_object('lista', '{}'::jsonb, 'conf', '{}'::jsonb); end if;
  return (select jsonb_build_object(
            'lista', coalesce(jsonb_object_agg(telefono, tip_submotivo), '{}'::jsonb),
            'conf',  coalesce(jsonb_object_agg(telefono, true) filter (where not coalesce(tip_auto, true)), '{}'::jsonb))
            from (select distinct on (telefono) telefono, tip_submotivo, tip_auto from wa_casos
                   order by telefono, (cerrado_en is null) desc, inicio desc) x
           where tip_submotivo is not null);
end $function$;
revoke all on function public.wa_tip_lista2() from public, anon;
grant execute on function public.wa_tip_lista2() to authenticated;

-- Pasar a la asesora: refinanciamiento sin requisitos solo si está confirmado
create or replace function public.wa_pasar_asesora(p_tel text, p_asesora uuid, p_perfil jsonb)
 returns void
 language plpgsql
 security definer
 set search_path to 'public'
as $function$
declare v_perfil jsonb := wa_perfil_limpio(p_perfil); v_nom text; v_yo text; v_res text; v_nc int; v_ne int; v_sub text; v_subn text; v_auto boolean;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if coalesce(mi_rol(), '') not in ('asistente','admin','analista','asesor') then raise exception 'Su rol no puede pasar conversaciones'; end if;
  select tip_submotivo, coalesce(tip_auto, true) into v_sub, v_auto from wa_casos where telefono = p_tel order by (cerrado_en is null) desc, inicio desc limit 1;
  if v_sub = 'refinanciamiento' and not v_auto then
    null; -- refinanciamiento confirmado: sin requisitos
  elsif v_sub in ('refinanciamiento','reingreso','cambio_modalidad') then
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
