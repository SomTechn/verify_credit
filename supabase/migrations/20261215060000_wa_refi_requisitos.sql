-- Refinanciamiento con menos requisitos y tipo de gestión de todos los chats (pedido de Somar 14-dic-2026).
-- Con el tipo de gestión confirmado como refinanciamiento, para pasar a la asesora basta comprobante (o 2 estados de cuenta)
-- y la empresa: la identidad y el domicilio ya están en el sistema. Los demás tipos siguen pidiendo los 4 requisitos.

create or replace function public.wa_perfil_refi_completo(p jsonb) returns boolean
language sql stable set search_path = public as $$
  with d as (select v #>> '{}' as t from jsonb_each(public.wa_docs_limpio(p->'docs')) as e(k, v))
  select coalesce(nullif(trim(p->>'empresa'), '') is not null
     and ((select count(*) from d where t = 'comprobante') >= 1 or (select count(*) from d where t = 'estado') >= 2), false)
$$;

-- Tipo de gestión guardado del caso más reciente de cada chat: { telefono: submotivo }
create or replace function public.wa_tip_lista() returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if not puede_ver_whatsapp() then return '{}'::jsonb; end if;
  return coalesce((select jsonb_object_agg(telefono, tip_submotivo) from (
    select distinct on (telefono) telefono, tip_submotivo from wa_casos
     order by telefono, (cerrado_en is null) desc, inicio desc) x where tip_submotivo is not null), '{}'::jsonb);
end $$;

create or replace function public.wa_pasar_asesora(p_tel text, p_asesora uuid, p_perfil jsonb) returns void
language plpgsql security definer set search_path = public as $$
declare v_perfil jsonb := wa_perfil_limpio(p_perfil); v_nom text; v_yo text; v_res text; v_nc int; v_ne int; v_sub text;
begin
  if not puede_ver_whatsapp() then raise exception 'Sin acceso a WhatsApp'; end if;
  if coalesce(mi_rol(), '') not in ('asistente','admin','analista','asesor') then raise exception 'Su rol no puede pasar conversaciones'; end if;
  select tip_submotivo into v_sub from wa_casos where telefono = p_tel order by (cerrado_en is null) desc, inicio desc limit 1;
  if v_sub = 'refinanciamiento' then
    if not wa_perfil_refi_completo(v_perfil) then raise exception 'Para refinanciamiento: marque el comprobante (o estados de cuenta) y escriba la empresa'; end if;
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
  select count(*) filter (where v #>> '{}' = 'comprobante'), count(*) filter (where v #>> '{}' = 'estado')
    into v_nc, v_ne from jsonb_each(coalesce(v_perfil->'docs', '{}'::jsonb)) as e(k, v);
  v_res := concat_ws(' · ', case when v_sub = 'refinanciamiento' then 'Refinanciamiento' end, v_perfil->>'empresa',
             nullif(concat_ws(', ', coalesce(nullif(v_perfil->>'sector', ''), v_perfil->>'colonia'), v_perfil->>'ciudad'), ''),
             case when v_nc > 0 then v_nc || case when v_nc = 1 then ' comprobante' else ' comprobantes' end
                  else v_ne || ' estados de cuenta' end);
  if p_asesora <> auth.uid() then
    perform private.push_directo(array[p_asesora], 'Cliente listo de WhatsApp: ' || v_nom,
      coalesce(v_yo || ' le pasó la conversación. ', '') || v_res, null, 'wa-pasar-' || p_tel);
  end if;
end $$;

revoke all on function public.wa_tip_lista() from public, anon;
grant execute on function public.wa_tip_lista() to authenticated;
grant execute on function public.wa_perfil_refi_completo(jsonb) to authenticated;
